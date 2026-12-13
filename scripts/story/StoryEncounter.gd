extends Node3D
## 剧情遭遇管理（StoryEncounter）—— 占领军卫兵的生成 / 命中 / 清场
## ---------------------------------------------------------------------------
## 接口对齐现有警力体系（scan_hit / cop_rids / hit_cop / blast），
## 这样 Player 的子弹、火箭、爆炸管线不用改就能打到剧情敌人。
## 与警局 / 警察总局互不接管：剧情卫兵只由任务系统生成与清理。

const Guard := preload("res://scripts/story/StoryGuard.gd")
const CombatBalance = preload("res://scripts/CombatBalance.gd")

var main: Node
var player: Node
var guards: Array = []          # Guard 实例
var _body_rids: Array = []      # 缓存：给射击射线排除用

func setup(m: Node, p: Node) -> void:
	main = m
	player = p

## 在目标点周围布一组卫兵（占用军据点守军）
## hp_override > 0 时整组用更高血量（据点守军比普通遭遇战更耐打）
## leash > 0 时这组人只在自己的岗位附近活动（不追出据点）
## 布点会避开水面：M02 的三个据点都贴着护城河，按半径散开时
## 有一角正好落在河上，守军一出生就"站在水面上"再掉进河里。
func spawn_squad(center: Vector3, count: int, tag: String, hp_override := 0.0,
		leash := 0.0) -> void:
	# 三圈散开：不再挤在内圈 3~6m，避免一发火箭把整队带走
	for i in count:
		var a := TAU * float(i) / maxf(1.0, float(count)) + 0.4
		var r := 4.6 + float(i % 3) * 2.6
		var off := Vector3(cos(a) * r, 0.0, sin(a) * r)
		var want: Vector3 = center + off + Vector3(randf_range(-0.6, 0.6), 0.0,
			randf_range(-0.6, 0.6))
		var pos := _dry_near(center, want)
		var g = spawn_guard_at(pos, tag, hp_override)
		if g != null:
			g.set("role", i % 3)   # 0 突击 / 1 掩护 / 2 侧翼
			if leash > 0.0:
				g.set("leash_radius", leash)

## 水面判定（护城河 / 池塘）：跟高度无关，站在岸上也要判出水
func _over_water(p: Vector3) -> bool:
	if main == null or not main.has_method("over_water_xz"):
		return false
	return bool(main.call("over_water_xz", p))

## 把布点从水面上收回到干地：沿"远离水"的方向往据点中心收，最多 6 次
func _dry_near(center: Vector3, want: Vector3) -> Vector3:
	var p := want
	for i in 6:
		if not _over_water(p):
			return p
		p = p.lerp(center, 0.3)
	return center

## 在精确位置生成一名卫兵（空降 / 据点 / Boss 都用这一条路径）
## guard 传入已 new 出来的脚本实例（如 RegionalCommander）；不传则用普通卫兵。
func spawn_guard_at(pos: Vector3, tag_name: String, hp_override := 0.0,
		guard: Node = null) -> Node:
	var g = guard
	if g == null:
		g = Guard.new()
	g.main = main
	g.player = player
	g.tag = tag_name
	g.idx = guards.size()
	g.home = pos
	g.name = "StoryGuard_%d" % g.idx
	g.position = pos + Vector3(0.0, 0.1, 0.0)
	add_child(g)
	g.build()
	if hp_override > 0.0:
		g.set("hp", hp_override)
	guards.append(g)
	_body_rids.append(g.get_rid())
	return g

## 清掉某一标签的全部卫兵（围剿结束 / 据点清场），不影响占领目标与警局守卫
func clear_tag(tag_name: String) -> void:
	for i in range(guards.size() - 1, -1, -1):
		var g = guards[i]
		if g != null and is_instance_valid(g) and str(g.get("tag")) == tag_name:
			g.queue_free()
			guards.remove_at(i)

## 同据点联动：一名卫兵发现/被袭击，附近同标签守军一起进入战斗
## （旧版各打各的，玩家可以一个一个点掉，据点毫无"守军"感）
func alert_around(pos: Vector3, radius: float, tag_name := "") -> void:
	for g in guards:
		if g == null or not is_instance_valid(g) or not bool(g.get("alive")):
			continue
		if tag_name != "" and str(g.get("tag")) != tag_name:
			continue
		if g.global_position.distance_to(pos) > radius:
			continue
		if g.has_method("alert"):
			g.call("alert")

func alive_count(tag: String) -> int:
	var n := 0
	for g in guards:
		if g.alive and g.tag == tag:
			n += 1
	return n

func clear_all() -> void:
	for g in guards:
		if is_instance_valid(g):
			g.queue_free()
	guards.clear()
	_body_rids.clear()

# ---------------------------------------------------------------- 命中接口（对齐警力）
func cop_rids() -> Array:
	return _body_rids

func scan_hit(origin: Vector3, dir: Vector3, max_d: float) -> Dictionary:
	var best := {}
	for g in guards:
		if not g.alive:
			continue
		var c: Vector3 = g.global_position + Vector3(0.0, 1.05, 0.0)
		var to := c - origin
		var along := to.dot(dir)
		if along < 0.0 or along > max_d:
			continue
		if (to - dir * along).length() < 0.55:
			if best.is_empty() or along < float(best["d"]):
				best = {"d": along, "unit": self, "idx": g.idx}
	return best

## 玩家子弹命中（Main.shot_cop 转发到这里）
func hit_cop(idx: int, dmg: float) -> bool:
	for g in guards:
		if g.idx == idx and g.alive:
			return g.take_hit(dmg)
	return false

func drop_position(idx: int) -> Vector3:
	for g in guards:
		if g.idx == idx:
			return g.global_position
	return Vector3.ZERO

func blast(pos: Vector3, radius: float, dmg: float) -> void:
	for g in guards:
		if not g.alive:
			continue
		var d: float = g.global_position.distance_to(pos)
		if d > radius:
			continue
		g.take_hit(dmg * clampf(1.0 - d / radius, 0.25, 1.0))

## 被车辆撞击：车头盒内的卫兵按车速扣血并被掀翻（够快直接撞死）
## 和常规警察走同一套 CombatBalance 参数，手感一致
func car_hit_cops(car_pos: Vector3, forward: Vector3, speed: float,
		half_w := 1.5, nose := 2.2) -> bool:
	var hit := false
	for g in guards:
		if g == null or not is_instance_valid(g) or not g.alive:
			continue
		if not CombatBalance.car_box_hit(g.global_position + Vector3(0.0, 0.9, 0.0),
				car_pos, forward, half_w, nose):
			continue
		hit = true
		if g.has_method("car_hit"):
			g.call("car_hit", forward, speed)
	return hit

func any_alive_near(pos: Vector3, radius: float) -> bool:
	for g in guards:
		if g.alive and g.global_position.distance_to(pos) <= radius:
			return true
	return false

func _process(_delta: float) -> void:
	_body_rids.clear()
	for g in guards:
		if is_instance_valid(g):
			_body_rids.append(g.get_rid())
