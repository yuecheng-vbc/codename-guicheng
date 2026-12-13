extends Node3D
## 外城 · 护城河外围的环城新区
## ---------------------------------------------------------------------------
## 与内城共用 80m 路网模数（64m 街区 + 16m 道路），从护城河外岸 282m
## 一直铺到 568m，形成三圈街区、总边长约 1.14km 的环城城区。
## 建筑用 MultiMesh 合批（每种立面/体量一个批次），路口、滨河绿带、
## 公交站、停车、路灯、行道树按内城同一套规划补全。

const BLOCK := 64.0
const ROAD := 16.0
const PITCH := 80.0
const RIVER := 282.0          # 护城河外岸
const ASPHALT_IN := 312.0     # 外城沥青路面内边界（滨河绿带外沿）
const EDGE := 568.0           # 外城最外沿
const TreeGen = preload("res://scripts/visual/TreeGenerator.gd")   # VIS-05 树重建
const RoofGen = preload("res://scripts/visual/RoofDetailGenerator.gd")  # VIS-06 屋顶/雨棚
const BOULEVARD := 320.0      # 外城环路
const PERIMETER := 560.0      # 最外圈环路
const SIDEWALK := 66.0
const SW_Y := 0.14

const RING_A := 360.0
const RING_B := 440.0
const RING_C := 520.0

var main: Node
var block_count := 0
var centers: Array[Vector2] = []
var special: Dictionary = {}
var bus_stops: Array[Vector3] = []

var unit_box: BoxMesh
var bld := []                 # [体量][立面] -> Array[Transform3D]
var roof_xf: Array[Transform3D] = []
var ac_xf: Array[Transform3D] = []
var band_xf: Array[Transform3D] = []
var awning_xf: Array[Transform3D] = []   # VIS-06：底商雨棚（与 band 同步生成）
var band_top_xf: Array[Transform3D] = []
var side_xf: Array[Transform3D] = []
var curb_x: Array[Transform3D] = []
var curb_z: Array[Transform3D] = []
var dash_xf: Array[Transform3D] = []
var zebra_xf: Array[Transform3D] = []
var tree_positions: Array[Vector3] = []
var lamp_count := 0

var m_band: StandardMaterial3D
var m_band_top: StandardMaterial3D
var m_roof: StandardMaterial3D
var m_ac: StandardMaterial3D
var m_curb: StandardMaterial3D
var m_line: StandardMaterial3D

func setup(m: Node) -> void:
	main = m
	unit_box = BoxMesh.new()
	unit_box.size = Vector3.ONE
	m_band = main._simple_material(Color(0.11, 0.16, 0.20), 0.14, 0.4)
	m_band_top = main._simple_material(Color(0.16, 0.17, 0.19), 0.7)
	m_roof = main._simple_material(Color(0.44, 0.46, 0.49), 0.95)
	m_ac = main._simple_material(Color(0.56, 0.58, 0.60), 0.7, 0.15)
	m_curb = main._simple_material(Color(0.62, 0.63, 0.64), 0.9)
	m_line = main._simple_material(Color(0.92, 0.93, 0.94), 0.75)
	# ---- VIS-04：路缘/标线材质细节（计划 B3 材质层）----
	# _simple_material 走共享缓存，先 duplicate 防止纹理误染同 key 的其他材质；
	# MaterialLibrary.enabled=false 时 tex_kit 返回 {}，保持纯色原样。
	var ML: GDScript = load("res://scripts/visual/MaterialLibrary.gd")
	if ML != null:
		var kit_cb: Dictionary = ML.tex_kit("curb", "concrete")
		if not kit_cb.is_empty() and kit_cb.get("albedo") != null:
			m_curb = m_curb.duplicate() as StandardMaterial3D
			m_curb.albedo_texture = kit_cb["albedo"]
			m_curb.roughness_texture = kit_cb.get("rough")
			m_curb.roughness = 0.88
		var kit_ln: Dictionary = ML.tex_kit("marking", "worn")
		if not kit_ln.is_empty() and kit_ln.get("albedo") != null:
			m_line = m_line.duplicate() as StandardMaterial3D
			m_line.albedo_texture = kit_ln["albedo"]
			m_line.albedo_color = Color(1, 1, 1)   # 磨损灰度已烘焙进纹理
			if kit_ln.get("rough") != null:
				m_line.roughness_texture = kit_ln["rough"]

	for ci in 3:
		var row := []
		for si in 6:
			row.append([])
		bld.append(row)

	centers = main.outer_block_centers()
	block_count = centers.size()
	_pick_special()
	_build_ground()
	_build_greenway()
	_build_blocks()
	_build_markings()
	_build_multimeshes()
	_build_trees()
	_build_lamps()
	_build_greenway_furniture()
	_build_bus_stops()
	_build_parked_cars()

	var nb := 0
	for ci in 3:
		for si in 6:
			nb += (bld[ci][si] as Array).size()
	print("OUTER_CITY blocks=%d specials=%d buildings=%d trees=%d lamps=%d" % [
		block_count, special.size(), nb, tree_positions.size(), lamp_count])

