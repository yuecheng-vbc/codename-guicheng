extends SceneTree
## 本次修复的回归测试（无头）：
##  1) 新开剧情 → M00 不能被"重复 play_call"瞬间结算
##  2) 读档 → 手上武器必须真的重建出枪模（不是空手）
##  3) 海岛死亡 → 回海岛登陆点、不扣医疗费、小地图留在岛屿模式
##  4) 城区剧情死亡 → 仍回医院（保持原有反"复活即死"设计）
##  5) 开镜 + 大地图 → scope 遮罩必须被关掉

var city: Node
var player: Node
var boot: Node
var missions: Node
var narr: Node
var world: Node
var reg: Node
var fails := 0

const SAVE := "user://story_test_fix.json"

func _ok(cond: bool, tag: String) -> void:
	if cond:
		print("PASS  " + tag)
	else:
		fails += 1
		print("FAIL  " + tag)

func _initialize() -> void:
	for p in [SAVE, SAVE.replace(".json", ".bak"), SAVE.replace(".json", ".tmp")]:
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
	sv.set("save_path", SAVE)
	sv.set("bak_path", SAVE.replace(".json", ".bak"))
	sv.set("tmp_path", SAVE.replace(".json", ".tmp"))
	sv.call("wipe")
	missions = boot.get("missions")
	narr = boot.get("narr")
	world = boot.get("world")
	reg = boot.get("reg")

	# ---------------------------------------------------------- 1) 新开局 M00
	boot.call("_pick", "story_new")
	await create_timer(0.30).timeout
	_ok(String(missions.current) == "M00",
		"NEW_GAME current=M00  got=%s" % String(missions.current))
	var p00: Dictionary = missions.progress.get("M00", {})
	_ok(int(p00.get("intro_call", 0)) == 0,
		"NEW_GAME M00 intro_call not auto-completed  got=%d" % int(p00.get("intro_call", 0)))
	# 开场演出期间来电必须被压住（否则响铃在隐藏的 HUD 里过完、演出一结束就被自动接通）
	_ok(int(narr.state) == 0 and int(narr.get("_quiet_queue").size()) == 1,
		"NEW_GAME intro call held during title  state=%d q=%d" % [
			int(narr.state), int(narr.get("_quiet_queue").size())])
	_ok(str(sv.data.get("checkpoint_id", "")) == "",
		"NEW_GAME no CP written yet  cp=%s" % str(sv.data.get("checkpoint_id", "")))
	boot.call("intro_skip")
	await create_timer(0.25).timeout
	_ok(String(narr.cur) == "intro" and int(narr.state) == 1,
		"NEW_GAME intro call rings after title  cur=%s state=%d" % [
			String(narr.cur), int(narr.state)])

	# ---------------------------------------------------------- 2) 读档重建枪模
	player.call("give_weapon", "p92")
	_ok(player.get("vm_gun") != null, "EQUIP gun model built in-session")
	sv.set("checkpoint_id", "CP01")
	sv.call("commit_snapshot", boot.call("build_snapshot"))
	# 模拟"重新进入游戏再点继续"：清掉枪模与 current_id，再走一次读档
	player.call("_equip", "")
	_ok(player.get("vm_gun") == null, "EQUIP cleared before load")
	boot.call("_apply_save")
	await process_frame
	_ok(String(player.get("current_id")) == "p92",
		"LOAD current_id restored  got=%s" % String(player.get("current_id")))
	_ok(player.get("vm_gun") != null, "LOAD gun model rebuilt (not empty-handed)")

	# ---------------------------------------------------------- 3) 海岛死亡
	player.story_mode = true
	player.set("hp", 100.0)
	var money0 := int(player.get("money"))
	player.global_position = Vector3(0.0, 0.3, 1000.0)   # 私人岛
	player.call("_knock_out")
	await create_timer(2.2).timeout
	var land: Vector3 = reg.pos("island_landing") if reg.has("island_landing") else Vector3.ZERO
	_ok(player.global_position.distance_to(land) < 6.0,
		"ISLAND_DEATH respawn at island_landing  pos=%s land=%s" % [player.global_position, land])
	_ok(int(player.get("money")) == money0, "ISLAND_DEATH no medical fee")
	var mm = player.get("minimap")
	_ok(mm != null and bool(mm.get("island_mode")), "ISLAND_DEATH minimap stays island")

	# ---------------------------------------------------------- 4) 城区剧情死亡
	player.set("hp", 100.0)
	player.global_position = Vector3(-20.0, 0.3, 40.0)   # 城区
	player.call("_knock_out")
	await create_timer(2.2).timeout
	var hp_pos: Vector3 = city.get("hospital_pos")
	_ok(player.global_position.distance_to(hp_pos) < 8.0, "CITY_DEATH respawn at hospital")
	_ok(int(player.get("money")) == money0, "CITY_DEATH story mode no medical fee")
	_ok(mm == null or not bool(mm.get("island_mode")), "CITY_DEATH minimap back to city")

	# ---------------------------------------------------------- 5) 开镜 + 大地图
	player.call("give_weapon", "sniper")
	player.set("aiming", true)
	await create_timer(0.15).timeout
	mm.call("open_large")
	await create_timer(0.15).timeout
	var scope = player.get("scope")
	_ok(scope != null and not bool(scope.get("visible")),
		"MAP+ADS scope hidden while map open")
	mm.call("close_large")
	await create_timer(0.15).timeout

	# ---------------------------------------------------------- 6) Esc 暂停菜单
	var pm = city.get("pause_menu")
	_ok(pm != null, "PAUSE node created")
	if pm != null:
		pm.call("show_menu")
		await create_timer(0.12).timeout
		_ok(paused and bool(pm.get("visible")), "PAUSE opens (tree paused)")
		pm.call("close")
		await create_timer(0.12).timeout
		_ok((not paused) and (not bool(pm.get("visible"))), "PAUSE closes (tree resumed)")
		mm.call("open_large")
		await create_timer(0.12).timeout
		_ok(not bool(pm.call("_can_open")), "PAUSE refuses to steal Esc while map open")
		mm.call("close_large")
		await create_timer(0.12).timeout

	print("TEST_FIX_DONE fails=%d" % fails)
	quit()
