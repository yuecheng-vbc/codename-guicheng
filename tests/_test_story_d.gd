extends SceneTree
## 第三章主线回归测试（无头）—— M08 六星围剿 → M09 地区指挥部 → M10 铁甲追猎
## 覆盖：
## - M07 完成后自动进入 M08（不再是 wip 停靠）
## - 六星强制维持 / 空降兵落地 / 两波清空 / 突围区
## - M09 外围 → 终端 → 唯一 Boss 三段判定
## - M10 坦克不可摧毁（无受击接口）、南桥三段判定、过桥后停火
## - CP08/CP09/CP10 与"停在 M11"的存档记录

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
	for p in ["user://story_test_%s.json" % "d",
			"user://story_test_%s.bak" % "d",
			"user://story_test_%s.tmp" % "d"]:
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
			sv.set("save_path", "user://story_test_d.json")
			sv.set("bak_path", "user://story_test_d.bak")
			sv.set("tmp_path", "user://story_test_d.tmp")
	if boot == null:
		print("TEST_STORY_D_DONE fails=%d" % fails)
		quit()
		return
	missions = boot.get("missions")
	narr = boot.get("narr")
	world = boot.get("world")
	reg = boot.get("reg")
	enc = world.get("enc")
	bank = city.get("bank")
	station = city.get("station")

	await _fast_forward_to_m08()

	# ================================================= M08 六星围剿
	var siege = world.get("siege")
	_ok(siege != null and bool(siege.get("active")), "M08 siege active")
	_ok(String(missions.current) == "M08", "M08 is current  got=%s" % String(missions.current))
	_ok(int(player.get("wanted")) == 6, "M08 wanted=6  got=%d" % int(player.get("wanted")))
	_ok(String(boot.get("save").data.get("checkpoint_id", "")) == "CP07",
		"M08 starts from CP07  got=%s" % String(boot.get("save").data.get("checkpoint_id", "")))

	# 等第一波落地 + 第一架敌机出现
	await create_timer(3.4).timeout
	_ok(int(enc.alive_count("siege")) >= 3, "AIRDROP landed  alive=%d" % int(enc.alive_count("siege")))
	_ok((siege.get("helis") as Array).size() >= 1, "SIEGE heli spawned  n=%d" % (siege.get("helis") as Array).size())
	_ok(int(player.get("wanted")) == 6, "M08 wanted held at 6")
	_ok(bool(siege.get("escape_zone") != null), "M08 escape zone built")

	# 第一波清空
	siege.call("debug_clear_wave")
	await create_timer(0.5).timeout
	_ok(int(missions.progress.get("M08", {}).get("waves", 0)) == 1,
		"M08 wave 1 counted  %s" % str(missions.progress.get("M08", {})))
	_ok(not bool(siege.get("escaped")), "M08 not escaped after one wave")

	# 第二波：等间隔 6s + 落地 2.4s
	await create_timer(9.5).timeout
	_ok(int(enc.alive_count("siege")) >= 3, "WAVE 2 landed  alive=%d" % int(enc.alive_count("siege")))
	# 击落一架敌机也应计入围剿进度（用户反馈：只打飞机时进度一直是 0/2）
	var hs: Array = siege.get("helis")
	_ok(hs.size() >= 1, "SIEGE heli available for shootdown  n=%d" % hs.size())
	if not hs.is_empty():
		siege.call("hit_cop", 0, 99999.0)
	await create_timer(0.5).timeout
	_ok(int(missions.progress.get("M08", {}).get("waves", 0)) == 2,
		"M08 heli shootdown counted  %s" % str(missions.progress.get("M08", {})))
	_ok(int(siege.get("cleared")) == 2,
		"SIEGE cleared=2 after heli  got=%d" % int(siege.get("cleared")))

	# 突围（条件：围剿进度已满 2/2）
	player.global_position = reg.pos("siege_escape_zone") + Vector3(0.0, 1.0, 0.0)
	player.velocity = Vector3.ZERO
	await create_timer(0.6).timeout
	_ok(bool(siege.get("escaped")), "M08 siege escaped")
	_ok(String(missions.current) == "M09", "M09 after escape  got=%s" % String(missions.current))
	_ok(String(boot.get("save").data.get("checkpoint_id", "")) == "CP08",
		"CHECKPOINT CP08  got=%s" % String(boot.get("save").data.get("checkpoint_id", "")))
	_ok(int(player.get("wanted")) < 6, "M08 clears 6-star  got=%d" % int(player.get("wanted")))

	# ================================================= M09 地区指挥部
	var hq = world.get("hq")
	_ok(hq != null and bool(hq.get("started")), "M09 HQ started")
	_ok(String(missions.current) == "M09", "M09 is current")
	_ok(int(enc.alive_count("hq_outer")) == 4, "HQ outer guards  n=%d" % int(enc.alive_count("hq_outer")))
	_ok(hq.get("terminal") != null and is_instance_valid(hq.get("terminal")), "HQ terminal built")
	# StoryInteract 不绑定 player 就永远判不在范围 → 玩家贴脸也按不了 E（M09 卡死根因）
	_ok(hq.get("terminal").get("player") != null, "HQ terminal player bound")
	_ok(hq.get("boss") == null, "HQ boss not spawned before control")

	# 未清外围时终端无效
	var term = hq.get("terminal")
	term.call("_fire")
	await process_frame
	_ok(not bool(hq.get("control_open")), "TERMINAL blocked before outer cleared")
	_ok(String(missions.current) == "M09", "M09 stays while blocked")

	hq.call("debug_clear_outer")
	await create_timer(0.4).timeout
	_ok(bool(hq.get("outer_secured")), "HQ outer secured")
	_ok(int(missions.progress.get("M09", {}).get("outer", 0)) == 1, "M09 outer counted")

	term.call("_fire")
	await create_timer(0.4).timeout
	_ok(bool(hq.get("control_open")), "HQ control open")
	_ok(int(missions.progress.get("M09", {}).get("control", 0)) == 1, "M09 control counted")
	# 四段式流程：切链后楼内守军上场，司令要等楼内清空才在二楼登场
	_ok(int(enc.alive_count("hq_inner")) == 8, "HQ inner guards  n=%d" % int(enc.alive_count("hq_inner")))
	_ok(hq.get("boss") == null, "HQ boss waits for floor1")
	hq.call("debug_clear_interior")
	await create_timer(0.4).timeout
	_ok(int(missions.progress.get("M09", {}).get("interior", 0)) == 1, "M09 interior counted")
	_ok(int(enc.alive_count("hq_floor2")) == 6, "HQ floor2 guards  n=%d" % int(enc.alive_count("hq_floor2")))
	var boss = hq.get("boss")
	_ok(boss != null and is_instance_valid(boss), "HQ boss spawned")
	var n_boss := 0
	for g in enc.get("guards"):
		if g != null and is_instance_valid(g) and str(g.get("boss_kind")) == "regional":
			n_boss += 1
	_ok(n_boss == 1, "HQ only one boss  n=%d" % n_boss)

	# 普通卫兵死亡不能推进 Boss 目标
	_ok(int(missions.progress.get("M09", {}).get("boss", 0)) == 0, "BOSS objective not from guards")
	boss.call("take_hit", 99999.0)
	await create_timer(0.4).timeout
	_ok(int(missions.progress.get("M09", {}).get("boss", 0)) == 1, "M09 boss counted")
	_ok(String(missions.current) == "M10", "M10 after boss  got=%s" % String(missions.current))
	_ok(String(boot.get("save").data.get("checkpoint_id", "")) == "CP09",
		"CHECKPOINT CP09  got=%s" % String(boot.get("save").data.get("checkpoint_id", "")))

	# ================================================= M10 铁甲追猎
	var chase = world.get("tank")
	_ok(chase != null and bool(chase.get("started")), "M10 tank chase started")
	var tank = chase.get("tank")
	_ok(tank != null and is_instance_valid(tank), "TANK spawned")
	_ok(not bool(tank.get("stopped")), "TANK chasing")
	_ok(not tank.has_method("hit_cop") and not tank.has_method("take_hit"), "TANK has no damage interface")
	_ok(int(player.get("wanted")) == 6, "M10 wanted=6")
	_ok(chase.get("escape_car") != null, "M10 escape car provided")

	# 只进桥面不出安全侧 → 不算
	player.global_position = reg.pos("tank_escape_bridge_entry") + Vector3(0.0, 1.0, 0.0)
	player.velocity = Vector3.ZERO
	await create_timer(0.4).timeout
	_ok(bool(chase.get("entered")), "BRIDGE entry registered")
	player.global_position = reg.pos("tank_escape_bridge_span") + Vector3(0.0, 2.0, 0.0)
	await create_timer(0.4).timeout
	_ok(bool(chase.get("crossed")), "BRIDGE span registered")
	_ok(not bool(chase.get("escaped")), "BRIDGE not escaped without safe exit")

	# 到达安全侧 → 三段齐备才结束
	player.global_position = reg.pos("tank_escape_bridge_safe_exit") + Vector3(0.0, 1.0, 0.0)
	await create_timer(0.6).timeout
	_ok(bool(chase.get("escaped")), "M10 bridge escape fired")
	_ok(bool(tank.get("stopped")), "TANK stopped at bridge")
	_ok(int(missions.progress.get("M10", {}).get("escape", 0)) == 1, "M10 escape counted")
	_ok(int(player.get("wanted")) == 0, "M10 clears wanted  got=%d" % int(player.get("wanted")))

	# M11 已接入：M10 过桥后直接进入情报站章节
	_ok(String(missions.current) == "M11", "M11 starts after bridge  current='%s'" % String(missions.current))
	_ok(bool(world.get("intel").get("started")), "M11 intel module started")
	_ok(String(missions.parked_at) == "", "NOT parked at chapter end")
	_ok(String(boot.get("save").data.get("checkpoint_id", "")) == "CP10",
		"CHECKPOINT CP10  got=%s" % String(boot.get("save").data.get("checkpoint_id", "")))
	_ok(String(boot.get("save").data.get("current_mission_id", "")) == "M11",
		"SAVE records M11  got=%s" % String(boot.get("save").data.get("current_mission_id", "")))

	# ================================================= 存档恢复
	var ok_load: bool = bool(boot.get("save").load_save())
	_ok(ok_load, "SAVE loads")
	var d: Dictionary = boot.get("save").data
	_ok(int(d.get("objective_progress", {}).get("M10", {}).get("escape", 0)) == 1,
		"SAVE keeps M10 escape")
	_ok(int(d.get("objective_progress", {}).get("M09", {}).get("boss", 0)) == 1,
		"SAVE keeps M09 boss")
	_ok(int(d.get("player", {}).get("money", 0)) > 0, "SAVE keeps money")
	_ok(str(d.get("checkpoint_id", "")) == "CP10", "SAVE keeps CP10")

	if boot != null and boot.get("save") != null:
		boot.get("save").call("wipe")
	print("TEST_STORY_D_DONE fails=%d" % fails)
	quit()

