extends Node
## 警察小队：1 辆警车 + N 名警察（第 1 波 1 名，第 2 波每车 4 名）
## 流程：警车鸣笛追击 → 逼近后全车下车 → 持 MP5 步行追击开火
## 结束条件：本车警察全部被击倒（尸体与警车留在原地）或玩家被击倒（整队移除）

const Weapons = preload("res://scripts/Weapons.gd")
const VehicleKit = preload("res://scripts/VehicleKit.gd")
const HitBody = preload("res://scripts/HitBody.gd")
const CombatBalance = preload("res://scripts/CombatBalance.gd")

const S_SMG := preload("res://audio/gun_smg.wav")
const S_ENGINE := preload("res://audio/engine_loop.wav")
const S_SIREN := preload("res://audio/siren.wav")

# ---------------- 警车驾驶
const CAR_TOP := 26.0          # 比玩家车（24）略快，追得上但甩得开
const CAR_ACCEL := 11.0
const CAR_BRAKE := 30.0
const EXIT_DIST := 17.0        # 距玩家多近算"到了附近"，下车
const REENTER_DIST := 55.0     # 步行警察被拉开这么远就跑回警车，继续开车追
const CAR_STUCK_EXIT_DIST := 45.0  # 卡住时只有离玩家这么近才下车，远距绕行继续追
const CAR_HP := 780.0 / 3.0       # 警车耐久（原 780，降到 1/3）
const KNOCK_DECEL := 9.8       # 被撞后的轮胎摩擦减速度（真实干沥青 μ≈1.0）
const KNOCK_MAX := 60.0        # 安全阀，正常撞击由动量守恒限幅

# ---------------- 警察步行
const COP_RUN := 6.6           # 快于玩家步行 5.5，慢于疾跑 13
const FIRE_RANGE := 30.0
const BURST_CD := 1.5          # 点射间隔
const BURST_N := 4             # 每组点射发数（MP5 短点射）
const SHOT_CD := 0.09
const COP_DMG := 5.0            # 攻击伤害在 Player.take_damage 统一减半（CombatBalance）
const SPREAD := 0.056          # 比玩家手持 MP5（0.016）散布大，且随距离进一步变差
const COP_HP := 130.0 / 3.0       # 原 130，警察血量降到 1/3

## 人形单位专用碰撞层（第 4 位 = 8）。
## 警车 / 可驾驶车的 collision_mask 只有 1|2（世界 + 水体），
## 所以撞人时车不会被"1.8 吨的人"顶停，人也不会把车当墙使——
## 撞人完全走 car_hit_cops 的伤害 + 掀翻。人自己仍然跟世界（layer 1）和同伴相撞。
## 玩家（mask 1）在 _spawn_player 里补上这一层，仍然不能穿过警察。
const BODY_LAYER := 8

## 护城河内 / 外岸（与 Main.RIVER_INNER / RIVER_OUTER 一致）：
## 掉进河里的警察往最近的岸上拉，绝不站在水里开枪。
const RIVER_INNER := 176.0
const RIVER_OUTER := 282.0

# ---------------- 对空（玩家飞在空中时下车仰射）
const AIR_GAP := 4.0           # 高出脚下支撑面这么多米就算"在空中"
const AIR_ROOF := 8.0          # 站在楼顶（支撑面本身很高）同样按空中目标处理
const AIR_FOLLOW := 130.0      # 空中目标拉开这么远，步行追不上 → 回车上继续追
const AIR_RANGE := 95.0        # 仰射的最大三维距离
const AIR_PARK := 10.0         # 警车离射击位这么近就算"停好车"
const AIR_SPREAD := 0.0105     # 对空比平地更稳（否则 50m 高空基本打不中）
const AIR_DMG := 6.0            # 攻击伤害在 Player.take_damage 统一减半（CombatBalance）
const AIR_BURST := 6
const AIR_BURST_CD := 1.85

enum Phase { DRIVE, FOOT, OVER }

## 单个警察：身体、模型、枪口、点射计时
class Cop:
	var body: CharacterBody3D
	var model: Node3D
	var torso: Node3D       # 腰部枢轴：对空射击时整段上身向后仰
	var head: Node3D        # 颈部枢轴：继续抬头看天
	var shoulder_l: Node3D
	var shoulder_r: Node3D
	var elbow_l: Node3D
	var elbow_r: Node3D
	var gun: Node3D
	var muzzle: OmniLight3D
	var snd: AudioStreamPlayer3D
	var hp := COP_HP
	var alive := true
	var burst_cd := 1.4
	var burst_left := 0
	var shot_cd := 0.0
	var run_phase := 0.0
	var flash := 0.0
	var fall_t := -1.0
	var fall_dir := 1.0
	var boarding := false   # 正在跑回警车重新上车
	var role := 0           # 0 突击 / 1 侧翼 / 2 远压
	var post_i := 0         # 对空射击位编号
	# ---- 战术走位 / 反应 ----
	var post := Vector3.ZERO   # 当前战术站位点
	var post_t := 0.0          # 还要在这个点待多久
	var side := 1.0            # 绕行方向（+1 顺时针 / -1 逆时针），同队左右分开
	var acquire_t := 0.0       # 发现玩家后的反应延迟：抬枪瞄准期间不开火
	var settle := 0.0          # 瞄准收敛：刚开打前几秒更飘，越打越稳
	var last_pos := Vector3.ZERO
	var stuck_t := 0.0         # 想走却走不动（被墙/车挡住）的累计时长
	var hold_t := 0.0          # 到达枪位后的压制停顿（站住点射，不是钉死）
	var hold_done := false     # 当前枪位是否已经停过
	# ---- 被车辆撞击 ----
	var knock := Vector3.ZERO  # 被车撞飞的初速度（m/s）
	var stun := 0.0            # 被撞后的硬直：>0 时不瞄准不开枪，只会翻滚
	var tumble := 0.0          # 翻滚动画进度（0~1）
	var ram_cool := 0.0        # 同一台警察被车"重复结算"的冷却：车碾过去不是每帧都扣血/掉速
	var ram_spd := 0.0         # 冷却期间"已经结算过的那次撞击"车速（更快的一击仍然算数）

var main: Node
var player: Node
var hq: Node
var car: CharacterBody3D
var cops: Array[Cop] = []
var crew := 1
var phase: int = Phase.DRIVE
var car_speed := 0.0
## 被玩家车撞出的额外速度（m/s）：与巡航标量分开存，叠加到车体速度上再按轮胎摩擦衰减。
## 直接加到 car_speed 会让警车瞬间获得几十 m/s 的巡航速度，一路"飞"出去几十米。
var car_knock := Vector3.ZERO
var stuck_t := 0.0
var water_t := 0.0     # 警车泡水计时（泡久了全员弃车）
var detour_t := 0.0     # 绕行剩余时间（倒车脱不了困时侧向绕路）
var detour_side := 1.0
var blocked_t := 0.0     # 实际位移远小于意图时的累计时长
var back_t := 0.0        # 倒车脱困剩余时间（三点掉头）
var car_hp := CAR_HP
var car_wrecked := false
var car_stolen := false    # 警车被玩家开走：本队弃车，继续步战

var bar_red: StandardMaterial3D
var bar_blue: StandardMaterial3D
var beacon_r: OmniLight3D
var beacon_b: OmniLight3D
var head_spots: Array[SpotLight3D] = []
var snd_engine: AudioStreamPlayer3D
var snd_siren: AudioStreamPlayer3D
var light_t := 0.0
var spawn_yaw := 999.0
var tactic := 0              # 0 正面 / 1 左翼 / 2 右翼 / 3 后方
var nav_pt := Vector3.ZERO
var nav_t := 0.0
var air_now := false         # 这一帧玩家是否在空中（飞行 / 直升机 / 楼顶）
var air_t := 0.0             # 对空检测节流

func setup(main_node: Node, spawn_pos: Vector3, crew_size := 1, hq_node: Node = null, yaw_override := 999.0, tactic_idx := 0) -> void:
	spawn_yaw = yaw_override
	tactic = tactic_idx
	main = main_node
	player = main.player_node
	hq = hq_node
	crew = maxi(1, crew_size)
	_build_car(spawn_pos)
	for i in crew:
		cops.append(_build_cop(i))
	_play_siren(true)
	_play_engine(true)

func _player_node() -> Node3D:
	if player == null:
		return null
	# 开直升机时玩家本体停在登机点，真正的目标是直升机
	if player.current_heli != null and is_instance_valid(player.current_heli):
		return player.current_heli
	if player.current_car != null:
		return player.current_car
	return player

## 玩家胸口位置：步行瞄上半身，开车瞄车体
func _player_chest() -> Vector3:
	var n := _player_node()
	if n == null:
		return Vector3.ZERO
	return n.global_position + Vector3(0.0, 1.1, 0.0)

func dist_to_player() -> float:
	var n := _player_node()
	if n == null:
		return 9999.0
	var best := 9999.0
	for c in cops:
		if c.alive:
			best = minf(best, n.global_position.distance_to(c.body.global_position))
	if phase == Phase.DRIVE or best > 9000.0:
		if car == null or not is_instance_valid(car):
			return best
		return n.global_position.distance_to(car.global_position)
	return best

func alive_cops() -> int:
	var n := 0
	for c in cops:
		if c.alive:
			n += 1
	return n

