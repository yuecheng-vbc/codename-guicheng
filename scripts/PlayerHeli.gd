extends CharacterBody3D
## 玩家可驾驶的警用直升机
## 飞行：W/S 前后 · A/D 横移 · Space 上升 / Ctrl 下降 · 鼠标 转向
## 攻击：鼠标瞄准（低头自动切机头炮手视角）· 左键机枪（按住连发）· 右键导弹 · F 下机
## 瞄准辅助：准星附近自动吸附目标；开火时枪口/导弹朝目标汇聚，准星轻微跟瞄

const MAX_SPEED := 32.0
const SIDE_SPEED := 18.0
const LIFT_SPEED := 10.0
const MAX_HP := 2700.0   # 机体血量（原 900 的三倍）：被打时掉的是机体，不是玩家
const MG_CD := 0.07
const MG_DMG := 34.0
const MISSILE_N := 3
const MISSILE_DMG := 320.0
const MISSILE_REGEN := 40.0   # 打光后每 40 秒回填一枚
const LOCK_TIME := 0.10       # 目标保持多久算稳定锁定（只影响提示文字）
const AIM_RAY_MAX := 260.0

# ---- 瞄准辅助（屏幕空间，按 900p 基准缩放）----
const ASSIST_PX := 46.0        # 准星周围的基础吸附半径
const ASSIST_MAX_PX := 130.0   # 吸附半径上限（再远就不抢准星了）

# ---- 相机 ----
const CAM_CHASE := Vector3(0.0, 3.2, 13.0)   # 追尾机位（局部 +z 向后）
## 机头炮手位：机身最前端 z=-2.65、炮口 z=-3.0，机位必须再往前，
## 否则近裁剪面会切进座舱玻璃/机头（表现就是半个屏幕被深蓝色多边形糊住）
const CAM_GUN := Vector3(0.0, 2.20, -4.10)
const PITCH_MIN := -1.22
const PITCH_MAX := 0.46

const S_ROTOR := preload("res://audio/rotor_loop.wav")
const S_GUN := preload("res://audio/gun_minigun.wav")

var main: Node
var player: Node
var owner_station: Node    # 停在警察局停机坪时指向 PoliceStation，坠毁要通知它清引用
var driving := false
var dead := false

var cam: Camera3D
var body_root: Node3D
var rotor: Node3D
var tail_rotor: Node3D
var gun_mount: Node3D      # 机头炮塔（会跟着瞄准方向转）
var muzzle: Node3D
var gun_light: OmniLight3D
var hardpoints: Array[Node3D] = []

var hp := MAX_HP
var mg_cd := 0.0
var mg_trigger := false   # 按住左键连发
var input_lock := 0.0     # 刚上机的 0.35 秒内忽略 F（否则同一个 F 事件会当场下机）
var missiles := MISSILE_N
var regen_t := 0.0

var mouse_sens := 0.0026  # 鼠标每像素的机身偏航（弧度）
var pitch_sens := 0.0017
var cam_pitch := -0.22    # 相机俯仰（弧度，负=向下看），持久有效
var assist_on := true     # 瞄准辅助总开关（自检脚本会关掉它做对照）
var roll_v := 0.0

# ---- 当前目标（屏幕空间吸附到的单位）----
var soft_node: Node3D = null
var soft_kind := ""
var soft_pos := Vector3.ZERO
var soft_px := 9999.0
var soft_thr := 1.0
# 兼容旧接口：lock_* 与 soft_* 同步
var lock_node: Node3D = null
var lock_pos := Vector3.ZERO
var lock_kind := ""
var lock_t := 0.0

var frame_aim := {}       # 本帧的准星射线结果，机枪/炮塔共用，避免重复投射
var status_t := 0.0
var flash_t := 0.0
var rotor_spin := 0.0

# ---- HUD ----
var hud_layer: CanvasLayer
var hc_root: Control          # 锚定屏幕中心的准星容器
var hc_parts: Array[ColorRect] = []
var hc_core: Array[ColorRect] = []
var hc_dot: ColorRect
var box_root: Control         # 目标框
var box_parts: Array[ColorRect] = []
var box_label: Label
var status_label: Label
var hc_gap := 15.0

var snd_rotor: AudioStreamPlayer3D
var snd_gun: AudioStreamPlayer3D
var beacon: OmniLight3D
var beacon_t := 0.0

func _ready() -> void:
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(3.0, 1.7, 7.4)
	cs.shape = box
	cs.position = Vector3(0.0, 0.95, 0.6)   # 碰撞盒底 = 起落架底（0.10），停机坪上不会陷进去
	add_child(cs)

	body_root = Node3D.new()
	add_child(body_root)
	_build_body()

	cam = Camera3D.new()
	cam.fov = 70.0
	cam.near = 0.1
	cam.far = 3000.0
	cam.current = false
	get_parent().add_child(cam)

	snd_rotor = AudioStreamPlayer3D.new()
	snd_rotor.stream = S_ROTOR
	snd_rotor.volume_db = -16.0
	snd_rotor.max_distance = 220.0
	snd_rotor.unit_size = 26.0
	add_child(snd_rotor)

	snd_gun = AudioStreamPlayer3D.new()
	snd_gun.stream = S_GUN
	snd_gun.volume_db = -4.0
	snd_gun.max_distance = 200.0
	add_child(snd_gun)

	beacon = OmniLight3D.new()
	beacon.light_color = Color(0.35, 0.6, 1.0)
	beacon.light_energy = 1.2
	beacon.omni_range = 9.0
	beacon.position = Vector3(0.0, 2.4, 0.4)
	add_child(beacon)

	_build_hud()

