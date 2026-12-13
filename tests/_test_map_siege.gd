extends SceneTree
## 验证：滨河绿地图标 + 突围区范围 + M08 击落直升机的任务进度
var city: Node
var boot: Node
var player: Node
var missions: Node
var world: Node
var reg: Node
var mm: Node
var fails := 0

func _ok(c: bool, t: String) -> void:
	if c: print("PASS  " + t)
	else:
		fails += 1
		print("FAIL  " + t)

func _initialize() -> void:
	var packed: PackedScene = load("res://main.tscn")
	city = packed.instantiate()
	root.add_child(city)
	for i in 20:
		await process_frame
	paused = false
	player = city.player_node
	boot = city.get("story_boot")
	var sv = boot.get("save")
	if sv != null:
		sv.set("save_path", "user://story_test_map.json")
		sv.set("bak_path", "user://story_test_map.bak")
		sv.set("tmp_path", "user://story_test_map.tmp")
		sv.call("wipe")
	boot.call("_pick", "story")
	boot.call("intro_skip")
	missions = boot.get("missions")
	world = boot.get("world")
	reg = boot.get("reg")
	mm = player.get("minimap")
	await create_timer(0.5).timeout

	# 地图常驻地标：滨河绿地
	var lms: Array = city.call("map_landmarks")
	var park = null
	for lm in lms:
		if str(lm.get("kind", "")) == "park":
			park = lm
	_ok(park != null, "LANDMARK 滨河绿地 exists")
	if park != null:
		var gp: Vector3 = reg.pos("siege_escape_zone")
		_ok(absf(float(park.get("x", 0.0)) - gp.x) < 2.0
			and absf(float(park.get("z", 0.0)) - gp.z) < 2.0,
			"LANDMARK at escape zone  (%.0f,%.0f)" % [float(park["x"]), float(park["z"])])

	# 直接进 M08，检查剧情标记带范围
	player.global_position = reg.pos("bank_outer_rally") + Vector3(0.0, 0.2, 0.0)
	player.velocity = Vector3.ZERO
	missions.call("start_mission", "M08")
	await create_timer(0.8).timeout
	_ok(String(missions.current) == "M08", "M08 current")
	var marks: Array = mm.get("story_markers")
	_ok(marks.size() >= 1, "MARKER present  n=%d" % marks.size())
	if marks.size() >= 1:
		var it: Dictionary = marks[0]
		_ok(absf(float(it.get("x", 0.0)) - reg.pos("siege_escape_zone").x) < 2.0,
			"MARKER at green belt")
		_ok(float(it.get("area", 0.0)) > 0.0, "MARKER has area  %.1f" % float(it.get("area", 0.0)))
		_ok(str(it.get("label", "")) == "突围点",
			"MARKER label  %s" % str(it.get("label", "")))

	# 击落一架直升机 → waves 进度 +1
	await create_timer(1.6).timeout
	var siege = world.get("siege")
	var hs: Array = siege.get("helis")
	_ok(hs.size() >= 1, "HELI spawned  n=%d" % hs.size())
	if hs.size() >= 1:
		siege.call("hit_cop", 0, 99999.0)
	await create_timer(0.4).timeout
	_ok(int(missions.progress.get("M08", {}).get("waves", 0)) == 1,
		"HELI down counts  %s" % str(missions.progress.get("M08", {})))

	if sv != null:
		sv.call("wipe")
	print("TEST_MAP_SIEGE_DONE fails=%d" % fails)
	quit()