# ---------------------------------------------------------------- 对空判定
## 玩家脚下支撑面的高度（地面 / 桥面 / 楼顶）
func _player_ground_y() -> float:
	var n := _player_node()
	if n == null or main == null:
		return 0.0
	var space: PhysicsDirectSpaceState3D = main.get_world_3d().direct_space_state
	if space == null:
		return 0.0
	var from: Vector3 = n.global_position + Vector3.UP * 0.25
	var q := PhysicsRayQueryParameters3D.create(from, Vector3(from.x, -5.0, from.z))
	q.collision_mask = 1
	q.collide_with_areas = false
	if n is CollisionObject3D:
		q.exclude = [n.get_rid()]
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return 0.0
	return float(hit["position"].y)

## 玩家是否该按"空中目标"打：飞行模式、直升机、楼顶 / 天桥上都算
## 只对通缉中的玩家这么做，否则警察不会为一个不再被通缉的人抬枪
func is_air_target() -> bool:
	var n := _player_node()
	if n == null:
		return false
	if player != null and int(player.get("wanted")) <= 0:
		return false
	var gy := _player_ground_y()
	var gap: float = n.global_position.y - gy
	if gap > AIR_GAP:
		return true
	return gy > AIR_ROOF and gap < 2.0

func is_cleared() -> bool:
	return alive_cops() <= 0

## 供 trace_shot 排除的碰撞体（警察用球体判定，胶囊不能挡子弹）
func cop_rids() -> Array:
	var out: Array = []
	for c in cops:
		if c.alive and c.body != null:
			out.append(c.body.get_rid())
	if car != null:
		out.append(car.get_rid())
	return out

# ================================================================ 警车
func _build_car(spawn_pos: Vector3) -> void:
	car = CharacterBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1.86, 1.3, 4.4)
	cs.shape = box
	cs.position = Vector3(0.0, 0.72, 0.0)
	car.add_child(cs)

	var white := StandardMaterial3D.new()
	white.albedo_color = Color(0.93, 0.93, 0.95)
	white.metallic = 0.55
	white.roughness = 0.25
	var navy := StandardMaterial3D.new()
	navy.albedo_color = Color(0.09, 0.13, 0.30)
	navy.metallic = 0.5
	navy.roughness = 0.3
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.07, 0.10, 0.14)
	glass.metallic = 0.7
	glass.roughness = 0.1
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.07, 0.07, 0.08)
	dark.roughness = 0.9

	var body := Node3D.new()
	car.add_child(body)
	_part(body, Vector3(0.0, 0.62, 0.0), Vector3(1.86, 0.52, 4.4), white)
	_part(body, Vector3(0.0, 1.05, -0.15), Vector3(1.58, 0.5, 2.05), glass)
	_part(body, Vector3(0.0, 1.32, -0.15), Vector3(1.66, 0.1, 2.12), white)
	# 侧身蓝条（警用涂装）
	for sx in [-0.94, 0.94]:
		_part(body, Vector3(sx, 0.58, 0.0), Vector3(0.05, 0.26, 4.2), navy)
		_part(body, Vector3(sx * 0.84, 1.16, -0.15), Vector3(0.02, 0.34, 1.9), navy)
	# 前后灯条共用 Main 的共享材质（夜里自动点亮）
	var hl: Material = main.car_head_mat if main != null else null
	var tl: Material = main.car_tail_mat if main != null else null
	_part(body, Vector3(0.0, 0.66, 2.2), Vector3(1.5, 0.12, 0.05),
		hl if hl != null else white)
	_part(body, Vector3(0.0, 0.66, -2.2), Vector3(1.5, 0.1, 0.05),
		tl if tl != null else navy)
	for sx in [-0.99, 0.99]:
		_part(body, Vector3(sx, 1.05, 0.55), Vector3(0.18, 0.08, 0.1), navy)
	for sx in [-0.86, 0.86]:
		for sz in [-1.42, 1.42]:
			var w := MeshInstance3D.new()
			var wm := CylinderMesh.new()
			wm.top_radius = 0.36
			wm.bottom_radius = 0.36
			wm.height = 0.28
			wm.radial_segments = 12
			w.mesh = wm
			w.rotation.z = PI * 0.5
			w.position = Vector3(sx, 0.36, sz)
			w.material_override = dark
			body.add_child(w)

	# 车顶警灯：红蓝爆闪
	var bar_base := StandardMaterial3D.new()
	bar_base.albedo_color = Color(0.1, 0.1, 0.12)
	bar_base.roughness = 0.6
	_part(body, Vector3(0.0, 1.42, -0.15), Vector3(1.1, 0.08, 0.34), bar_base)
	bar_red = StandardMaterial3D.new()
	bar_red.albedo_color = Color(0.75, 0.06, 0.05)
	bar_red.emission_enabled = true
	bar_red.emission = Color(1.0, 0.1, 0.06)
	bar_red.emission_energy_multiplier = 2.5
	bar_blue = StandardMaterial3D.new()
	bar_blue.albedo_color = Color(0.05, 0.12, 0.75)
	bar_blue.emission_enabled = true
	bar_blue.emission = Color(0.12, 0.25, 1.0)
	bar_blue.emission_energy_multiplier = 0.2
	_part(body, Vector3(-0.26, 1.52, -0.15), Vector3(0.42, 0.13, 0.28), bar_red)
	_part(body, Vector3(0.26, 1.52, -0.15), Vector3(0.42, 0.13, 0.28), bar_blue)
	beacon_r = OmniLight3D.new()
	beacon_r.light_color = Color(1.0, 0.16, 0.1)
	beacon_r.omni_range = 15.0
	beacon_r.light_energy = 1.4
	beacon_r.shadow_enabled = false
	beacon_r.position = Vector3(-0.26, 1.9, -0.15)
	car.add_child(beacon_r)
	beacon_b = OmniLight3D.new()
	beacon_b.light_color = Color(0.2, 0.35, 1.0)
	beacon_b.omni_range = 15.0
	beacon_b.light_energy = 0.0
	beacon_b.shadow_enabled = false
	beacon_b.position = Vector3(0.26, 1.9, -0.15)
	car.add_child(beacon_b)

	# POLICE 标识（两侧车门）
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Arial", "Microsoft YaHei", "sans-serif"])
	for sx in [-0.97, 0.97]:
		var lb := Label3D.new()
		lb.text = "POLICE"
		lb.font = font
		lb.font_size = 44
		lb.pixel_size = 0.006
		lb.modulate = Color(0.1, 0.14, 0.35)
		lb.outline_size = 0
		lb.shaded = false
		lb.position = Vector3(sx, 0.78, 0.3)
		lb.rotation.y = -PI * 0.5 if sx < 0.0 else PI * 0.5
		body.add_child(lb)

	# 前照灯聚光灯：夜里由 Quality 的 night 状态驱动
	for sx in [-0.62, 0.62]:
		var sl := SpotLight3D.new()
		sl.position = Vector3(sx, 0.72, 2.1)
		sl.rotation_degrees = Vector3(-5.0, 0.0, 0.0)
		sl.light_color = Color(1.0, 0.95, 0.82)
		sl.light_energy = 0.0
		sl.spot_range = 38.0
		sl.spot_angle = 30.0
		sl.spot_attenuation = 0.85
		sl.shadow_enabled = false
		car.add_child(sl)
		head_spots.append(sl)

	car.position = spawn_pos
	if spawn_yaw < 900.0:
		car.rotation.y = spawn_yaw
	else:
		car.rotation.y = atan2(player.global_position.x - spawn_pos.x,
			player.global_position.z - spawn_pos.z) if player != null else 0.0
	car.add_to_group("police_car")
	car.set_meta("veh_kind", "police")
	car.set_meta("veh_mass", float(VehicleKit.spec("police")["mass"]))
	main.add_child(car)
	# 警车也能被火箭筒 / 手雷炸掉
	if main.has_method("_register_vehicle"):
		main._register_vehicle(car, car, CAR_HP, self)

	snd_engine = AudioStreamPlayer3D.new()
	snd_engine.stream = S_ENGINE
	snd_engine.volume_db = -14.0
	snd_engine.max_distance = 70.0
	snd_engine.unit_size = 10.0
	if S_ENGINE is AudioStreamWAV:
		var ew := S_ENGINE as AudioStreamWAV
		ew.loop_mode = AudioStreamWAV.LOOP_FORWARD
		ew.loop_begin = 0
		ew.loop_end = int(ew.data.size() / 2.0)
	car.add_child(snd_engine)

	snd_siren = AudioStreamPlayer3D.new()
	snd_siren.stream = S_SIREN
	snd_siren.volume_db = -5.0
	# 警笛要能从远处听见：增援警车从 130m 外开来，
	# unit_size / max_distance 拉大，远处也能听到警笛逼近
	snd_siren.max_distance = 420.0
	snd_siren.unit_size = 42.0
	if S_SIREN is AudioStreamWAV:
		var sw := S_SIREN as AudioStreamWAV
		sw.loop_mode = AudioStreamWAV.LOOP_FORWARD
		sw.loop_begin = 0
		sw.loop_end = int(sw.data.size() / 2.0)
	car.add_child(snd_siren)

func _part(parent: Node3D, pos: Vector3, size: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)

