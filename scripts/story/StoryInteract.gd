extends Node3D
## 通用剧情交互点（StoryInteract）
## ---------------------------------------------------------------------------
## 一个可复用的 E 键交互装置：控制台 / 资金箱 / 情报终端 / 证据终端。
## - 只有玩家靠近且在交互半径内才响应；ui_lock 时忽略（死亡演出/读档锁定）。
## - once=true 时只触发一次；重复按键不会再发事件（幂等）。
## - 只负责"按下 E"这一件事：业务由 used 信号或控制器决定，不给钱、不改任务。
## 视觉全部程序化生成，和工程其它模块一致（项目没有 .tscn 资源）。

signal used(id: String)

var id := ""
var label := ""
var kind := "console"          # console / cash / terminal / pedestal
var radius := 4.2
var once := true
var done := false
var enabled_state := true

var player: Node = null
var prompt: Label3D = null
var glow: OmniLight3D = null
var block_text := ""           # 非空时按 E 只提示、不触发（例如"还有守卫"）

var _blink := 0.0
var _near := false

func setup(interact_id: String, text: String, k := "console") -> void:
	id = interact_id
	label = text
	kind = k
	_build()
	_set_prompt_text()

# ---------------------------------------------------------------- 外观
func _build() -> void:
	var root := Node3D.new()
	root.name = "Vis"
	add_child(root)
	var steel := _mat(Color(0.34, 0.36, 0.40), 0.55, 0.45)
	var dark := _mat(Color(0.13, 0.14, 0.16), 0.7, 0.2)
	var body_col := _mat(Color(0.22, 0.24, 0.27), 0.6, 0.3)

	match kind:
		"console":
			_box(root, Vector3(0.0, 0.42, 0.0), Vector3(1.9, 0.84, 0.95), body_col)
			_box(root, Vector3(0.0, 0.86, 0.0), Vector3(2.0, 0.06, 1.0), steel)
			# 三块监视器（屏幕朝 +Z：玩家从大门方向过来，正面朝着玩家）
			for sx in [-0.56, 0.0, 0.56]:
				_box(root, Vector3(sx, 1.28, 0.06), Vector3(0.46, 0.42, 0.06), dark)
				_box(root, Vector3(sx, 1.28, 0.10), Vector3(0.38, 0.30, 0.02),
					_glow_mat(Color(0.88, 0.24, 0.20)))
			# 键盘 + 警报灯
			_box(root, Vector3(0.0, 0.90, -0.34), Vector3(0.86, 0.05, 0.34), dark)
			glow = _light(Vector3(0.0, 1.9, 0.0), Color(1.0, 0.30, 0.24))
		"cash":
			# 两只并排的深绿帆布资金袋
			for sx in [-0.42, 0.42]:
				_box(root, Vector3(sx, 0.34, 0.0), Vector3(0.72, 0.68, 0.52),
					_mat(Color(0.20, 0.26, 0.20), 0.95))
				_box(root, Vector3(sx, 0.70, 0.0), Vector3(0.74, 0.08, 0.54),
					_mat(Color(0.13, 0.17, 0.13), 0.9))
				_box(root, Vector3(sx, 0.74, 0.0), Vector3(0.18, 0.10, 0.16),
					_mat(Color(0.62, 0.52, 0.24), 0.5, 0.6))
			glow = _light(Vector3(0.0, 1.2, 0.0), Color(1.0, 0.86, 0.4))
		"terminal":
			_box(root, Vector3(0.0, 0.70, 0.0), Vector3(0.36, 1.40, 0.30), body_col)
			_box(root, Vector3(0.0, 1.38, -0.16), Vector3(0.86, 0.56, 0.06), dark)
			_box(root, Vector3(0.0, 1.38, -0.20), Vector3(0.76, 0.44, 0.02),
				_glow_mat(Color(0.42, 0.78, 1.0)))
			glow = _light(Vector3(0.0, 1.6, 0.0), Color(0.45, 0.72, 1.0))
		_:
			_box(root, Vector3(0.0, 0.10, 0.0), Vector3(1.1, 0.20, 1.1), steel)
			_box(root, Vector3(0.0, 0.34, 0.0), Vector3(0.5, 0.30, 0.5), body_col)

	prompt = Label3D.new()
	prompt.text = ""
	prompt.font_size = 40
	prompt.pixel_size = 0.006
	prompt.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	prompt.modulate = Color(1.0, 0.90, 0.58)
	prompt.outline_size = 8
	prompt.outline_modulate = Color(0.0, 0.0, 0.0, 0.88)
	prompt.position = Vector3(0.0, 1.96, 0.0)
	prompt.visible = false
	add_child(prompt)

func _set_prompt_text() -> void:
	if prompt == null:
		return
	prompt.text = "按 E · %s" % label

func _mat(c: Color, rough := 0.8, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

func _glow_mat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.emission_enabled = true
	m.emission = c
	m.emission_energy_multiplier = 1.1
	m.roughness = 0.4
	return m

func _box(parent: Node3D, pos: Vector3, size: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)

func _light(pos: Vector3, c: Color) -> OmniLight3D:
	var l := OmniLight3D.new()
	l.position = pos
	l.light_color = c
	l.light_energy = 0.7
	l.omni_range = 7.0
	add_child(l)
	return l

# ---------------------------------------------------------------- 交互
func set_enabled(on: bool) -> void:
	enabled_state = on

func mark_done() -> void:
	done = true
	if prompt != null:
		prompt.visible = false
	if glow != null:
		glow.light_energy = 0.0

func _process(delta: float) -> void:
	if glow != null and not done:
		_blink += delta
		glow.light_energy = 0.55 + 0.35 * sin(_blink * 3.2)
	if prompt == null:
		return
	_near = _in_range() and not done and enabled_state
	prompt.visible = _near
	if _near and block_text != "":
		if prompt.text != block_text:
			prompt.text = block_text
	elif _near and prompt.text != "按 E · %s" % label:
		prompt.text = "按 E · %s" % label

func _in_range() -> bool:
	if player == null or not is_instance_valid(player):
		return false
	return (player as Node3D).global_position.distance_to(global_position) <= radius

func _unhandled_key_input(event: InputEvent) -> void:
	if done or not enabled_state:
		return
	if not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo or k.keycode != KEY_E:
		return
	if player == null or not is_instance_valid(player):
		return
	if bool(player.get("ui_lock")):
		return
	if not _in_range():
		return
	if block_text != "":
		if player.has_method("show_toast"):
			player.show_toast(str(block_text).replace("按 E · ", ""), Color(1.0, 0.72, 0.46))
		get_viewport().set_input_as_handled()
		return
	_fire()
	get_viewport().set_input_as_handled()

func _fire() -> void:
	# 带拦截文案时（例如"先清掉外围守军"）只提示，不消耗一次性交互
	if block_text != "":
		if player != null and is_instance_valid(player) and player.has_method("show_toast"):
			player.show_toast(str(block_text).replace("按 E · ", ""), Color(1.0, 0.72, 0.46))
		return
	if once:
		mark_done()
	used.emit(id)
