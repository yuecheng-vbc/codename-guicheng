extends Node3D
## 最后的命令（M13）—— IslandMission
## ---------------------------------------------------------------------------
## 计划 STORY-13：
## - 独立岛屿区域（同场景远区，避免常驻城市扩图）：海面 + 沙岛 + 别墅院墙 + 直升机坪。
## - 流程：海岸登陆 → 抵达别墅大门（villa_gate_reached）→ 击败最终领导人（唯一 ID）
##         → 取证（final_evidence_collected）→ 撤离点（mission_extraction_reached）。
## - 击败 Boss 但未取证不能结算；取证 + 撤离才完成任务。
## - 通关后可继续留在岛上，或从码头返回城市自由探索。

const StoryInteract = preload("res://scripts/story/StoryInteract.gd")
const StoryTrigger = preload("res://scripts/story/StoryTrigger.gd")
const FinalLeader = preload("res://scripts/story/FinalLeader.gd")

const TAG_GUARD := "island_guard"
const TAG_BOSS := "island_boss"
const EVIDENCE_ID := "island_evidence"
const C := Vector3(0.0, 0.0, 1000.0)     # 岛屿中心（城外远区，仍在 ±1400 世界边界内）
const TOP := 1.2                          # 岛面高度
const GATE_ID := "island_gate"

var main: Node
var player: Node
var world: Node
var reg: Node
var boot: Node

var started := false
var built := false
var gate_reached := false
var boss_down := false
var evidence := false
var boss: Node = null
var terminal: Node3D = null
var return_dock: Node3D = null
var gate_zone: Node = null
var extract_zone: Node = null
var guards: Array = []
var poll_t := 0.0
var out_t := 0.0

func setup(m: Node, p: Node, w: Node, registry: Node, b: Node) -> void:
	main = m
	player = p
	world = w
	reg = registry
	boot = b
	_build_island()

func _enc() -> Node:
	return world.get("enc") if world != null else null

func _missions() -> Node:
	return boot.get("missions") if boot != null else null

# ---------------------------------------------------------------- 开始
func start() -> void:
	if started:
		return
	started = true
	var prog: Dictionary = {}
	var ms := _missions()
	if ms != null:
		prog = ms.progress.get("M13", {})
	gate_reached = int(prog.get("gate", 0)) >= 1
	boss_down = int(prog.get("leader", 0)) >= 1
	evidence = int(prog.get("evidence", 0)) >= 1

	var mm = player.get("minimap")
	if mm != null and is_instance_valid(mm) and mm.has_method("set_island_mode"):
		mm.call("set_island_mode", true)
	var comp = world.get("companion") if world != null else null
	if comp != null and comp.has_method("place_at"):
		var cp: Vector3 = reg.pos("island_landing") + Vector3(3.0, 0.0, 2.0)
		if evidence:
			cp = reg.pos("island_extraction") + Vector3(2.0, 0.0, 2.0)
		elif gate_reached:
			cp = reg.pos("island_villa_gate") + Vector3(-6.0, 0.0, 4.0)
		comp.call("place_at", cp, false)
	_build_evidence()
	_build_return_dock()
	_build_gate_zone()
	_build_extract_zone()
	if not gate_reached:
		_spawn_guards()
	if gate_reached and not boss_down:
		_spawn_boss()
	if evidence and terminal != null and is_instance_valid(terminal):
		terminal.call("mark_done")
	_toast("已登岛 · 穿过巡逻区，抵达别墅大门", Color(0.8, 0.92, 1.0))

func stop() -> void:
	var enc := _enc()
	if enc != null:
		enc.clear_tag(TAG_GUARD)
		enc.clear_tag(TAG_BOSS)
	guards.clear()
	boss = null
	if terminal != null and is_instance_valid(terminal):
		terminal.set_enabled(false)

