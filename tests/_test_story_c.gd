extends SceneTree
## 第二章主线回归测试（无头）
## 覆盖：M00→M01→M02→M03（警局攻坚/终端/楼顶）→M04（直升机撤离）
##       →M05（长官会面）→M06（带路到银行）→M07（金库破门 + 资金 +5,000,000 幂等）
##       →M08 停靠（本章完成）+ 检查点 CP07 + 剧情金库门闩

var city: Node
var player: Node
var boot: Node
var missions: Node
var narr: Node
var world: Node
var reg: Node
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
	# 测剧情链前先清存档（user:// 是跨脚本共享的）
	for p in ["user://story_test_%s.json" % "c",
			"user://story_test_%s.bak" % "c",
			"user://story_test_%s.tmp" % "c"]:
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
			sv.set("save_path", "user://story_test_c.json")
			sv.set("bak_path", "user://story_test_c.bak")
			sv.set("tmp_path", "user://story_test_c.tmp")
	if boot == null:
		print("TEST_STORY_C_DONE fails=%d" % fails)
		quit()
		return
	missions = boot.get("missions")
	narr = boot.get("narr")
	world = boot.get("world")
	reg = boot.get("reg")
	bank = city.get("bank")
	station = city.get("station")

	# ---------------- 进入剧情模式 ----------------
	boot.call("_pick", "story")
	boot.call("intro_skip")
	for i in 6:
		await process_frame
	# 开场电话 5 秒自动接听，无头环境帧间隔大时可能已经播完 → 接受 M00/M01 两种
	_ok(String(missions.current) in ["M00", "M01"],
		"M00/M01 running  current=%s" % String(missions.current))
	_ok(player.money == 2000, "STORY MONEY=2000  got=%d" % int(player.money))
	var ap: Vector3 = reg.pos("airport_spawn")
	_ok(player.global_position.distance_to(ap) < 12.0,
		"STORY spawn at airport  d=%.1f" % player.global_position.distance_to(ap))
	_ok(int(player.get("wanted_max")) == 6, "WANTED_MAX=6  got=%d" % int(player.get("wanted_max")))

	# ---------------- M00：打完开场电话 ----------------
	narr.call("_finish")
	await process_frame
	_ok(String(missions.current) == "M01", "M01 after intro call  current=%s" % String(missions.current))

	# ---------------- M01：领枪 ----------------
	player.give_weapon("p92")
	await process_frame
	_ok(String(missions.current) == "M02", "M02 after weapon  current=%s" % String(missions.current))

	# ---------------- M02：三个占领目标 ----------------
	for t in world.targets:
		if is_instance_valid(t) and not bool(t.get("done")):
			t.call("_complete")
	await process_frame
	_ok(String(missions.current) == "M03", "M03 after targets  current=%s" % String(missions.current))

	# ---------------- 剧情金库门闩（M07 之前打不开） ----------------
	_ok(String(bank.get("story_gate")) == "locked", "VAULT locked before M07  gate=%s" %
		String(bank.get("story_gate")))
	var opened_early: bool = bool(bank.call("on_blast", bank.call("vault_door_pos"), 8.5))
	_ok(not opened_early and not bool(bank.get("vault_open")),
		"VAULT resists early blast  open=%s" % str(bank.get("vault_open")))

	# ---------------- M03：攻坚 / 终端 / 楼顶 ----------------
	var assault = world.get("assault")
	_ok(assault != null, "ASSAULT module ready")
	var con = assault.get("console")
	_ok(con != null and is_instance_valid(con), "CONSOLE built")
	_ok(reg.has("police_control_console") and reg.has("police_station_roof"),
		"LOC registered (console/roof)")
	_ok(world.targets.size() == 3 and world.get("enc") != null, "ENCOUNTER alive")

	# 进院 → 交战
	assault.call("debug_force_assault")
	await process_frame
	_ok(bool(station.get("hostile")), "STATION hostile after assault")
	var prog: Dictionary = missions.progress.get("M03", {})
	_ok(int(prog.get("entry", 0)) == 1, "M03 entry counted  %s" % str(prog))

	# 一层终端（E）
	con.call("_fire")
	await process_frame
	_ok(int(missions.progress.get("M03", {}).get("console", 0)) == 1, "M03 console counted")

	# 楼顶：清掉楼顶守卫 + 站上停机坪
	var enc = world.get("enc")
	for g in enc.guards:
		if is_instance_valid(g) and String(g.get("tag")) == "police_roof":
			g.call("take_hit", 9999.0)
	await process_frame
	_ok(int(enc.alive_count("police_roof")) == 0, "ROOF guards cleared")
	var roof_pos: Vector3 = reg.pos("police_station_roof")
	player.global_position = roof_pos + Vector3(0.0, 1.0, 0.0)
	player.velocity = Vector3.ZERO
	# 触发区每 0.2 秒真实时间轮询一次，无头环境帧间隔极小，必须按真实时间等
	for i in 400:
		await process_frame
		if int(missions.progress.get("M03", {}).get("roof", 0)) == 1:
			break
	await create_timer(0.3).timeout
	_ok(int(missions.progress.get("M03", {}).get("roof", 0)) == 1, "M03 roof counted")
	_ok(String(missions.current) == "M04", "M04 after roof  current=%s" % String(missions.current))
	station.call("despawn_all")

	# ---------------- M04：直升机撤离 ----------------
	var heli = station.get("heli")
	_ok(heli != null and is_instance_valid(heli), "HELI present on pad")
	heli.set("driving", true)
	heli.global_position = reg.pos("police_helicopter_pad") + Vector3(220.0, 0.0, 0.0)
	for i in 10:
		await process_frame
	_ok(String(missions.current) == "M05", "M05 after extraction  current=%s" % String(missions.current))

	# ---------------- M05：长官会面 ----------------
	var companion = world.get("companion")
	_ok(companion != null, "COMPANION module ready")
	_ok(reg.has("commander_meet_point"), "LOC meet point")
	var npc = companion.get("npc")
	_ok(npc != null and is_instance_valid(npc), "NPC spawned")
	player.global_position = (npc as Node3D).global_position + Vector3(1.0, 0.0, 1.0)
	await process_frame
	companion.call("_on_talk")
	await process_frame
	_ok(bool(narr.dialogue_active()), "DIALOGUE panel opened")
	# 直接走完对话
	for i in 12:
		narr.call("_finish_dialogue")
		await process_frame
		if not bool(narr.dialogue_active()):
			break
	_ok(int(missions.progress.get("M05", {}).get("contact", 0)) == 1, "M05 contact counted")
	_ok(String(missions.current) == "M06", "M06 after contact  current=%s" % String(missions.current))

	# ---------------- M06：带路到银行 ----------------
	var path: Array = (npc as Node3D).get("path")
	_ok(path.size() >= 2, "ESCORT path built  pts=%d" % path.size())
	_ok(path.size() > 3, "ESCORT path multi-segment  pts=%d" % path.size())
	# 让长官"走到终点"（正常是走过去，测试里直接把路点指针推到末尾）
	var last: Vector3 = path[path.size() - 1]
	(npc as Node3D).set("wp", path.size() - 1)
	(npc as Node3D).global_position = last
	player.global_position = last + Vector3(2.0, 0.0, 0.0)
	for i in 30:
		await process_frame
		if String(missions.current) != "M06":
			break
	_ok(int(missions.progress.get("M06", {}).get("arrive", 0)) == 1, "M06 arrive counted")
	_ok(String(missions.current) == "M07", "M07 after escort  current=%s" % String(missions.current))
	_ok(player.inventory.has("rpg"), "RPG granted  inv=%s" % str(player.inventory.keys()))

	# ---------------- M07：炸门 + 取钱 ----------------
	_ok(String(bank.get("story_gate")) == "armed", "VAULT armed in M07  gate=%s" %
		String(bank.get("story_gate")))
	var money0: int = int(player.money)
	var opened: bool = bool(bank.call("on_blast", bank.call("vault_door_pos"), 8.5))
	await process_frame
	_ok(opened and bool(bank.get("vault_open")), "VAULT breached")
	_ok(int(missions.progress.get("M07", {}).get("breach", 0)) == 1, "M07 breach counted")

	var bag = world.get("heist").get("bag")
	_ok(bag != null and is_instance_valid(bag), "FUNDS bag in vault")
	bag.call("_fire")
	await process_frame
	_ok(int(missions.progress.get("M07", {}).get("funds", 0)) == 1, "M07 funds counted")
	_ok(int(player.money) == money0 + 5000000, "MONEY +5000000  %d -> %d" %
		[money0, int(player.money)])

	# 幂等：再触发一次拾取不能再加钱
	bag.call("_fire")
	await process_frame
	_ok(int(player.money) == money0 + 5000000, "MONEY idempotent  got=%d" % int(player.money))

	_ok(String(missions.current) == "M08", "M08 started after bank  current=%s" % String(missions.current))
	_ok(bool(world.get("siege").get("active")), "SIEGE module active")
	_ok(int(player.get("wanted")) == 6, "SIEGE wanted=6  got=%d" % int(player.get("wanted")))
	_ok(String(boot.get("save").data.get("checkpoint_id", "")) == "CP07",
		"CHECKPOINT CP07  got=%s" % String(boot.get("save").data.get("checkpoint_id", "")))
	_ok(bool(boot.get("save").flag("bank_funds_collected")), "FLAG bank_funds_collected")

	# ---------------- 读档恢复 ----------------
	var saved_money: int = int(player.money)
	var ok_load: bool = bool(boot.get("save").load_save())
	_ok(ok_load, "SAVE loads")
	_ok(int(boot.get("save").data.get("objective_progress", {}).get("M07", {}).get("funds", 0)) == 1,
		"SAVE keeps M07 funds")
	_ok(int(boot.get("save").data.get("player", {}).get("money", 0)) == saved_money,
		"SAVE keeps money")
	_ok(bool(boot.get("save").data.get("committed_rewards", {}).get("M07_FUNDS_5000000", false)),
		"SAVE records reward txn")

	if boot != null and boot.get("save") != null:
		boot.get("save").call("wipe")
	print("TEST_STORY_C_DONE fails=%d" % fails)
	quit()
