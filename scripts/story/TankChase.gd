extends Node3D
## 铁甲追猎（M10）—— TankChase
## ---------------------------------------------------------------------------
## 计划 STORY-11 / 7.3：指定桥梁三段判定
##   entered_bridge_id → crossed_span → arrived_safe_exit，三者齐备才 tank_bridge_escape。
## - 坦克从地区指挥部外的道路出现，沿路网追击（PursuitTank 自己处理移动/开火）。
## - 任务开始时在指挥部旁准备一辆逃生车（步行也能过桥，但有车更符合"别硬拼"）。
## - 过桥后：坦克 BRIDGE_STOP、取消未命中炮弹、清六星、发事件。
## - 玩家飞走不算过桥；只有进入桥面并从安全侧出口离开才算。

const PursuitTank = preload("res://scripts/story/PursuitTank.gd")
const StoryTrigger = preload("res://scripts/story/StoryTrigger.gd")

const BRIDGE_ID := "south_bridge"
const TAG := "tank_escape"
const CATCHUP_DIST := 320.0
const CATCHUP_TIME := 14.0

var main: Node
var player: Node
var world: Node
var reg: Node
var boot: Node

var tank: Node = null
var started := false
var escaped := false
var restart_wait := false
var entered := false
var crossed := false
var triggers: Array = []
var waypoints: Array = []
var escape_car: Node3D = null
var lost_t := 0.0
var poll_t := 0.0

func setup(m: Node, p: Node, w: Node, registry: Node, b: Node) -> void:
	main = m
	player = p
	world = w
	reg = registry
	boot = b

func _missions() -> Node:
	return boot.get("missions") if boot != null else null

# ---------------------------------------------------------------- 开始
func start() -> void:
	if started:
		return
	started = true
	restart_wait = false
	var prog: Dictionary = {}
	var ms := _missions()
	if ms != null:
		prog = ms.progress.get("M10", {})
	if int(prog.get("escape", 0)) >= 1:
		escaped = true
		return
	_spawn_tank()
	_spawn_escape_car()
	_build_triggers()
	_build_waypoints()
	_hold_wanted()
	GameEventBus.tank_chase_started.emit("pursuit_tank")
	_toast("装甲单位出动 · 别硬拼，上车往南桥跑！", Color(1.0, 0.34, 0.26))

func stop() -> void:
	restart_wait = false
	if tank != null and is_instance_valid(tank) and tank.has_method("bridge_stop"):
		tank.call("bridge_stop")
	for t in triggers:
		if t != null and is_instance_valid(t):
			t.queue_free()
	triggers.clear()
	_clear_waypoints()
	_set_marker("")

## 玩家死亡：中止追击并清掉坦克；等玩家回到地区指挥部附近再重新开始
func abort() -> void:
	if tank != null and is_instance_valid(tank):
		tank.queue_free()
	tank = null
	for t in triggers:
		if t != null and is_instance_valid(t):
			t.queue_free()
	triggers.clear()
	_clear_waypoints()
	_set_marker("")
	started = false
	escaped = false
	entered = false
	crossed = false
	restart_wait = true
	lost_t = 0.0

# ---------------------------------------------------------------- 生成
func _spawn_tank() -> void:
	if tank != null and is_instance_valid(tank):
		return
	if not reg.has("tank_spawn_road"):
		push_error("[Story] 坦克出生道路未注册")
		return
	var p: Vector3 = reg.pos("tank_spawn_road")
	tank = PursuitTank.new()
	tank.name = "PursuitTank"
	add_child(tank)
	tank.call("setup", main, player)
	(tank as Node3D).global_position = Vector3(p.x, 0.1, p.z)
	(tank as Node3D).rotation.y = PI

func _spawn_escape_car() -> void:
	if escape_car != null and is_instance_valid(escape_car):
		return
	if not reg.has("tank_escape_vehicle"):
		return
	var p: Vector3 = reg.pos("tank_escape_vehicle")
	var car: Node3D = main.call("_make_car", Color(0.18, 0.36, 0.52), "jeep")
	car.position = Vector3(p.x, 0.12, p.z)
	car.rotation.y = PI * 0.5
	add_child(car)
	main.call("register_parked_car", car, Color(0.18, 0.36, 0.52), false)
	escape_car = car

func _build_triggers() -> void:
	if reg.has("tank_escape_bridge_entry"):
		triggers.append(_make_trigger("tank_bridge_entry", reg.pos("tank_escape_bridge_entry"),
			Vector3(28.0, 14.0, 22.0), _on_bridge_entry))
	if reg.has("tank_escape_bridge_span"):
		triggers.append(_make_trigger("tank_bridge_span", reg.pos("tank_escape_bridge_span"),
			Vector3(28.0, 16.0, 96.0), _on_bridge_span))
	if reg.has("tank_escape_bridge_safe_exit"):
		triggers.append(_make_trigger("tank_bridge_safe", reg.pos("tank_escape_bridge_safe_exit"),
			Vector3(30.0, 18.0, 28.0), _on_bridge_safe))

func _make_trigger(id: String, pos: Vector3, size: Vector3, cb: Callable) -> Node:
	var tr := StoryTrigger.new()
	tr.name = "TankTrigger_" + id
	add_child(tr)
	tr.setup(id, pos, size, player)
	tr.triggered.connect(cb)
	return tr

# ---------------------------------------------------------------- 世界路点
## "逃过大桥"必须有能看见、能开到的落点：小地图只有一个点，
## 玩家在高速公路上根本不知道往哪拐。这里在桥头与安全区各立一根光柱 + 文字。
func _build_waypoints() -> void:
	_waypoint("tank_escape_bridge_entry", "南桥 · 上桥", Color(1.0, 0.72, 0.34))
	_waypoint("tank_escape_bridge_safe_exit", "安全区 · 甩掉坦克", Color(0.46, 0.88, 1.0))

