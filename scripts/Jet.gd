extends CharacterBody3D
## 可驾驶固定翼飞机（GTA5 式 arcade 飞行模型）
## 机型：游隼 F-1 轻型战斗机 / 夜枭 F-2 隐身战斗机 / 海影 F-3 舰载战斗机 / 蓝天航空宽体客机
##
## 键位：W/S 油门 · A/D 方向舵（地面=前轮转向）
##   地面：速度达到抬轮速度后按住 ↑ = 起飞
##   空中：↑ 或 小键盘8 = 往上飞（抬头爬升） · ↓ 或 小键盘5 = 往下飞（低头俯冲）
##         ←→ 或 小键盘4/6 = 横滚
## Shift 加力(战机) · G 起落架 · 左键 机炮(WYSIWYG) · 右键 锁定导弹 · F 落地停稳后下机
## （GTA5 飞机不吃鼠标：机内鼠标只用于点准星射击，姿态完全由键盘控制）

const MAX_HP := 420.0

## 全部机型飞行速度统一 ×0.6（2026-11-13：所有飞机的飞行速度降低 40%）。
## 极速 / 加力极速 / 抬轮 / 失速同比缩放，保持 stall < vr < speed_max 的裕度关系
## （否则客机会出现"抬轮速度高于极速"、永远飞不起来的死锁）。
## 一键回退：把 0.6 改回 1.0
const JET_SPEED_SCALE := 0.6

var main: Node
var player: Node
var driving := false
var dead := false

var kind := "fighter_light"
var vehicle_label := "战斗机"
var enter_hud_text := ""
var hp := MAX_HP

# ---- 机型参数（setup 时按 kind 填充）----
var size := Vector3(3.2, 2.0, 14.0)     # 碰撞盒 宽/高/长
var speed_max := 130.0                  # 极速 m/s
var speed_burn := 152.0                 # 加力极速
var vr := 72.0                          # 抬轮速度
var stall := 46.0                       # 失速速度
var thrust := 8.5                       # 推力加速度 m/s²
var drag := 0.052                       # 线性阻力系数
var pitch_rate_max := 1.15
var roll_rate_max := 2.2
var ground_turn := 1.5
var has_gun := true
var missiles_max := 2
var enter_range := 6.0          # 玩家按 F 上机的判定半径（大飞机更大）
var cam_dist := 16.0
var cam_h := 5.0

# ---- 状态 ----
var speed := 0.0
var throttle := 0.0
var airborne := false
var gear_down := true
var missiles := 0
var mg_cd := 0.0
var mg_trigger := false
var input_lock := 0.0
var crash_cool := 0.0

# 输入缓存
var pitch_in := 0.0
var roll_in := 0.0
var pitch_hold := 0.0    # 方向键按住状态（从 _input 事件流维护，+1 上飞抬头 / -1 下飞低头）
var roll_hold := 0.0
var takeoff_grace := 0.0  # 刚离地时的保护窗口：避免"离地即被判着陆"反复抖动
var takeoff_hint_cd := 0.0  # "前方被挡"起飞提示的冷却，防刷屏

# 锁定（战斗机）
var lock_node: Node3D = null
var lock_pos := Vector3.ZERO
var lock_kind := ""
var lock_t := 0.0

# 特效 / 音频
var rotor_parts: Array[Node3D] = []     # 需要自旋的部件（尾桨 / 风扇）
var burner_mat: StandardMaterial3D      # 加力尾焰
var burner_mesh: MeshInstance3D
var snd_engine: AudioStreamPlayer3D
var gear_nodes: Array[Node3D] = []      # 起落架节点（收放 visible）

# HUD
var hud_layer: CanvasLayer
var status_label: Label
var warn_label: Label
var hc_root: Control
var hc_core: Array[ColorRect] = []
var lock_label: Label
var status_t := 0.0

var cam: Camera3D

# ---------------------------------------------------------------- 音效
const S_ENGINE := preload("res://audio/engine_loop.wav")
const S_GUN := preload("res://audio/gun_minigun.wav")

func _ready() -> void:
	cam = Camera3D.new()
	cam.fov = 74.0
	cam.near = 0.1
	cam.far = 3200.0
	cam.current = false
	get_parent().add_child(cam)

	snd_engine = AudioStreamPlayer3D.new()
	snd_engine.stream = S_ENGINE
	snd_engine.volume_db = -12.0
	snd_engine.max_distance = 260.0
	snd_engine.unit_size = 30.0
	add_child(snd_engine)

# ---------------------------------------------------------------- 机型定义
func setup(m: Node, k: String) -> void:
	main = m
	kind = k
	match k:
		"fighter_light":
			vehicle_label = "战斗机 · 游隼 F-1"
			size = Vector3(3.1, 1.7, 14.0)
			speed_max = 130.0; speed_burn = 152.0
			vr = 72.0; stall = 46.0
			thrust = 8.5; drag = 0.052
			pitch_rate_max = 1.2; roll_rate_max = 2.3
			has_gun = true; missiles_max = 2
			hp = 420.0
			cam_dist = 16.0; cam_h = 5.0
		"fighter_stealth":
			vehicle_label = "战斗机 · 夜枭 F-2（隐身）"
			size = Vector3(3.6, 1.9, 19.0)
			speed_max = 152.0; speed_burn = 178.0
			vr = 78.0; stall = 50.0
			thrust = 10.8; drag = 0.046
			pitch_rate_max = 1.15; roll_rate_max = 2.0
			has_gun = true; missiles_max = 4
			hp = 520.0
			cam_dist = 20.0; cam_h = 5.6
		"fighter_navy":
			vehicle_label = "战斗机 · 海影 F-3（舰载）"
			size = Vector3(3.3, 1.8, 16.0)
			speed_max = 126.0; speed_burn = 146.0
			vr = 74.0; stall = 48.0
			thrust = 9.2; drag = 0.055
			pitch_rate_max = 1.25; roll_rate_max = 2.5
			has_gun = true; missiles_max = 2
			hp = 460.0
			cam_dist = 17.5; cam_h = 5.2
		"airliner":
			vehicle_label = "客机 · 蓝天航空 787"
			size = Vector3(5.6, 4.4, 38.0)
			speed_max = 96.0; speed_burn = 96.0
			vr = 86.0; stall = 58.0
			thrust = 4.3; drag = 0.042
			pitch_rate_max = 0.5; roll_rate_max = 0.9
			has_gun = false; missiles_max = 0
			hp = 900.0
			cam_dist = 30.0; cam_h = 9.5
	# 速度整体档位：所有机型统一 ×0.6（见 JET_SPEED_SCALE 注释）
	speed_max *= JET_SPEED_SCALE
	speed_burn *= JET_SPEED_SCALE
	vr *= JET_SPEED_SCALE
	stall *= JET_SPEED_SCALE
	# 碰撞盒（中心在机身半高，底面贴地）
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	cs.shape = box
	cs.position = Vector3(0.0, size.y * 0.5, 0.0)
	add_child(cs)
	missiles = missiles_max
	enter_hud_text = "%s · W/S 油门 · A/D 方向舵 · 速度够后按 ↑ 起飞 · 空中 ↑ 上飞 ↓ 下飞 ←→ 横滚" % vehicle_label \
		+ (" · Shift 加力 · G 起落架 · 左键机炮 · 右键导弹" if has_gun else " · G 起落架") \
		+ " · F 落地后下机"
	_build_model()
	_build_hud()