# ---------------------------------------------------------------- 岛屿几何
func _build_island() -> void:
	if built:
		return
	built = true
	# 海面：大圆盘盖住城外草地，形成孤岛的水域边界
	var sea := MeshInstance3D.new()
	var scm := CylinderMesh.new()
	scm.top_radius = 330.0
	scm.bottom_radius = 330.0
	scm.height = 0.12
	scm.radial_segments = 48
	sea.mesh = scm
	var sea_mat := StandardMaterial3D.new()
	sea_mat.albedo_color = Color(0.035, 0.13, 0.20)
	sea_mat.roughness = 0.18
	sea_mat.metallic = 0.25
	sea.material_override = sea_mat
	sea.position = C + Vector3(0.0, 0.02, 0.0)
	sea.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(sea)

	# 岛基：圆柱沙岛 + 碰撞
	var base := MeshInstance3D.new()
	var bcm := CylinderMesh.new()
	bcm.top_radius = 120.0
	bcm.bottom_radius = 126.0
	bcm.height = 2.6
	bcm.radial_segments = 48
	base.mesh = bcm
	base.material_override = _mat(Color(0.72, 0.66, 0.48), 0.95)
	base.position = C + Vector3(0.0, -0.1, 0.0)
	add_child(base)
	var body := StaticBody3D.new()
	body.position = C + Vector3(0.0, -0.1, 0.0)
	var cs := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = 120.0
	cyl.height = 2.6
	cs.shape = cyl
	body.add_child(cs)
	add_child(body)

	# 通往别墅的石板路
	_box(C + Vector3(0.0, TOP + 0.03, -40.0), Vector3(8.0, 0.08, 112.0),
		_mat(Color(0.56, 0.55, 0.50), 0.95))
	# 院墙（南侧留 12m 大门）
	var wall := _mat(Color(0.44, 0.43, 0.40), 0.9)
	_wall(C + Vector3(-24.0, TOP + 1.6, 10.0), Vector3(36.0, 3.2, 0.8), wall)
	_wall(C + Vector3(24.0, TOP + 1.6, 10.0), Vector3(36.0, 3.2, 0.8), wall)
	_wall(C + Vector3(-42.0, TOP + 1.6, 45.0), Vector3(0.8, 3.2, 70.0), wall)
	_wall(C + Vector3(42.0, TOP + 1.6, 45.0), Vector3(0.8, 3.2, 70.0), wall)
	_wall(C + Vector3(0.0, TOP + 1.6, 80.0), Vector3(84.0, 3.2, 0.8), wall)
	# 别墅门头：远看就知道这是最终目标
	var vsign := Label3D.new()
	vsign.text = "私人别墅\nPRIVATE ISLAND"
	vsign.font_size = 64
	vsign.pixel_size = 0.009
	vsign.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	vsign.modulate = Color(1.0, 0.66, 0.42)
	vsign.outline_size = 9
	vsign.outline_modulate = Color(0.0, 0.0, 0.0, 0.92)
	vsign.position = C + Vector3(0.0, TOP + 4.9, 10.2)
	add_child(vsign)
	# 院内铺装
	_box(C + Vector3(0.0, TOP + 0.02, 45.0), Vector3(82.0, 0.06, 68.0),
		_mat(Color(0.50, 0.49, 0.46), 0.95))
	# 别墅主体 + 两翼
	var villa := _mat(Color(0.78, 0.76, 0.70), 0.8)
	var glass := _mat(Color(0.10, 0.16, 0.20), 0.25, 0.55)
	_box(C + Vector3(0.0, TOP + 6.0, 58.0), Vector3(28.0, 12.0, 20.0), villa)
	_box(C + Vector3(0.0, TOP + 8.0, 48.2), Vector3(18.0, 3.2, 0.4), glass)
	_box(C + Vector3(0.0, TOP + 12.2, 58.0), Vector3(30.0, 0.5, 22.0),
		_mat(Color(0.32, 0.31, 0.30), 0.9))
	for sx in [-1.0, 1.0]:
		# 别墅本体：必须有碰撞，否则子弹能从房子里穿过去
		_box(C + Vector3(sx * 22.0, TOP + 5.0, 62.0), Vector3(10.0, 10.0, 14.0), villa)
		_col(C + Vector3(sx * 22.0, TOP + 5.0, 62.0), Vector3(10.0, 10.0, 14.0))
		_box(C + Vector3(sx * 22.0, TOP + 10.2, 62.0), Vector3(11.0, 0.4, 15.0),
			_mat(Color(0.32, 0.31, 0.30), 0.9))
	# 门口雨棚 + 台阶
	_box(C + Vector3(0.0, TOP + 3.4, 47.0), Vector3(12.0, 0.4, 4.0),
		_mat(Color(0.24, 0.26, 0.22), 0.8))
	# 门口照明：夜景下能看清 Boss 与终端
	for lx in [-7.0, 7.0]:
		var dl := OmniLight3D.new()
		dl.position = C + Vector3(lx, TOP + 4.2, 46.0)
		dl.light_color = Color(1.0, 0.86, 0.66)
		dl.light_energy = 1.6
		dl.omni_range = 16.0
		add_child(dl)
	_box(C + Vector3(0.0, TOP + 0.18, 46.0), Vector3(12.0, 0.36, 3.0),
		_mat(Color(0.62, 0.60, 0.55), 0.9))
	# 主入口碰撞（墙体）
	_col(C + Vector3(0.0, TOP + 6.0, 58.0), Vector3(28.0, 12.0, 20.0))
	# 直升机坪
	var pad := MeshInstance3D.new()
	var pcm := CylinderMesh.new()
	pcm.top_radius = 9.0
	pcm.bottom_radius = 9.0
	pcm.height = 0.1
	pcm.radial_segments = 28
	pad.mesh = pcm
	pad.material_override = _mat(Color(0.16, 0.17, 0.18), 0.9)
	pad.position = C + Vector3(-30.0, TOP + 0.08, 62.0)
	add_child(pad)
	var h := Label3D.new()
	h.text = "H"
	h.font_size = 120
	h.pixel_size = 0.02
	h.modulate = Color(0.86, 0.86, 0.82)
	h.position = C + Vector3(-30.0, TOP + 0.16, 62.0)
	h.rotation.x = -PI * 0.5
	add_child(h)
	# 岛边礁石与探照灯
	for i in 10:
		var a := TAU * float(i) / 10.0
		var rp := C + Vector3(cos(a) * 104.0, TOP + 0.4, sin(a) * 104.0)
		_box(rp, Vector3(3.0, 1.4, 2.4), _mat(Color(0.38, 0.37, 0.34), 0.95))
	for i in 3:
		var lp := C + Vector3(-30.0 + float(i) * 30.0, TOP + 6.0, 84.0)
		var l := OmniLight3D.new()
		l.position = lp
		l.light_color = Color(1.0, 0.86, 0.6)
		l.light_energy = 1.2
		l.omni_range = 22.0
		add_child(l)

