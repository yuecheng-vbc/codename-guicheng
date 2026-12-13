extends CharacterBody3D
## 占领军卫兵（StoryGuard）：站岗 → 发现玩家 → 逼近 + 点射
## 只服务剧情遭遇；不接管沙盒警察体系。

const GRAVITY := 22.0
const WALK := 4.6
const ENGAGE_DIST := 18.0
const SIGHT := 48.0
const S_PISTOL := preload("res://audio/gun_pistol.wav")
const CombatBalance = preload("res://scripts/CombatBalance.gd")

var main: Node
var player: Node
var idx := 0
var tag := ""
var home := Vector3.ZERO
var role := -1           # -1 未分组 / 0 突击 / 1 掩护 / 2 侧翼（据点守军按序分工）
var hp := 155.0 / 3.0        # 原 155，卫兵（含警察阵营驻守）血量降到 1/3
var alive := true
var hostile := false
var fire_cd := 1.0
var burst := 0
var burst_cd := 0.0
var scan_t := 0.0
var strafe_t := 0.0
var strafe_dir := 1.0
var repost_t := 0.0
var alert_cd := 0.0
var fall_t := 0.0

# ---- 战术：露头 / 缩回（不要让一排人同时站着对射）----
var peek_t := 0.0          # 当前阶段剩余时间
var exposed := true        # true = 露头输出；false = 缩回掩体（不开枪）
var peek_settle := 0.0     # 刚露头的抬枪延迟（不会一冒头就锁头）
var sep_push := Vector3.ZERO   # 本帧的队友挤开力

# ---- 被车辆撞击 ----
var knock := Vector3.ZERO  # 被车撞飞的初速度（m/s）
var stun := 0.0            # 被撞后的硬直：>0 时不瞄准不开枪，只会翻滚
var ram_cool := 0.0        # 被车撞的重复结算冷却
var ram_spd := 0.0         # 冷却期间已结算过的撞击车速（更快的一击仍算数）

## 阵营：military（占领军迷彩）/ police（深蓝警服 + 警帽）
var faction := "military"
## 驻防模式：只在 garrison_posts（建筑内的岗位）之间挪动，
## 绝不追出建筑 / 不换楼层——楼里的守军只守楼。
## garrison_bounds = 建筑在世界 XZ 上的矩形范围：越界就拉回岗位。
var garrison := false
var garrison_posts: Array = []
var garrison_bounds := Rect2()
## 缰绳（米）：>0 时只在 home 附近这么远活动，超出就往回走。
## 据点守军（M02 三个占领设施）都贴着护城河，不设缰绳会追着玩家走进河里。
var leash_radius := 0.0

var vis_root: Node3D
var snd: AudioStreamPlayer3D

