extends CharacterBody3D
## 可驾驶车辆：W 加速 / S 刹车倒车 / A D 转向 / F 下车
## 使用 CharacterBody3D + 街机式物理，撞到建筑会自动减速
## 车型差异全部由 VehicleKit 的规格表驱动：
##   轿车 24m/s · 跑车 40m/s（两次超限撞击后即将爆炸） · 吉普 24m/s（乘车血量×2）
##   公交车 16m/s，慢、重、撞得动别人但自己不容易停

const VehicleKit = preload("res://scripts/VehicleKit.gd")

## 正常车体能承受的撞击动量上限（kg·m/s）。超过这个值的撞击才算"结构性损伤"
const CRASH_MOMENTUM := 18000.0

const GRAVITY := 24.0
const STEP_HEIGHT := 0.24   # 能爬的路缘/台阶高度（人行道 0.14、绿带 0.16、公园铺装 0.19）
## 被撞后的轮胎摩擦减速度 m/s²：真实干沥青 μ≈1.0 → a≈9.8，
## 滑行距离 d = v²/(2a)。10 m/s 的撞击滑约 5 米，这是物理该有的距离。
const PUSH_DECEL := 9.8
## 安全阀：只在天体级碰撞时才可能触发，正常撞击由动量守恒自己限幅。
const PUSH_MAX_SPEED := 60.0
## 撞墙：现实汽车撞墙恢复系数≈0（动能全被车体溃缩吃掉），不弹开。
## 贴墙滑行那部分只掉一点。
const WALL_BOUNCE := 0.0
const WALL_SCRAPE_KEEP := 0.86
## 被撞后司机失控：这段时间内不给油门，speed 按轮胎摩擦强减速
## （正常松油门是发动机拖拽 5 m/s²，会滑出 22 米；失控是轮胎抱死 9.8）
const CRASH_COAST_DECEL := 9.8
const CRASH_COAST_TIME := 2.0

const ENGINE_STREAM := preload("res://audio/engine_loop.wav")
const HORN_STREAM := preload("res://audio/horn.wav")
const SPLASH_STREAM := preload("res://audio/splash.wav")

var veh_kind := "sedan"
var veh_brand := 0
var spec: Dictionary = {}
var vehicle_label := "轿车"

var body_color := Color(0.7, 0.16, 0.13)
var driving := false
var speed := 0.0
var player: Node = null
var cam: Camera3D
var body_root: Node3D
var engine_player: AudioStreamPlayer
var horn_player: AudioStreamPlayer

# 相机用的变换插值：车辆位置在 _physics_process（60Hz）里更新，
# 而相机在 _process（可能 120/144Hz）里采样。不做插值的话，
# 每帧看到的都是"上一次物理 tick 的位置"，镜头会以 60Hz 阶梯式跳动。
var _cam_prev_pos := Vector3.ZERO
var _cam_curr_pos := Vector3.ZERO
var _cam_prev_yaw := 0.0
var _cam_curr_yaw := 0.0

# 驾驶时的鼠标自由视角（只转镜头，不改车头朝向——转向永远只由 A/D 决定）
var cam_yaw_off := 0.0        # 绕车环绕角，0 = 正后方
var cam_pitch := 0.0          # 俯仰，正 = 镜头抬高往下看
var _look_idle := 0.0         # 距离上次鼠标输入多久（用于自动回正）

# ---------------- 警笛（仅警车）：双音合成 + 顶灯红蓝闪
var siren_on := false
var _siren_player: AudioStreamPlayer3D
var _siren_gen: AudioStreamGenerator
var _siren_t := 0.0
var _siren_phase := 0.0
var _bar_red: StandardMaterial3D
var _bar_blue: StandardMaterial3D
var _bar_t := 0.0
var splash_player: AudioStreamPlayer
var main_node: Node
var crash_cool := 0.0
var push_vel := Vector3.ZERO
var crash_coast := 0.0         # 被撞失控倒计时：期间锁油门 + 强制动
var spin_vel := 0.0            # 被侧撞后的偏航角速度（rad/s），会自然衰减
var veh_hit_cool := 0.0        # 同一台车的一次碰撞只结算一次冲量（后续接触帧不再重复扣动量）
var veh_hit_last: Object = null
## 本帧是否已经由"撞车冲量 / 撞墙反弹"结算过速度。
## 没有的话，被实体挡住时要把 speed 拉回实际位移（见 _physics_process 末尾）
var _speed_settled := false
var was_wet := false
var head_lights: Array[SpotLight3D] = []

# ---------------- 车型参数（_ready 从规格表读取）
var max_speed := 24.0
var max_reverse := 8.0
var accel := 10.0
var brake := 20.0
var friction := 5.0
var mass := 1500.0
var hp_scale := 1.0
var crash_limit := 0
var cam_dist := 8.4
var cam_height := 3.7
var engine_base_pitch := 0.8
var body_size := Vector3(1.86, 1.45, 4.4)

# ---------------- 跑车结构损伤
var step_lifts := 0
var heavy_hits := 0
var warned := false
var exploded := false
var impact_cool := 0.0

