extends SceneTree
## 受击胶囊自检：验证"打头/打身/打腿都能命中，且部位与建模高度对得上"
## 以及"头顶上方、身体外侧应该打空"。

const HitBody = preload("res://scripts/HitBody.gd")

var fails := 0
var checks := 0

func _ok(cond: bool, tag: String) -> void:
	checks += 1
	if cond:
		print("PASS  " + tag)
	else:
		fails += 1
		print("FAIL  " + tag)

func _shoot(y: float, z: float = 0.0, scale := 1.0) -> Dictionary:
	var feet := Vector3(0.0, 0.14, 0.0)
	var body := HitBody.body_for(feet, scale)
	var o := Vector3(10.0, y, z)
	var h: Dictionary = HitBody.ray_hit(o, Vector3(-1, 0, 0), body, 100.0)
	if h.is_empty():
		return {}
	return HitBody.part_of(float(h["y"]) - feet.y, scale)

func _initialize() -> void:
	# 模型（Ped 建体）：头心 1.58 + root 0.14 = 1.72；胸口 ~1.35；膝盖 ~0.55
	var p := _shoot(1.72)
	_ok(not p.is_empty() and str(p["part"]) == "head", "头部 1.72m 命中 head  got=%s" % str(p))
	_ok(p.get("mul", 0.0) > 2.0, "爆头倍率 %.1fx" % float(p.get("mul", 0.0)))

	p = _shoot(1.35)
	_ok(not p.is_empty() and str(p["part"]) == "body", "胸口 1.35m 命中 body  got=%s" % str(p))
	_ok(is_equal_approx(float(p.get("mul", 0.0)), 1.0), "身体倍率 1.0x")

	p = _shoot(0.55)
	_ok(not p.is_empty() and str(p["part"]) == "legs", "膝盖 0.55m 命中 legs  got=%s" % str(p))
	_ok(float(p.get("mul", 0.0)) < 1.0, "腿部倍率 %.2fx" % float(p.get("mul", 0.0)))

	# 头顶上方（2.30m）应该是空气
	_ok(_shoot(2.30).is_empty(), "头顶 2.30m 打空")
	# 脚踝以下（0.03m）算空气（胶囊下端到 0.10）
	_ok(_shoot(0.03).is_empty(), "脚底 0.03m 打空")
	# 头顶上方再高一点（1.95m，超过头部球顶 1.83）也应该打空
	_ok(_shoot(1.95).is_empty(), "头顶 1.95m 打空")
	# 横向偏 0.30m 仍命中，0.75m 打空（半径 0.40）
	_ok(not _shoot(1.2, 0.30).is_empty(), "侧偏 0.30m 命中")
	_ok(_shoot(1.2, 0.75).is_empty(), "侧偏 0.75m 打空")
	# 1.07 倍身高的行人：头更高，1.72 仍算头
	p = _shoot(1.68, 0.0, 1.07)
	_ok(not p.is_empty() and str(p.get("part", "")) != "", "高个子 1.07x 命中  got=%s" % str(p))

	# 背后开枪（射线反向）不应该命中
	var feet := Vector3(0.0, 0.14, 0.0)
	var body := HitBody.body_for(feet, 1.0)
	var back: Dictionary = HitBody.ray_hit(Vector3(-10, 1.2, 0), Vector3(-1, 0, 0), body, 100.0)
	_ok(back.is_empty(), "背向射线不命中")

	print("HITBODY_DONE checks=%d fails=%d" % [checks, fails])
	quit()