# ---------------------------------------------------------------- 飞行 HUD
func _build_hud() -> void:
	hud_layer = CanvasLayer.new()
	hud_layer.layer = 5
	hud_layer.visible = false
	add_child(hud_layer)

	# 准星容器：锚在屏幕中心，子元素坐标 = 相对屏幕中心的偏移
	hc_root = Control.new()
	hc_root.set_anchors_preset(Control.PRESET_CENTER)
	hc_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud_layer.add_child(hc_root)

	# 十字准星：4 条黑底衬 + 4 条亮芯 + 中心点
	for i in 4:
		var t := ColorRect.new()
		t.color = Color(0, 0, 0, 0.55)
		t.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hc_root.add_child(t)
		hc_parts.append(t)
	for i in 4:
		var c := ColorRect.new()
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hc_root.add_child(c)
		hc_core.append(c)
	hc_dot = ColorRect.new()
	hc_dot.color = Color(0, 0, 0, 0.45)
	hc_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hc_root.add_child(hc_dot)

	# 目标框：4 条边 + 名称/距离标签
	box_root = Control.new()
	box_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box_root.visible = false
	hud_layer.add_child(box_root)
	for i in 4:
		var b := ColorRect.new()
		b.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box_root.add_child(b)
		box_parts.append(b)
	box_label = Label.new()
	box_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box_label.size = Vector2(180, 22)
	box_label.add_theme_font_size_override("font_size", 15)
	box_label.add_theme_color_override("font_color", Color(1.0, 0.68, 0.38))
	box_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
	box_label.add_theme_constant_override("shadow_offset_x", 1)
	box_label.add_theme_constant_override("shadow_offset_y", 1)
	box_label.visible = false
	hud_layer.add_child(box_label)

	# 底部状态行：高度 / 导弹 / 机体
	var sp := Panel.new()
	sp.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	sp.offset_left = -280.0
	sp.offset_top = -52.0
	sp.offset_right = 280.0
	sp.offset_bottom = -12.0
	sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ssb := StyleBoxFlat.new()
	ssb.bg_color = Color(0.03, 0.05, 0.08, 0.6)
	ssb.set_corner_radius_all(6)
	sp.add_theme_stylebox_override("panel", ssb)
	hud_layer.add_child(sp)
	status_label = Label.new()
	status_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	status_label.position = Vector2(-270, -44)
	status_label.size = Vector2(540, 26)
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	status_label.add_theme_font_size_override("font_size", 16)
	status_label.add_theme_color_override("font_color", Color(0.85, 0.92, 1.0))
	status_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	status_label.add_theme_constant_override("shadow_offset_x", 1)
	status_label.add_theme_constant_override("shadow_offset_y", 1)
	status_label.text = ""
	hud_layer.add_child(status_label)

func _update_crosshair() -> void:
	if hud_layer == null or not hud_layer.visible:
		return
	var hot := soft_node != null and is_instance_valid(soft_node)
	var col := Color(1.0, 0.55, 0.28, 0.98) if hot else Color(0.62, 1.0, 0.68, 0.95)
	var gap := hc_gap + (4.0 if hot else 0.0)
	var ln := 11.0
	# 底衬（比亮芯各外扩 2px）
	var back := [
		[Vector2(4.2, ln + 8.0), Vector2(-2.1, -gap - ln - 4.0)],
		[Vector2(4.2, ln + 8.0), Vector2(-2.1, gap - 4.0)],
		[Vector2(ln + 8.0, 4.2), Vector2(-gap - ln - 4.0, -2.1)],
		[Vector2(ln + 8.0, 4.2), Vector2(gap - 4.0, -2.1)],
	]
	var core := [
		[Vector2(2.2, ln), Vector2(-1.1, -gap - ln)],
		[Vector2(2.2, ln), Vector2(-1.1, gap)],
		[Vector2(ln, 2.2), Vector2(-gap - ln, -1.1)],
		[Vector2(ln, 2.2), Vector2(gap, -1.1)],
	]
	for i in 4:
		hc_parts[i].size = back[i][0]
		hc_parts[i].position = back[i][1]
		hc_parts[i].color = Color(0, 0, 0, 0.5)
		hc_core[i].size = core[i][0]
		hc_core[i].position = core[i][1]
		hc_core[i].color = col
	# 中心点：吸附到目标时收起来，不挡住目标本体
	hc_dot.size = Vector2(6, 6)
	hc_dot.position = Vector2(-3, -3)
	hc_dot.visible = not hot