func build() -> void:
	# 露头节奏按编号错开：同队不可能同时冒头（这是"别全露头"的关键）
	peek_t = randf_range(0.15, 1.1) + float(idx % 4) * 0.28
	exposed = (idx % 3) != 2
	vis_root = Node3D.new()
	add_child(vis_root)
	# 碰撞（胶囊）：射击射线会通过 cop_rids 排除本体，命中用球体近似
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.32
	cap.height = 1.62
	cs.shape = cap
	cs.position = Vector3(0.0, 0.85, 0.0)
	add_child(cs)
	# 人形单位专用层（值 8，与 Police.BODY_LAYER 一致）：载具撞过来时不会把车顶停，
	# 撞人伤害走 StoryEncounter.car_hit_cops。仍然和世界（layer 1）、同伴相撞。
	collision_layer = 8
	collision_mask = 1 | 8

	var is_police := faction == "police"
	var m_uniform := _mat(Color(0.10, 0.14, 0.30) if is_police else Color(0.30, 0.33, 0.26))
	var m_dark := _mat(Color(0.06, 0.07, 0.12) if is_police else Color(0.13, 0.14, 0.13))
	var m_skin := _mat(Color(0.82, 0.65, 0.52))
	var m_red := _mat(Color(0.25, 0.45, 0.85) if is_police else Color(0.62, 0.16, 0.14))
	var m_gun := _mat(Color(0.24, 0.24, 0.25), 0.45, 0.5)

	_box(vis_root, Vector3(0.0, 1.02, 0.0), Vector3(0.46, 0.62, 0.30), m_uniform)
	_box(vis_root, Vector3(0.0, 1.06, 0.0), Vector3(0.50, 0.42, 0.34), m_dark)
	_box(vis_root, Vector3(0.26, 1.10, 0.02), Vector3(0.10, 0.10, 0.12), m_red)
	_box(vis_root, Vector3(0.0, 1.50, 0.0), Vector3(0.26, 0.26, 0.26), m_skin)
	if is_police:
		# 警帽：帽檐 + 帽冠 + 帽徽
		_box(vis_root, Vector3(0.0, 1.63, 0.02), Vector3(0.30, 0.10, 0.30), m_dark)
		_box(vis_root, Vector3(0.0, 1.60, -0.18), Vector3(0.28, 0.05, 0.14), m_dark)
		_box(vis_root, Vector3(0.0, 1.66, 0.16), Vector3(0.12, 0.08, 0.05), m_red)
	else:
		_box(vis_root, Vector3(0.0, 1.66, 0.02), Vector3(0.30, 0.10, 0.30), m_dark)
	for sx in [-0.12, 0.12]:
		_box(vis_root, Vector3(sx, 0.36, 0.0), Vector3(0.17, 0.72, 0.19), m_dark)
	if is_police:
		# 警察配手枪
		_box(vis_root, Vector3(0.22, 1.10, -0.22), Vector3(0.08, 0.10, 0.32), m_gun)
		_box(vis_root, Vector3(0.22, 1.04, -0.36), Vector3(0.07, 0.16, 0.10), m_gun)
	else:
		_box(vis_root, Vector3(0.22, 1.12, -0.34), Vector3(0.08, 0.10, 0.62), m_gun)
		_box(vis_root, Vector3(0.22, 1.06, -0.62), Vector3(0.07, 0.16, 0.10), m_gun)

	snd = AudioStreamPlayer3D.new()
	snd.stream = S_PISTOL
	snd.volume_db = -6.0
	snd.max_distance = 60.0
	add_child(snd)

func _mat(c: Color, rough := 0.85, metal := 0.0) -> StandardMaterial3D:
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

# ---------------------------------------------------------------- 伤害
func take_hit(dmg: float) -> bool:
	if not alive:
		return false
	hp -= dmg
	hostile = true
	_alert_allies()
	if hp <= 0.0:
		_die()
		return true
	return false

## 死亡：倒地动画。先复位姿势——被车撞翻时人已经翻倒，
## 倒地动画要从站立姿势重放，否则会直接歪在地上。
func _die() -> void:
	if not alive:
		return
	alive = false
	set_physics_process(false)
	if vis_root != null:
		vis_root.rotation.x = 0.0
		vis_root.position.y = 0.0
		var tw := create_tween()
		tw.tween_property(vis_root, "rotation:x", -PI * 0.5, 0.45)
		tw.parallel().tween_property(vis_root, "position:y", 0.18, 0.45)

## 被车辆撞击：按车速扣血并掀翻（够快直接撞死）
## 与常规警察同一套 CombatBalance 参数，撞人手感一致
func car_hit(forward: Vector3, speed: float) -> void:
	if not alive:
		return
	# 0.45s 内只结算一次：车压着人往前开时人会连续多帧留在车头盒里
	if ram_cool > 0.0 and speed <= ram_spd * 1.3 + 0.5:
		return
	ram_cool = 0.45
	ram_spd = speed
	var dmg := CombatBalance.car_ram_damage(speed)
	if dmg > 0.0:
		hp -= dmg
		hostile = true
		_alert_allies()
	if hp <= 0.0:
		_die()
		return
	# 没死：掀翻 + 硬直（硬直期间不瞄准不开枪）
	stun = maxf(stun, 0.85)
	knock = forward * clampf(speed * 0.5, 0.0, 10.0)

