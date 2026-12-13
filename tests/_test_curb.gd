extends SceneTree
## 路缘 / 台阶通行压力测试：不同角度、不同速度撞路缘，逐帧记录是否被卡住

var city: Node
var player: Node

func _key(code: int, pressed: bool) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = pressed
	Input.parse_input_event(e)

func _initialize() -> void:
	var packed: PackedScene = load("res://main.tscn")
	city = packed.instantiate()
	root.add_child(city)
	for i in 20:
		await process_frame
	paused = false
	var gate: Node = root.find_child("ModeGate", true, false)
	if gate != null:
		gate.queue_free()
	await process_frame
	player = city.player_node
	player.ui_lock = false

	# 三组：直角 20m/s、45° 斜切、慢速 6m/s
	await _run(Vector3(-78.0, 0.0, -46.0), Vector3(1.0, 0.0, 0.0), "PERP_FAST", 0.0)
	await _run(Vector3(-78.0, 0.0, -52.0), Vector3(1.0, 0.0, 1.0), "DIAG", 0.0)
	await _run(Vector3(-78.0, 0.0, -28.0), Vector3(1.0, 0.0, 0.0), "PERP_SLOW", 6.0)

	# 外城：环路 -> 滨河绿带
	await _run(Vector3(316.0, 0.0, 40.0), Vector3(-1.0, 0.0, 0.0), "GREENWAY", 0.0)
	print("TEST_CURB_DONE")
	quit()

func _run(start: Vector3, dir: Vector3, tag: String, force_speed: float) -> void:
	var car: Node = null
	for c in city.drivable_cars:
		if c == null or not is_instance_valid(c) or bool(c.get_meta("veh_wreck", false)):
			continue
		if not c.has_method("enter"):
			continue
		if str(c.get("veh_kind")) not in ["sedan", "sports", "jeep", "bus"]:
			continue
		if bool(c.get("driving")):
			continue
		car = c
		break
	if car == null:
		print("%s NO_CAR" % tag)
		return
	if player.current_car != null:
		player.exit_from_car(player.current_car)
		for i in 4:
			await physics_frame
	player.global_position = start + Vector3(0.0, 1.0, 0.0)
	for i in 3:
		await physics_frame
	player._enter_car(car)
	for i in 4:
		await physics_frame
	car.global_position = start
	car.velocity = Vector3.ZERO
	car.rotation.y = atan2(-dir.x, -dir.z)
	car.speed = force_speed
	_key(KEY_W, true)
	var min_speed := 99.0
	var stuck_frames := 0
	var last: Vector3 = car.global_position
	var y_max := 0.0
	if tag == "PERP_FAST":
		car.step_lifts = 0
	for i in 150:
		await physics_frame
		var p: Vector3 = car.global_position
		if tag == "PERP_FAST" and i < 46 and i % 3 == 0:
			print("  f%02d x=%.2f y=%.2f sp=%.1f floor=%s lifts=%d" % [
				i, p.x, p.y, car.speed, str(car.is_on_floor()), car.step_lifts])
		var moved := Vector2(p.x - last.x, p.z - last.z).length()
		if i > 10 and moved < 0.01:
			stuck_frames += 1
		min_speed = minf(min_speed, absf(car.speed))
		y_max = maxf(y_max, p.y)
		last = p
	_key(KEY_W, false)
	for i in 4:
		await physics_frame
	var p2: Vector3 = car.global_position
	print("%s kind=%s start=%s end=%s d=%.1f y_max=%.2f stuck=%d min_speed=%.1f" % [
		tag, String(car.get("veh_kind")), str(start.snappedf(0.1)), str(p2.snappedf(0.1)),
		Vector2(p2.x - start.x, p2.z - start.z).length(), y_max, stuck_frames, min_speed])
	# 挡住车的是什么？从车头往前打一条射线
	var sp2: PhysicsDirectSpaceState3D = city.get_world_3d().direct_space_state
	var fw: Vector3 = -car.global_transform.basis.z
	var o: Vector3 = car.global_position + Vector3(0.0, 0.6, 0.0) + fw * (2.0)
	var q2 := PhysicsRayQueryParameters3D.create(o, o + fw * 6.0)
	q2.collision_mask = 1
	q2.exclude = [car.get_rid()]
	var h2 := sp2.intersect_ray(q2)
	if h2.is_empty():
		print("  BLOCKER none")
	else:
		var col: Object = h2["collider"]
		var hp2: Vector3 = h2["position"]
		var qd := PhysicsRayQueryParameters3D.create(Vector3(hp2.x, 40.0, hp2.z),
			Vector3(hp2.x, -3.0, hp2.z))
		qd.collision_mask = 1
		var hd := sp2.intersect_ray(qd)
		var top := -99.0
		if not hd.is_empty():
			top = float(hd["position"].y)
		print("  BLOCKER %s name=%s pos=%s at=%s top=%.2f" % [
			col.get_class(), col.name, str(col.global_position.snappedf(0.1)),
			str(hp2.snappedf(0.1)), top])
	player.exit_from_car(car)
	for i in 4:
		await physics_frame