func _ready() -> void:
	main_node = get_parent()
	spec = VehicleKit.spec(veh_kind)
	var brand: Dictionary = VehicleKit.brand(veh_kind, veh_brand)
	vehicle_label = VehicleKit.display_name(veh_kind, veh_brand)
	body_size = spec["size"]
	max_speed = spec["max_speed"]
	max_reverse = spec["max_reverse"]
	accel = spec["accel"]
	brake = spec["brake"]
	friction = spec["friction"]
	mass = spec["mass"]
	hp_scale = spec["hp_scale"]
	crash_limit = int(spec["crash_limit"])
	cam_dist = spec["cam_dist"]
	cam_height = spec["cam_height"]
	engine_base_pitch = spec["engine_pitch"]

	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = body_size
	cs.shape = box
	cs.position = Vector3(0.0, body_size.y * 0.5, 0.0)
	add_child(cs)
	collision_mask = 3   # 第 1 层世界 + 第 2 层（池塘水体，车不能下水）

	body_root = Node3D.new()
	add_child(body_root)
	var hl: Material = null
	var tl: Material = null
	if main_node != null:
		hl = main_node.get("car_head_mat")
		tl = main_node.get("car_tail_mat")
	VehicleKit.build(body_root, veh_kind, brand, hl, tl)
	if veh_kind == "police":
		_setup_siren()

	cam = Camera3D.new()
	cam.fov = 66.0
	cam.near = 0.1
	cam.far = 3000.0
	cam.current = false
	get_parent().add_child(cam)
	cam.global_position = global_position + Vector3(6.0, 4.0, 6.0)

	# 引擎声：循环 WAV，音高随车速变化
	engine_player = AudioStreamPlayer.new()
	engine_player.stream = ENGINE_STREAM
	engine_player.volume_db = -11.0
	engine_player.pitch_scale = engine_base_pitch
	add_child(engine_player)
	if ENGINE_STREAM is AudioStreamWAV:
		var wav := ENGINE_STREAM as AudioStreamWAV
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = int(wav.data.size() / 2.0)

	# 喇叭
	horn_player = AudioStreamPlayer.new()
	horn_player.stream = HORN_STREAM
	horn_player.volume_db = -6.0
	horn_player.pitch_scale = 0.72 if veh_kind == "bus" else 1.0
	add_child(horn_player)

	# 入水水花
	splash_player = AudioStreamPlayer.new()
	splash_player.stream = SPLASH_STREAM
	splash_player.volume_db = -2.0
	add_child(splash_player)

	# 前照灯：只在夜里点亮，由 Main.apply_night() 统一调用 set_lights()
	for sx in [-0.62, 0.62]:
		var sl := SpotLight3D.new()
		sl.position = Vector3(sx * body_size.x * 0.55, body_size.y * 0.45,
			-body_size.z * 0.5 + 0.08)
		sl.rotation_degrees = Vector3(-5.0, 0.0, 0.0)
		sl.light_color = Color(1.0, 0.95, 0.82)
		sl.light_energy = 0.0
		sl.spot_range = 38.0
		sl.spot_angle = 30.0
		sl.spot_attenuation = 0.85
		sl.shadow_enabled = false
		sl.visible = false
		add_child(sl)
		head_lights.append(sl)


## 夜间开关前照灯（由 Main.apply_night 统一调用）
func set_lights(on: bool) -> void:
	for l in head_lights:
		l.visible = on
		l.light_energy = 5.5 if on else 0.0

func enter(p: Node) -> void:
	driving = true
	player = p
	speed = 0.0
	# 关掉插值的一帧延迟：上车瞬间让四个采样点对齐，避免镜头从旧位置"追"过来
	_cam_prev_pos = global_position
	_cam_curr_pos = global_position
	_cam_prev_yaw = rotation.y
	_cam_curr_yaw = rotation.y
	cam_yaw_off = 0.0
	cam_pitch = 0.0
	_look_idle = 0.0
	cam.current = true
	# 直接把相机放到正确的追车位：车可能刚被复位/新生成，相机还停在上一个位置，
	# 靠 lerp 追过来的话会从几十米外"飞"进车里（第一帧看着像瞬移）。
	var back := Vector3(sin(rotation.y), 0.0, cos(rotation.y))
	cam.global_position = global_position + back * cam_dist + Vector3(0.0, cam_height, 0.0)
	cam.look_at(global_position + Vector3(0.0, maxf(1.4, body_size.y * 0.5), 0.0), Vector3.UP)
	# 吉普车：乘坐时玩家生命上限 ×2（按当前血量比例换算，不白送满血）
	if hp_scale > 1.0 and p != null and p.has_method("set_hp_scale"):
		p.set_hp_scale(hp_scale, true)
		if p.has_method("show_toast"):
			p.show_toast("%s · 生命上限 ×%d" % [vehicle_label, int(hp_scale)],
				Color(0.72, 1.0, 0.66))

func leave() -> void:
	# 下车面朝车头：开车途中转过弯，玩家上车前的朝向早就对不上了
	if player != null and is_instance_valid(player) and player is Node3D:
		(player as Node3D).rotation.y = rotation.y
		player.set("pitch", 0.0)
	driving = false
	player = null
	cam_yaw_off = 0.0
	cam_pitch = 0.0

## 下车落脚点：车身侧面，按车型宽度计算，公交车不会把人丢在车底
func exit_pos() -> Vector3:
	var side := global_transform.basis.x * (body_size.x * 0.5 + 1.05)
	return global_position + side + Vector3(0.0, 0.35, 0.0)

