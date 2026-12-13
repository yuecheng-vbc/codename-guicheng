extends SceneTree
## 一次性自检（跑完即删）：路灯净空 + 车车动量守恒 + 跳跃/下车惯性

var city: Node
var fails := 0

func ck(cond: bool, msg: String) -> void:
	if cond:
		print("  PASS  ", msg)
	else:
		fails += 1
		print("  FAIL  ", msg)

func _initialize() -> void:
	var packed: PackedScene = load("res://main.tscn")
	city = packed.instantiate()
	root.add_child(city)
	for i in 30:
		await process_frame
	paused = false
	var gate: Node = root.find_child("ModeGate", true, false)
	if gate != null:
		gate.queue_free()
	for i in 3:
		await process_frame

	_test_lamp_layout()
	_test_impulse()
	await _test_jump_inertia()
	await _test_exit_inertia()
	await _test_shove()
	await _test_car_vs_car()

	print("PHYS_TEST fails=", fails)
	quit(1 if fails > 0 else 0)

# ---------------------------------------------------------------- 路灯
func _test_lamp_layout() -> void:
	print("[路灯]")
	var statics: Node = city.get("statics")
	var poles: Array[Vector3] = []
	for ch in statics.get_children():
		if ch is CollisionShape3D and ch.shape is CylinderShape3D:
			var cy := ch.shape as CylinderShape3D
			if absf(cy.radius - 0.26) < 0.001 and absf(cy.height - 7.4) < 0.001:
				poles.append((ch as CollisionShape3D).global_position)
	ck(poles.size() > 200, "灯杆数量 %d" % poles.size())
	var bad := 0
	var min_d := 99.0
	for p in poles:
		if not city.on_sidewalk(p):
			bad += 1
		var d := 99.0
		for k in 5:
			var r: float = city.road_at(k)
			d = minf(d, minf(absf(p.x - r), absf(p.z - r)))
		min_d = minf(min_d, d)
	ck(bad == 0, "所有灯杆都在人行道上（越界 %d）" % bad)
	ck(min_d >= 6.1, "灯杆离路中线最近 %.2fm（路缘 5m + 退让 >1m）" % min_d)
	var heads: Array = city.get("lamp_heads")
	var lights: Array = city.get("lamp_lights")
	ck(heads.size() == poles.size(), "灯头与灯杆一一对应")
	ck(lights.size() == 30, "点光池限流 %d 盏" % lights.size())

# ---------------------------------------------------------------- 冲量守恒
func _test_impulse() -> void:
	print("[动量守恒]")
	var car_script: GDScript = load("res://scripts/Car.gd")
	var cases := [
		[1500.0, 1500.0, 20.0],
		[1300.0, 9000.0, 30.0],
		[9000.0, 1300.0, 16.0],
		[2100.0, 1500.0, 12.0],
	]
	for c in cases:
		var m1: float = c[0]
		var m2: float = c[1]
		var v: float = c[2]
		var car: CharacterBody3D = car_script.new()
		car.mass = m1
		car.speed = v
		# 车头朝 -Z，法线由对方指向本车 = +Z
		var fwd := Vector3(0.0, 0.0, -1.0)
		var nh := Vector3(0.0, 0.0, 1.0)
		var p1 := fwd * v * m1
		var dv: Vector3 = car._impact_impulse(Vector3.ZERO, m2, nh, 0.28)
		var v1: Vector3 = fwd * float(car.speed) + (car.push_vel as Vector3)
		var p2: Vector3 = v1 * m1 + dv * m2
		var err := (p2 - p1).length()
		ck(err < 0.5, "m1=%.0f m2=%.0f v=%.0f → 动量误差 %.4f（本车 %.2f / 对方 %.2f）"
			% [m1, m2, v, err, car.speed, dv.length()])
		ck(float(car.speed) < v + 0.001, "  本车不会被越撞越快")
		car.free()

# ---------------------------------------------------------------- 跳跃惯性
func _test_jump_inertia() -> void:
	print("[跳跃惯性]")
	var p: Node3D = city.get("player_node")
	p.global_position = Vector3(-2.5, 6.0, -50.0)
	p.velocity = Vector3(0.0, 0.0, -13.0)   # 疾跑速度朝 -Z 起跳
	var air_t := 0.0
	for i in 22:
		await physics_frame
		air_t += 1.0 / 60.0
	var spd := Vector2(p.velocity.x, p.velocity.z).length()
	ck(not p.is_on_floor(), "起跳后仍在空中")
	ck(spd > 11.0, "0.37s 后水平速度仍有 %.2f m/s（惯性保留，旧版会掉到 0）" % spd)
	# 落地后应该迅速恢复地面操控（能刹住）
	for i in 90:
		await physics_frame
	var spd2 := Vector2(p.velocity.x, p.velocity.z).length()
	ck(p.is_on_floor(), "已落地")
	ck(spd2 < 1.0, "落地后松手能停住（%.2f m/s）" % spd2)

