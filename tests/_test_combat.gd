extends SceneTree
## 战斗规则验证（对应本轮 6 条要求）
## 用法：godot --headless --path . -s scripts/_test_combat.gd
##
## A 子弹不穿墙：中间有墙 / 玩家贴墙 → 视线判定必须为"被挡"
## B 出警点：任何一次 police_spawn_point_far() 都不许落在 50m 内
## C 不许一次性刷一堆：第 2 波 3 辆车必须错峰出场 + 分队接近方位不同
## D 不许原地刷：偷警局直升机后，第一批追兵不在 50m 内
## E M02 守卫加强：三处据点守军 5 / 5 / 4 人，单兵血量上调，同据点联动
## F 警察不许站桩：下车后 4 秒内持续位移
## G 警察分工：突击 / 侧翼 / 远压三种角色，站位不能选到玩家背后
## H 重装兵：开阔地能打中，隔墙一发都打不中

var city: Node
var main: Node
var boot: Node
var player: Node
var fails := 0
var passes := 0

func ck(cond: bool, msg: String) -> void:
	if cond:
		passes += 1
	else:
		fails += 1
		print("FAIL  ", msg)


func _initialize() -> void:
	root.size = Vector2i(960, 540)
	city = (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(city)
	for i in 40:
		await process_frame
	main = city
	player = city.get("player_node")
	for n in city.find_children("*", "Node", true, false):
		var sc: Script = n.get_script()
		if sc != null and sc.resource_path.contains("StoryBootstrap"):
			boot = n
			break
	var sv = boot.get("save")
	if sv != null:
		sv.set("save_path", "user://combat_test.json")
		sv.set("bak_path", "user://combat_test.bak")
		sv.set("tmp_path", "user://combat_test.tmp")
		sv.call("wipe")
	# 走剧情模式：滨河绿带的据点坐标由 StoryWorld 在剧情世界里注册
	boot.call("_pick", "story_new")
	paused = false
	for i in 30:
		await process_frame

	await _test_los()
	await _test_spawn_point()
	await _test_waves()
	await _test_station_heli()
	await _test_guards()
	await _test_cop_movement()
	await _test_heavy()

	print("COMBAT_RESULT %d PASS / %d FAIL" % [passes, fails])
	quit(0 if fails == 0 else 1)



# ---------------------------------------------------------------- F 不许站桩
func _test_cop_movement() -> void:
	var Squad = load("res://scripts/Police.gd")
	var u = Squad.new()
	u.name = "MoveTestSquad"
	main.add_child(u)
	var pp: Vector3 = player.global_position
	# 这段要跑 4 秒实弹：给测试玩家临时高血量，别让它在测量途中被抬走
	var hp_keep := float(player.get("hp"))
	player.set("hp", 100000.0)
	# 放在玩家侧前方 18m：下车后应该进入"逼近 + 绕行"而不是站着
	var spawn := pp + Vector3(13.0, 0.6, 13.0)
	u.setup(main, spawn, 4, null)
	for i in 4:
		await process_frame
	u.set("phase", 1)          # Phase.FOOT
	u.call("_exit_car")
	var start := {}
	for c in (u.get("cops") as Array):
		if c.alive:
			start[c] = c.body.global_position
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 4000:
		await process_frame
	var still := 0
	var moved_min := 1e9
	for c in start.keys():
		if not c.alive:
			continue
		var d: float = c.body.global_position.distance_to(start[c])
		moved_min = minf(moved_min, d)
		if d < 1.0:
			still += 1
	ck(still == 0, "有 %d 名警察 4 秒内几乎没动（最少位移 %.2fm）" % [still, moved_min])
	print("     警察 4 秒内最少位移 %.2fm" % moved_min)
	# 走位之外还得真的能打：4 秒实弹一发不中说明开火链路被"挡"死了
	ck(float(player.get("hp")) < 100000.0, "警察 4 秒内一枪都没打中（开火链路断了）")

	# 分工：4 人里必须出现突击 / 侧翼 / 远压三种角色
	var roles: Array = []
	for c in (u.get("cops") as Array):
		if c.alive:
			roles.append(int(c.role))
	ck(roles.has(0) and roles.has(1) and roles.has(2), "警察未分工（roles=%s）" % str(roles))
	print("     警察角色分工 %s" % str(roles))

	# 站位必须在玩家这一侧：旧版把点算到玩家背后，警察会直接从玩家身上穿过去
	var same_side := 0
	var dist_ok := 0
	var need := 0
	var chest: Vector3 = pp + Vector3(0.0, 1.1, 0.0)
	for c in (u.get("cops") as Array):
		if not c.alive:
			continue
		need += 1
		var post: Vector3 = u.call("_pick_post", c, chest)
		var tc: Vector3 = c.body.global_position - pp
		tc.y = 0.0
		var tp: Vector3 = post - pp
		tp.y = 0.0
		if tp.length() > 0.1 and tc.normalized().dot(tp.normalized()) > 0.15:
			same_side += 1
		if tp.length() > 3.5 and tp.length() < 26.0:
			dist_ok += 1
	ck(same_side == need, "有 %d/%d 名警察的战术站位选到了玩家另一侧" % [need - same_side, need])
	ck(dist_ok == need, "有 %d/%d 名警察的站位距离越界（4~26m）" % [need - dist_ok, need])
	u.call("despawn")
	player.set("hp", hp_keep)
	player.call("_update_hp_bar")

# ---------------------------------------------------------------- A 穿墙
func _test_los() -> void:
	# 造一堵 4x4x0.4 的墙（z=0），玩家在 z=+5，敌人在 z=-5
	var wall := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(8.0, 6.0, 0.4)
	cs.shape = sh
	wall.add_child(cs)
	wall.position = Vector3(1000.0, 3.0, 0.0)
	main.add_child(wall)
	await process_frame

	var from := Vector3(1000.0, 1.6, -6.0)
	var to := Vector3(1000.0, 1.4, 6.0)
	ck(not bool(main.los_clear(from, to, [], 0.15)), "LOS 应被墙挡住（整面墙）")

	# 玩家贴着墙（墙离目标 0.3m）：旧版 0.6m 容差会判"看得见"→ 隔墙打人
	ck(not bool(main.los_clear(Vector3(1000.0, 1.6, -6.0), Vector3(1000.0, 1.4, 0.5), [], 0.15)),
		"LOS 贴墙不应判为通畅")

	# 墙外侧空档：应当通畅
	ck(bool(main.los_clear(Vector3(1000.0, 1.6, -6.0), Vector3(1000.0, 1.4, -1.0), [], 0.15)),
		"LOS 空档应通畅")
	ck(not bool(main.los_clear(Vector3(1000.0, 1.6, -6.0), Vector3(1000.0, 1.4, 6.0), [], 0.15)),
		"LOS 排除表为空时仍应被挡")

	# 命中率模型：越远越低，跑动更低
	var near := float(main.enemy_hit_chance(5.0))
	var far := float(main.enemy_hit_chance(40.0))
	ck(near > far, "命中率应随距离下降 (%.2f vs %.2f)" % [near, far])
	ck(far < 0.3, "40m 命中率应明显偏低（实际 %.2f）" % far)

	# 玩家子弹同样不许穿墙：射线必须停在墙面上
	var res: Dictionary = main.trace_shot(Vector3(1000.0, 1.6, -6.0), Vector3(0.0, 0.0, 1.0), [])
	ck(str(res["kind"]) == "static" and float(res["pos"].z) < -0.1,
		"子弹穿过了墙面（kind=%s z=%.2f）" % [str(res["kind"]), float(res["pos"].z)])
	wall.queue_free()


# ---------------------------------------------------------------- B 出警点
func _test_spawn_point() -> void:
	var bad := 0
	var min_d := 1e9
	for i in 24:
		var p: Vector3 = main.police_spawn_point_far(60.0)
		var d: float = p.distance_to(player.global_position)
		min_d = minf(min_d, d)
		if d < 50.0:
			bad += 1
	ck(bad == 0, "出警点有 %d 次落在 50m 内（最近 %.1fm）" % [bad, min_d])
	print("     出警点最近距离 %.1fm（24 次采样）" % min_d)


# ---------------------------------------------------------------- C 错峰出场
func _test_waves() -> void:
	var hq = (load("res://scripts/PoliceHQ.gd") as GDScript).new()
	hq.name = "TestHQ"
	main.add_child(hq)
	hq.setup(main)
	hq.set("wave", 2)
	hq.call("_spawn_squads", 3, 4)
	await process_frame
	await process_frame
	var n1: int = (hq.get("units") as Array).size()
	ck(n1 <= 1, "第 2 波第一帧就刷了 %d 辆（应 ≤1）" % n1)
	# 等 6 秒：3 辆应全部到齐；每辆"出生那一刻"的位置都要在 50m 外
	# （之后它们会开车追过来，所以只能在首次出现的帧取样）
	var first_d := {}
	var min_d := 1e9
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 12000:
		await process_frame
		for u in (hq.get("units") as Array):
			if u == null or not is_instance_valid(u):
				continue
			var id: int = int(u.get_instance_id())
			if first_d.has(id):
				continue
			var car = u.get("car")
			var gp: Vector3 = car.global_position if car != null else u.global_position
			var d: float = gp.distance_to(player.global_position)
			first_d[id] = d
			min_d = minf(min_d, d)
		if first_d.size() >= 3:
			break
	ck(first_d.size() == 3, "错峰后应有 3 辆警车（实际 %d）" % first_d.size())
	var too_close := 0
	for id in first_d.keys():
		if float(first_d[id]) < 50.0:
			too_close += 1
	ck(too_close == 0, "有 %d 辆警车生成在 50m 内（最近 %.1fm）" % [too_close, min_d])
	print("     第 2 波警车出生距离 最近 %.1fm" % min_d)

	# 多车合围：3 辆车不能都从同一个方位压过来
	var tactics := {}
	for u2 in (hq.get("units") as Array):
		if u2 != null and is_instance_valid(u2):
			tactics[int(u2.get("tactic"))] = true
	ck(tactics.size() >= 3, "3 辆警车只有 %d 个接近方位（应 ≥3）" % tactics.size())
	print("     警车接近方位 %s" % str(tactics.keys()))
	hq.call("despawn_all")


# ---------------------------------------------------------------- D 偷直升机
func _test_station_heli() -> void:
	for n in city.find_children("*", "Node", true, false):
		if n.has_method("on_heli_taken") and n.has_method("_launch_squads"):
			var before: int = (n.get("squads") as Array).size()
			n.call("on_heli_taken")
			await process_frame
			await process_frame
			var now: int = (n.get("squads") as Array).size()
			ck(now - before <= 1, "偷机后第一帧就刷了 %d 队（应 ≤1）" % (now - before))
			# 第一队必须离玩家 50m 以外
			var sq: Array = n.get("squads")
			if sq.size() > 0:
				var u = sq[sq.size() - 1]
				var car = u.get("car")
				var gp: Vector3 = car.global_position if car != null else u.global_position
				var d: float = gp.distance_to(player.global_position)
				ck(d >= 50.0, "偷机追兵生成在 %.1fm 内（应 ≥50m）" % d)
				print("     偷机追兵最近生成距离 %.1fm" % d)
			# 其余分队要错峰到达
			var t1 := Time.get_ticks_msec()
			while Time.get_ticks_msec() - t1 < 12000:
				await process_frame
				if (n.get("squads") as Array).size() >= 3 \
						and (n.get("squad_q") as Array).is_empty():
					break
			ck((n.get("squads") as Array).size() >= 3, "错峰后应有 ≥3 队追兵（实际 %d）" %
				(n.get("squads") as Array).size())
			return
	ck(false, "未找到 PoliceStation（偷机逻辑）")


# ---------------------------------------------------------------- E M02 守卫
func _test_guards() -> void:
	var world = boot.get("world")
	if world == null:
		ck(false, "未找到 StoryWorld")
		return
	world.call("spawn_targets")
	await process_frame
	await process_frame
	var enc = world.get("enc")
	var by_tag := {}
	for g in (enc.get("guards") as Array):
		var t := str(g.get("tag"))
		by_tag[t] = int(by_tag.get(t, 0)) + 1
	ck(int(by_tag.get("relay_01", 0)) == 5, "通信中继守军 %d 人（应 5）" % int(by_tag.get("relay_01", 0)))
	ck(int(by_tag.get("supply_01", 0)) == 5, "补给点守军 %d 人（应 5）" % int(by_tag.get("supply_01", 0)))
	ck(int(by_tag.get("checkpoint_01", 0)) == 4,
		"检查站守军 %d 人（应 4）" % int(by_tag.get("checkpoint_01", 0)))
	var hp_max := 0.0
	var hp_min := 1e9
	for g in (enc.get("guards") as Array):
		hp_max = maxf(hp_max, float(g.get("hp")))
		hp_min = minf(hp_min, float(g.get("hp")))
	ck(hp_max >= 150.0, "守军血量偏低（%.0f，应 ≥150）" % hp_max)
	ck(hp_min >= 185.0, "有守军血量只有 %.0f（M02 应 ≥185）" % hp_min)
	# 散开：任意两名守军不应挤在 1.5m 内
	var close_pairs := 0
	var gs: Array = enc.get("guards")
	for i in gs.size():
		for j in range(i + 1, gs.size()):
			if gs[i].global_position.distance_to(gs[j].global_position) < 1.5:
				close_pairs += 1
	ck(close_pairs == 0, "有 %d 对守军挤在 1.5m 内" % close_pairs)

	# 同据点联动：只打通信中继的一名守军，另外四名必须一起进入战斗
	var relay: Array = []
	for g in gs:
		if str(g.get("tag")) == "relay_01":
			relay.append(g)
	if relay.is_empty():
		ck(false, "未找到通信中继守军")
		return
	relay[0].call("take_hit", 10.0)
	await process_frame
	var awake := 0
	for g in relay:
		if bool(g.get("hostile")):
			awake += 1
	ck(awake == relay.size(), "同据点联动只唤醒 %d/%d 名守军" % [awake, relay.size()])
	print("     据点联动 %d/%d 人进入战斗" % [awake, relay.size()])

	# 能打中：把一名守军拉到 8m，90 发必须掉血（旧版射线穿过玩家打到墙 → 永远 blocked）
	var g0 = relay[0]
	g0.global_position = player.global_position + Vector3(8.0, 0.1, 0.0)
	var hp_keep2 := float(player.get("hp"))
	player.set("hp", 100000.0)
	var b2 := float(player.get("hp"))
	for i in 90:
		g0.call("_shoot", player.global_position, 8.0)
	var a2 := float(player.get("hp"))
	ck(a2 < b2, "守卫 90 发零命中（射线被玩家本体挡住）")
	print("     守卫 90 发造成 %.0f 伤害" % (b2 - a2))
	player.set("hp", hp_keep2)
	player.call("_update_hp_bar")

# ---------------------------------------------------------------- H 重装兵不穿墙
func _test_heavy() -> void:
	var Heavy = load("res://scripts/Heavy.gd")
	var h = Heavy.new()
	main.add_child(h)
	var pp: Vector3 = player.global_position
	h.setup(main, pp + Vector3(7.0, 0.0, 0.0))
	h.set("hostile", true)
	await process_frame

	# 开阔地：必须真的能打中（旧版射线没排除玩家，被判 blocked → 一发不掉血）
	var hp0 := float(player.get("hp"))
	player.set("hp", 5000.0)
	var before := float(player.get("hp"))
	for i in 90:
		h.call("_shoot")
	var after := float(player.get("hp"))
	ck(after < before, "重装兵开阔地 90 发零命中（射线被玩家本体挡住）")
	print("     重装兵 90 发造成 %.0f 伤害" % (before - after))

	# 隔墙：同样的 90 发，一滴血都不许掉
	var wall := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(0.4, 6.0, 9.0)
	cs.shape = sh
	wall.add_child(cs)
	wall.position = pp + Vector3(3.5, 3.0, 0.0)
	main.add_child(wall)
	await process_frame
	var b2 := float(player.get("hp"))
	for i in 90:
		h.call("_shoot")
	var a2 := float(player.get("hp"))
	ck(is_equal_approx(a2, b2), "重装兵隔墙打掉 %.1f 血（子弹穿墙）" % (b2 - a2))

	player.set("hp", hp0)
	player.call("_update_hp_bar")
	wall.queue_free()
	h.queue_free()
