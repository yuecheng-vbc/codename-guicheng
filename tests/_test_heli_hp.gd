extends SceneTree
## 直升机血量 / 伤害路由自检：
## 1) 机体血量应是 2700（原 900 的三倍）
## 2) 玩家在机上时受击 → 掉机体血量，玩家血量不变
## 3) 步行时受击 → 正常掉玩家血量

var city: Node
var player: Node

func _initialize() -> void:
	var packed: PackedScene = load("res://main.tscn")
	city = packed.instantiate()
	root.add_child(city)
	for i in 20:
		await process_frame
	paused = false
	var gate: Node = root.find_child("ModeGate", true, false)
	if gate != null:
		gate.queue_free()
	await process_frame
	player = city.player_node
	player.ui_lock = false

	var st: Node = city.get("station")
	if st == null or st.get("heli") == null:
		print("NO_STATION_HELI")
		quit()
		return
	var heli: Node = st.get("heli")
	print("HELI_MAX hp=%.0f max=%.0f" % [heli.hp, heli.MAX_HP])

	# 放到空中，玩家上机
	heli.global_position = Vector3(-80.0, 32.0, -40.0)
	player.global_position = heli.global_position + Vector3(3.0, 0.5, 0.0)
	for i in 4:
		await physics_frame
	player._enter_heli(heli)
	for i in 6:
		await physics_frame
	print("IN_HELI cur=%s flying=%s" % [
		str(player.current_heli == heli), str(heli.get("driving"))])

	var php0: float = player.hp
	var hhp0: float = heli.hp
	# 模拟警察 MP5 命中：基础 6 伤 ×4
	player.take_damage_routed(6.0, 4.0)
	for i in 3:
		await physics_frame
	print("HIT_ROUTED heli=%.0f->%.0f player=%.0f->%.0f" % [
		hhp0, heli.hp, php0, player.hp])

	# 模拟警用直升机机炮 31 伤
	var hhp1: float = heli.hp
	player.take_damage_routed(31.0, 1.0)
	for i in 3:
		await physics_frame
	print("HIT_CANNON heli=%.0f->%.0f player=%.0f" % [hhp1, heli.hp, player.hp])

	# 打光机体：应坠机并把玩家放出来，玩家血量回到 100
	heli.take_hit(heli.hp)
	for i in 6:
		await physics_frame
	print("CRASH dead=%s in_heli=%s player_hp=%.0f" % [
		str(heli.get("dead")), str(player.current_heli != null), player.hp])

	# 步行状态：伤害应回到玩家身上
	player.global_position = Vector3(-80.0, 0.5, -40.0)
	for i in 6:
		await physics_frame
	var php2: float = player.hp
	player.take_damage_routed(10.0, 4.0)
	for i in 3:
		await physics_frame
	print("ON_FOOT player=%.0f->%.0f (expect -10)" % [php2, player.hp])
	print("TEST_HELI_HP_DONE")
	quit()