func can_enter() -> bool:
	return not driving and not dead

# ---------------------------------------------------------------- 上下机
func enter(p: Node) -> void:
	driving = true
	player = p
	speed = 0.0
	throttle = 0.0
	airborne = false
	gear_down = true
	input_lock = 0.4
	mg_trigger = false
	lock_t = 0.0
	pitch_in = 0.0
	roll_in = 0.0
	pitch_hold = 0.0
	roll_hold = 0.0
	takeoff_grace = 0.0
	_set_gear(true)
	cam.current = true
	cam.fov = 74.0
	if snd_engine != null and not snd_engine.playing:
		snd_engine.play()
	if hud_layer != null:
		hud_layer.visible = true
	if player != null:
		if player.get("crosshair") != null:
			player.crosshair.visible = false
	# 直升机楼顶起飞的同款联动：警局不追飞机，但军用飞机起飞算偷军用资产
	if main != null and main.has_method("on_heli_stolen") and kind != "airliner":
		main.on_heli_stolen(self)

func leave() -> void:
	driving = false
	mg_trigger = false
	pitch_in = 0.0
	roll_in = 0.0
	pitch_hold = 0.0
	roll_hold = 0.0
	if hud_layer != null:
		hud_layer.visible = false
	if player != null and player.get("crosshair") != null:
		player.crosshair.visible = true
	if snd_engine != null:
		snd_engine.stop()
	player = null

## 下机落脚点：机身左侧翼尖外
func exit_pos() -> Vector3:
	var side := global_transform.basis.x * (size.x * 0.5 + 1.6)
	return global_position + side + Vector3(0.0, 0.6, 0.0)

# ---------------------------------------------------------------- 输入
func _input(event: InputEvent) -> void:
	if not driving or dead or player == null:
		return
	var map_open := false
	if player != null and is_instance_valid(player):
		map_open = bool(player.get("map_open"))
	if map_open:
		return
	# 姿态由方向键/小键盘持续控制（见 _physics_process），鼠标只管机炮/导弹
	var k := event as InputEventKey
	if k != null and not k.echo:
		# 方向键 / 小键盘：按下置向、松开回中（从事件流维护，绕开 Input 状态表
		# 对特殊键注入不可靠的问题，真实键盘同样走这里）
		# ↑=往上飞（抬头爬升） · ↓=往下飞（低头俯冲）——2026-11-13 按需求对调
		match k.keycode:
			KEY_UP, KEY_KP_8:
				pitch_hold = 1.0 if k.pressed else 0.0
			KEY_DOWN, KEY_KP_5:
				pitch_hold = -1.0 if k.pressed else 0.0
			KEY_LEFT, KEY_KP_4:
				roll_hold = 1.0 if k.pressed else 0.0
			KEY_RIGHT, KEY_KP_6:
				roll_hold = -1.0 if k.pressed else 0.0
	if k != null and k.pressed and not k.echo:
		if k.keycode == KEY_F:
			# 刚上机的 0.4 秒内忽略 F：同一个按键事件不能上机后立刻把自己踢下机
			if input_lock > 0.0:
				return
			if not airborne and speed < 3.0:
				player.exit_from_car(self)
			elif player.has_method("show_toast"):
				player.show_toast("先着陆停稳再下机（当前速度 %d m/s）" % int(speed),
					Color(1.0, 0.72, 0.4))
			return
		if k.keycode == KEY_G:
			if airborne and speed > stall + 8.0:
				_set_gear(not gear_down)
				if player.has_method("show_toast"):
					player.show_toast("起落架 %s" % ("放下" if gear_down else "收起"),
						Color(0.75, 0.9, 1.0))
			elif airborne and player.has_method("show_toast"):
				player.show_toast("速度太低，先减速再放起落架", Color(1.0, 0.72, 0.4))
			return
		if k.keycode == KEY_ESCAPE:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if input_lock > 0.0:
			return
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			if mb.pressed:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
				if mb.button_index == MOUSE_BUTTON_LEFT and has_gun:
					mg_trigger = true
			return
		if mb.button_index == MOUSE_BUTTON_LEFT and has_gun:
			mg_trigger = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed and has_gun:
			_fire_missile()