func _input(event: InputEvent) -> void:
	if not driving:
		return
	var map_open := false
	if player != null and is_instance_valid(player):
		map_open = bool(player.get("map_open"))
	if map_open:
		return
	# 驾驶自由视角：只转相机，不动车头（转向永远只由 A/D 决定）
	var mm := event as InputEventMouseMotion
	if mm != null:
		cam_look(mm.relative)
		return
	var k := event as InputEventKey
	if k != null and k.pressed and not k.echo and k.keycode == KEY_F:
		if player != null:
			player.exit_from_car(self)
		return
	if k != null and k.pressed and not k.echo and k.keycode == KEY_H:
		if horn_player != null:
			horn_player.play()
		return
	if k != null and k.pressed and not k.echo and k.keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		return
	if event is InputEventMouseButton and event.pressed:
		var mb2 := event as InputEventMouseButton
		# 鼠标可见时点左上角小地图：不要抢事件把鼠标重新锁回车内视角
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED \
				and player != null and is_instance_valid(player) and player.has_method("is_map_point") \
				and player.is_map_point(mb2.position):
			return
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

## 被其他车辆撞到时接收动量（dv = 速度增量，由冲量除以本车质量得到）。
## 关键：必须按【速度矢量】反解，不能只把 dv 塞进 push_vel。
## 否则正在行驶的车（speed=15）被侧撞后 speed 原封不动，继续按 5 m/s² 滑 22 米，
## 车头还被 spin 带着转 → 看着就是"轻轻一撞飞出去几十米"。
func apply_push(v: Vector3, spin := 0.0) -> void:
	var fwd := -global_transform.basis.z
	# 当前真实速度 = 车头标量 + 残余推量
	var v1 := Vector3(fwd.x * speed + push_vel.x, 0.0, fwd.z * speed + push_vel.z)
	var v1_new := v1 + Vector3(v.x, 0.0, v.z)
	# 沿车头分量写回 speed（正撞会减速甚至倒推，侧撞几乎不变），垂直分量留推量
	var s_new := v1_new.dot(fwd)
	push_vel = Vector3(v1_new.x - fwd.x * s_new, 0.0, v1_new.z - fwd.z * s_new) \
		.limit_length(PUSH_MAX_SPEED)
	speed = clampf(s_new, -max_reverse, max_speed)
	# 被撞后司机失控：锁油门 + 轮胎摩擦，2 秒内停下，而不是继续按 5 m/s² 滑
	crash_coast = maxf(crash_coast, CRASH_COAST_TIME)
	# 侧撞给一点偏航：正中追尾不转，撞在角上会被撞得甩尾。
	# 幅度受控 —— 车头转得越狠，"speed 跟着车头转"的违和感越强。
	spin_vel = clampf(spin_vel + spin, -1.2, 1.2)

## 车被打爆：把驾驶员甩出来，车变成不会动的残骸
func on_destroyed() -> void:
	speed = 0.0
	push_vel = Vector3.ZERO
	if driving:
		var p := player
		driving = false
		player = null
		engine_player.stop()
		if p != null and is_instance_valid(p):
			p.exit_from_car(self)
			p.take_damage(35.0)
	set_physics_process(false)
	set_process_input(false)

## 跑车专用：一次超过正常车体承受上限的撞击
func _register_impact(v: float) -> void:
	if crash_limit <= 0 or exploded or v < 6.0:
		return
	if impact_cool > 0.0:
		return
	if mass * v < CRASH_MOMENTUM:
		return
	impact_cool = 0.9
	heavy_hits += 1
	if heavy_hits == crash_limit and not warned:
		warned = true
		if player != null and is_instance_valid(player) and player.has_method("show_toast"):
			player.show_toast("车体结构受损 · 再撞一次就会爆炸！", Color(1.0, 0.42, 0.18))
		if main_node != null and main_node.has_method("warn_vehicle_damage"):
			main_node.warn_vehicle_damage(self)
	elif heavy_hits > crash_limit:
		_explode()

## 第三次超限撞击：当场爆炸
func _explode() -> void:
	if exploded:
		return
	exploded = true
	var rec: Variant = null
	if main_node != null and main_node.has_method("_vehicle_of"):
		rec = main_node._vehicle_of(self)
	if rec != null and main_node.has_method("wreck_vehicle"):
		main_node.wreck_vehicle(rec)
	else:
		on_destroyed()

