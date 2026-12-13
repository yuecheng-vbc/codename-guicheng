extends Node3D
## 六星围剿（M08）—— SiegeAssault
## ---------------------------------------------------------------------------
## 计划 STORY-09：六星通缉 + 武装直升机 + 空降敌兵 + 脱离银行区。
## 约束：
## - 不接管 PoliceHQ 的普通波次；剧情期间只在本地生成 1-2 架敌机与 4-6 名空降兵。
## - 空降兵先播放"离舱缓降"，落地后才进入 StoryEncounter（落地前不可被击中）。
## - 刷敌有预算：同一时间活跃空降兵不超过 MAX_TROOPS，波次之间留间隔。
## - 突围判定：顶住两波 + 玩家进入指定突围区 → siege_escaped，随后清场。
## - 六星只在围剿期间强制维持；结束立即恢复普通通缉并清掉剧情敌机。

const Helicopter = preload("res://scripts/Helicopter.gd")
const StoryTrigger = preload("res://scripts/story/StoryTrigger.gd")

const SIEGE_ID := "bank_siege"
const ESCAPE_LOC := "siege_escape_zone"
const WAVES_REQUIRED := 2
const WAVE_SIZE := 3
const MAX_TROOPS := 6
const MAX_HELIS := 2
const DROP_HEIGHT := 26.0
const DROP_TIME := 2.4
const GUARD_HP := 130.0 / 3.0   # 原 130，围剿卫兵血量降到 1/3（和常规警察同一口径）
const WAVE_GAP := 6.0
const HELI_GAP := 18.0

var main: Node
var player: Node
var world: Node
var reg: Node
var boot: Node

var active := false
var escaped := false
var restart_wait := false
var cleared := 0
var wave := 0
var helis_down := 0          # 已击落敌机数（计入围剿进度，避免"只打飞机没进度"）

var helis: Array = []
var drops: Array = []          # {node, t, dur, pos, wave}
var tracked: Array = []        # {guard, wave, dead}
var wave_alive := {}           # wave -> 存活数
var wave_done := {}

var escape_zone: Node = null
var heli_cd := 8.0
var next_wave_cd := 0.0
var poll_t := 0.0
var drop_serial := 0

func setup(m: Node, p: Node, w: Node, registry: Node, b: Node) -> void:
	main = m
	player = p
	world = w
	reg = registry
	boot = b

func _enc() -> Node:
	return world.get("enc") if world != null else null

func _missions() -> Node:
	return boot.get("missions") if boot != null else null

# ---------------------------------------------------------------- 开始 / 结束
func start() -> void:
	if active:
		return
	active = true
	escaped = false
	restart_wait = false
	helis_down = 0
	heli_cd = 1.0
	next_wave_cd = 0.0
	_hold_wanted()
	# 剧情围剿独占刷敌权（计划 §6.2）：银行警报很可能已经拉着一队常规警力，
	# 不撤走就会和空降兵/敌机叠成两套追兵，帧率和难度同时失控。
	if main != null and main.has_method("police_clear"):
		main.call("police_clear")
	GameEventBus.story_siege_started.emit(SIEGE_ID)
	_build_escape_zone()

	# 读档恢复：已顶住的波次不再重刷
	var prog: Dictionary = {}
	var ms := _missions()
	if ms != null:
		prog = ms.progress.get("M08", {})
	cleared = int(prog.get("waves", 0))
	if cleared >= WAVES_REQUIRED:
		_spawn_heli()
		_toast("六星围剿 · 突围路线已打开", Color(1.0, 0.82, 0.42))
	else:
		wave = cleared
		_spawn_wave()
		_toast("通缉 ★★★★★★ · 六星围剿开始 — 顶住空降兵，向滨河绿带突围",
			Color(1.0, 0.32, 0.26))

## 任务完成 / 调试跳关：只清场，不再发突围事件
func stop() -> void:
	restart_wait = false
	if not active and helis.is_empty() and drops.is_empty():
		return
	active = false
	_cleanup()

## 玩家死亡：中止围剿并清场；等玩家回到银行街区再重新开始
func abort() -> void:
	active = false
	escaped = false
	restart_wait = true
	cleared = 0
	wave = 0
	helis_down = 0
	wave_alive.clear()
	wave_done.clear()
	_cleanup()
	heli_cd = 1.0
	next_wave_cd = 0.0

func _cleanup() -> void:
	for h in helis:
		if h != null and is_instance_valid(h) and not bool(h.get("dead")):
			if h.has_method("despawn"):
				h.despawn()
	helis.clear()
	for d in drops:
		var n = d.get("node")
		if n != null and is_instance_valid(n):
			n.queue_free()
	drops.clear()
	var enc := _enc()
	if enc != null:
		enc.clear_tag("siege")
	tracked.clear()
	if escape_zone != null and is_instance_valid(escape_zone):
		escape_zone.queue_free()
	escape_zone = null