# ---------------------------------------------------------------- 飞行模型
func _physics_process(delta: float) -> void:
	if input_lock > 0.0:
		input_lock = maxf(0.0, input_lock - delta)
	# 螺旋桨 / 风扇装饰件自旋
	for n in rotor_parts:
		if n != null and is_instance_valid(n):
			n.rotation.x += delta * (40.0 if driving else 2.0)
	# 加力尾焰
	if burner_mat != null:
		var burn := (Input.is_key_pressed(KEY_SHIFT) and driving and throttle > 0.2
			and kind != "airliner" and not dead)
		burner_mat.emission_energy_multiplier = lerpf(
			burner_mat.emission_energy_multiplier, 3.2 if burn else 0.9, 5.0 * delta)
	if burner_mesh != null:
		burner_mesh.visible = driving and throttle > 0.15 and not dead

	if not driving:
		# 停放状态：留在停机坪
		return

	mg_cd = maxf(0.0, mg_cd - delta)
	crash_cool = maxf(0.0, crash_cool - delta)
	takeoff_hint_cd = maxf(0.0, takeoff_hint_cd - delta)

	# 被打爆：失控坠落
	if dead:
		velocity.y -= 9.5 * delta
		velocity = velocity.lerp(Vector3(velocity.x * 0.995, velocity.y, velocity.z * 0.995), 0.02)
		rotate_object_local(Vector3(1, 0, 0), -0.5 * delta)
		move_and_slide()
		if is_on_floor() and crash_cool <= 0.0:
			if main != null and main.has_method("boom_at"):
				main.boom_at(global_position, 5.0, 1.0)
			_player_bail_out()
			# 摘除全部引用再释放，否则 nearest_car_hint / 车流网格会摸到悬空节点
			if main != null and main.has_method("deregister_vehicle"):
				main.deregister_vehicle(self)
			queue_free()
		return

	takeoff_grace = maxf(0.0, takeoff_grace - delta)

	# ---- 姿态摇杆：方向键 / 小键盘（↑上飞抬头 ↓下飞低头 ←→横滚）----
	var p_target := pitch_hold
	var r_target := roll_hold
	# 摇杆平滑：压杆 ~0.3s 到满舵，松手自动回中（模拟摇杆弹簧）
	pitch_in = move_toward(pitch_in, p_target, 3.4 * delta)
	roll_in = move_toward(roll_in, r_target, 4.2 * delta)

	# ---- 油门 ----
	var burn := Input.is_key_pressed(KEY_SHIFT) and kind != "airliner"
	var t_max := speed_burn if burn else speed_max
	if Input.is_key_pressed(KEY_W):
		throttle = minf(1.0, throttle + delta * 0.55)
	elif Input.is_key_pressed(KEY_S) and not airborne:
		throttle = maxf(0.0, throttle - delta * 0.9)   # 地面 S 刹车
	# 空中 S 快收油
	elif Input.is_key_pressed(KEY_S):
		throttle = maxf(0.0, throttle - delta * 0.35)
	elif airborne:
		# GTA5 手感：空中松开 W 会缓慢收油，速度自然衰减（要巡航就按住 W）
		throttle = maxf(0.0, throttle - delta * 0.09)

	var fwd := -global_transform.basis.z
	if not airborne:
		# ---------------- 地面滑跑 ----------------
		fwd.y = 0.0
		fwd = fwd.normalized()
		var accel := thrust * throttle - drag * speed
		if Input.is_key_pressed(KEY_S):
			accel -= 6.5   # 刹车
		# 地面滑跑同样限到极速档：防止按住 W 不抬轮越滚越快，
		# 离地瞬间被空中 clamp 硬切速度出现"顿一顿"
		speed = clampf(speed + accel * delta, 0.0, t_max)
		# 前轮转向：低速灵敏，高速变钝
		var steer := 0.0
		if Input.is_key_pressed(KEY_A):
			steer += 1.0
		if Input.is_key_pressed(KEY_D):
			steer -= 1.0
		rotation.y += steer * ground_turn * clampf(1.0 - speed / (speed_max * 0.85), 0.25, 1.0) * delta * clampf(speed / 6.0, 0.0, 1.0)
		velocity = fwd * speed
		velocity.y = -0.6
		var pre := global_position
		move_and_slide()
		# 地面模式不许"瞬移"上高差：撞上楼/围栏就顶停
		var gy := _ground_y()
		if gy > global_position.y + 2.5:
			speed = 0.0
			velocity = Vector3.ZERO
			global_position.y = maxf(global_position.y, gy - 0.0) if false else global_position.y
		else:
			global_position.y = gy
		# 顶住障碍的位移校正（修"顶墙不动但速度照涨"）：速度标量原本照常积分，
		# 被 move_and_slide 挡住后照样涨——一松墙就弹射、推墙还能攒够抬轮速度。
		# 用实际水平位移反推：位移速度不足指令速度六成视为被挡，速度校正为实际值
		var moved := global_position - pre
		moved.y = 0.0
		var actual := moved.length() / maxf(delta, 0.0001)
		if actual < speed * 0.6:
			speed = actual
		# 起飞：速度达到抬轮速度（vr）后，按住 ↑（上键）抬轮离地。
		# 顶在障碍上（is_on_wall）不许起飞：停机坪机头朝航站楼停放（21m 就顶到），
		# "推墙攒速度 → 一离地就贴墙"会被空中撞建筑判坠毁
		if speed >= vr and Input.is_key_pressed(KEY_UP):
			if is_on_wall():
				if player != null and player.has_method("show_toast") and takeoff_hint_cd <= 0.0:
					takeoff_hint_cd = 2.5
					player.show_toast("前方被挡 · A/D 转向滑到跑道再起飞", Color(1.0, 0.75, 0.4))
			else:
				airborne = true
				takeoff_grace = 0.9                       # 0.9s 内不做触地判定
				velocity.y = maxf(velocity.y, 3.2)        # 抬轮瞬间离地
				if player != null and player.has_method("show_toast"):
					player.show_toast("离地 · 收起落架（G）", Color(0.65, 1.0, 0.7))
	else:
		# ---------------- 空中 ----------------
		var accel := thrust * throttle * (1.42 if burn else 1.0) - drag * speed
		# 爬升掉速 / 俯冲增速（重力沿机身分量）
		accel -= fwd.y * 7.5
		# 收起落架减阻
		if not gear_down:
			accel += drag * speed * 0.14
		speed = clampf(speed + accel * delta, 0.0, t_max)

		# 姿态：方向键/小键盘 俯仰滚转 + A/D 方向舵，绕局部轴积分
		var yaw_in := 0.0
		if Input.is_key_pressed(KEY_A):
			yaw_in += 1.0
		if Input.is_key_pressed(KEY_D):
			yaw_in -= 1.0
		var stall_factor := 1.0
		if speed < stall:
			stall_factor = clampf(speed / stall, 0.25, 1.0)   # 低速舵效变差
		var pr := pitch_in * pitch_rate_max * stall_factor
		var rr := roll_in * roll_rate_max * stall_factor
		rotate_object_local(Vector3(1, 0, 0), pr * delta)      # 绕 +X 正角 = 抬头
		rotate_object_local(Vector3(0, 0, 1), rr * delta)      # 绕 +Z 正角 = 左滚
		rotate_y(yaw_in * 0.55 * stall_factor * delta)
		# 协调转弯：压坡度自然转弯
		var bank := global_transform.basis.x.y
		rotate_y(bank * 0.85 * stall_factor * delta)
		# 松杆回平：轻微压平坡度（摇杆回中已由上面的 move_toward 处理）
		var right_ax := global_transform.basis.x
		rotate_object_local(Vector3(0, 0, 1), -right_ax.y * 0.7 * delta)
		# 失速：机头下垂 + 下沉
		if speed < stall:
			rotate_object_local(Vector3(1, 0, 0), -0.45 * (1.0 - speed / stall) * delta)

		# 速度向量跟随机头（arcade 核心一步）+ 弱重力（不拉杆会缓慢掉高度）
		var want := fwd * speed
		var align := 3.8 if speed >= stall else 1.1   # 失速时机头"拉不住"速度矢量
		velocity = velocity.lerp(want, clampf(align * delta, 0.0, 1.0))
		velocity.y -= 1.2 * delta
		if speed < stall:
			velocity.y -= (stall - speed) * 0.9   # 失速区大幅下沉
		move_and_slide()

		# 空中撞上建筑：直接坠毁
		if is_on_wall() and speed > 25.0:
			_crash("撞上建筑物")
			return
		if is_on_ceiling():
			velocity.y = minf(velocity.y, 0.0)

		# 触地判定（刚离地的保护窗口内跳过）
		var gy := _ground_y()
		if takeoff_grace <= 0.0 and global_position.y <= gy + 0.05:
			var vy := absf(velocity.y)
			var pitch_ang := asin(clampf(-fwd.y, -1.0, 1.0))   # 抬头为正
			var roll_ang := absf(global_transform.basis.x.y)
			if vy > 12.0 or roll_ang > 0.42 or pitch_ang < -0.20:
				_crash("着陆姿态太差 / 接地过重")
				return
			# 安全接地 → 转回地面滑跑
			airborne = false
			speed = velocity.length()
			pitch_in = 0.0
			roll_in = 0.0
			# 机身回平：保留航向
			var flat_fwd := Vector3(fwd.x, 0.0, fwd.z).normalized()
			if flat_fwd.length() > 0.1:
				look_at(global_position + flat_fwd, Vector3.UP)
				rotate_object_local(Vector3(1, 0, 0), 0.09)
			if player != null and player.has_method("show_toast"):
				player.show_toast("着陆成功 · 减速停稳后按 F 下机", Color(0.65, 1.0, 0.7))
			return

	# 高度限制
	if global_position.y > 420.0:
		global_position.y = 420.0
		velocity.y = minf(velocity.y, 0.0)

	# 引擎音调
	if snd_engine != null:
		snd_engine.pitch_scale = 0.8 + (speed / speed_max) * 0.55 + throttle * 0.15

	# 机炮连发
	if mg_trigger and has_gun:
		_fire_mg()

	# 锁定 + HUD
	_update_lock()
	status_t -= delta
	if status_t <= 0.0:
		status_t = 0.12
		_update_status()

	# 相机：追尾
	if cam != null:
		var want_pos: Vector3 = global_position + global_transform.basis.z * cam_dist \
			+ Vector3.UP * cam_h
		cam.global_position = cam.global_position.lerp(want_pos, 1.0 - exp(-5.5 * delta))
		var look_pt: Vector3 = global_position + fwd * 12.0 + Vector3.UP * 1.2
		cam.look_at(look_pt, Vector3.UP)
		cam.fov = 74.0 + clampf(speed / speed_max, 0.0, 1.2) * 10.0

