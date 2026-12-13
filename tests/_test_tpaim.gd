extends SceneTree
## 第三人称弹道一致性：准星（相机轴）打哪儿就中哪儿，
## 枪口位置用于曳光弹起点（不参与判定），并核对两者相对关系。

const Weapons = preload("res://scripts/Weapons.gd")

var fails := 0
var checks := 0
var city: Node
var p: Node
var cam: Camera3D

func _ok(c: bool, tag: String) -> void:
	checks += 1
	if c:
		print("PASS  " + tag)
	else:
		fails += 1
		print("FAIL  " + tag)

func _initialize() -> void:
	city = load("res://main.tscn").instantiate()
	root.add_child(city)
	for i in 20:
		await process_frame
	paused = false
	p = city.get("player_node")
	# 机场跑道：平坦、无遮挡
	p.global_position = Vector3(-740.0, 0.30, 0.0)
	p.rotation.y = 0.0
	p.set("pitch", 0.0)
	p.set("third_person", true)
	p.call("give_weapon", "rifle")
	for i in 30:
		await process_frame
	cam = p.get("camera")
	var av = p.get("avatar")
	_ok(bool(av.visible), "TP avatar visible")

	var fwd: Vector3 = -cam.global_transform.basis.z
	var right: Vector3 = cam.global_transform.basis.x
	var axis_pt: Vector3 = cam.global_position + fwd * 12.0
	var ped = null
	for q in city.get("pedestrians"):
		if not q.dead:
			ped = q
			break
	_ok(ped != null, "found a pedestrian")
	if ped == null:
		print("TPAIM_DONE checks=%d fails=%d" % [checks, fails])
		quit()
		return
	# 站在准星射线上：脚底 = 轴点 - 1.3m
	ped.node.global_position = axis_pt - Vector3(0.0, 1.30, 0.0)
	ped.hp = 100.0
	ped.stun = 99.0          # 别让它跑了
	var def: Dictionary = Weapons.get_def("rifle")
	p.call("_fire", def)
	await process_frame
	_ok(ped.hp < 100.0, "十字准星上的行人被命中  hp=%.0f" % ped.hp)

	# 横向挪 0.7m：应该在准星外（弹道扩散 12m 处只有 ~0.1m）
	ped.node.global_position = axis_pt - Vector3(0.0, 1.30, 0.0) + right * 0.70
	var hp0: float = ped.hp
	p.call("_fire", def)
	await process_frame
	_ok(is_equal_approx(ped.hp, hp0), "准星外 0.7m 没被命中  hp=%.0f" % ped.hp)

	# 枪口几何：应在角色右前方、高于胸口，且离相机轴不是零（所以只用来画曳光）
	var mz: Vector3 = av.call("muzzle_global")
	var d_h: float = Vector2(mz.x - p.global_position.x, mz.z - p.global_position.z).length()
	_ok(mz.y > p.global_position.y + 1.1 and mz.y < p.global_position.y + 1.9,
		"枪口高度合理  dy=%.2f" % (mz.y - p.global_position.y))
	_ok(d_h > 0.4 and d_h < 1.6, "枪口在角色身前  dh=%.2f" % d_h)
	var along: float = (mz - cam.global_position).dot(fwd)
	var off_axis: float = (mz - (cam.global_position + fwd * along)).length()
	_ok(off_axis > 0.1 and off_axis < 0.9, "枪口偏离相机轴 %.2fm（曳光起点用）" % off_axis)

	print("TPAIM_DONE checks=%d fails=%d" % [checks, fails])
	quit()
