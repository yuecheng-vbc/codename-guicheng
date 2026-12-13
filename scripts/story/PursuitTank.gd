extends Node3D
## 追猎坦克（M10）—— PursuitTank
## ---------------------------------------------------------------------------
## 计划 7.1-7.3：
## - 只沿路网追击，不穿建筑；速度 9 m/s，低于玩家正常车辆。
## - 不可摧毁：没有受击接口，车体是 StaticBody，火箭只会在装甲上留下命中特效。
## - 炮塔独立转向；开火前 2.0 秒地面红圈预警，冷却 6 秒。
## - 炮弹走现有爆炸管线（但不让 blast_at 直接结算玩家），
##   玩家满血被近距命中约掉 78 点（残血），低血量时有保护上限。
## - 桥头 BRIDGE_STOP 后停止移动与开火，未命中的炮弹一并取消。

const SPEED := 9.0
const AIM_TIME := 2.0
const FIRE_CD := 6.0
const FIRE_RANGE := 95.0
const SHELL_SPEED := 78.0
const BLAST_R := 5.5
const BLAST_DMG := 130.0
const PLAYER_HIT := 78.0
## 追击手感
const TURN_RATE := 2.2          # 车体转向速度 rad/s：坦克掉头要时间，不能像鼠标一样抽头
const REPLAN_DIST := 14.0       # 玩家移动超过这个距离才重算路径
const REPLAN_TIME := 0.8        # 重算路径的最长间隔
const DIRECT_RANGE := 60.0      # 这个距离内且视线通畅 → 直接冲玩家，不再绕路
const WALL_H := 2.2             # 挡路判定射线高度：高于车顶，车/路障不算墙

enum S { CHASE, AIM, COOLDOWN, BRIDGE_STOP }

var main: Node
var player: Node

var state: int = S.CHASE
var aim_t := 0.0
var fire_cd := 0.0
var plan_cd := 0.0
var path: Array = []
var wp := 0
var stopped := false
var plan_target := Vector3.ZERO   # 上次规划时的目标位置
var has_plan := false
var stuck := 0                  # 连续几次被墙堵住：超过 2 次就放弃绕路，直冲玩家

var hull: Node3D
var turret: Node3D
var barrel: Node3D
var muzzle: Node3D
var armor: StaticBody3D
var ring: MeshInstance3D
var ring_mat: StandardMaterial3D
var snd: AudioStreamPlayer3D

var shells: Array = []      # {node, from, to, t, dur, arc}
var flash_t := 0.0
var ring_t := 0.0
var last_target := Vector3.ZERO

func setup(m: Node, p: Node) -> void:
	main = m
	player = p
	_build()

