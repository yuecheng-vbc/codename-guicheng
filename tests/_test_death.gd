extends SceneTree
## 一次性冒烟测试（跑完即删）：
## 1) 空格跳跃：按空格后 velocity.y 应为正值，松开不再连跳
## 2) 死亡流程：扣 200 · 医院复活 · 装备保留（不掉落、弹药不变、拿回原枪）
## 3) 复活后切枪仍正常
## 4) 任务判定：袭击警察局需实际击倒 3 名警力，仅"敌对"不算完成

var city: Node
var player: Node
var fails := 0

func _ok(cond: bool, tag: String) -> void:
	if cond:
		print("PASS  " + tag)
	else:
		fails += 1
		print("FAIL  " + tag)

func _initialize() -> void:
	var packed: PackedScene = load("res://main.tscn")
	city = packed.instantiate()
	root.add_child(city)
	for i in 20:
		await process_frame
	paused = false
	# 关模式门必须走 _pick：它才会解除 get_tree().paused，
	# 只 queue_free 门节点的话物理仍然暂停，跳跃输入无效。
	var boot = city.get("story_boot")
	if boot != null:
		boot.call("_pick", "sandbox")
		for i in 4:
			await process_frame
	player = city.player_node
	player.ui_lock = false

	# ---------------- 1) 跳跃 ----------------
	player.global_position = Vector3(-80.0, 0.5, -40.0)
	player.velocity = Vector3.ZERO
	for i in 90:
		await physics_frame
		if player.is_on_floor():
			break
	_ok(player.is_on_floor(), "JUMP setup on floor  y=%.2f" % player.global_position.y)
	var y0: float = player.global_position.y
	var ev := InputEventKey.new()
	ev.physical_keycode = KEY_SPACE
	ev.keycode = KEY_SPACE
	ev.pressed = true
	Input.parse_input_event(ev)
	for i in 4:
		await physics_frame
	_ok(player.velocity.y > 3.0 or player.global_position.y > y0 + 0.3,
		"JUMP rising  vy=%.2f y=%.2f->%.2f" % [player.velocity.y, y0, player.global_position.y])
	var ev2 := InputEventKey.new()
	ev2.physical_keycode = KEY_SPACE
	ev2.keycode = KEY_SPACE
	ev2.pressed = false
	Input.parse_input_event(ev2)
	for i in 40:
		await physics_frame
	var y_land: float = player.global_position.y
	for i in 30:
		await physics_frame
	_ok(absf(player.global_position.y - y_land) < 0.02,
		"JUMP landed   y=%.2f" % player.global_position.y)

	# ---------------- 2) 死亡流程 ----------------
	player.inventory = {"p92": {"mag": 5, "ammo": 77}, "rifle": {"mag": 30, "ammo": 90}}
	player._equip("rifle")
	var money0: int = int(player.money)
	var death_spot := Vector3(-80.0, 0.5, -40.0)
	player.global_position = death_spot
	for i in 4:
		await physics_frame
	player.take_damage(99999.0)
	# 黑屏 0.7s + 处理 + 淡入 0.7s
	await create_timer(2.4).timeout
	var hosp: Vector3 = city.get("hospital_pos")
	var dx: Vector3 = player.global_position - hosp
	_ok(Vector2(dx.x, dx.z).length() < 2.5,
		"RESPAWN at hospital  pos=%s" % str(player.global_position))
	_ok(int(player.money) == money0 - 200,
		"FINE -200  %d -> %d" % [money0, int(player.money)])
	_ok(player.inventory.has("p92") and player.inventory.has("rifle"),
		"INVENTORY kept  %s" % str(player.inventory.keys()))
	var p92: Dictionary = player.inventory.get("p92", {})
	_ok(int(p92.get("mag", 0)) == 5 and int(p92.get("ammo", 0)) == 77,
		"KEEP p92 ammo  p92=%s" % str(p92))
	var rifle: Dictionary = player.inventory.get("rifle", {})
	_ok(int(rifle.get("mag", 0)) == 30 and int(rifle.get("ammo", 0)) == 90,
		"KEEP rifle ammo  rifle=%s" % str(rifle))
	_ok(player.current_id == "rifle", "RE-EQUIP rifle  current=%s" % player.current_id)
	var wloots := 0
	for it in city.get("loots"):
		if String(it["kind"]) == "weapon":
			wloots += 1
	_ok(wloots == 0, "NO weapon drops  got=%d" % wloots)

	# ---------------- 3) 复活后切枪 ----------------
	player._equip("p92")
	_ok(player.current_id == "p92", "SWITCH p92 after respawn")

	# ---------------- 4) 警察局任务判定 ----------------
	var st: Node = city.get("station")
	var qc: Node = player.get("quest_phone")
	_ok(st != null and qc != null, "STATION+PHONE exist")
	if st != null and qc != null:
		_ok(qc._check(2) == false, "QUEST2 blocked before attack")
		for i in 3:
			st.hit_cop(2000 + i, 999.0)
		await process_frame
		_ok(bool(st.get("hostile")), "STATION hostile")
		_ok(int(st.get("cops_down")) == 3, "COPS_DOWN=3  got=%d" % int(st.get("cops_down")))
		_ok(qc._check(2) == true, "QUEST2 done after 3 kills")
		# 清掉追兵，避免无头环境继续追人
		st.despawn_all()

	print("TEST_DEATH_DONE fails=%d" % fails)
	quit()
