extends SceneTree
## 一次性冒烟测试（跑完即删）：
## 1) 甩警时间随星级递增，★6 封顶 180s（3 分钟）
## 2) 剧情模式死亡：通缉星级 / 降星倒计时清零，警力撤离
## 3) 剧情模式死亡：样车 / 飞机 / 停机坪直升机全部回原位并修复，机位号牌不重复

var city: Node
var player: Node
var fails := 0

func _ok(cond: bool, tag: String) -> void:
	if cond:
		print("PASS  " + tag)
	else:
		fails += 1
		print("FAIL  " + tag)

func _initialize() -> void:
	var packed: PackedScene = load("res://main.tscn")
	city = packed.instantiate()
	root.add_child(city)
	for i in 20:
		await process_frame
	paused = false
	var gate: Node = root.find_child("ModeGate", true, false)
	if gate != null:
		gate.queue_free()
		await process_frame
	player = city.player_node
	player.ui_lock = false
	player.story_mode = true

	# ---------------- 1) 甩警时间表 ----------------
	var want := [20.0, 40.0, 70.0, 100.0, 140.0, 180.0]
	for i in 6:
		var t := float(player.escape_time(i + 1))
		_ok(absf(t - want[i]) < 0.01, "ESCAPE ★%d = %.0fs" % [i + 1, t])
	_ok(absf(float(player.escape_time(9)) - 180.0) < 0.01, "ESCAPE ★9 封顶 180s")
	player.wanted = 0
	player.add_wanted(3)
	_ok(absf(float(player.wanted_cd) - 70.0) < 0.01,
		"CD follows stars  ★3 cd=%.0f" % float(player.wanted_cd))
	player.wanted = 0
	player.wanted_cd = 0.0

	# ---------------- 2) 把世界弄乱 ----------------
	var airport: Node = city.get("airport")
	var station: Node = city.get("station")
	var label0 := 0
	for n in airport.get_children():
		if n is Label3D:
			label0 += 1

	var fleet: Array = city.get("fleet_spawns")
	_ok(fleet.size() >= 5, "FLEET specs=%d" % fleet.size())
	var car0: Node = fleet[0]["node"]
	car0.global_position = Vector3(320.0, 0.3, 320.0)
	city.wreck_vehicle(city._vehicle_of(car0))
	_ok(bool(car0.get_meta("veh_wreck", false)), "CAR0 wrecked away from home")

	var jets: Array = airport.get("jets")
	_ok(jets.size() == 4, "JETS=4")
	# 一架飞走（不坠毁），一架直接摔掉（模拟坠机后的 queue_free + 注销）
	var jet0: Node = jets[0]
	jet0.global_position = Vector3(520.0, 40.0, 520.0)
	var jet1: Node = jets[1]
	city.deregister_vehicle(jet1)
	jet1.queue_free()
	await process_frame

	var heli: Node = station.get("heli")
	_ok(heli != null and is_instance_valid(heli), "STATION heli exists")
	heli.take_hit(999999.0)
	_ok(float(heli.get("hp")) <= 0.0, "HELI shot down  hp=%.0f" % float(heli.get("hp")))

	player.wanted = 0
	player.add_wanted(5)
	city._notify_kill(player.global_position)
	await process_frame
	var pol: Node = city.get("police")
	_ok(pol != null, "POLICE spawned")
	_ok(int(player.wanted) == 5, "WANTED=5 before death")
	_ok(pol != null and absf(float(pol.call("far_time")) - 140.0) < 0.01,
		"POLICE far_time follows ★5 = %.0fs" % (float(pol.call("far_time")) if pol != null else -1.0))

	# ---------------- 3) 死亡 → 全城复位 ----------------
	player.take_damage(99999.0)
	await create_timer(2.6).timeout

	_ok(int(player.wanted) == 0, "WANTED cleared  got=%d" % int(player.wanted))
	_ok(absf(float(player.wanted_cd)) < 0.01, "WANTED cd cleared")
	_ok(city.get("police") == null, "POLICE despawned")

	var fleet2: Array = city.get("fleet_spawns")
	var home_ok := true
	var hp_ok := true
	for rec in fleet2:
		var n: Node = rec.get("node")
		if n == null or not is_instance_valid(n):
			home_ok = false
			continue
		var home: Vector3 = rec["pos"]
		var d := Vector2(n.global_position.x - home.x, n.global_position.z - home.z).length()
		if d > 0.8 or absf(float(n.get("speed"))) > 0.01:
			home_ok = false
		var v = city._vehicle_of(n)
		if v == null or v.wreck or v.hp < v.max_hp - 0.01:
			hp_ok = false
	_ok(home_ok, "FLEET back home x%d" % fleet2.size())
	_ok(hp_ok, "FLEET repaired (hp full, not wreck)")

	var jets2: Array = airport.get("jets")
	_ok(jets2.size() == 4, "JETS rebuilt=%d" % jets2.size())
	var jet_ok := true
	for j in jets2:
		if j == null or not is_instance_valid(j):
			jet_ok = false
			continue
		if bool(j.get("dead")) or float(j.get("hp")) < 419.0:
			jet_ok = false
		var near := false
		for s in airport.APRON_SPOTS:
			if (j.global_position - (s[1] as Vector3)).length() < 1.5:
				near = true
		if not near:
			jet_ok = false
	_ok(jet_ok, "JETS at apron spots, repaired")

	var heli2: Node = station.get("heli")
	_ok(heli2 != null and is_instance_valid(heli2), "STATION heli rebuilt")
	if heli2 != null and is_instance_valid(heli2):
		_ok(absf(float(heli2.get("hp")) - 2700.0) < 1.0, "HELI hp=%.0f" % float(heli2.get("hp")))
		var pad: Vector3 = station.global_position + Vector3(-2.0, 10.44, 0.0)
		_ok(Vector2(heli2.global_position.x - pad.x, heli2.global_position.z - pad.z).length() < 1.0,
			"HELI back on pad  %s" % str(heli2.global_position))

	var yacht: Node = city.get_node("River").get("yacht")
	_ok(yacht != null and is_instance_valid(yacht), "YACHT rebuilt")
	if yacht != null and is_instance_valid(yacht):
		_ok(absf(yacht.global_position.x - 181.2) < 1.0 and absf(yacht.global_position.z - 26.0) < 1.0,
			"YACHT back at pier  %s" % str(yacht.global_position))

	var label1 := 0
	for n in airport.get_children():
		if n is Label3D:
			label1 += 1
	_ok(label1 == label0, "APRON labels not duplicated  %d -> %d" % [label0, label1])

	var live := 0
	var dup := 0
	for c in city.get("drivable_cars"):
		if c == null or not is_instance_valid(c):
			continue
		live += 1
		for c2 in city.get("drivable_cars"):
			if c2 != c and c2 != null and is_instance_valid(c2) and c2.global_position.is_equal_approx(c.global_position) \
					and String(c2.get("veh_kind")) == String(c.get("veh_kind")):
				dup += 1
	var want_n: int = int(city.get("fleet_spawns").size()) + 5
	_ok(live == want_n, "DRIVABLE count=%d（样车 %d + 4 飞机 + 1 游艇）  got=%d" % [want_n, want_n - 5, live])
	_ok(dup == 0, "DRIVABLE no overlapping duplicates  dup=%d" % dup)

	# ---------------- 4) 开车时死亡：先下车再复位 ----------------
	player.story_mode = true
	var fc: Node = city.get("fleet_spawns")[2]["node"]
	player.global_position = fc.global_position + Vector3(2.4, 0.3, 0.0)
	await physics_frame
	player._enter_car(fc)
	_ok(player.current_car == fc, "ENTER sample car")
	fc.global_position = Vector3(200.0, 0.3, 120.0)
	player.take_damage(99999.0)
	await create_timer(2.6).timeout
	_ok(player.current_car == null, "EXIT car before respawn")
	var fc2: Node = city.get("fleet_spawns")[2]["node"]
	_ok(is_instance_valid(fc2) and fc2 != fc, "IN-CAR death still rebuilds that car")
	_ok(Vector2(fc2.global_position.x - (city.get("fleet_spawns")[2]["pos"] as Vector3).x,
			fc2.global_position.z - (city.get("fleet_spawns")[2]["pos"] as Vector3).z).length() < 0.8,
		"IN-CAR death car back home  %s" % str(fc2.global_position))

	# ---------------- 5) 自由模式：只清通缉，不搬载具 ----------------
	player.story_mode = false
	var fleet3: Array = city.get("fleet_spawns")
	var away: Node = fleet3[1]["node"]
	away.global_position = Vector3(250.0, 0.3, 250.0)
	for i in 4:
		await physics_frame
	player.wanted = 0
	player.add_wanted(2)
	player.take_damage(99999.0)
	await create_timer(2.6).timeout
	_ok(int(player.wanted) == 0, "SANDBOX wanted cleared too")
	var still: Node = fleet3[1]["node"]
	_ok(still == away and is_instance_valid(still) \
			and Vector2(still.global_position.x - 250.0, still.global_position.z - 250.0).length() < 6.0,
		"SANDBOX vehicles untouched  %s" % (str(still.global_position) if is_instance_valid(still) else "freed"))

	# ---------------- 6) 连续死亡 3 次：不泄漏、不重建重复 ----------------
	player.story_mode = true
	var airport_kids := airport.get_child_count()
	for k in 3:
		player.take_damage(99999.0)
		await create_timer(2.6).timeout
	await process_frame
	var live2 := 0
	for c in city.get("drivable_cars"):
		if c != null and is_instance_valid(c):
			live2 += 1
	_ok(live2 == want_n, "REPEAT death keeps DRIVABLE=%d  got=%d" % [want_n, live2])
	_ok(airport.get("jets").size() == 4, "REPEAT death keeps JETS=4")
	_ok(airport.get_child_count() == airport_kids,
		"REPEAT death keeps airport children  %d -> %d" % [airport_kids, airport.get_child_count()])
	var back: Node = fleet3[1]["node"]
	_ok(is_instance_valid(back) and Vector2(back.global_position.x - (fleet3[1]["pos"] as Vector3).x,
			back.global_position.z - (fleet3[1]["pos"] as Vector3).z).length() < 0.8,
		"REPEAT death brought stray car home")

	print("TEST_RESET_DONE fails=%d" % fails)
	quit()