func _update_target_box() -> void:
	if box_root == null:
		return
	if soft_node == null or not is_instance_valid(soft_node) or hud_layer == null or not hud_layer.visible:
		box_root.visible = false
		box_label.visible = false
		return
	if cam == null or cam.is_position_behind(soft_pos):
		box_root.visible = false
		box_label.visible = false
		return
	var sp := cam.unproject_position(soft_pos)
	var vp := cam.get_viewport()
	var half := Vector2(vp.get_visible_rect().size) * 0.5
	var ppr := half.y / tan(deg_to_rad(cam.fov) * 0.5)
	var d := cam.global_position.distance_to(soft_pos)
	var rpx := clampf(atan(_soft_radius() / maxf(4.0, d)) * ppr, 7.0, 95.0)
	# 框要比准星的四条臂（约 60px 跨度）略大，否则两者叠在一起糊成一团
	var s := clampf(rpx * 3.2, 62.0, 210.0)
	var col := Color(1.0, 0.80, 0.35, 0.80)
	box_root.visible = true
	box_root.position = sp - Vector2(s * 0.5, s * 0.5)
	box_root.size = Vector2(s, s)
	var t := 2.0
	var bars := [
		[Vector2(s, t), Vector2.ZERO],
		[Vector2(s, t), Vector2(0.0, s - t)],
		[Vector2(t, s), Vector2.ZERO],
		[Vector2(t, s), Vector2(s - t, 0.0)],
	]
	for i in 4:
		box_parts[i].size = bars[i][0]
		box_parts[i].position = bars[i][1]
		box_parts[i].color = col
	var names := {"ped": "行人", "cop": "警察", "car": "车辆", "heavy": "重装兵"}
	box_label.visible = true
	box_label.text = "%s · %dm" % [str(names.get(soft_kind, "目标")), int(d)]
	box_label.position = sp + Vector2(-90.0, -s * 0.5 - 24.0)

func _update_status() -> void:
	if status_label == null:
		return
	var msl := ""
	for i in MISSILE_N:
		msl += "●" if i < missiles else "○"
	var hull := clampf(hp / MAX_HP, 0.0, 1.0)
	var n := int(round(hull * 10.0))
	var hb := ""
	for i in 10:
		hb += "█" if i < n else "░"
	var hcol := Color(0.55, 1.0, 0.62)
	if hull < 0.35:
		hcol = Color(1.0, 0.36, 0.30)
	elif hull < 0.7:
		hcol = Color(1.0, 0.72, 0.35)
	status_label.add_theme_color_override("font_color", hcol)
	var alt := int(global_position.y)
	var extra := ""
	if soft_node != null and is_instance_valid(soft_node):
		var d := int(global_position.distance_to(soft_pos))
		extra = "    目标 %s %dm" % [str({"ped": "行人", "cop": "警察", "car": "车辆", "heavy": "重装兵"}.get(soft_kind, "目标")), d]
	status_label.text = "高度 %dm    导弹 %s    机体 %s%s" % [alt, msl, hb, extra]

# ---------------------------------------------------------------- 外观
func _mat(c: Color, rough := 0.5, metal := 0.35) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

func _bx(parent: Node3D, pos: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)
	return mi