# ---------------------------------------------------------------- 模型
func _build() -> void:
	var army := _mat(Color(0.20, 0.23, 0.18), 0.72, 0.25)
	var dark := _mat(Color(0.09, 0.10, 0.09), 0.9)
	var steel := _mat(Color(0.30, 0.31, 0.30), 0.45, 0.7)

	hull = Node3D.new()
	hull.name = "Hull"
	add_child(hull)
	# 车体 + 履带
	_box(hull, Vector3(0.0, 1.25, 0.0), Vector3(4.2, 1.25, 7.0), army)
	_box(hull, Vector3(0.0, 1.95, -0.6), Vector3(3.4, 0.5, 4.4), army)
	for sx in [-2.05, 2.05]:
		_box(hull, Vector3(sx, 0.62, 0.0), Vector3(0.75, 1.2, 7.6), dark)
		for i in 4:
			_box(hull, Vector3(sx, 1.05, -2.7 + float(i) * 1.8), Vector3(0.82, 0.16, 0.9), steel)
	# 炮塔（独立旋转）
	turret = Node3D.new()
	turret.name = "Turret"
	turret.position = Vector3(0.0, 2.35, -0.4)
	hull.add_child(turret)
	_box(turret, Vector3(0.0, 0.0, 0.0), Vector3(2.7, 0.95, 3.2), army)
	_box(turret, Vector3(0.0, 0.55, 0.3), Vector3(1.1, 0.35, 1.2), steel)
	barrel = Node3D.new()
	barrel.position = Vector3(0.0, 0.1, 1.6)
	turret.add_child(barrel)
	var tube := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.16
	cm.bottom_radius = 0.19
	cm.height = 3.4
	cm.radial_segments = 10
	tube.mesh = cm
	tube.rotation.x = PI * 0.5
	tube.position = Vector3(0.0, 0.0, 1.7)
	tube.material_override = steel
	barrel.add_child(tube)
	muzzle = Node3D.new()
	muzzle.position = Vector3(0.0, 0.0, 3.5)
	barrel.add_child(muzzle)
	var flash := OmniLight3D.new()
	flash.light_color = Color(1.0, 0.72, 0.35)
	flash.omni_range = 12.0
	flash.light_energy = 0.0
	flash.name = "MuzzleFlash"
	muzzle.add_child(flash)
	# 车体识别灯
	var lamp := OmniLight3D.new()
	lamp.light_color = Color(1.0, 0.24, 0.16)
	lamp.light_energy = 0.9
	lamp.omni_range = 6.0
	lamp.position = Vector3(0.0, 2.7, 1.4)
	hull.add_child(lamp)

	# 碰撞（只用来挡子弹/火箭的表现，不提供受击接口 → 打不爆）
	var body := StaticBody3D.new()
	body.name = "ArmorCollision"
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(4.6, 2.6, 7.4)
	cs.shape = sh
	cs.position = Vector3(0.0, 1.3, 0.0)
	body.add_child(cs)
	body.collision_layer = 1
	body.collision_mask = 0
	add_child(body)
	armor = body

	# 落点预警圈
	ring = MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = BLAST_R
	cyl.bottom_radius = BLAST_R
	cyl.height = 0.05
	cyl.radial_segments = 28
	ring.mesh = cyl
	ring_mat = StandardMaterial3D.new()
	ring_mat.albedo_color = Color(1.0, 0.18, 0.12, 0.42)
	ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ring_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	ring_mat.emission_enabled = true
	ring_mat.emission = Color(1.0, 0.14, 0.10)
	ring_mat.emission_energy_multiplier = 1.6
	ring.material_override = ring_mat
	ring.visible = false
	add_child(ring)

	snd = AudioStreamPlayer3D.new()
	snd.stream = preload("res://audio/rocket_launch.wav")
	snd.volume_db = -4.0
	snd.max_distance = 220.0
	snd.unit_size = 18.0
	add_child(snd)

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

# ---------------------------------------------------------------- 目标
func _target_node() -> Node3D:
	if player == null or not is_instance_valid(player):
		return null
	if player.get("current_heli") != null and is_instance_valid(player.get("current_heli")):
		return player.get("current_heli")
	if player.get("current_car") != null and is_instance_valid(player.get("current_car")):
		return player.get("current_car")
	return player

func target_pos() -> Vector3:
	var n := _target_node()
	if n == null:
		return global_position
	return n.global_position + Vector3(0.0, 0.9, 0.0)

func dist_to_player() -> float:
	var n := _target_node()
	if n == null:
		return 9999.0
	return global_position.distance_to(n.global_position)

# ---------------------------------------------------------------- 主循环
func _process(delta: float) -> void:
	_tick_shells(delta)
	if flash_t > 0.0:
		flash_t -= delta
		var f := muzzle.get_node_or_null("MuzzleFlash")
		if f != null:
			(f as OmniLight3D).light_energy = maxf(0.0, flash_t / 0.06) * 5.0
	if stopped or state == S.BRIDGE_STOP:
		_turn_turret(delta, 0.35)
		return

	plan_cd -= delta
	if path.is_empty() or wp >= path.size():
		plan_cd = 0.0
	if plan_cd <= 0.0:
		plan_cd = REPLAN_TIME
		_plan_path()
	_move(delta)
	_turn_turret(delta, 6.0)

	var d := dist_to_player()
	match state:
		S.CHASE:
			if d <= FIRE_RANGE and _los_clear():
				_begin_aim()
		S.AIM:
			aim_t -= delta
			ring_t += delta
			_update_ring()
			if not _los_clear():
				_cancel_aim()
			elif aim_t <= 0.0:
				_fire()
		S.COOLDOWN:
			fire_cd -= delta
			if fire_cd <= 0.0:
				state = S.CHASE

