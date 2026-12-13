extends SceneTree
## 外城扩建自检：规模 / 警局距离 / 四向桥车流 / 路面高度 / 节点统计

func _initialize() -> void:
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

	var oc: Node = city.get_node_or_null("OuterCity")
	print("OC_EXISTS=%s" % str(oc != null))
	if oc != null:
		print("OC_BLOCKS=%d BUILD_NODES=%d" % [oc.block_count, oc.get_child_count()])

	var st: Node3D = city.station
	var sp: Node3D = city.shop
	var dist := st.global_position.distance_to(sp.global_position)
	print("STATION=%s SHOP=%s DIST=%.1f" % [str(st.global_position.snappedf(0.1)),
		str(sp.global_position.snappedf(0.1)), dist])

	# 车流：路网节点数 / 车数 / 桥上有几台
	var ct: Node = city.city_traffic
	var on_bridge := 0
	var max_y := 0.0
	for c in city.traffic:
		var n: Node3D = c["node"]
		if n == null or not is_instance_valid(n):
			continue
		if n.global_position.y > 3.0:
			on_bridge += 1
		max_y = maxf(max_y, n.global_position.y)
	print("TRAFFIC nodes=%d edges=%d cars=%d on_bridge=%d max_y=%.2f" % [
		ct.pts.size(), ct._edge_count(), city.traffic.size(), on_bridge, max_y])

	var tlo: Node = city.get_node_or_null("TrafficLightsOuter")
	var tli: Node = city.get_node_or_null("TrafficLights")
	print("SIGNALS inner=%s outer=%s" % [str(tli != null), str(tlo != null)])
	var bus_lines: Array = []
	for b in city.buses:
		bus_lines.append("%s/%dstops" % [str((b["route"] as Array)[0]), (b["stops"] as Array).size()])
	print("BUS_LINES=%s" % str(bus_lines))

	var space: PhysicsDirectSpaceState3D = city.get_world_3d().direct_space_state
	for pt in [Vector3(360, 6, -40), Vector3(0, 6, 400), Vector3(440, 6, 440),
			Vector3(320, 6, 0), Vector3(0, 0.5, -95), Vector3(120, 6, 60),
			Vector3(296, 6, 118), Vector3(300, 6, 250), Vector3(-296, 6, -100),
			Vector3(0, 6, 296), Vector3(328, 6, 0), Vector3(392, 6, 0)]:
		var q := PhysicsRayQueryParameters3D.create(pt, Vector3(pt.x, -6, pt.z))
		q.collision_mask = 1
		var hit: Dictionary = space.intersect_ray(q)
		print("GROUND %s -> %s" % [str(pt), str(hit.get("position", "none"))])

	# 警察出警点：内城 / 外城环路 / 外城深处都应在玩家附近 55~160m 的路上
	for pp in [Vector3(-80.0, 0.2, -95.0), Vector3(320.0, 0.2, 40.0),
			Vector3(0.0, 0.2, 400.0), Vector3(440.0, 0.2, 440.0)]:
		city.player_node.global_position = pp
		var sp2: Vector3 = city._police_spawn_point()
		print("POLICE_SPAWN %s -> %s dist=%.1f" % [str(pp), str(sp2.snappedf(0.1)), sp2.distance_to(pp)])

	# 玩家落点：外城马路 / 滨河绿带 / 桥面，确认不会掉穿
	for pp in [Vector3(320.0, 3.0, 40.0), Vector3(296.0, 3.0, 118.0), Vector3(229.0, 8.0, 0.0)]:
		city.player_node.global_position = pp
		city.player_node.velocity = Vector3.ZERO
		for i in 50:
			await physics_frame
		print("PLAYER_LAND %s -> %s" % [str(pp), str(city.player_node.global_position.snappedf(0.1))])

	print("PEDS=%d VEHICLES=%d PARKED=%d NODES=%d" % [
		city.pedestrians.size(), city.vehicles.size(), city.parked_cars.size(), city.get_child_count()])

	# 四条桥的纵断面：从内城引道 150m 一直采样到外城 340m，检查没有断口
	for axis in ["x", "z"]:
		for sgn in [1.0, -1.0]:
			var prof := ""
			var miss := 0
			var t := 150.0
			while t <= 340.0:
				var pt: Vector3 = Vector3(t * sgn, 20.0, 0.0) if axis == "x" else Vector3(0.0, 20.0, t * sgn)
				var q2 := PhysicsRayQueryParameters3D.create(pt, Vector3(pt.x, -8.0, pt.z))
				q2.collision_mask = 1
				var h2: Dictionary = space.intersect_ray(q2)
				if h2.is_empty() or float(h2["position"].y) < -0.2:
					miss += 1
					prof += "X"
				else:
					prof += "%d" % int(round(float(h2["position"].y) * 10.0))
				t += 10.0
			print("BRIDGE_%s_%s miss=%d prof=%s" % [axis.to_upper(), "P" if sgn > 0 else "N", miss, prof])
	print("TEST_OUTER_DONE")
	quit()
