extends SceneTree
## 剧情配置一致性审计（无头）：不跑玩法，只校验 14 个任务的配置是否自洽。
## 计划 §8.2 / §11.2 明确要求"任务引导位置缺失时必须报错，不能指向原点"，
## 所以这里把 marker_loc / 电话 ID / 动作前缀 全部对一遍。

var city: Node
var boot: Node
var missions: Node
var narr: Node
var reg: Node

var fails := 0
var checks := 0

func _ok(cond: bool, tag: String) -> void:
	checks += 1
	if cond:
		print("PASS  " + tag)
	else:
		fails += 1
		print("FAIL  " + tag)

func _initialize() -> void:
	for p in ["user://story_test_audit.json", "user://story_test_audit.bak",
			"user://story_test_audit.tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)
	var packed: PackedScene = load("res://main.tscn")
	city = packed.instantiate()
	root.add_child(city)
	for i in 12:
		await process_frame
	paused = false
	boot = city.get("story_boot")
	missions = boot.get("missions")
	narr = boot.get("narr")
	reg = boot.get("reg")

	# 语义位置在"进入剧情模式"时才注册，先走一遍真实开局流程
	var sv = boot.get("save")
	sv.set("save_path", "user://story_test_audit.json")
	sv.set("bak_path", "user://story_test_audit.bak")
	sv.set("tmp_path", "user://story_test_audit.tmp")
	sv.call("wipe")
	boot.call("_pick", "story_new")
	boot.call("intro_skip")
	for i in 6:
		await process_frame

	# 所有语义位置都必须已注册（否则小地图会指向原点）
	var needed := {}
	for d in missions.defs():
		for o in d.get("objectives", []):
			var loc := str(o.get("marker_loc", ""))
			if loc != "":
				needed[loc] = true
		for a in d.get("on_enter", []) + d.get("on_complete", []):
			var s := str(a)
			if s.begins_with("marker:") and s.substr(7) != "":
				needed[s.substr(7)] = true
	_ok(needed.size() > 0, "AUDIT marker locations found  n=%d" % needed.size())
	for loc in needed.keys():
		_ok(reg.has(str(loc)), "LOC registered: %s" % str(loc))

	# 电话 ID 必须都有定义
	var calls := {}
	for d in missions.defs():
		for a in d.get("on_enter", []) + d.get("on_complete", []):
			var s := str(a)
			if s.begins_with("call:"):
				calls[s.substr(5)] = true
	_ok(calls.size() >= 10, "AUDIT call ids found  n=%d" % calls.size())
	for cid in calls.keys():
		_ok(narr.defs().has(str(cid)), "CALL defined: %s" % str(cid))

	# 动作前缀必须是已注册的分发分支（防止拼写错误静默不执行）
	var known := ["save:", "call:", "marker:", "hint:", "voucher:", "flag:", "reward:",
		"police_assault:", "commander:", "bank:", "siege:", "hq:", "tank:",
		"intel:", "dock:", "island:"]
	var singles := ["spawn_targets", "grant_rpg", "campaign:complete",
		"clear_targets", "wanted_max:"]
	for d in missions.defs():
		for a in d.get("on_enter", []) + d.get("on_complete", []):
			var s := str(a)
			var ok := false
			for k in known:
				if s.begins_with(k):
					ok = true
					break
			if not ok:
				for k2 in singles:
					if s.begins_with(k2):
						ok = true
						break
			_ok(ok, "ACTION known: %s:%s" % [str(d.get("id", "?")), s])

	# 任务链完整性：next 必须存在，且除 M13 外都要有 next
	var ids := {}
	for d in missions.defs():
		ids[str(d.get("id", ""))] = true
	for d in missions.defs():
		var mid := str(d.get("id", ""))
		var nxt := str(d.get("next", ""))
		if mid == "M13":
			_ok(nxt == "", "CHAIN M13 is last")
		else:
			_ok(nxt != "" and ids.has(nxt), "CHAIN %s -> %s" % [mid, nxt])

	# 目标 id 不能重复、required 必须 >= 1
	for d in missions.defs():
		var seen := {}
		for o in d.get("objectives", []):
			var oid := str(o.get("id", ""))
			_ok(not seen.has(oid), "OBJ unique %s/%s" % [str(d.get("id", "?")), oid])
			seen[oid] = true
			_ok(int(o.get("required", 1)) >= 1,
				"OBJ required>=1 %s/%s" % [str(d.get("id", "?")), oid])

	print("STORY_AUDIT_DONE checks=%d fails=%d" % [checks, fails])
	quit()
