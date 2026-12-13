extends Node3D
## 重装兵：手持 M134 加特林，血厚、压制力强，只在被通缉后出动
## 由 PoliceStation 生成，接口与 Police 小队保持一致的 scan_hit / hit_cop / blast

const S_GUN := preload("res://audio/gun_minigun.wav")
const S_STEP := preload("res://audio/gun_smg.wav")
const HitBody = preload("res://scripts/HitBody.gd")
const CombatBalance = preload("res://scripts/CombatBalance.gd")

const HP := 620.0 / 3.0          # 原 620，警察血量降到 1/3
const RUN := 4.6
const FIRE_RANGE := 46.0
const BURST_N := 12
const SHOT_CD := 0.075
const BURST_CD := 1.9
const DMG := 6.5           # 攻击伤害在 Player.take_damage 统一减半（CombatBalance）
const SPREAD := 0.05

var main: Node
var player: Node
var hp := HP
var dead := false
var hostile := false      # 只有玩家先动手（或直升机被盗）才会开火
var dead_t := 0.0

var body: Node3D
var hip_l: Node3D
var hip_r: Node3D
var knee_l: Node3D
var knee_r: Node3D
var shoulder_l: Node3D
var shoulder_r: Node3D
var gun_root: Node3D
var barrel: Node3D
var muzzle_light: OmniLight3D
var snd: AudioStreamPlayer3D

var burst_left := 0
var burst_cd := 1.4
var shot_cd := 0.0
var walk := 0.0
var stun := 0.0
var knock := Vector3.ZERO
var ram_cool := 0.0        # 被车撞的重复结算冷却
var ram_spd := 0.0         # 冷却期间已结算过的撞击车速（更快的一击仍算数）

func setup(main_node: Node, pos: Vector3) -> void:
	main = main_node
	player = main_node.player_node
	position = pos
	_build()

func _mat(c: Color, rough := 0.7, metal := 0.2) -> StandardMaterial3D:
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

