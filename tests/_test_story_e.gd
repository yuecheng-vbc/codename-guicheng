extends SceneTree
## 第四章主线回归测试（无头）—— M11 情报站 → M12 码头/登船/登岛 → M13 别墅终局
## 覆盖：
## - M10 结束后自动进入 M11（不再是 wip）
## - M11 对话事件、CP11
## - M12 码头终端门闩、登船事件、转场、landfall、CP12
## - M13 大门 → Boss → 证据 → 撤离四段，Boss 未死不能取证
## - 通关：CP13、campaign_completed、END 存档、通关后可回城

var city: Node
var player: Node
var boot: Node
var missions: Node
var narr: Node
var world: Node
var reg: Node
var enc: Node
var bank: Node
var station: Node
var fails := 0

func _ok(cond: bool, tag: String) -> void:
	if cond:
		print("PASS  " + tag)
	else:
		fails += 1
		print("FAIL  " + tag)

func _initialize() -> void:
	for p in ["user://story_test_%s.json" % "e",
			"user://story_test_%s.bak" % "e",
			"user://story_test_%s.tmp" % "e"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)
	var packed: PackedScene = load("res://main.tscn")
	city = packed.instantiate()
	root.add_child(city)
	for i in 20:
		await process_frame
	paused = false
	player = city.player_node
	player.ui_lock = false
	boot = city.get("story_boot")
	_ok(boot != null, "STORY_BOOT created")
	if boot != null:
		var sv = boot.get("save")
		if sv != null:
			sv.set("save_path", "user://story_test_e.json")
			sv.set("bak_path", "user://story_test_e.bak")
			sv.set("tmp_path", "user://story_test_e.tmp")
	if boot == null:
		print("TEST_STORY_E_DONE fails=%d" % fails)
		quit()
		return
	missions = boot.get("missions")
	narr = boot.get("narr")
	world = boot.get("world")
	reg = boot.get("reg")
	enc = world.get("enc")
	bank = city.get("bank")
	station = city.get("station")

	await _fast_forward_to_m11()

	# ================================================= M11 情报站
	var intel = world.get("intel")
	_ok(String(missions.current) == "M11", "M11 is current  got=%s" % String(missions.current))
	_ok(intel != null and bool(intel.get("started")), "M11 intel started")
	_ok(reg.has("intel_safehouse"), "LOC intel safehouse")
	var npc = intel.get("npc")
	_ok(npc != null and is_instance_valid(npc), "INTEL npc spawned")
	_ok(String(npc.get("title")) == "情报员", "INTEL npc title")
	_ok(String(boot.get("save").data.get("checkpoint_id", "")) == "CP10",
		"M11 starts from CP10  got=%s" % String(boot.get("save").data.get("checkpoint_id", "")))

	intel.call("_on_talk")
	await process_frame
	_ok(bool(narr.dialogue_active()), "INTEL dialogue opened")
	for i in 12:
		narr.call("_finish_dialogue")
		await process_frame
		if not bool(narr.dialogue_active()):
			break
	_ok(int(missions.progress.get("M11", {}).get("intel", 0)) == 1, "M11 intel counted")
	_ok(String(missions.current) == "M12", "M12 after intel  got=%s" % String(missions.current))
	_ok(String(boot.get("save").data.get("checkpoint_id", "")) == "CP11",
		"CHECKPOINT CP11  got=%s" % String(boot.get("save").data.get("checkpoint_id", "")))

	# ================================================= M12 码头
	var dock = world.get("dock")
	_ok(dock != null and bool(dock.get("started")), "M12 dock started")
	_ok(int(enc.alive_count("dock_guard")) == 4, "DOCK guards  n=%d" % int(enc.alive_count("dock_guard")))
	var console = dock.get("console")
	var boat = dock.get("boat")
	_ok(console != null and is_instance_valid(console), "DOCK console built")
	_ok(boat != null and is_instance_valid(boat), "DOCK boat interact built")
	# 交互点必须绑定玩家，否则 _in_range() 永远 false（按 E 没反应）
	_ok(console.get("player") != null, "DOCK console player bound")
	_ok(boat.get("player") != null, "DOCK boat player bound")
	_ok(reg.has("dock_entry") and reg.has("dock_boat_boarding"), "LOC dock registered")

	# 未清守军：终端无效
	console.call("_fire")
	await process_frame
	_ok(not bool(dock.get("secured")), "CONSOLE blocked before guards cleared")
	_ok(int(missions.progress.get("M12", {}).get("dock", 0)) == 0, "M12 dock not counted while blocked")
	# 船也不能登
	boat.call("_fire")
	await process_frame
	_ok(int(missions.progress.get("M12", {}).get("board", 0)) == 0, "BOAT blocked before dock secured")

	dock.call("debug_secure")
	await create_timer(0.4).timeout
	_ok(bool(dock.get("secured")), "DOCK secured")
	_ok(int(missions.progress.get("M12", {}).get("dock", 0)) == 1, "M12 dock counted")
	_ok(int(player.get("wanted")) == 0 or int(player.get("wanted")) <= 6, "M12 wanted sane")

	# 登船 → 短转场 → 登岛
	boat.call("_fire")
	await create_timer(0.4).timeout
	_ok(int(missions.progress.get("M12", {}).get("board", 0)) == 1, "M12 board counted")
	_ok(bool(dock.get("transit")), "DOCK transit running")
	await create_timer(2.2).timeout
	_ok(int(missions.progress.get("M12", {}).get("landfall", 0)) == 1, "M12 landfall counted")
	_ok(String(missions.current) == "M13", "M13 after landfall  got=%s" % String(missions.current))
	_ok(String(boot.get("save").data.get("checkpoint_id", "")) == "CP12",
		"CHECKPOINT CP12  got=%s" % String(boot.get("save").data.get("checkpoint_id", "")))
	var land: Vector3 = reg.pos("island_landing")
	_ok(player.global_position.distance_to(land) < 30.0,
		"PLAYER on island  d=%.1f" % player.global_position.distance_to(land))

	# ================================================= M13 岛屿终局
	var island = world.get("island")
	_ok(island != null and bool(island.get("started")), "M13 island started")
	_ok(String(missions.current) == "M13", "M13 is current")
	_ok(int(enc.alive_count("island_guard")) == 6, "ISLAND guards  n=%d" % int(enc.alive_count("island_guard")))
	_ok(island.get("boss") == null, "BOSS not spawned before gate")
	var terminal = island.get("terminal")
	_ok(terminal != null and is_instance_valid(terminal), "EVIDENCE terminal built")
	_ok(terminal.get("player") != null, "EVIDENCE terminal player bound")
	await create_timer(0.5).timeout
	terminal.call("_fire")
	await process_frame
	_ok(not bool(island.get("evidence")), "EVIDENCE blocked before boss")

	# 到大门 → Boss 出场
	player.global_position = reg.pos("island_villa_gate") + Vector3(0.0, 0.2, 0.0)
	player.velocity = Vector3.ZERO
	await create_timer(0.6).timeout
	_ok(bool(island.get("gate_reached")), "VILLA gate reached")
	_ok(int(missions.progress.get("M13", {}).get("gate", 0)) == 1, "M13 gate counted")
	var boss = island.get("boss")
	_ok(boss != null and is_instance_valid(boss), "FINAL leader spawned")
	_ok(int(enc.alive_count("island_boss")) == 1, "ONLY one final leader")
	_ok(int(missions.progress.get("M13", {}).get("leader", 0)) == 0, "LEADER not counted early")

	# Boss 未死：证据仍不能取
	await create_timer(0.4).timeout
	terminal.call("_fire")
	await process_frame
	_ok(not bool(island.get("evidence")), "EVIDENCE still blocked with boss alive")

	# 击杀唯一 Boss
	island.call("debug_kill_boss")
	await create_timer(0.6).timeout
	_ok(int(missions.progress.get("M13", {}).get("leader", 0)) == 1, "M13 leader counted")
	_ok(bool(island.get("boss_down")), "BOSS down")

	# 取证
	terminal.call("_fire")
	await create_timer(0.3).timeout
	_ok(bool(island.get("evidence")), "EVIDENCE collected")
	_ok(int(missions.progress.get("M13", {}).get("evidence", 0)) == 1, "M13 evidence counted")
	_ok(String(missions.current) == "M13", "M13 still active before extraction")

	# 撤离
	player.global_position = reg.pos("island_extraction") + Vector3(0.0, 0.2, 0.0)
	player.velocity = Vector3.ZERO
	await create_timer(0.7).timeout
	_ok(int(missions.progress.get("M13", {}).get("extract", 0)) == 1, "M13 extraction counted")
	_ok(String(missions.current) == "", "CAMPAIGN ends  current='%s'" % String(missions.current))
	_ok(String(missions.parked_at) == "END", "PARKED at END")
	_ok(String(boot.get("save").data.get("checkpoint_id", "")) == "CP13",
		"CHECKPOINT CP13  got=%s" % String(boot.get("save").data.get("checkpoint_id", "")))
	_ok(String(boot.get("save").data.get("current_mission_id", "")) == "END",
		"SAVE records END  got=%s" % String(boot.get("save").data.get("current_mission_id", "")))
	_ok(bool(boot.get("save").flag("campaign_completed")), "FLAG campaign_completed")
	_ok(int(player.get("wanted_max")) == 5, "WANTED_MAX restored 5  got=%d" % int(player.get("wanted_max")))
	_ok(narr.defs().has("ending"), "ENDING call defined")

	# ================================================= 存档 / 回城
	_ok(bool(boot.get("save").load_save()), "SAVE loads")
	var d: Dictionary = boot.get("save").data
	_ok(int(d.get("objective_progress", {}).get("M13", {}).get("extract", 0)) == 1,
		"SAVE keeps M13 escape")
	_ok(str(d.get("checkpoint_id", "")) == "CP13", "SAVE keeps CP13")

	# 通关后从岛上回城（继续自由探索）
	island.call("_on_return_used", "debug")
	for i in 40:
		await create_timer(0.1).timeout
		if player.global_position.distance_to(reg.pos("dock_entry")) < 25.0 \
				and not bool(player.get("ui_lock")):
			break
	var dp: Vector3 = reg.pos("dock_entry")
	_ok(player.global_position.distance_to(dp) < 25.0,
		"RETURN to city  d=%.1f" % player.global_position.distance_to(dp))
	_ok(not bool(player.get("ui_lock")), "CONTROL restored after return")

	# ================================================= 剧情死亡 → 医院
	var hp_pos: Vector3 = city.get("hospital_pos")
	player.call("_knock_out")
	await create_timer(2.2).timeout
	_ok(player.global_position.distance_to(hp_pos) < 12.0,
		"STORY death respawns at hospital  d=%.1f" % player.global_position.distance_to(hp_pos))
	_ok(int(player.get("wanted")) == 0, "STORY death clears wanted")

	# ================================================= END 读档不启动空任务
	boot.call("_apply_save")
	await create_timer(0.3).timeout
	_ok(String(missions.current) == "", "RESTORE END keeps no mission")
	_ok(String(missions.parked_at) == "END", "RESTORE END keeps parked")

	if boot != null and boot.get("save") != null:
		boot.get("save").call("wipe")
	print("TEST_STORY_E_DONE fails=%d" % fails)
	quit()

