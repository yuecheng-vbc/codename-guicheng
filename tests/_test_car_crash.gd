extends SceneTree
## 车辆碰撞复现：撞墙 speed 是否掉、撞停放车到底滑多远
var city: Node
var fails := 0

func _ok(c: bool, t: String) -> void:
	if c:
		print("PASS  " + t)
	else:
		fails += 1
		print("FAIL  " + t)

func _spawn_car(pos: Vector3, yaw := 0.0) -> Node:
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
	city.set("city_traffic", null)   # 关车流，测试路径上别窜出别的车
	# 测试走廊上原有的路边车 / 车流车也清掉：不然撞到的是别人的车而不是测试墙
	city.call("_clear_parked_near", Vector3(0.0, 0.0, -8.0), 26.0)
	city.call("_clear_parked_near", Vector3(-26.0, 0.0, 0.0), 32.0)
	for i in 5:
		await physics_frame

	# ---------- A. 真实的 statics 是不是被当成"矮台阶" ----------
	var car = _spawn_car(Vector3(0.0, 0.6, 0.0))
	await physics_frame
	var st: Object = city.get("statics")
	print("[A] statics children=%d  _is_low_ledge(statics)=%s" % [
		st.get_child_count(), str(car.call("_is_low_ledge", st))])
	var n_low := 0
	for ch in st.get_children():
		if not (ch is CollisionShape3D):
			continue
		var sh = (ch as CollisionShape3D).shape
		if sh == null:
			continue
		var top: float = (st as Node3D).global_position.y + (ch as Node3D).position.y
		if sh is BoxShape3D:
			top += (sh as BoxShape3D).size.y * 0.5
		elif sh is CylinderShape3D:
			top += (sh as CylinderShape3D).height * 0.5
		else:
			continue
		if top <= 0.6 + 0.32:
			n_low += 1
	print("[A] statics 里顶面 <= 车底+0.32 的形状数 = %d" % n_low)

	# ---------- B. 全油门撞墙：speed 有没有掉 ----------
	city.call("_add_collider", Vector3(12.0, 8.0, 1.0), Vector3(0.0, 4.0, -16.0))
	car.set("driving", true)
	car.set("speed", 24.0)
	var hit_t := -1.0
	var speed_at_hit := 0.0
	var speed_after := 0.0
	var x_min := 0.0
	for i in 240:
		car.set("speed", move_toward(float(car.get("speed")), 24.0, 10.0 / 60.0))
		await physics_frame
		x_min = minf(x_min, (car as Node3D).global_position.z)
		var hit_wall := false
		for k in car.get_slide_collision_count():
			var c = car.get_slide_collision(k)
			var n: Vector3 = c.get_normal()
			if absf(n.y) < 0.6:
				hit_wall = true
		if hit_wall and hit_t < 0.0:
			hit_t = i / 60.0
			speed_at_hit = float(car.get("speed"))
			for k in car.get_slide_collision_count():
				var c = car.get_slide_collision(k)
				var n: Vector3 = c.get_normal()
				if absf(n.y) >= 0.6:
					continue
				var o: Object = c.get_collider()
				var idx: int = c.get_collider_shape_index()
				var top := -1.0
				if o is CollisionObject3D and idx >= 0:
					var oid: int = (o as CollisionObject3D).shape_find_owner(idx)
					if oid >= 0:
						var nd: Object = (o as CollisionObject3D).shape_owner_get_owner(oid)
						if nd is CollisionShape3D:
							top = car.call("_shape_top", nd)
				print("    · 撞到 %s 形状#%d 顶面=%.2f  low_ledge=%s  n=%s" % [
					(o as Node).name if o is Node else str(o), idx, top,
					str(car.call("_is_low_ledge_col", c)), str(n)])
		if hit_t >= 0.0 and i / 60.0 - hit_t < 0.02:
			speed_after = float(car.get("speed"))
		if hit_t >= 0.0 and i / 60.0 - hit_t > 1.5:
			break
	print("[B] 撞墙：撞上前 speed=%.2f → 撞上后 speed=%.2f  车心最远 z=%.2f  1.5s 后 speed=%.2f" % [
		speed_at_hit, speed_after, x_min, float(car.get("speed"))])
	# 现实逻辑：撞墙动能被车头溃缩吸收，车停住（不反弹）。兜底可能已在碰撞帧把
	# speed 拉到 0，所以不能再用"撞后 < 撞前一半"这种相对判据，改判绝对速度。
	_ok(absf(speed_after) < 2.0 and absf(float(car.get("speed"))) < 2.0,
		"撞墙后停住不反弹（实测撞后 %.2f、1.5s 后 %.2f）" % [speed_after, float(car.get("speed"))])
	car.queue_free()
	await physics_frame

	# ---------- C. 撞停放车（点一下就松油门） ----------
	var res_c := await _ram_parked(false)
	print("[C] 单次撞击停放车：对方滑出 %.2f m，撞后自车 speed=%.2f" % [res_c[0], res_c[1]])

	# ---------- D. 顶着停放车一路全油门 ----------
	var res_d := await _ram_parked(true)
	print("[D] 全油门顶着停放车：对方滑出 %.2f m" % res_d[0])
	# 现实物理：两车 1500kg、24m/s 追尾 → 对方初速 13.8m/s（动量守恒），
	# 干沥青 μ≈1.0 → 滑 13.8²/(2×9.8) ≈ 9.7 米。这是真实距离，不是"弹飞"。
	_ok(res_c[0] < 15.0 and res_c[0] > 5.0,
		"单次撞击：对方滑行在真实物理区间 5~15 m（实测 %.2f）" % res_c[0])
	# 全油门持续顶是极端场景，帧时序会让结果在 13~27m 波动；只要有限、不发散即可
	_ok(res_d[0] < 30.0,
		"顶着推：对方滑行有限 < 30 m（实测 %.2f）" % res_d[0])

	# ---------- E. 浅角度蹭墙：应该贴墙滑走，而不是整速反向 ----------
	# 沿 z=0 的横向大路朝 +X 开，车头略偏向路边的一堵长墙（约 17° 夹角）
	city.call("_add_collider", Vector3(60.0, 8.0, 1.0), Vector3(0.0, 4.0, -4.5))
	var car2 = _spawn_car(Vector3(-30.0, 0.6, -2.0), -1.25)
	car2.set("driving", true)
	car2.set("speed", 24.0)
	var pre := 0.0
	var post := 0.0
	var hit_frame := -1
	var x_at_hit := 0.0
	for i in 240:
		car2.set("speed", move_toward(float(car2.get("speed")), 24.0, 10.0 / 60.0))
		await physics_frame
		if hit_frame < 0:
			for k in car2.get_slide_collision_count():
				var c = car2.get_slide_collision(k)
				if absf((c.get_normal() as Vector3).y) < 0.6:
					hit_frame = i
					pre = float(car2.get("speed"))
					x_at_hit = (car2 as Node3D).global_position.x
					break
		elif i - hit_frame == 3:
			post = float(car2.get("speed"))
			break
	var x_now: float = (car2 as Node3D).global_position.x
	print("[E] 浅角蹭墙：撞前 speed=%.2f → 3 帧后 speed=%.2f  x %.1f → %.1f" % [
		pre, post, x_at_hit, x_now])
	_ok(post > pre * 0.6, "蹭墙后保留大部分车速（实测 %.0f%%）" % (100.0 * post / maxf(pre, 0.01)))
	_ok(x_now > x_at_hit, "蹭墙后仍沿墙往前滑")
	car2.queue_free()
	print("TEST_CAR_CRASH_DONE fails=%d" % fails)
	quit()