func _build() -> void:
	var armor := _mat(Color(0.16, 0.17, 0.19), 0.55, 0.35)
	var plate := _mat(Color(0.24, 0.25, 0.27), 0.45, 0.5)
	var skin := _mat(Color(0.80, 0.64, 0.52), 0.8)
	var steel := _mat(Color(0.30, 0.31, 0.33), 0.35, 0.9)
	var dark := _mat(Color(0.08, 0.08, 0.09), 0.7)

	body = Node3D.new()
	add_child(body)

	# 躯干（加厚防弹背心）
	_bx(body, Vector3(0, 1.28, 0), Vector3(0.52, 0.42, 0.34), armor)
	_bx(body, Vector3(0, 1.30, 0.02), Vector3(0.56, 0.34, 0.30), plate)
	_bx(body, Vector3(0, 1.00, 0), Vector3(0.42, 0.24, 0.26), armor)
	_bx(body, Vector3(0, 0.86, 0), Vector3(0.40, 0.14, 0.26), armor)
	# 头 + 面罩
	var head := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.125
	sm.height = 0.25
	sm.radial_segments = 12
	sm.rings = 7
	head.mesh = sm
	head.position = Vector3(0, 1.60, 0)
	head.material_override = skin
	body.add_child(head)
	_bx(body, Vector3(0, 1.62, 0.10), Vector3(0.24, 0.12, 0.10), dark)
	_bx(body, Vector3(0, 1.70, 0), Vector3(0.27, 0.10, 0.30), armor)

	# 腿
	for sx in [-1.0, 1.0]:
		var hip := Node3D.new()
		hip.position = Vector3(sx * 0.14, 0.84, 0)
		body.add_child(hip)
		_bx(hip, Vector3(0, -0.22, 0), Vector3(0.18, 0.44, 0.20), armor)
		var knee := Node3D.new()
		knee.position = Vector3(0, -0.44, 0)
		hip.add_child(knee)
		_bx(knee, Vector3(0, -0.20, 0), Vector3(0.16, 0.40, 0.18), armor)
		_bx(knee, Vector3(0, -0.42, 0.04), Vector3(0.16, 0.08, 0.26), dark)
		if sx < 0.0:
			hip_l = hip
			knee_l = knee
		else:
			hip_r = hip
			knee_r = knee

	# 手臂
	for sx2 in [-1.0, 1.0]:
		var sh := Node3D.new()
		sh.position = Vector3(sx2 * 0.30, 1.42, 0)
		body.add_child(sh)
		_bx(sh, Vector3(0, -0.16, 0), Vector3(0.14, 0.32, 0.15), armor)
		_bx(sh, Vector3(0, -0.36, 0), Vector3(0.13, 0.14, 0.14), skin)
		if sx2 < 0.0:
			shoulder_l = sh
		else:
			shoulder_r = sh

	# 加特林
	gun_root = Node3D.new()
	gun_root.position = Vector3(0.0, 1.16, -0.42)
	body.add_child(gun_root)
	_bx(gun_root, Vector3(0, 0, 0.10), Vector3(0.22, 0.22, 0.30), steel)
	barrel = Node3D.new()
	barrel.position = Vector3(0, 0, -0.10)
	gun_root.add_child(barrel)
	for i in 6:
		var a := TAU * float(i) / 6.0
		var cy := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.022
		cm.bottom_radius = 0.022
		cm.height = 0.62
		cm.radial_segments = 8
		cy.mesh = cm
		cy.rotation.x = PI * 0.5
		cy.position = Vector3(cos(a) * 0.05, sin(a) * 0.05, -0.36)
		cy.material_override = steel
		barrel.add_child(cy)
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.05
	tm.outer_radius = 0.075
	tm.rings = 12
	tm.ring_segments = 6
	ring.mesh = tm
	ring.rotation.x = PI * 0.5
	ring.position = Vector3(0, 0, -0.62)
	ring.material_override = dark
	barrel.add_child(ring)

	muzzle_light = OmniLight3D.new()
	muzzle_light.light_color = Color(1.0, 0.82, 0.45)
	muzzle_light.light_energy = 0.0
	muzzle_light.omni_range = 7.0
	muzzle_light.position = Vector3(0, 0, -0.7)
	gun_root.add_child(muzzle_light)

	snd = AudioStreamPlayer3D.new()
	snd.stream = S_GUN
	snd.volume_db = -6.0
	snd.max_distance = 160.0
	add_child(snd)