# ---------------------------------------------------------------- 地面探测
func _ground_y() -> float:
	var space := get_world_3d().direct_space_state
	if space == null:
		return 0.0
	var q := PhysicsRayQueryParameters3D.create(
		global_position + Vector3.UP * 2.0, global_position + Vector3.DOWN * 260.0)
	q.collision_mask = 1
	q.exclude = [get_rid()]   # 不排除自己会打中机身，每帧向上漂 2m 直到天花板
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return 0.0
	return hit["position"].y

# ---------------------------------------------------------------- 武器
func _aim_point() -> Dictionary:
	if cam == null:
		return {"pos": global_position - global_transform.basis.z * 240.0,
			"kind": "air", "node": null, "d": 240.0}
	var origin: Vector3 = cam.global_position
	var dir := -cam.global_transform.basis.z
	if main != null and main.has_method("trace_shot"):
		var r: Dictionary = main.trace_shot(origin, dir)
		return {"pos": r["pos"], "kind": str(r["kind"]),
			"node": _node_of(r), "d": origin.distance_to(r["pos"])}
	return {"pos": origin + dir * 240.0, "kind": "air", "node": null, "d": 240.0}

func _node_of(r: Dictionary):
	if str(r["kind"]) == "ped" and r.get("ped") != null:
		return r["ped"].node
	if str(r["kind"]) == "car" and r.get("veh") != null:
		return r["veh"].node
	return null

func _fire_mg() -> void:
	if mg_cd > 0.0 or dead:
		return
	mg_cd = 0.08
	var origin: Vector3 = global_position - global_transform.basis.z * (size.z * 0.5 + 0.8) \
		- global_transform.basis.y * 0.4
	var aim := _aim_point()
	var dir := (Vector3(aim["pos"]) - origin).normalized()
	if aim["node"] != null and is_instance_valid(aim["node"]):
		dir = (aim["node"].global_position + Vector3(0.0, 0.9, 0.0) - origin).normalized()
	var spread := 0.005 + 0.010 * clampf(float(aim["d"]) / 240.0, 0.0, 1.0)
	dir = (dir + Vector3(randf_range(-spread, spread), randf_range(-spread, spread),
		randf_range(-spread, spread))).normalized()
	if main != null and main.has_method("heli_mg_shot"):
		main.heli_mg_shot(origin, dir, 38.0)

