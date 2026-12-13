extends SceneTree
## 撞击探针：覆盖 _test_car_crash.gd 没测的"撞另一台可驾驶车"路径。
## 只测量、不改代码，跑完即可 quit。
var city: Node

func _spawn(pos: Vector3, yaw: float) -> Node:
	var car = load("res://scripts/Car.gd").new()
	car.set("veh_kind", "sedan")
	car.set("veh_brand", 0)
	car.position = pos
	car.rotation.y = yaw
	city.add_child(car)
	return car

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
	city.call("_clear_parked_near", Vector3(-26.0, 0.0, 0.0), 60.0)
	for i in 5:
		await physics_frame

	# 玩家车全油门追尾一台静止的"可驾驶车"（走 apply_push 分支）
	var target = _spawn(Vector3(-26.0, 0.6, 0.0), PI * 0.5)
	await physics_frame
	var car = _spawn(Vector3(-44.0, 0.6, 0.0), -PI * 0.5)
	car.set("driving", true)
	car.set("speed", 24.0)
	var start: Vector3 = target.global_position
	var max_d := 0.0
	var peak_push := 0.0
	var peak_speed := 0.0
	for i in 600:
		car.set("speed", move_toward(float(car.get("speed")), 24.0, 10.0 / 60.0))
		await physics_frame
		max_d = maxf(max_d, Vector2(target.global_position.x - start.x,
			target.global_position.z - start.z).length())
		peak_push = maxf(peak_push, (target.get("push_vel") as Vector3).length())
		peak_speed = maxf(peak_speed, absf(float(target.get("speed"))))
	print("[PROBE] 撞可驾驶车：对方滑出 %.2f m，对方 push_vel 峰值 %.2f m/s，对方 speed 峰值 %.2f m/s" % [
		max_d, peak_push, peak_speed])
	print("PROBE_DONE")
	quit()