# ---------------------------------------------------------------- AI
func _physics_process(delta: float) -> void:
	if ram_cool > 0.0:
		ram_cool = maxf(0.0, ram_cool - delta)
	if not alive:
		return
	# 兜底：掉进护城河 / 海里 / 掉到地图下面 → 拉回自己的岗位，别在水里继续开枪
	if global_position.y < -2.0 and home.length_squared() > 0.01:
		global_position = home + Vector3(0.0, 0.15, 0.0)
		velocity = Vector3.ZERO
		knock = Vector3.ZERO
	# 被车撞翻：只翻滚滑行，不瞄准不开枪
	if stun > 0.0:
		_tumble(delta)
		return
	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	alert_cd = maxf(0.0, alert_cd - delta)
	var ppos := Vector3.ZERO
	var have_p := player != null and is_instance_valid(player)
	if have_p:
		ppos = (player as Node3D).global_position
	scan_t -= delta
	if not hostile and scan_t <= 0.0:
		scan_t = 0.35
		if have_p and ppos.distance_to(global_position) < SIGHT and _los(ppos):
			hostile = true
			_alert_allies()   # 一名守军看到玩家，同据点一起进入战斗
	if not hostile:
		velocity.x = 0.0
		velocity.z = 0.0
		# 站岗：慢慢左右扫视
		vis_root.rotation.y = sin(Time.get_ticks_msec() * 0.0004 + float(idx)) * 0.7
		move_and_slide()
		return

	var to := ppos - global_position
	to.y = 0.0
	var d := to.length()
	var fwd := to.normalized() if d > 0.01 else Vector3.FORWARD
	vis_root.rotation.y = atan2(fwd.x, fwd.z) + PI   # 模型正面朝 -Z? 统一朝向玩家

	# ---- 露头 / 缩回循环：一组人不会同时站在枪口前 ----
	_peek_tick(delta)

	if is_on_wall() and strafe_t <= 0.0:
		strafe_t = 0.7
		strafe_dir = 1.0 if randf() < 0.5 else -1.0
	strafe_t -= delta

	var wish := Vector3.ZERO
	var engage := _engage_dist()
	if garrison:
		# 驻防：只在楼内的岗位之间挪动，绝不追出门外
		wish = _garrison_wish(ppos, d, fwd)
	elif not exposed:
		# 据点/遭遇战：缩回阶段往后撤，靠退步 + 侧移把身体藏到掩体后
		var right := Vector3(-fwd.z, 0.0, fwd.x)
		wish = -fwd * WALK * 0.9 + right * strafe_dir * 1.6
	else:
		if d > engage:
			wish = fwd * WALK
		# 站稳之后也不会定住：每 1.2~2.2 秒换一次横向位置（左右交替绕）
		repost_t -= delta
		if repost_t <= 0.0:
			repost_t = randf_range(1.2, 2.2)
			strafe_dir = 1.0 if randf() < 0.5 else -1.0
			strafe_t = randf_range(0.7, 1.3)
		if strafe_t > 0.0:
			strafe_t -= delta
			var right := Vector3(-fwd.z, 0.0, fwd.x)
			var amp := 2.4
			if role == 2:
				amp = 3.6       # 侧翼：横向位移最大，逼玩家不停转枪
			elif role == 1:
				amp = 1.5       # 掩护：小步调整，主要保持射界
			wish += right * amp * strafe_dir
		# 贴太近就往后撤一点，保持枪线
		if d < engage * 0.35:
			wish -= fwd * 2.0
		# 缰绳：超出岗位范围就往回走（据点守军不该追着玩家满街跑）
		if leash_radius > 0.0:
			var from_home := global_position - home
			from_home.y = 0.0
			if from_home.length() > leash_radius:
				var back := home - global_position
				back.y = 0.0
				wish = back.normalized() * WALK * 1.2
	# 挤开：队友之间保持间距，不会挤成一个"人堆"当靶子
	sep_push = _separation()
	wish += sep_push * 4.6
	# 不许下水 / 不许走下悬崖：下一步的地面比脚下低一大截就沿岸切向绕，绕不过去就站住
	if wish.length() > 0.3 and _fall_ahead(global_position, wish):
		var tangent := Vector3(-wish.z, 0.0, wish.x).normalized()
		if not _fall_ahead(global_position, tangent):
			wish = tangent * wish.length()
		elif not _fall_ahead(global_position, -tangent):
			wish = -tangent * wish.length()
		else:
			wish = Vector3.ZERO
	velocity.x = wish.x
	velocity.z = wish.z
	move_and_slide()

	# ---- 开火：只有"露头"阶段才打；缩回掩体时不开枪 ----
	# 这样玩家看到的永远是 1~2 个枪口，而不是一排人站着对射；
	# 想打掉某个守卫必须抓他露头的那一两秒，或者绕到侧翼。
	fire_cd -= delta
	if peek_settle > 0.0:
		peek_settle -= delta
	if not exposed:
		burst = 0
		burst_cd = 0.0
	elif burst > 0:
		burst_cd -= delta
		if burst_cd <= 0.0:
			burst -= 1
			burst_cd = 0.10
			_shoot(ppos, d)
	elif fire_cd <= 0.0 and peek_settle <= 0.0 and d < 46.0 and _los(ppos):
		# 突击组短点射压制；掩护/侧翼长点射封走位
		burst = 6 if role != 0 else 5
		burst_cd = 0.0
		fire_cd = randf_range(0.72, 1.24)