func _physics_process(delta: float) -> void:
	crash_cool = maxf(0.0, crash_cool - delta)
	impact_cool = maxf(0.0, impact_cool - delta)
	veh_hit_cool = maxf(0.0, veh_hit_cool - delta)
	crash_coast = maxf(0.0, crash_coast - delta)
	if veh_hit_cool <= 0.0:
		veh_hit_last = null

	# ---------------- 池塘：入水后水阻缓沉，沉到池底停住，不再瞬间砸到底
	var wet := false
	_speed_settled = false
	if main_node != null and main_node.has_method("in_pond"):
		wet = main_node.in_pond(global_position, 0.35)
	if wet and not was_wet:
		if splash_player != null:
			splash_player.pitch_scale = randf_range(0.9, 1.12)
			splash_player.play()
		speed *= 0.5
	was_wet = wet

	var throttle := 0.0
	var steer := 0.0
	if driving and not wet:
		if Input.is_physical_key_pressed(KEY_W):
			throttle = 1.0
		elif Input.is_physical_key_pressed(KEY_S):
			throttle = -1.0
		if Input.is_physical_key_pressed(KEY_A):
			steer -= 1.0
		if Input.is_physical_key_pressed(KEY_D):
			steer += 1.0

	if crash_coast > 0.0:
		# 刚被撞：司机失控、油门无效，轮胎摩擦把速度吃掉
		speed = move_toward(speed, 0.0, CRASH_COAST_DECEL * delta)
	elif throttle > 0.0:
		speed = move_toward(speed, max_speed, accel * delta)
	elif throttle < 0.0:
		speed = move_toward(speed, -max_reverse, brake * delta)
	else:
		speed = move_toward(speed, 0.0, friction * delta)

	if absf(speed) > 0.1 and absf(steer) > 0.01:
		var grip := clampf(absf(speed) / 9.0, 0.25, 1.0)
		rotation.y -= steer * 1.45 * grip * delta * signf(speed)
	# 被撞出来的甩尾：角速度自然衰减，低速撞击几乎看不出来
	if absf(spin_vel) > 0.01:
		rotation.y += spin_vel * delta
		spin_vel = move_toward(spin_vel, 0.0, 2.6 * delta)

	# 被撞动量走速度合成，由物理系统处理碰撞（不会穿墙滑出去）
	if push_vel.length_squared() < 0.0004:
		push_vel = Vector3.ZERO
	velocity.x = -global_transform.basis.z.x * speed + push_vel.x
	velocity.z = -global_transform.basis.z.z * speed + push_vel.z
	velocity.y -= GRAVITY * delta
	if wet:
		# 水阻：限速下沉 + 强阻尼，撞进池塘的车缓缓沉底
		if velocity.y < -1.5:
			velocity.y = -1.5
		speed = move_toward(speed, 0.0, 7.0 * delta)
		push_vel = push_vel.lerp(Vector3.ZERO, minf(1.0, 8.0 * delta))
	if is_on_floor():
		velocity.y = -0.5
	var pos_before := global_position
	var want_h := Vector2(velocity.x, velocity.z)
	move_and_slide()
	_try_step(delta)
	_update_pitch(delta)
	# 记录本物理 tick 的变换，供 _process 做渲染插值（见 _cam_* 注释）
	_cam_prev_pos = _cam_curr_pos
	_cam_curr_pos = global_position
	_cam_prev_yaw = _cam_curr_yaw
	_cam_curr_yaw = rotation.y

	# 动量在轮胎摩擦中耗尽（定减速度，滑行距离与冲量一一对应）
	push_vel = push_vel.move_toward(Vector3.ZERO, PUSH_DECEL * delta)

	# 撞到行人：按动能撞飞/撞死，车也掉速。判定盒按本车实际宽长来，
	# forward 用"行驶方向"（倒车时也撞得到车后的人）
	if absf(speed) > 1.0 and main_node != null:
		var travel := -global_transform.basis.z * signf(speed)
		if main_node.car_hit_pedestrians(global_position, travel, absf(speed),
				body_size.x * 0.5, body_size.z * 0.5):
			speed *= 0.88

	# 撞到街道设施：垃圾桶/长椅/锥筒被撞飞，车只轻微掉速
	if absf(speed) > 1.2 and main_node != null:
		var travel := -global_transform.basis.z * signf(speed)
		if main_node.car_hit_props(global_position, travel, absf(speed)):
			speed *= 0.99

	# 撞到警察：车头盒内的人按车速掉血并被掀翻（够快直接撞死）
	if absf(speed) > 1.0 and main_node != null and main_node.has_method("car_hit_cops"):
		var travel_cop := -global_transform.basis.z * signf(speed)
		if main_node.car_hit_cops(global_position, travel_cop, absf(speed),
				body_size.x * 0.5, body_size.z * 0.5):
			speed *= 0.90

	# 只有撞到"墙"才减速；站在地面上不算碰撞
	# 车与车之间走一维冲量：按质量分配动量（m1·v1 + m2·v2 守恒），恢复系数 <1 = 非弹性
	for i in get_slide_collision_count():
		var col := get_slide_collision(i)
		var n := col.get_normal()
		if absf(n.y) >= 0.6:
			continue
		var nh := Vector3(n.x, 0.0, n.z)
		if nh.length_squared() < 0.0001:
			continue
		nh = nh.normalized()
		var other_obj: Object = col.get_collider()
		var other_mass := 0.0
		var other_vel := Vector3.ZERO
		var other_is_drivable := false
		var car_host: Node = null          # 警车：速度标量挂在宿主 Police 节点上
		var car_spd = null
		if other_obj is CharacterBody3D and other_obj != self:
			# 可驾驶车 / AI 警车：都是刚体，互相结算。
			# 质量优先取载具规格表（警车车身没挂 mass 属性，但有 veh_mass 元数据）；
			# 其它 CharacterBody3D（警卫 / 游艇 / 喷气机）沿用旧口径按 1.8 吨"重物"处理：
			# 车只是被顶住减速，不会像撞墙那样从人身上弹回来。
			var om = other_obj.get("mass")
			if om != null:
				other_mass = float(om)
			else:
				other_mass = float((other_obj as Node).get_meta("veh_mass", 1800.0))
			var os = other_obj.get("speed")
			# 只有真的会接推动量的车才走 apply_push（游艇 / 喷气机有 speed 字段但没这个方法）
			if os != null and other_obj.has_method("apply_push"):
				other_is_drivable = true
				other_vel = -other_obj.global_transform.basis.z * float(os)
				var op = other_obj.get("push_vel")
				if op != null:
					other_vel += op as Vector3
			else:
				# 警车：速度标量挂在它所属的 Police 小队节点上（载具登记表里有 unit 引用）
				var vrec = null
				if main_node != null and main_node.has_method("_vehicle_of"):
					vrec = main_node.call("_vehicle_of", other_obj)
				if vrec != null and vrec.unit != null and is_instance_valid(vrec.unit) \
						and vrec.unit.get("car_speed") != null:
					car_host = vrec.unit
					car_spd = vrec.unit.get("car_speed")
					other_vel = other_obj.global_transform.basis.z * float(car_spd)
					var ok = vrec.unit.get("car_knock")
					if ok != null:
						other_vel += ok as Vector3
		elif main_node != null and other_obj is StaticBody3D and main_node.has_method("vehicle_mass"):
			# 停着的车 / 车流车：StaticBody，质量与速度都从载具登记表取
			other_mass = main_node.vehicle_mass(other_obj)
			if other_mass > 0.0 and main_node.has_method("vehicle_velocity"):
				other_vel = main_node.vehicle_velocity(other_obj)

		if other_mass > 0.0:
			# 同一次碰撞的后续接触帧不再重复扣动量（否则贴上去会被连算几十次）
			if veh_hit_last == other_obj and veh_hit_cool > 0.0:
				continue
			var fwd := -global_transform.basis.z
			var v1 := Vector3(fwd.x * speed + push_vel.x, 0.0, fwd.z * speed + push_vel.z)
			var closing := (other_vel - v1).dot(nh)   # 沿法线的接近速度
			if closing > 0.0:
				# 恢复系数走规格表（0.15，真实轿车正面碰撞）：动能被溃缩吃掉，不弹球
				var dv := _impact_impulse(other_vel, other_mass, nh, VehicleKit.CRASH_E)
				_speed_settled = true
				veh_hit_last = other_obj
				# 同一次撞击只结算一次冲量：冷却太短的话，自车撞完还剩十几 m/s，
				# 会一路追着被撞车再顶三五次 → 对方被一路顶出十几米（"一撞飞这么远"）。
				# 冷却期间被对方挡住时由 _physics_process 末尾的兜底把 speed 拉回实际位移，
				# 不会"顶着不动却留着速度"。
				veh_hit_cool = 0.35
				# 把冲量交给对方：可驾驶车加推动量，警车加独立冲量，静态车按摩擦滑出去
				if other_is_drivable:
					# 接触点偏离车心多少 → 甩尾多少（正中追尾不转，撞角上会打横）
					var spin := 0.0
					if other_obj is Node3D:
						var rel: Vector3 = col.get_position() - (other_obj as Node3D).global_position
						var side := rel.dot((other_obj as Node3D).global_transform.basis.x)
						spin = clampf(side * closing * 0.055, -1.6, 1.6)
					other_obj.call("apply_push", dv, spin)
				elif car_host != null and car_host.has_method("apply_knock"):
					# 警车：冲量单独存成 car_knock，叠加在 AI 巡航速度上，不把 car_speed 顶飞
					car_host.call("apply_knock", dv)
				elif car_spd != null and car_host != null:
					# 兜底（老版本警车没有 apply_knock）：同样限幅，避免巡航速度被顶到几十 m/s
					car_host.set("car_speed",
						clampf(float(car_spd) + dv.dot((other_obj as Node3D).global_transform.basis.z),
							-12.0, 34.0))
				elif main_node != null and main_node.has_method("shove_parked"):
					main_node.shove_parked(other_obj, dv)
				_register_impact(closing * absf(nh.dot(fwd)))
				if crash_cool <= 0.0 and main_node != null:
					var heavy: bool = other_mass >= 2000.0 or mass >= 2000.0
					main_node.play_crash_at("heavy" if heavy else "metal",
						col.get_position(), -8.0, randf_range(0.86, 1.04))
					crash_cool = 0.5
			continue

		# 路缘 / 台阶 / 人行道边缘：高度很低，不应该按撞墙处理。
		# 必须按【实际撞到的那个碰撞形状】判断：全城静态几何共用一个 Statics 身体，
		# 按身体判断的话，只要城里有条 0.14m 的路缘，所有建筑/灯杆都会被当成矮台阶，
		# 撞墙就只按 1.2 m/s² 慢慢掉速 → 绕开障碍物后按原速弹射出去。
		if _is_low_ledge_col(col):
			speed = move_toward(speed, 0.0, 1.2 * delta)
			continue

		# 撞上灯杆 / 站台 / 配电箱 / 建筑：质量视为无穷大
		# 速度按法线分解：朝墙里那部分反弹，贴墙滑行那部分只掉一点
		# （原来不管什么角度都把整速反向，蹭一下墙等于急刹 + 倒车）
		var vn := _bounce_off_wall(nh)
		_speed_settled = true
		_register_impact(vn)
		if crash_cool <= 0.0 and vn > 5.0 and main_node != null:
			main_node.play_crash_at("heavy", col.get_position(), -9.0, randf_range(0.88, 1.06))
			crash_cool = 0.7
		break

	# 兜底：这一帧没有走冲量 / 反弹结算，却被实体顶住没挪窝 → 速度标量必须跟实际位移对齐。
	# 否则车顶着墙（或者顶着刚被撞开的车）不动、speed 还是 24，一绕开就按原速弹出去。
	# 路缘 / 台阶不算：_try_step 会把车抬上去。
	if not _speed_settled and _blocked_by_solid():
		var moved := Vector2(global_position.x - pos_before.x,
			global_position.z - pos_before.z).length()
		var intended := want_h.length() * delta
		if intended > 0.01 and moved < intended * 0.35:
			speed = signf(speed) * minf(absf(speed), moved / delta)

