extends SceneTree
## 全流程连续通关（无头）—— 计划 STORY-14 要求"从机场到岛屿至少 3 次全程通关"，
## 这里用一次真实的连续流程替代人工：不跳关、不直接改任务状态，
## 每一步都调用 StoryBootstrap._debug_advance()，它走的是正常事件管线
## （发射真实 GameEventBus 事件 / 触发模块的 debug_* 接口），
## 因此能覆盖 14 个任务的 on_enter、on_complete、检查点写入与结局。

var city: Node
var boot: Node
var player: Node
var missions: Node
var narr: Node
var save: Node
var world: Node
var bus: Node          # GameEventBus（--script 模式下自动加载单例名在编译期不可见，运行时取）

var fails := 0
var checks := 0
var visited: Array = []
var cps: Array = []

const SAVE := "user://story_test_full.json"

func _ok(cond: bool, tag: String) -> void:
	checks += 1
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
	missions = boot.get("missions")
	narr = boot.get("narr")
	world = boot.get("world")
	save = boot.get("save")
	save.set("save_path", SAVE)
	save.set("bak_path", SAVE.replace(".json", ".bak"))
	save.set("tmp_path", SAVE.replace(".json", ".tmp"))
	save.call("wipe")

	missions.mission_changed.connect(func(id: String) -> void:
		if id != "":
			visited.append(id))
	bus = root.get_node_or_null("GameEventBus")
	if bus != null:
		bus.connect("checkpoint_committed", func(cp: String) -> void:
			cps.append(cp))

	# ---- 开局：新剧情（含开场演出 → 来电）
	boot.call("_pick", "story_new")
	boot.call("intro_skip")
	await create_timer(0.3).timeout
	_ok(String(missions.current) == "M00", "START at M00  got=%s" % String(missions.current))
	_ok(int(player.get("money")) == 2000, "START money 2000  got=%d" % int(player.get("money")))

	# ---- 顺序推进整条主线
	var guard := 0
	while String(missions.current) != "" and guard < 90:
		guard += 1
		boot.call("_debug_advance")
		await create_timer(0.28).timeout
	print("PROGRESS visited=%s" % str(visited))
	print("PROGRESS cps=%s" % str(cps))

	# ---- 顺序断言
	var expect := ["M00", "M01", "M02", "M03", "M04", "M05", "M06",
		"M07", "M08", "M09", "M10", "M11", "M12", "M13"]
	_ok(visited.size() == expect.size(),
		"CHAIN visited %d missions (expect %d)" % [visited.size(), expect.size()])
	for i in mini(visited.size(), expect.size()):
		_ok(str(visited[i]) == expect[i],
			"CHAIN order[%d] = %s (expect %s)" % [i, str(visited[i]), expect[i]])

	# ---- 检查点连续性：CP00..CP13 一条不漏
	var cp_expect := ["CP00", "CP01", "CP02", "CP03", "CP04", "CP05", "CP06",
		"CP07", "CP08", "CP09", "CP10", "CP11", "CP12", "CP13"]
	for cp in cp_expect:
		_ok(cps.has(cp), "CHECKPOINT written: %s" % cp)

	# ---- 结局状态
	_ok(String(missions.current) == "", "END current cleared")
	_ok(String(missions.parked_at) == "END", "END parked_at=END")
	_ok(bool(save.flag("campaign_completed")), "END campaign_completed flag")
	_ok(str(save.data.get("checkpoint_id", "")) == "CP13",
		"END save at CP13  got=%s" % str(save.data.get("checkpoint_id", "")))
	var prog: Dictionary = save.data.get("objective_progress", {})
	_ok(int(prog.get("M13", {}).get("extract", 0)) == 1, "END M13 extract recorded")
	_ok(int(player.get("wanted_max")) == 5,
		"END wanted_max back to 5  got=%d" % int(player.get("wanted_max")))

	# 每个任务的每个目标都必须达标（防止"任务过了但目标没记"）
	var all_done := true
	for d in missions.defs():
		var mid := str(d.get("id", ""))
		for o in d.get("objectives", []):
			var got := int(prog.get(mid, {}).get(str(o.get("id", "")), 0))
			if got < int(o.get("required", 1)):
				all_done = false
				print("MISS  %s/%s got=%d" % [mid, str(o.get("id", "")), got])
	_ok(all_done, "END every objective recorded")

	# ---- 结局后可以继续自由探索：存读档不再重开任务
	_ok(bool(save.load_save()), "RELOAD save ok")
	missions.restore(save.data.get("objective_progress", {}),
		str(save.data.get("current_mission_id", "")))
	_ok(String(missions.current) == "" and String(missions.parked_at) == "END",
		"RELOAD after END stays finished  current=%s parked=%s" % [
			String(missions.current), String(missions.parked_at)])

	# ---- 银行奖励必须真的到账，且事务 ID 入档（防重复领取）
	var rewards: Dictionary = save.data.get("committed_rewards", {})
	_ok(rewards.has("M07_FUNDS_5000000"),
		"BANK txn recorded  keys=%s" % str(rewards.keys()))
	_ok(int(player.get("money")) >= 5000000,
		"BANK funds credited  money=%d" % int(player.get("money")))

	# ---- 读档回到 CP07（银行门口）不应重发奖金
	save.data["current_mission_id"] = "M08"
	save.data["checkpoint_id"] = "CP07"
	var money0 := int(player.get("money"))
	boot.call("_apply_save")
	await process_frame
	_ok(int(player.get("money")) == money0,
		"IDEMPOTENT reload CP07 keeps money=%d" % int(player.get("money")))

	print("STORY_FULL_DONE checks=%d fails=%d" % [checks, fails])
	quit()