## 往前走一步会不会掉下去（水里 / 悬崖 / 码头边）。
## 用向下的射线判"前方地面比脚下低一大截"，比 xz 平面判定可靠：
## 站在码头栈桥（本身就是水面之上的建筑）上的人不会被误判成"在水里"。
func _fall_ahead(from: Vector3, dir: Vector3) -> bool:
	if dir.length() < 0.01:
		return false
	var space := get_world_3d().direct_space_state
	if space == null:
		return false
	var start := from + Vector3(0.0, 1.2, 0.0)
	var dist := clampf(dir.length(), 0.8, 1.8)
	var q := PhysicsRayQueryParameters3D.create(start,
		start + dir.normalized() * 1.5 + Vector3.DOWN * (2.0 + dist))
	q.collision_mask = 1
	q.exclude = [get_rid()]
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return true          # 前方没有地面（水面 / 悬空）
	return float(hit["position"].y) < from.y - 1.0

## 被车撞翻：翻滚滑行，硬直结束后自己站起来
func _tumble(delta: float) -> void:
	stun = maxf(0.0, stun - delta)
	velocity.x = knock.x
	velocity.z = knock.z
	knock = knock.move_toward(Vector3.ZERO, 7.0 * delta)
	velocity.y -= GRAVITY * delta
	if is_on_floor() and velocity.y < 0.0:
		velocity.y = -0.5
	move_and_slide()
	if vis_root == null:
		return
	if stun > 0.0:
		vis_root.rotation.x = lerp_angle(vis_root.rotation.x, -PI * 0.5,
				1.0 - exp(-14.0 * delta))
		vis_root.position.y = lerpf(vis_root.position.y, -0.55, 1.0 - exp(-14.0 * delta))
	else:
		knock = Vector3.ZERO
		vis_root.rotation.x = lerp_angle(vis_root.rotation.x, 0.0, 1.0 - exp(-10.0 * delta))
		vis_root.position.y = lerpf(vis_root.position.y, 0.0, 1.0 - exp(-10.0 * delta))

## 分工距离：突击组压到 12m，掩护组留在 24m 外，侧翼 17m 绕行
func _engage_dist() -> float:
	match role:
		0:
			return 12.0
		1:
			return 24.0
		2:
			return 17.0
	return ENGAGE_DIST

## ---------------------------------------------------------------- 驻防
## 驻防移动：只在建筑内的岗位之间挪动。
## 三条硬约束——不追出建筑、不换楼层、玩家在楼外也不追出去：
##   · 目标点永远是岗位表里的点（岗位都在同一层）；
##   · 被爆炸掀下楼梯 / 被挤出建筑范围 → 立刻拉回自己的原位；
##   · 站位时只在"能打到玩家"的岗位之间换位，其余时间原地固守。
## 露头 / 缩回循环。各人的时长按编号与职责错开：
## 突击组（role 0）露头更久、缩回更短（压得上）；掩护/侧翼露头短、缩回长（不硬顶）。
func _peek_tick(delta: float) -> void:
	peek_t -= delta
	if peek_t > 0.0:
		return
	if exposed:
		exposed = false
		peek_settle = 0.0
		peek_t = randf_range(0.70, 1.45) + (0.45 if role == 0 else -0.15)
	else:
		# 同时露头的人数上限（队伍规模的 6 成）：排到上限就再缩一会儿，
		# 保证玩家眼前永远不会出现"一排人站着对射"。
		var cap := maxi(1, int(ceil(float(_alive_allies()) * 0.7)))
		if _exposed_allies() >= cap:
			peek_t = randf_range(0.3, 0.65)
			return
		exposed = true
		# 刚冒头不会立刻开火：先抬枪，给玩家一个反应窗口
		peek_settle = randf_range(0.16, 0.38)
		peek_t = randf_range(1.0, 2.0) + (0.7 if role == 0 else -0.2)

## 同队还有几个活人 / 几个正露着头
func _alive_allies() -> int:
	var enc := get_parent()
	if enc == null:
		return 1
	var gs = enc.get("guards")
	if gs == null or not (gs is Array):
		return 1
	var n := 0
	for o in gs:
		if o != null and is_instance_valid(o) and bool(o.get("alive")):
			n += 1
	return maxi(n, 1)