func _update_lock() -> void:
	var aim := _aim_point()
	var kind_s := str(aim["kind"])
	var ok := kind_s == "ped" or kind_s == "cop" or kind_s == "car"
	if ok and float(aim["d"]) < 260.0:
		var same := false
		if aim["node"] != null:
			same = lock_node != null and is_instance_valid(lock_node) and aim["node"] == lock_node
		else:
			same = lock_node == null and lock_kind == kind_s and lock_pos.distance_to(aim["pos"]) < 8.0
		if not same:
			lock_t = 0.0
		lock_t += 1.0 / 60.0
		lock_kind = kind_s
		lock_pos = aim["pos"]
		lock_node = aim["node"]
	else:
		lock_t = maxf(0.0, lock_t - 2.0 / 60.0)
		if lock_t <= 0.0:
			lock_node = null
			lock_kind = ""

func _fire_missile() -> void:
	if missiles <= 0 or dead:
		return
	missiles -= 1
	var origin: Vector3 = global_position - global_transform.basis.y * (size.y * 0.5 + 0.4)
	var locked := lock_t >= 0.22 and (lock_node != null and is_instance_valid(lock_node))
	if locked:
		var dir := (lock_node.global_position + Vector3(0.0, 0.9, 0.0) - origin).normalized()
		if main != null and main.has_method("spawn_rocket"):
			main.spawn_rocket(origin, dir, 320.0, lock_node)
		if player != null and player.has_method("show_toast"):
			player.show_toast("导弹锁定发射 · 剩余 %d" % missiles, Color(1.0, 0.5, 0.35))
	else:
		var aim := _aim_point()
		var dir := (Vector3(aim["pos"]) - origin).normalized()
		if main != null and main.has_method("spawn_rocket"):
			main.spawn_rocket(origin, dir, 320.0)
		if player != null and player.has_method("show_toast"):
			player.show_toast("导弹发射（未锁定） · 剩余 %d" % missiles, Color(1.0, 0.72, 0.4))

# ---------------------------------------------------------------- 毁伤
## 被子弹 / 爆炸打爆后由 wreck_vehicle 设 meta，这里接管失控坠落
func mark_wrecked() -> void:
	if dead:
		return
	dead = true
	crash_cool = 2.2
	mg_trigger = false
	if player != null and player.has_method("show_toast"):
		player.show_toast("飞机起火 · 引擎失效！", Color(1.0, 0.35, 0.3))
	if snd_engine != null:
		snd_engine.stop()
	if hud_layer != null:
		hud_layer.visible = false

func _crash(reason: String) -> void:
	dead = true
	crash_cool = 0.05
	if player != null and player.has_method("show_toast"):
		player.show_toast("坠机 · %s" % reason, Color(1.0, 0.32, 0.28))
	if main != null and main.has_method("boom_at"):
		main.boom_at(global_position, 5.5, 1.05)

func _player_bail_out() -> void:
	if player == null or not is_instance_valid(player):
		return
	var p := player   # exit_from_car 会触发 leave() 把成员 player 置空，先缓存
	player.visible = true
	player.set_physics_process(true)
	player.set_process_input(true)
	if p.get("col_shape") != null:
		p.col_shape.set_deferred("disabled", false)
	p.camera.make_current()
	p.exit_from_car(self)
	if p.has_method("take_damage"):
		p.take_damage(65.0)

## 被打：接 vehicle 记录（shot_car 改 hp），这里只在 wreck 后被调
func take_hit(dmg: float) -> void:
	if dead:
		return
	hp -= dmg

# ---------------------------------------------------------------- HUD
func _build_hud() -> void:
	hud_layer = CanvasLayer.new()
	hud_layer.layer = 5
	hud_layer.visible = false
	add_child(hud_layer)

	var sp := Panel.new()
	sp.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	sp.offset_left = -250.0
	sp.offset_top = -58.0
	sp.offset_right = 250.0
	sp.offset_bottom = -14.0
	sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ssb := StyleBoxFlat.new()
	ssb.bg_color = Color(0.02, 0.04, 0.07, 0.62)
	ssb.set_corner_radius_all(6)
	sp.add_theme_stylebox_override("panel", ssb)
	hud_layer.add_child(sp)

	status_label = Label.new()
	status_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	status_label.position = Vector2(-240, -50)
	status_label.size = Vector2(480, 30)
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	status_label.add_theme_font_size_override("font_size", 16)
	status_label.add_theme_color_override("font_color", Color(0.85, 0.94, 1.0))
	hud_layer.add_child(status_label)

	warn_label = Label.new()
	warn_label.set_anchors_preset(Control.PRESET_CENTER)
	warn_label.position = Vector2(-150, 120)
	warn_label.size = Vector2(300, 30)
	warn_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	warn_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	warn_label.add_theme_font_size_override("font_size", 20)
	warn_label.add_theme_color_override("font_color", Color(1.0, 0.3, 0.25))
	warn_label.text = ""
	hud_layer.add_child(warn_label)

	lock_label = Label.new()
	lock_label.set_anchors_preset(Control.PRESET_CENTER)
	lock_label.position = Vector2(-110, 36)
	lock_label.size = Vector2(220, 24)
	lock_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lock_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lock_label.add_theme_font_size_override("font_size", 15)
	lock_label.add_theme_color_override("font_color", Color(1.0, 0.42, 0.36))
	lock_label.text = ""
	hud_layer.add_child(lock_label)

	# 战斗机准星（客机不显示）
	hc_root = Control.new()
	hc_root.set_anchors_preset(Control.PRESET_CENTER)
	hc_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud_layer.add_child(hc_root)
	if has_gun:
		for i in 4:
			var c := ColorRect.new()
			c.mouse_filter = Control.MOUSE_FILTER_IGNORE
			hc_root.add_child(c)
			hc_core.append(c)
		var dot := ColorRect.new()
		dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		dot.size = Vector2(3, 3)
		dot.position = Vector2(-1.5, -1.5)
		dot.color = Color(0.62, 1.0, 0.68, 0.95)
		hc_root.add_child(dot)

