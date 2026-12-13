extends CharacterBody3D
## 游艇：只在环城河上跑，速度比汽车快（36 m/s ≈ 130 km/h）
## W 加速 / S 减速倒船 / A D 转舵 / H 鸣笛 / F 下船（人在水里会自动游泳）

const MAX_SPEED := 36.0
const MAX_REVERSE := 9.0
const ACCEL := 9.0
const BRAKE := 16.0
const DRAG := 2.0
const TURN_RATE := 0.85

const INNER := 176.0
const OUTER := 282.0
const WATER_Y := -1.6

const ENGINE_STREAM := preload("res://audio/engine_loop.wav")
const HORN_STREAM := preload("res://audio/horn.wav")

var driving := false
var speed := 0.0
var player: Node = null
var cam: Camera3D
var main_node: Node
var body_root: Node3D
var engine_player: AudioStreamPlayer
var horn_player: AudioStreamPlayer
var crash_cool := 0.0
var input_lock := 0.0     # 刚上船的 0.35 秒内忽略 F，否则同一个事件会立刻把自己踢下船
var bob_t := 0.0
var wake: Array = []
var wake_dist := 0.0
var _wake_mesh: CylinderMesh = null
var _wake_mat: StandardMaterial3D = null

func _ready() -> void:
	main_node = get_parent()
	collision_mask = 1
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(3.2, 1.5, 8.4)
	cs.shape = box
	cs.position = Vector3(0.0, 0.55, 0.0)
	add_child(cs)

	body_root = Node3D.new()
	add_child(body_root)
	_build()

	cam = Camera3D.new()
	cam.fov = 68.0
	cam.near = 0.1
	cam.far = 3000.0
	cam.current = false
	get_parent().add_child(cam)
	cam.global_position = global_position + Vector3(0.0, 6.2, 15.5)

	engine_player = AudioStreamPlayer.new()
	engine_player.stream = ENGINE_STREAM
	engine_player.volume_db = -12.0
	engine_player.pitch_scale = 0.62
	add_child(engine_player)
	if ENGINE_STREAM is AudioStreamWAV:
		var wav := ENGINE_STREAM as AudioStreamWAV
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = int(wav.data.size() / 2.0)

	horn_player = AudioStreamPlayer.new()
	horn_player.stream = HORN_STREAM
	horn_player.volume_db = -5.0
	horn_player.pitch_scale = 0.7
	add_child(horn_player)

