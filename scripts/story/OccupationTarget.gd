extends Node3D
## 占领设施目标（OccupationTarget）
## relay = 通信中继（可打爆 / 按 E 关闭）
## supply = 补给点（按 E 取走清单）
## checkpoint = 检查站（守卫清不清都能按 E 拆除终端；打爆也行）
## 完成时发出 occupation_target_disabled(target_id)，只发一次。

signal completed(target_id: String)

var id := ""
var kind := "relay"
var label := ""
var encounter: Node = null          # StoryEncounter（只用来在提示里显示还剩多少守卫）
var hp := 130.0
var done := false
var player: Node
var main: Node

var vis_root: Node3D
var prompt: Label3D
var light: OmniLight3D
var blink_t := 0.0

func setup(target_id: String, k: String, text: String, p: Node, m: Node, enc: Node) -> void:
	id = target_id
	kind = k
	label = text
	player = p
	main = m
	encounter = enc
	if kind == "supply":
		hp = 90.0
	_build()
	_register_collider()

func _build() -> void:
	vis_root = Node3D.new()
	add_child(vis_root)
	var m_steel := _mat(Color(0.36, 0.38, 0.40), 0.6, 0.5)
	var m_dark := _mat(Color(0.16, 0.17, 0.18))
	var m_red := _mat(Color(0.72, 0.18, 0.14))
	var m_wood := _mat(Color(0.45, 0.34, 0.22))

	match kind:
		"relay":
			_cyl(vis_root, Vector3(0.0, 2.4, 0.0), 0.14, 4.8, m_steel)
			_box(vis_root, Vector3(0.0, 4.6, 0.0), Vector3(1.4, 0.9, 0.16), m_steel)
			_box(vis_root, Vector3(0.0, 1.0, 0.0), Vector3(1.1, 0.8, 0.7), m_dark)
			light = _light(Vector3(0.0, 5.0, 0.0), Color(1.0, 0.24, 0.2))
			_box(vis_root, Vector3(0.0, 5.06, 0.0), Vector3(0.16, 0.16, 0.16), m_red)
		"supply":
			for i in 4:
				var sx := -0.75 + float(i % 2) * 1.5
				var sz := -0.7 + float(i / 2) * 1.4
				_box(vis_root, Vector3(sx, 0.45 + float(i / 2) * 0.9, sz),
					Vector3(1.35, 0.85, 1.25), m_wood)
				_box(vis_root, Vector3(sx, 0.52 + float(i / 2) * 0.9, sz),
					Vector3(1.36, 0.10, 1.26), m_dark)
			light = _light(Vector3(0.0, 2.4, 0.0), Color(1.0, 0.62, 0.2))
		"checkpoint":
			for sx in [-2.6, 2.6]:
				_cyl(vis_root, Vector3(sx, 1.1, 0.0), 0.13, 2.2, m_steel)
			_box(vis_root, Vector3(0.0, 2.05, 0.0), Vector3(5.4, 0.34, 0.16), m_red)
			_box(vis_root, Vector3(0.0, 2.05, 0.0), Vector3(5.4, 0.10, 0.17), m_dark)
			_box(vis_root, Vector3(1.6, 0.62, 0.0), Vector3(0.7, 1.24, 0.5), m_dark)
			light = _light(Vector3(0.0, 2.6, 0.0), Color(1.0, 0.24, 0.2))

	# 互动提示（贴在装置上，靠近才显示）
	prompt = Label3D.new()
	prompt.text = "按 E · %s" % label
	prompt.font_size = 40
	prompt.pixel_size = 0.006
	prompt.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	prompt.modulate = Color(1.0, 0.88, 0.55)
	prompt.outline_size = 8
	prompt.outline_modulate = Color(0.0, 0.0, 0.0, 0.85)
	prompt.position = Vector3(0.0, 3.2, 0.0)
	prompt.visible = false
	add_child(prompt)