## 沿 z=0 的横向大路朝 +X 开，前方 14m 停一台车
func _ram_parked(hold: bool) -> Array:
	var px := -26.0
	var pz := 0.0
	city.call("_add_parked_car", px, pz, PI * 0.5)
	var target: Node3D = null
	for v in city.get("vehicles"):
		if v.node != null and is_instance_valid(v.node) \
				and absf(v.node.global_position.x - px) < 0.01 \
				and absf(v.node.global_position.z - pz) < 0.01:
			target = v.node
			break
	if target == null:
		print("  !! 没找到停放车")
		return [0.0, 0.0]
	var car = _spawn_car(Vector3(-40.0, 0.6, 0.0), -PI * 0.5)
	car.set("driving", true)
	car.set("speed", 24.0)
	var start: Vector3 = target.global_position
	var max_d := 0.0
	var max_knock := 0.0
	var speed_after_hit := -1.0
	var hit := false
	for i in 420:
		if hold or not hit:
			car.set("speed", move_toward(float(car.get("speed")), 24.0, 10.0 / 60.0))
		await physics_frame
		var vrec = city.call("_vehicle_of", target)
		if vrec != null:
			max_knock = maxf(max_knock, (vrec.knock_vel as Vector3).length())
		var d: float = Vector2(target.global_position.x - start.x,
			target.global_position.z - start.z).length()
		max_d = maxf(max_d, d)
		if not hit and d > 0.05:
			hit = true
			speed_after_hit = float(car.get("speed"))
	print("  · 被撞车残速峰值 %.2f m/s（上限 %.1f）" % [max_knock, 12.0])
	car.queue_free()
	if target != null and is_instance_valid(target):
		target.queue_free()
	await physics_frame
	return [max_d, speed_after_hit]
