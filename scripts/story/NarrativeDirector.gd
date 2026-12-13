extends Node
## 电话 / 对话导演（NarrativeDirector）
## ---------------------------------------------------------------------------
## 非模态通话：字幕逐字打在右下角手机上，不锁玩家的移动与射击。
## 来电 5 秒未接自动接通；T 接听 / 下一句，Esc 结束通话；
## 空闲时按 T 回放最近一次通话记录。同一 call_id 只完整播放一次（存档去重）。

const RING_TIME := 5.0
const TYPE_SPEED := 16.0        # 字/秒（无配音时的兜底速度，贴近中文说话节奏）
const LINE_HOLD := 1.4          # 一行打完后的停留（无配音的行）
const HOLD_AFTER_VOICE := 0.85  # 配音念完后的呼吸停顿（让眼睛读完最后几个字）
const DLG_TYPE_SPEED := 22.0    # 面对面对话打字速度（无配音时的兜底）
const DLG_WIDTH := 760.0
const DLG_HEIGHT := 132.0
const VoiceNarratorScript := preload("res://scripts/story/VoiceNarrator.gd")

var phone: Control = null       # QuestPhone
var save: Node = null

# ---- 面对面对话（长官会面等）：非模态，不锁移动/射击 ----
var dlg_panel: Control = null
var dlg_speaker: Label = null
var dlg_body: Label = null
var dlg_lines: Array = []
var dlg_i := 0
var dlg_chars := 0.0
var dlg_active := false
var dlg_id := ""
var dlg_on_done: Callable = Callable()
var dlg_queue: Array = []

var state := 0                  # 0 空闲 / 1 响铃 / 2 通话 / 3 记录回放
var quiet := false              # 开场演出期间静默（来电排队，不响铃不自动接听）
var _quiet_queue: Array = []
var cur := ""
var caller := ""
var lines: Array = []
var line := 0
var chars := 0.0
var hold := 0.0
var ring_t := 0.0
var pending: Array = []         # 排队中的 call_id
var log_lines: Array = []       # 最近通话的完整文本（回放用）
var log_caller := ""

var CALLS := {}

## 配音（长官）：文字按音频播放位置逐字显示，听与读同步
var voice: Node = null
var _voice_key := ""


func _ready() -> void:
	if voice == null:
		voice = VoiceNarratorScript.new()
		voice.name = "VoiceNarrator"
		add_child(voice)


func setup(phone_node: Node, save_mgr: Node, extra_calls: Dictionary = {}) -> void:
	phone = phone_node
	save = save_mgr
	CALLS = extra_calls

func defs() -> Dictionary:
	return CALLS

## 开场演出开始 / 结束：演出期间把来电压住，结束后按顺序放行
func set_quiet(on: bool) -> void:
	quiet = on

func release_quiet() -> void:
	quiet = false
	var q: Array = _quiet_queue.duplicate()
	_quiet_queue.clear()
	for id in q:
		play_call(str(id))

## 请求播放；同一 call_id 只完整播一次，重复请求直接补发 call_finished（不卡任务）
func play_call(call_id: String) -> void:
	var d: Dictionary = CALLS.get(call_id, {})
	if d.is_empty():
		push_warning("[Story] 未定义电话: %s" % call_id)
		GameEventBus.call_finished.emit(call_id)
		return
	# 开场标题演出期间先压住来电：演出时 HUD 整层隐藏，响铃玩家根本看不见，
	# 而 5 秒自动接听正好卡在演出结束那一刻，等于开局第一通电话被吞掉。
	# 这里只排队、不写 played_calls，演出结束再走正常流程（去重语义不变）。
	if quiet:
		if not _quiet_queue.has(call_id):
			_quiet_queue.append(call_id)
		return
	if save != null and not save.remember_call(call_id):
		GameEventBus.call_finished.emit(call_id)
		return
	# 同一时间只让一个"说话人"占屏：通话与面对面对话互相排队，
	# 否则两边共用一套配音与 _voice_key，字幕会串台
	if state != 0 or dlg_active:
		if not pending.has(call_id):
			pending.append(call_id)
		return
	_start(call_id, d)

func _start(call_id: String, d: Dictionary) -> void:
	cur = call_id
	caller = str(d.get("caller", "未知号码 · 加密频道"))
	lines = d.get("lines", []).duplicate()
	log_lines = []          # 记录只保留"最近一次通话"
	line = 0
	chars = 0.0
	hold = 0.0
	state = 1
	ring_t = RING_TIME
	GameEventBus.call_incoming.emit(call_id, caller)
	if phone != null and is_instance_valid(phone):
		phone.call_ring(caller)

