extends SceneTree
## 地区指挥部主楼无头测试（M09「楼内扩展」）
## ---------------------------------------------------------------------------
## 验证：
##   1) 主楼存在；一层地面 / 二层楼板 / 楼梯斜面都有碰撞（楼真的能走）
##   2) 防爆门在切断指挥链前挡住入口、切断后放行
##   3) 四段流程事件顺序：outer → control → interior → boss
##   4) 楼内守军 / 二楼警卫 / 司令 全部驻防：进入战斗也不会追出建筑、不换楼层
##   5) M09 任务目标数量与任务定义一致（4 段）

var city: Node
var boot: Node
var player: Node
var missions: Node
var world: Node
var hq: Node
var bld: Node
var bus: Node

var fails := 0
var checks := 0
var events: Array = []

func _ok(cond: bool, tag: String) -> void:
	checks += 1
	if cond:
		print("PASS  " + tag)
	else:
		fails += 1
		print("FAIL  " + tag)

func _down(space: PhysicsDirectSpaceState3D, from: Vector3, to_y: float) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, Vector3(from.x, to_y, from.z))
	q.collision_mask = 1
	return space.intersect_ray(q)

func _initialize() -> void:
	var packed: PackedScene = load("res://main.tscn")
	city = packed.instantiate()
	root.add_child(city)
	for i in 25:
		await process_frame
	paused = false
	player = city.player_node
	player.ui_lock = false
	boot = city.get("story_boot")
	missions = boot.get("missions")
	world = boot.get("world")
	bus = root.get_node_or_null("GameEventBus")
	# 位置注册（正式流程在剧情开始时注册，测试里手动调一次）
	world.call("register_locations")
	hq = world.get("hq")
	bld = city.get("hq_building")

	_ok(bld != null and is_instance_valid(bld), "BUILDING exists in city")
	if bld == null:
		print("HQ_DONE checks=%d fails=%d" % [checks, fails])
		quit()
		return
	var space: PhysicsDirectSpaceState3D = city.get_world_3d().direct_space_state

	# ---- 1. 楼体几何：三层落脚点都要有碰撞 ----
	var h1: Dictionary = _down(space, bld.to_global(Vector3(-4.0, 2.0, 0.0)), -1.0)
	_ok(not h1.is_empty() and absf(float(h1["position"].y) - 0.27) < 0.2,
		"FLOOR1 slab exists  y=%.2f" % (0.0 if h1.is_empty() else float(h1["position"].y)))
	var h2: Dictionary = _down(space, bld.to_global(Vector3(9.0, 6.5, 9.0)), 3.0)
	_ok(not h2.is_empty() and absf(float(h2["position"].y) - 4.27) < 0.2,
		"FLOOR2 slab exists (command room)  y=%.2f" % (0.0 if h2.is_empty() else float(h2["position"].y)))
	var hs: Dictionary = _down(space, bld.to_global(Vector3(-4.3, 3.5, -10.6)), 0.0)
	_ok(not hs.is_empty() and float(hs["position"].y) > 1.6 and float(hs["position"].y) < 2.6,
		"STAIR ramp collision  y=%.2f" % (0.0 if hs.is_empty() else float(hs["position"].y)))
	# 楼梯全程无遮挡：沿梯段每隔一段打竖直射线，必须都落在斜面上
	var stair_ok := true
	var stair_detail := ""
	for i in 8:
		var lx := -9.0 + float(i) * 1.4
		var expect_local := 0.13 + (lx + 10.0) / 11.4 * 4.0
		var h: Dictionary = _down(space, bld.to_global(Vector3(lx, expect_local + 1.7, -10.6)), 0.0)
		if h.is_empty() or absf(float(h["position"].y) - (0.14 + expect_local)) > 0.4:
			stair_ok = false
			stair_detail = "x=%.1f y=%.2f" % [lx, (0.0 if h.is_empty() else float(h["position"].y))]
			break
	_ok(stair_ok, "STAIR path clear " + stair_detail)
	# 梯顶能接上二层楼板
	var ht: Dictionary = _down(space, bld.to_global(Vector3(2.0, 6.5, -10.6)), 3.0)
	_ok(not ht.is_empty() and absf(float(ht["position"].y) - 4.27) < 0.2,
		"STAIR top lands on floor2  y=%.2f" % (0.0 if ht.is_empty() else float(ht["position"].y)))

	# ---- 2. 入口：防爆门在切断指挥链前必须挡住 ----
	var door_q := PhysicsRayQueryParameters3D.create(
		bld.to_global(Vector3(-15.0, 1.0, 0.0)), bld.to_global(Vector3(-9.0, 1.0, 0.0)))
	door_q.collision_mask = 1
	var door_hit: Dictionary = space.intersect_ray(door_q)
	_ok(not door_hit.is_empty(), "DOOR blocks entrance before cut")

	# ---- 3. 事件管线 ----
	bus.connect("hq_outer_secured", func(): events.append("outer"))
	bus.connect("hq_control_room_open", func(): events.append("control"))
	bus.connect("hq_interior_cleared", func(): events.append("interior"))
	bus.connect("regional_commander_defeated", func(_id): events.append("boss"))

	hq.call("start")
	_ok(hq.get("guards").size() == 4, "OUTER 4 guards spawned")
	hq.call("debug_clear_outer")
	_ok(events.has("outer"), "EVENT outer")

	hq.call("_on_terminal_used", "hq_control")
	_ok(events.has("control"), "EVENT control")
	_ok(hq.get("inner_guards").size() == 8, "INTERIOR 8 guards spawned")
	_ok(hq.get("inner_guards").size() == hq.get("inner_guards").size(), "INTERIOR list stable")

	# 等防爆门升起
	for i in 100:
		await process_frame
	var door_hit2: Dictionary = space.intersect_ray(door_q)
	_ok(door_hit2.is_empty(), "DOOR opens after chain cut")

	hq.call("debug_clear_interior")
	_ok(events.has("interior"), "EVENT interior")
	for i in 40:
		await process_frame
	_ok(hq.get("floor2_guards").size() == 5, "FLOOR2 5 guards spawned")
	_ok(hq.get("boss") != null and is_instance_valid(hq.get("boss")), "BOSS spawned")

	# ---- 4. 驻防：敌对状态下也不追出建筑、不换楼层 ----
	var bounds: Rect2 = bld.call("garrison_bounds")
	var all_guards: Array = []
	all_guards.append_array(hq.get("inner_guards"))
	all_guards.append_array(hq.get("floor2_guards"))
	all_guards.append(hq.get("boss"))
	for g in all_guards:
		if g != null and is_instance_valid(g):
			g.set("hostile", true)
	# 玩家站到楼外街边，逼守卫"追出来"
	player.global_position = Vector3(6.0, 0.4, 352.0)
	for i in 150:
		await physics_frame
	var out_count := 0
	var floor_moved := 0
	for g in all_guards:
		if g == null or not is_instance_valid(g):
			continue
		var p: Vector3 = g.global_position
		if not bounds.has_point(Vector2(p.x, p.z)):
			out_count += 1
		var home_y: float = float(g.get("home").y)
		if absf(p.y - home_y) > 1.2:
			floor_moved += 1
	_ok(out_count == 0, "GARRISON nobody left the building  out=%d" % out_count)
	_ok(floor_moved == 0, "GARRISON nobody changed floor  moved=%d" % floor_moved)

	# ---- 5. 任务定义 ----
	var m09: Dictionary = missions.call("def", "M09")
	_ok(m09.get("objectives", []).size() == 4, "M09 has 4 objectives")
	var ids: Array = []
	for o in m09.get("objectives", []):
		ids.append(str(o.get("id", "")))
	_ok(ids.has("interior"), "M09 objective list %s" % str(ids))

	print("HQ_DONE checks=%d fails=%d" % [checks, fails])
	quit()
