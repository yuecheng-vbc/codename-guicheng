extends Node3D
## 深夜登岛（M12）—— DockMission
## ---------------------------------------------------------------------------
## 计划 STORY-12：
## - 复用河边既有码头/游艇（River.gd 的 pier + Yacht），只在岸上加装码头终端与守卫。
## - 三段：清掉码头守军 → 码头终端解除封锁（dock_secured）→ 登船（mission_boat_boarded）。
## - 登船后走"不超过数秒的短转场"：黑幕 + 传送 + 黑幕淡出，抵达岛屿海岸（island_landfall）。
## - 船不要求水动力模拟；岛屿是独立区域（同场景远区），不扩建常驻城市。

const StoryInteract = preload("res://scripts/story/StoryInteract.gd")

const DOCK_ID := "dock_01"
const BOAT_ID := "mission_boat"
const GUARD_TAG := "dock_guard"

var main: Node
var player: Node
var world: Node
var reg: Node
var boot: Node

var started := false
var secured := false
var transit := false
var guards: Array = []
var console: Node3D = null
var boat: Node3D = null
var poll_t := 0.0
var built := false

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

# ---------------------------------------------------------------- 开始
func start() -> void:
	if started:
		return
	started = true
	if not reg.has("dock_entry"):
		push_error("[Story] 码头位置未注册")
		return
	var prog: Dictionary = {}
	var ms := _missions()
	if ms != null:
		prog = ms.progress.get("M12", {})
	secured = int(prog.get("dock", 0)) >= 1
	_build_props()
	var comp = world.get("companion") if world != null else null
	if comp != null and comp.has_method("place_at"):
		comp.call("place_at", reg.pos("dock_entry") + Vector3(-3.0, 0.2, 4.0), false)
	_build_console()
	_build_boat_interact()
	if not secured:
		_spawn_guards()
	else:
		if console != null and is_instance_valid(console):
			console.call("mark_done")
		if boat != null and is_instance_valid(boat):
			boat.set("block_text", "")
	_toast("码头 · 清掉守军，用终端解除封锁", Color(1.0, 0.62, 0.45))

func stop() -> void:
	if console != null and is_instance_valid(console):
		console.set_enabled(false)
	# 船保持可用：通关后玩家从岛上回城，仍能再次登船回岛（重复事件对后续任务无害）
	var enc := _enc()
	if enc != null:
		enc.clear_tag(GUARD_TAG)
	guards.clear()

# ---------------------------------------------------------------- 布景
func _build_props() -> void:
	if built:
		return
	built = true
	var p: Vector3 = reg.pos("dock_entry")
	var wood := _mat(Color(0.34, 0.24, 0.15), 0.95)
	var steel := _mat(Color(0.36, 0.38, 0.40), 0.55, 0.4)
	var crate := _mat(Color(0.30, 0.24, 0.15), 0.95)
	# 岸上的集装箱与木箱：给码头一个可读的"被占领"状态
	_box(p + Vector3(2.0, 1.2, -9.0), Vector3(4.4, 2.4, 2.4),
		_mat(Color(0.22, 0.30, 0.34), 0.8, 0.2))
	_col(p + Vector3(2.0, 1.2, -9.0), Vector3(4.4, 2.4, 2.4))
	for i in 3:
		_box(p + Vector3(1.2 + float(i) * 1.2, 0.5, 9.0 + float(i) * 0.6),
			Vector3(1.0, 1.0, 1.0), crate)
	# 系缆桩与码头灯
	for sz in [-4.0, 4.0]:
		var boll := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.16
		cm.bottom_radius = 0.2
		cm.height = 0.6
		boll.mesh = cm
		boll.material_override = steel
		boll.position = p + Vector3(6.0, 0.45, sz)
		add_child(boll)
	var lamp := OmniLight3D.new()
	lamp.position = p + Vector3(4.0, 5.0, 0.0)
	lamp.light_color = Color(1.0, 0.86, 0.62)
	lamp.light_energy = 1.2
	lamp.omni_range = 14.0
	add_child(lamp)

func _build_console() -> void:
	if console != null and is_instance_valid(console):
		return
	console = StoryInteract.new()
	console.name = "DockConsole"
	console.player = player   # 不绑定玩家 → 距离判定永远失败，按 E 没反应
	add_child(console)
	(console as Node3D).global_position = reg.pos("dock_console")
	console.call("setup", "dock_control", "解除码头封锁", "console")
	console.used.connect(_on_console_used)
	console.set("block_text", "" if secured else "按 E · 先清掉码头守军")

