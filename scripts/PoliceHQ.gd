extends Node
## 警察总局：管理整场追猎的波次与脱战判定
## 第 1 波：1 辆警车 + 1 名警察
## 第 2 波：3 辆警车，每车 4 名警察（第一波警察被击杀后出动）
## 第 3 波：1 架武装直升机（地面警力全灭后出动）
## 5 星通缉：不等波次，直接呼叫直升机增援；降星后撤离
## 警车会一直咬住玩家；只有离得太远（150m 外）且连续 2 分钟没有踪迹才结束追猎

const PoliceSquad = preload("res://scripts/Police.gd")
const Helicopter = preload("res://scripts/Helicopter.gd")

const WAVE2_CARS := 3
const WAVE2_CREW := 4
## 持续增援（银行报警后）：每轮加派的警车 / 警员数量逐轮增加，
## 直到玩家开车甩掉他们为止——警笛会一直从远处传来。
const SUSTAIN_CARS_MAX := 5
const SUSTAIN_CREW_MAX := 5
const SUSTAIN_GAP := 6.0        # 两轮增援之间的间隔（秒）
const INTERMISSION := 5.0
## 增援不许在玩家眼皮底下凭空出现：一律从 70m 外的路口来，且分批到。
## 首批也要留 3 秒空窗——"出警"得有个从远处赶来的过程，不能一报警就贴脸。
const SPAWN_MIN_DIST := 70.0
const SPAWN_FIRST_DELAY := 3.0
const SPAWN_STAGGER := 3.2
const FAR_DIST := 110.0
const FAR_TIME := 45.0         # 兜底值：算不出星级时才用（正常走 far_time()）
const STAR_HELI_CD := 28.0     # 五星直升机被击落后，重新呼叫的间隔

var main: Node
var player: Node
var sustain := false      # 持续增援模式：波次打光后继续加派，直到玩家甩掉警察
var sustain_round := 0    # 已经加派过几轮（规模逐轮变大）
var wave := 0
var units: Array = []
var heli: Node = null
var heli_from_stars := false   # 五星增援（不属于第 3 波）
var heli_cd := 0.0
var over := false
var pending := 0
var wait_t := 0.0
var far_t := 0.0
var warned := false
var squad_q: Array = []      # 待出场的警车（错峰，不一次性刷一堆）

func setup(main_node: Node) -> void:
	main = main_node
	player = main_node.player_node

## 切换持续增援模式（银行报警后调用）：波次打光后继续加派警车
func set_sustain(on: bool) -> void:
	sustain = on

func start() -> void:
	if wave != 0:
		return
	wave = 1
	if sustain:
		# 持续增援：起步就多来几辆（银行报警后的规模）
		_spawn_squads(2, 3)
	else:
		_spawn_squads(1, 1)

func _toast(text: String, color := Color(1.0, 0.78, 0.45)) -> void:
	if player != null and is_instance_valid(player) and player.has_method("show_toast"):
		player.show_toast(text, color)

## 追击结束：整条通缉直接清零（甩掉 / 击落直升机都算）。
## 旧版是结束之后才开始一颗一颗地掉星，★6 要再等 140+100+70+40+20 秒才干净
func _clear_wanted() -> void:
	if player != null and is_instance_valid(player) and player.has_method("clear_wanted"):
		player.call("clear_wanted")

# ---------------------------------------------------------------- 波次
## 排队出场：首批也要等 SPAWN_FIRST_DELAY，之后每 SPAWN_STAGGER 秒来一辆，
## 全部从玩家 70m 外的路口开过来——绝不整批同时刷出。
func _spawn_squads(cars: int, crew: int, first_delay := SPAWN_FIRST_DELAY) -> void:
	for i in cars:
		squad_q.append({"crew": crew, "t": first_delay + SPAWN_STAGGER * float(i)})

func _spawn_one(crew: int) -> void:
	if main == null or not is_instance_valid(main):
		return
	# 按队列序号轮换四个方位，几辆车不会挤在同一个路口"排队冒出来"
	# 高度由 police_spawn_point_far 给（桥上就是桥面），这里不要再压成 0.6
	var p: Vector3 = main.police_spawn_point_far(SPAWN_MIN_DIST, units.size() % 4)
	var u := PoliceSquad.new()
	u.name = "PoliceSquad%d_%d" % [wave, units.size() + 1]
	main.add_child(u)
	# 每支分队一个接近方位（正面 / 左翼 / 右翼 / 后方），多车不再全挤在玩家背后
	u.setup(main, p, crew, self, 999.0, units.size() % 4)
	units.append(u)

## 错峰出队（每帧推进）
func _process_squads(delta: float) -> void:
	if squad_q.is_empty():
		return
	for it in squad_q:
		it["t"] = float(it["t"]) - delta
	while not squad_q.is_empty() and float(squad_q[0]["t"]) <= 0.0:
		var it: Dictionary = squad_q.pop_front()
		_spawn_one(int(it["crew"]))