# ---------------------------------------------------------------- 外观
func _part(pos: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	body_root.add_child(mi)
	return mi

func _mat(c: Color, rough := 0.6, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

func _build() -> void:
	var white := _mat(Color(0.92, 0.93, 0.94), 0.35)
	var navy := _mat(Color(0.09, 0.18, 0.34), 0.4)
	var glass := _mat(Color(0.08, 0.14, 0.2), 0.08, 0.5)
	var wood := _mat(Color(0.55, 0.4, 0.25), 0.8)
	var steel := _mat(Color(0.75, 0.77, 0.8), 0.35, 0.6)

	# 船体（下窄上宽，前尖后平）
	_part(Vector3(0, 0.05, 0.4), Vector3(3.2, 1.0, 7.2), white)
	_part(Vector3(0, 0.02, -3.9), Vector3(2.6, 0.9, 1.6), white)
	_part(Vector3(0, 0.02, -4.5), Vector3(1.5, 0.8, 0.9), white)
	# 吃水线 / 蓝色腰线
	_part(Vector3(0, 0.42, 0.2), Vector3(3.26, 0.16, 8.1), navy)
	# 甲板
	_part(Vector3(0, 0.58, 0.3), Vector3(2.92, 0.1, 7.4), wood)
	# 舷墙
	for sx in [-1.0, 1.0]:
		_part(Vector3(sx * 1.52, 0.82, 0.3), Vector3(0.12, 0.5, 7.2), white)
	_part(Vector3(0, 0.82, 3.86), Vector3(3.1, 0.5, 0.12), white)

	# 驾驶舱
	_part(Vector3(0, 1.16, 0.9), Vector3(2.3, 1.05, 3.0), white)
	_part(Vector3(0, 1.16, -0.62), Vector3(2.1, 0.78, 0.12), glass)
	for sx2 in [-1.0, 1.0]:
		_part(Vector3(sx2 * 1.16, 1.16, 1.0), Vector3(0.08, 0.7, 2.4), glass)
	# 舱顶 + 遮阳板
	_part(Vector3(0, 1.74, 0.9), Vector3(2.5, 0.1, 3.2), white)
	_part(Vector3(0, 1.86, 2.55), Vector3(2.3, 0.08, 0.9), white)
	# 雷达拱
	for sx3 in [-1.0, 1.0]:
		_part(Vector3(sx3 * 0.8, 2.02, 2.2), Vector3(0.1, 0.5, 0.1), steel)
	_part(Vector3(0, 2.28, 2.2), Vector3(1.7, 0.08, 0.12), steel)
	_part(Vector3(0, 2.4, 2.2), Vector3(0.5, 0.12, 0.16), white)
	# 船尾座椅 + 旗杆
	_part(Vector3(0, 0.85, 2.4), Vector3(2.2, 0.32, 1.2), _mat(Color(0.8, 0.78, 0.72), 0.8))
	_part(Vector3(0.9, 1.6, 3.6), Vector3(0.05, 1.6, 0.05), steel)
	_part(Vector3(1.15, 2.2, 3.6), Vector3(0.45, 0.3, 0.04), _mat(Color(0.75, 0.16, 0.14), 0.7))
	# 船头栏杆
	for sx4 in [-1.0, 1.0]:
		_part(Vector3(sx4 * 1.35, 1.05, -3.2), Vector3(0.06, 0.5, 2.2), steel)
	_part(Vector3(0, 1.05, -4.3), Vector3(2.7, 0.06, 0.06), steel)

# ---------------------------------------------------------------- 载具接口（与 Car 一致）
func enter(p: Node) -> void:
	driving = true
	player = p
	speed = 0.0
	input_lock = 0.35
	cam.current = true

func leave() -> void:
	driving = false
	player = null

## 下船点：回到最近一侧的岸上（船在河中央时也不会把玩家丢进水里）
func exit_pos() -> Vector3:
	var x := global_position.x
	var z := global_position.z
	var mid := (INNER + OUTER) * 0.5
	if absf(x) >= absf(z):
		var sx := signf(x)
		var bank := INNER - 1.4 if absf(x) < mid else OUTER + 1.4
		return Vector3(sx * bank, 0.25, z)
	var sz := signf(z)
	var bankz := INNER - 1.4 if absf(z) < mid else OUTER + 1.4
	return Vector3(x, 0.25, sz * bankz)

func _input(event: InputEvent) -> void:
	if not driving:
		return
	var k := event as InputEventKey
	if k != null and k.pressed and not k.echo:
		if k.keycode == KEY_F and player != null and input_lock <= 0.0:
			player.exit_from_car(self)
		elif k.keycode == KEY_H and horn_player != null:
			horn_player.play()
		elif k.keycode == KEY_ESCAPE:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

# ---------------------------------------------------------------- 航行
func _physics_process(delta: float) -> void:
	crash_cool = maxf(0.0, crash_cool - delta)
	var throttle := 0.0
	var steer := 0.0
	if driving:
		if Input.is_physical_key_pressed(KEY_W):
			throttle = 1.0
		elif Input.is_physical_key_pressed(KEY_S):
			throttle = -1.0
		if Input.is_physical_key_pressed(KEY_A):
			steer -= 1.0
		if Input.is_physical_key_pressed(KEY_D):
			steer += 1.0

	if throttle > 0.0:
		speed = move_toward(speed, MAX_SPEED, ACCEL * delta)
	elif throttle < 0.0:
		speed = move_toward(speed, -MAX_REVERSE, BRAKE * delta)
	else:
		speed = move_toward(speed, 0.0, DRAG * delta)

	# 船转向比车慢，速度越低越转不动
	if absf(speed) > 0.4 and absf(steer) > 0.01:
		var grip := clampf(absf(speed) / 14.0, 0.25, 1.0)
		rotation.y -= steer * TURN_RATE * grip * delta * signf(speed)

	var fwd := -global_transform.basis.z
	velocity.x = fwd.x * speed
	velocity.z = fwd.z * speed
	velocity.y = 0.0
	move_and_slide()
	_update_wake(delta)

	# 河道约束：撞到岸就停（河岸是直墙，船体不出水面）
	var m := maxf(absf(position.x), absf(position.z))
	var lim_out := OUTER - 3.4
	var lim_in := INNER + 3.4
	if absf(position.x) >= absf(position.z):
		var sx := signf(position.x)
		if m > lim_out:
			position.x = sx * lim_out
			speed = move_toward(speed, 0.0, 26.0 * delta)
		elif m < lim_in:
			position.x = sx * lim_in
			speed = move_toward(speed, 0.0, 26.0 * delta)
	else:
		var sz := signf(position.z)
		if m > lim_out:
			position.z = sz * lim_out
			speed = move_toward(speed, 0.0, 26.0 * delta)
		elif m < lim_in:
			position.z = sz * lim_in
			speed = move_toward(speed, 0.0, 26.0 * delta)

	# 浮在河面上（轻微起伏）
	bob_t += delta
	var target_y := WATER_Y + 0.18 + sin(bob_t * 1.6) * 0.05
	global_position.y = lerpf(global_position.y, target_y, minf(1.0, 6.0 * delta))

	# 撞到桥墩 / 障碍：掉速 + 金属声
	if get_slide_collision_count() > 0 and absf(speed) > 3.0:
		if crash_cool <= 0.0 and main_node != null and main_node.has_method("play_crash_at"):
			main_node.play_crash_at("heavy", global_position, -10.0, randf_range(0.85, 1.0))
			crash_cool = 0.6
		speed *= 0.35

func _process(delta: float) -> void:
	if input_lock > 0.0:
		input_lock = maxf(0.0, input_lock - delta)
	if not driving:
		if engine_player != null and engine_player.playing:
			engine_player.stop()
		return
	if cam == null:
		return
	if engine_player != null:
		if not engine_player.playing:
			engine_player.play()
		var ratio := clampf(absf(speed) / MAX_SPEED, 0.0, 1.0)
		engine_player.pitch_scale = 0.62 + ratio * 1.0
		engine_player.volume_db = -12.0 + ratio * 4.0
	# 相机再往后、往上拉一点，否则船尾会挡住半个屏幕
	var target := global_position + global_transform.basis.z * 15.5 + Vector3(0.0, 6.2, 0.0)
	cam.global_position = cam.global_position.lerp(target, 1.0 - exp(-5.0 * delta))
	cam.look_at(global_position + Vector3(0.0, 1.2, 0.0), Vector3.UP)

# ---------------------------------------------------------------- 尾迹（船行水面拉出的白浪）
func _update_wake(delta: float) -> void:
	# 按行驶距离投放泡沫（速度越快越密，但间距恒定，不会糊成一片）
	if absf(speed) > 4.0:
		wake_dist += absf(speed) * delta
		if wake_dist >= 2.0:
			wake_dist = 0.0
			_spawn_wake()
	var i := wake.size() - 1
	while i >= 0:
		var w: Dictionary = wake[i]
		w["life"] = float(w["life"]) + delta
		var t: float = float(w["life"]) / 2.2
		if t >= 1.0:
			var nd = w["node"]
			if nd != null and is_instance_valid(nd):
				nd.queue_free()
			wake.remove_at(i)
		else:
			var sc := 0.72 + t * 1.5
			var nd2 = w["node"]
			if nd2 != null and is_instance_valid(nd2):
				nd2.scale = Vector3(sc, 1.0, sc * 2.36)
				nd2.transparency = clampf(0.12 + pow(t, 0.75) * 0.88, 0.0, 1.0)
		i -= 1
	# 兜底上限：极端情况下不无限堆积
	while wake.size() > 130:
		var old_n = wake[0]["node"]
		if old_n != null and is_instance_valid(old_n):
			old_n.queue_free()
		wake.remove_at(0)

func _spawn_wake() -> void:
	if _wake_mesh == null:
		_wake_mesh = CylinderMesh.new()
		_wake_mesh.top_radius = 0.62
		_wake_mesh.bottom_radius = 0.62
		_wake_mesh.height = 0.02
		_wake_mesh.radial_segments = 9
	if _wake_mat == null:
		_wake_mat = StandardMaterial3D.new()
		_wake_mat.albedo_color = Color(0.88, 0.95, 1.0, 0.34)
		_wake_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_wake_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_wake_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var host: Node = get_parent()
	if host == null:
		return
	# 左右双尾迹，模拟双螺旋桨
	for side_sign in [-1.0, 1.0]:
		var mi := MeshInstance3D.new()
		mi.mesh = _wake_mesh
		mi.material_override = _wake_mat
		var back: Vector3 = global_transform.basis.z * 3.6
		var side: Vector3 = global_transform.basis.x * (side_sign * 0.72 + randf_range(-0.1, 0.1))
		mi.position = Vector3(global_position.x + back.x + side.x, WATER_Y + 0.04,
			global_position.z + back.z + side.z)
		mi.rotation.y = rotation.y
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.scale = Vector3(0.72, 1.0, 1.7)
		mi.transparency = 0.12
		host.add_child(mi)
		wake.append({"node": mi, "life": 0.0})
