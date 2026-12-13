extends Node3D
## 地区指挥部（M09）—— RegionalHQ
## ---------------------------------------------------------------------------
## 计划 STORY-10 四段式：
##   外围突破 → 切断指挥链（防爆门升起）→ 清空楼内守军 → 上二楼击败地区司令。
## - 主楼本体（两层、可真实进入、内部设施与防御工事）由 scripts/RegionalHQBuilding.gd
##   生成；本模块只负责剧情内容：门外守卫、门口终端、楼内守军、二楼警卫与司令。
## - 楼内守军与二楼警卫全部启用"驻防"：只在楼内岗位之间移动，
##   绝不追出建筑、绝不换楼层——这批人只守楼。
## - 楼内清空 → 楼梯口路障撤掉 → 二楼警卫 + 司令登场 → 指引玩家上楼。
## - 守军与 Boss 都走 StoryEncounter，玩家子弹/火箭不必改就能命中。

const StoryInteract = preload("res://scripts/story/StoryInteract.gd")
const StoryGuard = preload("res://scripts/story/StoryGuard.gd")
const RegionalCommander = preload("res://scripts/story/RegionalCommander.gd")

const TAG_OUTER := "hq_outer"
const TAG_INNER := "hq_inner"
const TAG_F2 := "hq_floor2"
const OUTER_COUNT := 4

var main: Node
var player: Node
var world: Node
var reg: Node
var boot: Node
var building: Node = null          # RegionalHQBuilding（主楼本体）

var started := false
var outer_secured := false
var control_open := false
var interior_cleared := false
var boss_down := false
var boss: Node = null
var terminal: Node3D = null
var term_marker: Node3D = null
var guards: Array = []             # 门外守军
var inner_guards: Array = []       # 楼内（一层）守军
var floor2_guards: Array = []      # 二楼警卫
var poll_t := 0.0
var interior_t := 0.0              # 楼内清场计时（兜底：守军没了 2 秒就放行楼梯）
var stair_hint_t := 0.0            # "楼梯被堵"提示的节流

func setup(m: Node, p: Node, w: Node, registry: Node, b: Node) -> void:
	main = m
	player = p
	world = w
	reg = registry
	boot = b
	if main != null:
		building = main.get("hq_building")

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
		prog = ms.progress.get("M09", {})
	outer_secured = int(prog.get("outer", 0)) >= 1
	control_open = int(prog.get("control", 0)) >= 1
	interior_cleared = int(prog.get("interior", 0)) >= 1
	boss_down = int(prog.get("boss", 0)) >= 1

	_build_props()
	_build_terminal()
	if not outer_secured:
		_spawn_outer_guards()
	if control_open:
		# 指挥链已切断（读档回来）：终端不再可交互，标识隐藏；防爆门保持升起
		if terminal != null and is_instance_valid(terminal):
			terminal.call("mark_done")
		if term_marker != null and is_instance_valid(term_marker):
			term_marker.visible = false
		if building != null:
			building.call("open_door")
	if control_open and not interior_cleared:
		# 楼内守军还在：重新补刷一次（读档回来）
		_spawn_inner_guards()
	if interior_cleared:
		if building != null:
			building.call("unlock_stairs")
		if not boss_down:
			_spawn_floor2()
	_toast("地区指挥部 · 清掉外围守军，再切断指挥终端", Color(1.0, 0.62, 0.45))

func stop() -> void:
	var enc := _enc()
	if enc != null:
		enc.clear_tag(TAG_OUTER)
		enc.clear_tag(TAG_INNER)
		enc.clear_tag(TAG_F2)
	guards.clear()
	inner_guards.clear()
	floor2_guards.clear()
	boss = null
	if terminal != null and is_instance_valid(terminal):
		terminal.set_enabled(false)
	if term_marker != null and is_instance_valid(term_marker):
		term_marker.visible = false

