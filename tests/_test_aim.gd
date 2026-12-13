extends SceneTree
## 直升机瞄准基线测试：模拟"真人用鼠标跟瞄"打一个目标，量化命中率
## 用法：godot --headless --path . --script res://scripts/_test_aim.gd

var city: Node
var heli: Node3D
var player: Node

func _initialize() -> void:
	root.size = Vector2i(1600, 900)
	var packed: PackedScene = load("res://main.tscn")
	city = packed.instantiate()
	root.add_child(city)
	for i in 16:
		await process_frame

	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	player = city.player_node
	heli = city.station.heli
	player.global_position = heli.global_position + Vector3(2.2, -0.3, 0.0)
	for i in 8:
		await physics_frame
	player._try_enter_car()
	await process_frame

	# 悬停在城中心上空 30m，低头 43°
	heli.global_position = Vector3(0.0, 30.0, 0.0)
	heli.rotation.y = 0.0
	heli.velocity = Vector3.ZERO
	heli.cam_pitch = -0.75
	for i in 40:
		await physics_frame

	# 找一个行人当靶子，定住不动
	var ped = null
	for p in city.pedestrians:
		if not p.dead:
			ped = p
			break
	if ped == null:
		print("NO_PED")
		quit()
		return
	ped.stun = 999.0
	ped.knock = Vector3.ZERO
	ped.node.position = Vector3(0.0, 0.14, -55.0)
	for i in 6:
		await physics_frame

	var vp: Vector2 = Vector2(root.get_visible_rect().size)
	var chest: Vector3 = ped.node.global_position + Vector3(0, 0.95, 0)
	var sp0: Vector2 = heli.cam.unproject_position(chest)
	var aim0: Dictionary = heli._aim_point()
	print("SETUP ped_at= %s chest_screen= %s center= %s aim_kind= %s aim_pos= %s" % [
		str(ped.node.global_position.snappedf(0.1)), str(sp0.snappedf(1.0)),
		str((vp * 0.5).snappedf(1.0)), str(aim0["kind"]),
		str(Vector3(aim0["pos"]).snappedf(0.1))])
	print("CAM pos= %s fwd= %s pitch= %.2f" % [
		str(heli.cam.global_position.snappedf(0.1)),
		str((-heli.cam.global_transform.basis.z).snappedf(0.01)), heli.cam_pitch])

	var hp0: float = ped.hp
	var sens: float = float(heli.get("mouse_sens")) if heli.get("mouse_sens") != null else 0.0018
	var shot_frames := 180
	var dmg_times := 0
	var last_hp: float = hp0
	var jitter := 5.0
	var ppr := (vp.y * 0.5) / tan(deg_to_rad(heli.cam.fov) * 0.5)
	for f in shot_frames:
		var sp: Vector2 = heli.cam.unproject_position(ped.node.global_position + Vector3(0, 0.95, 0))
		var err: Vector2 = sp - vp * 0.5
		var k: float = 1.0 / maxf(0.05, sens * ppr)
		var mm := InputEventMouseMotion.new()
		mm.relative = Vector2(
			clampf(err.x * k, -60, 60) + randf_range(-jitter, jitter),
			clampf(err.y * k, -60, 60) + randf_range(-jitter, jitter))
		Input.parse_input_event(mm)
		if f == 0:
			var e := InputEventMouseButton.new()
			e.button_index = MOUSE_BUTTON_LEFT
			e.pressed = true
			Input.parse_input_event(e)
		await physics_frame
		if ped.hp < last_hp:
			dmg_times += 1
			last_hp = ped.hp
		if f % 30 == 29:
			print("  f%d err=%s hp=%.0f aimkind=%s" % [f, str(err.snappedf(1.0)), ped.hp,
				str(heli._aim_point()["kind"])])
		if ped.dead:
			break
	var e2 := InputEventMouseButton.new()
	e2.button_index = MOUSE_BUTTON_LEFT
	e2.pressed = false
	Input.parse_input_event(e2)
	for i in 3:
		await process_frame

	print("PED hp %.0f -> %.0f  dead=%s  命中次数=%d  锁定=%s" % [hp0, ped.hp, str(ped.dead), dmg_times, str(heli.get("soft_kind"))])
	print("END")
	quit()
