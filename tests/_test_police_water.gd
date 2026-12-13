extends SceneTree
## 警力下水 / 掉地下 —— 真实世界回归（headless）
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/_test_police_water.gd
##
## 覆盖三个已知坑：
##   1) 出警点（police_spawn_point_far）落在桥下 / 护城河里 → 警车"开在水上"，
##      警员下车后集体泡在水里；
##   2) 被车撞翻（_car_hit_cop）后关掉碰撞层 → 掉进地面以下，还能继续开枪；
##   3) 步行警察追玩家时直接走进护城河。

var city: Node
var main: Node
var boot: Node
var player: Node
var fails := 0
var passes := 0

func ck(cond: bool, msg: String) -> void:
	if cond:
		passes += 1
	else:
		fails += 1
		print("FAIL  ", msg)


func _initialize() -> void:
	root.size = Vector2i(960, 540)
	city = (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(city)
	for i in 40:
		await process_frame
	main = city
	player = city.get("player_node")
	for n in city.find_children("*", "Node", true, false):
		var sc: Script = n.get_script()
		if sc != null and sc.resource_path.contains("StoryBootstrap"):
			boot = n
			break
	var sv = boot.get("save")
	if sv != null:
		sv.set("save_path", "user://police_water.json")
		sv.set("bak_path", "user://police_water.bak")
		sv.set("tmp_path", "user://police_water.tmp")
		sv.call("wipe")
	boot.call("_pick", "story_new")
	paused = false
	for i in 30:
		await process_frame

	await _test_spawn_points()
	await _test_rammed_cop_collision()
	await _test_cop_water_walk()

	print("POLICEWATER_RESULT %d PASS / %d FAIL" % [passes, fails])
	quit(0 if fails == 0 else 1)


# ---------------------------------------------------------------- 1) 出警点
func _test_spawn_points() -> void:
	# 内城偏东：x>46 时出警点会被推到东桥上（|x|∈176..320 就是护城河）
	var cases := [
		Vector3(100.0, 1.2, 20.0),
		Vector3(-100.0, 1.2, -20.0),
		Vector3(0.0, 1.2, 100.0),
		Vector3(0.0, 1.2, -100.0),
		Vector3(40.0, 1.2, 360.0),
		Vector3(-40.0, 1.2, -360.0),
	]
	for pp in cases:
		player.global_position = pp
		var p: Vector3 = main.call("police_spawn_point_far", 70.0, -1)
		var m := maxf(absf(p.x), absf(p.z))
		var on_bridge := (absf(p.z) < 13.0 or absf(p.x) < 13.0) and m > 150.0 and m < 330.0
		var wet: bool = bool(main.call("in_pond", p, 0.0))
		ck(not wet, "玩家在 %s 时出警点落水: %s" % [pp, p])
		# 桥面出警必须贴在桥面高度（4.85 左右），不能停在 0.6
		if on_bridge:
			ck(p.y > 3.0, "桥上的出警点高度只有 %.2f（应在桥面 ≈4.8）: %s" % [p.y, p])
		else:
			ck(p.y >= 0.0 and p.y < 1.2, "岸上出警点高度异常 %.2f: %s" % [p.y, p])

	# 真的起一套警力，跑 5 秒看车有没有沉进水里
	player.global_position = Vector3(100.0, 1.2, 20.0)
	main.call("on_bank_alarm", null)
	for i in 700:
		await process_frame
	var in_water := 0
	var under := 0
	var checked := 0
	for unit in main.get("police").get("units"):
		if unit == null or not is_instance_valid(unit):
			continue
		var car = unit.get("car")
		if car == null or not is_instance_valid(car):
			continue
		checked += 1
		if bool(main.call("in_pond", car.global_position, 0.0)):
			in_water += 1
		if car.global_position.y < -1.0:
			under += 1
	ck(checked > 0, "银行报警后没有任何警车")
	ck(in_water == 0, "有 %d/%d 辆警车泡在水里" % [in_water, checked])
	ck(under == 0, "有 %d/%d 辆警车沉到水下" % [under, checked])
	main.call("police_clear")
	for i in 10:
		await process_frame


# ---------------------------------------------------------------- 2) 被撞翻不下沉
func _test_rammed_cop_collision() -> void:
	var squad: Node = preload("res://scripts/Police.gd").new()
	main.add_child(squad)
	squad.call("setup", main, Vector3(100.0, 0.2, 20.0))
	for i in 5:
		await process_frame
	var cops: Array = squad.get("cops")
	ck(cops.size() > 0, "小队没有警察")
	if cops.is_empty():
		squad.queue_free()
		return
	var cop = cops[0]
	var start: Vector3 = cop.body.global_position
	# 直接按接口撞一次：37km/h
	var fwd := Vector3(1.0, 0.0, 0.0)
	cop.body.global_position = Vector3(100.0, 0.6, 20.0)
	squad.call("hit_cop", 0, 0.0)
	cop.hp = 9999.0            # 别被撞死，只看硬直期间会不会掉下去
	squad.call("car_hit_cops", cop.body.global_position - fwd * 2.0, fwd, 10.5, 1.5, 2.2)
	ck(float(cop.hp) < 9999.0, "撞警察没有造成伤害")
	var low := 99.0
	for i in 90:
		await process_frame
		low = minf(low, cop.body.global_position.y)
	ck(low > -3.0, "被撞后警察掉到地面以下（最低 y=%.2f）" % low)
	ck(cop.body.collision_layer != 0, "被撞后碰撞层被关掉（还能继续穿越地面）")
	squad.call("despawn")


# ---------------------------------------------------------------- 3) 不走进河里
func _test_cop_water_walk() -> void:
	var squad: Node = preload("res://scripts/Police.gd").new()
	main.add_child(squad)
	# 河内岸边集合；玩家站在河面正中（坐标在水里）→ 警察不许跟着下水
	var shore := Vector3(168.0, 0.6, 0.0)
	squad.call("setup", main, shore, 2)
	for i in 5:
		await process_frame
	squad.set("phase", 1)              # Phase.FOOT
	squad.call("_exit_car")
	player.global_position = Vector3(200.0, 0.2, 0.0)
	var worst := 0
	for i in 260:
		await process_frame
		for c in squad.get("cops"):
			if c != null and c.alive and bool(main.call("in_pond", c.body.global_position, 0.0)):
				worst += 1
	ck(worst == 0, "有警察走进护城河（累计 %d 帧泡水）" % worst)
	# 已经泡在水里的警察要被拉回岸上（防掉地下 / 掉水里）
	var c0 = squad.get("cops")[0]
	if c0 != null:
		c0.body.global_position = Vector3(210.0, -1.2, 0.0)
		for i in 30:
			await process_frame
		var q: Vector3 = c0.body.global_position
		ck(not bool(main.call("in_pond", q, 0.0)), "泡水的警察没被拉回岸上: %s" % q)
	squad.call("despawn")
