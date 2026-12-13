extends SceneTree
## 坦克追猎体检（无头）—— M10 三个回归点
## ---------------------------------------------------------------------------
##   A) 坦克是否朝玩家直冲：量化"左右摇摆"
##      - 路径效率 = 实际路程 / 直线距离（>1.6 就是绕来绕去）
##      - 朝向翻转次数（相对玩家的左右误差变号，>2 次就是抽头）
##      - 末段距离必须明显缩短（真的要压上来）
##   B) 玩家开车时，剧情触发区是否跟着车走
##      （人留在上车的地方 → 开车过桥永远触发不了）
##   C) M10 全链路：上车 → 桥头 → 桥面 → 安全区 → tank_bridge_escape
##
## 用法：
##   Godot_v4.7-stable_win64_console.exe --headless --path . \
##     --script res://scripts/_test_tank_chase.gd

const PursuitTank = preload("res://scripts/story/PursuitTank.gd")
const StoryTrigger = preload("res://scripts/story/StoryTrigger.gd")

var city: Node
var player: Node
var boot: Node
var world: Node
var reg: Node
var bus: Node

var fails := 0
var checks := 0

func _ok(cond: bool, tag: String) -> void:
	checks += 1
	if cond:
		print("PASS  " + tag)
	else:
		fails += 1
		print("FAIL  " + tag)

func _initialize() -> void:
	var packed: PackedScene = load("res://main.tscn")
	city = packed.instantiate()
	root.add_child(city)
	for i in 25:
		await process_frame
	paused = false
	player = city.player_node
	player.ui_lock = false
	boot = city.get("story_boot")
	world = boot.get("world")
	reg = world.get("reg")
	bus = root.get_node_or_null("GameEventBus")
	# 语义位置注册（正常由 _start_story 调用）
	world.call("register_locations")
	# 这一轮只测剧情触发，不测通缉：把警局调度停掉，免得刷一堆警车干扰
	var hq = city.get_node_or_null("PoliceHQ")
	if hq != null:
		hq.set("process_mode", Node.PROCESS_MODE_DISABLED)

	await _test_chase()
	await _test_trigger_follows_car()
	await _test_m10_chain()

	print("TANK_DONE checks=%d fails=%d" % [checks, fails])
	quit()

# ---------------------------------------------------------------- A 追击质量
func _test_chase() -> void:
	# 玩家站在外环大道轴线上（正南方向），坦克从南边开过来
	var target := Vector3(0.0, 0.3, 320.0)
	player.global_position = target
	var tank := PursuitTank.new()
	city.add_child(tank)
	tank.call("setup", city, player)
	tank.global_position = Vector3(0.0, 0.1, 400.0)
	tank.rotation.y = PI

	var prev: Vector3 = tank.global_position
	var traveled := 0.0
	var flip := 0
	var last_sign := 0
	var samples: Array = []
	var t0 := Time.get_ticks_msec()
	var d0 := tank.global_position.distance_to(target)
	for i in 660:
		player.global_position = target
		player.set("hp", 100.0)
		await process_frame
		var p: Vector3 = tank.global_position
		traveled += Vector2(p.x - prev.x, p.z - prev.z).length()
		prev = p
		# 相对玩家的左右误差符号：变号 = 抽头
		var to_t := Vector2(target.x - p.x, target.z - p.z)
		if to_t.length() > 5.0:
			var fwd := Vector2(sin(tank.rotation.y), cos(tank.rotation.y))
			var cross := fwd.cross(to_t.normalized())
			var s := 0
			if cross > 0.15:
				s = 1
			elif cross < -0.15:
				s = -1
			if s != 0:
				if last_sign != 0 and s != last_sign:
					flip += 1
				last_sign = s
		if i % 60 == 0:
			samples.append("      t=%5.1fs pos=(%6.1f,%6.1f) yaw=%5.2f d=%5.1f" % [
				float(Time.get_ticks_msec() - t0) / 1000.0, p.x, p.z, tank.rotation.y,
				Vector2(p.x - target.x, p.z - target.z).length()])
	var dend: float = Vector2(tank.global_position.x - target.x,
		tank.global_position.z - target.z).length()
	var straight: float = Vector2(tank.global_position.x - 0.0,
		tank.global_position.z - 400.0).length()
	var ratio := traveled / maxf(1.0, straight)
	print("CHASE  d0=%.1f dend=%.1f traveled=%.1f straight=%.1f ratio=%.2f flip=%d" % [
		d0, dend, traveled, straight, ratio, flip])
	for s in samples:
		print(str(s))
	_ok(flip <= 2, "CHASE heading flips <= 2 (got %d)" % flip)
	_ok(ratio <= 1.45, "CHASE path efficiency <= 1.45 (got %.2f)" % ratio)
	_ok(dend < d0 - 25.0, "CHASE closed in: %.1f -> %.1f" % [d0, dend])
	tank.queue_free()

