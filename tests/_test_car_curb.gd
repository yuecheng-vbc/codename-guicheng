extends SceneTree
## 车辆路缘/台阶判定：低矮静态体不触发撞击，建筑/灯杆仍触发
var city: Node
var fails := 0

func _ok(c: bool, t: String) -> void:
	if c: print("PASS  " + t)
	else:
		fails += 1
		print("FAIL  " + t)

func _body(pos: Vector3, size: Vector3) -> StaticBody3D:
	var b := StaticBody3D.new()
	b.position = pos
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	b.add_child(cs)
	city.add_child(b)
	return b

func _initialize() -> void:
	var packed: PackedScene = load("res://main.tscn")
	city = packed.instantiate()
	root.add_child(city)
	for i in 15:
		await process_frame
	var car = load("res://scripts/Car.gd").new()
	car.set("veh_kind", "sedan")
	car.set("veh_brand", 0)
	car.position = Vector3(0.0, 0.2, 0.0)
	city.add_child(car)
	await process_frame
	var curb := _body(Vector3(0.0, 0.07, 0.0), Vector3(4.0, 0.14, 4.0))
	var low := _body(Vector3(0.0, 0.25, 0.0), Vector3(4.0, 0.5, 4.0))
	var wall := _body(Vector3(0.0, 4.0, 0.0), Vector3(4.0, 8.0, 4.0))
	var pole := _body(Vector3(0.0, 3.5, 0.0), Vector3(0.3, 7.0, 0.3))
	_ok(bool(car.call("_is_low_ledge", curb)), "CURB (0.14m) is low ledge")
	_ok(bool(car.call("_is_low_ledge", low)), "LOW BLOCK (0.5m) is low ledge")
	_ok(not bool(car.call("_is_low_ledge", wall)), "WALL (8m) is NOT low ledge")
	_ok(not bool(car.call("_is_low_ledge", pole)), "POLE (7m) is NOT low ledge")
	print("TEST_CAR_CURB_DONE fails=%d" % fails)
	quit()