## 撞上"质量无穷大"的实体：法向速度归零（车头溃缩吸能）+ 切向刮擦损耗
##   正撞 → 停住；蹭墙 → 基本保持原速贴墙滑走
func _bounce_off_wall(nh: Vector3) -> float:
	var fwd := -global_transform.basis.z
	var v1 := Vector3(fwd.x * speed + push_vel.x, 0.0, fwd.z * speed + push_vel.z)
	var vn := v1.dot(nh)
	if vn < 0.0:
		var vt := (v1 - nh * vn) * WALL_SCRAPE_KEEP
		v1 = vt - nh * vn * WALL_BOUNCE
	var s_new := v1.dot(fwd)
	push_vel = Vector3(v1.x - fwd.x * s_new, 0.0, v1.z - fwd.z * s_new) \
		.limit_length(PUSH_MAX_SPEED)
	speed = s_new
	return absf(vn)

## 本帧是否被"实心障碍"挡住（墙 / 灯杆 / 别的车都算，只排除路缘台阶）
func _blocked_by_solid() -> bool:
	for i in get_slide_collision_count():
		var col := get_slide_collision(i)
		var n := col.get_normal()
		if absf(n.y) >= 0.6:
			continue
		if _is_low_ledge_col(col):
			continue          # 路缘 / 台阶：_try_step 会抬上去
		return true
	return false