# ---------------------------------------------------------------- B 触发区跟车
func _make_drive_car(pos: Vector3) -> Node3D:
	var car := CharacterBody3D.new()
	car.set_script(load("res://scripts/Car.gd"))
	car.set("veh_kind", "jeep")
	car.set("veh_brand", 0)
	car.position = pos
	city.add_child(car)
	var dl = city.get("drivable_cars")
	if dl != null:
		dl.append(car)
	return car

func _test_trigger_follows_car() -> void:
	var spot := Vector3(0.0, 2.5, 322.0)
	var tr := StoryTrigger.new()
	world.add_child(tr)
	tr.setup("tank_bridge_entry", spot, Vector3(28.0, 14.0, 22.0), player)
	var fired := [false]
	tr.triggered.connect(func(_id: String) -> void: fired[0] = true)

	# 人站在触发区外（上车的地方），车开进触发区
	player.global_position = Vector3(0.0, 0.3, 396.0)
	var car := _make_drive_car(Vector3(0.0, 0.12, 396.0))
	player.call("_enter_car", car)
	for i in 40:
		car.global_position = spot
		player.set("hp", 100.0)
		await process_frame
	_ok(fired[0], "TRIGGER follows the car (人在车里也能进触发区)")
	player.call("exit_from_car", car)
	await process_frame
	car.queue_free()
	tr.queue_free()

	# 对照组：人自己走进触发区（没车）也要能触发
	var tr2 := StoryTrigger.new()
	world.add_child(tr2)
	tr2.setup("tank_bridge_entry_walk", spot, Vector3(28.0, 14.0, 22.0), player)
	var fired2 := [false]
	tr2.triggered.connect(func(_id: String) -> void: fired2[0] = true)
	for i in 30:
		player.global_position = spot
		player.set("hp", 100.0)
		await process_frame
	_ok(fired2[0], "TRIGGER fires on foot too")
	tr2.queue_free()

# ---------------------------------------------------------------- C 全链路
func _test_m10_chain() -> void:
	var escaped := [false]
	if bus != null:
		bus.connect("tank_bridge_escape", func(_id: String) -> void: escaped[0] = true)
	world.module_action("tank", "start")
	var chase = world.get("tank")
	var tank = chase.get("tank")
	var escape_car = chase.get("escape_car")
	_ok(tank != null and is_instance_valid(tank), "M10 tank spawned")
	_ok(escape_car != null and is_instance_valid(escape_car), "M10 escape car spawned")
	var wps = chase.get("waypoints")
	_ok(wps != null and wps.size() == 2,
		"M10 waypoint beacons built (got %d)" % (wps.size() if wps != null else -1))
	if tank == null or escape_car == null:
		return

	# 上车（人留在原地）
	var start_pos: Vector3 = escape_car.global_position
	player.global_position = start_pos + Vector3(2.0, 0.0, 0.0)
	var car: Node = city.call("nearest_enterable_car", player.global_position, 8.0)
	_ok(car != null and is_instance_valid(car), "M10 escape car convertible")
	if car == null:
		return
	player.call("_enter_car", car)

	# 沿着南桥一路开：桥头 → 桥面 → 安全区
	var route := [
		Vector3(0.0, 0.12, 322.0),
		Vector3(0.0, 0.12, 282.0),
		Vector3(0.0, 5.3, 240.0),
		Vector3(0.0, 5.3, 200.0),
		Vector3(0.0, 0.12, 176.0),
		Vector3(0.0, 0.12, 148.0),
	]
	for wp in route:
		for i in 26:
			(car as Node3D).global_position = wp
			player.set("hp", 100.0)
			# 坦克不许开火：这一段只测"能不能触发"
			if tank != null and is_instance_valid(tank):
				tank.set("fire_cd", 99.0)
				tank.set("state", 3)
			await process_frame
	var st := str(chase.call("debug_state"))
	print("M10    state=%s escaped_event=%s" % [st, str(escaped[0])])
	_ok(escaped[0], "M10 bridge escape fired (开车过桥能完成任务)")
