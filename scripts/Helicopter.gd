extends Node3D
## 警用武装直升机：第 3 波出场，悬停在玩家上空盘旋扫射
## 伤害参照 AK（单发 31），三连发点射；可以被子弹磨掉血，也能被火箭筒 / 手雷带走

const S_ROTOR := preload("res://audio/rotor_loop.wav")
const S_GUN := preload("res://audio/gun_rifle.wav")

const HP := 320.0 / 3.0          # 原 320，警用直升机血量降到 1/3
const HEIGHT := 19.0
const ORBIT_R := 23.0
const FIRE_RANGE := 95.0
const GUN_DMG := 31.0
const BURST_N := 3
const SHOT_CD := 0.11
const BURST_CD := 2.6
const SPREAD := 0.05
## 增援直升机不许在头顶凭空出现：从 130m 外的空域飞进来，且限制接近速度
const SPAWN_DIST := 130.0
const SPAWN_HEIGHT := 42.0
const MAX_SPEED := 34.0

var main: Node
var player: Node
var hq: Node

var hp := HP
var dead := false
var crashed := false
var crash_t := 0.0
var vel := Vector3.ZERO
var orbit := 0.0
var burst_left := 0
var burst_cd := 2.4
var shot_cd := 0.0
var flash := 0.0
var smoke_t := 0.0

var rotor: Node3D
var tail_rotor: Node3D
var gun_mount: Node3D
var muzzle: OmniLight3D
var search: SpotLight3D
var snd_rotor: AudioStreamPlayer3D
var snd_gun: AudioStreamPlayer3D
var bar_red: StandardMaterial3D
var bar_blue: StandardMaterial3D
var light_t := 0.0

func setup(main_node: Node, hq_node: Node) -> void:
	main = main_node
	player = main.player_node
	hq = hq_node
	_build()
	var n := _player_node()
	var base: Vector3 = n.global_position if n != null else Vector3.ZERO
	# 从 130m 外的空域进场（不在玩家头顶生成），进场后正常飞到环绕半径
	var a := randf() * TAU
	global_position = Vector3(base.x + cos(a) * SPAWN_DIST, SPAWN_HEIGHT,
		base.z + sin(a) * SPAWN_DIST)
	orbit = a
	vel = Vector3.ZERO

func _player_node() -> Node3D:
	if player == null:
		return null
	# 玩家开着直升机时，本体停在登机点，真正要打的是那架飞机
	if player.current_heli != null and is_instance_valid(player.current_heli):
		return player.current_heli
	if player.current_car != null:
		return player.current_car
	return player

func _player_chest() -> Vector3:
	var n := _player_node()
	if n == null:
		return Vector3.ZERO
	return n.global_position + Vector3(0.0, 1.1, 0.0)

func dist_to_player() -> float:
	var n := _player_node()
	if n == null:
		return 9999.0
	return n.global_position.distance_to(global_position)

func can_be_shot() -> bool:
	return not dead

# ================================================================ 模型
func _part(parent: Node3D, pos: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)
	return mi

func _cyl(parent: Node3D, pos: Vector3, r: float, h: float, mat: Material, axis := "y") -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r
	cm.bottom_radius = r
	cm.height = h
	cm.radial_segments = 12
	mi.mesh = cm
	mi.position = pos
	mi.material_override = mat
	match axis:
		"z":
			mi.rotation.x = PI * 0.5
		"x":
			mi.rotation.z = PI * 0.5
	parent.add_child(mi)
	return mi