# ---------------------------------------------------------------- 布景
func _build_props() -> void:
	if building == null:
		push_error("[Story] 地区指挥部主楼未生成，无法布置门前景观")
		return
	var p: Vector3 = reg.pos("regional_hq_entry")
	# 临街路障（纯装饰 + 碰撞）：门口两侧各一排，中间留出通道
	var steel := _mat(Color(0.42, 0.44, 0.47), 0.6, 0.4)
	for z in [344.0, 360.0]:
		var bp := Vector3(p.x, 0.55, z)
		_box(bp, Vector3(3.6, 1.0, 0.7), steel)
		_col(bp, Vector3(3.6, 1.0, 0.7))
	# 军管门面：盖住底商招牌，给大门留出缺口（门面在 x=12.95，门洞 z 350.3~353.7）
	var olive := _mat(Color(0.36, 0.39, 0.29), 0.82)
	var sand := _mat(Color(0.52, 0.45, 0.32), 0.95)
	for panel in [[345.25, 9.5], [358.75, 9.5]]:
		var zc: float = float(panel[0])
		var pw: float = float(panel[1])
		_box(Vector3(12.95, 3.0, zc), Vector3(0.30, 5.8, pw), olive)
		_col(Vector3(12.95, 3.0, zc), Vector3(0.30, 5.8, pw))
		_box(Vector3(12.92, 5.92, zc), Vector3(0.36, 0.22, pw), _mat(Color(0.52, 0.53, 0.48), 0.7), false)
	var sign := Label3D.new()
	sign.text = "地区指挥部\nREGIONAL COMMAND"
	sign.font_size = 54
	sign.pixel_size = 0.0072
	sign.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sign.modulate = Color(1.0, 0.42, 0.32)
	sign.outline_size = 10
	sign.outline_modulate = Color(0.0, 0.0, 0.0, 0.92)
	sign.position = Vector3(12.4, 5.4, 352.0)
	add_child(sign)
	# 沙袋墙（大门两侧）
	for z in [341.5, 345.5, 358.5, 362.5]:
		_box(Vector3(11.0, 0.45, z), Vector3(1.3, 0.9, 3.4), sand)
		_box(Vector3(11.0, 0.98, z), Vector3(1.1, 0.5, 2.8), sand)
		_col(Vector3(11.0, 0.7, z), Vector3(1.3, 1.3, 3.4))
	# 屋顶天线 + 顶部红灯：远看就知道这里是指挥节点
	var mast := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.08
	cm.bottom_radius = 0.14
	cm.height = 7.0
	mast.mesh = cm
	mast.material_override = steel
	mast.position = Vector3(16.0, 11.8, 344.0)
	add_child(mast)
	var beacon := OmniLight3D.new()
	beacon.position = Vector3(16.0, 15.4, 344.0)
	beacon.light_color = Color(1.0, 0.18, 0.14)
	beacon.light_energy = 1.1
	beacon.omni_range = 10.0
	add_child(beacon)
	# 门面投光：夜间也能看清"地区指挥部"门头
	var wash := OmniLight3D.new()
	wash.position = Vector3(10.6, 5.6, 352.0)
	wash.light_color = Color(1.0, 0.86, 0.72)
	wash.light_energy = 1.8
	wash.omni_range = 18.0
	add_child(wash)
	# 大门两侧的红色识别灯
	for z2 in [349.0, 355.0]:
		var l := OmniLight3D.new()
		l.position = Vector3(12.2, 2.6, z2)
		l.light_color = Color(1.0, 0.22, 0.18)
		l.light_energy = 0.9
		l.omni_range = 9.0
		add_child(l)

func _build_terminal() -> void:
	if terminal != null and is_instance_valid(terminal):
		return
	if not reg.has("regional_hq_control"):
		push_error("[Story] 指挥终端位置未注册")
		return
	terminal = StoryInteract.new()
	terminal.name = "HQControlTerminal"
	add_child(terminal)
	# StoryInteract 靠 player 判距离：不绑定就永远"_in_range() = false"，
	# 玩家贴到 2m 也看不到"按 E"，这是 M09 卡住的根因。
	terminal.player = player
	(terminal as Node3D).global_position = _ground(reg.pos("regional_hq_control"))
	# 屏幕朝街（-X），玩家从外环大道过来就能看见
	(terminal as Node3D).rotation.y = PI * 0.5
	terminal.call("setup", "hq_control", "切断指挥链", "terminal")
	terminal.set("radius", 5.0)
	terminal.used.connect(_on_terminal_used)
	_build_term_marker((terminal as Node3D).global_position)

## 世界内标识：门口终端只有 1.4m 高，站在街对面很容易和商铺设备看混。
## 头顶挂"指挥终端"+ 一根淡蓝光柱，切断后立刻消失。
func _build_term_marker(pos: Vector3) -> void:
	if term_marker != null and is_instance_valid(term_marker):
		return
	term_marker = Node3D.new()
	term_marker.position = pos
	add_child(term_marker)
	var lb := Label3D.new()
	lb.text = "指挥终端"
	lb.font_size = 48
	lb.pixel_size = 0.0075
	lb.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lb.modulate = Color(0.62, 0.86, 1.0)
	lb.outline_size = 9
	lb.outline_modulate = Color(0.0, 0.0, 0.0, 0.9)
	lb.position = Vector3(0.0, 2.35, 0.0)
	term_marker.add_child(lb)
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.05
	cm.bottom_radius = 0.05
	cm.height = 2.0
	cm.radial_segments = 8
	mi.mesh = cm
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.35, 0.72, 1.0, 0.4)
	m.emission_enabled = true
	m.emission = Color(0.30, 0.66, 1.0)
	m.emission_energy_multiplier = 1.8
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = m
	mi.position = Vector3(0.0, 1.15, 0.0)
	term_marker.add_child(mi)