# ---------------------------------------------------------------- 路径规划
## 规划一条"从当前位置开到玩家"的路线。
## 两条铁律（都是踩过坑换来的）：
##   1) 目标没跑远就不重算 —— 每次重算都会重新生成整条折线，方向反复翻转 = 坦克原地左右摇摆。
##   2) 起点不能是"坦克身后那个路网节点" —— build_path 会把第一个节点当路口做切角，
##      坦克一旦开过那个节点，切角点就落在它身后，坦克先倒回去找节点，下一轮再翻回来。
func _plan_path() -> void:
	var tp := target_pos()
	if has_plan and not path.is_empty() and wp < path.size():
		if Vector2(tp.x - plan_target.x, tp.z - plan_target.z).length() < REPLAN_DIST:
			return
	plan_target = tp
	has_plan = true
	var pts: Array = []
	var traffic = main.get("city_traffic") if main != null else null
	if traffic != null and is_instance_valid(traffic) and stuck < 2:
		var a = traffic.call("_nearest_node", global_position)
		var b = traffic.call("_nearest_node", tp)
		var route: Array = traffic.call("find_path", a, b)
		if not route.is_empty():
			route = _drop_passed(route, traffic.get("pts"))
			if route.size() >= 2:
				# lane_mul = 0：坦克走路面中线，车道偏移会让它在路面上左右摆
				pts = traffic.call("build_path", global_position, route, 0.0)
	if pts.is_empty():
		# 路网异常：短直线兜底（仍然做前方射线避障，不穿墙）
		pts = [global_position, Vector3(tp.x, global_position.y, tp.z)]
	# 末端直插玩家：最后一段离玩家够近、且中间没有墙时才插
	if not pts.is_empty():
		var last: Vector3 = pts[pts.size() - 1]
		if Vector2(last.x - tp.x, last.z - tp.z).length() < 45.0 and _ray_clear(tp):
			pts.append(tp)
	path = pts
	wp = 1

## 丢掉坦克已经开过去的起始路网节点（见 _plan_path 的说明 2）
## route 是节点下标数组（Vector2i），坐标要从路网表 pts 里取
func _drop_passed(route: Array, pts: Dictionary) -> Array:
	var r: Array = route.duplicate()
	while r.size() >= 2:
		if not pts.has(r[0]) or not pts.has(r[1]):
			break
		var n0: Vector3 = pts[r[0]]
		var n1: Vector3 = pts[r[1]]
		var back := Vector2(n0.x - global_position.x, n0.z - global_position.z)
		var fwd := Vector2(n1.x - n0.x, n1.z - n0.z)
		if back.length() < 2.5 or fwd.length() < 0.5:
			break
		if back.normalized().dot(fwd.normalized()) >= 0.0:
			break          # 节点还在前方：保留
		r.remove_at(0)     # 节点在身后（坦克已经越过）：跳过
	return r

## 当前该往哪儿开：近处视线通畅就直接冲玩家，否则沿路网点走
func _steer_point() -> Vector3:
	var tp := target_pos()
	var d := Vector2(tp.x - global_position.x, tp.z - global_position.z).length()
	if d < DIRECT_RANGE and _ray_clear(tp):
		return tp
	if path.is_empty() or wp >= path.size():
		return tp
	return path[wp]

func _move(delta: float) -> void:
	# 跳过已经到达/越过的路点
	while wp < path.size():
		var w: Vector3 = path[wp]
		if Vector2(w.x - global_position.x, w.z - global_position.z).length() < 4.0:
			wp += 1
			continue
		break
	var tgt := _steer_point()
	var to := Vector3(tgt.x - global_position.x, 0.0, tgt.z - global_position.z)
	if to.length() < 0.5:
		return
	var dir := to.normalized()
	if _blocked_ahead(dir):
		# 试着沿 30° 绕一下（被车流/路障挡住时）
		var alt := dir.rotated(Vector3.UP, 0.52)
		if _blocked_ahead(alt):
			alt = dir.rotated(Vector3.UP, -0.52)
		if _blocked_ahead(alt):
			stuck += 1
			path.clear()     # 三条都堵死：这条路线走不通，下一轮重新规划
			return
		dir = alt
	stuck = 0
	# 车体转向限速：坦克只能按自己的车头方向走，转不过来就减速掉头，
	# 不会出现"车头朝北、车往东横移"的抽搐感
	var want_yaw := atan2(dir.x, dir.z)
	var err := wrapf(want_yaw - rotation.y, -PI, PI)
	var max_turn := TURN_RATE * delta
	rotation.y = wrapf(rotation.y + clampf(err, -max_turn, max_turn), -PI, PI)
	var align := clampf(cos(err), 0.22, 1.0)
	var fwd := Vector3(sin(rotation.y), 0.0, cos(rotation.y))
	global_position += fwd * (SPEED * align * delta)
	# 只跟随"脚下地面"：不允许因为射线打到车顶/雨棚/自己而一路往上爬
	var gy := _ground_y(global_position.x, global_position.z)
	if gy <= global_position.y + 1.6:
		global_position.y = gy

