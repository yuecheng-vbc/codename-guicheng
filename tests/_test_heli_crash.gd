extends SceneTree
## 玩家驾驶警察局直升机被击毁：不报错、引用立刻清空
## 复现过的崩溃：station.heli 在节点 queue_free 后仍指向已释放实例，
## 剧情 PoliceAssault 每帧 var h: Node = station.get("heli") → SCRIPT ERROR 卡死

var city: Node
var player: Node
var station: Node
var assault: Node
var fails := 0

func _ok(c: bool, t: String) -> void:
	if c:
		print("PASS  " + t)
	else:
		fails += 1
		print("FAIL  " + t)

func _initialize() -> void:
	var packed: PackedScene = load("res://main.tscn")
	city = packed.instantiate()
	root.add_child(city)
	for i in 30:
		await process_frame
	paused = false
	var gate: Node = root.find_child("ModeGate", true, false)
	if gate != null:
		gate.queue_free()
		await process_frame

	player = city.get("player_node")
	station = city.get("station")
	# 剧情 M04 的监听节点：heli_watch 开着时每帧读 station.heli
	var boot: Node = city.get("story_boot")
	var world: Node = boot.get("world") if boot != null else null
	assault = (load("res://scripts/story/PoliceAssault.gd") as GDScript).new()
	city.add_child(assault)
	assault.call("setup", city, player, world)
	assault.set("heli_watch", true)

	var h: Node = station.get("heli")
	_ok(h != null and is_instance_valid(h), "BOOT 停机坪有直升机")

	# 真实上机路径（等同在停机坪按 F）
	player.call("_enter_heli", h)
	for i in 10:
		await process_frame
	_ok(player.get("current_heli") == h, "ENTER current_heli 指向该机")
	_ok(bool(h.get("driving")), "ENTER driving=true")

	# 起飞一点再击毁
	(h as Node3D).global_position += Vector3(0.0, 8.0, 0.0)
	await process_frame
	h.call("take_hit", 999999.0)
	_ok(bool(h.get("dead")), "HIT 机体判定为击毁")
	_ok(player.get("current_heli") == null, "HIT 玩家已下机（current_heli 清空）")
	_ok(station.get("heli") == null, "HIT station.heli 立刻清空（不等释放）")

	# 让坠落补间走完 → queue_free 真正发生；这期间 PoliceAssault 每帧都在读
	for i in 20:
		await process_frame
	await create_timer(2.8).timeout
	for i in 20:
		await process_frame
	_ok(not is_instance_valid(h), "FREE 旧机已释放")
	_ok(station.get("heli") == null, "FREE station.heli 仍为空（没有悬空引用）")
	_ok(city.call("nearest_heli", (player as Node3D).global_position, 40.0) == null,
		"FREE nearest_heli 不再返回已释放实例")

	# 复位：能补一架新的，且载具整体复位不报错
	station.call("reset_heli")
	for i in 10:
		await process_frame
	var h2: Node = station.get("heli")
	_ok(h2 != null and is_instance_valid(h2) and h2 != h, "RESET 补了一架新机")
	_ok(bool(h2.call("can_enter")), "RESET 新机可上")

	# 再打爆一次，然后走死亡复位（reset_vehicles），确认不踩已释放引用
	h2.call("take_hit", 999999.0)
	await create_timer(2.8).timeout
	for i in 10:
		await process_frame
	city.call("reset_vehicles")
	for i in 20:
		await process_frame
	_ok(station.get("heli") != null and is_instance_valid(station.get("heli")),
		"RESET_VEHICLES 全城复位后停机坪有可用机")

	print("TEST_HELI_CRASH_DONE fails=%d" % fails)
	quit()