func _finish() -> void:
	if escaped:
		return
	escaped = true
	active = false
	_cleanup()
	if player != null and is_instance_valid(player):
		player.set("wanted", 0)
		player.set("wanted_cd", 0.0)
		if player.has_method("_update_wanted_hud"):
			player.call("_update_wanted_hud")
	GameEventBus.siege_escaped.emit(SIEGE_ID)
	_toast("已脱离六星围剿 · 暂时甩掉了他们", Color(0.72, 1.0, 0.78))

# ---------------------------------------------------------------- 六星维持
func _hold_wanted() -> void:
	if player == null or not is_instance_valid(player):
		return
	if int(player.get("wanted_max")) < 6:
		player.set("wanted_max", 6)
	if int(player.get("wanted")) != 6:
		player.set("wanted", 6)
		if player.has_method("_update_wanted_hud"):
			player.call("_update_wanted_hud")
	# 普通降星倒计时在本阶段无效（计划 6.2：STORY_SIEGE 禁用自动降星）
	player.set("wanted_cd", 180.0)

# ---------------------------------------------------------------- 波次 / 空降
func _spawn_wave() -> void:
	wave += 1
	wave_done[wave] = false
	wave_alive[wave] = 0
	for i in WAVE_SIZE:
		var pos := _drop_point()
		_begin_drop(pos, wave)

func _begin_drop(pos: Vector3, wave_idx: int) -> void:
	var vis := Node3D.new()
	vis.name = "SiegeDrop_%d" % drop_serial
	drop_serial += 1
	add_child(vis)
	vis.global_position = Vector3(pos.x, pos.y + DROP_HEIGHT, pos.z)

	# 简化"离舱缓降"：人形 + 伞盖，落地后换成真正的卫兵
	var body := _mat(Color(0.28, 0.31, 0.25))
	var skin := _mat(Color(0.82, 0.65, 0.52))
	_box(vis, Vector3(0.0, 0.0, 0.0), Vector3(0.44, 1.0, 0.32), body)
	_box(vis, Vector3(0.0, 0.66, 0.0), Vector3(0.26, 0.26, 0.26), skin)
	var canopy := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 1.55
	sm.height = 1.05
	sm.radial_segments = 14
	sm.rings = 6
	canopy.mesh = sm
	canopy.material_override = _mat(Color(0.86, 0.78, 0.42), 0.95)
	canopy.position = Vector3(0.0, 1.9, 0.0)
	vis.add_child(canopy)
	var rope := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.03, 1.2, 0.03)
	rope.mesh = bm
	rope.material_override = _mat(Color(0.16, 0.16, 0.16))
	rope.position = Vector3(0.0, 1.15, 0.0)
	vis.add_child(rope)

	drops.append({"node": vis, "t": 0.0, "dur": DROP_TIME, "pos": pos, "wave": wave_idx})

func _land(d: Dictionary) -> void:
	var vis = d.get("node")
	if vis != null and is_instance_valid(vis):
		vis.queue_free()
	var pos: Vector3 = d.get("pos", Vector3.ZERO)
	var w := int(d.get("wave", 1))
	var enc := _enc()
	if enc == null or not active:
		return
	var g = enc.spawn_guard_at(pos, "siege", GUARD_HP)
	tracked.append({"guard": g, "wave": w, "dead": false})
	wave_alive[w] = int(wave_alive.get(w, 0)) + 1
	GameEventBus.airdrop_unit_landed.emit("siege_drop_%d_%d" % [w, drop_serial])
	if main != null and main.has_method("boom_fx"):
		main.call("boom_fx", pos + Vector3(0.0, 0.3, 0.0), 0.35)

## 落点：玩家周围 56-84m 的开阔地（空投也要在 50m 外，不许贴脸落兵），避开水面与建筑内部
func _drop_point() -> Vector3:
	var base: Vector3 = (player as Node3D).global_position
	var space := get_world_3d().direct_space_state
	for attempt in 40:
		var a := randf() * TAU
		var r := randf_range(56.0, 84.0)
		var x := base.x + cos(a) * r
		var z := base.z + sin(a) * r
		if main != null and main.has_method("in_pond") \
				and bool(main.call("in_pond", Vector3(x, 0.0, z), 1.0)):
			continue
		var y := 0.2
		if space != null:
			var q := PhysicsRayQueryParameters3D.create(Vector3(x, 40.0, z), Vector3(x, -6.0, z))
			q.collision_mask = 1
			var hit := space.intersect_ray(q)
			if hit.is_empty():
				continue
			y = float(hit["position"].y) + 0.06
			# 只允许街面/广场（楼顶落兵会导致打不到也下不来 → 波次永远清不掉）
			if y > 2.0:
				continue
			# 头顶净空：雨棚/屋檐/树冠下不落人
			var q2 := PhysicsRayQueryParameters3D.create(Vector3(x, y + 1.6, z),
				Vector3(x, y + 7.0, z))
			q2.collision_mask = 1
			if not space.intersect_ray(q2).is_empty():
				continue
		return Vector3(x, y, z)
	# 兜底也必须在 50m 外：宁可落在稍远的街面，也不许贴脸空降
	return base + Vector3(56.0, 0.0, 56.0)