# ---------------------------------------------------------------- 下车惯性
func _test_exit_inertia() -> void:
	print("[下车惯性]")
	var p: Node = city.get("player_node")
	var cars: Array = city.get("drivable_cars")
	var car: Node = null
	for c in cars:
		if c != null and is_instance_valid(c) and not bool(c.get("driving")):
			car = c
			break
	ck(car != null, "找到一台可驾驶车")
	if car == null:
		return
	car.speed = 18.0
	p.exit_from_car(car)
	var v: Vector3 = p.velocity
	ck(Vector2(v.x, v.z).length() > 14.0, "下车后带走 %.2f m/s 车速" % Vector2(v.x, v.z).length())
	ck(v.y > 0.0, "下车有蹬地小跳 %.2f" % v.y)

# ---------------------------------------------------------------- 被撞滑行
func _test_shove() -> void:
	print("[被撞滑行]")
	var target: Node = null
	var body: Object = null
	for pc in city.get("parked_cars"):
		if (pc["traffic"] as Dictionary).is_empty() and not bool(pc["node"].get_meta("veh_wreck", false)):
			target = pc["node"]
			break
	ck(target != null, "找到一台停放车")
	if target == null:
		return
	var before: Vector3 = (target as Node3D).global_position
	var v = city._vehicle_of(target)
	ck(v != null, "停放车已登记为载具")
	ck(city.vehicle_mass(v.body if v != null else target) > 0.0, "质量可查")
	# 16 m/s 的冲量 → 位移 v²/(2a) = 256/44 ≈ 5.8m
	city.shove_parked(target if v == null else v.body, Vector3(0.0, 0.0, -16.0))
	for i in 60:
		await process_frame
	var moved := ((target as Node3D).global_position - before).length()
	ck(moved > 2.0, "被撞后滑出 %.2f m" % moved)
	ck(moved < 10.0, "位移有上限（%.2f m）" % moved)

# ---------------------------------------------------------------- 实车对撞
## 真跑物理：A 车 20m/s 追尾静止的 B 车，检查两车速度是否按质量分配
func _test_car_vs_car() -> void:
	print("[实车对撞]")
	city.set("city_traffic", null)   # 关掉车流，避免测试路径上窜出别的车
	await process_frame
	var cars: Array = city.get("drivable_cars")
	var pool: Array = []
	for c in cars:
		# 只要 Car.gd 的车（Jet 之类没有 speed/friction 字段）
		if c != null and is_instance_valid(c) and c.has_method("apply_push") \
				and c.get("friction") != null:
			pool.append(c)
	ck(pool.size() >= 2, "场上可驾驶车 %d 台（Car 类 %d 台）" % [cars.size(), pool.size()])
	if pool.size() < 2:
		return
	var a: Node3D = pool[0]
	var b: Node3D = pool[1]
	for c in [a, b]:
		c.set_physics_process(false)
	# 找一段前后 40m 没车的直路
	var z0 := -120.0
	for k in 40:
		var clear := true
		for v in city.get("vehicles"):
			var nd = v.node
			if nd == null or not is_instance_valid(nd):
				continue
			var p: Vector3 = nd.global_position
			if absf(p.x + 2.5) < 12.0 and absf(p.z - z0) < 40.0:
				clear = false
		if clear:
			break
		z0 += 4.0
	a.global_position = Vector3(-2.5, 0.6, z0 - 12.0)
	a.rotation.y = PI                    # 车头朝 +Z
	a.speed = 20.0
	a.friction = 0.0
	b.global_position = Vector3(-2.5, 0.6, z0)
	b.rotation.y = PI
	b.speed = 0.0
	b.friction = 0.0
	var ma: float = a.mass
	var mb: float = b.mass
	# 让物理真的跑起来（自己调 move_and_slide，不依赖子节点处理）
	var hit := false
	for i in 40:
		_step_car(a)
		_step_car(b)
		await physics_frame
		if absf(float(a.speed) - 20.0) > 0.5:
			hit = true
			break
	ck(hit, "A 车撞上了 B 车")
	if not hit:
		return
	var va := _vel(a)
	var vb := _vel(b)
	var p_before := Vector3(0.0, 0.0, 1.0) * 20.0 * ma
	var p_after := va * ma + vb * mb
	var err := (p_after - p_before).length() / p_before.length()
	print("     A: %.2f m/s   B: %.2f m/s   总动量偏差 %.1f%%" % [
		va.dot(Vector3(0, 0, 1)), vb.dot(Vector3(0, 0, 1)), err * 100.0])
	ck(err < 0.12, "对撞前后总动量误差 %.1f%%（推力项每帧有阻尼）" % (err * 100.0))
	ck(va.dot(Vector3(0, 0, 1)) < 20.0, "A 车被减速")
	ck(vb.dot(Vector3(0, 0, 1)) > 8.0, "B 车被撞出去")

func _vel(n: Node3D) -> Vector3:
	var fwd := -n.global_transform.basis.z
	var sp := float(n.get("speed"))
	var pv: Vector3 = n.get("push_vel")
	return Vector3((fwd * sp + pv).x, 0.0, (fwd * sp + pv).z)

## 手动推进一台车的物理（测试里不依赖节点自身的 _physics_process）
func _step_car(n: Node3D) -> void:
	n.call("_physics_process", 1.0 / 60.0)

