extends SceneTree
## 地区指挥部：从一层走廊「真的走过去」上二楼（不许瞬移）
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/_test_hq_route.gd
##
## 这段以前没人测过：`_test_hq_walk` 在"走廊 → 楼梯厅"之间是瞬移接起来的，
## 所以军械库那排武器架 + 沙袋把梯脚门堵死时，测试一直是绿的。

var city: Node
var boot: Node
var player: Node
var world: Node
var hq: Node
var bld: Node
var fails := 0
var passes := 0

func ck(cond: bool, msg: String) -> void:
	if cond:
		passes += 1
		print("PASS  " + msg)
	else:
		fails += 1
		print("FAIL  " + msg)

func _key(code: Key, down: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = down
	Input.parse_input_event(ev)

func _walk(dir_yaw: float, frames: int) -> Vector3:
	player.rotation.y = dir_yaw
	player.velocity = Vector3.ZERO
	_key(KEY_W, true)
	for i in frames:
		await physics_frame
	_key(KEY_W, false)
	return player.global_position


func _initialize() -> void:
	city = (load("res://main.tscn") as PackedScene).instantiate()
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
	hq.call("start")
	hq.call("debug_clear_outer")
	hq.call("_on_terminal_used", "hq_control")
	for i in 60:
		await process_frame
	# 楼内守军留着（楼梯必须是"锁着"的状态），但停掉 AI 免得边测边被打死
	for g in hq.get("inner_guards"):
		if g != null and is_instance_valid(g):
			g.call("set_physics_process", false)
	player.ui_lock = false
	player.set("hp", 99999.0)
	var bpos: Vector3 = (bld as Node3D).global_position

	# ---- A) 未清场：楼梯口应当是"堵住"的 ----
	ck(bool(bld.get("stair_locked")), "楼内还没清场，楼梯却已经是解锁状态")
	player.global_position = Vector3(bpos.x - 10.9, 0.5, bpos.z - 9.8)
	var a := await _walk(-PI * 0.5, 150)     # 朝 +X（上梯方向）
	print("  A locked walk  local x=%.2f y=%.2f" % [a.x - bpos.x, a.y])
	ck(a.y < 1.2, "楼梯锁着的时候玩家还是爬上了二楼（y=%.2f）" % a.y)

	# ---- B) 清掉楼内守军 → 楼梯解锁 ----
	hq.call("debug_clear_interior")
	for i in 120:
		await process_frame
	ck(not bool(bld.get("stair_locked")), "清场后楼梯没解锁")
	ck(bool(hq.get("interior_cleared")), "清场后 interior_cleared 没置位")

	# ---- C) 从走廊一路走到二楼（四段，全部用脚走）----
	player.global_position = Vector3(bpos.x - 8.6, 0.5, bpos.z + 1.0)
	var p1 := await _walk(0.0, 150)          # 朝 -Z：走廊 → 军械库
	ck(p1.z - bpos.z < -2.0, "进不去军械库（local z=%.2f）" % (p1.z - bpos.z))

	player.global_position = Vector3(bpos.x - 8.6, 0.5, bpos.z - 8.2)
	var p2 := await _walk(PI * 0.5, 150)     # 朝 -X：军械库西移
	ck(p2.x - bpos.x < -9.8, "走不到梯脚门前（local x=%.2f）" % (p2.x - bpos.x))

	player.global_position = Vector3(bpos.x - 10.9, 0.5, bpos.z - 8.2)
	var p3 := await _walk(0.0, 150)          # 朝 -Z：穿过梯脚门进楼梯厅
	ck(p3.z - bpos.z < -9.4, "进不去楼梯厅（local z=%.2f）" % (p3.z - bpos.z))

	player.global_position = Vector3(bpos.x - 10.0, 0.5, bpos.z - 10.6)
	var p4 := await _walk(-PI * 0.5, 420)    # 朝 +X：上楼梯
	ck(p4.y > 3.9, "上不去二楼（local x=%.2f y=%.2f）" % [p4.x - bpos.x, p4.y])

	print("HQROUTE_DONE %d PASS / %d FAIL" % [passes, fails])
	quit(0 if fails == 0 else 1)