func _answer() -> void:
	if state != 1:
		return
	state = 2
	chars = 0.0
	_start_voice_for_line()
	hold = HOLD_AFTER_VOICE if _voice_key != "" else LINE_HOLD
	if phone != null and is_instance_valid(phone):
		phone.call_talk(caller, _typed_text())

## 当前电话行的配音（长官通话才有）；无配音时返回空
func _call_voice_key() -> String:
	if cur == "" or lines.is_empty():
		return ""
	return "call_%s_%02d" % [cur, line]

## 启动当前行配音（找不到音频 / 台词与配音不同步 → 静默走打字兜底）
func _start_voice_for_line() -> void:
	_voice_key = ""
	if voice == null:
		return
	var k := _call_voice_key()
	_voice_key = k if bool(voice.call("speak", k, _typed_text())) else ""

## 当前行配音应显示到第几个字；没有配音返回 -1
func _voice_chars() -> int:
	if voice == null or _voice_key == "":
		return -1
	return int(voice.call("visible_chars"))

func _voice_finished() -> bool:
	if voice == null or _voice_key == "":
		return false
	return bool(voice.call("finished"))

func _typed_text() -> String:
	if lines.is_empty() or line < 0 or line >= lines.size():
		return ""
	return str(lines[line])

func _process(delta: float) -> void:
	if _hint != null and _hint_t > 0.0:
		_hint_t -= delta
		_hint.modulate.a = clampf(_hint_t / 0.5, 0.0, 1.0)
	if dlg_active:
		_advance_dialogue(delta)
	match state:
		1:
			ring_t -= delta
			if ring_t <= 0.0:
				_answer()
		2:
			# 有配音：文字直接问配音"念到第几个字"（词级时间码，句读停顿也跟得上）
			# 无配音：沿用恒定打字速度
			var tl := float(_typed_text().length())
			var vc := _voice_chars()
			if vc >= 0:
				chars = minf(float(vc), tl)
			else:
				chars = minf(chars + TYPE_SPEED * delta, tl)
			if phone != null and is_instance_valid(phone):
				phone.call_talk(caller, _typed_text().substr(0, int(chars)))
			# 一行结束后停 HOLD_AFTER_VOICE 再翻页：声音念完就立刻换字，
			# 眼睛来不及看完最后几个字（旧逻辑 hold 一直是负的，等于零停顿）
			var done := chars >= tl
			if _voice_key != "":
				if _voice_finished():
					chars = tl
					done = true
				else:
					done = false
			if done:
				hold -= delta
				if hold <= 0.0:
					_next_line()
		_:
			pass

func _next_line() -> void:
	line += 1
	chars = 0.0
	if line >= lines.size():
		_finish()
		return
	_start_voice_for_line()   # 下一句的配音（长官通话）
	hold = HOLD_AFTER_VOICE if _voice_key != "" else LINE_HOLD

func _finish() -> void:
	if voice != null:
		voice.call("stop")
	_voice_key = ""
	for l in lines:
		log_lines.append(l)
	log_caller = caller
	if phone != null and is_instance_valid(phone):
		phone.call_end()
	var id := cur
	cur = ""
	state = 0
	GameEventBus.call_finished.emit(id)
	_drain_queues()

## 立刻收掉正在播的电话（不发 log、不留尾巴），任务靠 call_finished 推进
func _abort_call() -> void:
	var id := cur
	if voice != null:
		voice.call("stop")
	_voice_key = ""
	cur = ""
	state = 0
	chars = 0.0
	if phone != null and is_instance_valid(phone):
		phone.call_end()
	if id != "":
		GameEventBus.call_finished.emit(id)

## 通话 / 对话排队出队：一次只播一个，避免两条字幕抢同一个配音通道
func _drain_queues() -> void:
	if state != 0 or dlg_active:
		return
	if not dlg_queue.is_empty():
		var q: Dictionary = dlg_queue.pop_front()
		start_dialogue(str(q.get("id", "")), q.get("lines", []),
			q.get("on_done", Callable()))
		return
	if not pending.is_empty():
		var nxt: String = pending.pop_front()
		var d: Dictionary = CALLS.get(nxt, {})
		if not d.is_empty():
			_start(nxt, d)

## 空闲时回放最近一次通话
func toggle_log() -> bool:
	if dlg_active:
		return false
	if state == 3:
		state = 0
		if phone != null and is_instance_valid(phone):
			phone.call_end()
		return false
	if state != 0 or log_lines.is_empty():
		return false
	state = 3
	if phone != null and is_instance_valid(phone):
		phone.call_log(log_caller, log_lines)
	return true

