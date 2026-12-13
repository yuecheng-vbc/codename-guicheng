extends CanvasLayer
## 结局统计面板（STORY-14）
## ---------------------------------------------------------------------------
## 通关后展示：任务完成数、总用时、剩余资金、击倒数、检查点。
## 非模态：不锁玩家操作，提供"继续探索"按钮 / Esc 关闭；18 秒后自动淡出。

const AUTO_CLOSE := 18.0

var player: Node = null
var _root: Control
var _panel: PanelContainer
var _t := 0.0
var _closed := false

func setup(p: Node) -> void:
	player = p
	layer = 70
	process_mode = Node.PROCESS_MODE_ALWAYS

func show_stats(stats: Dictionary) -> void:
	_build(stats)
	set_process(true)
	set_process_unhandled_input(true)

func _build(stats: Dictionary) -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	_panel = PanelContainer.new()
	_panel.set_anchors_preset(Control.PRESET_CENTER)
	_panel.offset_left = -250.0
	_panel.offset_top = -190.0
	_panel.offset_right = 250.0
	_panel.offset_bottom = 190.0
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.07, 0.09, 0.94)
	sb.set_corner_radius_all(14)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = Color(0.82, 0.62, 0.28, 0.85)
	sb.set_content_margin_all(24)
	_panel.add_theme_stylebox_override("panel", sb)
	_root.add_child(_panel)

	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Microsoft YaHei", "PingFang SC", "SimHei", "Arial"])
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	_panel.add_child(vb)

	var title := Label.new()
	title.text = "归城行动 · 完成"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_override("font", font)
	title.add_theme_font_size_override("font_size", 30)
	title.add_theme_color_override("font_color", Color(1.0, 0.86, 0.48))
	vb.add_child(title)

	var sub := Label.new()
	sub.text = "城市控制权正在恢复 · 已开放自由探索"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.add_theme_font_override("font", font)
	sub.add_theme_font_size_override("font_size", 13)
	sub.add_theme_color_override("font_color", Color(0.76, 0.84, 0.74))
	vb.add_child(sub)

	vb.add_child(_line())

	var rows := [
		["主线任务", str(stats.get("missions", "14 / 14"))],
		["行动用时", str(stats.get("time", "—"))],
		["剩余资金", str(stats.get("money", "—"))],
		["击倒敌人", str(stats.get("kills", "—"))],
		["最终检查点", str(stats.get("checkpoint", "CP13"))],
	]
	for r in rows:
		var h := HBoxContainer.new()
		var k := Label.new()
		k.text = str(r[0])
		k.custom_minimum_size = Vector2(150.0, 0.0)
		k.add_theme_font_override("font", font)
		k.add_theme_font_size_override("font_size", 15)
		k.add_theme_color_override("font_color", Color(0.62, 0.70, 0.78))
		h.add_child(k)
		var v := Label.new()
		v.text = str(r[1])
		v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		v.add_theme_font_override("font", font)
		v.add_theme_font_size_override("font_size", 16)
		v.add_theme_color_override("font_color", Color(0.94, 0.96, 1.0))
		h.add_child(v)
		vb.add_child(h)

	vb.add_child(_line())

	var btn := Button.new()
	btn.text = "继续探索"
	btn.custom_minimum_size = Vector2(0.0, 38.0)
	btn.add_theme_font_override("font", font)
	btn.add_theme_font_size_override("font_size", 15)
	btn.pressed.connect(close)
	vb.add_child(btn)

	var hint := Label.new()
	hint.text = "按 Esc 关闭 · 18 秒后自动淡出"
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.add_theme_font_override("font", font)
	hint.add_theme_font_size_override("font_size", 11)
	hint.add_theme_color_override("font_color", Color(0.52, 0.58, 0.64))
	vb.add_child(hint)

func _line() -> ColorRect:
	var l := ColorRect.new()
	l.custom_minimum_size = Vector2(0.0, 1.0)
	l.color = Color(0.52, 0.48, 0.34, 0.55)
	return l

func _process(delta: float) -> void:
	if _closed:
		return
	_t += delta
	if _t >= AUTO_CLOSE:
		close()

func _unhandled_input(event: InputEvent) -> void:
	if _closed:
		return
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo and k.keycode == KEY_ESCAPE:
			close()
			get_viewport().set_input_as_handled()

func close() -> void:
	if _closed:
		return
	_closed = true
	set_process(false)
	set_process_unhandled_input(false)
	var tw := create_tween()
	tw.tween_property(_root, "modulate:a", 0.0, 0.45)
	tw.tween_callback(queue_free)