func _build_body() -> void:
	var white := _mat(Color(0.86, 0.87, 0.89), 0.4, 0.25)
	var blue := _mat(Color(0.09, 0.19, 0.42), 0.45, 0.3)
	var dark := _mat(Color(0.09, 0.10, 0.11), 0.6, 0.4)
	var glass := _mat(Color(0.10, 0.16, 0.22), 0.08, 0.85)
	var red := _mat(Color(0.62, 0.09, 0.08), 0.5, 0.2)

	# 机身 / 机头 / 尾梁
	_bx(body_root, Vector3(0, 1.0, 0.2), Vector3(2.3, 1.7, 3.6), white)
	_bx(body_root, Vector3(0, 1.05, -2.0), Vector3(1.9, 1.2, 1.3), white).rotation.x = 0.12
	_bx(body_root, Vector3(0, 1.55, -1.6), Vector3(1.95, 0.9, 1.6), glass)
	_bx(body_root, Vector3(0, 0.75, 1.4), Vector3(2.32, 0.42, 2.2), blue)
	_bx(body_root, Vector3(0, 0.62, -1.9), Vector3(1.8, 0.3, 0.8), blue)
	_bx(body_root, Vector3(0, 1.35, 3.1), Vector3(0.55, 0.55, 4.2), white)
	_bx(body_root, Vector3(0, 1.95, 4.6), Vector3(0.16, 1.3, 0.9), white)
	_bx(body_root, Vector3(0, 1.35, 5.05), Vector3(0.12, 0.5, 0.5), blue)
	# 尾桨
	tail_rotor = Node3D.new()
	tail_rotor.position = Vector3(0.16, 1.95, 4.75)
	body_root.add_child(tail_rotor)
	for i in 2:
		var blade := _bx(tail_rotor, Vector3.ZERO, Vector3(0.05, 1.25, 0.12), dark)
		blade.rotation.x = float(i) * PI * 0.5

	# 主旋翼
	_bx(body_root, Vector3(0, 2.05, 0.1), Vector3(0.22, 0.55, 0.22), dark)
	rotor = Node3D.new()
	rotor.position = Vector3(0, 2.35, 0.1)
	body_root.add_child(rotor)
	for i in 4:
		var b := _bx(rotor, Vector3.ZERO, Vector3(0.26, 0.05, 4.6), dark)
		b.rotation.y = float(i) * PI * 0.5
	var hub := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.24
	cm.bottom_radius = 0.24
	cm.height = 0.2
	cm.radial_segments = 12
	hub.mesh = cm
	hub.position = Vector3(0, 2.35, 0.1)
	hub.material_override = dark
	body_root.add_child(hub)

	# 起落架
	for sx in [-1.0, 1.0]:
		_bx(body_root, Vector3(sx * 1.0, 0.16, 0.2), Vector3(0.12, 0.12, 3.0), dark)
		for sz in [-1.2, 1.1]:
			_bx(body_root, Vector3(sx * 1.0, 0.4, sz), Vector3(0.1, 0.55, 0.1), dark)

	# 机头下方炮塔：底座 + 可转动的枪架 + 枪管（瞄准时整座跟着目标转）
	gun_mount = Node3D.new()
	gun_mount.position = Vector3(0.0, 0.42, -2.1)
	body_root.add_child(gun_mount)
	_bx(gun_mount, Vector3(0.0, 0.06, 0.0), Vector3(0.30, 0.24, 0.42), dark)
	_bx(gun_mount, Vector3(0.0, 0.0, -0.26), Vector3(0.22, 0.22, 0.34), dark)
	var gun := MeshInstance3D.new()
	var gm := CylinderMesh.new()
	gm.top_radius = 0.075
	gm.bottom_radius = 0.075
	gm.height = 0.72
	gm.radial_segments = 10
	gun.mesh = gm
	gun.rotation.x = PI * 0.5
	gun.position = Vector3(0.0, 0.0, -0.52)
	gun.material_override = dark
	gun_mount.add_child(gun)
	muzzle = Node3D.new()
	muzzle.position = Vector3(0.0, 0.0, -0.9)
	gun_mount.add_child(muzzle)
	gun_light = OmniLight3D.new()
	gun_light.light_color = Color(1.0, 0.82, 0.45)
	gun_light.light_energy = 0.0
	gun_light.omni_range = 8.0
	gun_light.position = Vector3(0.0, 0.0, -1.1)
	gun_mount.add_child(gun_light)

	# 短翼 + 两侧导弹发射巢（3 发导弹的由来，看着就知道还剩几发）
	for sx in [-1.0, 1.0]:
		_bx(body_root, Vector3(sx * 1.55, 0.95, 0.3), Vector3(1.1, 0.13, 0.62), white)
		var pod := Node3D.new()
		pod.position = Vector3(sx * 2.02, 0.86, 0.3)
		body_root.add_child(pod)
		_bx(pod, Vector3.ZERO, Vector3(0.36, 0.30, 0.72), dark)
		_bx(pod, Vector3(0.0, 0.0, -0.36), Vector3(0.30, 0.24, 0.06), red)
		hardpoints.append(pod)

	# 警灯 + 侧门标识
	_bx(body_root, Vector3(1.17, 1.5, 0.6), Vector3(0.04, 0.3, 1.4), blue)
	_bx(body_root, Vector3(-1.17, 1.5, 0.6), Vector3(0.04, 0.3, 1.4), blue)
	_bx(body_root, Vector3(0.0, 1.86, 0.1), Vector3(0.5, 0.1, 0.24), red)

# ---------------------------------------------------------------- 上下机
func can_enter() -> bool:
	return not driving and not dead

func enter(p: Node) -> void:
	driving = true
	player = p
	mg_cd = 0.0
	mg_trigger = false
	lock_t = 0.0
	lock_node = null
	lock_kind = ""
	soft_node = null
	soft_kind = ""
	frame_aim = {}
	missiles = mini(MISSILE_N, missiles + 1)   # 每次上机补一枚，不至于彻底打光
	input_lock = 0.35
	cam_pitch = -0.22
	if cam != null:
		cam.current = true
		cam.global_position = global_position + Vector3(0, 5, 9)
	if snd_rotor != null and not snd_rotor.playing:
		snd_rotor.play()
	if hud_layer != null:
		hud_layer.visible = true
	# 隐藏步行准星，用直升机自己的
	if player != null and player.get("crosshair") != null:
		player.crosshair.visible = false
	if player != null and player.has_method("set_hp_scale"):
		player.set_hp_scale(5.0)
	if main != null and main.has_method("on_heli_stolen"):
		main.on_heli_stolen(self)