# ---------------------------------------------------------------- 小地图数据
## 外城合批建筑的俯视轮廓（原点是建筑中心，basis 缩放就是宽/高/进深）
func map_buildings() -> Array:
	var out: Array = []
	for ci in 3:
		for si in 6:
			for tf in bld[ci][si]:
				var s: Vector3 = tf.basis.get_scale()
				out.append({
					"x": tf.origin.x, "z": tf.origin.z,
					"w": s.x, "d": s.z, "h": s.y,
				})
	return out

func map_zones() -> Array:
	var out: Array = []
	for key in special:
		var kind := str(special[key])
		if kind == "park" or kind == "lot":
			var v: Vector2i = key
			out.append({"x": float(v.x), "z": float(v.y),
				"w": 64.0, "d": 64.0, "kind": kind})
	return out


# ---------------------------------------------------------------- 规划
## 8 个桥头门户街区（做精细建筑），6 个公园，2 个停车场，其余为合批住宅/办公
func _pick_special() -> void:
	var features := [
		Vector2(360, -40), Vector2(360, 40), Vector2(-360, -40), Vector2(-360, 40),
		Vector2(-40, 360), Vector2(-40, -360), Vector2(40, -360),
	]
	for f in features:
		special[Vector2i(int(f.x), int(f.y))] = "feature"
	# (40,360) 整块留给地区指挥部主楼：可进入的两层建筑，不走合批建筑
	special[Vector2i(40, 360)] = "hq"
	var parks := [
		Vector2(440, -360), Vector2(-440, 360), Vector2(360, 440),
		Vector2(-360, -440), Vector2(520, 40), Vector2(-520, -40),
	]
	for p in parks:
		special[Vector2i(int(p.x), int(p.y))] = "park"
	var lots := [Vector2(520, -440), Vector2(-520, 440)]
	for l in lots:
		special[Vector2i(int(l.x), int(l.y))] = "lot"

# ---------------------------------------------------------------- 地面
func _build_ground() -> void:
	# 外城沥青：围绕护城河的四条带状路面（滨河绿带以外整片铺装）
	var bands := [
		[Vector3(0.0, -0.5, -440.0), Vector3(EDGE * 2.0, 1.0, EDGE - ASPHALT_IN)],
		[Vector3(0.0, -0.5, 440.0), Vector3(EDGE * 2.0, 1.0, EDGE - ASPHALT_IN)],
		[Vector3(440.0, -0.5, 0.0), Vector3(EDGE - ASPHALT_IN, 1.0, ASPHALT_IN * 2.0)],
		[Vector3(-440.0, -0.5, 0.0), Vector3(EDGE - ASPHALT_IN, 1.0, ASPHALT_IN * 2.0)],
	]
	for b in bands:
		var pos: Vector3 = b[0]
		var size: Vector3 = b[1]
		var mi := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(size.x, size.z)
		mi.mesh = pm
		mi.position = Vector3(pos.x, 0.0, pos.z)
		mi.material_override = main.mat_ground
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		main._add_collider(size, pos)

