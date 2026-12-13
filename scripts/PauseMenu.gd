extends CanvasLayer
## 暂停菜单（Esc）
## ---------------------------------------------------------------------------
## 原来 Esc 只是把鼠标放出来：没有任何菜单，退出游戏只能 Alt+F4。
## 这里补一个最小可用的暂停层：继续 / 退出。
## 设计约束：
##   - PROCESS_MODE_ALWAYS：树被暂停后自己还要能收 Esc。
##   - 不抢别人的 Esc：大地图开着时 Esc 应该关地图（Minimap 的
##     _unhandled_key_input），所以条件不满足时**不消费事件**。
##   - 演出 / 过场（ui_lock）、商店、大地图、模式选择期间不开菜单，
##     否则会把 await 中的过场流程卡在暂停里。

const PANEL_W := 360.0
const PANEL_H := 236.0

var player: Node = null
var open := false
var _prev_mouse := Input.MOUSE_MODE_CAPTURED
var _panel: Control
var _btn_continue: Button
var _font: SystemFont


func setup(p: Node) -> void:
	player = p


func _ready() -> void:
	layer = 96
	process_mode = Node.PROCESS_MODE_ALWAYS
	_font = SystemFont.new()
	_font.font_names = PackedStringArray([
		"Microsoft YaHei", "SimHei", "Noto Sans CJK SC", "sans-serif"])
	_build()
	visible = false


func _build() -> void:
	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.color = Color(0.02, 0.03, 0.05, 0.62)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)

	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -PANEL_W * 0.5
	panel.offset_right = PANEL_W * 0.5
	panel.offset_top = -PANEL_H * 0.5
	panel.offset_bottom = PANEL_H * 0.5
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.09, 0.12, 0.97)
	sb.set_corner_radius_all(14)
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_color = Color(0.40, 0.50, 0.62, 0.9)
	panel.add_theme_stylebox_override("panel", sb)
	add_child(panel)
	_panel = panel

	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	box.offset_left = 26
	box.offset_right = -26
	box.offset_top = 22
	box.offset_bottom = -20
	box.add_theme_constant_override("separation", 12)
	panel.add_child(box)

	var title := Label.new()
	title.text = "已暂停"
	title.add_theme_font_override("font", _font)
	title.add_theme_font_size_override("font_size", 24)
	title.add_theme_color_override("font_color", Color(0.94, 0.96, 1.0))
	box.add_child(title)

	var sub := Label.new()
	sub.text = "剧情进度已保存在最近的检查点"
	sub.add_theme_font_override("font", _font)
	sub.add_theme_font_size_override("font_size", 12)
	sub.add_theme_color_override("font_color", Color(0.55, 0.62, 0.72))
	box.add_child(sub)

	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 6)
	box.add_child(spacer)

	_btn_continue = _button(box, "继续游戏  (Esc)", Color(0.16, 0.24, 0.34), close)
	_button(box, "退出游戏", Color(0.30, 0.16, 0.14), _quit)


func _button(parent: Node, text: String, col: Color, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 46)
	b.add_theme_font_override("font", _font)
	b.add_theme_font_size_override("font_size", 16)
	b.add_theme_color_override("font_color", Color(0.92, 0.95, 1.0))
	var n := StyleBoxFlat.new()
	n.bg_color = col
	n.set_corner_radius_all(9)
	var h := StyleBoxFlat.new()
	h.bg_color = col.lightened(0.16)
	h.set_corner_radius_all(9)
	var pr := StyleBoxFlat.new()
	pr.bg_color = col.darkened(0.18)
	pr.set_corner_radius_all(9)
	b.add_theme_stylebox_override("normal", n)
	b.add_theme_stylebox_override("hover", h)
	b.add_theme_stylebox_override("pressed", pr)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


## 能在当前状态下开菜单吗（不能抢 Esc）
func _can_open() -> bool:
	if open:
		return false
	if get_tree().paused:
		return false
	if player == null or not is_instance_valid(player):
		return true
	if bool(player.get("ui_lock")) or bool(player.get("map_open")):
		return false
	var shop = player.get("shop")
	if shop != null and is_instance_valid(shop) and bool(shop.get("is_open")):
		return false
	return true


func _input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo or k.keycode != KEY_ESCAPE:
		return
	if open:
		close()
		get_viewport().set_input_as_handled()
	elif _can_open():
		show_menu()
		get_viewport().set_input_as_handled()


func show_menu() -> void:
	if open:
		return
	open = true
	_prev_mouse = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	visible = true
	get_tree().paused = true
	if _btn_continue != null:
		_btn_continue.grab_focus()


func close() -> void:
	if not open:
		return
	open = false
	visible = false
	get_tree().paused = false
	var can_lock := true
	if player != null and is_instance_valid(player):
		can_lock = not bool(player.get("ui_lock")) and not bool(player.get("map_open"))
	if can_lock and _prev_mouse == Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _quit() -> void:
	get_tree().paused = false
	get_tree().quit()
