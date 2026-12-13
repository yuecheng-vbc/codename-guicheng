extends SceneTree
## 一次性冒烟测试（gitignore 已忽略）：
## 1) 所有机型速度 ×0.6：极速/加力/抬轮/失速同比缩放，且保持 vr < speed_max
## 2) 地面滑跑到抬轮速度后，按住 ↑（上键）即可起飞（不再依赖拉杆俯仰量）
## 3) 空中 ↑ 往上飞（爬升）、↓ 往下飞（俯冲）
## 4) 空中极速不超过 speed_max（不按加力）

var city: Node
var player: Node
var fails := 0

func _ok(cond: bool, tag: String) -> void:
	if cond:
		print("PASS  " + tag)
	else:
		fails += 1
		print("FAIL  " + tag)

func _key(code: int, pressed: bool) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = pressed
	Input.parse_input_event(e)

func _initialize() -> void:
	var packed: PackedScene = load("res://main.tscn")
	city = packed.instantiate()
	root.add_child(city)
	for i in 26:
		await process_frame
	paused = false
	var gate: Node = root.find_child("ModeGate", true, false)
	if gate != null:
		gate.queue_free()
	for i in 3:
		await process_frame
	player = city.player_node
	player.ui_lock = false

	var airport: Node = city.get("airport")
	var jets: Array = airport.get("jets")
	var jet: Node = null
	var liner: Node = null
	for j in jets:
		if String(j.get("kind")) == "fighter_light":
			jet = j
		elif String(j.get("kind")) == "airliner":
			liner = j
	_ok(jet != null and liner != null, "JETS found")

	# ---------------- 1) 速度缩放 ----------------
	_ok(absf(float(jet.get("speed_max")) - 78.0) < 0.1,
		"F1 speed_max=%.1f (130×0.6)" % float(jet.get("speed_max")))
	_ok(absf(float(jet.get("speed_burn")) - 91.2) < 0.1,
		"F1 speed_burn=%.1f" % float(jet.get("speed_burn")))
	_ok(absf(float(jet.get("vr")) - 43.2) < 0.1,
		"F1 vr=%.1f" % float(jet.get("vr")))
	_ok(absf(float(jet.get("stall")) - 27.6) < 0.1,
		"F1 stall=%.1f" % float(jet.get("stall")))
	_ok(float(liner.get("vr")) < float(liner.get("speed_max")),
		"LINER vr<max  vr=%.1f max=%.1f" % [float(liner.get("vr")), float(liner.get("speed_max"))])

	# ---------------- 2) 顶墙：速度不得照涨（2026-11-13 bug） ----------------
	# 停机坪机位机头朝航站楼（前鼻 21m 处），按住 W+UP 顶墙 4 秒：
	# 修复前速度照涨到极速、松墙弹射；修复后应停在 ~0、不误起飞
	jet.global_position = Vector3(-90.0, 0.1, -770.0)
	jet.rotation = Vector3(0.0, PI, 0.0)
	jet.enter(player)
	# 军用机起飞算偷军用资产 → 立刻清通缉/追兵，避免干扰测试
	player.set("wanted", 0)
	player.set("wanted_cd", 0.0)
	var st: Node = city.get("station")
	if st != null and st.has_method("despawn_all"):
		st.despawn_all()
	for i in 4:
		await physics_frame

	_key(KEY_W, true)
	_key(KEY_UP, true)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 4000:
		await physics_frame
	_ok(float(jet.get("speed")) < 3.0,
		"WEDGE speed stays ~0  speed=%.2f" % float(jet.get("speed")))
	_ok(jet.global_position.z > -753.0 and jet.global_position.z < -745.0,
		"WEDGE blocked at terminal  z=%.1f" % jet.global_position.z)
	_ok(not bool(jet.get("airborne")), "WEDGE no accidental takeoff")
	_key(KEY_W, false)
	_key(KEY_UP, false)

	# ---------------- 3) 起飞（按 ↑） ----------------
	# 摆到跑道上（跑道东西向 z=-866，机头朝 +x）
	jet.global_position = Vector3(-400.0, 0.1, -866.0)
	jet.rotation = Vector3(0.0, -PI * 0.5, 0.0)
	jet.set("throttle", 0.0)
	jet.speed = 0.0
	jet.velocity = Vector3.ZERO
	for i in 4:
		await physics_frame

	_key(KEY_W, true)
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 25000 and float(jet.get("speed")) < float(jet.get("vr")):
		await physics_frame
	_ok(float(jet.get("speed")) >= float(jet.get("vr")),
		"ROLL reached vr  speed=%.1f / %.1f  (x=%.0f)" % [
			float(jet.get("speed")), float(jet.get("vr")), jet.global_position.x])

	_key(KEY_UP, true)
	var took_off := false
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 3000:
		await physics_frame
		if bool(jet.get("airborne")):
			took_off = true
			break
	_ok(took_off, "TAKEOFF via UP key")
	_ok(jet.velocity.y > 0.0, "CLIMB vy>0  vy=%.1f" % jet.velocity.y)

	# ---------------- 3) 空中 ↑ 爬升 / ↓ 俯冲 / 极速上限 ----------------
	# 回到跑道西端上空、恢复平飞姿态再测，避免滑跑起飞时的大姿态/大动量干扰
	jet.global_position = Vector3(-400.0, 80.0, -866.0)
	jet.rotation = Vector3(0.0, -PI * 0.5, 0.0)
	jet.set("pitch_in", 0.0)
	jet.set("roll_in", 0.0)
	jet.set("pitch_hold", 0.0)
	jet.set("roll_hold", 0.0)
	jet.speed = 60.0
	jet.velocity = Vector3(60.0, 0.0, 0.0)
	for i in 6:
		await physics_frame
	# pitch_hold 是事件流驱动的：发一次"松开→按下"产生新按键事件（真实玩家按键同理）
	_key(KEY_UP, false)
	await physics_frame
	_key(KEY_UP, true)
	var y0: float = jet.global_position.y
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 1500:
		await physics_frame
	var y_up: float = jet.global_position.y
	_ok(y_up - y0 > 8.0, "CLIMB with UP  %.1f -> %.1f (+%.1f m)" % [y0, y_up, y_up - y0])

	var max_seen := 0.0
	_key(KEY_UP, false)
	# 恢复平飞再压杆俯冲：爬升末段带着大上升动量，直接压杆头 2 秒还会惯性爬
	jet.rotation = Vector3(0.0, -PI * 0.5, 0.0)
	jet.set("pitch_in", 0.0)
	jet.set("roll_in", 0.0)
	jet.velocity.y = 0.0
	_key(KEY_DOWN, true)
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 2500:
		await physics_frame
		max_seen = maxf(max_seen, float(jet.get("speed")))
	var y_dn: float = jet.global_position.y
	_ok(y_up - y_dn > 8.0, "DIVE with DOWN  %.1f -> %.1f (%.1f m)" % [y_up, y_dn, y_dn - y_up])
	_ok(max_seen <= float(jet.get("speed_max")) + 1.0,
		"SPEED CAP  seen=%.1f max=%.1f" % [max_seen, float(jet.get("speed_max"))])

	_key(KEY_DOWN, false)
	_key(KEY_W, false)
	print("TEST_JET_DONE fails=%d" % fails)
	quit()