## 判定"这次撞到的那个碰撞形状"是不是矮台阶（路缘 / 人行道边缘 / 绿带）。
## 用碰撞报告里的形状索引精确定位，避免把整个身体里别的形状算进来。
func _is_low_ledge_col(col: KinematicCollision3D) -> bool:
	var obj := col.get_collider()
	if not (obj is CollisionObject3D):
		return false
	# Godot 4.7：get_collider_shape() 改返回 RID 了，形状序号要用 get_collider_shape_index()
	var idx := col.get_collider_shape_index()
	if idx >= 0:
		var owner_id: int = (obj as CollisionObject3D).shape_find_owner(idx)
		if owner_id >= 0:
			var node: Object = (obj as CollisionObject3D).shape_owner_get_owner(owner_id)
			if node is CollisionShape3D:
				return _shape_top(node as CollisionShape3D) <= global_position.y + 0.32
	return _is_low_ledge(obj)

## 碰撞形状的顶面高度（世界坐标），带旋转/缩放也算得对
func _shape_top(cs: CollisionShape3D) -> float:
	var sh = cs.shape
	if sh == null:
		return INF
	var half := Vector3.ZERO
	if sh is BoxShape3D:
		half = (sh as BoxShape3D).size * 0.5
	elif sh is CylinderShape3D:
		var r := (sh as CylinderShape3D).radius
		half = Vector3(r, (sh as CylinderShape3D).height * 0.5, r)
	elif sh is SphereShape3D:
		var sr := (sh as SphereShape3D).radius
		half = Vector3(sr, sr, sr)
	else:
		return INF           # 三角网格 / 世界边界：一律按"高"处理
	var xf := cs.global_transform
	var b := xf.basis
	return xf.origin.y + absf(b.x.y) * half.x + absf(b.y.y) * half.y + absf(b.z.y) * half.z

## 低矮静态体判定（兜底路径）：整个身体的所有碰撞形状都矮才算矮台阶。
## 正常碰撞走 _is_low_ledge_col（按实际撞到的那个形状判断）——
## 全城静态几何共用一个 Statics 身体，只看"有没有矮形状"的话，
## 城里有条路缘就会把所有建筑/灯杆都误判成矮台阶。
func _is_low_ledge(obj: Object) -> bool:
	if not (obj is StaticBody3D):
		return false
	var body := obj as StaticBody3D
	var any := false
	for child in body.get_children():
		if not (child is CollisionShape3D):
			continue
		if _shape_top(child as CollisionShape3D) > global_position.y + 0.32:
			return false      # 只要有一个高形状，这个身体就不算矮台阶
		any = true
	return any