func _spawn_heli(from_stars := false) -> void:
	if heli != null and is_instance_valid(heli):
		return
	heli = Helicopter.new()
	heli.name = "PoliceHeli"
	main.add_child(heli)
	heli.setup(main, self)
	heli_from_stars = from_stars
	if from_stars:
		_toast("通缉 ★★★★★ · 警用直升机升空", Color(1.0, 0.38, 0.32))
	else:
		_toast("武装直升机进入战场 · 它会从空中扫射", Color(1.0, 0.55, 0.4))

func _launch_pending() -> void:
	var p := pending
	pending = 0
	if p == 2:
		wave = 2
		_spawn_squads(WAVE2_CARS, WAVE2_CREW)
	elif p == 3:
		wave = 3
		_spawn_heli(false)
	elif p == 4:
		# 持续增援：这一波打完不结束，再加派更大的一波
		_spawn_sustain_squads()

## 持续增援的一波：警车 / 警员数量随轮次增加，但有上限
func _spawn_sustain_squads() -> void:
	sustain_round += 1
	var cars := mini(SUSTAIN_CARS_MAX, 2 + sustain_round)
	var crew := mini(SUSTAIN_CREW_MAX, 3 + sustain_round)
	_toast("增援警力持续赶来 · 警笛从远处逼近", Color(1.0, 0.62, 0.35))
	_spawn_squads(cars, crew)

## 某支警力被清空（由 Police / Helicopter 调用，延迟到帧末处理）
func on_unit_cleared(unit: Node) -> void:
	call_deferred("_unit_cleared_now", unit)

func _unit_cleared_now(unit: Node) -> void:
	if over:
		return
	# 直升机不参与地面波次：单独结算，避免把"清空警车"的进度卡住
	if unit == heli:
		heli = null
		if wave == 3 and not sustain:
			_finish("直升机被击落 · 追猎结束", Color(0.65, 1.0, 0.68))
		else:
			heli_cd = STAR_HELI_CD
			heli_from_stars = false
			if sustain and pending == 0:
				# 持续增援：直升机没了就换地面警车接着来
				pending = 4
				wait_t = SUSTAIN_GAP
		return
	if pending > 0:
		return
	units.erase(unit)
	if not squad_q.is_empty():
		return       # 增援还在路上，别提前宣布清场
	if not units.is_empty():
		return
	if wave == 1:
		pending = 2
		wait_t = INTERMISSION
		_toast("第一波警力被清空 · 三辆警车正在赶来", Color(1.0, 0.72, 0.4))
	elif wave == 2:
		pending = 3
		wait_t = INTERMISSION + 1.5
		_toast("地面警力全灭 · 对方呼叫了空中支援", Color(1.0, 0.6, 0.35))
	elif wave == 3 and heli == null:
		if sustain:
			# 持续增援：打光一波还有下一波，警车不停从远处开来
			pending = 4
			wait_t = SUSTAIN_GAP
		else:
			_finish("直升机被击落 · 追猎结束", Color(0.65, 1.0, 0.68))

## 玩家甩掉了警察
func _lose_trail() -> void:
	_toast("警察失去了你的踪迹 · 追猎结束 · 通缉清零", Color(0.7, 0.95, 1.0))
	over = true
	squad_q.clear()
	_clear_wanted()
	if main != null and is_instance_valid(main):
		main.police_hunt_over()
	if heli != null and is_instance_valid(heli):
		heli.despawn()
	heli = null
	for u in units.duplicate():
		if u != null and is_instance_valid(u):
			u.despawn()
	units.clear()
	queue_free()

## 整场追猎结束（直升机被击落）
func _finish(msg: String, color: Color) -> void:
	over = true
	_toast(msg, color)
	_clear_wanted()
	if main != null and is_instance_valid(main):
		main.police_hunt_over()
	var tw := create_tween()
	tw.tween_interval(2.5)
	tw.tween_callback(queue_free)

func despawn_all() -> void:
	over = true
	for u in units.duplicate():
		if u != null and is_instance_valid(u):
			u.despawn()
	units.clear()
	if heli != null and is_instance_valid(heli):
		heli.despawn()
	heli = null
	queue_free()

# ---------------------------------------------------------------- 查询接口
func dist_to_player() -> float:
	var best := 9999.0
	for u in units:
		if u != null and is_instance_valid(u) and u.has_method("dist_to_player"):
			best = minf(best, float(u.dist_to_player()))
	if heli != null and is_instance_valid(heli) and heli.has_method("dist_to_player"):
		best = minf(best, float(heli.dist_to_player()))
	return best

## 当前通缉星级（0~5，剧情模式可到 6）
func _wanted() -> int:
	if player != null and is_instance_valid(player):
		return int(player.get("wanted"))
	return 0

## 甩掉警察需要保持距离的秒数：随通缉星级增加，★1 20 秒 → ★6 180 秒（三分钟封顶）
func far_time() -> float:
	if player != null and is_instance_valid(player) and player.has_method("escape_time"):
		return float(player.call("escape_time", _wanted()))
	return FAR_TIME

func cop_rids() -> Array:
	var out: Array = []
	for u in units:
		if u != null and is_instance_valid(u) and u.has_method("cop_rids"):
			out.append_array(u.cop_rids())
	return out