func _build() -> void:
	var navy := StandardMaterial3D.new()
	navy.albedo_color = Color(0.10, 0.14, 0.30)
	navy.metallic = 0.45
	navy.roughness = 0.35
	var white := StandardMaterial3D.new()
	white.albedo_color = Color(0.90, 0.91, 0.94)
	white.metallic = 0.35
	white.roughness = 0.32
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.06, 0.11, 0.15)
	glass.metallic = 0.7
	glass.roughness = 0.08
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.07, 0.07, 0.08)
	dark.roughness = 0.9

	# 机身：机头朝 +Z
	_part(self, Vector3(0, 0, 0), Vector3(2.0, 1.5, 3.8), white)
	_part(self, Vector3(0, -0.1, 2.15), Vector3(1.6, 1.1, 1.2), white)
	_part(self, Vector3(0, 0.42, 2.0), Vector3(1.62, 0.72, 0.9), glass)
	_part(self, Vector3(0, 0.58, 0.0), Vector3(1.5, 0.5, 2.6), navy)
	_part(self, Vector3(0, 0.1, -3.4), Vector3(0.42, 0.42, 3.4), white)
	_part(self, Vector3(0, 0.62, -4.95), Vector3(0.14, 1.1, 0.9), navy)
	_part(self, Vector3(0, 0.42, -4.9), Vector3(1.9, 0.1, 0.5), white)
	for sx in [-1.01, 1.01]:
		_part(self, Vector3(sx, -0.05, 0.1), Vector3(0.03, 0.34, 3.2), navy)
	for sx in [-0.95, 0.95]:
		_cyl(self, Vector3(sx, -1.15, 0.1), 0.07, 3.0, dark, "z")
		for sz in [-0.9, 1.0]:
			_part(self, Vector3(sx * 0.82, -0.72, sz), Vector3(0.08, 0.8, 0.08), dark)
	# 主旋翼
	_part(self, Vector3(0, 0.88, 0.0), Vector3(0.7, 0.28, 0.7), navy)
	rotor = Node3D.new()
	rotor.position = Vector3(0.0, 1.05, 0.0)
	add_child(rotor)
	for i in 2:
		var bl := _part(rotor, Vector3(0, 0, 0), Vector3(0.26, 0.05, 7.2), dark)
		bl.rotation.y = float(i) * PI * 0.5
	_cyl(rotor, Vector3(0, 0, 0), 0.18, 0.16, navy)
	# 尾桨
	tail_rotor = Node3D.new()
	tail_rotor.position = Vector3(0.26, 0.62, -4.95)
	add_child(tail_rotor)
	for i in 2:
		var tb := _part(tail_rotor, Vector3(0, 0, 0), Vector3(0.06, 1.5, 0.14), dark)
		tb.rotation.z = float(i) * PI * 0.5
	# 机头机枪吊舱
	gun_mount = Node3D.new()
	gun_mount.position = Vector3(0.0, -0.72, 1.5)
	add_child(gun_mount)
	_part(gun_mount, Vector3(0, 0.12, 0), Vector3(0.3, 0.24, 0.5), navy)
	_cyl(gun_mount, Vector3(0, 0.02, 0.52), 0.05, 0.85, dark, "z")
	muzzle = OmniLight3D.new()
	muzzle.light_color = Color(1.0, 0.85, 0.5)
	muzzle.omni_range = 10.0
	muzzle.light_energy = 0.0
	muzzle.shadow_enabled = false
	muzzle.position = Vector3(0.0, 0.02, 1.0)
	gun_mount.add_child(muzzle)

	# 探照灯
	search = SpotLight3D.new()
	search.light_color = Color(0.95, 0.96, 1.0)
	search.light_energy = 2.4
	search.spot_range = 60.0
	search.spot_angle = 16.0
	search.spot_attenuation = 0.9
	search.shadow_enabled = false
	search.position = Vector3(0.0, -0.8, 1.9)
	search.rotation_degrees = Vector3(-72.0, 0.0, 0.0)
	add_child(search)

	# 警灯
	bar_red = StandardMaterial3D.new()
	bar_red.albedo_color = Color(0.8, 0.06, 0.05)
	bar_red.emission_enabled = true
	bar_red.emission = Color(1.0, 0.12, 0.06)
	bar_red.emission_energy_multiplier = 2.0
	bar_blue = StandardMaterial3D.new()
	bar_blue.albedo_color = Color(0.05, 0.12, 0.8)
	bar_blue.emission_enabled = true
	bar_blue.emission = Color(0.12, 0.25, 1.0)
	bar_blue.emission_energy_multiplier = 0.3
	_part(self, Vector3(-0.3, -0.72, -0.6), Vector3(0.34, 0.1, 0.2), bar_red)
	_part(self, Vector3(0.3, -0.72, -0.6), Vector3(0.34, 0.1, 0.2), bar_blue)

	# POLICE 标识
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Arial", "Microsoft YaHei", "sans-serif"])
	for sx in [-1.03, 1.03]:
		var lb := Label3D.new()
		lb.text = "POLICE"
		lb.font = font
		lb.font_size = 48
		lb.pixel_size = 0.0068
		lb.modulate = Color(0.1, 0.14, 0.35)
		lb.shaded = false
		lb.outline_size = 0
		lb.position = Vector3(sx, 0.12, 0.9)
		lb.rotation.y = -PI * 0.5 if sx < 0.0 else PI * 0.5
		add_child(lb)

	# 声音
	snd_rotor = AudioStreamPlayer3D.new()
	snd_rotor.stream = S_ROTOR
	snd_rotor.volume_db = -7.0
	snd_rotor.max_distance = 320.0
	snd_rotor.unit_size = 34.0
	if S_ROTOR is AudioStreamWAV:
		var rw := S_ROTOR as AudioStreamWAV
		rw.loop_mode = AudioStreamWAV.LOOP_FORWARD
		rw.loop_begin = 0
		rw.loop_end = int(rw.data.size() / 2.0)
	add_child(snd_rotor)
	snd_rotor.play()

	snd_gun = AudioStreamPlayer3D.new()
	snd_gun.stream = S_GUN
	snd_gun.volume_db = 0.0
	snd_gun.max_distance = 200.0
	snd_gun.unit_size = 20.0
	add_child(snd_gun)

