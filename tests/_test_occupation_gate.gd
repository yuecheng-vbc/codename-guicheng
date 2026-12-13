extends SceneTree
## 占领设施（M02 的三个装置）—— 不要求"先清光守卫"也能拆
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/_test_occupation_gate.gd

var main: Node
var player: Node
var fails := 0
var passes := 0

func ck(cond: bool, msg: String) -> void:
	if cond:
		passes += 1
	else:
		fails += 1
		print("FAIL  ", msg)

## 假的围栏：里面永远有 3 个活守卫（只用来验证"守卫没死也能拆"）
class FakeEnc extends Node:
	var n := 3
	func alive_count(_id: String) -> int:
		return n


func _initialize() -> void:
	root.size = Vector2i(960, 540)
	main = (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	for i in 40:
		await process_frame
	player = main.get("player_node")
	for n in main.find_children("*", "Node", true, false):
		var sc: Script = n.get_script()
		if sc != null and sc.resource_path.contains("StoryBootstrap"):
			var sv = n.get("save")
			if sv != null:
				sv.set("save_path", "user://occ_gate.json")
				sv.set("bak_path", "user://occ_gate.bak")
				sv.set("tmp_path", "user://occ_gate.tmp")
				sv.call("wipe")
			break
	paused = false
	# 关掉剧情，别让守卫来打玩家
	var enc = main.get("story_enc")
	if enc != null and enc.has_method("clear_all"):
		enc.call("clear_all")

	var Target = load("res://scripts/story/OccupationTarget.gd")
	var fake := FakeEnc.new()
	fake.name = "FakeEnc"
	main.add_child(fake)
	var t = Target.new()
	t.call("setup", "checkpoint_01", "checkpoint", "拆除检查站", player, main, fake)
	main.add_child(t)
	t.global_position = player.global_position + Vector3(0.0, 0.0, -2.0)
	for i in 5:
		await process_frame
	ck(int(t.get("hp")) > 0, "装置血量初始值异常")

	# 键盘 E：守卫还活着（3 个）
	var ev := InputEventKey.new()
	ev.keycode = KEY_E
	ev.physical_keycode = KEY_E
	ev.pressed = true
	t.call("_unhandled_key_input", ev)
	for i in 3:
		await process_frame
	ck(bool(t.get("done")), "守卫还活着时按 E 拆不掉检查站")
	print("OCCGATE_RESULT %d PASS / %d FAIL" % [passes, fails])
	quit(0 if fails == 0 else 1)