func _build_greenway() -> void:
	# 滨河绿带：282~312，30m 宽。铺装步道 + 中央草坪，四个桥头各留 24m 缺口
	var segs := _greenway_segments()
	for s in segs:
		var x0: float = s[0]
		var x1: float = s[1]
		var z0: float = s[2]
		var z1: float = s[3]
		var w := x1 - x0
		var d := z1 - z0
		if w < 0.1 or d < 0.1:
			continue
		# 铺装按 2m 砖缝重新算 UV，不能直接复用 70m 街区那套比例
		var pav_mat: StandardMaterial3D = main._textured_material(main.tex_sidewalk,
			Vector3(maxf(1.0, w / 2.0), maxf(1.0, d / 2.0), 1.0), 0.9, 0.0, main.tex_sidewalk_n)
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(w, 0.08, d)
		mi.mesh = bm
		mi.position = Vector3((x0 + x1) * 0.5, 0.02, (z0 + z1) * 0.5)
		mi.material_override = pav_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		main._add_collider(Vector3(w, 0.12, d), Vector3((x0 + x1) * 0.5, 0.0, (z0 + z1) * 0.5))
		# 中央草坪：30m 宽的绿带，两侧各留 8m 铺装步道，中间 14m 草坪
		var gx0 := x0
		var gx1 := x1
		var gz0 := z0
		var gz1 := z1
		if w > d:
			gz0 = z0 + 8.0
			gz1 = z1 - 8.0
		else:
			gx0 = x0 + 8.0
			gx1 = x1 - 8.0
		if gx1 - gx0 > 1.0 and gz1 - gz0 > 1.0:
			var gw := gx1 - gx0
			var gd := gz1 - gz0
			var grass_mat: StandardMaterial3D = main._textured_material(main.tex_grass,
				Vector3(maxf(1.0, gw / 6.0), maxf(1.0, gd / 6.0), 1.0), 1.0, 0.0, main.tex_grass_n)
			var gm := MeshInstance3D.new()
			var gb := BoxMesh.new()
			gb.size = Vector3(gw, 0.06, gd)
			gm.mesh = gb
			gm.position = Vector3((gx0 + gx1) * 0.5, 0.13, (gz0 + gz1) * 0.5)
			gm.material_override = grass_mat
			gm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(gm)
			main._add_collider(Vector3(gw, 0.08, gd), Vector3((gx0 + gx1) * 0.5, 0.12, (gz0 + gz1) * 0.5))
		# 行道树：沿草坪中线每 26m 一棵
		var along_x := w > d
		var mid_lat := (z0 + z1) * 0.5 if along_x else (x0 + x1) * 0.5
		var a0 := x0 + 8.0 if along_x else z0 + 8.0
		var a1 := x1 - 8.0 if along_x else z1 - 8.0
		var t := a0
		while t <= a1:
			if along_x:
				tree_positions.append(Vector3(t, 0.16, mid_lat))
			else:
				tree_positions.append(Vector3(mid_lat, 0.16, t))
			t += 26.0

## 返回绿带的矩形段（x0,x1,z0,z1），四桥轴线处断开 24m
func _greenway_segments() -> Array:
	var out: Array = []
	var a := 12.0   # 与 24m 宽的桥头引道严丝合缝，不留 2m 裸草缝
	# 北 / 南
	for z in [-312.0, 282.0]:
		out.append([-312.0, -a, z, z + 30.0])
		out.append([a, 312.0, z, z + 30.0])
	# 东 / 西（中间段，南北两段已覆盖四角）
	for x in [282.0, -312.0]:
		out.append([x, x + 30.0, -282.0, -a])
		out.append([x, x + 30.0, a, 282.0])
	return out

# ---------------------------------------------------------------- 街区
func _build_blocks() -> void:
	for c in centers:
		var cx := c.x
		var cz := c.y
		side_xf.append(Transform3D(Basis().scaled(Vector3(SIDEWALK, 0.14, SIDEWALK)),
			Vector3(cx, 0.07, cz)))
		main._add_collider(Vector3(SIDEWALK, 0.14, SIDEWALK), Vector3(cx, 0.07, cz))

		# 路缘石（围绕 66m 人行道）
		var e := SIDEWALK * 0.5 + 0.13
		curb_x.append(Transform3D(Basis().scaled(Vector3(SIDEWALK, 0.16, 0.26)), Vector3(cx, 0.08, cz + e)))
		curb_x.append(Transform3D(Basis().scaled(Vector3(SIDEWALK, 0.16, 0.26)), Vector3(cx, 0.08, cz - e)))
		curb_z.append(Transform3D(Basis().scaled(Vector3(0.26, 0.16, SIDEWALK)), Vector3(cx + e, 0.08, cz)))
		curb_z.append(Transform3D(Basis().scaled(Vector3(0.26, 0.16, SIDEWALK)), Vector3(cx - e, 0.08, cz)))

		# 街角行道树
		var tr := RandomNumberGenerator.new()
		tr.seed = int(absf(cx * 7.3 + cz * 13.1))
		for ox in [-32.0, 32.0]:
			for oz in [-32.0, 32.0]:
				if tr.randf() < 0.58:
					tree_positions.append(Vector3(cx + ox, 0.14, cz + oz))

		var key := Vector2i(int(cx), int(cz))
		var kind := str(special.get(key, ""))
		match kind:
			"park":
				_build_park(cx, cz)
			"lot":
				main._build_parking(cx, cz)
			"feature":
				main._build_block(cx, cz)
			"hq":
				# 地区指挥部主楼（自带室内与两层结构），由 Main 建
				main._build_hq_block(cx, cz)
			_:
				_add_block_buildings(cx, cz)