# ================================================================ 飞行 / 开火
func _physics_process(delta: float) -> void:
	if dead:
		_crash_update(delta)
		return
	if player == null:
		return
	var target := _player_chest()
	orbit += delta * 0.32
	var desired := target + Vector3(cos(orbit) * ORBIT_R, HEIGHT, sin(orbit) * ORBIT_R)
	var to := desired - global_position
	var gain := 1.1 + clampf(to.length() / 60.0, 0.0, 1.6)
	vel = vel.lerp(to * gain, 1.0 - exp(-1.8 * delta))
	# 限速：远处进场 / 玩家瞬移时也不能"嗖"一下贴到脸上
	if vel.length() > MAX_SPEED:
		vel = vel.normalized() * MAX_SPEED
	vel.y = clampf(vel.y, -7.0, 7.0)
	# 建筑避障：前方有楼时先减速并爬升/侧移，避免直接穿进楼体
	vel = _avoid_buildings(vel, delta)
	global_position += vel * delta
	if global_position.y < 12.0:
		global_position.y = 12.0

	var face := target - global_position
	face.y = 0.0
	if face.length() > 1.0:
		rotation.y = lerp_angle(rotation.y, atan2(face.x, face.z), minf(1.0, 1.6 * delta))
	var lat := global_transform.basis.x.dot(vel)
	rotation.z = lerp_angle(rotation.z, clampf(-lat * 0.02, -0.28, 0.28), minf(1.0, 2.2 * delta))

	var dist := global_position.distance_to(target)
	burst_cd -= delta
	shot_cd -= delta
	if burst_left <= 0 and burst_cd <= 0.0 and dist <= FIRE_RANGE and _los_clear(dist):
		burst_left = BURST_N
		burst_cd = BURST_CD + randf_range(-0.3, 0.5)
	if burst_left > 0 and shot_cd <= 0.0:
		shot_cd = SHOT_CD
		burst_left -= 1
		_fire_shot()

# ---------------------------------------------------------------- 建筑避障
## 前方射线检测建筑：有遮挡时减速 + 爬升，并朝更空的一侧侧移。
## 命中点明显低于机身 3.5m 的视为地面/车辆/行人，不触发避让。
func _avoid_buildings(v: Vector3, _delta: float) -> Vector3:
	var horiz := Vector3(v.x, 0.0, v.z)
	if horiz.length() < 0.8:
		return v
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	if space == null:
		return v
	var dir := horiz.normalized()
	var probe := clampf(horiz.length() * 1.2, 9.0, 30.0)
	var clear_d := _ray_clear_dist(space, global_position, dir, probe)
	if clear_d >= probe:
		return v
	# 贴脸障碍：先停水平位移、原地爬升，绝不硬穿
	if clear_d < 6.0:
		v.x = 0.0
		v.z = 0.0
		v.y = maxf(v.y, 8.0)
		return v
	# 左右各探 55°，选更空的一侧绕行；两侧都堵就继续抬高
	var left := dir.rotated(Vector3.UP, 0.95)
	var right := dir.rotated(Vector3.UP, -0.95)
	var dl := _ray_clear_dist(space, global_position, left, probe)
	var dr := _ray_clear_dist(space, global_position, right, probe)
	var out := v * clampf(clear_d / probe, 0.30, 0.65)
	out.y = maxf(out.y, 6.5)
	if dl > dr + 2.0:
		out += left * 5.5
	elif dr > dl + 2.0:
		out += right * 5.5
	else:
		out.y = maxf(out.y, 9.0)
	return out