func exit_heli() -> void:
	if not driving:
		return
	driving = false
	mg_trigger = false
	if hud_layer != null:
		hud_layer.visible = false
	if player != null:
		if player.get("crosshair") != null:
			player.crosshair.visible = true
		var side: Vector3 = global_transform.basis.x * 2.6
		player.global_position = global_position + side + Vector3(0.0, 0.6, 0.0)
		player.velocity = Vector3.ZERO
		player.visible = true
		player.set_physics_process(true)
		player.set_process_input(true)
		if player.has_method("on_heli_exit"):
			player.on_heli_exit()
		# 惯性：从还在飞的直升机上跳下来，人保留机速（限幅 26m/s，别被甩出地图）
		var hv := Vector3(velocity.x, 0.0, velocity.z)
		if hv.length() > 26.0:
			hv = hv.normalized() * 26.0
		player.velocity = Vector3(hv.x, 1.6, hv.z)
		if player.camera != null:
			player.camera.make_current()
	if cam != null:
		cam.current = false
	if snd_rotor != null:
		snd_rotor.stop()
	player = null

# ---------------------------------------------------------------- 输入
func _input(event: InputEvent) -> void:
	if not driving or dead or player == null:
		return
	var mm := event as InputEventMouseMotion
	if mm != null and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotation.y -= mm.relative.x * mouse_sens
		cam_pitch = clampf(cam_pitch - mm.relative.y * pitch_sens, PITCH_MIN, PITCH_MAX)
		return
	var k2 := event as InputEventKey
	if k2 != null and k2.pressed and not k2.echo:
		if k2.keycode == KEY_F:
			if input_lock > 0.0:
				return          # 上机那一下的 F 还没松开，别自己踢自己
			if global_position.y < 12.0:
				exit_heli()
			elif player != null:
				player.show_toast("太高了 · 降到 12m 以下再下机", Color(1.0, 0.7, 0.4))
			return
		if k2.keycode == KEY_ESCAPE:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed:
			mg_trigger = false
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			# 没捕获时点一下把鼠标抓回来；左键同时当作扳机
			if mb.pressed:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
				if mb.button_index == MOUSE_BUTTON_LEFT:
					mg_trigger = true
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			mg_trigger = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			_fire_missile()

# ---------------------------------------------------------------- 每帧
func _physics_process(delta: float) -> void:
	rotor_spin += delta * (26.0 if driving else 8.0)
	if rotor != null:
		rotor.rotation.y = rotor_spin
	if tail_rotor != null:
		tail_rotor.rotation.z = rotor_spin * 1.8
	beacon_t += delta * 6.0
	if beacon != null:
		beacon.light_energy = 0.8 + 0.8 * sin(beacon_t)

	if flash_t > 0.0:
		flash_t -= delta
		gun_light.light_energy = maxf(0.0, flash_t / 0.06) * 4.0
	else:
		gun_light.light_energy = 0.0

	if not driving or dead:
		return

	input_lock = maxf(0.0, input_lock - delta)
	mg_cd = maxf(0.0, mg_cd - delta)
	# 导弹回填：打光后每 MISSILE_REGEN 秒回一枚
	if missiles < MISSILE_N:
		regen_t += delta
		if regen_t >= MISSILE_REGEN:
			regen_t = 0.0
			missiles += 1
			if player != null and player.has_method("show_toast"):
				player.show_toast("导弹回填 · %d/%d" % [missiles, MISSILE_N], Color(1.0, 0.8, 0.45))
	else:
		regen_t = 0.0

	_move(delta)

	# 瞄准链路：先用上一帧相机吸附目标 → 自动跟瞄 → 相机 → 炮塔/HUD
	_update_target(delta)
	# 机枪不做任何自动跟瞄/吸附：准星指哪打哪，弹道完全由玩家鼠标决定
	_update_camera(delta)
	frame_aim = _aim_point()
	_update_turret(delta)

	if mg_trigger:
		_fire_mg()

	status_t -= delta
	if status_t <= 0.0:
		status_t = 0.12
		_update_status()
	_update_crosshair()
	_update_target_box()

	# 引擎音量随速度
	if snd_rotor != null:
		var spd := Vector2(velocity.x, velocity.z).length()
		snd_rotor.pitch_scale = 0.9 + clampf(spd / MAX_SPEED, 0.0, 1.0) * 0.35

