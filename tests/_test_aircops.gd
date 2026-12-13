extends SceneTree
## 空中通缉自检：
## 1) 玩家飞到 45m 高、五星通缉 → 警车开到玩家地面投影附近停下、全员下车仰射
## 2) 五星 → 警察总部直接派出直升机（不等地面波次）
## 3) 降到三星 → 五星增援撤离

var city: Node = null
var player: Node = null

func _initialize() -> void:
	var packed: PackedScene = load("res://main.tscn")
	city = packed.instantiate()
	root.add_child(city)
	for i in 8:
		await process_frame
	paused = false
	var _gate: Node = root.find_child("ModeGate", true, false)
	if _gate != null:
		_gate.queue_free()
	await process_frame
	player = city.player_node

	player.wanted = 5
	player._update_wanted_hud()
	player.fly_mode = true
	player.global_position = Vector3(-80.0, 45.0, -40.0)
	player.velocity = Vector3.ZERO
	for i in 3:
		await physics_frame
	print("AIR_PLAYER at=%s wanted=%d fly=%s" % [str(player.global_position), player.wanted, str(player.fly_mode)])

	# 直接在玩家地面投影附近放一个小队，省去等总部从 55m 外开过来
	var squad: Node = load("res://scripts/Police.gd").new()
	squad.name = "AirTestSquad"
	city.add_child(squad)
	squad.setup(city, Vector3(-80.0, 0.6, -14.0), 4, null, PI, 0)
	await physics_frame
	print("AIR0 air=%s phase=%d car=%s" % [
		str(squad.air_now), squad.phase, str(squad.car.global_position if squad.car != null else Vector3.ZERO)])

	var t0 := Time.get_ticks_msec()
	var fired := false
	var exited_at := -1.0
	while Time.get_ticks_msec() - t0 < 14000:
		await physics_frame
		if squad.phase == 1 and exited_at < 0.0:
			exited_at = float(Time.get_ticks_msec() - t0) / 1000.0
		for c in squad.cops:
			if c.alive and c.flash > 0.0:
				fired = true
		if squad.phase == 1 and fired and exited_at > 0.0:
			# 再多跑一秒，确保姿态和点射都稳定下来
			if float(Time.get_ticks_msec() - t0) / 1000.0 > exited_at + 2.0:
				break

	var c0 = squad.cops[0]
	var car_d := 9999.0
	if squad.car != null and is_instance_valid(squad.car):
		car_d = Vector2(squad.car.global_position.x - player.global_position.x,
			squad.car.global_position.z - player.global_position.z).length()
	# LOS 诊断：复刻警察的视线射线，看被什么挡住
	var space: PhysicsDirectSpaceState3D = city.get_world_3d().direct_space_state
	var from: Vector3 = c0.body.global_position + Vector3(0.0, 1.55, 0.0)
	var to: Vector3 = squad._player_chest()
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collide_with_areas = false
	var ex0: Array = []
	if squad.car != null and is_instance_valid(squad.car):
		ex0.append(squad.car.get_rid())
	if player.current_car != null:
		ex0.append(player.current_car.get_rid())
	q.exclude = ex0
	var hit := space.intersect_ray(q)
	var hit_info := "none"
	if not hit.is_empty():
		hit_info = "%s at %s d=%.1f" % [
			str(hit["collider"].get_class()), str(hit["position"]),
			from.distance_to(hit["position"])]
	print("LOS_DEBUG dist3=%.1f clear=%s hit=%s chest=%s" % [
		to.distance_to(from), str(squad._los_clear(c0, to.distance_to(from))),
		hit_info, str(to)])
	print("AIR_RESULT phase=%d exited=%.1fs fired=%s torso=%.2f head=%.2f gun=%.2f car_ground_d=%.1f hp=%.1f" % [
		squad.phase, exited_at, str(fired), c0.torso.rotation.x, c0.head.rotation.x,
		c0.gun.rotation.x, car_d, player.hp])
	print("AIR_COPS alive=%d phase=%d boarding=%s" % [
		squad.alive_cops(), squad.phase, str(c0.boarding)])

	# ---- 五星直升机 ----
	player.hp = 100.0
	player.wanted = 5
	city._notify_kill(Vector3.ZERO)
	for i in 10:
		await process_frame
	var hq: Node = city.police
	print("HELI_SPAWN hq=%s heli=%s from_stars=%s" % [
		str(hq != null), str(hq != null and hq.heli != null),
		str(hq != null and hq.heli_from_stars)])
	if hq != null and hq.heli != null:
		var h: Node3D = hq.heli
		print("HELI_POS %s dist=%.1f hud=%s" % [
			str(h.global_position), h.global_position.distance_to(player.global_position),
			hq.hud_text()])

	# ---- 降星：直升機撤离 ----
	player.wanted = 3
	for i in 12:
		await process_frame
	print("HELI_WITHDRAW heli_null=%s from_stars=%s" % [
		str(hq != null and hq.heli == null), str(hq != null and hq.heli_from_stars)])

	# ---- 落地：姿态复位，恢复地面追击（且要恢复开火） ----
	squad.air_t = 0.0
	player.fly_mode = false
	player.global_position = Vector3(-80.0, 0.4, -38.0)
	player.velocity = Vector3.ZERO
	t0 = Time.get_ticks_msec()
	var fired_ground := false
	while Time.get_ticks_msec() - t0 < 4000:
		await physics_frame
		for c in squad.cops:
			if c.alive and c.flash > 0.0:
				fired_ground = true
	var g0 = squad.cops[0]
	print("LAND air=%s torso=%.2f head=%.2f gun=%.2f fired_ground=%s hp=%.0f phase=%d" % [
		str(squad.air_now), g0.torso.rotation.x, g0.head.rotation.x,
		g0.gun.rotation.x, str(fired_ground), player.hp, squad.phase])

	# ---- 再飞远（200m 外高空）：警察回车上重新追 ----
	player.fly_mode = true
	player.global_position = Vector3(-80.0, 60.0, -240.0)
	player.velocity = Vector3.ZERO
	t0 = Time.get_ticks_msec()
	var reboard_phase := -1
	while Time.get_ticks_msec() - t0 < 9000:
		await physics_frame
		reboard_phase = squad.phase
		if squad.phase == 0:
			break
	print("FAR air=%s phase=%d" % [str(squad.air_now), reboard_phase])

	squad.despawn()
	await physics_frame
	print("TEST_AIR_DONE")
	quit()