## 合批建筑：三种体量 × 六种立面，全部进 MultiMesh
func _add_block_buildings(cx: float, cz: float) -> void:
	var br := RandomNumberGenerator.new()
	br.seed = int(absf(cx * 17.0 + cz * 131.0)) + 7
	var ax := absf(cx)
	var az := absf(cz)
	var corner := ax >= 400.0 and az >= 400.0
	var inner_ring := ax <= RING_A + 0.5 or az <= RING_A + 0.5

	var cls := 0
	if corner and br.randf() < 0.6:
		cls = 2
	elif inner_ring and br.randf() < 0.75:
		cls = 1

	var style := br.randi() % 6
	var nominal := [Vector3(26.0, 12.0, 26.0), Vector3(40.0, 24.0, 40.0), Vector3(26.0, 62.0, 26.0)]
	var nm: Vector3 = nominal[cls]
	var w: float = nm.x * br.randf_range(0.86, 1.10)
	var d: float = nm.z * br.randf_range(0.86, 1.10)
	var h: float = nm.y * br.randf_range(0.82, 1.26)
	if cls == 2:
		h = nm.y * br.randf_range(0.82, 1.45)
	var ox := br.randf_range(-2.6, 2.6)
	var oz := br.randf_range(-2.6, 2.6)
	var bx := cx + ox
	var bz := cz + oz

	var tf := Transform3D(Basis().scaled(Vector3(w, h, d)), Vector3(bx, SW_Y + h * 0.5, bz))
	bld[cls][style].append(tf)
	main._add_collider(Vector3(w, h, d), Vector3(bx, SW_Y + h * 0.5, bz))

	# 屋顶板
	roof_xf.append(Transform3D(Basis().scaled(Vector3(w + 0.7, 0.5, d + 0.7)),
		Vector3(bx, SW_Y + h + 0.25, bz)))

	# 屋顶空调机组
	for k in 2:
		var rx := br.randf_range(-w * 0.26, w * 0.26)
		var rz := br.randf_range(-d * 0.26, d * 0.26)
		ac_xf.append(Transform3D(Basis().scaled(Vector3(1.3, 0.7, 1.0)),
			Vector3(bx + rx, SW_Y + h + 0.85, bz + rz)))

	# 临街店面：楼层不高时，在朝向街道的一面加玻璃带
	if cls < 2 and br.randf() < 0.62:
		var side := br.randi() % 4
		var band_pos := Vector3.ZERO
		var band_size := Vector3.ZERO
		var top_pos := Vector3.ZERO
		var top_size := Vector3.ZERO
		if side == 0:
			band_pos = Vector3(bx + w * 0.5 + 0.16, SW_Y + 1.55, bz)
			band_size = Vector3(0.3, 3.0, d * 0.9)
		elif side == 1:
			band_pos = Vector3(bx - w * 0.5 - 0.16, SW_Y + 1.55, bz)
			band_size = Vector3(0.3, 3.0, d * 0.9)
		elif side == 2:
			band_pos = Vector3(bx, SW_Y + 1.55, bz + d * 0.5 + 0.16)
			band_size = Vector3(w * 0.9, 3.0, 0.3)
		else:
			band_pos = Vector3(bx, SW_Y + 1.55, bz - d * 0.5 - 0.16)
			band_size = Vector3(w * 0.9, 3.0, 0.3)
		top_pos = band_pos + Vector3(0.0, 1.68, 0.0)
		top_size = band_size + Vector3(0.06, -2.7, 0.06)
		band_xf.append(Transform3D(Basis().scaled(band_size), band_pos))
		band_top_xf.append(Transform3D(Basis().scaled(top_size), top_pos))
		# VIS-06：底商雨棚（复用上面已算好的 side/band 数据，**不新增 rng 抽取**，
		# 建筑布局与旧版逐字节一致）
		var out_dir := Vector3.ZERO
		match side:
			0: out_dir = Vector3(1, 0, 0)
			1: out_dir = Vector3(-1, 0, 0)
			2: out_dir = Vector3(0, 0, 1)
			_: out_dir = Vector3(0, 0, -1)
		var along_x := absf(out_dir.x) > 0.5
		var alen: float = (band_size.z if along_x else band_size.x) * 0.95
		# 雨棚必须"沿墙面展开、朝街心只伸出 1.1m"：
		# 沿 X 走的是 Z 向墙面（店面朝 ±X），长度就得落在 Z 上，反之亦然。
		# 原来两个分支写反，朝 ±X 的店面雨棚被拉成几十米长的刀片直插马路中央。
		var asize: Vector3 = Vector3(1.1, 0.14, alen) if along_x \
			else Vector3(alen, 0.14, 1.1)
		awning_xf.append(Transform3D(Basis().scaled(asize),
			band_pos + out_dir * 0.65 + Vector3(0.0, 1.68, 0.0)))

	# 少量街区加第二栋矮楼，避免整条街一刀齐
	if cls != 2 and br.randf() < 0.42:
		var w2 := w * br.randf_range(0.42, 0.58)
		var d2 := d * br.randf_range(0.42, 0.58)
		var h2 := h * br.randf_range(0.62, 0.95)
		var sx := 1.0 if br.randf() < 0.5 else -1.0
		var sz := 1.0 if br.randf() < 0.5 else -1.0
		var bx2 := bx + sx * (w * 0.5 - w2 * 0.5 - 1.0)
		var bz2 := bz + sz * (d * 0.5 - d2 * 0.5 - 1.0)
		var style2 := br.randi() % 6
		bld[cls][style2].append(Transform3D(Basis().scaled(Vector3(w2, h2, d2)),
			Vector3(bx2, SW_Y + h2 * 0.5, bz2)))
		main._add_collider(Vector3(w2, h2, d2), Vector3(bx2, SW_Y + h2 * 0.5, bz2))
		roof_xf.append(Transform3D(Basis().scaled(Vector3(w2 + 0.5, 0.4, d2 + 0.5)),
			Vector3(bx2, SW_Y + h2 + 0.2, bz2)))