## 水平射线到障碍的距离；命中点低于机身 3.5m 时忽略（地面/车/人）
func _ray_clear_dist(space: PhysicsDirectSpaceState3D, from: Vector3,
		dir: Vector3, dist: float) -> float:
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * dist)
	q.collision_mask = 1
	q.exclude = _avoid_exclude()
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return dist
	var hp: Vector3 = hit["position"]
	if hp.y < from.y - 3.5:
		return dist
	return from.distance_to(hp)

func _avoid_exclude() -> Array:
	var ex: Array = []
	var n := _player_node()
	if n != null and is_instance_valid(n) and n is CollisionObject3D:
		ex.append((n as CollisionObject3D).get_rid())
	if player != null and is_instance_valid(player) and player != n \
			and player is CollisionObject3D:
		ex.append((player as CollisionObject3D).get_rid())
	return ex

func _los_clear(dist: float) -> bool:
	var space: PhysicsDirectSpaceState3D = main.get_world_3d().direct_space_state
	if space == null:
		return true
	var from := gun_mount.global_position
	var to := _player_chest()
	var q := PhysicsRayQueryParameters3D.create(from, to)
	var ex: Array = []
	if player != null:
		# 玩家本体不算墙（对着地面目标斜射时射线会先擦到玩家胶囊）
		ex.append(player.get_rid())
		if player.current_car != null:
			ex.append(player.current_car.get_rid())
		if player.current_heli != null and is_instance_valid(player.current_heli):
			ex.append(player.current_heli.get_rid())
	q.exclude = ex
	q.collide_with_areas = false
	var hit := space.intersect_ray(q)
	# 旧版容差 1.2m → 玩家贴着墙/楼顶矮墙也会被空中锁着打。
	# 收到 0.2m：机炮也要看得见才打得到。
	return hit.is_empty() or from.distance_to(hit["position"]) > dist - 0.2

func _fire_shot() -> void:
	var origin: Vector3 = gun_mount.global_position + Vector3(0.0, 0.02, 1.0)
	var target := _player_chest()
	var dir := (target - origin).normalized()
	var dist := origin.distance_to(target)
	# 目标飞得高时弹道收紧，否则 50m 外的空中目标几乎打不中
	var airborne := false
	if player != null:
		if player.current_heli != null:
			airborne = true
		elif player.current_car == null:
			airborne = not player.is_on_floor()
	var spread := SPREAD
	if airborne:
		spread = 0.017
	var mul := clampf(0.9 + dist / 70.0, 0.9, 1.7) if spread > 0.03 \
		else clampf(0.8 + dist / 110.0, 0.8, 1.45)
	# 玩家在地面跑动时更难被空中机炮咬住（开飞机/坐车另有弹道逻辑）
	if player != null and player.current_heli == null and player.current_car == null:
		var sp := Vector2(player.velocity.x, player.velocity.z).length()
		mul *= 1.0 + clampf(sp / 20.0, 0.0, 1.0) * 0.75
	dir = (dir + Vector3(randf_range(-1.0, 1.0), randf_range(-0.6, 0.6),
		randf_range(-1.0, 1.0)) * spread * mul).normalized()

	var ex: Array = []
	if player != null and player.current_car != null:
		ex.append(player.current_car.get_rid())
	if player != null and player.current_heli != null and is_instance_valid(player.current_heli):
		ex.append(player.current_heli.get_rid())
	var res: Dictionary = main.trace_shot(origin, dir, ex)
	var endp: Vector3 = res["pos"]
	var d_stop := origin.distance_to(endp)

	var to_t := target - origin
	var along := to_t.dot(dir)
	var hit_player := along > 0.5 and along < d_stop \
		and (to_t - dir * along).length() < 0.5
	if hit_player:
		endp = origin + dir * along

	main.tracer_fx(origin, endp)
	flash = 0.05
	if snd_gun != null:
		snd_gun.pitch_scale = randf_range(0.95, 1.06)
		snd_gun.play()
	main.panic_near(global_position, 30.0)

	match str(res["kind"]):
		"ped":
			main.shot_ped(res["ped"], 26.0, dir, origin)
		"prop":
			main.shot_prop(res["prop"], dir)
		"car":
			main.shot_car(res.get("veh"), 14.0, endp)
		"static":
			main.impact_fx(endp, res["normal"], false)
	if hit_player and player != null:
		# 玩家开直升机时打机体，不扣玩家血
		player.take_damage_routed(GUN_DMG * (0.45 if player.current_car != null else 1.0), 1.0)