# ---------------------------------------------------------------- 敌机
func _spawn_heli() -> void:
	if helis.size() >= MAX_HELIS:
		return
	var h = Helicopter.new()
	h.name = "SiegeHeli_%d" % helis.size()
	main.add_child(h)
	h.setup(main, self)
	helis.append(h)
	heli_cd = HELI_GAP

# ---------------------------------------------------------------- 受击接口（接入 Main 的枪/RPG 管线）
func cop_rids() -> Array:
	return []   # 敌机是 Node3D，没有物理胶囊；命中走 scan_hit 球体近似

func scan_hit(origin: Vector3, dir: Vector3, max_d: float) -> Dictionary:
	var best := {}
	for i in helis.size():
		var h = helis[i]
		if h == null or not is_instance_valid(h) or bool(h.get("dead")):
			continue
		if not h.has_method("scan_hit"):
			continue
		var r: Dictionary = h.call("scan_hit", origin, dir, max_d)
		if r.is_empty():
			continue
		if best.is_empty() or float(r["d"]) < float(best["d"]):
			best = {"d": float(r["d"]), "unit": self, "idx": i}
	return best

func hit_cop(idx: int, dmg: float) -> bool:
	if idx < 0 or idx >= helis.size():
		return false
	var h = helis[idx]
	if h == null or not is_instance_valid(h) or bool(h.get("dead")):
		return false
	return bool(h.call("hit_heli", dmg))

func drop_position(idx: int) -> Vector3:
	if idx < 0 or idx >= helis.size():
		return Vector3.ZERO
	var h = helis[idx]
	if h == null or not is_instance_valid(h):
		return Vector3.ZERO
	var p: Vector3 = (h as Node3D).global_position
	return Vector3(p.x, 0.3, p.z)

func blast(pos: Vector3, radius: float, dmg: float) -> void:
	for h in helis:
		if h != null and is_instance_valid(h) and h.has_method("blast"):
			h.call("blast", pos, radius, dmg)

func proj_hit(pos: Vector3, r: float) -> bool:
	for h in helis:
		if h == null or not is_instance_valid(h) or bool(h.get("dead")):
			continue
		if (h as Node3D).global_position.distance_to(pos) < 2.2 + r:
			return true
	return false

## Helicopter 被击落时回调（它把本模块当 hq 用）
func on_unit_cleared(unit: Node) -> void:
	call_deferred("_heli_cleared", unit)

func _heli_cleared(unit: Node) -> void:
	helis.erase(unit)
	heli_cd = HELI_GAP
	if not active or escaped:
		return
	helis_down += 1
	if cleared >= WAVES_REQUIRED:
		_toast("敌方直升机被击落", Color(0.75, 1.0, 0.78))
		return
	# 击落敌机同样算"顶住一波围剿"：玩家只打空中目标也能推进任务
	cleared += 1
	GameEventBus.siege_wave_cleared.emit("heli_%d" % helis_down)
	if cleared >= WAVES_REQUIRED:
		_toast("空中突击被打退 · 向滨河绿带突围！", Color(0.72, 1.0, 0.78))
	else:
		_toast("击落敌方直升机 · 围剿进度 %d/%d" % [cleared, WAVES_REQUIRED],
			Color(0.75, 1.0, 0.78))

# ---------------------------------------------------------------- 突围区
func _build_escape_zone() -> void:
	if escape_zone != null and is_instance_valid(escape_zone):
		return
	if not reg.has(ESCAPE_LOC):
		push_error("[Story] 突围位置未注册: %s" % ESCAPE_LOC)
		return
	var p: Vector3 = reg.pos(ESCAPE_LOC)
	escape_zone = StoryTrigger.new()
	escape_zone.name = "SiegeEscapeZone"
	add_child(escape_zone)
	escape_zone.setup("siege_escape", p + Vector3(0.0, 2.0, 0.0),
		Vector3(36.0, 8.0, 20.0), player)
	escape_zone.condition = _escape_ready
	escape_zone.triggered.connect(_on_escape)

func _escape_ready() -> bool:
	return cleared >= WAVES_REQUIRED

func _on_escape(_id: String) -> void:
	_finish()

