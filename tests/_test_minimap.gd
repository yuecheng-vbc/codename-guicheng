extends SceneTree
## 小地图自检：数据量 / 小地图跟随 / 放大 / 缩放 / 关闭

func _initialize() -> void:
	root.size = Vector2i(1600, 900)
	var packed: PackedScene = load("res://main.tscn")
	var city: Node = packed.instantiate()
	root.add_child(city)
	for i in 24:
		await process_frame
	paused = false
	var _gate: Node = root.find_child("ModeGate", true, false)
	if _gate != null:
		_gate.queue_free()
	await process_frame

	var p: Node = city.player_node
	var mm = p.get("minimap")
	print("MINIMAP_EXISTS=%s" % str(mm != null))
	if mm == null:
		quit()
		return
	print("SMALL pos=%s size=%s large=%s" % [str(mm.position), str(mm.size), str(mm.is_large())])

	var bs: Array = city.map_buildings()
	var zs: Array = city.map_zones()
	var ls: Array = city.map_landmarks()
	print("DATA buildings=%d zones=%d landmarks=%d" % [bs.size(), zs.size(), ls.size()])
	var pose: Dictionary = p.map_pose()
	print("POSE pos2=%s dir=%s in_car=%s" % [str(pose["pos2"]), str(pose["dir"]), str(pose["in_car"])])
	print("HIT_MAP inside=%s outside=%s" % [
		str(mm.is_map_point(Vector2(30, 70))), str(mm.is_map_point(Vector2(700, 400)))])

	# 小地图滚轮缩放
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	wheel.position = Vector2(118, 122)
	mm._gui_input(wheel)
	print("WHEEL_SMALL zoom=%.2f" % mm.small_zoom)
	mm.small_zoom = 1.0

	# 鼠标可见时点在图上：Player 不应该把鼠标重新锁定/开枪
	var click2 := InputEventMouseButton.new()
	click2.button_index = MOUSE_BUTTON_LEFT
	click2.pressed = true
	click2.position = Vector2(30, 70)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	p._input(click2)
	print("PLAYER_MAP_GUARD mode=%d (visible=%d)" % [Input.mouse_mode, Input.MOUSE_MODE_VISIBLE])
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	# 模拟在小地图上按下左键：应该打开全城地图
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = Vector2(118, 122)
	mm._gui_input(click)
	for i in 4:
		await process_frame
	print("CLICK_OPEN large=%s map_open=%s" % [str(mm.is_large()), str(p.get("map_open"))])

	# 模拟 M 键：应该关闭
	var key := InputEventKey.new()
	key.keycode = KEY_M
	key.pressed = true
	mm._unhandled_key_input(key)
	for i in 4:
		await process_frame
	print("M_CLOSE large=%s map_open=%s" % [str(mm.is_large()), str(p.get("map_open"))])

	mm.open_large()
	for i in 4:
		await process_frame
	print("LARGE large=%s map_open=%s size=%s content=%s" % [
		str(mm.is_large()), str(p.get("map_open")), str(mm.size), str(mm.content)])
	var old_zoom: float = mm.zoom
	mm._zoom_at(mm.content.get_center(), 2.0)
	print("ZOOM %.2f -> %.2f scale=%.3f center=%s" % [
		old_zoom, mm.zoom, mm.map_scale, str(mm.center)])
	mm.close_large()
	for i in 4:
		await process_frame
	print("CLOSED large=%s map_open=%s size=%s" % [
		str(mm.is_large()), str(p.get("map_open")), str(mm.size)])
	print("TEST_MINIMAP_DONE")
	quit()
