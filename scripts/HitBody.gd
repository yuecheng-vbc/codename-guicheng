extends RefCounted
## 人体受击体（HitBody）
## ---------------------------------------------------------------------------
## 原来行人/警察的命中判定是"胸口一个球"：
##   球心在脚底 +0.95m、半径 0.44/0.5 → 只覆盖 0.5~1.5m 那一段。
## 但人物模型是站立的 1.8m 人形（头心 1.58、膝盖 0.55、脚踝 0.1），
## 结果就是**照着头开枪会从头顶穿过去、照着腿开枪会打空**，受击区和建模对不上。
##
## 这里换成"躯干胶囊 + 头部球"两个体：
##   躯干胶囊：脚踝 0.10 → 肩颈 1.82（半径 0.34）
##   头部球  ：球心 1.66、半径 0.17（覆盖 1.49~1.83，与 Ped 头部球一致）
## 并把命中高度映射成 head / body / legs 三段，供伤害倍率与反馈使用。

const RADIUS := 0.34
## 注意：胶囊两端各有一圈半径，所以下面两个是"圆心相对脚底的偏移"，
## 实际覆盖范围 = 偏移 ± RADIUS。这里取 0.32 / 1.34，正好覆盖 0.12 ~ 1.82m。
const BOTTOM := 0.32
const BODY_TOP := 1.34
const HEAD_Y := 1.60        # 与 Ped 头部球心 1.58 对齐（+2cm 容错）
const HEAD_R := 0.145       # 建模头部半径 0.105，判定略放宽

## 由脚底位置生成受击体（scale 取模型整体缩放）
static func body_for(feet: Vector3, scale := 1.0) -> Dictionary:
	var s := maxf(0.5, scale)
	return {
		"a": Vector3(feet.x, feet.y + BOTTOM * s, feet.z),
		"b": Vector3(feet.x, feet.y + BODY_TOP * s, feet.z),
		"r": RADIUS * s,
		"head": Vector3(feet.x, feet.y + HEAD_Y * s, feet.z),
		"hr": HEAD_R * s,
		"feet_y": feet.y,
		"s": s,
	}

## 射线命中人体：躯干胶囊与头部球取更近的一个。返回 {d, y, dist, head}；未命中 {}。
static func ray_hit(origin: Vector3, dir: Vector3, body: Dictionary, max_d: float) -> Dictionary:
	var best: Dictionary = {}
	var hc := ray_capsule(origin, dir, body["a"], body["b"], body["r"], max_d)
	if not hc.is_empty():
		hc["head"] = false
		best = hc
	var hs := ray_sphere(origin, dir, body["head"], body["hr"], max_d)
	if not hs.is_empty():
		hs["head"] = true
		if best.is_empty() or float(hs["d"]) < float(best["d"]):
			best = hs
	return best

## 命中高度 → 部位与伤害倍率（local_y = 命中点相对脚底的高度）
static func part_of(local_y: float, scale := 1.0) -> Dictionary:
	var s := maxf(0.5, scale)
	var ly := local_y / s
	if ly >= 1.46:
		return {"part": "head", "mul": 3.6}
	if ly <= 0.78:
		return {"part": "legs", "mul": 0.55}
	return {"part": "body", "mul": 1.0}

# ---------------------------------------------------------------- 几何
static func ray_capsule(origin: Vector3, dir: Vector3, a: Vector3, b: Vector3,
		radius: float, max_d: float) -> Dictionary:
	var u := b - a
	var w := origin - a
	var a1 := u.dot(u)
	var b1 := u.dot(dir)
	var c1 := dir.dot(dir)          # dir 已归一化 → 1
	var d1 := u.dot(w)
	var e1 := dir.dot(w)
	var denom := a1 * c1 - b1 * b1
	var s := 0.5
	if absf(denom) > 1e-6:
		s = (d1 * c1 - b1 * e1) / denom
	s = clampf(s, 0.0, 1.0)
	var t := (s * b1 - e1) / maxf(c1, 1e-6)
	if t < 0.0 or t > max_d:
		# t < 0 = 目标在射手身后（与原球体算法 along<0 的语义保持一致）
		return {}
	var p := a + u * s
	var q := origin + dir * t
	if p.distance_to(q) > radius:
		return {}
	return {"d": t, "y": p.y, "dist": p.distance_to(q)}

static func ray_sphere(origin: Vector3, dir: Vector3, center: Vector3,
		radius: float, max_d: float) -> Dictionary:
	var m := origin - center
	var b := m.dot(dir)
	var c := m.length_squared() - radius * radius
	if c > 0.0 and b > 0.0:
		return {}
	var disc := b * b - c
	if disc < 0.0:
		return {}
	var t := -b - sqrt(disc)
	if t < 0.0:
		t = 0.0
	if t > max_d:
		return {}
	return {"d": t, "y": center.y, "dist": 0.0}