## 一维冲量结算（碰撞法线 nh 由对方指向本车，质量 m_other）
##   j = (1+e)·v_接近 / (1/m1 + 1/m2)（见 VehicleKit.crash_impulse）
##   本车：v1 += nh·j/m1（只会被推离对方）
##   对方：v2 -= nh·j/m2（返回值 = 对方获得的速度增量）
## 两边动量变化大小相等方向相反，所以 m1·v1 + m2·v2 严格守恒；
## j 的上限只限制"这次撞击能换出多少速度"，不会让一边多拿一边少拿。
func _impact_impulse(v_other: Vector3, m_other: float, nh: Vector3, e: float) -> Vector3:
	var fwd := -global_transform.basis.z
	var v1 := Vector3(fwd.x * speed + push_vel.x, 0.0, fwd.z * speed + push_vel.z)
	var j := VehicleKit.crash_impulse(mass, v1, m_other, v_other, nh, e)
	if j <= 0.0:
		return Vector3.ZERO
	var v1_new := v1 + nh * (j / maxf(mass, 1.0))
	# 反解回"前进标量 + 侧向推量"，保持街机手感又守住动量
	var s_new := v1_new.dot(fwd)
	push_vel = Vector3(v1_new.x - fwd.x * s_new, 0.0, v1_new.z - fwd.z * s_new) \
		.limit_length(PUSH_MAX_SPEED)
	speed = s_new
	return -nh * (j / maxf(m_other, 1.0))

## 上下桥时车身贴着坡面俯仰：只旋转视觉根节点，碰撞体始终保持竖直
func _update_pitch(delta: float) -> void:
	if body_root == null:
		return
	var want := 0.0
	if is_on_floor():
		var n := get_floor_normal()
		var fwd := -global_transform.basis.z
		want = atan2(-n.dot(fwd), maxf(0.2, n.y))
		want = clampf(want, -0.45, 0.45)
	body_root.rotation.x = lerpf(body_root.rotation.x, want, 1.0 - exp(-12.0 * delta))

## 鼠标拖动视角：环绕车转 + 俯仰（只影响相机，车头朝向不变）
func cam_look(rel: Vector2) -> void:
	# 与第一人称同号：鼠标右移 = 视角向右（相机往车的左侧绕）
	cam_yaw_off = wrapf(cam_yaw_off - rel.x * 0.0026, -PI, PI)
	cam_pitch = clampf(cam_pitch + rel.y * 0.0020, -0.15, 1.05)
	_look_idle = 0.0

func _process(delta: float) -> void:
	_update_siren(delta)
	if not driving:
		if engine_player != null and engine_player.playing:
			engine_player.stop()
		# 下车后把"视觉插值偏移"清掉，否则车身会一直停在最后一帧的偏差上
		if body_root != null and body_root.position != Vector3.ZERO:
			body_root.position = Vector3.ZERO
			body_root.rotation.y = 0.0
		return
	if cam == null:
		return

	# 引擎声：怠速基准音高，全速约 +1.25 倍
	if engine_player != null:
		if not engine_player.playing:
			engine_player.play()
		var ratio := clampf(absf(speed) / max_speed, 0.0, 1.0)
		engine_player.pitch_scale = engine_base_pitch + ratio * 1.25
		engine_player.volume_db = -11.0 + ratio * 3.0
	# 渲染插值：车辆位置在物理帧里更新，这里按物理进度把"上一步 → 当前步"
	# 插值出来再喂给相机。否则镜头每 1/60 秒才动一次，高刷屏上就是一路抖。
	var f := Engine.get_physics_interpolation_fraction()
	var ph: Vector3 = _cam_prev_pos.lerp(_cam_curr_pos, f)
	var yaw := lerp_angle(_cam_prev_yaw, _cam_curr_yaw, f)
	# 车身视觉也要跟着插值：相机瞄的是插值点，如果车身还停在上一个物理步，
	# 车会以 60Hz 在画面中心来回蹭 0.1~0.3m —— 这就是"镜头不抖了车还抖"的原因。
	# 只挪视觉根节点（body_root），碰撞体仍在物理位置，不影响判定。
	if body_root != null:
		body_root.position = global_transform.basis.inverse() * (ph - global_position)
		body_root.rotation.y = angle_difference(rotation.y, yaw)
	# 自由视角：鼠标停手 1.3 秒且车在动，就把镜头慢慢拉回车尾（GTA 那个手感）
	_look_idle += delta
	if _look_idle > 1.3 and absf(speed) > 4.0:
		cam_yaw_off = move_toward(cam_yaw_off, 0.0, delta * (1.0 + absf(speed) * 0.06))
	var yaw_total := yaw + cam_yaw_off
	var horiz := cos(cam_pitch) * cam_dist
	var vy := cam_height + sin(cam_pitch) * cam_dist
	var back := Vector3(sin(yaw_total), 0.0, cos(yaw_total))
	var target := ph + back * horiz + Vector3(0.0, vy, 0.0)
	# 环绕到侧面时别把镜头塞进建筑：从车顶往机位打一条射线，挡住就贴到障碍前
	var from := ph + Vector3(0.0, 1.15, 0.0)
	var q := PhysicsRayQueryParameters3D.create(from, target, 0xFFFFFFFF, [get_rid()])
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty():
		target = (hit["position"] as Vector3) + (from - target).normalized() * 0.35
	target.y = maxf(target.y, ph.y + 0.55)
	cam.global_position = cam.global_position.lerp(target, 1.0 - exp(-9.0 * delta))
	var look_y := maxf(1.4, body_size.y * 0.5)
	cam.look_at(ph + Vector3(0.0, look_y, 0.0), Vector3.UP)