## 警车驾驶：一直咬住玩家。卡住先倒车，倒不出来就侧向绕行，远距绝不下车
## 网格路网导航：直线被楼挡住时先拐到最近的路口，避免一头顶在楼上
func _nearest_road(v: float) -> float:
	if main == null or not main.has_method("road_at"):
		return v
	var roads := [-560.0, -480.0, -400.0, -320.0, -160.0, -80.0, 0.0,
		80.0, 160.0, 320.0, 400.0, 480.0, 560.0]
	var best := v
	var bd := 9999.0
	for r in roads:
		if absf(r - v) < bd:
			bd = absf(r - v)
			best = r
	return best

func _clear_line(a: Vector3, b: Vector3) -> bool:
	if car == null:
		return true
	var space: PhysicsDirectSpaceState3D = car.get_world_3d().direct_space_state
	if space == null:
		return true
	var q := PhysicsRayQueryParameters3D.create(a + Vector3.UP * 1.1, b + Vector3.UP * 1.1)
	var ex: Array[RID] = [car.get_rid()]
	for n in get_tree().get_nodes_in_group("police_car"):
		if n is CollisionObject3D and n != car:
			ex.append(n.get_rid())
	q.exclude = ex
	return space.intersect_ray(q).is_empty()

func _nav_target(goal: Vector3) -> Vector3:
	if car == null:
		return goal
	var p: Vector3 = car.global_position
	# 目标先吸附到最近的道路：警车沿马路追，不横穿街区/人行道。
	# 只有直线无遮挡时才直接开过去，否则沿"当前路 → 目标路"的路口绕。
	var road_goal := _road_point(goal)
	if _clear_line(p, road_goal):
		return road_goal
	var rx := _nearest_road(p.x)
	var rz := _nearest_road(p.z)
	var gx := _nearest_road(road_goal.x)
	var gz := _nearest_road(road_goal.z)
	var cands := [
		Vector3(gx, 0.0, rz), Vector3(rx, 0.0, gz),
		Vector3(rx, 0.0, rz), Vector3(gx, 0.0, gz),
	]
	for w in cands:
		if p.distance_to(w) > 6.0 and _clear_line(p, w):
			return w
	return road_goal

## 把任意点吸附到最近的道路中线上（只沿一条轴），避免车开上草坪/人行道
func _road_point(p: Vector3) -> Vector3:
	var rx := _nearest_road(p.x)
	var rz := _nearest_road(p.z)
	if absf(p.x - rx) < absf(p.z - rz):
		return Vector3(rx, 0.0, p.z)
	return Vector3(p.x, 0.0, rz)

## 每辆车分一个方位接近，四辆车形成合围而不是全挤在玩家屁股后面
func _approach_point() -> Vector3:
	if air_now:
		return _air_station()
	var pc := _player_chest()
	var dirs := [Vector3(0.0, 0.0, 1.0), Vector3(-1.0, 0.0, 0.0),
		Vector3(1.0, 0.0, 0.0), Vector3(0.0, 0.0, -1.0)]
	var off: Vector3 = dirs[tactic % 4] * 15.0
	return pc + off

## 对空射击位：玩家地面投影附近、最靠近路网且不落水的路面点
## 警车停在这里，警察下车后就在车旁展开仰射
func _air_station() -> Vector3:
	var n := _player_node()
	if n == null:
		return Vector3.ZERO
	var p: Vector3 = n.global_position
	var gx := _nearest_road(p.x)
	var gz := _nearest_road(p.z)
	# 优先只贴一条轴（沿路可停），被水挡住时退回路口
	var cands := [Vector3(gx, 0.0, p.z), Vector3(p.x, 0.0, gz), Vector3(gx, 0.0, gz)]
	var best := Vector3(gx, 0.0, gz)
	var bd := 1.0e9
	for c in cands:
		if main != null and main.has_method("water_level_at") \
				and float(main.water_level_at(c)) > -900.0:
			continue
		var d := Vector2(c.x - p.x, c.z - p.z).length()
		if d < bd:
			bd = d
			best = c
	return best

## 对空射击位（警察个人）：以警车为基准左右展开，避免全挤成一堆
func _air_post(c: Cop) -> Vector3:
	if car == null or not is_instance_valid(car):
		return c.body.global_position
	var right: Vector3 = car.global_transform.basis.x
	var fwd: Vector3 = car.global_transform.basis.z
	var i := c.post_i
	var lateral := -4.5 if i % 2 == 0 else 4.5
	var along := -3.0 + float(i / 2) * 3.0
	var p: Vector3 = car.global_position + right * lateral + fwd * along
	p.y = car.global_position.y + 0.25
	return p

func _drive(delta: float) -> void:
	# 泡水：警车开进池塘后熄火缓沉，1.2 秒后全员弃车继续步战
	if main != null and main.has_method("in_pond") and main.in_pond(car.global_position, 0.3):
		water_t += delta
		car_speed = move_toward(car_speed, 0.0, 10.0 * delta)
		if car.velocity.y < -1.5:
			car.velocity.y = -1.5
		if water_t > 1.2:
			_exit_car()
			return
	else:
		water_t = 0.0

	# 路点每 0.6 秒重算一次，避免每帧抖动
	nav_t -= delta
	if nav_t <= 0.0 or nav_pt == Vector3.ZERO:
		nav_t = 0.6
		nav_pt = _nav_target(_approach_point())
	var target := nav_pt
	var to := target - car.global_position
	to.y = 0.0
	var dist := to.length()
	var want_yaw := atan2(to.x, to.z)
	# 下车判定仍按到玩家的距离
	var dist_p: float = car.global_position.distance_to(_player_chest())
	# 对空：车要停在玩家地面投影附近的路面上，人下车仰射
	var station_d := dist
	if air_now:
		station_d = Vector2(car.global_position.x - _air_station().x,
			car.global_position.z - _air_station().z).length()

	# 绕行中：朝目标侧前方 55° 的临时路点开，绕开障碍
	if detour_t > 0.0:
		detour_t -= delta
		want_yaw += detour_side * 0.95

	var diff := wrapf(want_yaw - car.rotation.y, -PI, PI)

	# 预判避让：前方被停着的车 / 路灯 / 路缘挡住时先往空的一侧偏，而不是撞上去再倒车
	var free_c := 18.0
	var free_l := 18.0
	var free_r := 18.0
	if absf(car_speed) > 1.6:
		free_c = _scan_ahead(0.0)
		if free_c < 17.0:
			free_l = _scan_ahead(-0.45)
			free_r = _scan_ahead(0.45)
			var bias := 0.0
			if free_l > free_r + 0.8:
				bias = -0.6
			elif free_r > free_l + 0.8:
				bias = 0.6
			else:
				bias = detour_side * 0.55
			want_yaw += bias * clampf((16.0 - free_c) / 10.0, 0.0, 1.0)
			diff = wrapf(want_yaw - car.rotation.y, -PI, PI)
			if free_c < 4.0:
				# 正前方太近：减速让一点，同时把方向盘打满
				diff = clampf(diff, -1.2, 1.2)

	var target_speed := CAR_TOP
	if detour_t > 0.0:
		target_speed = minf(target_speed, 16.0)
	if dist < 32.0:
		target_speed = clampf((dist - 8.0) * 1.6, 0.0, CAR_TOP)
	if absf(diff) > 2.2:
		target_speed = minf(target_speed, 6.0)
	if free_c < 4.0:
		target_speed = minf(target_speed, 4.0)
	elif free_c < 8.0:
		target_speed = minf(target_speed, 8.0)
	elif free_c < 13.0:
		target_speed = minf(target_speed, 14.0)

	var rev := false
	# 对空时车是来"停车"的，快到射击位就别再当卡住处理，否则会自己倒车
	var parking := air_now and station_d < AIR_PARK + 4.0
	if absf(car_speed) < 1.3 and dist_p > EXIT_DIST and not parking:
		stuck_t += delta
		if stuck_t > 1.6 and stuck_t < 3.1:
			rev = true
		if stuck_t > 4.6:
			if (air_now and station_d < 55.0) or (not air_now and dist_p < CAR_STUCK_EXIT_DIST):
				# 离玩家 / 射击位够近：下车步战才有意义
				_exit_car()
				return
			# 离得远：绝不下车（步行追不上），倒车 + 绕行继续追
			stuck_t = 0.0
			detour_t = 3.0
			detour_side = 1.0 if randf() < 0.5 else -1.0
	else:
		stuck_t = maxf(0.0, stuck_t - delta * 2.0)

	if back_t > 0.0:
		# 脱困倒车：边倒边反打方向（三点掉头）
		back_t -= delta
		car_speed = move_toward(car_speed, -5.5, CAR_BRAKE * delta)
		car.rotation.y -= signf(diff) * 1.7 * delta
		rev = false
	elif rev:
		car_speed = move_toward(car_speed, -7.0, CAR_BRAKE * delta)
		car.rotation.y -= signf(diff) * 1.3 * delta
	else:
		car_speed = move_toward(car_speed, target_speed,
			(CAR_ACCEL if target_speed > car_speed else CAR_BRAKE) * delta)
		var rate := 1.75 * clampf(absf(car_speed) / 9.0, 0.22, 1.0)
		car.rotation.y += clampf(diff, -rate * delta, rate * delta)

	# 前方是水面（河岸没有护栏）→ 收油停住，别把警车直接开进护城河。
	# 桥面上（y≈4.8）不拦：那里本来就"平面在河上"。
	if main != null and main.has_method("over_water_xz") and absf(car_speed) > 0.5 \
			and car.global_position.y < 1.0:
		var ahead := car.global_position \
			+ car.global_transform.basis.z * signf(car_speed) * 3.2
		if bool(main.call("over_water_xz", ahead)):
			car_speed = move_toward(car_speed, 0.0, CAR_BRAKE * delta)

	car.velocity = car.global_transform.basis.z * car_speed + car_knock
	car_knock = car_knock.move_toward(Vector3.ZERO, KNOCK_DECEL * delta)
	car.velocity.y -= 24.0 * delta
	if car.is_on_floor():
		car.velocity.y = -0.5
	var pos_before: Vector3 = car.global_position
	car.move_and_slide()
	var moved: float = Vector2(car.global_position.x - pos_before.x, car.global_position.z - pos_before.z).length()
	_car_step()

	# 顶住障碍：指令速度很大但实际没挪动 → 立刻倒车并反向绕行
	if absf(car_speed) > 3.0 and moved < absf(car_speed) * delta * 0.35:
		blocked_t += delta
	else:
		blocked_t = maxf(0.0, blocked_t - delta * 1.5)
	if blocked_t > 0.5 and back_t <= 0.0:
		blocked_t = 0.0
		back_t = 0.9
		detour_t = 2.6
		detour_side = -1.0 if free_l > free_r else 1.0

	if snd_engine != null:
		var ratio := clampf(absf(car_speed) / CAR_TOP, 0.0, 1.0)
		snd_engine.pitch_scale = 0.8 + ratio * 1.25

	# 对空：在玩家地面投影旁的路面停稳，全员下车仰射
	if air_now:
		if station_d < AIR_PARK and absf(car_speed) < 4.0:
			_exit_car()
		return

	# 只有玩家停下来（步行 / 车速低于 5）才下车围上去；玩家开车跑就继续咬住
	var player_slow := true
	if player != null and player.current_car != null:
		player_slow = absf(float(player.current_car.speed)) < 5.0
	if dist_p < EXIT_DIST and absf(car_speed) < 5.0 and player_slow:
		_exit_car()

