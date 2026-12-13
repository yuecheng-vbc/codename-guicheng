extends SceneTree
## 车流不在路上跑 / 开在水上 —— 30 秒长跑回归
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/_test_traffic_road.gd
##
## 车流的每条路都在 80m 网格上（x 或 z 是 80 的倍数），车道偏移最大 4.6m，
## 警笛让行再加 2.4m。所以任意一辆车离最近路中线超过 10m、或者高度和路面不符，
## 都说明它在"乱走 / 开到水上"。

var city: Node
var main: Node
var traffic: Node
var fails := 0
var passes := 0

func ck(cond: bool, msg: String) -> void:
	if cond:
		passes += 1
	else:
		fails += 1
		print("FAIL  ", msg)

func _road_off(x: float, z: float) -> float:
	# fposmod：负数坐标也要算对（fmod 保留被除数符号，会把 -329 算成距路 89m）
	var dx := absf(fposmod(x + 40.0, 80.0) - 40.0)
	var dz := absf(fposmod(z + 40.0, 80.0) - 40.0)
	return minf(dx, dz)


func _initialize() -> void:
	root.size = Vector2i(960, 540)
	city = (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(city)
	for i in 40:
		await process_frame
	main = city
	traffic = city.get("city_traffic")
	var gate: Node = root.find_child("ModeGate", true, false)
	if gate != null:
		gate.queue_free()
	paused = false

	var worst_off := 0.0
	var worst_car := ""
	var wet := 0
	var airborne := 0
	var max_ko := 0.0
	for step in 1600:
		await physics_frame
		for c in main.get("traffic"):
			var n = c.get("node")
			if n == null or not is_instance_valid(n):
				continue
			var p: Vector3 = (n as Node3D).global_position
			var off := _road_off(p.x, p.z)
			var ko: Vector3 = c.get("knock_off", Vector3.ZERO)
			if ko.length() > max_ko:
				max_ko = ko.length()
			if off > worst_off:
				worst_off = off
				worst_car = "(%0.1f,%0.1f, y=%0.2f) ko=%.1f cur=%.1f wp=%d/%d nodes=%s" % [
					p.x, p.z, p.y, ko.length(), float(c.get("cur", 0.0)),
					int(c.get("wp", 0)), (c.get("path", []) as Array).size(),
					str(c.get("nodes", []))]
			if bool(main.call("in_pond", p, 0.0)):
				wet += 1
			# 高度必须和"这条路在这个位置该有的高度"一致（含桥面 / 引桥坡度）
			var want_y: float = 0.02
			if traffic != null and traffic.has_method("_y"):
				want_y = float(traffic.call("_y", p.x, p.z))
			if absf(p.y - want_y) > 0.8:
				airborne += 1
	ck(worst_off < 14.0, "有车流偏离路中线 %.1f m %s" % [worst_off, worst_car])
	ck(wet == 0, "车流累计 %d 次泡在水里" % wet)
	ck(airborne == 0, "车流累计 %d 次高度异常（飞起 / 沉底）" % airborne)
	var moving := 0
	for c in main.get("traffic"):
		if float(c.get("cur", 0.0)) > 1.0:
			moving += 1
	ck(moving >= 40, "车流大面积堵死：只有 %d/72 台在动" % moving)
	print("TRAFFIC_ROAD moving=%d" % moving)
	print("TRAFFIC_ROAD max_knock_off=%.2f" % max_ko)
	print("TRAFFIC_ROAD worst_off=%.2f wet=%d airborne=%d cars=%d" % [
		worst_off, wet, airborne, main.get("traffic").size()])
	print("TRAFFIC_ROAD_DONE %d PASS / %d FAIL" % [passes, fails])
	quit(0 if fails == 0 else 1)