func _exposed_allies() -> int:
	var enc := get_parent()
	if enc == null:
		return 0
	var gs = enc.get("guards")
	if gs == null or not (gs is Array):
		return 0
	var n := 0
	for o in gs:
		if o == self or o == null or not is_instance_valid(o):
			continue
		if bool(o.get("alive")) and bool(o.get("exposed")):
			n += 1
	return n

## 与队友的挤开力：靠太近就互相推开，避免全挤在同一个门口/沙袋后面
func _separation() -> Vector3:
	var enc := get_parent()
	if enc == null:
		return Vector3.ZERO
	var gs = enc.get("guards")
	if gs == null or not (gs is Array):
		return Vector3.ZERO
	var push := Vector3.ZERO
	for o in gs:
		if o == self or o == null or not is_instance_valid(o):
			continue
		if not bool(o.get("alive")):
			continue
		var rel: Vector3 = global_position - (o as Node3D).global_position
		rel.y = 0.0
		var l := rel.length()
		if l < 3.4 and l > 0.02:
			push += rel / l * ((3.4 - l) / 3.4)
	return push

## 驻防的"掩体点"：离自己最近、且看不见玩家的岗位。
## 缩回阶段往那里挪，身体就藏到沙袋 / 隔墙后面；找不到就往后撤两步。
func _garrison_cover_goal(ppos: Vector3) -> Vector3:
	var best := global_position
	var bd := 8.0
	for p in garrison_posts:
		var pp: Vector3 = p
		if absf(pp.y - home.y) > 1.5:
			continue
		var dd := pp.distance_to(global_position)
		if dd >= bd:
			continue
		if _los_from(pp, ppos):
			continue            # 站那儿能被看到，不算掩体
		bd = dd
		best = pp
	if bd < 8.0:
		return best
	var back := global_position - (ppos - global_position).normalized() * 1.8
	if not _in_bounds(back):
		back = global_position
	return back

func _garrison_wish(ppos: Vector3, d: float, fwd: Vector3) -> Vector3:
	# 掉层（被掀下楼梯）：直接拉回原位
	if global_position.y < home.y - 1.5:
		global_position = home
		return Vector3.ZERO
	# 出界（挤出建筑 / 被推到门外）：同样拉回
	if not _in_bounds(global_position):
		global_position = home
		return Vector3.ZERO
	var wish := Vector3.ZERO
	var goal := _garrison_goal(ppos) if exposed else _garrison_cover_goal(ppos)
	var step := goal - global_position
	step.y = 0.0
	if step.length() > 0.35:
		wish = step.normalized() * WALK
	# 玩家贴太近：往后退半步，但不能退到建筑外面去
	if d < 4.0:
		var back := -fwd * 1.2
		if _in_bounds(global_position + back):
			wish += back
	return wish

## 是否仍在驻防范围内（garrison_bounds 为空 = 不限制）
func _in_bounds(p: Vector3) -> bool:
	if garrison_bounds.size.x <= 0.0 or garrison_bounds.size.y <= 0.0:
		return true
	return garrison_bounds.has_point(Vector2(p.x, p.z))

## 驻防目标点：优先选"能看见玩家且离玩家最近"的岗位；
## 已经在射界内就原地固守；一个都看不到就退回自己的原位。
func _garrison_goal(ppos: Vector3) -> Vector3:
	if garrison_posts.is_empty():
		return global_position
	if _los(ppos):
		return global_position
	var best := global_position
	var best_score := INF
	for p in garrison_posts:
		var pp: Vector3 = p
		if absf(pp.y - home.y) > 1.5:
			continue
		if not _los_from(pp, ppos):
			continue
		var score := pp.distance_to(ppos)
		if score < best_score:
			best_score = score
			best = pp
	if best_score == INF:
		return home
	return best

