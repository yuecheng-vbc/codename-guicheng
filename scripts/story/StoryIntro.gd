extends CanvasLayer
## M00 开场标题演出（StoryIntro）
## ---------------------------------------------------------------------------
## 计划 M00：进入剧情后 2–4 秒标题演出，展示"归城行动 · 第一天 05:40 · 城市外围机场"，
## 演出期暂时禁用攻击/移动（ui_lock），按任意键可立即跳过。
## 只在"新开剧情"时播放；从检查点继续不播。

const HOLD := 3.8
const FADE_IN := 0.5
const FADE_OUT := 0.55

var player: Node = null
var done := false
var _t := 0.0
var _root: ColorRect
var _box: VBoxContainer
var _hint: Label
var _qhud: CanvasLayer = null      # 画质提示条（开局那一下"画质：高"会压在字幕上）
var _on_done: Callable = Callable()

func setup(p: Node) -> void:
	player = p
	layer = 85
	process_mode = Node.PROCESS_MODE_ALWAYS

func play(on_done: Callable = Callable()) -> void:
	_on_done = on_done
	_build()
	if player != null and is_instance_valid(player):
		player.set("ui_lock", true)
		var hl = player.get("hud_layer")
		if hl != null and is_instance_valid(hl):
			hl.visible = false
	# 画质提示在独立 CanvasLayer 上，开场演出期间会浮在标题右上角，一并收起
	_qhud = get_tree().root.find_child("QualityHud", true, false) as CanvasLayer
	if _qhud != null:
		_qhud.visible = false
	var tw := create_tween()
	_root.color.a = 0.0
	# 全黑标题卡：原来留 8% 透明度，会透出出生点随机一块路面/树影，
	# 看着像没画完。计划允许"简单开场字幕"，纯黑反而干净。
	tw.tween_property(_root, "color:a", 1.0, FADE_IN)
	tw.parallel().tween_property(_box, "modulate:a", 1.0, FADE_IN + 0.25)
	set_process(true)
	set_process_unhandled_input(true)

func _build() -> void:
	_root = ColorRect.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.color = Color(0.0, 0.0, 0.0, 0.0)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	_box = VBoxContainer.new()
	_box.set_anchors_preset(Control.PRESET_CENTER)
	_box.offset_left = -420.0
	_box.offset_top = -70.0
	_box.offset_right = 420.0
	_box.offset_bottom = 70.0
	_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_box.add_theme_constant_override("separation", 10)
	_box.modulate.a = 0.0
	_root.add_child(_box)

	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Microsoft YaHei", "PingFang SC", "SimHei", "Arial"])

	var t1 := Label.new()
	t1.text = "归城行动"
	t1.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	t1.add_theme_font_override("font", font)
	t1.add_theme_font_size_override("font_size", 54)
	t1.add_theme_color_override("font_color", Color(0.96, 0.94, 0.86))
	_box.add_child(t1)

	var t2 := Label.new()
	t2.text = "第一天 05:40 · 城市外围机场"
	t2.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	t2.add_theme_font_override("font", font)
	t2.add_theme_font_size_override("font_size", 20)
	t2.add_theme_color_override("font_color", Color(0.82, 0.80, 0.72))
	_box.add_child(t2)

	var line := ColorRect.new()
	line.custom_minimum_size = Vector2(360.0, 2.0)
	line.color = Color(0.82, 0.62, 0.30, 0.75)
	line.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_box.add_child(line)

	_hint = Label.new()
	_hint.text = "按任意键跳过"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.add_theme_font_override("font", font)
	_hint.add_theme_font_size_override("font_size", 12)
	_hint.add_theme_color_override("font_color", Color(0.62, 0.62, 0.60))
	_box.add_child(_hint)

func _process(delta: float) -> void:
	if done:
		return
	_t += delta
	if _t >= HOLD:
		skip()

func _unhandled_input(event: InputEvent) -> void:
	if done:
		return
	if event is InputEventKey or event is InputEventMouseButton:
		skip()
		get_viewport().set_input_as_handled()

func skip(immediate := false) -> void:
	if done:
		return
	done = true
	set_process(false)
	set_process_unhandled_input(false)
	if player != null and is_instance_valid(player):
		player.set("ui_lock", false)
		var hl = player.get("hud_layer")
		if hl != null and is_instance_valid(hl):
			hl.visible = true
	if _qhud != null and is_instance_valid(_qhud):
		_qhud.visible = true
	# 程序化跳过（intro_skip / 测试）直接结束，不等淡出，保证"跳过 → 来电"是同步的
	if immediate:
		_finish()
		return
	var tw := create_tween()
	tw.tween_property(_root, "color:a", 0.0, FADE_OUT)
	tw.parallel().tween_property(_box, "modulate:a", 0.0, FADE_OUT * 0.7)
	tw.tween_callback(_finish)

func _finish() -> void:
	if _on_done.is_valid():
		_on_done.call()
	queue_free()