func _process(delta: float) -> void:
	if ram_cool > 0.0:
		ram_cool = maxf(0.0, ram_cool - delta)
	if dead:
		dead_t += delta
		body.rotation.x = lerpf(body.rotation.x, -PI * 0.5, 1.0 - exp(-9.0 * delta))
		body.position.y = lerpf(body.position.y, 0.35, 1.0 - exp(-9.0 * delta))
		if dead_t > 14.0:
			queue_free()
		return
	if player == null or not is_instance_valid(player):
		return

	if not hostile:
		# 站岗待机：只缓慢转向靠近的人，不移动、不举枪、不开火
		var to0: Vector3 = player.global_position - global_position
		to0.y = 0.0
		if to0.length() > 0.2 and to0.length() < 28.0:
			rotation.y = lerp_angle(rotation.y, atan2(to0.x, to0.z), 1.0 - exp(-2.2 * delta))
		if gun_root != null:
			gun_root.rotation.x = lerpf(gun_root.rotation.x, 0.55, 1.0 - exp(-4.0 * delta))
		if muzzle_light != null and muzzle_light.light_energy > 0.0:
			muzzle_light.light_energy = 0.0
		return

	if stun > 0.0:
		stun -= delta
		position += knock * delta
		knock = knock.lerp(Vector3.ZERO, 1.0 - exp(-6.0 * delta))
		return

	var to: Vector3 = player.global_position - global_position
	to.y = 0.0
	var dist := to.length()
	var dir := to.normalized()

	# 转向 + 移动（保持 14m 左右的压制距离）
	if dist > 0.1:
		rotation.y = lerp_angle(rotation.y, atan2(dir.x, dir.z), 1.0 - exp(-6.0 * delta))
	var want_move := 0.0
	if dist > 16.0:
		want_move = 1.0
	elif dist < 8.0:
		want_move = -0.5
	if want_move != 0.0:
		var step := dir * want_move * RUN * delta
		var probe := position + step + Vector3(0, 1.0, 0)
		var space := get_world_3d().direct_space_state
		var blocked := false
		if space != null:
			var q := PhysicsRayQueryParameters3D.create(position + Vector3(0, 1.0, 0), probe)
			blocked = not space.intersect_ray(q).is_empty()
		if not blocked:
			position += step
		walk += delta * (8.0 if want_move > 0.0 else 5.0)
		hip_l.rotation.x = sin(walk) * 0.6
		hip_r.rotation.x = -sin(walk) * 0.6
		knee_l.rotation.x = maxf(0.0, -sin(walk)) * 0.7
		knee_r.rotation.x = maxf(0.0, sin(walk)) * 0.7
	else:
		hip_l.rotation.x = lerpf(hip_l.rotation.x, 0.0, 1.0 - exp(-6.0 * delta))
		hip_r.rotation.x = lerpf(hip_r.rotation.x, 0.0, 1.0 - exp(-6.0 * delta))

	# 枪口对准玩家胸口
	var aim: Vector3 = player.global_position + Vector3(0, 1.2, 0)
	var local := gun_root.to_local(aim)
	gun_root.rotation.x = clampf(atan2(-local.y, -local.z) * 0.6, -0.4, 0.4)

	# 射击
	burst_cd = maxf(0.0, burst_cd - delta)
	shot_cd = maxf(0.0, shot_cd - delta)
	barrel.rotation.z += delta * 22.0
	if muzzle_light.light_energy > 0.0:
		muzzle_light.light_energy = maxf(0.0, muzzle_light.light_energy - delta * 60.0)

	if dist < FIRE_RANGE and burst_cd <= 0.0 and burst_left <= 0:
		burst_left = BURST_N
		burst_cd = BURST_CD
	if burst_left > 0 and shot_cd <= 0.0 and dist < FIRE_RANGE:
		burst_left -= 1
		shot_cd = SHOT_CD
		_shoot()

func _shoot() -> void:
	var origin: Vector3 = gun_root.global_position + (-gun_root.global_transform.basis.z) * 0.75
	var aim: Vector3 = player.global_position + Vector3(0, 1.1, 0)
	var dir := (aim - origin).normalized()
	dir = (dir + Vector3(randf_range(-SPREAD, SPREAD), randf_range(-SPREAD, SPREAD) * 0.6, randf_range(-SPREAD, SPREAD))).normalized()

	# 只有墙 / 车 / 箱子能挡子弹：玩家本体必须从射线里排除。
	# 旧版没排除 → 射线每次都停在玩家身上被判成 blocked，重装兵其实一发都打不中。
	var ex: Array = []
	if player is CollisionObject3D:
		ex.append((player as CollisionObject3D).get_rid())
		if player.current_car != null:
			ex.append(player.current_car.get_rid())
		if player.current_heli != null and is_instance_valid(player.current_heli):
			ex.append(player.current_heli.get_rid())
	var wall_d := FIRE_RANGE
	var endp: Vector3 = origin + dir * FIRE_RANGE
	var space := get_world_3d().direct_space_state
	if space != null:
		var q := PhysicsRayQueryParameters3D.create(origin, origin + dir * FIRE_RANGE)
		q.collide_with_areas = false
		q.exclude = ex
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			endp = hit["position"]
			wall_d = origin.distance_to(endp)

	# 命中判定与警察同一套：弹道在打到墙之前擦过玩家胸口才算命中
	var to_p := aim - origin
	var along := to_p.dot(dir)
	var hit_player := along > 0.5 and along < wall_d \
		and (to_p - dir * along).length() < 0.55
	if hit_player:
		endp = origin + dir * along
	if main != null and main.has_method("tracer_fx"):
		main.tracer_fx(origin, endp)
	if not hit_player:
		if wall_d < FIRE_RANGE and main != null and main.has_method("impact_fx"):
			main.impact_fx(endp, (origin - endp).normalized(), false)
	elif player != null and player.has_method("take_damage_routed"):
		# 命中率随距离衰减（旧版固定 55%，远处也像锁头）
		var d := origin.distance_to(player.global_position)
		var chance := 0.55
		if main != null and main.has_method("enemy_hit_chance"):
			chance = float(main.enemy_hit_chance(d, 0.62, 55.0, 0.10))
		if randf() < chance:
			player.take_damage_routed(DMG, 3.0)
	if snd != null:
		snd.pitch_scale = randf_range(0.94, 1.08)
		snd.play()
	muzzle_light.light_energy = 3.5