# ---------------------------------------------------------------- 守军
func _spawn_outer_guards() -> void:
	var enc := _enc()
	if enc == null:
		return
	var base: Vector3 = reg.pos("regional_hq_entry")
	var offs := [Vector3(1.0, 0.0, -8.0), Vector3(2.4, 0.0, -2.0),
		Vector3(1.2, 0.0, 4.0), Vector3(2.6, 0.0, 9.5)]
	for off in offs:
		var pos := _ground(base + off)
		var g = enc.spawn_guard_at(pos, TAG_OUTER)
		guards.append(g)

## 楼内（一层）守军：军人 + 警察混合，全部驻防，绝不追出楼
func _spawn_inner_guards() -> void:
	if building == null or interior_cleared:
		return
	if not inner_guards.is_empty():
		return
	var enc := _enc()
	if enc == null:
		return
	for post in building.call("floor1_posts"):
		var g := _spawn_garrison(post, TAG_INNER, 0)
		if g != null:
			inner_guards.append(g)

## 二楼警卫：保护司令，驻防在指挥室与走廊
func _spawn_floor2() -> void:
	if building == null:
		return
	if not floor2_guards.is_empty():
		return
	var enc := _enc()
	if enc == null:
		return
	for post in building.call("floor2_posts"):
		var g := _spawn_garrison(post, TAG_F2, 1)
		if g != null:
			floor2_guards.append(g)
	_spawn_boss()

## 生成一名驻防守卫：驻防岗位 = 本层全部视点，绝不离开建筑
func _spawn_garrison(post: Dictionary, tag_name: String, floor_index: int) -> Node:
	var enc := _enc()
	if enc == null or building == null:
		return null
	var pos: Vector3 = post.get("pos", Vector3.ZERO)
	var g = StoryGuard.new()
	g.faction = str(post.get("faction", "military"))
	g.garrison = true
	g.garrison_posts = building.call("garrison_posts", floor_index)
	g.garrison_bounds = building.call("garrison_bounds")
	var node = enc.spawn_guard_at(pos, tag_name, 0.0, g)
	return node

func _spawn_boss() -> void:
	if boss != null and is_instance_valid(boss):
		return
	var enc := _enc()
	if enc == null or building == null:
		return
	var pos: Vector3 = building.call("commander_pos")
	var b = RegionalCommander.new()
	b.garrison = true
	b.garrison_posts = building.call("garrison_posts", 1)
	b.garrison_bounds = building.call("garrison_bounds")
	boss = enc.spawn_guard_at(pos, TAG_F2, 0.0, b)
	_boss_beacon(pos)
	_toast("指挥室有动静 · 地区司令在二楼", Color(1.0, 0.4, 0.34))

## 出场光柱：给一根 6 秒红柱定位（司令本体已自带"地区司令"头顶标识）
func _boss_beacon(pos: Vector3) -> void:
	var root := Node3D.new()
	root.position = pos
	add_child(root)
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.26
	cm.bottom_radius = 0.5
	cm.height = 10.0
	cm.radial_segments = 12
	mi.mesh = cm
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(1.0, 0.2, 0.14, 0.45)
	m.emission_enabled = true
	m.emission = Color(1.0, 0.14, 0.10)
	m.emission_energy_multiplier = 2.0
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = m
	mi.position = Vector3(0.0, 5.0, 0.0)
	root.add_child(mi)
	var tw := create_tween()
	tw.tween_interval(6.0)
	tw.tween_property(m, "albedo_color:a", 0.0, 1.0)
	tw.tween_callback(root.queue_free)

# ---------------------------------------------------------------- 事件
func _on_terminal_used(_id: String) -> void:
	if control_open:
		return
	if not outer_secured:
		_toast("外围守军还没清干净 · 终端拒绝执行", Color(1.0, 0.72, 0.45))
		return
	control_open = true
	interior_t = 0.0
	if term_marker != null and is_instance_valid(term_marker):
		term_marker.visible = false
	GameEventBus.hq_control_room_open.emit()
	_toast("指挥链已切断 · 防爆门开启，楼内守军进入战斗", Color(0.75, 1.0, 0.8))
	if building != null:
		building.call("open_door")
	_spawn_inner_guards()