## 口袋公园：草坪、十字步道、树、长椅
func _build_park(cx: float, cz: float) -> void:
	var gm := MeshInstance3D.new()
	var gb := BoxMesh.new()
	gb.size = Vector3(60.0, 0.08, 60.0)
	gm.mesh = gb
	gm.position = Vector3(cx, 0.155, cz)
	var gmat: StandardMaterial3D = main._textured_material(main.tex_grass,
		Vector3(10.0, 10.0, 1.0), 1.0, 0.0, main.tex_grass_n)
	gm.material_override = gmat
	gm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(gm)
	main._add_collider(Vector3(60.0, 0.1, 60.0), Vector3(cx, 0.14, cz))

	for axis in [true, false]:
		var path := MeshInstance3D.new()
		var pb := BoxMesh.new()
		pb.size = Vector3(58.0, 0.05, 3.0) if axis else Vector3(3.0, 0.05, 58.0)
		path.mesh = pb
		path.position = Vector3(cx, 0.20, cz)
		path.material_override = main.mat_sidewalk
		path.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(path)

	var pr := RandomNumberGenerator.new()
	pr.seed = int(absf(cx * 3.1 + cz * 7.7))
	for k in 10:
		var a := pr.randf() * TAU
		var r := pr.randf_range(7.0, 26.0)
		tree_positions.append(Vector3(cx + cos(a) * r, 0.17, cz + sin(a) * r))
	for k in 4:
		var a2 := float(k) * PI * 0.5 + PI * 0.25
		main._make_prop("bench", Vector3(cx + cos(a2) * 6.0, 0.20, cz + sin(a2) * 6.0),
			atan2(-cos(a2), -sin(a2)))
	main._make_prop("bin", Vector3(cx + 14.0, 0.20, cz + 2.0), PI * 0.5)
	main._make_prop("bin", Vector3(cx - 14.0, 0.20, cz - 2.0), -PI * 0.5)

# ---------------------------------------------------------------- 路面标线
func _build_markings() -> void:
	var roads := [320.0, 400.0, 480.0, 560.0, -320.0, -400.0, -480.0, -560.0]
	for rc in roads:
		var z := -EDGE + 10.0
		while z <= EDGE - 10.0:
			if not _near_cross(z, roads):
				dash_xf.append(Transform3D(Basis(), Vector3(rc, 0.03, z)))
			z += 7.0
		var x := -EDGE + 10.0
		while x <= EDGE - 10.0:
			if not _near_cross(x, roads):
				dash_xf.append(Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(x, 0.03, rc)))
			x += 7.0

	# 桥头主轴：护城河外到外城边缘
	for t in [1.0, -1.0]:
		var s := 322.0
		while s <= EDGE - 10.0:
			dash_xf.append(Transform3D(Basis(), Vector3(0.0, 0.03, t * s)))
			dash_xf.append(Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(t * s, 0.03, 0.0)))
			s += 7.0

	# 次级街道：160 / 240 两条 80m 网格线，只在护城河外的四个城区带里铺标线
	for rc in [160.0, -160.0, 240.0, -240.0]:
		var s2 := 322.0
		while s2 <= EDGE - 10.0:
			if not _near_cross(s2, [320.0, 400.0, 480.0, 560.0]):
				dash_xf.append(Transform3D(Basis(), Vector3(rc, 0.03, s2)))
				dash_xf.append(Transform3D(Basis(), Vector3(rc, 0.03, -s2)))
				dash_xf.append(Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(s2, 0.03, rc)))
				dash_xf.append(Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(-s2, 0.03, rc)))
			s2 += 7.0

	# 斑马线：外城 16 个格点路口 + 4 个桥头大路口
	var crosses: Array = []
	for x in roads:
		for z2 in roads:
			crosses.append(Vector2(x, z2))
	crosses.append(Vector2(320.0, 0.0))
	crosses.append(Vector2(-320.0, 0.0))
	crosses.append(Vector2(0.0, 320.0))
	crosses.append(Vector2(0.0, -320.0))
	for cr in crosses:
		var rx: float = cr.x
		var rz: float = cr.y
		for k in 8:
			var o := -3.5 + float(k) * 1.0
			zebra_xf.append(Transform3D(Basis(), Vector3(rx + o, 0.035, rz + 6.7)))
			zebra_xf.append(Transform3D(Basis(), Vector3(rx + o, 0.035, rz - 6.7)))
			zebra_xf.append(Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(rx + 6.7, 0.035, rz + o)))
			zebra_xf.append(Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(rx - 6.7, 0.035, rz + o)))