# ---------------------------------------------------------------- 受击接口
func scan_hit(origin: Vector3, dir: Vector3, max_d: float) -> Dictionary:
	if dead:
		return {}
	# 竖直胶囊（脚 → 头顶），头/腿都能打中
	var body := HitBody.body_for(global_position, 1.0)
	var hb: Dictionary = HitBody.ray_hit(origin, dir, body, max_d)
	if hb.is_empty():
		return {}
	var pt := HitBody.part_of(float(hb["y"]) - global_position.y, 1.0)
	return {"d": float(hb["d"]), "unit": self, "idx": 0,
		"part": pt["part"], "mul": pt["mul"]}

func set_hostile(v := true) -> void:
	hostile = v
	if not v:
		burst_left = 0
		shot_cd = 0.0

func hit_cop(_idx: int, dmg: float) -> bool:
	if dead:
		return false
	if not hostile:
		# 玩家先开的火：重装兵还击，并通知警察局全员警戒
		hostile = true
		if main != null:
			var st = main.get("station")
			if st != null and is_instance_valid(st) and st.has_method("on_attacked"):
				st.on_attacked()
	hp -= dmg
	if hp <= 0.0:
		hp = 0.0
		dead = true
		dead_t = 0.0
		stun = 0.0
		burst_left = 0
		if main != null and main.has_method("blood_fx"):
			main.blood_fx(global_position + Vector3(0, 1.2, 0), Vector3.UP)
		return true
	stun = 0.12
	knock = Vector3.ZERO
	return false

func drop_position(_idx: int) -> Vector3:
	return global_position + Vector3(0.0, 1.0, 0.0)

func blast(pos: Vector3, radius: float, dmg: float) -> void:
	if dead:
		return
	if global_position.distance_to(pos) < radius:
		hit_cop(0, dmg)
		stun = 0.6
		knock = (global_position - pos).normalized() * 6.0

func cop_rids() -> Array:
	return []

## 被车辆撞击：按车速扣血并掀翻（够快直接撞死）
func car_hit(forward: Vector3, speed: float) -> void:
	if dead:
		return
	# 0.45s 内只结算一次：车压着人往前开时人会连续多帧留在车头盒里
	if ram_cool > 0.0 and speed <= ram_spd * 1.3 + 0.5:
		return
	ram_cool = 0.45
	ram_spd = speed
	var dmg := CombatBalance.car_ram_damage(speed)
	if dmg > 0.0:
		hp -= dmg
	if hp <= 0.0:
		hit_cop(0, 0.0)
		return
	# 没死：掀翻 + 硬直（重装兵很沉，飞不远）
	stun = maxf(stun, 0.9)
	knock = forward * clampf(speed * 0.4, 0.0, 8.0)

func dist_to_player() -> float:
	if player == null or not is_instance_valid(player):
		return 9999.0
	return global_position.distance_to(player.global_position)

func alive() -> bool:
	return not dead
