extends SceneTree
## 自动昼夜 / 自动降雨冒烟测试（Quality.gd）
## 1) 白天 260s → 傍晚 90s → 夜晚 200s → 黎明 90s，四段依次推进
## 2) 换段走 14~18 秒过渡：太阳 / 天空是插值过去的，不是一帧翻面
## 3) 傍晚与夜晚街灯亮，黎明与白天熄灭
## 4) 降雨每分钟掷一次 20%，下满一分钟自动停；夜雨可以共存
## 5) 手动 N 逐段切、B 手动下雨

var city: Node
var q: Node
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
	var gate: Node = root.find_child("ModeGate", true, false)
	if gate != null:
		gate.queue_free()
		await process_frame
	q = city.get_node("Quality")
	# 关掉自动（本测试自己驱动 _auto_weather），避免真实帧时间混进来
	q.set("auto_weather", false)
	await process_frame

	_ok(String(q.get("mood")) == "day" and not bool(q.get("night")),
		"BOOT 白天 · 晴  mood=%s night=%s" % [str(q.get("mood")), str(q.get("night"))])

	# ---------------- 1) 四段推进 ----------------
	q.set("_phase_t", 0.0)
	q.set("_roll_t", -1000000.0)   # 把掷骰推走，本节只验昼夜
	q.call("_auto_weather", 259.0)
	_ok(String(q.get("mood")) == "day", "PHASE 259s 仍白天")
	q.call("_auto_weather", 2.0)
	_ok(String(q.get("mood")) == "dusk", "PHASE 入傍晚")
	_ok(not bool(q.get("night")), "DUSK 起始天还亮着，灯没全亮")
	_ok(float(q.get("_fade_t")) < 0.01 and float(q.get("_fade_dur")) > 10.0,
		"FADE 傍晚有过渡  %.2f / %.2f 秒" % [float(q.get("_fade_t")), float(q.get("_fade_dur"))])
	q.set("_fade_t", float(q.get("_fade_dur")) * 0.4)
	await process_frame
	_ok(bool(q.get("night")), "DUSK 过渡中段街灯亮起")
	q.call("_auto_weather", 88.0)
	_ok(String(q.get("mood")) == "dusk", "PHASE 傍晚停留 90s")
	# 快进：真实帧里 18 秒过渡早就走完了，这里手动把过渡推到终点，
	# 否则下一步的快照拿到的仍是"白天"的画面（过渡起点=屏幕现状，这是设计如此）
	q.set("_fade_t", float(q.get("_fade_dur")))
	q.call("_auto_weather", 2.0)
	_ok(String(q.get("mood")) == "night", "PHASE 入夜")
	_ok(bool(q.get("night")), "NIGHT 街灯仍亮")

	# 过渡插值：入夜瞬间太阳应停在傍晚的 -8 附近，半程在两者之间，终点到 -26
	q.set("_fade_t", 0.0)
	var p0: Dictionary = q.call("_current_profile")
	q.set("_fade_t", float(q.get("_fade_dur")) * 0.5)
	var p1: Dictionary = q.call("_current_profile")
	q.set("_fade_t", float(q.get("_fade_dur")))
	var p2: Dictionary = q.call("_current_profile")
	_ok(float(p0["sun_pitch"]) > -12.0,
		"FADE 起点太阳仍很低  %.1f°" % float(p0["sun_pitch"]))
	_ok(float(p1["sun_pitch"]) < float(p0["sun_pitch"]) and float(p1["sun_pitch"]) > float(p2["sun_pitch"]),
		"FADE 太阳逐帧落下  %.1f → %.1f → %.1f" % [
			float(p0["sun_pitch"]), float(p1["sun_pitch"]), float(p2["sun_pitch"])])
	_ok((p1["sky_hor"] as Color) != (p0["sky_hor"] as Color),
		"FADE 天空同步染色")

	q.call("_auto_weather", 198.0)
	_ok(String(q.get("mood")) == "night", "PHASE 夜晚停留 200s")
	q.call("_auto_weather", 2.0)
	_ok(String(q.get("mood")) == "dawn", "PHASE 入黎明")
	_ok(bool(q.get("night")), "DAWN 起始街灯还亮着")
	q.set("_fade_t", float(q.get("_fade_dur")) * 0.7)
	await process_frame
	_ok(not bool(q.get("night")), "DAWN 过渡中段街灯熄灭")
	q.call("_auto_weather", 88.0)
	_ok(String(q.get("mood")) == "dawn", "PHASE 黎明停留 90s")
	q.call("_auto_weather", 2.0)
	_ok(String(q.get("mood")) == "day", "PHASE 回到白天")

	# ---------------- 2) 降雨：每分钟掷一次，命中下满 60 秒 ----------------
	q.set("_roll_t", -3600.0)
	q.call("_set_rain", true)
	_ok(bool(q.get("rain")), "RAIN 开雨")
	q.call("_auto_weather", 59.0)
	_ok(bool(q.get("rain")), "RAIN 59s 还在下  _rain_t=%.1f" % float(q.get("_rain_t")))
	q.call("_auto_weather", 1.5)
	_ok(not bool(q.get("rain")), "RAIN 60s 后自动停")

	# 概率：300 分钟、1 秒一步（步长必须小于 60s，否则雨在同一帧内起停，数不到）
	# 固定种子：否则 20% 的伯努利长跑每次落点不同，偶尔会擦到区间边上（假红）
	seed(20261121)
	q.set("_phase_t", 0.0)
	q.set("_roll_t", 0.0)
	q.call("_set_rain", false)
	var starts := 0
	var rain_sec := 0
	for i in 18000:
		var b := bool(q.get("rain"))
		q.call("_auto_weather", 1.0)
		if bool(q.get("rain")) and not b:
			starts += 1
		if bool(q.get("rain")):
			rain_sec += 1
	_ok(starts > 35 and starts < 85,
		"RAIN 概率 300 分钟 %d 次（期望 60）" % starts)
	_ok(rain_sec > 3000 and rain_sec < 4200,
		"RAIN 累计 %d 秒（期望 3600）" % rain_sec)

	# ---------------- 3) 夜雨共存 ----------------
	q.call("_set_night", true)
	q.call("_set_rain", true)
	_ok(bool(q.get("night")) and bool(q.get("rain")), "NIGHT+RAIN 可共存")
	_ok(String(q.get("mood")) == "night", "SET_NIGHT 直接落到夜晚")
	q.call("_set_rain", false)
	q.call("_set_night", false)

	# ---------------- 4) 老脚本兼容：直接写 night 属性 ----------------
	# visual_benchmark / 各截图脚本都是 q.set("night", true) + _apply()，必须仍然生效
	q.set("night", true)
	_ok(String(q.get("mood")) == "night", "PROP night=true 直接落到夜晚")
	q.set("night", false)
	_ok(String(q.get("mood")) == "day", "PROP night=false 立刻回到白天")

	# ---------------- 5) 手动键 ----------------
	q.set("auto_weather", true)
	await process_frame
	var e := InputEventKey.new()
	e.keycode = KEY_N
	e.physical_keycode = KEY_N
	e.pressed = true
	Input.parse_input_event(e)
	await create_timer(0.3).timeout
	_ok(String(q.get("mood")) == "dusk", "KEY N 切到傍晚")
	_ok(absf(float(q.get("_phase_t"))) < 1.0,
		"KEY N 重置本段计时  _phase_t=%.2f" % float(q.get("_phase_t")))
	var e2 := InputEventKey.new()
	e2.keycode = KEY_B
	e2.physical_keycode = KEY_B
	e2.pressed = true
	Input.parse_input_event(e2)
	await create_timer(0.3).timeout
	_ok(bool(q.get("rain")), "KEY B 手动下雨")
	_ok(float(q.get("_rain_t")) > 55.0,
		"KEY B 下雨满一分钟  _rain_t=%.1f" % float(q.get("_rain_t")))
	_ok(String(q.get("mood")) == "dusk", "KEY B 不再强制回到白天")

	print("TEST_WEATHER_DONE fails=%d" % fails)
	quit()