func _near_cross(v: float, roads: Array) -> bool:
	for r in roads:
		if absf(v - float(r)) < 9.5:
			return true
	return false

# ---------------------------------------------------------------- 合批网格
func _build_multimeshes() -> void:
	# 人行道 / 路缘石
	_mm(unit_box, side_xf, main.mat_sidewalk, false)
	_mm(unit_box, curb_x, m_curb)
	_mm(unit_box, curb_z, m_curb)

	# 建筑：三档体量 × 六种立面（VIS-06：逐楼顶点色微差，破解"同亮同蓝"）
	var nominal := [Vector3(26.0, 12.0, 26.0), Vector3(40.0, 24.0, 40.0), Vector3(26.0, 62.0, 26.0)]
	for ci in 3:
		for si in 6:
			var xf: Array = bld[ci][si]
			if xf.is_empty():
				continue
			var nm: Vector3 = nominal[ci]
			var mat: StandardMaterial3D = main._facade_material(si, nm.x, nm.y)
			mat.vertex_color_use_as_albedo = true
			_mm_colors(unit_box, xf, mat)

	_mm(unit_box, roof_xf, m_roof)
	_mm(unit_box, ac_xf, m_ac, false)
	_mm(unit_box, band_xf, m_band, false)
	_mm(unit_box, band_top_xf, m_band_top, false)

	# 地面标线
	var dash_mesh := PlaneMesh.new()
	dash_mesh.size = Vector2(0.28, 2.6)
	_mm(dash_mesh, dash_xf, m_line, false)
	var zebra_mesh := PlaneMesh.new()
	zebra_mesh.size = Vector2(0.5, 2.6)
	_mm(zebra_mesh, zebra_xf, m_line, false)

	# VIS-06：屋顶细节（女儿墙/水箱/排风口/楼梯间）+ 底商雨棚。
	# 全部 MultiMesh 合批，位置哈希确定性、零 rng 消耗；enabled=false 时整个跳过。
	RoofGen.build(self, roof_xf, awning_xf, unit_box,
		main._simple_material(Color(0.50, 0.51, 0.53), 0.95),
		main._simple_material(Color(0.55, 0.57, 0.60), 0.35, 0.45),
		main._simple_material(Color(0.44, 0.46, 0.49), 0.9),
		m_band_top)

## 带顶点色的合批（VIS-06 立面逐楼色调）：颜色由建筑中心坐标哈希决定，
## 亮度 0.90~1.08 + ±2% 冷暖偏移——只破解"同亮同蓝"，不改变体量/位置
func _mm_colors(mesh: Mesh, xforms: Array, mat: Material, shadows := true) -> void:
	if xforms.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.use_colors = true
	mm.instance_count = xforms.size()
	for i in xforms.size():
		var xf: Transform3D = xforms[i]
		var o := xf.origin
		var b := 0.90 + RoofGen.hash01(o.x, o.z, 41) * 0.18
		var warm := (RoofGen.hash01(o.x, o.z, 43) - 0.5) * 0.04
		mm.set_instance_transform(i, xf)
		mm.set_instance_color(i, Color(b * (1.0 + warm), b, b * (1.0 - warm)))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	if not shadows:
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)


func _mm(mesh: Mesh, xforms: Array, mat: Material, shadows := true) -> void:
	if xforms.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	if not shadows:
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)