# ---------------------------------------------------------------- 面对面对话
## 现场对话（长官会面）：底部居中面板，逐字打出，空格/回车推进，Esc 直接结束。
## 非模态：玩家仍可移动射击（对话发生在安全路段）。
func start_dialogue(dialogue_id: String, lines: Array, on_done := Callable()) -> void:
	if lines.is_empty():
		if on_done.is_valid():
			on_done.call()
		return
	if dlg_active:
		dlg_queue.append({"id": dialogue_id, "lines": lines, "on_done": on_done})
		return
	# 玩家已经站到人面前了：正在播的电话直接收尾（emit call_finished 保证任务推进），
	# 让面对面对话立刻接管，而不是让玩家干等电话念完
	if state == 1 or state == 2:
		_abort_call()
	dlg_id = dialogue_id
	dlg_lines = lines.duplicate(true)
	dlg_i = 0
	dlg_chars = 0.0
	dlg_active = true
	dlg_on_done = on_done
	_ensure_dialogue_panel()
	dlg_panel.visible = true
	_refresh_dialogue()

func _ensure_dialogue_panel() -> void:
	if dlg_panel != null and is_instance_valid(dlg_panel):
		return
	dlg_panel = Control.new()
	dlg_panel.name = "DialoguePanel"
	dlg_panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	dlg_panel.offset_left = -DLG_WIDTH * 0.5
	dlg_panel.offset_right = DLG_WIDTH * 0.5
	dlg_panel.offset_top = -DLG_HEIGHT - 24.0
	dlg_panel.offset_bottom = -24.0
	dlg_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dlg_panel.visible = false
	add_child(dlg_panel)

	var bg := ColorRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.color = Color(0.04, 0.05, 0.07, 0.88)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dlg_panel.add_child(bg)

	var edge := ColorRect.new()
	edge.set_anchors_preset(Control.PRESET_TOP_WIDE)
	edge.color = Color(0.95, 0.78, 0.30, 0.85)
	edge.offset_bottom = 3.0
	edge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dlg_panel.add_child(edge)

	dlg_speaker = Label.new()
	dlg_speaker.position = Vector2(22.0, 14.0)
	dlg_speaker.add_theme_font_override("font", _font())
	dlg_speaker.add_theme_font_size_override("font_size", 17)
	dlg_speaker.add_theme_color_override("font_color", Color(1.0, 0.84, 0.36))
	dlg_speaker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dlg_panel.add_child(dlg_speaker)

	dlg_body = Label.new()
	dlg_body.position = Vector2(22.0, 44.0)
	dlg_body.size = Vector2(DLG_WIDTH - 44.0, 64.0)
	dlg_body.add_theme_font_override("font", _font())
	dlg_body.add_theme_font_size_override("font_size", 16)
	dlg_body.add_theme_color_override("font_color", Color(0.93, 0.95, 0.98))
	dlg_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	dlg_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dlg_panel.add_child(dlg_body)

	var tip := Label.new()
	tip.text = "空格 / 回车 继续    Esc 跳过    J 配音静音"
	tip.position = Vector2(22.0, DLG_HEIGHT - 26.0)
	tip.add_theme_font_override("font", _font())
	tip.add_theme_font_size_override("font_size", 12)
	tip.add_theme_color_override("font_color", Color(0.55, 0.62, 0.70))
	tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dlg_panel.add_child(tip)

func _font() -> Font:
	if _dlg_font == null:
		var f := SystemFont.new()
		f.font_names = PackedStringArray(["Microsoft YaHei", "PingFang SC", "SimHei", "Arial"])
		_dlg_font = f
	return _dlg_font

var _dlg_font: Font = null

func _refresh_dialogue() -> void:
	if dlg_lines.is_empty():
		return
	var e: Dictionary = dlg_lines[dlg_i]
	if dlg_speaker != null:
		dlg_speaker.text = str(e.get("who", ""))
	if dlg_body != null:
		dlg_body.text = ""
	_start_dialogue_voice()

## 当前面对面对话行的配音 key（长官说话才有）
func _dlg_voice_key() -> String:
	if dlg_id == "" or dlg_lines.is_empty():
		return ""
	return "dlg_%s_%02d" % [dlg_id, dlg_i]

func _start_dialogue_voice() -> void:
	_voice_key = ""
	if voice == null:
		return
	var k := _dlg_voice_key()
	_voice_key = k if bool(voice.call("speak", k, _dialogue_full_text())) else ""