## 从任意点出发的视线判定（驻防选岗位时用）
func _los_from(from: Vector3, target: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	if space == null:
		return false
	var a := from + Vector3(0.0, 1.35, 0.0)
	var b := target + Vector3(0.0, 1.1, 0.0)
	var ex: Array = [get_rid()]
	if player != null and is_instance_valid(player):
		ex.append(player.get_rid())
	if main != null and main.has_method("los_clear"):
		return bool(main.los_clear(a, b, ex, 0.18))
	var q := PhysicsRayQueryParameters3D.create(a, b)
	q.collision_mask = 1
	q.exclude = ex
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return true
	return a.distance_to(hit["position"]) >= a.distance_to(b) - 0.18

## 同据点联动：喊话 / 枪声让周围守军一起进入战斗（3 秒节流）
func _alert_allies() -> void:
	if alert_cd > 0.0:
		return
	alert_cd = 3.0
	var enc := get_parent()
	if enc != null and enc.has_method("alert_around"):
		enc.call("alert_around", global_position, 46.0, tag)

## 被同伴叫醒：立刻进入战斗，反应比自然发现更快
func alert() -> void:
	if not alive:
		return
	if not hostile:
		hostile = true
		fire_cd = minf(fire_cd, randf_range(0.30, 0.75))

## 与站岗警察同一套表现：曳光 + 命中概率结算（距离越远越不准），不穿墙
func _shoot(ppos: Vector3, d: float) -> void:
	_alert_allies()   # 枪声会惊动同据点守军
	var origin := global_position + Vector3(0.0, 1.20, 0.0)
	var aimv := ppos + Vector3(0.0, 1.1, 0.0)
	var dir := (aimv - origin).normalized()
	var sp := clampf(0.045 + d * 0.0009, 0.05, 0.13)
	dir = (dir + Vector3(randf_range(-sp, sp), randf_range(-sp, sp) * 0.5,
		randf_range(-sp, sp))).normalized()
	var wall_d := 70.0
	var endp := origin + dir * 70.0
	var space := get_world_3d().direct_space_state
	if space != null:
		var q := PhysicsRayQueryParameters3D.create(origin, endp)
		# 自己 / 同伙 / 玩家本体都不算"墙"：旧版排除了玩家却没算墙距，
		# 射线穿过玩家打到背后的楼，被当成 blocked → 守卫一发都打不中
		var ex: Array = _guard_rids()
		if player is CollisionObject3D:
			ex.append((player as CollisionObject3D).get_rid())
			if player.current_car != null:
				ex.append(player.current_car.get_rid())
			if player.current_heli != null and is_instance_valid(player.current_heli):
				ex.append(player.current_heli.get_rid())
		q.exclude = ex
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			endp = hit["position"]
			wall_d = origin.distance_to(endp)
	# 命中判定：弹道在打到墙之前擦过玩家胸口才算命中
	var to_p := aimv - origin
	var along := to_p.dot(dir)
	var hit_player := along > 0.5 and along < wall_d \
		and (to_p - dir * along).length() < 0.5
	if hit_player:
		endp = origin + dir * along
	if snd != null:
		snd.pitch_scale = randf_range(0.92, 1.08)
		snd.play()
	if main != null and main.has_method("tracer_fx"):
		main.tracer_fx(origin, endp)
	if not hit_player:
		if wall_d < 70.0 and main != null and main.has_method("impact_fx"):
			main.impact_fx(endp, (origin - endp).normalized(), false)
	elif player != null and is_instance_valid(player) and player.has_method("take_damage_routed"):
		# 命中率随距离平方衰减：贴脸准、远距离靠运气。
		# 比之前（0.60 / 52m）略准一档——守卫现在会缩掩体，输出窗口短，
		# 只靠"站着对射"提高难度会变成贴脸送死，用精度换压迫感更合理。
		var chance := 0.70
		if main != null and main.has_method("enemy_hit_chance"):
			chance = float(main.enemy_hit_chance(d, 0.70, 58.0, 0.09))
		if randf() < chance:
			player.take_damage_routed(7.0 * clampf(1.0 - d / 80.0, 0.45, 1.0), 4.0)

## 同据点同伴的身体不能挡自己的视线 / 弹道
func _guard_rids() -> Array:
	var enc := get_parent()
	if enc != null and enc.has_method("cop_rids"):
		var r: Array = enc.call("cop_rids")
		if not r.is_empty():
			return r.duplicate()
	return [get_rid()]

func _los(target: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	if space == null:
		return false
	var from := global_position + Vector3(0.0, 1.35, 0.0)
	var to := target + Vector3(0.0, 1.1, 0.0)
	var ex: Array = [get_rid()]
	if player != null and is_instance_valid(player):
		ex.append(player.get_rid())
	# 容差收到 0.18m：贴着墙/箱子后面就是看不见，不能隔墙开火
	if main != null and main.has_method("los_clear"):
		return bool(main.los_clear(from, to, ex, 0.18))
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collision_mask = 1
	q.exclude = ex
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return true
	return from.distance_to(hit["position"]) >= from.distance_to(to) - 0.18