# ---------------------------------------------------------------- 快速推进到 M08
func _fast_forward_to_m08() -> void:
	boot.call("_pick", "story")
	boot.call("intro_skip")
	for i in 6:
		await process_frame
	# M00
	narr.call("_finish")
	await process_frame
	# M01
	player.give_weapon("p92")
	await process_frame
	# M02
	for t in world.targets:
		if is_instance_valid(t) and not bool(t.get("done")):
			t.call("_complete")
	await process_frame
	# M03
	var assault = world.get("assault")
	assault.call("debug_force_assault")
	await process_frame
	var con = assault.get("console")
	con.call("_fire")
	await process_frame
	for g in enc.guards:
		if is_instance_valid(g) and String(g.get("tag")) == "police_roof":
			g.call("take_hit", 9999.0)
	await process_frame
	player.global_position = reg.pos("police_station_roof") + Vector3(0.0, 1.0, 0.0)
	player.velocity = Vector3.ZERO
	await create_timer(0.5).timeout
	# M04
	var heli = station.get("heli")
	heli.set("driving", true)
	heli.global_position = reg.pos("police_helicopter_pad") + Vector3(220.0, 0.0, 0.0)
	for i in 10:
		await process_frame
	# 测试期间玩家不被打死（敌机/坦克的伤害结算仍会执行，只是血量足够）
	player.set("hp", 100000.0)
	# M05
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
	# M06
	var path: Array = (npc as Node3D).get("path")
	var last: Vector3 = path[path.size() - 1]
	(npc as Node3D).set("wp", path.size() - 1)
	(npc as Node3D).global_position = last
	player.global_position = last + Vector3(2.0, 0.0, 0.0)
	for i in 30:
		await process_frame
		if String(missions.current) != "M06":
			break
	# M07
	bank.call("on_blast", bank.call("vault_door_pos"), 8.5)
	await process_frame
	var bag = world.get("heist").get("bag")
	bag.call("_fire")
	await process_frame
	_ok(String(missions.current) == "M08", "FAST-FORWARD reached M08  got=%s" % String(missions.current))