func _move(delta: float) -> void:
	var fwd_in := 0.0
	if Input.is_physical_key_pressed(KEY_W):
		fwd_in += 1.0
	if Input.is_physical_key_pressed(KEY_S):
		fwd_in -= 1.0
	var side_in := 0.0
	if Input.is_physical_key_pressed(KEY_D):
		side_in += 1.0
	if Input.is_physical_key_pressed(KEY_A):
		side_in -= 1.0
	var up_in := 0.0
	if Input.is_physical_key_pressed(KEY_SPACE):
		up_in += 1.0
	if Input.is_physical_key_pressed(KEY_CTRL):
		up_in -= 1.0

	var fwd := Vector3(-sin(rotation.y), 0.0, -cos(rotation.y))
	var right := Vector3(cos(rotation.y), 0.0, -sin(rotation.y))
	var target := fwd * fwd_in * MAX_SPEED + right * side_in * SIDE_SPEED
	velocity.x = move_toward(velocity.x, target.x, 26.0 * delta)
	velocity.z = move_toward(velocity.z, target.z, 26.0 * delta)
	velocity.y = move_toward(velocity.y, up_in * LIFT_SPEED, 22.0 * delta)
	if up_in == 0.0:
		velocity.y = move_toward(velocity.y, 0.0, 6.0 * delta)
	move_and_slide()

	# 高度限制：地面 1.2m，最高 140m
	if global_position.y < 1.2:
		global_position.y = 1.2
		velocity.y = maxf(0.0, velocity.y)
	if global_position.y > 140.0:
		global_position.y = 140.0
		velocity.y = minf(0.0, velocity.y)

	# 姿态：前进前倾，横移侧倾；看地下压时机头跟着微微朝下
	var want_pitch := -fwd_in * 0.18 + cam_pitch * 0.45
	var want_roll := -side_in * 0.22
	body_root.rotation.x = lerpf(body_root.rotation.x, want_pitch, 1.0 - exp(-4.0 * delta))
	body_root.rotation.z = lerpf(body_root.rotation.z, want_roll, 1.0 - exp(-4.0 * delta))

# ---------------------------------------------------------------- 相机
## 平飞时是追尾机位；低头瞄准时机位滑到机头（炮手视角），
## 机身不再挡住准星，射线也基本从炮口出发 —— 所见即所得
func _update_camera(delta: float) -> void:
	if cam == null:
		return
	var b := global_transform.basis
	var k := smoothstep(0.16, 0.44, -cam_pitch)
	# 追尾机位不跟着俯仰旋转：低头时把机位抬高，机身就压到画面下缘之外
	var chase := b.z * CAM_CHASE.z + Vector3.UP * (CAM_CHASE.y + 1.4 * k)
	var gun := b.z * CAM_GUN.z + Vector3.UP * CAM_GUN.y
	var off := chase.lerp(gun, k)
	# 两个机位的直线插值会横穿机身内部，中间从机身上方拱过去
	off += Vector3.UP * (3.4 * sin(PI * k))
	var want := global_position + off
	want = _avoid_wall(want)
	var rate := lerpf(7.0, 16.0, k)
	cam.global_position = cam.global_position.lerp(want, 1.0 - exp(-rate * delta))
	var look: Vector3 = (-b.z).rotated(b.x, cam_pitch)
	if look.length() > 0.01:
		cam.look_at(cam.global_position + look, Vector3.UP)

## 相机别钻进楼里：从机身向机位打一条射线，被挡住就贴到墙前
func _avoid_wall(want: Vector3) -> Vector3:
	var from: Vector3 = global_position + Vector3.UP * 1.3
	var d := want - from
	var L := d.length()
	if L < 0.8:
		return want
	var space := get_world_3d().direct_space_state
	if space == null:
		return want
	var q := PhysicsRayQueryParameters3D.create(from, want)
	q.collision_mask = 3
	q.collide_with_areas = false
	q.exclude = [get_rid()]
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return want
	var hp2: Vector3 = hit["position"]
	return hp2 - d.normalized() * 0.45

# ---------------------------------------------------------------- 瞄准 / 吸附
## 准星射线：从相机沿屏幕中心打出去，返回所见即所得的瞄准信息
## {pos: 命中点, kind: 目标类型, node: 可跟踪单位, d: 距离}
func _aim_point() -> Dictionary:
	if cam == null:
		var fwd0 := -global_transform.basis.z
		return {"pos": global_position + fwd0 * AIM_RAY_MAX, "kind": "air", "node": null, "d": AIM_RAY_MAX}
	var origin: Vector3 = cam.global_position
	var dir := -cam.global_transform.basis.z
	if main != null and main.has_method("trace_shot"):
		var r: Dictionary = main.trace_shot(origin, dir)
		var d: float = origin.distance_to(r["pos"])
		var node: Node3D = null
		if str(r["kind"]) == "ped" and r.get("ped") != null:
			node = r["ped"].node
		elif str(r["kind"]) == "car" and r.get("veh") != null:
			node = r["veh"].node
		return {"pos": r["pos"], "kind": str(r["kind"]), "node": node, "d": d}
	return {"pos": origin + dir * AIM_RAY_MAX, "kind": "air", "node": null, "d": AIM_RAY_MAX}

## 目标在准星附近就打分的：返回 (score, px, thr)，score 极大表示不合格
## score 越小越优先：先看到准星的屏幕距离，再对远处目标略加惩罚；
## 大目标（车/重装兵）额外减分，避免和行人重叠时锁到针尖大的那个
func _score_of(pos: Vector3, radius: float, center: Vector2, cpos: Vector3, ppr: float, scl: float) -> Vector3:
	if cam.is_position_behind(pos):
		return Vector3(1.0e9, 0.0, 0.0)
	var d := cpos.distance_to(pos)
	if d < 3.0 or d > AIM_RAY_MAX:
		return Vector3(1.0e9, 0.0, 0.0)
	var sp := cam.unproject_position(pos)
	var px := sp.distance_to(center)
	# 目标越大 / 越近，在屏幕上占的像素越多，吸附框也跟着放大
	var rpx := clampf(atan(radius / d) * ppr, 6.0 * scl, 110.0 * scl)
	var thr := minf(ASSIST_PX * scl + rpx, ASSIST_MAX_PX * scl)
	if px > thr:
		return Vector3(1.0e9, px, thr)
	return Vector3(px + d * 0.06 - radius * 4.0, px, thr)