## 车轮上矮台阶（路缘 / 草坪）
## 沿车头方向（含偏移角）打一条 9m 射线，返回前方空余距离
func _scan_ahead(angle: float) -> float:
	if car == null:
		return 9.0
	var space := car.get_world_3d().direct_space_state
	if space == null:
		return 9.0
	var from: Vector3 = car.global_position + Vector3(0.0, 0.9, 0.0)
	var a: float = car.rotation.y + angle
	var dir := Vector3(sin(a), 0.0, cos(a))
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * 18.0)
	var ex: Array[RID] = [car.get_rid()]
	for n in get_tree().get_nodes_in_group("police_car"):
		if n is CollisionObject3D and n != car:
			ex.append(n.get_rid())
	q.exclude = ex
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return 18.0
	return from.distance_to(hit["position"])

func _car_step() -> void:
	if not car.is_on_floor():
		return
	var wish := Vector3(car.velocity.x, 0.0, car.velocity.z)
	if wish.length() < 0.5:
		return
	var probe := wish.normalized() * 0.9
	if not car.test_move(car.global_transform, probe):
		return
	var up := Vector3.UP * 0.2
	if car.test_move(car.global_transform, up):
		return
	if car.test_move(car.global_transform.translated(up), probe):
		return
	car.global_position += up + probe

## 全车下车：四人分别从左右两侧落到地面，面朝玩家
func _exit_car() -> void:
	phase = Phase.FOOT
	stuck_t = 0.0
	detour_t = 0.0
	var spots := [
		Vector3(-2.15, 0.0, 0.85), Vector3(2.15, 0.0, 0.85),
		Vector3(-2.15, 0.0, -0.9), Vector3(2.15, 0.0, -0.9),
	]
	# 对空下车时在车旁展开得更开，四人形成一个小扇形射界
	if air_now:
		spots = [
			Vector3(-4.6, 0.0, 1.2), Vector3(4.6, 0.0, 1.2),
			Vector3(-4.2, 0.0, -2.2), Vector3(4.2, 0.0, -2.2),
		]
	for i in cops.size():
		var c := cops[i]
		if not c.alive:
			continue
		c.role = i % 3    # 0 突击 / 1 侧翼 / 2 远压
		c.side = 1.0 if i % 2 == 0 else -1.0
		c.acquire_t = randf_range(0.45, 0.95)   # 下车先找目标，不立刻开火
		c.settle = 1.0
		c.post_t = 0.0
		c.post_i = i
		c.boarding = false   # 上次回车标记必须清掉，否则下车瞬间又被判定"全员在车上"
		var off: Vector3 = spots[i % spots.size()]
		var gp: Vector3 = car.global_transform * off
		gp.y = car.global_position.y + 0.45
		c.body.global_position = gp
		c.body.visible = true
		c.body.velocity = Vector3.ZERO
		var to := _player_chest() - gp
		to.y = 0.0
		if to.length() > 0.01:
			c.body.rotation.y = atan2(to.x, to.z)
		# 姿态：双手持枪
		c.torso.rotation.x = 0.0
		c.head.rotation.x = 0.0
		c.gun.rotation.x = 0.0
		c.shoulder_r.rotation.x = -1.25
		c.elbow_r.rotation.x = -0.35
		c.shoulder_l.rotation.x = -1.35
		c.elbow_l.rotation.x = -0.55
		c.burst_cd = 1.0 + float(i) * 0.45
	_play_siren(false)
	_play_engine(false)
	_offer_car()

## 下车后警车就停在路边 → 登记成可被玩家驾驶的车（F 上车）
func _offer_car() -> void:
	if car == null or not is_instance_valid(car) or car_wrecked:
		return
	if main == null or not main.has_method("register_parked_car"):
		return
	if main.has_method("in_pond") and main.in_pond(car.global_position, 0.3):
		return   # 泡在水里的警车不给开
	main.register_parked_car(car, Color(0.90, 0.91, 0.93), true, {}, "police", self)

## 全员跑回车上 → 注销可驾驶登记，避免玩家在追击途中把车"偷"了
func _withdraw_car() -> void:
	if car != null and is_instance_valid(car) and main != null \
			and main.has_method("unregister_parked_car"):
		main.unregister_parked_car(car)

## 玩家把警车开走了：本队弃车，剩下的人继续步行追击
func on_car_stolen() -> void:
	_play_siren(false)
	_play_engine(false)
	car_stolen = true
	car = null
	phase = Phase.FOOT
	# 警灯 / 警笛都挂在被开走的车上，这里必须断开引用，否则每帧访问已释放对象
	bar_red = null
	bar_blue = null
	beacon_r = null
	beacon_b = null
	head_spots.clear()
	snd_engine = null
	snd_siren = null