func _on_outer_cleared() -> void:
	if outer_secured:
		return
	outer_secured = true
	if terminal != null and is_instance_valid(terminal):
		terminal.set("block_text", "")
	GameEventBus.hq_outer_secured.emit()
	_toast("外围已突破 · 去门口终端切断指挥链", Color(0.75, 1.0, 0.8))

## 楼内守军全灭：撤掉楼梯口路障，二楼警卫与司令登场，指引玩家上楼
func _on_interior_cleared() -> void:
	if interior_cleared:
		return
	interior_cleared = true
	GameEventBus.hq_interior_cleared.emit()
	if building != null:
		building.call("unlock_stairs")
	_toast("楼内守军已清除 · 沿南侧楼梯上二楼，司令在指挥室", Color(0.78, 1.0, 0.85))
	_spawn_floor2()

func debug_clear_outer() -> void:
	for g in guards:
		if g != null and is_instance_valid(g) and bool(g.get("alive")):
			g.call("take_hit", 99999.0)
	_on_outer_cleared()

func debug_clear_interior() -> void:
	for g in inner_guards:
		if g != null and is_instance_valid(g) and bool(g.get("alive")):
			g.call("take_hit", 99999.0)
	_on_interior_cleared()

# ---------------------------------------------------------------- 主循环
func _process(delta: float) -> void:
	if not started:
		return
	# 楼内清场兜底计时：按真实 delta 累加，不受下面 0.3s 轮询节流影响
	if control_open and not interior_cleared:
		interior_t += delta
	poll_t -= delta
	if poll_t > 0.0:
		return
	poll_t = 0.3
	# 外围清空判定：只统计本模块生成的守军
	if not outer_secured:
		if _alive_of(guards) <= 0:
			_on_outer_cleared()
	# 楼内清空判定（interior_t 在 _process 开头按真实 delta 累加）
	if not interior_cleared and control_open:
		if interior_t > 2.0 and _alive_of(inner_guards) <= 0:
			_on_interior_cleared()
	# 楼梯口还堵着：玩家走到梯脚给一句明确提示（不然只看到一排沙袋）
	if not interior_cleared and building != null and bool(building.get("stair_locked")):
		stair_hint_t -= delta
		if stair_hint_t <= 0.0 and player != null and is_instance_valid(player):
			var sp: Vector3 = reg.pos("regional_hq_stairs")
			if player.global_position.distance_to(sp) < 5.5:
				stair_hint_t = 8.0
				_toast("楼梯口被沙袋堵住 · 先清掉楼内守军", Color(1.0, 0.76, 0.42))
	# 终端提示文本
	if terminal != null and is_instance_valid(terminal) and not control_open:
		if outer_secured:
			terminal.set("block_text", "")
		else:
			terminal.set("block_text", "按 E · 先清掉外围守军（%d）" % _alive_of(guards))
	# Boss 死亡（真正的事件由 RegionalCommander 自己发）
	if boss != null and not boss_down:
		var gone := not is_instance_valid(boss) or not bool(boss.get("alive"))
		if gone:
			boss_down = true
			_toast("地区司令已被击倒 · 指挥链断裂", Color(0.72, 1.0, 0.78))

func _alive_of(list: Array) -> int:
	var n := 0
	for g in list:
		if g != null and is_instance_valid(g) and bool(g.get("alive")):
			n += 1
	return n

# ---------------------------------------------------------------- 存档
func snapshot() -> Dictionary:
	return {
		"outer": outer_secured,
		"control": control_open,
		"interior": interior_cleared,
		"boss_down": boss_down,
	}

# ---------------------------------------------------------------- 工具
func _ground(p: Vector3) -> Vector3:
	var space := get_world_3d().direct_space_state
	if space == null:
		return Vector3(p.x, 0.2, p.z)
	var q := PhysicsRayQueryParameters3D.create(Vector3(p.x, p.y + 30.0, p.z),
		Vector3(p.x, p.y - 8.0, p.z))
	q.collision_mask = 1
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return Vector3(p.x, 0.2, p.z)
	return Vector3(p.x, float(hit["position"].y) + 0.06, p.z)

func _toast(text: String, col := Color(1.0, 0.8, 0.45)) -> void:
	if player != null and is_instance_valid(player) and player.has_method("show_toast"):
		player.show_toast(text, col)

func _mat(c: Color, rough := 0.8, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

## collide=true 时顺带补碰撞体（默认 false：碰撞统一走 _col，避免重复建体）
func _box(pos: Vector3, size: Vector3, mat: Material, collide := false) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	add_child(mi)
	if collide:
		_col(pos, size)

func _col(pos: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	body.add_child(cs)
	add_child(body)
