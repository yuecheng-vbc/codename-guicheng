extends SceneTree
## 直升机攻击自检：自由俯仰 + WYSIWYG + 连发 + 锁定跟踪导弹

func _press_mouse(idx: int, pressed: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = idx
	e.pressed = pressed
	Input.parse_input_event(e)

func _initialize() -> void:
	var packed: PackedScene = load("res://main.tscn")
	var city: Node = packed.instantiate()
	root.add_child(city)
	for i in 16:
		await process_frame

	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var player: Node = city.player_node
	var heli: Node3D = city.station.heli
	player.global_position = heli.global_position + Vector3(2.2, -0.3, 0.0)
	for i in 8:
		await physics_frame
	player._try_enter_car()
	await process_frame
	print("IN_HELI= ", player.current_heli != null, " HUD_VIS= ", heli.hud_layer.visible,
		" WALK_CROSS= ", player.crosshair.visible)

	# 悬停 city 上空，大角度俯视
	heli.global_position = Vector3(0.0, 30.0, 0.0)
	heli.rotation.y = 0.0
	heli.velocity = Vector3.ZERO
	heli.cam_pitch = -0.75
	for i in 50:
		await physics_frame

	# ---- WYSIWYG：准星落点 vs 相机射线落点一致，且能对准移过去的静止车 ----
	var aim0: Dictionary = heli._aim_point()
	print("AIM0 kind= ", aim0["kind"], " pos= ", Vector3(aim0["pos"]).snappedf(0.1))
	var car_node: Node3D = null
	for rec in city.parked_cars:
		var n: Node3D = rec["node"]
		if n != null and is_instance_valid(n):
			car_node = n
			break
	# 把路边车挪到准星落点
	car_node.global_position = Vector3(Vector3(aim0["pos"]).x, 0.05, Vector3(aim0["pos"]).z)
	await physics_frame
	await physics_frame
	var aim1: Dictionary = heli._aim_point()
	print("AIM1 kind= ", aim1["kind"], " is_that_car= ", aim1["node"] == car_node,
		" d= ", snappedf(float(aim1["d"]), 0.1))

	# ---- 锁定 ----
	for i in 30:
		await physics_frame
	print("LOCK kind= ", heli.lock_kind, " node_is_car= ", heli.lock_node == car_node,
		" OK= ", heli.lock_t >= heli.LOCK_TIME)

	# ---- 按住左键连发 1.2 秒：车被打 ----
	_press_mouse(MOUSE_BUTTON_LEFT, true)
	for i in 80:
		await physics_frame
	_press_mouse(MOUSE_BUTTON_LEFT, false)
	for i in 4:
		await process_frame
	var vrec = city._vehicle_of(car_node)
	print("AUTO released= ", not heli.mg_trigger, " wreck= ", (vrec.wreck if vrec != null else "n/a"),
		" hp= ", (snappedf(vrec.hp, 1) if vrec != null else "n/a"))

	# ---- 锁定导弹：掉头 90°，在完全不同的方向选一辆静止车 ----
	var car2: Node3D = null
	for rec in city.parked_cars:
		var n2: Node3D = rec["node"]
		if n2 != null and is_instance_valid(n2) and n2 != car_node:
			car2 = n2
			break
	heli.rotation.y = PI * 0.5
	heli.cam_pitch = -0.75
	for i in 50:
		await physics_frame
	var aim2: Dictionary = heli._aim_point()
	print("AIM2 kind= ", aim2["kind"], " pos= ", Vector3(aim2["pos"]).snappedf(0.1))
	car2.global_position = Vector3(Vector3(aim2["pos"]).x, 0.05, Vector3(aim2["pos"]).z)
	for i in 30:
		await physics_frame
	print("LOCK2 kind= ", heli.lock_kind, " node_is_car2= ", heli.lock_node == car2,
		" OK= ", heli.lock_t >= heli.LOCK_TIME)
	var m0: int = heli.missiles
	var proj0: int = city.projectiles.size()
	heli._fire_missile()
	for i in 6:
		await process_frame
	print("MSL fired= ", heli.missiles == m0 - 1, " alive= ", city.projectiles.size() - proj0)
	var hit_car := false
	for i in 110:
		await physics_frame
		if city.projectiles.size() == proj0:
			hit_car = true
			break
	print("MSL_HIT= ", hit_car)
	print("STATUS= [", heli.status_label.text.replace("\n", " | "), "]")
	print("OK_END")
	quit()