# ---------------------------------------------------------------- 主循环
func _process(delta: float) -> void:
	if not active:
		if restart_wait and _should_restart():
			start()
		return
	_hold_wanted()
	poll_t -= delta
	if poll_t <= 0.0:
		poll_t = 0.25
		_poll_kills()

	# 缓降
	for i in range(drops.size() - 1, -1, -1):
		var d: Dictionary = drops[i]
		d["t"] = float(d.get("t", 0.0)) + delta
		var vis = d.get("node")
		var pos: Vector3 = d.get("pos", Vector3.ZERO)
		var k: float = clampf(float(d["t"]) / float(d.get("dur", DROP_TIME)), 0.0, 1.0)
		if vis != null and is_instance_valid(vis):
			(vis as Node3D).global_position = Vector3(pos.x, lerpf(pos.y + DROP_HEIGHT, pos.y, k), pos.z)
			(vis as Node3D).rotation.y += delta * 0.6
		if k >= 1.0:
			drops.remove_at(i)
			_land(d)

	# 敌机维持
	helis = helis.filter(func(h): return h != null and is_instance_valid(h))
	var alive_helis := 0
	for h in helis:
		if h != null and is_instance_valid(h) and not bool(h.get("dead")):
			alive_helis += 1
	heli_cd -= delta
	if active and alive_helis < MAX_HELIS and heli_cd <= 0.0 and cleared < WAVES_REQUIRED:
		_spawn_heli()

	# 波次间隔
	if cleared < WAVES_REQUIRED:
		if next_wave_cd > 0.0:
			next_wave_cd -= delta
			if next_wave_cd <= 0.0 and _alive_troops() < MAX_TROOPS:
				_spawn_wave()

## 回到银行街区（约 55m 内）才重新开始，医院在 90m 外不会立刻刷怪
func _should_restart() -> bool:
	if escaped or active:
		return false
	var ms = boot.get("missions") if boot != null else null
	if ms == null or str(ms.get("current")) != "M08":
		return false
	if player == null or not is_instance_valid(player) or not reg.has("bank_outer_rally"):
		return false
	var c: Vector3 = reg.pos("bank_outer_rally")
	var p: Vector3 = (player as Node3D).global_position
	return Vector2(p.x - c.x, p.z - c.z).length() < 55.0

func _alive_troops() -> int:
	var n := 0
	for e in tracked:
		if not bool(e.get("dead", false)):
			n += 1
	return n

func _poll_kills() -> void:
	for e in tracked:
		if bool(e.get("dead", false)):
			continue
		var g = e.get("guard")
		var dead := g == null or not is_instance_valid(g) or not bool(g.get("alive"))
		if not dead:
			continue
		e["dead"] = true
		var w := int(e.get("wave", 1))
		wave_alive[w] = maxi(0, int(wave_alive.get(w, 0)) - 1)
	# 波次结算
	for w in wave_alive.keys():
		if bool(wave_done.get(w, false)):
			continue
		if int(wave_alive.get(w, 0)) > 0:
			continue
		# 该波还没落地完（还有同波次在下落）→ 不算清空
		var pending := false
		for d in drops:
			if int(d.get("wave", -1)) == int(w):
				pending = true
				break
		if pending:
			continue
		wave_done[w] = true
		# 击落敌机已经推进过进度时，不再重复计数，避免越过 2/2
		if cleared >= WAVES_REQUIRED:
			continue
		cleared += 1
		GameEventBus.siege_wave_cleared.emit("wave_%d" % int(w))
		if cleared >= WAVES_REQUIRED:
			_toast("空中突击被打退 · 向滨河绿带突围！", Color(0.72, 1.0, 0.78))
		else:
			_toast("第 %d 波空降兵被清空 · 他们还会再来" % int(w), Color(1.0, 0.82, 0.45))
			next_wave_cd = WAVE_GAP

# ---------------------------------------------------------------- 调试
func debug_clear_wave() -> void:
	for e in tracked:
		if bool(e.get("dead", false)):
			continue
		var g = e.get("guard")
		if g != null and is_instance_valid(g) and bool(g.get("alive")):
			g.call("take_hit", 99999.0)
	_poll_kills()

func debug_escape() -> void:
	_finish()

func debug_state() -> String:
	return "active=%s wave=%d cleared=%d alive=%d helis=%d drops=%d" % [
		str(active), wave, cleared, _alive_troops(), helis.size(), drops.size()]

# ---------------------------------------------------------------- 小工具
func _toast(text: String, col := Color(1.0, 0.8, 0.45)) -> void:
	if player != null and is_instance_valid(player) and player.has_method("show_toast"):
		player.show_toast(text, col)

func _mat(c: Color, rough := 0.8, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

func _box(parent: Node3D, pos: Vector3, size: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
