extends SceneTree
## 直升机瞄准对照测试：同一场景跑多组，量化辅助是否过强 / 是否够用
## 用法：godot --path . --script res://scripts/_test_aim2.gd

var city: Node
var heli: Node3D
var player: Node
var ped
var vp: Vector2
var ppr: float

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

	vp = Vector2(root.get_visible_rect().size)
	ppr = (vp.y * 0.5) / tan(deg_to_rad(heli.cam.fov) * 0.5)

	await run_case("S1 辅助开·跟瞄·55m", true, 55.0, Vector2.ZERO, true)
	await run_case("S2 辅助关·跟瞄·55m", false, 55.0, Vector2.ZERO, true)
	await run_case("S3 辅助开·准星偏300px·55m", true, 55.0, Vector2(300.0, 0.0), true)
	await run_case("S4 辅助开·跟瞄·130m", true, 130.0, Vector2.ZERO, true)
	await run_case("S5 辅助开·跟瞄·不开火", true, 55.0, Vector2.ZERO, false)
	print("ALL_END")
	quit()

func run_case(title: String, assist: bool, dist: float, off: Vector2, fire: bool) -> void:
	heli.global_position = Vector3(0.0, 30.0, 0.0)
	heli.rotation.y = 0.0
	heli.velocity = Vector3.ZERO
	heli.cam_pitch = -0.75
	heli.set("assist_on", assist)
	heli.set("mg_trigger", false)
	# 靶子放到正前方 dist 米，其它行人挪出射程避免抢吸附
	ped.dead = false
	ped.hp = 3000.0
	ped.panic = 0.0
	ped.node.position = Vector3(0.0, 0.14, -dist)
	for p in city.pedestrians:
		if p != ped:
			p.node.position = Vector3(600.0, 0.14, 600.0)
	for i in 30:
		await physics_frame

	var sens: float = float(heli.get("mouse_sens"))
	var k: float = 1.0 / maxf(0.05, sens * ppr)
	var hits := 0
	var last_hp: float = ped.hp
	var frames := 120
	if fire:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = true
		Input.parse_input_event(e)
	for f in frames:
		var sp: Vector2 = heli.cam.unproject_position(ped.node.global_position + Vector3(0, 0.95, 0))
		var err: Vector2 = sp - (vp * 0.5 + off)
		var mm := InputEventMouseMotion.new()
		mm.relative = Vector2(
			clampf(err.x * k, -60, 60) + randf_range(-4.0, 4.0),
			clampf(err.y * k, -60, 60) + randf_range(-4.0, 4.0))
		Input.parse_input_event(mm)
		await physics_frame
		if ped.hp < last_hp:
			hits += 1
			last_hp = ped.hp
	var e2 := InputEventMouseButton.new()
	e2.button_index = MOUSE_BUTTON_LEFT
	e2.pressed = false
	Input.parse_input_event(e2)
	var sp_end: Vector2 = heli.cam.unproject_position(ped.node.global_position + Vector3(0, 0.95, 0))
	var px_end: float = sp_end.distance_to(vp * 0.5)
	print("%s | 命中=%d/120帧  准星距目标=%.0fpx  吸附=%s  弹着=%s" % [
		title, hits, px_end, str(heli.get("soft_kind")), str(heli._aim_point()["kind"])])
	await process_frame