func _update_status() -> void:
	if status_label == null:
		return
	var kmh := int(speed * 3.6)
	var alt := int(global_position.y)
	var thr := int(throttle * 100.0)
	var gear := "▼" if gear_down else "▲"
	var msl := ""
	if has_gun:
		for i in missiles_max:
			msl += "●" if i < missiles else "○"
	var txt := "%d km/h   高度 %dm   油门 %d%%   起落架 %s" % [kmh, alt, thr, gear]
	if has_gun:
		txt += "   导弹 %s" % msl
	if not airborne:
		txt += "\n抬轮速度 %d km/h（当前 %d）· 达到后按住 ↑ 起飞" % [int(vr * 3.6), kmh]
	var locked := lock_t >= 0.22 and lock_node != null and is_instance_valid(lock_node)
	if locked and has_gun:
		var d := int(global_position.distance_to(lock_node.global_position))
		var names := {"ped": "行人", "cop": "警察", "car": "车辆"}
		txt += "\n锁定 · %s · %d m" % [str(names.get(lock_kind, "目标")), d]
	status_label.text = txt
	# 警告
	var warn := ""
	if airborne and speed < stall + 4.0:
		warn = "失 速！推油门 · 机头压低"
	elif airborne and global_position.y < 25.0 and velocity.y < -8.0 and not gear_down:
		warn = "低高度 · 放起落架（G）"
	warn_label.text = warn
	# 准星颜色
	var col := Color(1.0, 0.36, 0.30, 0.95) if locked else Color(0.62, 1.0, 0.68, 0.95)
	for c in hc_core:
		c.color = col

func _set_gear(down: bool) -> void:
	gear_down = down
	for n in gear_nodes:
		if n != null and is_instance_valid(n):
			n.visible = down

# ---------------------------------------------------------------- 建模
func _mat(c: Color, rough := 0.5, metal := 0.3) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

