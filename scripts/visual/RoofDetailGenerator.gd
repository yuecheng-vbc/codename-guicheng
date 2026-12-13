extends RefCounted
## ---------------------------------------------------------------------------
## VIS-06 屋顶与外街细节（计划 B2：女儿墙 / 水箱 / 排风口 / 楼梯间 / 底商雨棚）
## ---------------------------------------------------------------------------
## 现状盘点：内城已有完整屋顶道具（Main._build_rooftop_props：AC/水箱/天线/
## 竖管/女儿墙/楼梯间）；外城只有屋顶板 + 2 台 AC + 底商玻璃带，**缺**女儿墙、
## 水箱、排风口、楼梯间、雨棚——直升机俯视（C06）与街道近景（C02）的主要短板。
##
## 本模块只给外城补细节：
##   - 全部 MultiMesh 合批（4 个批次 + 1 个雨棚批次），单栋建筑零新增节点；
##   - 位置/概率全部由建筑中心坐标哈希决定（确定性，**零 rng 消耗**）；
##   - 建筑脚印/高度直接从 bld 的 Transform3D 反推（basis 缩放 = 宽/高/进深，
##     origin = 中心），与 map_buildings() 同一套约定；
##   - 无碰撞体（屋顶不可步行，雨棚悬空）——不影响任何导航/碰撞。
##
## 一键回退：enabled = false → build() 直接返回，外城恢复现状。

static var enabled := true
static var stats := {
	"roofs": 0, "parapets": 0, "tanks": 0, "vents": 0, "huts": 0, "awnings": 0,
}


## 入口：在 OuterCity._build_multimeshes() 末尾调用。
## VIS-08：数据源改为 roof_xf（屋顶板列表）——天然覆盖主楼与第二栋矮楼，
## 不再依赖 bld（后者不含矮楼记录）。板 xf 约定：scale=(w+0.7, 0.5, d+0.7)，
## origin=板中心，板顶面 = origin.y + scale.y/2。
static func build(host: Node, roof_xf: Array, awning_xf: Array, unit_box: Mesh,
		mat_parapet: Material, mat_tank: Material, mat_hut: Material,
		mat_awning: Material) -> void:
	if not enabled or host == null:
		return
	var parapets: Array[Transform3D] = []
	var tanks: Array[Transform3D] = []
	var vents: Array[Transform3D] = []
	var huts: Array[Transform3D] = []
	var n_roofs := 0

	for tf in roof_xf:
		var xf: Transform3D = tf
		var sc := xf.basis.get_scale()
		var lx := sc.x             # 板宽（= 建筑宽 + 0.7）
		var lz := sc.z             # 板深
		var w := lx - 0.7          # 建筑脚印
		var d := lz - 0.7
		var bx := xf.origin.x
		var bz := xf.origin.z
		var slab_top := xf.origin.y + sc.y * 0.5   # 屋顶板顶面
		n_roofs += 1

		# ---- 女儿墙：四条薄墙压板边（B2：屋顶层次）----
		var pw := 0.22
		var ph := 0.85
		var py := slab_top + ph * 0.5
		parapets.append(Transform3D(
			Basis().scaled(Vector3(pw, ph, lz)),
			Vector3(bx + lx * 0.5 - pw * 0.5, py, bz)))
		parapets.append(Transform3D(
			Basis().scaled(Vector3(pw, ph, lz)),
			Vector3(bx - lx * 0.5 + pw * 0.5, py, bz)))
		parapets.append(Transform3D(
			Basis().scaled(Vector3(lx - pw * 2.0, ph, pw)),
			Vector3(bx, py, bz + lz * 0.5 - pw * 0.5)))
		parapets.append(Transform3D(
			Basis().scaled(Vector3(lx - pw * 2.0, ph, pw)),
			Vector3(bx, py, bz - lz * 0.5 + pw * 0.5)))

		var h1 := hash01(bx, bz, 3)
		# ---- 水箱（~32%）----
		if h1 < 0.32:
			var tx := bx + (hash01(bx, bz, 5) - 0.5) * w * 0.5
			var tz := bz + (hash01(bx, bz, 7) - 0.5) * d * 0.5
			tanks.append(Transform3D(
				Basis().scaled(Vector3(0.95, 1.6, 0.95)),
				Vector3(tx, slab_top + 0.8, tz)))
		# ---- 排风口 2~3 个（~55%）----
		if h1 < 0.55:
			var vn := 2 + int(hash01(bx, bz, 11) * 2.0)
			for k in vn:
				var vx := bx + (hash01(bx, bz, 13 + k) - 0.5) * w * 0.6
				var vz := bz + (hash01(bx, bz, 17 + k) - 0.5) * d * 0.6
				vents.append(Transform3D(
					Basis().scaled(Vector3(0.55, 0.40, 0.55)),
					Vector3(vx, slab_top + 0.20, vz)))
		# ---- 楼梯间（~22%，贴角）----
		if hash01(bx, bz, 23) < 0.22:
			var sx := 1.0 if hash01(bx, bz, 29) < 0.5 else -1.0
			var sz := 1.0 if hash01(bx, bz, 31) < 0.5 else -1.0
			huts.append(Transform3D(
				Basis().scaled(Vector3(3.0, 2.6, 3.2)),
				Vector3(bx + sx * (w * 0.5 - 2.0), slab_top + 1.3,
					bz + sz * (d * 0.5 - 2.2))))

	_batch(host, "RoofDetail_Parapets", unit_box, parapets, mat_parapet, false)
	_batch(host, "RoofDetail_Tanks", _cyl(0.95, 1.6, 9), tanks, mat_tank, false)
	_batch(host, "RoofDetail_Vents", unit_box, vents, mat_hut, false)
	_batch(host, "RoofDetail_Huts", unit_box, huts, mat_hut, true)
	_batch(host, "RoofDetail_Awnings", unit_box, awning_xf, mat_awning, false)

	stats["roofs"] = n_roofs
	stats["parapets"] = parapets.size()
	stats["tanks"] = tanks.size()
	stats["vents"] = vents.size()
	stats["huts"] = huts.size()
	stats["awnings"] = awning_xf.size()
	print("RoofDetail: roofs=%d parapets=%d tanks=%d vents=%d huts=%d awnings=%d" %
		[n_roofs, parapets.size(), tanks.size(), vents.size(), huts.size(), awning_xf.size()])


## 确定性伪随机（0~1）：建筑中心坐标哈希，零 rng 消耗
static func hash01(x: float, z: float, salt: int) -> float:
	var xi := int(round(x * 5.0))
	var zi := int(round(z * 5.0))
	var h := hash((xi * 92837111) ^ (zi * 689287499) ^ (salt * 283923481))
	return float(h & 0x7FFFFFFF) / float(0x7FFFFFFF)


static func _cyl(r: float, h: float, seg: int) -> CylinderMesh:
	var m := CylinderMesh.new()
	m.top_radius = r
	m.bottom_radius = r
	m.height = h
	m.radial_segments = seg
	m.rings = 1
	return m


static func _batch(host: Node, nm: String, mesh: Mesh,
		xforms: Array[Transform3D], mat: Material, shadows: bool) -> void:
	if xforms.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = nm
	mmi.multimesh = mm
	mmi.material_override = mat
	if not shadows:
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	host.add_child(mmi)


static func stats_text() -> String:
	return "RoofDetail roofs=%d parapets=%d tanks=%d vents=%d huts=%d awnings=%d" % [
		stats["roofs"], stats["parapets"], stats["tanks"], stats["vents"],
		stats["huts"], stats["awnings"]]
