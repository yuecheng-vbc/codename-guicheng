extends SceneTree
## 专项：M08 中死亡 → 医院 / 星级0 / 围剿中止；回到银行才重启；敌机可被枪/RPG伤害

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

func _ok(c: bool, t: String) -> void:
	if c: print("PASS  " + t)
	else:
		fails += 1
		print("FAIL  " + t)

func _initialize() -> void:
	for p in ["user://story_test_death.json", "user://story_test_death.bak",
			"user://story_test_death.tmp"]:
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
	var sv = boot.get("save")
	sv.set("save_path", "user://story_test_death.json")
	sv.set("bak_path", "user://story_test_death.bak")
	sv.set("tmp_path", "user://story_test_death.tmp")
	sv.call("wipe")
	missions = boot.get("missions")
	narr = boot.get("narr")
	world = boot.get("world")
	reg = boot.get("reg")
	enc = world.get("enc")
	bank = city.get("bank")
	station = city.get("station")
	await _fast_forward_to_m08()

	var siege = world.get("siege")
	_ok(bool(siege.get("active")), "SIEGE active")
	_ok(int(player.get("wanted")) == 6, "SIEGE wanted 6")
	await create_timer(1.6).timeout
	var helis: Array = siege.get("helis")
	_ok(helis.size() >= 1, "HELI spawned  n=%d" % helis.size())
	if helis.size() >= 1:
		var h = helis[0]
		var hp0 := float(h.get("hp"))
		_ok(bool(siege.call("proj_hit", (h as Node3D).global_position, 1.9)), "HELI proj_hit")
		var res: Dictionary = city.call("trace_shot",
			(h as Node3D).global_position + Vector3(0.0, 0.0, -12.0), Vector3(0, 0, 1), [])
		_ok(str(res.get("kind", "")) == "cop" and res.get("unit") == siege,
			"BULLET trace hits siege heli  kind=%s" % str(res.get("kind", "")))
		if str(res.get("kind", "")) == "cop":
			city.call("shot_cop", 120.0, res.get("unit"), int(res.get("idx", 0)))
		_ok(float(h.get("hp")) < hp0 or bool(h.get("dead")), "HELI takes gun damage")
		var hp1 := float(h.get("hp"))
		city.call("blast_at", (h as Node3D).global_position, 6.0, 150.0, 0.0, false)
		await process_frame
		_ok(float(h.get("hp")) < hp1 or bool(h.get("dead")), "HELI takes RPG blast damage")

	# 死亡
	var hp_pos: Vector3 = city.get("hospital_pos")
	player.call("_knock_out")
	await create_timer(2.3).timeout
	_ok(player.global_position.distance_to(hp_pos) < 12.0, "RESPAWN at hospital")
	_ok(int(player.get("wanted")) == 0, "WANTED 0 after death")
	_ok(not bool(siege.get("active")), "SIEGE aborted on death")
	_ok((siege.get("helis") as Array).is_empty(), "SIEGE helis cleared")
	_ok(int(siege.get("cleared")) == 0, "SIEGE progress cleared")
	_ok(int(missions.progress.get("M08", {}).get("waves", 0)) == 0, "M08 waves reset")
	_ok(String(missions.current) == "M08", "M08 still current (waiting restart)")

	# 回到银行 → 自动重新开始
	player.global_position = reg.pos("bank_outer_rally") + Vector3(0.0, 0.2, 0.0)
	player.velocity = Vector3.ZERO
	await create_timer(1.2).timeout
	_ok(bool(siege.get("active")), "SIEGE restarts near bank")
	_ok(int(player.get("wanted")) == 6, "WANTED 6 after restart")

	sv.call("wipe")
	print("TEST_STORY_DEATH_DONE fails=%d" % fails)
	quit()

func _fast_forward_to_m08() -> void:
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