func _bx(parent: Node3D, pos: Vector3, size_: Vector3, mat: Material,
		rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size_
	mi.mesh = bm
	mi.position = pos
	mi.rotation = Vector3(rot.x, rot.y, rot.z)
	mi.material_override = mat
	parent.add_child(mi)
	return mi

func _cyl(parent: Node3D, pos: Vector3, r0: float, r1: float, h: float, mat: Material,
		axis := "z") -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r0
	cm.bottom_radius = r1
	cm.height = h
	cm.radial_segments = 14
	mi.mesh = cm
	mi.position = pos
	if axis == "z":
		mi.rotation.x = PI * 0.5
	elif axis == "x":
		mi.rotation.z = PI * 0.5
	mi.material_override = mat
	parent.add_child(mi)
	return mi

func _build_model() -> void:
	body_root_check()
	match kind:
		"fighter_light":
			_build_fighter_light()
		"fighter_stealth":
			_build_fighter_stealth()
		"fighter_navy":
			_build_fighter_navy()
		"airliner":
			_build_airliner()

func body_root_check() -> void:
	# 机身都直接挂在 self 下（collision 已建），无需额外 root
	pass

# —— 通用起落架组：前起 + 双主起，可收放 ——
func _build_landing_gear(root: Node3D, z_main: float, span: float, scale := 1.0) -> void:
	var metal := _mat(Color(0.32, 0.33, 0.35), 0.5, 0.7)
	var tire := _mat(Color(0.10, 0.10, 0.11), 0.9, 0.05)
	# 前起落架
	var nose := Node3D.new()
	nose.position = Vector3(0, 0.45 * scale, -size.z * 0.30)
	root.add_child(nose)
	_bx(nose, Vector3(0, -0.1, 0), Vector3(0.09, 0.5, 0.09) * scale, metal)
	_cyl(nose, Vector3(0, -0.42 * scale, 0), 0.22 * scale, 0.22 * scale, 0.16 * scale, tire, "x")
	# 双主起落架
	for sx in [-1.0, 1.0]:
		var mg := Node3D.new()
		mg.position = Vector3(sx * span, 0.45 * scale, z_main)
		root.add_child(mg)
		_bx(mg, Vector3(0, -0.1, 0), Vector3(0.10, 0.55, 0.10) * scale, metal)
		_cyl(mg, Vector3(0, -0.45 * scale, 0), 0.30 * scale, 0.30 * scale, 0.20 * scale, tire, "x")
		gear_nodes.append(mg)
	gear_nodes.append(nose)

## 后掠主翼：梯形板，前缘从翼根向翼尖后掠
func _swept_wing(root: Node3D, pos: Vector3, span: float, root_chord: float,
		tip_chord: float, sweep: float, thick: float, mat: Material, fold := 0.0) -> Node3D:
	var wing := Node3D.new()
	wing.position = pos
	root.add_child(wing)
	var segs := 3
	for side in [-1.0, 1.0]:
		var half := span * 0.5
		if fold > 0.0:
			# 外侧 fold 比例向上折（舰载机收拢翼）
			var inner: float = half * (1.0 - fold)
			var outer: float = half - inner
			_wing_seg(wing, side, 0.0, inner, root_chord, root_chord * 0.85, sweep * 0.5, thick, mat)
			var hinge := Node3D.new()
			hinge.position = Vector3(side * inner, 0.0, sweep * 0.5 * inner)
			wing.add_child(hinge)
			hinge.rotation.z = side * 0.62
			_wing_seg(hinge, side, 0.0, outer, root_chord * 0.85, tip_chord, sweep, thick, mat)
		else:
			_wing_seg(wing, side, 0.0, half, root_chord, tip_chord, sweep, thick, mat)
	return wing

func _wing_seg(parent: Node3D, side: float, t0: float, t1: float,
		c0: float, c1: float, sweep: float, thick: float, mat: Material) -> void:
	var mid := (t0 + t1) * 0.5
	var clen := lerpf(c0, c1, (mid - t0) / maxf(0.001, t1 - t0))
	var seg_len := t1 - t0
	var z_off := sweep * mid
	var mi := _bx(parent, Vector3(side * mid, 0.0, z_off),
		Vector3(seg_len, thick, clen), mat)
	mi.rotation.y = side * atan2(sweep * seg_len, seg_len) * 0.9

func _build_fighter_light() -> void:
	# —— 游隼 F-1：单发 · 机腹进气 · 单垂尾 · 翼尖导弹（F-16 风格）——
	var skin := _mat(Color(0.60, 0.63, 0.66), 0.42, 0.35)
	var skin_d := _mat(Color(0.48, 0.51, 0.55), 0.45, 0.35)
	var dark := _mat(Color(0.10, 0.11, 0.12), 0.5, 0.5)
	var glass := _mat(Color(0.08, 0.14, 0.20), 0.06, 0.85)
	var missile_m := _mat(Color(0.75, 0.75, 0.77), 0.4, 0.4)

	_bx(self, Vector3(0, 1.15, -1.0), Vector3(1.5, 1.35, 6.2), skin)              # 前中机身
	_bx(self, Vector3(0, 1.05, -4.4), Vector3(1.0, 1.0, 2.6), skin_d)             # 机头段
	_cyl(self, Vector3(0, 1.05, -6.0), 0.42, 0.16, 1.4, dark)                     # 雷达罩锥
	_bx(self, Vector3(0, 1.15, 2.6), Vector3(1.7, 1.4, 4.6), skin)                # 后机身
	_bx(self, Vector3(0, 1.28, -3.3), Vector3(0.95, 0.72, 2.0), glass)            # 座舱盖
	_bx(self, Vector3(0, 0.55, -3.6), Vector3(1.1, 0.55, 2.6), dark)              # 机腹进气道
	# 主翼（后掠）
	_swept_wing(self, Vector3(0, 1.05, 0.6), 9.5, 3.0, 1.1, 0.42, 0.16, skin)
	# 平尾 + 单垂尾
	_swept_wing(self, Vector3(0, 1.02, 4.4), 6.0, 1.9, 0.8, 0.42, 0.13, skin_d)
	_bx(self, Vector3(0, 2.4, 3.9), Vector3(0.14, 2.4, 2.2), skin_d).rotation.x = 0.30
	# 腹鳍
	_bx(self, Vector3(0, 0.6, 3.4), Vector3(0.12, 0.9, 1.6), skin_d).rotation.x = -0.35
	# 发动机喷口 + 加力焰
	_cyl(self, Vector3(0, 1.15, 5.2), 0.55, 0.44, 0.8, dark)
	burner_mat = _mat(Color(1.0, 0.62, 0.25), 0.2, 0.0)
	burner_mat.emission_enabled = true
	burner_mat.emission = Color(1.0, 0.55, 0.2)
	burner_mat.emission_energy_multiplier = 0.9
	burner_mesh = _cyl(self, Vector3(0, 1.15, 5.9), 0.42, 0.30, 1.1, burner_mat)
	# 翼尖导弹
	for sx in [-1.0, 1.0]:
		_cyl(self, Vector3(sx * 4.55, 1.05, 0.9), 0.10, 0.10, 2.4, missile_m)
		_bx(self, Vector3(sx * 4.55, 1.05, 2.0), Vector3(0.34, 0.10, 0.5), missile_m)
	_build_landing_gear(self, 1.6, 1.9, 0.9)

func _build_fighter_stealth() -> void:
	# —— 夜枭 F-2：菱形截面 · 双外倾垂尾 · 锯齿舱口（F-22/J-20 风格）——
	var skin := _mat(Color(0.30, 0.32, 0.34), 0.55, 0.42)
	var skin_d := _mat(Color(0.22, 0.24, 0.26), 0.6, 0.42)
	var dark := _mat(Color(0.07, 0.08, 0.09), 0.55, 0.5)
	var glass := _mat(Color(0.06, 0.10, 0.15), 0.05, 0.9)

	# 菱形机身：两个对顶楔形条
	var hull := Node3D.new()
	hull.position = Vector3(0, 1.3, -1.2)
	add_child(hull)
	hull.rotation.z = PI * 0.25
	_bx(hull, Vector3(0, 0, -1.6), Vector3(2.1, 2.1, 8.0), skin)
	_bx(hull, Vector3(0, 0, 3.4), Vector3(2.0, 2.0, 4.4), skin_d)
	hull.rotation.z = 0.0
	# 鼻锥（菱形切边）
	_bx(self, Vector3(0, 1.3, -6.6), Vector3(1.5, 0.5, 3.0), skin).rotation.z = PI * 0.25
	_bx(self, Vector3(0, 1.3, -6.6), Vector3(0.5, 1.5, 3.0), skin).rotation.z = PI * 0.25
	_bx(self, Vector3(0, 1.62, -5.2), Vector3(0.85, 0.55, 2.0), glass)            # 座舱
	# 大三角翼（贴身布局）
	_swept_wing(self, Vector3(0, 1.3, 0.2), 13.0, 4.6, 1.4, 0.62, 0.18, skin)
	# 双外倾垂尾
	for sx in [-1.0, 1.0]:
		var tail := _bx(self, Vector3(sx * 1.7, 2.5, 3.6), Vector3(0.13, 2.3, 2.4), skin_d)
		tail.rotation.x = 0.28
		tail.rotation.z = sx * 0.35
	# 双发喷口
	burner_mat = _mat(Color(1.0, 0.58, 0.22), 0.2, 0.0)
	burner_mat.emission_enabled = true
	burner_mat.emission = Color(1.0, 0.52, 0.18)
	burner_mat.emission_energy_multiplier = 0.9
	for sx in [-1.0, 1.0]:
		_cyl(self, Vector3(sx * 0.62, 1.3, 6.0), 0.52, 0.40, 0.8, dark)
		if sx < 0:
			burner_mesh = _cyl(self, Vector3(0, 1.3, 6.7), 0.9, 0.55, 1.2, burner_mat)
	# 内置弹舱线（锯齿暗线）
	for i in 4:
		_bx(self, Vector3(0, 0.92, -0.8 + float(i) * 1.1), Vector3(1.3, 0.04, 0.06), dark)
	# 侧弹舱
	for sx in [-1.0, 1.0]:
		_bx(self, Vector3(sx * 1.05, 1.15, -3.6), Vector3(0.5, 0.16, 2.0), dark)
	_build_landing_gear(self, 1.4, 2.2, 1.0)

func _build_fighter_navy() -> void:
	# —— 海影 F-3：双发 · 折叠翼梢 · 尾钩 · 加粗主起（舰载机风格）——
	var skin := _mat(Color(0.42, 0.50, 0.56), 0.45, 0.38)
	var skin_d := _mat(Color(0.34, 0.40, 0.46), 0.5, 0.38)
	var dark := _mat(Color(0.09, 0.10, 0.11), 0.5, 0.5)
	var glass := _mat(Color(0.07, 0.13, 0.19), 0.06, 0.85)
	var white := _mat(Color(0.80, 0.82, 0.83), 0.5, 0.2)

	_bx(self, Vector3(0, 1.2, -1.4), Vector3(2.2, 1.5, 6.8), skin)
	_bx(self, Vector3(0, 1.1, -5.4), Vector3(1.1, 1.1, 3.0), skin_d)
	_cyl(self, Vector3(0, 1.1, -7.2), 0.46, 0.18, 1.6, dark)
	_bx(self, Vector3(0, 1.2, 3.0), Vector3(2.4, 1.5, 5.0), skin)
	_bx(self, Vector3(0, 1.42, -3.6), Vector3(1.0, 0.8, 2.4), glass)
	# 双发布进气
	_bx(self, Vector3(0, 0.62, -3.2), Vector3(2.0, 0.6, 2.8), dark)
	# 主翼（带折叠外翼段）
	_swept_wing(self, Vector3(0, 1.15, 0.4), 11.0, 3.2, 1.2, 0.48, 0.17, skin, 0.32)
	# 平尾双垂尾
	_swept_wing(self, Vector3(0, 1.1, 4.6), 7.0, 2.1, 0.9, 0.46, 0.14, skin_d)
	for sx in [-1.0, 1.0]:
		_bx(self, Vector3(sx * 1.0, 2.3, 4.4), Vector3(0.13, 2.0, 2.0), skin_d).rotation.x = 0.26
	# 双发喷口
	burner_mat = _mat(Color(1.0, 0.6, 0.24), 0.2, 0.0)
	burner_mat.emission_enabled = true
	burner_mat.emission = Color(1.0, 0.54, 0.2)
	burner_mat.emission_energy_multiplier = 0.9
	for sx in [-1.0, 1.0]:
		_cyl(self, Vector3(sx * 0.58, 1.2, 5.9), 0.5, 0.4, 0.7, dark)
		if sx < 0:
			burner_mesh = _cyl(self, Vector3(0, 1.2, 6.6), 0.85, 0.52, 1.1, burner_mat)
	# 尾钩
	_bx(self, Vector3(0, 0.85, 5.6), Vector3(0.12, 0.12, 1.4), dark).rotation.x = 0.5
	# 机徽条
	_bx(self, Vector3(0, 1.98, -1.0), Vector3(0.9, 0.02, 3.0), white)
	_build_landing_gear(self, 1.7, 2.1, 1.1)

func _build_airliner() -> void:
	# —— 蓝天航空 787：宽体双发 · 后掠大翼 + 翼梢小翼 · 舷窗带 ——
	var skin := _mat(Color(0.90, 0.91, 0.93), 0.38, 0.22)
	var belly := _mat(Color(0.74, 0.76, 0.79), 0.45, 0.22)
	var dark := _mat(Color(0.12, 0.13, 0.14), 0.5, 0.5)
	var glass := _mat(Color(0.10, 0.17, 0.24), 0.07, 0.85)
	var accent := _mat(Color(0.16, 0.32, 0.55), 0.5, 0.25)
	var engine_m := _mat(Color(0.55, 0.58, 0.62), 0.4, 0.5)

	# 筒身（前段收锥 + 主筒 + 尾锥）
	_cyl(self, Vector3(0, 2.6, -9.0), 1.9, 2.6, 8.0, skin)
	_bx(self, Vector3(0, 2.6, 4.0), Vector3(5.2, 5.2, 22.0), skin)
	_cyl(self, Vector3(0, 2.6, 18.5), 2.5, 0.5, 7.0, skin)
	# 机头驾驶舱
	_bx(self, Vector3(0, 3.2, -12.2), Vector3(3.0, 0.9, 1.4), glass)
	# 舷窗带
	for i in 26:
		var z := -10.0 + float(i) * 1.05
		if z > 14.0:
			break
		_bx(self, Vector3(2.58, 3.15, z), Vector3(0.06, 0.32, 0.5), glass)
		_bx(self, Vector3(-2.58, 3.15, z), Vector3(0.06, 0.32, 0.5), glass)
	# 涂装腰线
	_bx(self, Vector3(0, 1.7, 4.0), Vector3(5.24, 0.5, 21.9), accent)
	_bx(self, Vector3(0, 1.7, -8.6), Vector3(4.0, 0.42, 7.6), accent)
	# 后掠大翼 + 翼梢小翼
	_swept_wing(self, Vector3(0, 2.3, 2.0), 34.0, 7.0, 1.8, 0.5, 0.36, belly)
	for sx in [-1.0, 1.0]:
		var wt := _bx(self, Vector3(sx * 16.6, 3.2, 3.2), Vector3(0.16, 2.2, 1.8), belly)
		wt.rotation.z = sx * 0.32
	# 吊挂双发
	for sx in [-1.0, 1.0]:
		_bx(self, Vector3(sx * 5.8, 1.15, -1.4), Vector3(0.5, 1.5, 1.4), belly)  # 挂架
		_cyl(self, Vector3(sx * 5.8, 0.7, -2.4), 1.7, 1.5, 4.6, engine_m)
		_cyl(self, Vector3(sx * 5.8, 0.7, -4.8), 1.45, 1.1, 1.2, dark)
	# 平尾 + 垂尾
	_swept_wing(self, Vector3(0, 2.9, 18.0), 14.0, 3.6, 1.2, 0.52, 0.28, belly)
	var fin := _bx(self, Vector3(0, 5.4, 18.6), Vector3(0.36, 5.6, 5.4), accent)
	fin.rotation.x = 0.34
	# 起落架（客机更大）
	_build_landing_gear(self, 4.5, 3.4, 1.6)
	_bx(self, Vector3(0, 0.9, -11.4), Vector3(0.14, 1.2, 0.14), _mat(Color(0.32, 0.33, 0.35), 0.5, 0.7))