func _register_collider() -> void:
	# 静态碰撞：可以被打，也挡车
	var body := StaticBody3D.new()
	body.name = "TargetBody"
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	var size := Vector3(1.4, 3.0, 1.0)
	if kind == "supply":
		size = Vector3(3.0, 2.2, 2.0)
	elif kind == "checkpoint":
		size = Vector3(5.6, 2.3, 0.9)
	sh.size = size
	cs.shape = sh
	cs.position = Vector3(0.0, size.y * 0.5, 0.0)
	body.add_child(cs)
	add_child(body)
	body.set_meta("story_target", id)

func _mat(c: Color, rough := 0.8, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

func _box(parent: Node3D, pos: Vector3, size: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)

func _cyl(parent: Node3D, pos: Vector3, radius: float, height: float, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius * 1.2
	cm.height = height
	mi.mesh = cm
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)

func _light(pos: Vector3, c: Color) -> OmniLight3D:
	var l := OmniLight3D.new()
	l.position = pos
	l.light_color = c
	l.light_energy = 0.0
	l.omni_range = 9.0
	add_child(l)
	return l

# ---------------------------------------------------------------- 受击 / 互动
func take_hit(dmg: float) -> bool:
	if done:
		return false
	hp -= dmg
	blink_t = 1.0
	if hp <= 0.0:
		_complete()
		return true
	return false

func blast(pos: Vector3, radius: float, dmg: float) -> void:
	if done:
		return
	var d := global_position.distance_to(pos)
	if d > radius + 2.0:
		return
	take_hit(dmg)

func _unhandled_key_input(event: InputEvent) -> void:
	if done or not (event is InputEventKey):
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
	# 检查站不再强制"先清光守卫"：装置本身可以被直接拆除 / 打爆，
	# 守卫还活着只是会继续朝玩家开枪（不再卡任务进度）。
	_complete()
	get_viewport().set_input_as_handled()

func _in_range() -> bool:
	return (player as Node3D).global_position.distance_to(global_position) < 4.2

func _complete() -> void:
	if done:
		return
	done = true
	# 视觉：断电 + 歪斜 + 冒烟
	if light != null:
		light.light_energy = 0.0
	if vis_root != null:
		vis_root.rotation.z = randf_range(-0.12, 0.12)
		var m: StandardMaterial3D = _mat(Color(0.18, 0.18, 0.19))
		for mi in vis_root.find_children("*", "MeshInstance3D", true, false):
			(mi as MeshInstance3D).material_override = m
	if prompt != null:
		prompt.visible = false
	if main != null and main.has_method("boom_fx"):
		main.boom_fx(global_position + Vector3(0.0, 1.5, 0.0), 0.8)
	if main != null and main.has_method("add_wreck_smoke") and vis_root != null:
		main.call("_add_wreck_smoke", vis_root)
	GameEventBus.occupation_target_disabled.emit(id)
	completed.emit(id)

## 读档恢复：只恢复视觉与状态，不重发事件（避免目标重复计数）
func mark_done_visual() -> void:
	if done:
		return
	done = true
	if light != null:
		light.light_energy = 0.0
	if vis_root != null:
		vis_root.rotation.z = randf_range(-0.12, 0.12)
		var m: StandardMaterial3D = _mat(Color(0.18, 0.18, 0.19))
		for mi in vis_root.find_children("*", "MeshInstance3D", true, false):
			(mi as MeshInstance3D).material_override = m
	if prompt != null:
		prompt.visible = false

func _process(delta: float) -> void:
	if done:
		return
	# 红灯呼吸
	blink_t = maxf(0.0, blink_t - delta)
	if light != null:
		light.light_energy = 0.7 + 0.7 * sin(Time.get_ticks_msec() * 0.004) + blink_t * 2.0
	# 靠近提示
	if player != null and is_instance_valid(player):
		var near := _in_range()
		if prompt != null and prompt.visible != near:
			prompt.visible = near
		if near and kind == "checkpoint" and encounter != null and encounter.alive_count(id) > 0:
			# 守卫还活着也能拆，只是提醒一下会被打
			prompt.text = "按 E · %s（还有 %d 名守卫）" % [label, encounter.alive_count(id)]
		else:
			prompt.text = "按 E · %s" % label
