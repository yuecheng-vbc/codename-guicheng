extends SceneTree
## 银行场景自检：场景加载 / 结构完整性 / 抢劫扩展 API / 玩家物理进出

var city: Node
var bank: Node3D
var player: Node
var entered := 0
var exited := 0

func _key(code: int, pressed: bool) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = pressed
	Input.parse_input_event(e)

func _initialize() -> void:
	var packed: PackedScene = load("res://main.tscn")
	city = packed.instantiate()
	root.add_child(city)
	for i in 20:
		await process_frame
	# 关掉模式选择门并解除暂停，否则玩家不会响应输入
	var boot = city.get("story_boot")
	if boot != null:
		boot.call("_pick", "sandbox")
		for i in 4:
			await process_frame
	bank = city.get("bank")
	player = city.player_node
	if bank == null or player == null:
		print("FAIL bank/player missing")
		quit()
		return
	bank.player_entered.connect(func(): entered += 1)
	bank.player_exited.connect(func(): exited += 1)

	print("BANK pos=%s door=%s" % [str(bank.global_position.snappedf(0.1)), str(bank.door_global_position().snappedf(0.1))])
	print("SUMMARY %s" % bank.debug_summary())
	for kind in ["Counter", "Vault", "Alarm", "Cash", "Guard", "Hostage", "Camera", "Exit", "ATM"]:
		print("POINTS %s = %d" % [kind, bank.points(kind).size()])

	# 抢劫扩展 API 冒烟：只验证状态/信号不报错，不实现玩法
	bank.start_robbery()
	bank.raise_alarm()
	bank.open_vault()
	var got: int = bank.collect_cash(1200)
	print("API state=%d got=%d vault=%s alarm=%s" % [bank.state, got, str(bank.vault_open), str(bank.alarm_on)])
	bank.lock_down(true)
	print("LOCKDOWN state=%d gate=%s" % [bank.state,
		str(bank.back_gate_cs != null and bank.back_gate_cs.disabled)])
	bank.reset_robbery()
	print("RESET %s" % bank.debug_summary())

	await run_walk()
	await run_back_exit()
	print("SIGNALS entered=%d exited=%d" % [entered, exited])
	print("TEST_END")
	quit()

## 第二条动线：打开金库门后，从金库内部经员工后门走到室外
## 后墙封闭：金库内朝后墙走，应该被挡住，不能穿出建筑
func run_back_exit() -> void:
	bank.open_vault()
	player.global_position = bank.to_global(Vector3(0.0, 0.55, -10.0))
	player.rotation.y = 0.0
	player.velocity = Vector3.ZERO
	for i in 20:
		await physics_frame
	var z0: float = player.global_position.z
	_key(KEY_W, true)
	for i in 110:
		await physics_frame
	_key(KEY_W, false)
	for i in 3:
		await process_frame
	var z1: float = player.global_position.z
	var wall_z: float = bank.to_global(Vector3(0.0, 0.0, -14.0)).z
	print("BACK_BLOCK start=%.2f end=%.2f wall=%.2f inside=%s" % [
		z0, z1, wall_z, str(bank.is_inside())])
	print("BACK_OK=%s" % str(z1 > wall_z - 0.8 and bank.is_inside()))
	bank.reset_robbery()

func run_walk() -> void:
	var door: Vector3 = bank.door_global_position()
	player.fly_mode = false
	player.ui_lock = false
	player.global_position = Vector3(door.x, 0.55, door.z + 6.0)
	player.rotation.y = 0.0
	player.velocity = Vector3.ZERO
	for i in 20:
		await physics_frame
	var z0: float = player.global_position.z
	print("WALK start z=%.2f inside=%s" % [z0, str(bank.is_inside())])

	# 按住 W 从门外直走 2.5 秒（5.5m/s，约 13.7m），应穿过门洞进入大堂
	_key(KEY_W, true)
	for i in 150:
		await physics_frame
	_key(KEY_W, false)
	for i in 3:
		await process_frame
	var z1: float = player.global_position.z
	print("WALK in   z=%.2f delta=%.2f inside=%s door_shift=%.2f" % [
		z1, z1 - z0, str(bank.is_inside()), bank.door_shift])
	var ok_in: bool = bank.is_inside() and (z0 - z1) > 8.0

	# 再按住 S 原路退出
	_key(KEY_S, true)
	for i in 170:
		await physics_frame
	_key(KEY_S, false)
	for i in 3:
		await process_frame
	var z2: float = player.global_position.z
	print("WALK out  z=%.2f delta=%.2f inside=%s" % [z2, z2 - z1, str(bank.is_inside())])
	var ok_out: bool = not bank.is_inside() and (z2 - z1) > 8.0

	print("RESULT enter=%s exit=%s" % [str(ok_in), str(ok_out)])