## 吸附：找出屏幕空间上最靠近准星的单位（行人 / 警察 / 车辆 / 重装兵）
func _update_target(delta: float) -> void:
	soft_node = null
	soft_kind = ""
	soft_px = 9999.0
	soft_thr = 1.0
	if cam == null or main == null or not assist_on:
		lock_t = maxf(0.0, lock_t - delta * 3.0)
		if lock_t <= 0.0:
			lock_node = null
			lock_kind = ""
		return
	var vp := cam.get_viewport()
	if vp == null:
		return
	var center := Vector2(vp.get_visible_rect().size) * 0.5
	var scl := maxf(0.55, center.y / 450.0)     # 900p 基准，其它分辨率同手感
	var cpos := cam.global_position
	var ppr := center.y / tan(deg_to_rad(cam.fov) * 0.5)
	var best := 1.0e9
	var bn: Node3D = null
	var bp := Vector3.ZERO
	var bk := ""
	var bpx := 0.0
	var bthr := 1.0

	# 行人
	var peds = main.get("pedestrians")
	if peds != null:
		for p in peds:
			if p == null or bool(p.dead):
				continue
			var n_raw = p.get("node")
			if n_raw == null or not is_instance_valid(n_raw):
				continue
			var n: Node3D = n_raw
			var pos: Vector3 = n.global_position + Vector3(0.0, 0.95, 0.0)
			var sc := _score_of(pos, 0.55, center, cpos, ppr, scl)
			if sc.x < best:
				best = sc.x
				bn = n
				bp = pos
				bk = "ped"
				bpx = sc.y
				bthr = sc.z

	# 警察（追击小队 + 局前站岗）与重装兵
	for src in [main.get("police"), main.get("station")]:
		if src == null or not is_instance_valid(src):
			continue
		var cops = src.get("cops")
		if cops == null:
			cops = src.get("idle_cops")
		if cops != null:
			for c in cops:
				if c == null or not bool(c.alive):
					continue
				var cn = c.get("body")
				if cn == null:
					cn = c.get("node")
				if cn == null or not is_instance_valid(cn):
					continue
				var cpos2: Vector3 = cn.global_position + Vector3(0.0, 1.0, 0.0)
				var sc2 := _score_of(cpos2, 0.55, center, cpos, ppr, scl)
				if sc2.x < best:
					best = sc2.x
					bn = cn
					bp = cpos2
					bk = "cop"
					bpx = sc2.y
					bthr = sc2.z
		var hv = src.get("heavy")
		if hv != null and is_instance_valid(hv) and not bool(hv.get("dead")):
			var hp2: Vector3 = hv.global_position + Vector3(0.0, 1.1, 0.0)
			var sc3 := _score_of(hp2, 0.95, center, cpos, ppr, scl)
			if sc3.x < best:
				best = sc3.x
				bn = hv as Node3D
				bp = hp2
				bk = "heavy"
				bpx = sc3.y
				bthr = sc3.z

	# 车辆（路边停车 / 车流 / 警车）
	var vehs = main.get("vehicles")
	if vehs != null:
		for v in vehs:
			if v == null or bool(v.wreck):
				continue
			# 先判存活再赋值：车辆被回收（交通事故 / 追兵撤离）后 main.vehicles
			# 里会残留已释放的实例，直接赋给类型化变量会每帧刷错误
			var vn_raw = v.get("node")
			if vn_raw == null or not is_instance_valid(vn_raw):
				continue
			var vn: Node3D = vn_raw
			var vpos: Vector3 = vn.global_position + Vector3(0.0, 0.85, 0.0)
			var sc4 := _score_of(vpos, 2.1, center, cpos, ppr, scl)
			if sc4.x < best:
				best = sc4.x
				bn = vn
				bp = vpos
				bk = "car"
				bpx = sc4.y
				bthr = sc4.z

	if bn != null and _blocked(cpos, bp):
		bn = null       # 隔着楼的就别锁了，不然子弹会打在墙上

	if bn != null:
		soft_node = bn
		soft_pos = bp
		soft_kind = bk
		soft_px = bpx
		soft_thr = bthr
		lock_node = bn
		lock_pos = bp
		lock_kind = bk
		lock_t = minf(lock_t + delta, LOCK_TIME + 1.0)
	else:
		lock_t = maxf(0.0, lock_t - delta * 3.0)
		if lock_t <= 0.0:
			lock_node = null
			lock_kind = ""