# ================================================================ 警察
func _build_cop(idx: int) -> Cop:
	var c := Cop.new()
	c.body = CharacterBody3D.new()
	# 只跟世界 + 同伴相撞：载具（mask 1|2）撞过来时不把车顶停（见 BODY_LAYER 注释）
	c.body.collision_layer = BODY_LAYER
	c.body.collision_mask = 1 | BODY_LAYER
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.32
	cap.height = 1.7
	cs.shape = cap
	cs.position = Vector3(0.0, 0.85, 0.0)
	c.body.add_child(cs)

	var navy := StandardMaterial3D.new()
	navy.albedo_color = Color(0.12, 0.16, 0.28)
	navy.roughness = 0.85
	var navy_d := StandardMaterial3D.new()
	navy_d.albedo_color = Color(0.09, 0.11, 0.19)
	navy_d.roughness = 0.9
	var vest := StandardMaterial3D.new()
	vest.albedo_color = Color(0.07, 0.08, 0.10)
	vest.roughness = 0.95
	var skin := StandardMaterial3D.new()
	skin.albedo_color = Color(0.86, 0.71, 0.57)
	skin.roughness = 0.75
	var shoe := StandardMaterial3D.new()
	shoe.albedo_color = Color(0.08, 0.08, 0.09)
	shoe.roughness = 0.7
	var gold := StandardMaterial3D.new()
	gold.albedo_color = Color(0.85, 0.68, 0.25)
	gold.metallic = 0.9
	gold.roughness = 0.3

	c.model = Node3D.new()
	c.body.add_child(c.model)
	# 模型正面朝 +Z（与行人一致）：鞋尖在 +Z
	#
	# 上身挂在一个腰部枢轴（y=0.90）上，对空仰射时整段上身向后仰；
	# 头再单独挂在颈部枢轴，可以继续抬头看天。腿留在 model 上不跟着仰。
	c.torso = Node3D.new()
	c.torso.position = Vector3(0.0, 0.90, 0.0)
	c.model.add_child(c.torso)
	_part(c.torso, Vector3(0.0, 0.42, 0.0), Vector3(0.40, 0.30, 0.24), navy)
	_part(c.torso, Vector3(0.0, 0.34, 0.0), Vector3(0.42, 0.14, 0.26), vest)
	_part(c.torso, Vector3(0.0, 0.15, 0.0), Vector3(0.33, 0.26, 0.20), navy)
	_part(c.torso, Vector3(0.0, 0.0, 0.0), Vector3(0.32, 0.10, 0.21), navy_d)
	_part(c.torso, Vector3(0.0, 0.68, 0.0), Vector3(0.10, 0.09, 0.09), skin)

	c.head = Node3D.new()
	c.head.position = Vector3(0.0, 0.70, 0.0)
	c.torso.add_child(c.head)
	var head := MeshInstance3D.new()
	var hs := SphereMesh.new()
	hs.radius = 0.105
	hs.height = 0.21
	hs.radial_segments = 12
	hs.rings = 8
	head.mesh = hs
	head.position = Vector3.ZERO
	head.material_override = skin
	c.head.add_child(head)
	# 警帽 + 帽檐 + 帽徽
	_part(c.head, Vector3(0.0, 0.10, 0.0), Vector3(0.21, 0.08, 0.22), navy_d)
	_part(c.head, Vector3(0.0, 0.065, 0.13), Vector3(0.19, 0.02, 0.08), navy_d)
	_part(c.head, Vector3(0.0, 0.115, 0.10), Vector3(0.035, 0.035, 0.02), gold)

	for sx in [-1.0, 1.0]:
		var sh := Node3D.new()
		sh.name = "shoulder_l" if sx < 0.0 else "shoulder_r"
		sh.position = Vector3(sx * 0.25, 0.50, 0.0)
		c.torso.add_child(sh)
		if sx < 0.0:
			c.shoulder_l = sh
		else:
			c.shoulder_r = sh
		_part(sh, Vector3(0.0, -0.15, 0.0), Vector3(0.11, 0.30, 0.12), navy)
		var el := Node3D.new()
		el.name = "elbow_l" if sx < 0.0 else "elbow_r"
		el.position = Vector3(0.0, -0.30, 0.0)
		sh.add_child(el)
		if sx < 0.0:
			c.elbow_l = el
		else:
			c.elbow_r = el
		_part(el, Vector3(0.0, -0.14, 0.0), Vector3(0.10, 0.28, 0.11), navy)
		_part(el, Vector3(0.0, -0.30, 0.0), Vector3(0.09, 0.10, 0.10), skin)

	for sx in [-1.0, 1.0]:
		var hp2 := Node3D.new()
		hp2.name = "hip_l" if sx < 0.0 else "hip_r"
		hp2.position = Vector3(sx * 0.10, 0.90, 0.0)
		c.model.add_child(hp2)
		_part(hp2, Vector3(0.0, -0.22, 0.0), Vector3(0.15, 0.44, 0.17), navy_d)
		var kn := Node3D.new()
		kn.name = "knee_l" if sx < 0.0 else "knee_r"
		kn.position = Vector3(0.0, -0.44, 0.0)
		hp2.add_child(kn)
		_part(kn, Vector3(0.0, -0.21, 0.0), Vector3(0.13, 0.42, 0.15), navy_d)
		_part(kn, Vector3(0.0, -0.43, 0.04), Vector3(0.13, 0.07, 0.24), shoe)

	# MP5（复用武器库模型，模型枪口朝 -Z，转身 PI 使其指向模型正面 +Z）
	c.gun = Node3D.new()
	c.gun.position = Vector3(0.06, 0.34, 0.24)
	c.gun.rotation.y = PI
	c.torso.add_child(c.gun)
	c.gun.add_child(Weapons.build_model("smg", 1.0))

	c.muzzle = OmniLight3D.new()
	c.muzzle.light_color = Color(1.0, 0.86, 0.55)
	c.muzzle.omni_range = 7.0
	c.muzzle.light_energy = 0.0
	c.muzzle.position = Vector3(0.0, 0.036, -0.40)
	c.gun.add_child(c.muzzle)

	c.snd = AudioStreamPlayer3D.new()
	c.snd.stream = S_SMG
	c.snd.volume_db = -3.0
	c.snd.max_distance = 120.0
	c.snd.unit_size = 14.0
	c.body.add_child(c.snd)

	main.add_child(c.body)
	# 未下车时藏在车底下方（不可见、不参与判定）
	c.body.global_position = Vector3(0.0, -60.0, 0.0)
	c.body.visible = false
	return c

## 步行追击 + 点射
func _on_foot(delta: float) -> void:
	var target := _player_chest()
	for c in cops:
		if not c.alive:
			continue
		_cop_think(c, target, delta)

func _cop_think(c: Cop, target: Vector3, delta: float) -> void:
	# 兜底：掉到地图下面 / 泡在河里 → 先拉回地面 / 最近的岸
	_cop_safety(c)
	# 被车撞翻：只翻滚滑行，不瞄准不开枪
	if c.stun > 0.0:
		_cop_tumble(c, delta)
		return
	var to := target - c.body.global_position
	to.y = 0.0
	var dist := to.length()
	var dist3 := target.distance_to(c.body.global_position)

	# 被拉开太远（>55m）：步行追不上了，跑回警车重新开车追
	var car_ok := car != null and is_instance_valid(car) and not car_wrecked
	if car_ok and main != null and main.has_method("in_pond") \
			and main.in_pond(car.global_position, 0.3):
		car_ok = false   # 车已泡水，别再往回跑
	var run_to_car := false
	var to_car := Vector3.ZERO
	# 空中目标：按三维距离判断（玩家飞到 100m 高，车都追不上就回车上）
	var too_far := dist > REENTER_DIST or (air_now and dist3 > AIR_FOLLOW)
	if car_ok and too_far:
		to_car = car.global_position - c.body.global_position
		to_car.y = 0.0
		run_to_car = true
		if to_car.length() < 3.6:
			_stow_cop(c)
			return

	# 空中目标且不用回车：在车旁射击位仰射
	if air_now and not run_to_car:
		_cop_air(c, target, dist3, delta)
		return

	var chase := to_car if run_to_car else to
	var want := Vector3.ZERO
	if run_to_car:
		want = chase.normalized() * (COP_RUN * 1.3)   # 冲刺回车
	else:
		# ---- 战术走位：绝不停在原地 ----
		# 每人一个战术站位点：
		#   突击 → 往玩家身上收，压到 8~12m
		#   侧翼 → 绕玩家做圆弧（同队左右分开），持续换角度逼玩家转枪
		#   远压 → 在 15~21m 的弧线上换枪位，长点射压制
		# 节奏是"冲刺换枪位 → 站住打一轮（0.6~1.1s）→ 再换"，不是一路小跑，
		# 也不会像旧版那样钉在一个点上不动。
		c.post_t -= delta
		var at_post := c.body.global_position.distance_to(c.post) < 1.1
		if at_post and not c.hold_done:
			c.hold_done = true
			c.hold_t = randf_range(0.6, 1.1)
		if c.hold_t > 0.0:
			c.hold_t -= delta
			want = Vector3.ZERO
		elif c.post_t <= 0.0 or at_post:
			c.post = _pick_post(c, target)
			c.post_t = randf_range(3.0, 4.5)   # 留足跑位时间，别半路又改点
			c.hold_done = false
			c.last_pos = c.body.global_position
			c.stuck_t = 0.0
		var to_post := c.post - c.body.global_position
		to_post.y = 0.0
		if c.hold_t <= 0.0 and to_post.length() > 0.5:
			var pace := 0.85
			if c.role == 0:
				pace = 0.98      # 突击组贴得最紧
			elif c.role == 2:
				pace = 0.7       # 远压组不冲刺，但要在换位窗口内走到枪位
			want = to_post.normalized() * COP_RUN * pace
	# 不许下水：下一步会踏进护城河 / 池塘就沿岸切向绕；两侧都不行就站住开枪
	if want.length() > 0.5 and _is_water(c.body.global_position + want.normalized() * 1.5):
		var tangent := Vector3(-want.z, 0.0, want.x).normalized()
		if not _is_water(c.body.global_position + tangent * 1.6):
			want = tangent * want.length()
		elif not _is_water(c.body.global_position - tangent * 1.6):
			want = -tangent * want.length()
		else:
			want = Vector3.ZERO
	c.body.velocity.x = move_toward(c.body.velocity.x, want.x, 22.0 * delta)
	c.body.velocity.z = move_toward(c.body.velocity.z, want.z, 22.0 * delta)
	c.body.velocity.y -= 24.0 * delta
	if c.body.is_on_floor() and c.body.velocity.y < 0.0:
		c.body.velocity.y = -0.5
	c.body.move_and_slide()
	_cop_step(c)

	# 卡住检测：想走却几乎没位移（墙角 / 车头 / 护栏），立刻改选侧向站位
	if want.length() > 1.0 and c.body.global_position.distance_to(c.last_pos) < 0.02:
		c.stuck_t += delta
	else:
		c.stuck_t = maxf(0.0, c.stuck_t - delta * 2.0)
	if c.stuck_t > 0.55:
		c.stuck_t = 0.0
		c.post = _pick_post(c, target, c.side * 1.15)
		c.post_t = randf_range(1.0, 1.8)
	c.last_pos = c.body.global_position

	# 面向追击方向（或移动方向）
	var face := chase if chase.length() > 2.0 else Vector3(c.body.velocity.x, 0.0, c.body.velocity.z)
	if face.length() > 0.05:
		c.body.rotation.y = lerp_angle(c.body.rotation.y, atan2(face.x, face.z), minf(1.0, 10.0 * delta))

	# 跑动摆腿
	_cop_legs(c, delta)
	# 落地目标：上身回正、枪口放平（从仰射切回来时平滑过渡）
	_pose_ground(c, delta)

	# 枪口灯衰减
	if c.flash > 0.0:
		c.flash -= delta
		c.muzzle.light_energy = maxf(0.0, c.flash / 0.05) * 3.0
	else:
		c.muzzle.light_energy = 0.0

	# 开火：回车途中不开火
	if run_to_car:
		return
	c.burst_cd -= delta
	c.shot_cd -= delta
	c.settle = maxf(0.0, c.settle - delta * 0.45)   # 越打越稳：刚交火最飘
	if c.burst_left <= 0 and c.burst_cd <= 0.0 and dist <= FIRE_RANGE and _los_clear(c, dist):
		# 发现玩家后先抬枪瞄准（0.45~0.95s），不是一照面就锁头
		if c.acquire_t > 0.0:
			c.acquire_t -= delta
		else:
			# 分工开火：突击短点射压近，侧翼边走边打，远压长点射封走位
			if c.role == 2:
				c.burst_left = BURST_N + 4
				c.burst_cd = BURST_CD + 0.6
			elif c.role == 1:
				c.burst_left = BURST_N + 1
				c.burst_cd = BURST_CD + 0.15
			else:
				c.burst_left = BURST_N
				c.burst_cd = BURST_CD + randf_range(-0.15, 0.3)
	if c.burst_left > 0 and c.shot_cd <= 0.0:
		c.shot_cd = SHOT_CD
		c.burst_left -= 1
		_fire_shot(c)