# ---------------------------------------------------------------- 绿化
func _build_trees() -> void:
	if tree_positions.is_empty():
		return
	var trunk_mesh := CylinderMesh.new()
	trunk_mesh.top_radius = 0.22
	trunk_mesh.bottom_radius = 0.30
	trunk_mesh.height = 2.8
	trunk_mesh.radial_segments = 7

	var leaf_mesh := SphereMesh.new()
	leaf_mesh.radius = 2.0
	leaf_mesh.height = 4.2
	leaf_mesh.radial_segments = 8
	leaf_mesh.rings = 4

	var n := tree_positions.size()
	var trunk_mm := MultiMesh.new()
	trunk_mm.transform_format = MultiMesh.TRANSFORM_3D
	trunk_mm.mesh = trunk_mesh
	trunk_mm.instance_count = n

	var leaf_mm := MultiMesh.new()
	leaf_mm.transform_format = MultiMesh.TRANSFORM_3D
	leaf_mm.mesh = leaf_mesh
	leaf_mm.use_colors = true
	leaf_mm.instance_count = n

	var lr := RandomNumberGenerator.new()
	lr.seed = 920611
	for i in n:
		var p := tree_positions[i]
		var s := lr.randf_range(0.85, 1.22)
		var b := Basis().scaled(Vector3(s, s, s))
		trunk_mm.set_instance_transform(i, Transform3D(b, p + Vector3(0.0, 1.4 * s, 0.0)))
		leaf_mm.set_instance_transform(i, Transform3D(b, p + Vector3(0.0, 4.0 * s, 0.0)))
		leaf_mm.set_instance_color(i, Color(0.21, 0.37, 0.18).lightened(lr.randf_range(-0.06, 0.10)))

	var trunk_mi := MultiMeshInstance3D.new()
	trunk_mi.multimesh = trunk_mm
	trunk_mi.material_override = main._simple_material(Color(0.42, 0.31, 0.21), 1.0)
	trunk_mi.name = "TreeTrunksMM"   # VIS-05：供 TreeGenerator.upgrade() 移除
	add_child(trunk_mi)

	var leaf_mat := StandardMaterial3D.new()
	leaf_mat.albedo_color = Color(1, 1, 1)
	leaf_mat.vertex_color_use_as_albedo = true
	leaf_mat.roughness = 0.95
	var leaf_mi := MultiMeshInstance3D.new()
	leaf_mi.multimesh = leaf_mm
	leaf_mi.material_override = leaf_mat
	leaf_mi.name = "TreeLeavesMM"   # VIS-05：供 TreeGenerator.upgrade() 移除
	add_child(leaf_mi)

	for p in tree_positions:
		var cs := CollisionShape3D.new()
		var shape := CylinderShape3D.new()
		shape.radius = 0.36
		shape.height = 3.0
		cs.shape = shape
		cs.position = Vector3(p.x, p.y + 1.5, p.z)
		main.statics.add_child(cs)

	# VIS-05：树视觉重建（主干/枝干/叶簇 + 自动 LOD）——原 MultiMesh 照常构建
	#（rng 消耗保持不变），构建完成后被 TreeGenerator 移除替换；位置逐棵来自
	# tree_positions，零新增 rng 消耗。TreeGenerator.enabled=false 时原样保留。
	TreeGen.upgrade(self, tree_positions)

# ---------------------------------------------------------------- 路灯
## 外城灯位：沿四条环路 / 最外圈 / 桥头主轴排灯，与内城同一套规格。
## 位置一律交给 main._try_lamp() 校验（必须在街区人行道上 + 离路口够远），
## 所以灯杆不会长在交叉路口中间，也不会落在没有铺装的裸沥青上。
func _build_lamps() -> void:
	var spots: Array = []
	var curb: float = main.outer_lamp_offset()
	var pitch: float = main.lamp_pitch()
	# 外城环路（320）：只在街区这一侧排灯（另一侧是滨河绿带，没有铺装）
	for t in [1.0, -1.0]:
		var s: float = main.first_lamp_station(-PERIMETER)
		while s <= PERIMETER:
			_try(spots, Vector3(t * (BOULEVARD + curb), SW_Y, s), Vector3(-t, 0.0, 0.0), s)
			_try(spots, Vector3(s, SW_Y, t * (BOULEVARD + curb)), Vector3(0.0, 0.0, -t), s)
			s += pitch
	# 最外圈（560）：铺装在内侧，灯臂朝路心
	for t in [1.0, -1.0]:
		var s2: float = main.first_lamp_station(-PERIMETER)
		while s2 <= PERIMETER:
			_try(spots, Vector3(t * (PERIMETER - curb), SW_Y, s2), Vector3(-t, 0.0, 0.0), s2)
			_try(spots, Vector3(s2, SW_Y, t * (PERIMETER - curb)), Vector3(0.0, 0.0, -t), s2)
			s2 += pitch
	# 桥头主轴（外城段）：从环路外侧一直排到外城边缘
	for t in [1.0, -1.0]:
		var s3: float = main.first_lamp_station(BOULEVARD + 2.0)
		while s3 <= PERIMETER:
			_try(spots, Vector3(t * curb, SW_Y, s3), Vector3(-t, 0.0, 0.0), s3)
			_try(spots, Vector3(t * curb, SW_Y, -s3), Vector3(-t, 0.0, 0.0), -s3)
			_try(spots, Vector3(s3, SW_Y, t * curb), Vector3(0.0, 0.0, -t), s3)
			_try(spots, Vector3(-s3, SW_Y, t * curb), Vector3(0.0, 0.0, -t), -s3)
			s3 += pitch

	main.build_lamp_instances(spots)
	lamp_count = spots.size()

func _try(out: Array, p: Vector3, to_road: Vector3, along: float) -> void:
	main._try_lamp(out, p, to_road, along)

