extends SceneTree
## 直升机生命周期压力测试（对应"被击毁后卡退报错"）
## 1) 飞行中被 station.reset_heli() 复位（剧情重置 / 玩家倒下）
## 2) 飞行中直升机被外部 queue_free（悬空引用自愈）
## 3) 击毁后同帧立刻复位
## 4) 击毁落地后玩家被打倒 → 全城载具复位
## 每个阶段之间都把状态打出来；有任何 SCRIPT ERROR 就说明还有残留问题。

var city: Node
var player: Node
var _fails := 0

func _ck(cond: bool, msg: String) -> void:
	if not cond:
		_fails += 1
		print("FAIL  %s" % msg)
	else:
		print("PASS  %s" % msg)

func _key(code: int, pressed: bool) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = pressed
	Input.parse_input_event(e)

func _initialize() -> void:
	city = (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(city)
	for i in 26:
		await process_frame
	paused = false
	var gate: Node = root.find_child("ModeGate", true, false)
	if gate != null:
		gate.queue_free()
	for i in 4:
		await process_frame
	player = city.get("player_node")
	player.ui_lock = false

	await _case1()
	await _case2()
	await _case3()
	await _case4()
	print("RESULT %s" % ("PASS" if _fails == 0 else "FAIL %d" % _fails))
	print("TEST_HELI_LIFECYCLE_DONE")
	quit()

func _station() -> Node:
	return city.get("station")

func _fresh_heli() -> Node:
	var st := _station()
	st.call("reset_heli")
	for i in 4:
		await physics_frame
	return st.get("heli")

func _board(h: Node) -> void:
	(h as Node3D).global_position = Vector3(-80.0, 38.0, -40.0)
	player.global_position = (h as Node3D).global_position + Vector3(2.4, 0.0, 0.0)
	player.velocity = Vector3.ZERO
	for i in 6:
		await physics_frame
	player.call("_try_enter_car")
	for i in 8:
		await physics_frame

func _step(n: int) -> void:
	for i in n:
		await process_frame

## 1) 飞行中复位
func _case1() -> void:
	var h: Node = await _fresh_heli()
	await _board(h)
	print("C1 enter cur=%s" % str(player.get("current_heli") == h))
	(h as Node3D).global_position = Vector3(-120.0, 48.0, 60.0)
	for i in 6:
		await physics_frame
	_station().call("reset_heli")
	await _step(240)
	var c1_cur = player.get("current_heli")
	print("C1 after reset cur_heli=%s hp=%.0f visible=%s pos=%s" % [
		str(c1_cur), player.hp, str(player.visible),
		str(player.global_position.snappedf(0.1))])
	_ck(c1_cur == null, "C1 reset while flying clears current_heli")
	_ck(bool(player.visible), "C1 player visible after reset")

## 2) 飞行中对方被外部直接释放
func _case2() -> void:
	var h: Node = await _fresh_heli()
	await _board(h)
	(h as Node3D).global_position = Vector3(-120.0, 52.0, 60.0)
	for i in 6:
		await physics_frame
	h.queue_free()
	for i in 6:
		await process_frame
	print("C2 diag processing=%s phys=%s inside=%s visible=%s" % [
		str(player.is_processing()), str(player.is_physics_processing()),
		str(player.is_inside_tree()), str(player.visible)])
	await _step(234)
	var c2_cur = player.get("current_heli")
	print("C2 after queue_free cur_heli=%s hp=%.0f visible=%s" % [
		str(c2_cur), player.hp, str(player.visible)])
	_ck(c2_cur == null, "C2 external free self-heals current_heli")
	_ck(bool(player.visible) and bool(player.is_physics_processing()), "C2 player restored to walk state")

## 3) 击毁后同帧复位
func _case3() -> void:
	var h: Node = await _fresh_heli()
	await _board(h)
	(h as Node3D).global_position = Vector3(0.0, 46.0, 80.0)
	for i in 6:
		await physics_frame
	h.call("take_hit", 99999.0)
	_station().call("reset_heli")
	await _step(300)
	var c3_cur = player.get("current_heli")
	print("C3 after crash+reset cur_heli=%s station_heli=%s hp=%.0f" % [
		str(c3_cur), str(_station().get("heli")), player.hp])
	_ck(c3_cur == null, "C3 crash+reset leaves no dangling heli")
	_ck(_station().get("heli") != null, "C3 station spawned a fresh heli")

## 4) 击毁落地后玩家被打倒 → reset_vehicles
func _case4() -> void:
	var h: Node = await _fresh_heli()
	await _board(h)
	(h as Node3D).global_position = Vector3(60.0, 34.0, -60.0)
	for i in 6:
		await physics_frame
	h.call("take_hit", 99999.0)
	await _step(200)
	if player.hp > 0.0:
		player.call("take_damage", 999.0)
	await _step(420)
	print("C4 knocked hp=%.0f pos=%s cur_heli=%s station_heli=%s" % [
		player.hp, str(player.global_position.snappedf(0.1)),
		str(player.get("current_heli")), str(_station().get("heli"))])
	_ck(player.hp > 0.0, "C4 player respawned after knock-out")
	_ck(player.get("current_heli") == null, "C4 no heli reference after respawn")
