extends SceneTree
## 平民伤亡 → 报警阈值：死 2 个不出警，死第 3 个才出警
var city: Node
var fails := 0
var checks := 0

func _ok(c: bool, tag: String) -> void:
	checks += 1
	if c:
		print("PASS  " + tag)
	else:
		fails += 1
		print("FAIL  " + tag)

func _kill_one() -> void:
	for q in city.get("pedestrians"):
		if not q.dead:
			city.call("shot_ped", q, 999.0, Vector3.FORWARD, q.node.global_position)
			return

func _initialize() -> void:
	city = load("res://main.tscn").instantiate()
	root.add_child(city)
	for i in 20:
		await process_frame
	paused = false
	var p = city.get("player_node")
	_ok(int(p.get("wanted")) == 0, "start wanted=0")

	_kill_one()
	await process_frame
	_ok(city.get("police") == null, "1 kill: no police")
	_ok(int(p.get("wanted")) == 0, "1 kill: wanted still 0  got=%d" % int(p.get("wanted")))

	_kill_one()
	await process_frame
	_ok(city.get("police") == null, "2 kills: no police")
	_ok(int(p.get("wanted")) == 0, "2 kills: wanted still 0  got=%d" % int(p.get("wanted")))

	_kill_one()
	await process_frame
	_ok(city.get("police") != null, "3rd kill: police dispatched")
	_ok(int(p.get("wanted")) >= 1, "3rd kill: wanted>=1  got=%d" % int(p.get("wanted")))

	_kill_one()
	await process_frame
	_ok(int(p.get("wanted")) >= 2, "4th kill: wanted>=2  got=%d" % int(p.get("wanted")))

	# 撞人：低速不伤、高速才可能死
	var ped = null
	for q in city.get("pedestrians"):
		if not q.dead:
			ped = q
			break
	ped.hp = 100.0
	ped.stun = 0.0
	var pos: Vector3 = ped.node.global_position - Vector3(3.0, 0.66, 0.0)
	city.call("car_hit_pedestrians", pos, Vector3.RIGHT, 3.0, 0.93, 2.2)
	_ok(ped.hp >= 100.0, "car 3m/s: no damage  hp=%.0f" % ped.hp)
	ped.stun = 0.0
	ped.hp = 100.0
	city.call("car_hit_pedestrians", pos, Vector3.RIGHT, 8.0, 0.93, 2.2)
	_ok(ped.hp >= 95.0, "car 8m/s(29km/h): alive  hp=%.0f" % ped.hp)
	print("PEDALARM_DONE checks=%d fails=%d" % [checks, fails])
	quit()