# ---------------------------------------------------------------- 快速推进到 M11
func _fast_forward_to_m11() -> void:
	boot.call("_pick", "story")
	boot.call("intro_skip")
	for i in 6:
		await process_frame
	narr.call("_finish")
	await process_frame
	player.give_weapon("p92")
	await process_frame
	for t in world.targets:
		if is_instance_valid(t) and not bool(t.get("done")):
			t.call("_complete")
	await process_frame
	var assault = world.get("assault")
	assault.call("debug_force_assault")
	await process_frame
	assault.get("console").call("_fire")
	await process_frame
	for g in enc.guards:
		if is_instance_valid(g) and String(g.get("tag")) == "police_roof":
			g.call("take_hit", 9999.0)
	await process_frame
	player.global_position = reg.pos("police_station_roof") + Vector3(0.0, 1.0, 0.0)
	player.velocity = Vector3.ZERO
	await create_timer(0.5).timeout
	var heli = station.get("heli")
	heli.set("driving", true)
	heli.global_position = reg.pos("police_helicopter_pad") + Vector3(220.0, 0.0, 0.0)
	for i in 10:
		await process_frame
	player.set("hp", 100000.0)
	var companion = world.get("companion")
	var npc = companion.get("npc")
	player.global_position = (npc as Node3D).global_position + Vector3(1.0, 0.0, 1.0)
	await process_frame
	companion.call("_on_talk")
	await process_frame
	for i in 12:
		narr.call("_finish_dialogue")
		await process_frame
		if not bool(narr.dialogue_active()):
			break
	var path: Array = (npc as Node3D).get("path")
	(npc as Node3D).set("wp", path.size() - 1)
	(npc as Node3D).global_position = path[path.size() - 1]
	player.global_position = path[path.size() - 1] + Vector3(2.0, 0.0, 0.0)
	for i in 30:
		await process_frame
		if String(missions.current) != "M06":
			break
	bank.call("on_blast", bank.call("vault_door_pos"), 8.5)
	await process_frame
	world.get("heist").get("bag").call("_fire")
	await process_frame
	# M08 → M09 → M10（用调试推进，真实链路在 _test_story_d 已覆盖）
	missions.progress["M08"] = {"waves": 2}
	world.get("siege").call("debug_escape")
	await create_timer(0.5).timeout
	var hq = world.get("hq")
	hq.call("debug_clear_outer")
	await create_timer(0.3).timeout
	hq.get("terminal").call("_fire")
	await create_timer(0.3).timeout
	# M09 四段式：切链 → 清楼内 → 楼内清空后司令才在二楼登场
	hq.call("debug_clear_interior")
	await create_timer(0.3).timeout
	var hq_boss = hq.get("boss")
	if hq_boss != null and is_instance_valid(hq_boss):
		hq_boss.call("take_hit", 99999.0)
	await create_timer(0.5).timeout
	world.get("tank").call("debug_escape")
	await create_timer(0.4).timeout
	_ok(String(missions.current) == "M11", "FAST-FORWARD reached M11  got=%s" % String(missions.current))
