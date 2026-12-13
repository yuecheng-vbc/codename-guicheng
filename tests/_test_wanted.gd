extends SceneTree
## 通缉星级清零冒烟测试（Player.gd / PoliceHQ.gd）
## 1) add_wanted 正常加星 + HUD 实心星数量
## 2) 正被追击时星级不衰减（旧版会一颗一颗地掉）
## 3) 甩掉警察（PoliceHQ._lose_trail）→ 星级立刻归 0、police 引用解除
## 4) 没有追击单元时的兜底倒计时也是整条清零
## 5) 被击倒（_respawn_after_ko）→ 星级归 0 + 警力撤离
## 6) 追击单元被外部摘掉（没走 _lose_trail）→ 下一帧也归 0

var city: Node
var player: Node
var fails := 0

func _ok(c: bool, t: String) -> void:
	if c:
		print("PASS  " + t)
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
	var gate: Node = root.find_child("ModeGate", true, false)
	if gate != null:
		gate.queue_free()
		await process_frame
	player = city.player_node
	player.ui_lock = false
	var lbl: Label = player.get("wanted_label")

	# 1) 加星
	player.call("add_wanted", 3)
	_ok(int(player.get("wanted")) == 3, "ADD add_wanted(3) → ★3")
	_ok(lbl != null and lbl.text.count("★") == 3, "ADD HUD 三颗实心星")

	# 2) 被追时不衰减（旧版会按 escape_time 一颗颗掉）
	var hq: Node = _hq()
	player.set("wanted_cd", 2.0)
	await create_timer(1.2).timeout
	_ok(int(player.get("wanted")) == 3, "CHASE 被追 1.2s 仍 ★3（不掉星）")

	# 3) 甩掉：追猎结束 → 整条清零
	hq.call("_lose_trail")
	await process_frame
	await process_frame
	_ok(int(player.get("wanted")) == 0, "LOSE 甩掉后直接 ★0")
	_ok(city.get("police") == null, "LOSE police 引用已解除")
	_ok(lbl.text.count("★") == 0, "LOSE HUD 全空")

	# 4) 兜底：没有任何追击单元却在通缉（银行警报这类）→ 到点也整条清零
	player.call("add_wanted", 2)
	player.set("wanted_cd", 0.3)
	await create_timer(0.9).timeout
	_ok(int(player.get("wanted")) == 0, "FALLBACK 无追击单元 → 到点归 0")

	# 5) 被击倒 → 归 0 + 警力撤离
	player.call("add_wanted", 5)
	var hq2: Node = _hq()
	_ok(int(player.get("wanted")) == 5, "DEATH 前置 ★5")
	player.call("_respawn_after_ko")
	await process_frame
	_ok(int(player.get("wanted")) == 0, "DEATH 被击倒后直接 ★0")
	_ok(city.get("police") == null, "DEATH 警力已撤离")
	_ok(lbl.text.count("★") == 0, "DEATH HUD 全空")
	player.ui_lock = false

	# 6) 追击单元被外部摘掉（没走 _lose_trail）→ 下一帧也要归 0
	player.call("add_wanted", 2)
	var hq3: Node = _hq()
	await process_frame          # 先让 Player 认到"正在被追"
	city.call("police_hunt_over")
	hq3.queue_free()
	await process_frame
	await process_frame
	_ok(int(player.get("wanted")) == 0, "NET 追击结束兜底 ★0")

	# 7) 真实波次：拉开到 far_time 之外 → PoliceHQ 自己走 _lose_trail → 清零
	player.call("add_wanted", 4)
	var hq4: Node = _hq()
	hq4.call("start")                       # 第 1 波：1 辆警车 + 1 名警察
	await create_timer(0.3).timeout
	player.global_position = Vector3(520.0, 3.0, 520.0)
	hq4.set("far_t", float(hq4.call("far_time")) + 1.0)
	hq4.call("_process", 0.1)
	await process_frame
	await process_frame
	_ok(int(player.get("wanted")) == 0, "HUNT 拉开距离到点 → ★0")
	_ok(city.get("police") == null, "HUNT police 引用已解除")

	print("TEST_WANTED_DONE fails=%d" % fails)
	quit()

func _hq() -> Node:
	var hq: Node = load("res://scripts/PoliceHQ.gd").new()
	city.add_child(hq)
	hq.setup(city)
	city.set("police", hq)
	return hq