func scan_hit(origin: Vector3, dir: Vector3, max_d: float) -> Dictionary:
	var best := {}
	var bd := max_d
	for u in units:
		if u == null or not is_instance_valid(u) or not u.has_method("scan_hit"):
			continue
		var r: Dictionary = u.scan_hit(origin, dir, bd)
		if not r.is_empty() and float(r["d"]) <= bd:
			bd = float(r["d"])
			best = r
	return best

func hit_cop(unit: Node, idx: int, dmg: float) -> bool:
	if unit == null or not is_instance_valid(unit):
		return false
	if unit == heli:
		return unit.hit_heli(dmg)
	return unit.hit_cop(idx, dmg)

func blast(pos: Vector3, radius: float, dmg: float) -> void:
	for u in units.duplicate():
		if u != null and is_instance_valid(u) and u.has_method("blast"):
			u.blast(pos, radius, dmg)

## 被车辆撞击：转发给各小队（每个小队自己判定谁被撞到）
func car_hit_cops(car_pos: Vector3, forward: Vector3, speed: float,
		half_w := 1.5, nose := 2.2) -> bool:
	var hit := false
	for u in units:
		if u == null or not is_instance_valid(u):
			continue
		if not u.has_method("car_hit_cops"):
			continue
		if bool(u.call("car_hit_cops", car_pos, forward, speed, half_w, nose)):
			hit = true
	return hit

## 火箭弹 / 手雷是否碰到直升机
func proj_hit(pos: Vector3, r: float) -> bool:
	if heli == null or not is_instance_valid(heli) or heli.dead:
		return false
	return heli.global_position.distance_to(pos) < 2.2 + r

func hud_text() -> String:
	if pending == 2:
		return "警力集结中 · 三辆警车即将抵达"
	if pending == 3:
		return "地面警力清空 · 直升机正在接近"
	if pending == 4:
		return "增援警力持续赶来 · 警笛从远处逼近"
	if units.is_empty() and not squad_q.is_empty():
		return "警力正在赶来 · 保持移动"
	if far_t > 3.0:
		# 正在拉开距离：给玩家一个明确的"还差多久甩掉"倒计时
		return "警察正在搜索你 · 保持距离 %d 秒即可甩掉" % int(ceilf(far_time() - far_t))
	if heli != null and is_instance_valid(heli) and not heli.dead:
		var pct := int(clampf(heli.hp / 320.0, 0.0, 1.0) * 100.0)
		var tag := "武装直升机"
		if wave == 2:
			tag = "第 2 波 · 剩余警察 %d · 武装直升机" % _alive_cops()
		return "%s · 距离 %d m · 机体 %d%%" % [tag, int(dist_to_player()), pct]
	if wave == 2:
		return "第 2 波 · 3 辆警车 · 剩余警察 %d · 距离 %d m" % [_alive_cops(), int(dist_to_player())]
	if sustain:
		return "持续增援追捕 · 剩余警察 %d · 距离 %d m" % [_alive_cops(), int(dist_to_player())]
	return "正在被警察追击 · 距离 %d m" % int(dist_to_player())

func _alive_cops() -> int:
	var n := 0
	for u in units:
		if u != null and is_instance_valid(u) and u.has_method("alive_cops"):
			n += int(u.alive_cops())
	return n

func _process(delta: float) -> void:
	if over:
		return
	heli_cd = maxf(0.0, heli_cd - delta)
	_process_squads(delta)
	# 五星通缉：不等地面波次，直接叫空中支援（已有一架时不重复召唤）
	if heli == null and heli_cd <= 0.0 and wave > 0 and wave < 3 and _wanted() >= 5:
		_spawn_heli(true)
	# 降星后五星增援撤离；被击落的轨迹不算，避免把坠机中的飞机 "despawn" 掉
	if heli != null and is_instance_valid(heli) and heli_from_stars \
			and _wanted() < 5 and not heli.dead:
		heli.despawn()
		heli = null
		heli_from_stars = false
		heli_cd = 10.0
		_toast("通缉等级下降 · 直升机撤离", Color(0.8, 0.9, 1.0))
	if pending > 0:
		wait_t -= delta
		if wait_t <= 0.0:
			_launch_pending()
		return
	# 援兵还在路上（squad_q 非空）时也要参与脱战判定：
	# 玩家报警后立刻跑远，不能因为"第一辆车还没到"就把甩警倒计时卡住
	if units.is_empty() and heli == null and squad_q.is_empty():
		return
	if dist_to_player() > FAR_DIST:
		var ft := far_time()
		far_t += delta
		# 只在最后一段提醒一次（按星级决定提前量），不提前泄底
		if far_t > ft - minf(30.0, ft * 0.5) and not warned:
			warned = true
			_toast("警察快跟丢了 · 再保持距离 %d 秒就能甩掉他们" % int(ceilf(ft - far_t)),
				Color(0.8, 0.9, 1.0))
		if far_t > ft:
			_lose_trail()
	else:
		far_t = maxf(0.0, far_t - delta * 1.5)
		if far_t <= 0.0:
			warned = false