func _build_boat_interact() -> void:
	if boat != null and is_instance_valid(boat):
		return
	boat = StoryInteract.new()
	boat.name = "MissionBoatBoarding"
	boat.player = player
	add_child(boat)
	(boat as Node3D).global_position = reg.pos("dock_boat_boarding")
	boat.call("setup", "mission_boat", "登船前往海岛", "pedestal")
	boat.set("radius", 6.0)
	boat.used.connect(_on_boat_used)
	boat.set("block_text", "" if secured else "按 E · 先解除码头封锁")

func _spawn_guards() -> void:
	var enc := _enc()
	if enc == null:
		return
	var base: Vector3 = reg.pos("dock_entry")
	var offs := [Vector3(0.0, 0.0, -6.0), Vector3(2.5, 0.0, 0.0),
		Vector3(1.5, 0.0, 6.0), Vector3(5.0, 0.0, 10.0)]
	for off in offs:
		var g = enc.spawn_guard_at(_ground(base + off), GUARD_TAG)
		guards.append(g)

# ---------------------------------------------------------------- 事件
func _on_console_used(_id: String) -> void:
	if secured:
		return
	secured = true
	GameEventBus.dock_secured.emit(DOCK_ID)
	if boat != null and is_instance_valid(boat):
		boat.set("block_text", "")
	_toast("码头封锁已解除 · 登船前往海岛", Color(0.75, 1.0, 0.8))

func _on_boat_used(_id: String) -> void:
	if not secured:
		_toast("先解除码头封锁", Color(1.0, 0.72, 0.45))
		return
	if transit:
		return
	transit = true
	GameEventBus.mission_boat_boarded.emit(BOAT_ID)
	await _transit()

func _transit() -> void:
	if player == null or not is_instance_valid(player):
		return
	player.set("ui_lock", true)
	if player.has_method("show_toast"):
		player.show_toast("登船 · 沿航道驶向私人岛", Color(0.8, 0.9, 1.0))
	world.call("fade_out", 0.6)
	await get_tree().create_timer(0.75).timeout
	# 转场：直接把玩家放到岛屿海岸（岛屿几何在 StoryWorld 初始化时已建好）
	var land: Vector3 = reg.pos("island_landing")
	player.global_position = land
	player.velocity = Vector3.ZERO
	var mm = player.get("minimap")
	if mm != null and is_instance_valid(mm) and mm.has_method("set_island_mode"):
		mm.call("set_island_mode", true)
	var comp = world.get("companion") if world != null else null
	if comp != null and comp.has_method("place_at"):
		comp.call("place_at", land + Vector3(3.0, 0.0, 2.0), false)
	await get_tree().create_timer(0.35).timeout
	world.call("fade_in", 0.8)
	await get_tree().create_timer(0.55).timeout
	player.set("ui_lock", false)
	GameEventBus.island_landfall.emit("island_shore")
	transit = false
	if player.has_method("show_toast"):
		player.show_toast("已抵达私人岛海岸 · 别墅在山坡上", Color(0.8, 0.92, 1.0))

# ---------------------------------------------------------------- 主循环
func _process(delta: float) -> void:
	if not started:
		return
	if not secured:
		poll_t -= delta
		if poll_t <= 0.0:
			poll_t = 0.3
			var alive := 0
			for g in guards:
				if g != null and is_instance_valid(g) and bool(g.get("alive")):
					alive += 1
			if alive <= 0:
				if console != null and is_instance_valid(console):
					console.set("block_text", "")
				_toast("码头守军已清空 · 去终端解除封锁", Color(1.0, 0.8, 0.45))

# ---------------------------------------------------------------- 调试
func debug_secure() -> void:
	for g in guards:
		if g != null and is_instance_valid(g) and bool(g.get("alive")):
			g.call("take_hit", 99999.0)
	_on_console_used("debug")

func debug_board() -> void:
	secured = true
	_on_boat_used("debug")

func debug_landfall() -> void:
	if player != null and is_instance_valid(player):
		player.global_position = reg.pos("island_landing")
		player.velocity = Vector3.ZERO
	GameEventBus.island_landfall.emit("island_shore")

func debug_state() -> String:
	return "started=%s secured=%s transit=%s guards=%d" % [
		str(started), str(secured), str(transit), guards.size()]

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