# ================================================================ 伤害 / 坠毁
func scan_hit(origin: Vector3, dir: Vector3, max_d: float) -> Dictionary:
	if dead:
		return {}
	var cc: Vector3 = global_position + Vector3(0.0, -0.1, 0.0)
	var toc := cc - origin
	var along := toc.dot(dir)
	if along < 0.0 or along > max_d:
		return {}
	if (toc - dir * along).length() < 2.1:
		return {"d": along, "unit": self, "idx": 0}
	return {}

func hit_heli(dmg: float) -> bool:
	if dead:
		return false
	hp -= dmg
	if hp < HP * 0.55:
		_smoke_puff()
	if hp <= 0.0:
		_die()
		return true
	return false

func blast(pos: Vector3, radius: float, dmg: float) -> void:
	if dead:
		return
	var d := global_position.distance_to(pos)
	if d > radius + 2.0:
		return
	hit_heli(dmg * clampf(1.0 - d / (radius + 2.0), 0.3, 1.0))

func _smoke_puff() -> void:
	if main == null:
		return
	var arr: Array = main.get("smoke")
	if arr == null or arr.is_empty():
		return
	var p: CPUParticles3D = main._free_particle(arr)
	p.global_position = global_position + Vector3(0.0, -0.3, 0.0)
	p.restart()
	p.emitting = true

func _die() -> void:
	if dead:
		return
	dead = true
	crash_t = 0.0
	burst_left = 0
	rotation.z = randf_range(-0.3, 0.3)
	if snd_rotor != null:
		snd_rotor.pitch_scale = 0.62
	if bar_red != null:
		bar_red.emission_energy_multiplier = 0.0
		bar_blue.emission_energy_multiplier = 0.0
	if hq != null and is_instance_valid(hq):
		hq.on_unit_cleared(self)

func _crash_update(delta: float) -> void:
	if crashed:
		return
	crash_t += delta
	rotation.y += delta * 5.2
	rotation.z += delta * 1.5
	vel.y = maxf(vel.y - 9.0 * delta, -22.0)
	vel.x *= 0.985
	vel.z *= 0.985
	global_position += vel * delta
	smoke_t += delta
	if smoke_t > 0.05:
		smoke_t = 0.0
		_smoke_puff()
	if global_position.y <= 1.5:
		crashed = true
		if main != null:
			main.boom_fx(global_position, 1.7)
			main.boom_at(global_position, 7.0, 0.9)
			main.blast_at(global_position, 9.5, 120.0, 700.0)
		queue_free()

## 玩家被击倒 / 追猎结束：未坠毁则直接消失
func despawn() -> void:
	if dead:
		return
	if snd_rotor != null:
		snd_rotor.stop()
	queue_free()

# ================================================================ 表现
func _process(delta: float) -> void:
	if rotor != null:
		rotor.rotation.y += delta * 26.0
	if tail_rotor != null:
		tail_rotor.rotation.z += delta * 34.0
	if not dead and bar_red != null:
		light_t += delta
		var k := fmod(light_t, 0.5) < 0.25
		bar_red.emission_energy_multiplier = 3.4 if k else 0.2
		bar_blue.emission_energy_multiplier = 0.2 if k else 3.4
	if flash > 0.0:
		flash -= delta
		muzzle.light_energy = maxf(0.0, flash / 0.05) * 4.0
	else:
		muzzle.light_energy = 0.0
