extends SceneTree
## 临时验证：模式选择门的鼠标可见 / 上下键 / Enter / 按钮信号
var city: Node
var boot: Node
var fails := 0

func _ok(c: bool, t: String) -> void:
	if c: print("PASS  " + t)
	else:
		fails += 1
		print("FAIL  " + t)

func _key(code: int) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = true
	return e

func _initialize() -> void:
	var packed: PackedScene = load("res://main.tscn")
	city = packed.instantiate()
	root.add_child(city)
	for i in 15:
		await process_frame
	boot = city.get("story_boot")
	_ok(boot != null, "BOOT")
	_ok(boot.get("gate") != null, "GATE exists")
	_ok(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "MOUSE visible")
	var btns: Array = boot.get("_gate_buttons")
	_ok(btns.size() >= 2, "BUTTONS >=2  n=%d" % btns.size())
	_ok(int(boot.get("_gate_index")) == 0, "DEFAULT index 0")
	boot.call("_input", _key(KEY_DOWN))
	_ok(int(boot.get("_gate_index")) == 1, "DOWN -> index 1")
	boot.call("_input", _key(KEY_UP))
	_ok(int(boot.get("_gate_index")) == 0, "UP -> index 0")
	# 鼠标点击等价于按钮 pressed 信号
	btns[0].emit_signal("pressed")
	await process_frame
	_ok(boot.get("gate") == null, "CLICK sandbox closes gate")
	_ok(not bool(paused), "UNPAUSED after pick")
	_ok(not bool(boot.get("started")), "SANDBOX not story")
	print("TEST_GATE_DONE fails=%d" % fails)
	quit()