## 空中目标：走到车旁的射击位 → 仰头抬枪 → 对空点射
func _cop_air(c: Cop, target: Vector3, dist3: float, delta: float) -> void:
	var post := _air_post(c)
	var to_post := post - c.body.global_position
	to_post.y = 0.0
	var dp := to_post.length()
	var want := Vector3.ZERO
	if dp > 1.4:
		want = to_post.normalized() * minf(COP_RUN, 1.6 + dp * 1.4)
	c.body.velocity.x = move_toward(c.body.velocity.x, want.x, 22.0 * delta)
	c.body.velocity.z = move_toward(c.body.velocity.z, want.z, 22.0 * delta)
	c.body.velocity.y -= 24.0 * delta
	if c.body.is_on_floor() and c.body.velocity.y < 0.0:
		c.body.velocity.y = -0.5
	c.body.move_and_slide()
	_cop_step(c)

	# 水平朝玩家（人抬头的同时脚下也要转过去）
	var face := target - c.body.global_position
	face.y = 0.0
	if face.length() > 0.5:
		c.body.rotation.y = lerp_angle(c.body.rotation.y, atan2(face.x, face.z), minf(1.0, 12.0 * delta))
	_cop_legs(c, delta)

	# 仰角：从胸口到玩家的实际俯仰，抬枪 + 后仰 + 抬头三处一起给
	var from: Vector3 = c.body.global_position + Vector3(0.0, 1.24, 0.0)
	var dy: float = maxf(target.y - from.y, 0.0)
	var horiz := maxf(Vector2(target.x - from.x, target.z - from.z).length(), 0.4)
	var elev := clampf(atan2(dy, horiz), -0.2, 1.45)
	var lean := clampf(0.10 + elev * 0.30, 0.0, 0.58)
	_pose_air(c, elev, lean, delta)

	if c.flash > 0.0:
		c.flash -= delta
		c.muzzle.light_energy = maxf(0.0, c.flash / 0.05) * 3.0
	else:
		c.muzzle.light_energy = 0.0

	c.burst_cd -= delta
	c.shot_cd -= delta
	if dist3 > AIR_RANGE or not _los_clear(c, dist3):
		return
	if c.burst_left <= 0 and c.burst_cd <= 0.0:
		c.burst_left = AIR_BURST
		c.burst_cd = AIR_BURST_CD + randf_range(-0.2, 0.35)
	if c.burst_left > 0 and c.shot_cd <= 0.0:
		c.shot_cd = SHOT_CD
		c.burst_left -= 1
		_fire_shot(c, true)

## 腿：跑动摆腿（上身在 torso 上，不跟着腿动）
func _cop_legs(c: Cop, delta: float) -> void:
	var spd := Vector2(c.body.velocity.x, c.body.velocity.z).length()
	if spd > 0.4:
		c.run_phase += delta * (6.0 + spd * 0.9)
	var sw := sin(c.run_phase) * clampf(spd / COP_RUN, 0.0, 1.0)
	c.model.get_node("hip_l").rotation.x = sw * 0.55
	c.model.get_node("hip_r").rotation.x = -sw * 0.55
	c.model.get_node("hip_l/knee_l").rotation.x = maxf(0.0, -sw) * 0.8
	c.model.get_node("hip_r/knee_r").rotation.x = maxf(0.0, sw) * 0.8

## 地面射击姿态：双手平端 MP5
func _pose_ground(c: Cop, delta: float) -> void:
	var k := minf(1.0, 8.0 * delta)
	c.torso.rotation.x = lerp_angle(c.torso.rotation.x, 0.0, k)
	c.head.rotation.x = lerp_angle(c.head.rotation.x, 0.0, k)
	c.gun.rotation.x = lerp_angle(c.gun.rotation.x, 0.0, k)
	c.shoulder_r.rotation.x = lerp_angle(c.shoulder_r.rotation.x, -1.25, k)
	c.elbow_r.rotation.x = lerp_angle(c.elbow_r.rotation.x, -0.35, k)
	c.shoulder_l.rotation.x = lerp_angle(c.shoulder_l.rotation.x, -1.35, k)
	c.elbow_l.rotation.x = lerp_angle(c.elbow_l.rotation.x, -0.55, k)

## 对空射击姿态：上身后仰 · 头抬起 · 枪口指向天上的目标
## gun 是 torso 的子节点，世界仰角 ≈ torso(-lean) + gun(+elev-lean)，所以这里减掉 lean
func _pose_air(c: Cop, elev: float, lean: float, delta: float) -> void:
	var k := minf(1.0, 10.0 * delta)
	c.torso.rotation.x = lerp_angle(c.torso.rotation.x, -lean, k)
	c.head.rotation.x = lerp_angle(c.head.rotation.x, -clampf(elev * 0.55, 0.0, 0.85), k)
	c.gun.rotation.x = lerp_angle(c.gun.rotation.x, clampf(elev - lean, -0.35, 1.5), k)
	var arm := clampf(elev, 0.0, 1.4)
	c.shoulder_r.rotation.x = lerp_angle(c.shoulder_r.rotation.x, -1.25 - arm * 0.85, k)
	c.elbow_r.rotation.x = lerp_angle(c.elbow_r.rotation.x, -0.35 + arm * 0.1, k)
	c.shoulder_l.rotation.x = lerp_angle(c.shoulder_l.rotation.x, -1.35 - arm * 0.8, k)
	c.elbow_l.rotation.x = lerp_angle(c.elbow_l.rotation.x, -0.55 + arm * 0.1, k)

## 藏回车底：等待全员到齐后重新开车
func _stow_cop(c: Cop) -> void:
	c.boarding = true
	c.body.visible = false
	c.body.velocity = Vector3.ZERO
	c.body.global_position = Vector3(0.0, -60.0, 0.0)
	c.torso.rotation.x = 0.0
	c.head.rotation.x = 0.0
	c.gun.rotation.x = 0.0

func _all_boarded() -> bool:
	for c in cops:
		if c.alive and not c.boarding:
			return false
	return true

## 全员上车：切回驾驶阶段，警笛重响，继续追击
func _board_car() -> void:
	if car == null or not is_instance_valid(car):
		return   # 车已经被玩家开走，全员继续步战
	phase = Phase.DRIVE
	stuck_t = 0.0
	detour_t = 0.0
	_withdraw_car()
	_play_siren(true)
	_play_engine(true)

## 视线：警帽到玩家胸口打一条射线（排除自己 / 警车 / 玩家本体）
## 容差只有 0.18m：玩家贴着墙站就是真的打不到，不会"隔墙锁人"。
func _los_clear(c: Cop, _dist: float) -> bool:
	var from := c.body.global_position + Vector3(0.0, 1.55, 0.0)
	var to := _player_chest()
	var ex: Array = _squad_rids()
	if car != null and is_instance_valid(car):
		ex.append(car.get_rid())
	# 玩家本体 / 载具不算墙：仰射时射线几乎垂直穿过玩家胶囊
	if player != null:
		ex.append(player.get_rid())
		if player.current_car != null:
			ex.append(player.current_car.get_rid())
		if player.current_heli != null and is_instance_valid(player.current_heli):
			ex.append(player.current_heli.get_rid())
	if main != null and main.has_method("los_clear"):
		return bool(main.los_clear(from, to, ex, 0.18))
	return true

## 同队排除表：队友的身体不能当作"墙"，
## 否则选枪位 / 判断射界时会被自己人挡住，站位被一路收缩到玩家脸上
func _squad_rids(extra: Array = []) -> Array:
	var ex: Array = extra.duplicate()
	for o in cops:
		if o.alive and o.body != null and is_instance_valid(o.body):
			ex.append(o.body.get_rid())
	return ex