# ---------------------------------------------------------------- 滨河家具
func _build_greenway_furniture() -> void:
	# 沿绿带每 52m 一张面向河面的长椅 + 垃圾桶
	var sides := [
		# [固定轴, 坐标, 朝向]
		["z", -296.0, 0.0], ["z", 296.0, PI], ["x", -296.0, -PI * 0.5], ["x", 296.0, PI * 0.5],
	]
	for s in sides:
		var axis := str(s[0])
		var lat: float = s[1]
		var yaw: float = s[2]
		var t := -260.0
		while t <= 260.0:
			if absf(t) > 18.0:
				var pos: Vector3
				if axis == "z":
					pos = Vector3(t, 0.17, lat)
				else:
					pos = Vector3(lat, 0.17, t)
				main._make_prop("bench", pos, yaw)
				if int(absf(t)) % 104 < 52:
					main._make_prop("bin", pos + Vector3(2.2, 0.0, 0.0), 0.0)
			t += 52.0

	# 外城街边设施：沿环路每隔一段放垃圾桶 / 消防栓
	var u := -480.0
	while u <= 480.0:
		if absf(u) > 30.0:
			main._make_prop("bin", Vector3(331.0, SW_Y, u), -PI * 0.5)
			main._make_prop("hydrant", Vector3(-331.0, SW_Y, u + 18.0), PI * 0.5)
			main._make_prop("sign", Vector3(u, SW_Y, 331.0), PI)
			main._make_prop("bin", Vector3(u + 18.0, SW_Y, -331.0), 0.0)
		u += 96.0

# ---------------------------------------------------------------- 公交站
func _build_bus_stops() -> void:
	var specs := [
		[Vector3(329.6, SW_Y, -120.0), -PI * 0.5],
		[Vector3(329.6, SW_Y, 120.0), -PI * 0.5],
		[Vector3(-329.6, SW_Y, -120.0), PI * 0.5],
		[Vector3(-329.6, SW_Y, 120.0), PI * 0.5],
	]
	for sp in specs:
		var pos: Vector3 = sp[0]
		var rot: float = sp[1]
		var root := Node3D.new()
		root.position = pos
		root.rotation.y = rot
		add_child(root)
		main._add_box(root, Vector3(0, 2.55, 0), Vector3(3.4, 0.12, 1.5),
			main._simple_material(Color(0.2, 0.23, 0.27), 0.5, 0.4), false)
		for lx in [-1.5, 1.5]:
			var leg := MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = 0.05
			cm.bottom_radius = 0.05
			cm.height = 2.55
			cm.radial_segments = 6
			leg.mesh = cm
			leg.position = Vector3(lx, 1.28, -0.6)
			leg.material_override = main._simple_material(Color(0.3, 0.33, 0.36), 0.4, 0.6)
			root.add_child(leg)
			main._add_static_local(root, Vector3(lx, 1.28, -0.6), Vector3(0.16, 2.55, 0.16))
		main._add_box(root, Vector3(0, 1.6, -0.68), Vector3(2.6, 1.2, 0.05),
			main._simple_material(Color(0.55, 0.68, 0.75), 0.15, 0.3), false)
		main._add_static_local(root, Vector3(0, 1.6, -0.68), Vector3(2.7, 1.25, 0.1))

	bus_stops = [
		Vector3(320.0, 0.0, -120.0), Vector3(320.0, 0.0, 120.0),
		Vector3(-320.0, 0.0, -120.0), Vector3(-320.0, 0.0, 120.0),
	]

# ---------------------------------------------------------------- 路边停车
func _build_parked_cars() -> void:
	var colors := [Color(0.72, 0.2, 0.16), Color(0.15, 0.4, 0.6),
		Color(0.82, 0.83, 0.84), Color(0.12, 0.13, 0.15)]
	var specs := [
		[Vector3(325.4, 0.0, -200.0), PI], [Vector3(325.4, 0.0, -40.0), 0.0],
		[Vector3(325.4, 0.0, 40.0), 0.0], [Vector3(325.4, 0.0, 200.0), PI],
		[Vector3(-325.4, 0.0, -200.0), 0.0], [Vector3(-325.4, 0.0, -40.0), PI],
		[Vector3(-325.4, 0.0, 40.0), PI], [Vector3(-325.4, 0.0, 200.0), 0.0],
	]
	for i in specs.size():
		var sp: Array = specs[i]
		var pos: Vector3 = sp[0]
		var yaw: float = sp[1]
		var kind := "sedan"
		if i % 4 == 2:
			kind = "jeep"
		elif i % 4 == 3:
			kind = "sports"
		var car: Node3D = main._make_car(colors[i % colors.size()], kind)
		car.position = pos
		car.rotation.y = yaw
		add_child(car)
		main.register_parked_car(car, colors[i % colors.size()], false)