func _waypoint(loc_id: String, text: String, col: Color) -> void:
	if not reg.has(loc_id):
		return
	var p: Vector3 = reg.pos(loc_id)
	var root := Node3D.new()
	root.name = "Waypoint_" + loc_id
	root.position = Vector3(p.x, 0.05, p.z)
	add_child(root)
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.7
	cm.bottom_radius = 1.3
	cm.height = 11.0
	cm.radial_segments = 14
	mi.mesh = cm
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(col.r, col.g, col.b, 0.34)
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = 1.6
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = m
	mi.position = Vector3(0.0, 5.5, 0.0)
	root.add_child(mi)
	var lb := Label3D.new()
	lb.text = text
	lb.font_size = 52
	lb.pixel_size = 0.016      # 远处也要看得清：字高约 0.8m
	lb.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lb.modulate = col
	lb.outline_size = 11
	lb.outline_modulate = Color(0.0, 0.0, 0.0, 0.9)
	lb.position = Vector3(0.0, 12.0, 0.0)
	root.add_child(lb)
	var lt := OmniLight3D.new()
	lt.light_color = col
	lt.light_energy = 1.3
	lt.omni_range = 16.0
	lt.position = Vector3(0.0, 3.0, 0.0)
	root.add_child(lt)
	waypoints.append(root)

func _clear_waypoints() -> void:
	for w in waypoints:
		if w != null and is_instance_valid(w):
			w.queue_free()
	waypoints.clear()

## 改小地图指向（跨桥途中指向安全区，别一直指着桥头）
func _set_marker(loc_id: String) -> void:
	var ms = boot.get("missions") if boot != null else null
	if ms != null and ms.has_method("set_marker_override"):
		ms.call("set_marker_override", loc_id)

# ---------------------------------------------------------------- 判定
func _on_bridge_entry(_id: String) -> void:
	entered = true
	_toast("已进入南桥桥面 · 冲过去就安全了", Color(0.72, 0.92, 1.0))
	_set_marker("tank_escape_bridge_safe_exit")

func _on_bridge_span(_id: String) -> void:
	if not entered:
		return
	crossed = true

func _on_bridge_safe(_id: String) -> void:
	if not entered or not crossed:
		return
	_finish()

func _finish() -> void:
	if escaped:
		return
	escaped = true
	_set_marker("")
	if tank != null and is_instance_valid(tank) and tank.has_method("bridge_stop"):
		tank.call("bridge_stop")
	if player != null and is_instance_valid(player):
		player.set("wanted", 0)
		player.set("wanted_cd", 0.0)
		if player.has_method("_update_wanted_hud"):
			player.call("_update_wanted_hud")
	GameEventBus.tank_bridge_escape.emit(BRIDGE_ID)
	_toast("坦克停在桥头 · 它不敢再追了", Color(0.72, 1.0, 0.78))

# ---------------------------------------------------------------- 六星维持 / 防丢
func _hold_wanted() -> void:
	if player == null or not is_instance_valid(player):
		return
	if int(player.get("wanted_max")) < 6:
		player.set("wanted_max", 6)
	if int(player.get("wanted")) != 6:
		player.set("wanted", 6)
		if player.has_method("_update_wanted_hud"):
			player.call("_update_wanted_hud")
	player.set("wanted_cd", 180.0)

func _process(delta: float) -> void:
	if not started:
		if restart_wait and _should_restart():
			start()
		return
	if escaped:
		return
	_hold_wanted()
	if tank == null or not is_instance_valid(tank):
		return
	var d := float(tank.call("dist_to_player"))
	if d > CATCHUP_DIST:
		lost_t += delta
		if lost_t >= CATCHUP_TIME:
			lost_t = 0.0
			# 玩家飞走/跑太远：在视野外的道路节点重新部署（计划 7.2）
			if main != null and main.has_method("_police_spawn_point"):
				var p: Vector3 = main.call("_police_spawn_point")
				(tank as Node3D).global_position = Vector3(p.x, 0.1, p.z)
	else:
		lost_t = 0.0
	poll_t -= delta
	if poll_t <= 0.0:
		poll_t = 1.0
		# 兜底日志：坦克被卡住超过 20 秒时提示（不自动瞬移，避免破坏演出）
		if d < 8.0 and not bool(tank.get("stopped")):
			pass

## 回到地区指挥部/坦克出生道路（约 120m 内）才重新开始
func _should_restart() -> bool:
	if escaped or started:
		return false
	var ms = boot.get("missions") if boot != null else null
	if ms == null or str(ms.get("current")) != "M10":
		return false
	if player == null or not is_instance_valid(player):
		return false
	var p: Vector3 = (player as Node3D).global_position
	for loc in ["regional_hq_entry", "tank_spawn_road"]:
		if not reg.has(str(loc)):
			continue
		var c: Vector3 = reg.pos(str(loc))
		if Vector2(p.x - c.x, p.z - c.z).length() < 120.0:
			return true
	return false

func debug_state() -> String:
	var st := "none"
	if tank != null and is_instance_valid(tank) and tank.has_method("debug_state"):
		st = str(tank.call("debug_state"))
	return "started=%s escaped=%s entered=%s crossed=%s tank=%s" % [
		str(started), str(escaped), str(entered), str(crossed), st]

func debug_escape() -> void:
	entered = true
	crossed = true
	_finish()

func snapshot() -> Dictionary:
	return {"escaped": escaped, "entered": entered, "crossed": crossed}

func _toast(text: String, col := Color(1.0, 0.8, 0.45)) -> void:
	if player != null and is_instance_valid(player) and player.has_method("show_toast"):
		player.show_toast(text, col)