## 战术站位点：按角色选距离与角度，且必须能看见玩家（别选到墙后）
## 方位基准是"玩家 → 自己"，站位只会落在自己这一侧：
## 旧版拿"自己 → 玩家"的方位再加半径，等于每次都把点选到玩家背后，
## 警察会径直穿过玩家跑过去，看起来像原地打转 / 贴脸抖。
func _pick_post(c: Cop, target: Vector3, extra_ang := 0.0) -> Vector3:
	var stand := 6.2
	var sweep := 0.4
	var min_r := 4.2
	var max_r := 24.0
	match c.role:
		0:
			stand = 9.5      # 突击：压到 8~12m，不贴脸
			sweep = 0.45
			min_r = 8.0
		1:
			stand = 13.5     # 侧翼：中距离横切，逼玩家转枪
			sweep = 1.1
			min_r = 11.0
		2:
			stand = 19.0     # 远压：弧线换枪位，长点射封走位
			sweep = 0.42
			min_r = 15.0
	var away := c.body.global_position - target
	away.y = 0.0
	var base := atan2(away.x, away.z) if away.length() > 0.6 else 0.0
	var ang := base + c.side * sweep * randf_range(0.65, 1.0) + extra_ang
	var r := clampf(stand + randf_range(-1.4, 2.4), min_r, max_r)
	var y := c.body.global_position.y + 0.1
	var p := target + Vector3(sin(ang) * r, 0.0, cos(ang) * r)
	p.y = y
	var ex: Array = _squad_rids()
	if car != null and is_instance_valid(car):
		ex.append(car.get_rid())
	for k in 5:
		if main != null and main.has_method("los_clear") \
				and not bool(main.los_clear(p + Vector3(0.0, 1.5, 0.0), target, ex, 0.25)):
			ang -= c.side * 0.26
			r = clampf(r - 1.6, min_r, max_r)
			p = target + Vector3(sin(ang) * r, 0.0, cos(ang) * r)
			p.y = y
		else:
			break
	# 河面上不设枪位：转到陆地那一侧去
	for k in 4:
		if not _is_water(p):
			break
		ang -= c.side * 0.35
		r = clampf(r - 1.4, min_r, max_r)
		p = target + Vector3(sin(ang) * r, 0.0, cos(ang) * r)
		p.y = y
	return p

func _fire_shot(c: Cop, air := false) -> void:
	var origin: Vector3 = c.gun.to_global(Vector3(0.0, 0.036, -0.375))
	var target := _player_chest()
	var dir := (target - origin).normalized()
	var dist := origin.distance_to(target)
	if air:
		# 对空：目标小、距离远，弹道收紧，但高度越高越飘
		var mul := clampf(0.75 + dist / 130.0, 0.75, 1.35) * (1.0 + c.settle * 0.5)
		dir = (dir + Vector3(randf_range(-1.0, 1.0), randf_range(-0.7, 0.7),
			randf_range(-1.0, 1.0)) * AIR_SPREAD * mul).normalized()
	else:
		# 距离越远枪法越差（贴脸准、远处飘）；再加上"人在动"的惩罚：
		# 玩家跑动/坐车 → 更难打中；警察自己在跑 → 枪口在晃；
		# settle 让刚交火的前两秒明显偏（不是一照面就锁头）
		var mul := clampf(0.8 + dist / 45.0, 0.8, 1.45)
		var pspd := 0.0
		if player != null and is_instance_valid(player):
			pspd = Vector2(player.velocity.x, player.velocity.z).length()
			if player.current_car != null:
				pspd = maxf(pspd, 12.0)
		var cspd := Vector2(c.body.velocity.x, c.body.velocity.z).length()
		var move_mul := 1.0
		move_mul += 0.40 * clampf(cspd / COP_RUN, 0.0, 1.0)
		move_mul += 0.55 * clampf(pspd / 16.0, 0.0, 1.0)
		move_mul += c.settle * 0.65
		dir = (dir + Vector3(randf_range(-1.0, 1.0), randf_range(-0.5, 0.5),
			randf_range(-1.0, 1.0)) * SPREAD * mul * move_mul).normalized()

	var ex: Array = [c.body.get_rid()]
	if car != null and is_instance_valid(car):
		ex.append(car.get_rid())
	if player.current_car != null:
		ex.append(player.current_car.get_rid())
	if player.current_heli != null and is_instance_valid(player.current_heli):
		ex.append(player.current_heli.get_rid())
	var res: Dictionary = main.trace_shot(origin, dir, ex)
	var endp: Vector3 = res["pos"]
	var d_stop := origin.distance_to(endp)

	# 玩家命中判定：射线到弹着点之前擦中玩家
	var to_t := target - origin
	var along := to_t.dot(dir)
	var hit_player := along > 0.5 and along < d_stop \
		and (to_t - dir * along).length() < 0.45
	if hit_player:
		endp = origin + dir * along

	main.tracer_fx(origin, endp)
	c.flash = 0.05
	if c.snd != null:
		c.snd.pitch_scale = randf_range(0.94, 1.1)
		c.snd.play()
	main.panic_near(c.body.global_position, 24.0)

	match str(res["kind"]):
		"ped":
			main.shot_ped(res["ped"], 22.0, dir, origin)   # 流弹伤及路人
		"prop":
			main.shot_prop(res["prop"], dir)
		"car":
			main.shot_car(res.get("veh"), 12.0, endp)
		"static":
			main.impact_fx(endp, res["normal"], false)
	if hit_player:
		var dmg := (AIR_DMG if air else COP_DMG) * (0.45 if player.current_car != null else 1.0)
		# 玩家开直升机时打在机体上，不扣玩家血
		player.take_damage_routed(dmg, 4.0)

## 警察上矮台阶
func _cop_step(c: Cop) -> void:
	if not c.body.is_on_floor():
		return
	var wish := Vector3(c.body.velocity.x, 0.0, c.body.velocity.z)
	if wish.length() < 0.3:
		return
	var probe := wish.normalized() * 0.35
	if not c.body.test_move(c.body.global_transform, probe):
		return
	var up := Vector3.UP * 0.3
	if c.body.test_move(c.body.global_transform, up):
		return
	if c.body.test_move(c.body.global_transform.translated(up), probe):
		return
	c.body.global_position += up + probe

# ================================================================ 伤害 / 结束
## 命中扫描：返回最近的一个警察（供 trace_shot 使用）
func scan_hit(origin: Vector3, dir: Vector3, max_d: float) -> Dictionary:
	var best := {}
	var best_d := max_d
	for i in cops.size():
		var c := cops[i]
		if not c.alive:
			continue
		# 竖直胶囊（脚 → 头顶）：头部/腿部都能打中，并给出部位倍率
		var body := HitBody.body_for(c.body.global_position, 1.0)
		var hb: Dictionary = HitBody.ray_hit(origin, dir, body, best_d)
		if hb.is_empty():
			continue
		best_d = float(hb["d"])
		var pt := HitBody.part_of(float(hb["y"]) - c.body.global_position.y, 1.0)
		best = {"d": best_d, "unit": self, "idx": i,
			"part": pt["part"], "mul": pt["mul"]}
	return best

## 命中某名警察：返回 true 表示这一枪把他击倒了
func hit_cop(idx: int, dmg: float) -> bool:
	if idx < 0 or idx >= cops.size():
		return false
	var c := cops[idx]
	if not c.alive:
		return false
	c.hp -= dmg
	if c.hp <= 0.0:
		_die(c)
		return true
	return false

## 被车辆撞击：车头盒内的警察按车速掉血并被掀翻。
## 伤害按动能换算（CombatBalance.car_ram_damage），够快直接撞死。
## 返回 true = 撞到了人（车要减速）。
func car_hit_cops(car_pos: Vector3, forward: Vector3, speed: float,
		half_w := 1.5, nose := 2.2) -> bool:
	var hit := false
	for i in cops.size():
		var c := cops[i]
		if not c.alive:
			continue
		# 藏在车底（还没下车）的人不参与撞击
		if not c.body.visible:
			continue
		if not CombatBalance.car_box_hit(c.body.global_position, car_pos, forward,
				half_w, nose):
			continue
		if _car_hit_cop(c, i, forward, speed):
			hit = true
	return hit

## 单个警察被车撞：扣血 + 掀翻（低速只推开，高速直接撞死）
## 注意：**不要关碰撞层**。关掉 layer 1 之后 move_and_slide 再不和地面相撞，
## 人被抛出去就直接穿过路面掉到地下（还能继续开枪），掉进护城河的那批就"集体泡水"。
## 车不会被警察挡住是靠层分离做到的（见 BODY_LAYER）。
func _car_hit_cop(c: Cop, idx: int, forward: Vector3, speed: float) -> bool:
	# 同一名警察 0.45s 内只被结算一次：车开过去时人会连续好几帧留在车头盒里，
	# 否则每帧都扣血、每帧都速度×0.9 → 撞一个人等于撞墙。
	# 例外：冷却期间来了一记明显更快的撞击（换了一台车 / 加速撞上来）照常结算。
	if c.ram_cool > 0.0 and speed <= c.ram_spd * 1.3 + 0.5:
		return false
	c.ram_cool = 0.45
	c.ram_spd = speed
	var dmg := CombatBalance.car_ram_damage(speed)
	if dmg > 0.0:
		c.hp -= dmg
	# 掀翻：沿车头方向飞出去 + 向上抛，速度越快飞得越远
	var push := forward * clampf(speed * 0.55, 0.0, 10.0)
	c.knock = Vector3(push.x, 0.0, push.z)
	c.stun = maxf(c.stun, 0.85)
	c.tumble = 0.0
	if c.hp <= 0.0:
		_die(c)
		return true
	# 还在喘气的警察：被抛起 + 硬直（翻滚滑行，不瞄准不开枪）
	c.body.velocity.y = clampf(speed * 0.2, 0.0, 4.0)
	return true