## 自动上矮台阶：路缘（0.14）、滨河绿带（0.16）、公园铺装（0.19）都能开上去
## 用形状扫描而不是射线：射线只能测一个点，斜着顶住台阶棱角时测不到，
## 而且撞上台阶后车速会被撞停，靠残余速度蹭不上去 → 台阶就变成了"空气墙"
func _try_step(_delta: float) -> void:
	if not is_on_floor():
		return
	if get_floor_normal().y < 0.985:
		return
	# 用"想走的方向"而不是碰撞后的残余速度
	var fwd := -global_transform.basis.z * signf(speed)
	if absf(speed) < 0.7:
		fwd = Vector3(velocity.x, 0.0, velocity.z)
	if fwd.length() < 0.25:
		return
	fwd = fwd.normalized()
	var probe := fwd * 0.45
	var tcol := KinematicCollision3D.new()
	if not test_move(global_transform, probe, tcol):
		return              # 前方畅通，正常行驶
	# 挡路的是车：绝对不要"抬腿骑上去"。两台 1.4m 高的车硬顶时，
	# 抬 0.16m 会把车身塞进对方碰撞盒，物理反解会把对方顶到车顶上去。
	if main_node != null and main_node.has_method("_vehicle_of") \
			and main_node.call("_vehicle_of", tcol.get_collider()) != null:
		return
	var up := Vector3.UP * (STEP_HEIGHT + 0.02)
	if test_move(global_transform, up):
		return              # 头顶被挡（桥洞 / 雨棚）
	if test_move(global_transform.translated(up), probe):
		return              # 抬起来还是过不去 → 真的是墙
	# 抬到台阶顶并往前送 0.45m，一步踩上去
	global_position += up + probe
	step_lifts += 1

## ---------------- 警笛（仅警车）：顶灯红蓝闪 + 双音 700/960Hz 交替 ----------------
func _setup_siren() -> void:
	if body_root == null:
		return
	var base := StandardMaterial3D.new()
	base.albedo_color = Color(0.10, 0.10, 0.12)
	base.roughness = 0.6
	_siren_bar_box(Vector3(-0.28, 1.50, -0.10), Vector3(0.50, 0.10, 0.30), base)
	_siren_bar_box(Vector3(0.28, 1.50, -0.10), Vector3(0.50, 0.10, 0.30), base)
	_bar_red = StandardMaterial3D.new()
	_bar_red.albedo_color = Color(0.80, 0.08, 0.06)
	_bar_red.emission_enabled = true
	_bar_red.emission = Color(1.0, 0.12, 0.06)
	_bar_red.emission_energy_multiplier = 0.0
	_bar_blue = StandardMaterial3D.new()
	_bar_blue.albedo_color = Color(0.08, 0.12, 0.80)
	_bar_blue.emission_enabled = true
	_bar_blue.emission = Color(0.12, 0.25, 1.0)
	_bar_blue.emission_energy_multiplier = 0.0
	_siren_bar_box(Vector3(-0.28, 1.56, -0.10), Vector3(0.46, 0.06, 0.26), _bar_red)
	_siren_bar_box(Vector3(0.28, 1.56, -0.10), Vector3(0.46, 0.06, 0.26), _bar_blue)
	_siren_gen = AudioStreamGenerator.new()
	_siren_gen.mix_rate = 22050.0
	_siren_gen.buffer_length = 0.30
	_siren_player = AudioStreamPlayer3D.new()
	_siren_player.stream = _siren_gen
	_siren_player.unit_size = 26.0
	_siren_player.max_distance = 320.0
	_siren_player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	add_child(_siren_player)

func _siren_bar_box(pos: Vector3, size: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body_root.add_child(mi)

## H 键切换警笛（仅警车有实现，其它车型调用为空操作）
func toggle_siren() -> void:
	if _siren_player == null:
		return
	siren_on = not siren_on
	if not siren_on:
		if _siren_player.playing:
			_siren_player.stop()
		if _bar_red != null:
			_bar_red.emission_energy_multiplier = 0.0
		if _bar_blue != null:
			_bar_blue.emission_energy_multiplier = 0.0

func _update_siren(delta: float) -> void:
	if _siren_player == null:
		return
	if not siren_on:
		if _siren_player.playing:
			_siren_player.stop()
		return
	if not _siren_player.playing:
		_siren_player.play()
	var pb := _siren_player.get_stream_playback() as AudioStreamGeneratorPlayback
	if pb != null:
		var n := pb.get_frames_available()
		var rate := _siren_gen.mix_rate
		for i in n:
			_siren_t += 1.0 / rate
			var hi := fmod(_siren_t, 1.1) > 0.55
			var freq := 960.0 if hi else 700.0
			_siren_phase += TAU * freq / rate
			var v := sin(_siren_phase) * 0.30
			pb.push_frame(Vector2(v, v))
	_bar_t += delta
	var on := fmod(_bar_t, 0.36) < 0.18
	if _bar_red != null:
		_bar_red.emission_energy_multiplier = 4.5 if on else 0.0
	if _bar_blue != null:
		_bar_blue.emission_energy_multiplier = 0.0 if on else 4.5
