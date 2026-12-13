extends SceneTree
## 占领设施守军：会不会生成在水里 / 追人追到河里
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/_test_occ_water.gd

var city: Node
var main: Node
var player: Node
var boot: Node
var world: Node
var fails := 0
var passes := 0

func ck(cond: bool, msg: String) -> void:
	if cond:
		passes += 1
	else:
		fails += 1
		print("FAIL  ", msg)

## 水面（护城河）：|max(x,z)| ∈ (176, 282)。岸顶石沿在 281.2~282 上，
## 站在石沿上不算"在水里"，所以判"真的掉下水"要再加高度条件（水面 -1.6）。
func _over_river(p: Vector3) -> bool:
	var m := maxf(absf(p.x), absf(p.z))
	return m > 176.0 and m < 280.5

func _in_water(p: Vector3) -> bool:
	return _over_river(p) and p.y < -0.8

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
		sv.set("save_path", "user://occ_water.json")
		sv.set("bak_path", "user://occ_water.bak")
		sv.set("tmp_path", "user://occ_water.tmp")
		sv.call("wipe")
	boot.call("_pick", "story_new")
	paused = false
	for i in 30:
		await process_frame

	world = boot.get("world")
	world.call("spawn_targets")
	for i in 10:
		await process_frame
	var enc: Node = world.get("enc")
	var all: Array = enc.get("guards")
	print("OCC guards=%d" % all.size())
	var wet_spawn := 0
	for g in all:
		if g == null or not is_instance_valid(g):
			continue
		var p: Vector3 = (g as Node3D).global_position
		if _over_river(p):
			wet_spawn += 1
			print("  · 生成在水面上: %s home=%s" % [p, g.get("home")])
	ck(wet_spawn == 0, "有 %d 名守军直接生成在护城河上方" % wet_spawn)

	# 让玩家走到检查站边上（站台上），看守军追击会不会下水
	var target: Vector3 = Vector3(150.0, 0.4, 292.0)
	player.global_position = target
	var wet_frames := 0
	var lowest := 99.0
	for i in 400:
		await process_frame
		for g in all:
			if g == null or not is_instance_valid(g) or not bool(g.get("alive")):
				continue
			var p: Vector3 = (g as Node3D).global_position
			lowest = minf(lowest, p.y)
			if _in_water(p):
				wet_frames += 1
	print("OCC lowest_y=%.2f wet_frames=%d" % [lowest, wet_frames])
	ck(wet_frames == 0, "追击过程中有守军掉进护城河（累计 %d 帧）" % wet_frames)
	ck(lowest > -0.8, "守军掉到水面以下（最低 y=%.2f）" % lowest)

	# 守军离家距离：不要求"只守一个人",但绝不该跑出据点太远
	var far := 0.0
	for g in all:
		if g == null or not is_instance_valid(g) or not bool(g.get("alive")):
			continue
		far = maxf(far, (g as Node3D).global_position.distance_to(g.get("home")))
	print("OCC max_leash=%.1f" % far)
	ck(far < 26.0, "守军追出据点 %.1f m（应当守在自己的岗位附近）" % far)

	# 银行报警的增援警车从 130m 外开来：在河边这个位置也不许开进/走进水里
	main.call("on_bank_alarm", null)
	for i in 700:
		await process_frame
	var hq = main.get("police")
	var cars := 0
	var bad_cars := 0
	var bad_cops := 0
	if hq != null and is_instance_valid(hq):
		for u in hq.get("units"):
			if u == null or not is_instance_valid(u):
				continue
			var car = u.get("car")
			if car != null and is_instance_valid(car):
				cars += 1
				if car.global_position.y < -0.8:
					bad_cars += 1
			for c in u.get("cops"):
				if c != null and c.alive and c.body.visible and c.body.global_position.y < -0.8:
					bad_cops += 1
	ck(cars > 0, "河边报警后没有增援警车")
	ck(bad_cars == 0, "有 %d/%d 辆警车开进了护城河" % [bad_cars, cars])
	ck(bad_cops == 0, "有 %d 名增援警察掉进护城河" % bad_cops)

	print("OCCWATER_RESULT %d PASS / %d FAIL" % [passes, fails])
	quit(0 if fails == 0 else 1)
