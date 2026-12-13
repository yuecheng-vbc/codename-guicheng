extends SceneTree
## 驾驶鼠标视角：只转镜头、不改车头；松手后自动回正
var city: Node
var car
var cam: Camera3D
var fails := 0
var checks := 0

func _ok(c: bool, tag: String) -> void:
	checks += 1
	if c:
		print("PASS  " + tag)
	else:
		fails += 1
		print("FAIL  " + tag)

func _initialize() -> void:
	city = load("res://main.tscn").instantiate()
	root.add_child(city)
	for i in 25:
		await process_frame
	paused = false
	for c in city.get("drivable_cars"):
		if c != null and str(c.get("veh_kind")) == "sedan":
			car = c
			break
	var p = city.get("player_node")
	car.global_position = Vector3(-600.0, 0.6, -866.0)
	car.rotation.y = -PI * 0.5
	car.call("enter", p)
	cam = car.get("cam")
	for i in 20:
		await process_frame
	var yaw0: float = car.rotation.y

	# 1) 直接调 cam_look：镜头绕到侧面，车头不动
	car.call("cam_look", Vector2(300.0, 0.0))
	await create_timer(0.35).timeout
	var off: float = float(car.get("cam_yaw_off"))
	_ok(off < -0.3, "mouse right orbits camera  cam_yaw_off=%.2f" % off)
	_ok(absf(angle_difference(yaw0, car.rotation.y)) < 0.02,
		"car heading unchanged by look")
	var rel: Vector3 = cam.global_position - car.global_position
	rel.y = 0.0
	var side := rel.dot(car.global_transform.basis.x)
	_ok(absf(side) > 2.0, "camera moved to the side  lateral=%.1f" % side)

	# 2) 俯仰：鼠标下移 → 镜头抬高
	var y_before: float = cam.global_position.y
	car.call("cam_look", Vector2(0.0, 260.0))
	await create_timer(0.4).timeout
	_ok(cam.global_position.y > y_before + 0.5,
		"mouse down raises camera  dy=%.2f" % (cam.global_position.y - y_before))

	# 3) 松手开车 3 秒后自动回正（用真实计时，headless 帧率不可控）
	var t_end := Time.get_ticks_msec() + 3000
	while Time.get_ticks_msec() < t_end:
		car.set("speed", 20.0)
		await create_timer(0.05).timeout
	_ok(absf(float(car.get("cam_yaw_off"))) < 0.12,
		"auto recenter while driving  off=%.2f" % float(car.get("cam_yaw_off")))

	# 4) 玩家输入通路：驾驶中 MOUSE_MOTION 应该转镜头而不是转人
	var before: float = float(car.get("cam_yaw_off"))
	var py: float = p.rotation.y
	var ev := InputEventMouseMotion.new()
	ev.relative = Vector2(120.0, 0.0)
	car.call("_input", ev)
	await process_frame
	_ok(absf(float(car.get("cam_yaw_off")) - before) > 0.1,
		"player input drives car look  off=%.2f" % float(car.get("cam_yaw_off")))
	_ok(absf(angle_difference(py, p.rotation.y)) < 0.001,
		"player body not rotated while driving")
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	print("CARLOOK_DONE checks=%d fails=%d" % [checks, fails])
	quit()