func _blocked_ahead(dir: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	if space == null:
		return false
	var from := global_position + Vector3(0.0, WALL_H, 0.0)
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * 6.5)
	q.collision_mask = 1
	q.exclude = _exclude_rids()
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return false
	# 地面/坡面（法线朝上）不算墙：上桥引道时路面会抬高，不能当成挡路
	var n: Vector3 = hit["normal"]
	if n.y > 0.7:
		return false
	return true

## 坦克与目标之间有没有挡路的墙（水平射线，车/路障不算）
func _ray_clear(to: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	if space == null:
		return true
	var from := global_position + Vector3(0.0, WALL_H, 0.0)
	var end := Vector3(to.x, from.y, to.z)
	var q := PhysicsRayQueryParameters3D.create(from, end)
	q.collision_mask = 1
	q.exclude = _exclude_rids()
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return true
	var hp: Vector3 = hit["normal"]
	if hp.y > 0.7:
		return true
	return hit["position"].distance_to(end) <= 2.0

func _exclude_rids() -> Array:
	var ex: Array = []
	if armor != null and is_instance_valid(armor):
		ex.append(armor.get_rid())
	if player != null and is_instance_valid(player):
		if player is CollisionObject3D:
			ex.append((player as CollisionObject3D).get_rid())
		var car = player.get("current_car")
		if car != null and is_instance_valid(car) and car is CollisionObject3D:
			ex.append((car as CollisionObject3D).get_rid())
		var heli = player.get("current_heli")
		if heli != null and is_instance_valid(heli) and heli is CollisionObject3D:
			ex.append((heli as CollisionObject3D).get_rid())
	return ex

func _ground_y(x: float, z: float) -> float:
	var space := get_world_3d().direct_space_state
	if space == null:
		return 0.05
	var q := PhysicsRayQueryParameters3D.create(Vector3(x, 30.0, z), Vector3(x, -8.0, z))
	q.collision_mask = 1
	if armor != null and is_instance_valid(armor):
		q.exclude = [armor.get_rid()]
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return 0.05
	return float(hit["position"].y) + 0.05

func _turn_turret(delta: float, speed: float) -> void:
	if turret == null:
		return
	var tp := target_pos()
	last_target = tp
	var want := atan2(tp.x - global_position.x, tp.z - global_position.z) - rotation.y
	turret.rotation.y = lerp_angle(turret.rotation.y, wrapf(want, -PI, PI),
		clampf(speed * delta, 0.0, 1.0))

# ---------------------------------------------------------------- 瞄准 / 开火
func _begin_aim() -> void:
	state = S.AIM
	aim_t = AIM_TIME
	ring_t = 0.0
	ring.visible = true
	_place_ring(target_pos())
	if snd != null:
		snd.pitch_scale = 0.7
		snd.volume_db = -12.0
		snd.play()

func _cancel_aim() -> void:
	state = S.CHASE
	ring.visible = false

func _update_ring() -> void:
	_place_ring(target_pos())
	var k := 0.9 + 0.1 * sin(ring_t * 9.0)
	ring.scale = Vector3(k, 1.0, k)
	if ring_mat != null:
		ring_mat.emission_energy_multiplier = 1.4 + 0.9 * sin(ring_t * 9.0)

func _place_ring(pos: Vector3) -> void:
	if ring == null:
		return
	ring.global_position = Vector3(pos.x, _ground_y(pos.x, pos.z) + 0.06, pos.z)

func _los_clear() -> bool:
	var space := get_world_3d().direct_space_state
	if space == null:
		return false
	var from := muzzle.global_position
	var to := target_pos()
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collision_mask = 1
	q.exclude = _exclude_rids()
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return true
	return from.distance_to(hit["position"]) >= from.distance_to(to) - 1.5

func _fire() -> void:
	state = S.COOLDOWN
	fire_cd = FIRE_CD
	ring.visible = false
	var from := muzzle.global_position
	var to := target_pos()
	var dist := from.distance_to(to)
	var dur: float = clampf(dist / SHELL_SPEED, 0.35, 2.4)
	var node := Node3D.new()
	node.name = "TankShell"
	add_child(node)
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.2
	sm.height = 0.4
	sm.radial_segments = 8
	sm.rings = 4
	mi.mesh = sm
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(1.0, 0.68, 0.3)
	m.emission_enabled = true
	m.emission = Color(1.0, 0.55, 0.2)
	m.emission_energy_multiplier = 3.0
	mi.material_override = m
	node.add_child(mi)
	var l := OmniLight3D.new()
	l.light_color = Color(1.0, 0.6, 0.25)
	l.light_energy = 1.4
	l.omni_range = 8.0
	node.add_child(l)
	node.global_position = from
	shells.append({"node": node, "from": from, "to": to, "t": 0.0, "dur": dur,
		"arc": minf(5.0, dist * 0.05)})
	flash_t = 0.06
	var f := muzzle.get_node_or_null("MuzzleFlash")
	if f != null:
		(f as OmniLight3D).light_energy = 5.0
	if snd != null:
		snd.pitch_scale = 0.85
		snd.volume_db = -2.0
		snd.play()

func _tick_shells(delta: float) -> void:
	for i in range(shells.size() - 1, -1, -1):
		var s: Dictionary = shells[i]
		s["t"] = float(s.get("t", 0.0)) + delta / maxf(0.05, float(s.get("dur", 1.0)))
		var k: float = clampf(float(s["t"]), 0.0, 1.0)
		var a: Vector3 = s["from"]
		var b: Vector3 = s["to"]
		var pos := a.lerp(b, k) + Vector3.UP * sin(k * PI) * float(s.get("arc", 0.0))
		var node = s.get("node")
		if node != null and is_instance_valid(node):
			(node as Node3D).global_position = pos
		if k >= 1.0:
			shells.remove_at(i)
			if node != null and is_instance_valid(node):
				node.queue_free()
			_explode(b)

func _explode(pos: Vector3) -> void:
	if main != null:
		if main.has_method("boom_fx"):
			main.call("boom_fx", pos, 1.5)
		if main.has_method("boom_at"):
			main.call("boom_at", pos, 2.0, 0.85)
		# 场景伤害（车辆/卫兵/路人），玩家单独做"不秒杀"结算
		if main.has_method("blast_at"):
			main.call("blast_at", pos, BLAST_R, BLAST_DMG, 320.0, false)
	_apply_player_hit(pos)

func _apply_player_hit(pos: Vector3) -> void:
	if player == null or not is_instance_valid(player):
		return
	var n := _target_node()
	if n == null:
		return
	var d := n.global_position.distance_to(pos)
	if d > BLAST_R:
		return
	var raw := PLAYER_HIT * (1.0 - d / BLAST_R)
	if raw <= 0.0:
		return
	var in_heli: bool = player.get("current_heli") != null
	var in_car: bool = player.get("current_car") != null
	if in_heli:
		player.call("take_damage_routed", raw, 2.0)
	elif in_car:
		return   # 车体伤害已由 blast_at 的 car_dmg 结算
	else:
		var hp := float(player.get("hp"))
		# 满血一发约 78 点 → 残血；低于 30 血时不再强行保护，允许被击倒
		var allowed := hp if hp <= 30.0 else maxf(hp - 8.0, 0.0)
		player.call("take_damage", minf(raw, allowed))

# ---------------------------------------------------------------- 桥头停止
func bridge_stop() -> void:
	if stopped:
		return
	stopped = true
	state = S.BRIDGE_STOP
	ring.visible = false
	# 还没命中的炮弹一并取消（避免过桥后被"延迟弹"炸死）
	for s in shells:
		var n = s.get("node")
		if n != null and is_instance_valid(n):
			n.queue_free()
	shells.clear()

func debug_state() -> String:
	return "state=%d stopped=%s dist=%d aim=%.2f" % [
		state, str(stopped), int(dist_to_player()), aim_t]
