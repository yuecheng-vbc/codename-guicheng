extends SceneTree
## 守卫战术：不许一排人同时露头、不许扎堆、但仍要真的在打
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/_test_guard_tactics.gd

var city: Node
var main: Node
var player: Node
var boot: Node
var world: Node
var enc: Node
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
		sv.set("save_path", "user://guard_tactics.json")
		sv.set("bak_path", "user://guard_tactics.bak")
		sv.set("tmp_path", "user://guard_tactics.tmp")
		sv.call("wipe")
	boot.call("_pick", "story_new")
	paused = false
	for i in 30:
		await process_frame
	world = boot.get("world")
	enc = world.get("enc")
	enc.call("clear_all")

	# 城中心十字路口：平地、无遮挡，方便观察"露头/缩回"
	var center := Vector3(-8.0, 0.3, 0.0)
	player.global_position = Vector3(-8.0, 0.4, 22.0)
	player.set("hp", 99999.0)
	player.set("ui_lock", false)
	player.ui_lock = false
	enc.call("spawn_squad", center, 6, "tac_test")
	for i in 20:
		await process_frame
	var gs: Array = enc.get("guards")
	ck(gs.size() >= 6, "没有刷出守卫")
	for g in gs:
		g.call("alert")   # 直接进入战斗，省掉视线判定
	for i in 30:
		await process_frame

	var alive_n := 0
	for g in gs:
		if g != null and is_instance_valid(g) and bool(g.get("alive")):
			alive_n += 1
	ck(alive_n > 0, "守卫全部阵亡")
	ck(bool(gs[0].get("hostile")), "守卫没有进入战斗状态")

	# 采样 12 秒：露头人数 / 开火人数 / 间距
	var samples := 0
	var exposed_sum := 0
	var exposed_max := 0
	var bursts_sum := 0
	var min_pair := 99.0
	var pair_sum := 0.0
	var pair_min_sum := 0.0
	var hp0 := float(player.get("hp"))
	var moved := 0.0
	var start_pos: Vector3 = (gs[0] as Node3D).global_position
	for i in 900:
		await physics_frame
		if i % 6 != 0:
			continue
		var ex := 0
		var bf := 0
		var pts: Array = []
		for g in gs:
			if g == null or not is_instance_valid(g) or not bool(g.get("alive")):
				continue
			if bool(g.get("exposed")):
				ex += 1
			if int(g.get("burst")) > 0:
				bf += 1
			pts.append((g as Node3D).global_position)
		samples += 1
		exposed_sum += ex
		exposed_max = maxi(exposed_max, ex)
		bursts_sum += bf
		var samp_min := 99.0
		for a in pts.size():
			for b in range(a + 1, pts.size()):
				var dd := (pts[a] as Vector3).distance_to(pts[b] as Vector3)
				min_pair = minf(min_pair, dd)
				samp_min = minf(samp_min, dd)
		pair_sum += samp_min
		pair_min_sum += 1.0
	moved = (gs[0] as Node3D).global_position.distance_to(start_pos)
	var avg_exposed := float(exposed_sum) / maxf(1.0, float(samples))
	var dmg := hp0 - float(player.get("hp"))
	print("TACT samples=%d avg_exposed=%.2f/%d max_exposed=%d avg_burst=%.2f min_pair=%.2f moved=%.1f dmg=%.1f" % [
		samples, avg_exposed, alive_n, exposed_max, float(bursts_sum) / maxf(1.0, float(samples)),
		min_pair, moved, dmg])
	ck(avg_exposed < float(alive_n) * 0.68,
		"平均同时露头 %.2f/%d 人（应 < 68%%）" % [avg_exposed, alive_n])
	ck(exposed_max <= int(ceil(float(alive_n) * 0.8)),
		"最多同时露头 %d/%d 人" % [exposed_max, alive_n])
	ck(float(bursts_sum) > 0.0, "守卫全程没有开过枪")
	ck(dmg > 0.0, "守卫一枪都没打中玩家（dmg=%.1f）" % dmg)
	var avg_pair := pair_sum / maxf(1.0, pair_min_sum)
	print("TACT avg_min_pair=%.2f worst=%.2f" % [avg_pair, min_pair])
	ck(avg_pair > 1.15, "守卫平均挤得太近（平均最近间距 %.2f m）" % avg_pair)
	ck(min_pair > 0.55, "守卫挤成一堆（最近间距 %.2f m）" % min_pair)
	ck(moved > 0.5, "守卫站在原地不动（位移 %.2f）" % moved)

	# 缩回期间不应该有枪口火光/开火：burst 只在 exposed 时推进
	var bad := 0
	for i in 200:
		await physics_frame
		for g in gs:
			if g == null or not is_instance_valid(g) or not bool(g.get("alive")):
				continue
			if not bool(g.get("exposed")) and int(g.get("burst")) > 0:
				bad += 1
	ck(bad < 12, "缩回掩体后仍在连发（%d 帧）" % bad)

	print("TACTICS_RESULT %d PASS / %d FAIL" % [passes, fails])
	quit(0 if fails == 0 else 1)
