extends SceneTree
## 地区指挥部"真能走进去"测试：模拟按 W，让玩家用脚走完
##   街边 → 大门 → 门厅 → 一层走廊 → 楼梯 → 二层 → 指挥室
## 光靠射线证明不了"人走得上去"，这里直接驱动玩家的物理。

var city: Node
var boot: Node
var player: Node
var world: Node
var hq: Node
var bld: Node

var fails := 0
var checks := 0
var walking := false

func _ok(cond: bool, tag: String) -> void:
	checks += 1
	if cond:
		print("PASS  " + tag)
	else:
		fails += 1
		print("FAIL  " + tag)

func _key(code: Key, down: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = down
	Input.parse_input_event(ev)

func _walk_on() -> void:
	if walking:
		return
	walking = true
	_key(KEY_W, true)

func _walk_off() -> void:
	if not walking:
		return
	walking = false
	_key(KEY_W, false)

func _run(frames: int) -> void:
	for i in frames:
		await physics_frame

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
	world = boot.get("world")
	hq = world.get("hq")
	bld = city.get("hq_building")
	world.call("register_locations")

	# 剧情推进到"门已开、楼梯已解锁"的状态
	hq.call("start")
	hq.call("debug_clear_outer")
	hq.call("_on_terminal_used", "hq_control")
	hq.call("debug_clear_interior")
	for i in 120:
		await process_frame
	# 本测试只验几何：把守军清掉，免得玩家被狙击倒下后被复活到城西医院
	var enc = world.get("enc")
	if enc != null:
		enc.call("clear_all")

	# ---- 1) 从街边走进大门 ----
	player.global_position = Vector3(9.5, 0.4, 352.0)
	player.rotation.y = -PI * 0.5      # 面朝 +X（楼的方向）
	player.velocity = Vector3.ZERO
	player.set("hp", 99999.0)
	await _run(10)
	_walk_on()
	await _run(180)
	_walk_off()
	var p1: Vector3 = player.global_position
	_ok(p1.x > 14.5, "WALK into entrance  x=%.2f (door at 13.1)" % p1.x)
	_ok(p1.z > 348.0 and p1.z < 356.0, "WALK through the doorway  z=%.2f" % p1.z)

	# ---- 2) 一层走廊里往里走 ----
	player.global_position = Vector3(16.0, 0.4, 352.0)
	player.rotation.y = -PI * 0.5
	player.velocity = Vector3.ZERO
	player.set("hp", 99999.0)
	await _run(10)
	_walk_on()
	await _run(180)
	_walk_off()
	var p2: Vector3 = player.global_position
	_ok(p2.x > 24.0, "WALK down the corridor  x=%.2f" % p2.x)

	# ---- 3) 上二楼（从梯脚往上走）----
	player.global_position = Vector3(14.6, 0.4, 341.4)
	player.rotation.y = -PI * 0.5      # 面朝 +X（楼梯方向）
	player.velocity = Vector3.ZERO
	player.set("hp", 99999.0)
	await _run(10)
	_walk_on()
	await _run(300)
	_walk_off()
	var p3: Vector3 = player.global_position
	_ok(p3.y > 3.6, "WALK up the stairs  y=%.2f (floor2 = 4.27)" % p3.y)
	_ok(p3.x > 25.0, "WALK reached stair top  x=%.2f" % p3.x)

	# ---- 4) 二层：警卫室 → 走廊 → 指挥室（四段动线）----
	# 4a) 楼梯顶出来在警卫室，先往西走到走廊门边
	player.global_position = Vector3(26.4, 4.4, 345.0)
	player.rotation.y = PI * 0.5      # 面朝 -X（西）
	player.velocity = Vector3.ZERO
	player.set("hp", 99999.0)
	await _run(10)
	_walk_on()
	await _run(300)
	_walk_off()
	var p4a: Vector3 = player.global_position
	_ok(p4a.x < 23.5, "WALK west in guard room  x=%.2f (corridor door at 21.6~23.6)" % p4a.x)

	# 4b) 穿过警卫室的门进走廊
	player.global_position = Vector3(22.6, 4.4, 345.0)
	player.rotation.y = PI             # 面朝 +Z
	player.velocity = Vector3.ZERO
	player.set("hp", 99999.0)
	await _run(10)
	_walk_on()
	await _run(180)
	_walk_off()
	var p4b: Vector3 = player.global_position
	_ok(p4b.z > 350.5, "WALK into 2F corridor  z=%.2f" % p4b.z)

	# 4c) 走廊里往东走
	player.global_position = Vector3(22.6, 4.4, 352.0)
	player.rotation.y = -PI * 0.5     # 面朝 +X（东）
	player.velocity = Vector3.ZERO
	player.set("hp", 99999.0)
	await _run(10)
	_walk_on()
	await _run(300)
	_walk_off()
	var p4c: Vector3 = player.global_position
	_ok(p4c.x > 29.5, "WALK east along corridor  x=%.2f" % p4c.x)

	# 4d) 穿过指挥室门口
	player.global_position = Vector3(31.4, 4.4, 351.0)
	player.rotation.y = PI             # 面朝 +Z（指挥室在北）
	player.velocity = Vector3.ZERO
	player.set("hp", 99999.0)
	await _run(10)
	_walk_on()
	await _run(180)
	_walk_off()
	var p4d: Vector3 = player.global_position
	_ok(p4d.z > 354.6, "WALK into command room  z=%.2f" % p4d.z)

	print("HQ_WALK_DONE checks=%d fails=%d" % [checks, fails])
	quit()