func _wall(pos: Vector3, size: Vector3, mat: Material) -> void:
	_box(pos, size, mat)
	_col(pos, size)

# ---------------------------------------------------------------- 交互物
func _build_evidence() -> void:
	if terminal != null and is_instance_valid(terminal):
		return
	terminal = StoryInteract.new()
	terminal.name = "IslandEvidence"
	terminal.player = player   # 不绑定玩家 → 距离判定永远失败，按 E 没反应
	add_child(terminal)
	(terminal as Node3D).global_position = reg.pos("island_evidence")
	terminal.call("setup", EVIDENCE_ID, "取走指挥链证据", "terminal")
	terminal.used.connect(_on_evidence_used)
	terminal.set("block_text", "按 E · 先解决最高领导人")

func _build_return_dock() -> void:
	if return_dock != null and is_instance_valid(return_dock):
		return
	return_dock = StoryInteract.new()
	return_dock.name = "IslandReturnBoat"
	return_dock.player = player
	add_child(return_dock)
	(return_dock as Node3D).global_position = reg.pos("island_return_dock")
	return_dock.call("setup", "island_return", "登船返回城市", "pedestal")
	return_dock.set("radius", 6.5)
	return_dock.used.connect(_on_return_used)
	# 返回点旁的船（纯视觉）
	_box(C + Vector3(4.5, 0.65, -112.0), Vector3(3.2, 0.8, 8.0),
		_mat(Color(0.20, 0.26, 0.30), 0.5, 0.35))
	_box(C + Vector3(4.5, 1.4, -110.0), Vector3(2.6, 0.8, 2.4),
		_mat(Color(0.82, 0.82, 0.80), 0.4, 0.3))

func _build_gate_zone() -> void:
	if gate_zone != null and is_instance_valid(gate_zone):
		return
	gate_zone = StoryTrigger.new()
	gate_zone.name = "VillaGateZone"
	add_child(gate_zone)
	gate_zone.call("setup", GATE_ID, C + Vector3(0.0, TOP + 1.6, 10.0),
		Vector3(18.0, 6.0, 12.0), player)
	gate_zone.triggered.connect(_on_gate)

func _build_extract_zone() -> void:
	if extract_zone != null and is_instance_valid(extract_zone):
		return
	extract_zone = StoryTrigger.new()
	extract_zone.name = "IslandExtractZone"
	add_child(extract_zone)
	extract_zone.call("setup", "island_extract", C + Vector3(-30.0, TOP + 2.0, 62.0),
		Vector3(20.0, 6.0, 20.0), player)
	extract_zone.set("condition", _can_extract)
	extract_zone.triggered.connect(_on_extract)

func _can_extract() -> bool:
	return evidence

# ---------------------------------------------------------------- 敌人
func _spawn_guards() -> void:
	var enc := _enc()
	if enc == null:
		return
	var offs := [Vector3(-18.0, 0.0, 22.0), Vector3(-6.0, 0.0, 26.0),
		Vector3(8.0, 0.0, 22.0), Vector3(20.0, 0.0, 28.0),
		Vector3(-14.0, 0.0, 38.0), Vector3(14.0, 0.0, 38.0)]
	for off in offs:
		var g = enc.spawn_guard_at(C + Vector3(off.x, TOP + 0.06, off.z), TAG_GUARD)
		guards.append(g)

func _spawn_boss() -> void:
	if boss != null and is_instance_valid(boss):
		return
	var enc := _enc()
	if enc == null:
		return
	var b = FinalLeader.new()
	boss = enc.spawn_guard_at(reg.pos("island_boss_room"), TAG_BOSS, 0.0, b)
	_toast("最高领导人出现 · 击败他并取走指挥证据", Color(1.0, 0.38, 0.32))