## 目标到相机之间有没有被墙挡住（只查物理世界，行人/场景道具不算遮挡）
func _blocked(from: Vector3, to: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	if space == null:
		return false
	var L := from.distance_to(to)
	if L < 4.0:
		return false
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collision_mask = 3
	q.collide_with_areas = false
	var ex: Array = [get_rid()]
	if player != null:
		ex.append(player.get_rid())
	q.exclude = ex
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return false
	return from.distance_to(hit["position"]) < L - 1.5

func _soft_radius() -> float:
	match soft_kind:
		"car":
			return 2.1
		"heavy":
			return 0.95
	return 0.55

## 炮塔跟着瞄准方向转（视觉上枪口指向目标，弹道也从那里出发）
func _update_turret(delta: float) -> void:
	if gun_mount == null:
		return
	var tp := Vector3(frame_aim.get("pos", global_position - global_transform.basis.z * 50.0))
	var lb: Vector3 = body_root.to_local(tp)
	var flat := sqrt(lb.x * lb.x + lb.z * lb.z)
	if flat < 0.4:
		return
	var yaw := clampf(atan2(-lb.x, -lb.z), -0.75, 0.75)
	var el := clampf(atan2(lb.y, flat), -0.95, 0.35)
	var k := 1.0 - exp(-14.0 * delta)
	gun_mount.rotation.y = lerp_angle(gun_mount.rotation.y, yaw, k)
	gun_mount.rotation.x = lerpf(gun_mount.rotation.x, el, k)

# ---------------------------------------------------------------- 开火
func _fire_mg() -> void:
	if mg_cd > 0.0 or dead:
		return
	mg_cd = MG_CD
	flash_t = 0.06
	if snd_gun != null:
		snd_gun.pitch_scale = randf_range(0.95, 1.06)
		snd_gun.play()
	var origin: Vector3 = muzzle.global_position
	var aim: Dictionary = frame_aim if not frame_aim.is_empty() else _aim_point()
	var d := float(aim.get("d", AIM_RAY_MAX))
	# 机枪不锁定：弹道就是准星射线方向，只带一点点自然散布
	var dir: Vector3 = (Vector3(aim["pos"]) - origin).normalized()
	var spread: float = 0.0028 + 0.0042 * clampf(d / AIM_RAY_MAX, 0.0, 1.0)
	dir = (dir + Vector3(randf_range(-spread, spread), randf_range(-spread, spread), randf_range(-spread, spread))).normalized()
	if main != null and main.has_method("heli_mg_shot"):
		main.heli_mg_shot(origin, dir, MG_DMG)

func _fire_missile() -> void:
	if dead:
		return
	if missiles <= 0:
		if player != null and player.has_method("show_toast"):
			player.show_toast("导弹打光了 · 等待回填", Color(1.0, 0.6, 0.45))
		return
	missiles -= 1
	regen_t = 0.0
	var pod: Node3D = null
	if not hardpoints.is_empty():
		pod = hardpoints[missiles % hardpoints.size()]
	var origin: Vector3 = pod.global_position if pod != null and is_instance_valid(pod) else muzzle.global_position
	origin -= global_transform.basis.y * 0.15
	var locked := assist_on and soft_node != null and is_instance_valid(soft_node)
	if locked:
		var tp: Vector3 = soft_pos
		var dir := (tp - origin).normalized()
		if main != null and main.has_method("spawn_rocket"):
			main.spawn_rocket(origin, dir, MISSILE_DMG, soft_node)
		if player != null and player.has_method("show_toast"):
			player.show_toast("导弹锁定发射 · 剩余 %d 发" % missiles, Color(1.0, 0.5, 0.35))
	else:
		var aim: Dictionary = frame_aim if not frame_aim.is_empty() else _aim_point()
		var dir := (Vector3(aim["pos"]) - origin).normalized()
		if main != null and main.has_method("spawn_rocket"):
			main.spawn_rocket(origin, dir, MISSILE_DMG)
		if player != null and player.has_method("show_toast"):
			player.show_toast("导弹发射（未锁定） · 剩余 %d 发" % missiles, Color(1.0, 0.72, 0.4))

# ---------------------------------------------------------------- 受击
func take_hit(dmg: float) -> void:
	if dead:
		return
	hp -= dmg
	if hp <= 0.0:
		hp = 0.0
		dead = true
		_crash()

func _crash() -> void:
	if player != null:
		player.show_toast("直升机被击落！", Color(1.0, 0.35, 0.3))
		exit_heli()
	# 立刻把停机坪上的字段清掉：本节点还要再坠落 2 秒才 queue_free，
	# 这 2 秒里 station.heli 仍指向"活着但已被击毁"的实例；等它真被释放后，
	# 外部按 Node 类型读 station.heli 会抛 previously freed instance（剧情 M04 每帧都读）
	if owner_station != null and is_instance_valid(owner_station) \
			and owner_station.has_method("on_heli_destroyed"):
		owner_station.call("on_heli_destroyed", self)
	var tw := create_tween()
	tw.tween_property(self, "global_position:y", global_position.y - 2.0, 2.0)
	tw.tween_callback(queue_free)