## 被撞翻的警察：翻滚着滑出去，硬直结束后自己站起来
func _cop_tumble(c: Cop, delta: float) -> void:
	c.stun = maxf(0.0, c.stun - delta)
	c.tumble = minf(1.0, c.tumble + delta * 3.2)
	# 视觉：整个人向后摔（和死亡倒地的姿势一致）
	c.model.rotation.x = lerp_angle(c.model.rotation.x, PI * 0.5, 1.0 - exp(-14.0 * delta))
	c.model.position.y = lerpf(c.model.position.y, -0.75, 1.0 - exp(-14.0 * delta))
	if c.stun > 0.0:
		# 滑行：初速按摩擦衰减
		c.body.velocity.x = c.knock.x
		c.body.velocity.z = c.knock.z
		c.knock = c.knock.move_toward(Vector3.ZERO, 7.0 * delta)
		c.body.velocity.y -= 24.0 * delta
		if c.body.is_on_floor() and c.body.velocity.y < 0.0:
			c.body.velocity.y = -0.5
		c.body.move_and_slide()
		_cop_safety(c)
		return
	# 硬直结束：站起来继续战斗（碰撞层全程没动过）
	c.knock = Vector3.ZERO
	c.model.rotation.x = lerp_angle(c.model.rotation.x, 0.0, 1.0 - exp(-10.0 * delta))
	c.model.position.y = lerpf(c.model.position.y, 0.0, 1.0 - exp(-10.0 * delta))

## ---------------------------------------------------------------- 下水 / 掉地保护
## 该点算不算"在水里"（护城河 / 池塘）。main.in_pond 自带高度判定，
## 所以站在桥上（y≈4.8）不会被误判成落水。
func _is_water(p: Vector3) -> bool:
	if main == null or not main.has_method("in_pond"):
		return false
	return bool(main.call("in_pond", p, 0.0))

## 掉到地图下面 / 泡在水里 → 拉回地面或最近的岸，别在水下继续开枪
func _cop_safety(c: Cop) -> void:
	if c.body == null or not is_instance_valid(c.body):
		return
	var p: Vector3 = c.body.global_position
	if p.y < -6.0:
		c.body.global_position = Vector3(p.x, 0.6, p.z)
		c.body.velocity = Vector3.ZERO
		return
	if not _is_water(p):
		return
	var m := maxf(absf(p.x), absf(p.z))
	if m < 1.0:
		return
	# 河心以内 → 内岸；河心以外 → 外岸
	var target := RIVER_INNER - 4.0 if m < (RIVER_INNER + RIVER_OUTER) * 0.5 \
		else RIVER_OUTER + 4.0
	if absf(p.x) >= absf(p.z):
		p.x = signf(p.x) * target
	else:
		p.z = signf(p.z) * target
	p.y = 0.6
	c.body.global_position = p
	c.body.velocity = Vector3.ZERO
	c.knock = Vector3.ZERO
	c.stun = 0.0

## 死亡掉落位置（Main 用来生成补给）
func drop_position(idx: int) -> Vector3:
	if idx >= 0 and idx < cops.size() and cops[idx].body != null:
		return cops[idx].body.global_position
	if car != null and is_instance_valid(car):
		return car.global_position
	return Vector3.ZERO

func blast(pos: Vector3, radius: float, dmg: float) -> void:
	for c in cops:
		if not c.alive:
			continue
		var d: float = c.body.global_position.distance_to(pos)
		if d > radius:
			continue
		var f := clampf(1.0 - d / radius, 0.25, 1.0)
		c.hp -= dmg * f
		# 冲击波把警察掀开
		var away := c.body.global_position - pos
		away.y = 0.0
		if away.length() < 0.05:
			away = Vector3(1.0, 0.0, 0.0)
		c.body.global_position += away.normalized() * 0.9 * f
		if c.hp <= 0.0:
			_die(c)

func _die(c: Cop) -> void:
	if not c.alive:
		return
	c.alive = false
	c.hp = 0.0
	# 尸体不再参与任何碰撞（倒地动画只转模型，不再 move_and_slide）
	c.body.collision_layer = 0
	c.body.collision_mask = 0
	c.fall_t = 0.0
	c.fall_dir = randf_range(-1.0, 1.0)
	# 复位模型姿势：被车撞飞时人已经翻倒，死亡的倒地动画要从站立姿势重放
	c.model.rotation.x = 0.0
	c.model.position.y = 0.0
	c.muzzle.light_energy = 0.0
	if alive_cops() <= 0:
		phase = Phase.OVER
		_play_siren(false)
		_play_engine(false)
		if bar_red != null:
			bar_red.emission_energy_multiplier = 0.0
			bar_blue.emission_energy_multiplier = 0.0
		beacon_r.light_energy = 0.0
		beacon_b.light_energy = 0.0
		_offer_car()   # 警察全灭，警车留在原地，玩家可以开走
		if hq != null and is_instance_valid(hq):
			hq.on_unit_cleared(self)

## 警车被炸：车上的人一起完蛋
func on_wrecked() -> void:
	car_wrecked = true
	_play_siren(false)
	_play_engine(false)
	if phase == Phase.DRIVE:
		for c in cops:
			_die(c)
		phase = Phase.OVER

## 玩家倒下：整个小队移除，追猎解除
func despawn() -> void:
	_play_siren(false)
	_play_engine(false)
	if car != null and is_instance_valid(car):
		if main != null and main.has_method("unregister_parked_car"):
			main.unregister_parked_car(car)
		car.queue_free()
	for c in cops:
		if c.body != null and is_instance_valid(c.body):
			c.body.queue_free()
	queue_free()

## 被别的车撞到：接收动量增量（m/s）。冲量与"引擎巡航速度"分开，撞完只会被推一段就被轮胎摩擦吃掉，
## 不会把 car_speed 顶到几十 m/s 让整台车飞出去几十米。
func apply_knock(dv: Vector3) -> void:
	car_knock = (car_knock + Vector3(dv.x, 0.0, dv.z)).limit_length(KNOCK_MAX)

## 下车后警车停在路边：仍按冲量 + 摩擦滑行，撞墙/建筑即停
func _drift_car(delta: float) -> void:
	if car == null or not is_instance_valid(car):
		return
	if car_knock.length_squared() < 0.0001:
		car_knock = Vector3.ZERO
		return
	car.velocity = car_knock
	car.velocity.y = -0.5
	car.move_and_slide()   # 交给物理：滑到墙 / 建筑 / 别的车前就停住
	car_knock = car_knock.move_toward(Vector3.ZERO, KNOCK_DECEL * delta)

func _play_siren(on: bool) -> void:
	if snd_siren == null:
		return
	if on and not snd_siren.playing:
		snd_siren.play()
	elif not on and snd_siren.playing:
		snd_siren.stop()

func _play_engine(on: bool) -> void:
	if snd_engine == null:
		return
	if on and not snd_engine.playing:
		snd_engine.play()
	elif not on and snd_engine.playing:
		snd_engine.stop()

# ================================================================ 主循环
func _physics_process(delta: float) -> void:
	# 对空判定带 0.15s 节流：每帧一次向下射线够用，但没必要每帧都打
	air_t -= delta
	if air_t <= 0.0:
		air_t = 0.15
		air_now = is_air_target()
	if phase == Phase.DRIVE and car != null and is_instance_valid(car):
		_drive(delta)
	elif phase == Phase.FOOT:
		_on_foot(delta)
		_drift_car(delta)
		if _all_boarded():
			_board_car()

func _process(delta: float) -> void:
	# 撞人冷却：同一名警察不是每帧都被车结算一次
	for c in cops:
		if c.ram_cool > 0.0:
			c.ram_cool = maxf(0.0, c.ram_cool - delta)
	# 警灯爆闪（OVER 后熄灭）
	if phase != Phase.OVER and bar_red != null and beacon_r != null and beacon_b != null:
		light_t += delta
		var k := fmod(light_t, 0.5) < 0.25
		bar_red.emission_energy_multiplier = 3.2 if k else 0.2
		bar_blue.emission_energy_multiplier = 0.2 if k else 3.2
		beacon_r.light_energy = 1.5 if k else 0.0
		beacon_b.light_energy = 0.0 if k else 1.5
	# 夜间前照灯
	var q := main.get_node_or_null("Quality") if main != null else null
	var night_v: Variant = q.get("night") if q != null else null
	if night_v != null:
		var on: bool = bool(night_v) and phase != Phase.OVER
		for sl in head_spots:
			if sl != null and is_instance_valid(sl):
				sl.visible = on
				sl.light_energy = 5.5 if on else 0.0
	# 倒地动画
	for c in cops:
		if c.fall_t < 0.0 or c.body == null:
			continue
		c.fall_t += delta
		var t := clampf(c.fall_t / 0.5, 0.0, 1.0)
		var e := 1.0 - pow(1.0 - t, 3.0)
		c.model.rotation.x = PI * 0.5 * e
		c.model.rotation.z = c.fall_dir * 0.15 * e
		c.model.position.y = -0.75 * e
		if t >= 1.0:
			c.fall_t = -1.0
