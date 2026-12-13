extends SceneTree
## 严格动量守恒验证：真实两车碰撞，不手动注入 dv。
## 每帧强制维持撞击车速度（headless 无键盘输入），用碰撞【前一帧】速度做基准。
var city: Node
var fails := 0

func _spawn(pos: Vector3, yaw: float) -> Node:
	var c = load("res://scripts/Car.gd").new()
	c.set("veh_kind", "sedan")
	c.set("veh_brand", 0)
	c.position = pos
	c.rotation.y = yaw
	city.add_child(c)
	return c

func _vel(c: Node) -> Vector3:
	var fwd: Vector3 = -c.global_transform.basis.z
	var s: float = float(c.get("speed"))
	var p: Vector3 = c.get("push_vel")
	return Vector3(fwd.x * s + p.x, 0.0, fwd.z * s + p.z)

func _case(tag: String, v_strike: float, side: bool) -> void:
	var target := _spawn(Vector3(0.0, 0.6, 0.0), -PI * 0.5)  # 车头朝 +X
	await physics_frame
	var striker: Node
	var normal: Vector3
	if side:
		striker = _spawn(Vector3(0.0, 0.6, -4.2), PI)  # 车头朝 +Z，贴近目标
		normal = Vector3(0.0, 0.0, 1.0)
	else:
		striker = _spawn(Vector3(4.2, 0.6, 0.0), 0.0)   # 车头朝 -Z，贴近目标
		normal = Vector3(-1.0, 0.0, 0.0)

	var m2: float = float(striker.get("mass"))
	var m1: float = float(target.get("mass"))
	var prev_vs: Vector3 = Vector3.ZERO
	var hit := false
	var v_before: Vector3 = Vector3.ZERO
	for i in 400:
		# 强制维持撞击车速度，模拟"司机一直踩油门"
		striker.set("speed", move_toward(float(striker.get("speed")), v_strike, 30.0 / 60.0))
		prev_vs = _vel(striker)
		await physics_frame
		if not hit and _vel(target).length() > 0.08:
			hit = true
			v_before = prev_vs   # 碰撞前一帧的速度
			break
	if not hit:
		print("[%s] 没撞上" % tag)
		fails += 1
		return

	var vt: Vector3 = _vel(target)
	var vs: Vector3 = _vel(striker)
	var closing: float = v_before.dot(normal)
	var m_red: float = 1.0 / (1.0 / m1 + 1.0 / m2)
	var dv_theory: float = 1.15 * closing * m_red / m1
	var p_before: Vector3 = normal * (m2 * closing)
	var p_after: Vector3 = m1 * vt + m2 * vs
	var mom_err: float = (p_after - p_before).length() / maxf(p_before.length(), 0.01)
	var dv_actual: float = vt.length()

	print("[%s] 碰前 %.2fm/s → 被撞车实测 %.2fm/s，理论 %.2fm/s（误差 %.0f%%）；动量误差 %.1f%%" % [
		tag, closing, dv_actual, dv_theory,
		100.0 * absf(dv_actual - dv_theory) / maxf(dv_theory, 0.01), mom_err * 100.0])

	var start: Vector3 = target.global_position
	for i in 300:
		await physics_frame
	var d: float = target.global_position.distance_to(start)
	var theory_d: float = dv_theory * dv_theory / (2.0 * 9.8)
	print("     被撞车滑行 %.2f m（按 d=v²/2a 理论 %.2f m）" % [d, theory_d])
	if mom_err > 0.05:
		print("     FAIL 动量不守恒")
		fails += 1
	target.queue_free()
	striker.queue_free()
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

	await _case("侧撞 5m/s", 5.0, true)
	await _case("侧撞 10m/s", 10.0, true)
	print("MOMENTUM_DONE fails=%d" % fails)
	quit()