# ---------------------------------------------------------------- 事件
func _on_gate(_id: String) -> void:
	if gate_reached:
		return
	gate_reached = true
	GameEventBus.villa_gate_reached.emit(GATE_ID)
	_toast("已抵达别墅大门 · 清除院内守卫", Color(0.8, 0.92, 1.0))
	_spawn_boss()

func _on_evidence_used(_id: String) -> void:
	if evidence:
		return
	if not boss_down:
		_toast("最高领导人还活着 · 证据拿不走", Color(1.0, 0.72, 0.45))
		return
	evidence = true
	GameEventBus.final_evidence_collected.emit(EVIDENCE_ID)
	_toast("已取得指挥链证据 · 去直升机坪撤离", Color(0.72, 1.0, 0.78))

func _on_extract(_id: String) -> void:
	if not evidence:
		return
	var comp = world.get("companion") if world != null else null
	if comp != null and comp.has_method("place_at"):
		comp.call("place_at", reg.pos("island_extraction") + Vector3(3.0, 0.0, 2.0), false)
	GameEventBus.mission_extraction_reached.emit("island_extraction")

func _on_return_used(_id: String) -> void:
	if player == null or not is_instance_valid(player):
		return
	player.set("ui_lock", true)
	world.call("fade_out", 0.5)
	await get_tree().create_timer(0.65).timeout
	var p: Vector3 = reg.pos("dock_entry")
	player.global_position = Vector3(p.x, 0.3, p.z)
	var comp = world.get("companion") if world != null else null
	if comp != null and comp.has_method("place_at"):
		comp.call("place_at", Vector3(p.x - 3.0, 0.2, p.z + 4.0), false)
	player.velocity = Vector3.ZERO
	player.set("story_spawn", Vector3(p.x, 0.3, p.z))
	var mm2 = player.get("minimap")
	if mm2 != null and is_instance_valid(mm2) and mm2.has_method("set_island_mode"):
		mm2.call("set_island_mode", false)
	await get_tree().create_timer(0.25).timeout
	world.call("fade_in", 0.7)
	await get_tree().create_timer(0.5).timeout
	player.set("ui_lock", false)
	_toast("已返回城市 · 可以继续自由探索", Color(0.75, 0.92, 1.0))

# ---------------------------------------------------------------- 主循环
func _process(delta: float) -> void:
	if not started:
		return
	poll_t -= delta
	if poll_t > 0.0:
		return
	poll_t = 0.3
	if boss != null and not boss_down:
		if not is_instance_valid(boss) or not bool(boss.get("alive")):
			boss_down = true
			if terminal != null and is_instance_valid(terminal):
				terminal.set("block_text", "")
			_toast("最高领导人已被击倒 · 取走指挥证据", Color(0.72, 1.0, 0.78))
	if terminal != null and is_instance_valid(terminal) and not evidence:
		if boss_down:
			terminal.set("block_text", "")
		else:
			terminal.set("block_text", "按 E · 先解决最高领导人")
	# 落水/掉出岛：送回海岸，避免卡在岛底
	out_t -= delta
	if out_t <= 0.0:
		out_t = 0.8
		var pos: Vector3 = (player as Node3D).global_position
		var d := Vector2(pos.x - C.x, pos.z - C.z).length()
		if d > 116.0 and pos.y < TOP - 0.4:
			player.global_position = reg.pos("island_landing")
			player.velocity = Vector3.ZERO
			_toast("你被浪推回了岸边", Color(0.7, 0.9, 1.0))

# ---------------------------------------------------------------- 调试
func debug_gate() -> void:
	_on_gate("debug")

func debug_kill_boss() -> void:
	if boss != null and is_instance_valid(boss):
		boss.call("take_hit", 99999.0)

func debug_evidence() -> void:
	if terminal != null and is_instance_valid(terminal):
		terminal.set("block_text", "")
		terminal.call("_fire")

func debug_extract() -> void:
	evidence = true
	GameEventBus.mission_extraction_reached.emit("island_extraction")

func debug_state() -> String:
	return "started=%s gate=%s boss_down=%s evidence=%s guards=%d" % [
		str(started), str(gate_reached), str(boss_down), str(evidence), guards.size()]

# ---------------------------------------------------------------- 工具
func _toast(text: String, col := Color(1.0, 0.8, 0.45)) -> void:
	if player != null and is_instance_valid(player) and player.has_method("show_toast"):
		player.show_toast(text, col)

func _mat(c: Color, rough := 0.85, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

func _box(pos: Vector3, size: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	add_child(mi)

func _col(pos: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	body.add_child(cs)
	add_child(body)
