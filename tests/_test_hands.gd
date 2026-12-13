extends SceneTree
## 第一人称持枪手回归测试
## 1) 9 把枪每把都有一双手（手雷单手），且手挂在 vm_root 下（会随摆动 / 后坐力 / 收枪隐藏）
## 2) 手由圆角盒组成、材质为无光照、位置与缩放有限
## 3) 收枪 / 快速换枪不泄漏、不报错

var city: Node
var player: Node
var fails := 0

func _ok(cond: bool, tag: String) -> void:
	if cond:
		print("PASS  " + tag)
	else:
		fails += 1
		print("FAIL  " + tag)

func _initialize() -> void:
	var packed: PackedScene = load("res://main.tscn")
	city = packed.instantiate()
	root.add_child(city)
	for i in 20:
		await process_frame
	paused = false
	var gate: Node = root.find_child("ModeGate", true, false)
	if gate != null:
		gate.queue_free()
		await process_frame
	player = city.player_node
	player.ui_lock = false

	var ids := ["p92", "socom", "smg", "shotgun", "rifle", "sniper", "minigun", "rpg", "grenade"]
	var expect := {"p92": 2, "socom": 2, "smg": 2, "shotgun": 2, "rifle": 2,
		"sniper": 2, "minigun": 2, "rpg": 2, "grenade": 1}
	for id in ids:
		player.give_weapon(id)
		player._equip(id)
		await process_frame
		var hr: Node = player.get("hand_root")
		_ok(hr != null and is_instance_valid(hr), "HANDS exist  %s" % id)
		if hr == null or not is_instance_valid(hr):
			continue
		_ok(hr.get_parent() == player.get("vm_root"), "HANDS under vm_root  %s" % id)
		_ok(hr.get_child_count() == int(expect[id]),
			"HANDS count=%d (want %d)  %s" % [hr.get_child_count(), int(expect[id]), id])
		var meshes := 0
		var unshaded := 0
		var finite := true
		for h in hr.get_children():
			if not (h is Node3D):
				continue
			var t: Transform3D = (h as Node3D).transform
			if not (t.origin.is_finite() and absf(t.basis.determinant() - 0.166375) < 0.01):
				finite = false
			for m in h.find_children("*", "MeshInstance3D", true, false):
				meshes += 1
				var mat := (m as MeshInstance3D).material_override
				if mat is StandardMaterial3D \
						and (mat as StandardMaterial3D).shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
					unshaded += 1
		_ok(meshes >= 8 * int(expect[id]), "HANDS rounded parts=%d  %s" % [meshes, id])
		_ok(unshaded == meshes, "HANDS all unshaded  %d/%d  %s" % [unshaded, meshes, id])
		_ok(finite, "HANDS transform finite  %s" % id)
	_ok(true, "WEAPON SWITCH loop start")
	for k in 3:
		for id in ids:
			player._equip(id)
	await process_frame
	_ok(player.get("hand_root") != null, "RAPID switch keeps hands")
	player._equip("")
	await process_frame
	var hr2: Node = player.get("hand_root")
	_ok(hr2 == null or not is_instance_valid(hr2), "UNEQUIP frees hands")

	print("TEST_HANDS_DONE fails=%d" % fails)
	quit()
