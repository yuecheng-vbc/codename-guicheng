extends SceneTree
## 侧撞探针：验证"车头朝向 + 标量 speed"模型在侧撞时是否违反惯性。
## 只测量、不改代码。
var city: Node
var _fails := 0

func _spawn(pos: Vector3, yaw: float) -> Node:
	var car = load("res://scripts/Car.gd").new()
	car.set("veh_kind", "sedan")
	car.set("veh_brand", 0)
	car.position = pos
	car.rotation.y = yaw
	city.add_child(car)
	return car

func _run(seat_speed: float, dv: Vector3, spin: float, tag: String) -> void:
	var car = _spawn(Vector3(0.0, 0.6, 0.0), -PI * 0.5)   # 车头朝 +X
	car.set("speed", seat_speed)
	await physics_frame
	var start: Vector3 = car.global_position
	var yaw0: float = car.rotation.y
	car.call("apply_push", dv, spin)
	var peak := 0.0
	for i in 240:
		await physics_frame
		peak = maxf(peak, Vector2(car.global_position.x - start.x,
			car.global_position.z - start.z).length())
	var d: float = Vector2(car.global_position.x - start.x,
		car.global_position.z - start.z).length()
	var yaw_d: float = absf(car.rotation.y - yaw0)
	print("[%s] 初速 %.1f m/s + 侧向冲量 %.1f + spin %.1f → 滑出 %.2f m (峰值 %.2f)，车头转 %.1f° ，末速标量 %.2f" % [
		tag, seat_speed, dv.length(), spin, d, peak, rad_to_deg(yaw_d), float(car.get("speed"))])
	# 现实物理断言：15m/s 的车被撞后应被失控摩擦吃停，不能滑出几十米
	if seat_speed > 0.0 and absf(dv.x) < 1.0:
		var ok := d < 15.0 and absf(float(car.get("speed"))) < 1.0
		if not ok:
			_fails += 1
			print("  FAIL 侧撞失控制动失效")
	car.queue_free()
	await physics_frame

func _initialize() -> void:
	city = (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(city)
	for i in 30:
		await process_frame
	paused = false
	var gate: Node = root.find_child("ModeGate", true, false)
	if gate != null:
		gate.queue_free()
	city.set("city_traffic", null)
	city.call("_clear_parked_near", Vector3(0.0, 0.0, 0.0), 80.0)
	for i in 5:
		await physics_frame

	await _run(0.0, Vector3(0, 0, 10), 1.6, "静止被侧撞")
	await _run(15.0, Vector3(0, 0, 10), 1.6, "行驶中被侧撞")
	await _run(15.0, Vector3(-15, 0, 0), 0.0, "行驶中被正撞")
	print("SIDE_PROBE_DONE fails=%d" % _fails)
	quit()