func _dialogue_full_text() -> String:
	if dlg_lines.is_empty():
		return ""
	return str(dlg_lines[dlg_i].get("text", ""))

func _advance_dialogue(delta: float) -> void:
	var full := _dialogue_full_text()
	var fl := float(full.length())
	var vc := -1
	if voice != null and _voice_key != "":
		vc = int(voice.call("visible_chars"))
	if vc >= 0:
		dlg_chars = minf(float(vc), fl)     # 文字跟着配音走（词级时间码）
	else:
		dlg_chars = minf(dlg_chars + DLG_TYPE_SPEED * delta, fl)
	if dlg_body != null:
		dlg_body.text = full.substr(0, int(dlg_chars))

## 顶部一闪而过的提示（静音开关等），1.6s 淡出
func _flash_hint(msg: String) -> void:
	if _hint == null or not is_instance_valid(_hint):
		var layer := CanvasLayer.new()
		layer.layer = 90
		add_child(layer)
		var l := Label.new()
		l.set_anchors_preset(Control.PRESET_CENTER_TOP)
		l.offset_left = -300.0
		l.offset_right = 300.0
		l.offset_top = 30.0
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.add_theme_font_override("font", _font())
		l.add_theme_font_size_override("font_size", 17)
		l.add_theme_color_override("font_color", Color(1.0, 0.92, 0.72))
		l.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.85))
		l.add_theme_constant_override("shadow_offset_x", 2)
		l.add_theme_constant_override("shadow_offset_y", 2)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		layer.add_child(l)
		_hint = l
	_hint.text = msg
	_hint_t = 1.6
	_hint.modulate.a = 1.0

var _hint: Label = null
var _hint_t := 0.0

## 手动跳过本句：立刻停声 + 文字直接给全，再按一次翻页
func _skip_line() -> void:
	chars = float(_typed_text().length())
	if voice != null:
		voice.call("stop")
	_voice_key = ""
	hold = 0.4

func _dialogue_key(event: InputEvent) -> bool:
	if not (event is InputEventKey):
		return false
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return false
	var full := _dialogue_full_text()
	match k.keycode:
		KEY_SPACE, KEY_ENTER, KEY_KP_ENTER:
			if dlg_chars < float(full.length()):
				dlg_chars = float(full.length())
				if dlg_body != null:
					dlg_body.text = full
				if voice != null:
					voice.call("stop")   # 手动跳过：配音立刻停，文字直接给全
				_voice_key = ""
			else:
				dlg_i += 1
				dlg_chars = 0.0
				if dlg_i >= dlg_lines.size():
					_finish_dialogue()
				else:
					_refresh_dialogue()
			get_viewport().set_input_as_handled()
			return true
		KEY_ESCAPE:
			dlg_i = dlg_lines.size()
			_finish_dialogue()
			get_viewport().set_input_as_handled()
			return true
	return false

func _finish_dialogue() -> void:
	dlg_active = false
	if voice != null:
		voice.call("stop")
	_voice_key = ""
	if dlg_panel != null and is_instance_valid(dlg_panel):
		dlg_panel.visible = false
	var cb := dlg_on_done
	dlg_on_done = Callable()
	dlg_lines = []
	if cb.is_valid():
		cb.call()
	_drain_queues()

func dialogue_active() -> bool:
	return dlg_active

# ---------------------------------------------------------------- 输入
func _unhandled_key_input(event: InputEvent) -> void:
	if dlg_active and _dialogue_key(event):
		return
	if not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	if k.keycode == KEY_J and voice != null:
		var muted := bool(voice.call("toggle_mute"))
		_flash_hint("配音已静音（J 恢复）" if muted else "配音已开启")
		get_viewport().set_input_as_handled()
		return
	match k.keycode:
		KEY_T:
			match state:
				1:
					_answer()
					get_viewport().set_input_as_handled()
				2:
					if chars < float(_typed_text().length()):
						_skip_line()
					else:
						_next_line()
					get_viewport().set_input_as_handled()
				0:
					toggle_log()
				3:
					toggle_log()
					get_viewport().set_input_as_handled()
		KEY_ENTER, KEY_KP_ENTER:
			if state == 2:
				if chars < float(_typed_text().length()):
					_skip_line()
				else:
					_next_line()
				get_viewport().set_input_as_handled()
		KEY_ESCAPE:
			if state == 2:
				_finish()
				get_viewport().set_input_as_handled()
			elif state == 3:
				toggle_log()
				get_viewport().set_input_as_handled()
