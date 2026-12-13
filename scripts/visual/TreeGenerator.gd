extends RefCounted
## ---------------------------------------------------------------------------
## VIS-05 程序化树木重建（计划 B4）：球形树冠 → 主干 + 2 级枝干 + 多叶簇
## ---------------------------------------------------------------------------
## 替换策略（rng 纪律）：
##   Main/OuterCity 的 _build_trees() 原样保留（其 rng 消耗决定城市布局），
##   构建完成后调用 upgrade()：按名字移除旧的 2 个树 MultiMesh，再从
##   tree_positions 重建新树。位置逐棵来自 tree_positions，**零新增 rng 消耗**
##   ——形状差异全部由位置哈希决定，跨运行可复现（计划 B4：控制随机种子）。
##
## 形态（计划 B4）：3 形态族 × 3 色调 = 9 个合并 ArrayMesh 变体；
##   每棵树 = 主干 + 根部土墩 + 3~5 根一级枝 + 叶簇 5~9 团（不透明低模球，
##   顶点色明暗——计划 B4：不把叶片做高成本透明混合，避免过绘）。
##
## LOD（计划 B4）：ArrayMesh.generate_lod() 让渲染器按屏幕尺寸逐实例自动切换
##   ——MultiMesh 整城分发下这是唯一不增加节点数的逐树 LOD 方案；
##   显式 0-25/25-80/80+ 距离分级需要空间分块（F2 工单）配合，此处不重复建设。
##
## 碰撞：树的碰撞圆柱保持原样（半径 0.36），新树干最大半径 0.26 < 0.36 ✓
##
## 一键回退：enabled = false → upgrade() 直接返回，旧 MultiMesh 原样保留。

static var enabled := true
static var stats := {
	"replaced": 0,      # 重生的树数
	"variants": 0,      # 实际构建的近景 MultiMesh 数
	"far_nodes": 0,     # 远景 MultiMesh 数
	"triangles": 0,     # 全部网格三角数（LOD 切换前）
	"old_removed": 0,   # 移除的旧树 MultiMesh 节点数
}

const FAMILIES := ["broad", "narrow", "low"]
const TINTS := [0, 1, 2]

const LEAF_BASE := Color(0.22, 0.38, 0.18)
const TINT_SCALE := [0.88, 1.0, 1.10]   # 3 档叶色调（明度偏移）

## LOD 方案（探测结论：本构建无 ArrayMesh.generate_lod）：
## 160m 网格分块 × GeometryInstance3D.visibility_range。
## **阈值对齐**：近景 end 与远景 begin 同为 95m、不留重叠带——旧版 95/90
## 会在 90~105m 出现"详细树 + 球树"双影叠加（用户实机反馈的新老冲突）。
## 远景网格已改为与近景同轮廓的简化树，切换时轮廓连续、无跳变。
const CELL := 160.0
const NEAR_END := 95.0
const NEAR_MARGIN := 0.0
const FAR_BEGIN := 95.0
const FAR_MARGIN := 0.0

## 入口：替换 host（Main 或 OuterCity）名下的旧树视觉。
## 旧节点约定名："TreeTrunksMM" / "TreeLeavesMM"（由接线方在旧构建处命名）。
static func upgrade(host: Node, positions: Array[Vector3]) -> void:
	if not enabled or host == null or positions.is_empty():
		return
	var removed := _remove_old(host)
	# 分桶：cell → {near: 变体桶, far: [(xf, tint)]}
	var near_buckets := {}   # cell -> key(f|t) -> [xf]
	var far_buckets := {}    # cell -> [(xf, color)]
	for p in positions:
		var fi := clampi(int(_hash01(p, 11) * 3.0), 0, 2)
		var ti := clampi(int(_hash01(p, 23) * 3.0), 0, 2)
		var s := 0.85 + _hash01(p, 37) * 0.40          # 0.85~1.25，与旧实现同区间
		var yaw := _hash01(p, 51) * TAU
		var xf := Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(s, s, s)), p)
		var cell := Vector2i(int(floor(p.x / CELL)), int(floor(p.z / CELL)))
		var ck := "%d,%d" % [cell.x, cell.y]
		if not near_buckets.has(ck):
			near_buckets[ck] = {}
			far_buckets[ck] = []
		var key := "%d|%d" % [fi, ti]
		if not near_buckets[ck].has(key):
			near_buckets[ck][key] = []
		near_buckets[ck][key].append(xf)
		var shade := 0.82 + _hash01(p, 67) * 0.36
		var tc := Color(LEAF_BASE.r * shade, LEAF_BASE.g * shade, LEAF_BASE.b * shade)
		far_buckets[ck].append([xf, tc])

	var ml: GDScript = load("res://scripts/visual/MaterialLibrary.gd")
	var leaf_kit: Dictionary = ml.tex_kit("leaf", "generic")
	var bark_kit: Dictionary = ml.tex_kit("bark", "generic")
	var far_mesh := _build_far_mesh()

	var built_near := 0
	var built_far := 0
	var tris := 0
	for ck in near_buckets:
		var per_cell: Dictionary = near_buckets[ck]
		for key in per_cell:
			var parts: PackedStringArray = str(key).split("|")
			var fi := int(parts[0])
			var ti := int(parts[1])
			var mesh := _build_family_mesh(FAMILIES[fi], ti, leaf_kit, bark_kit)
			if mesh == null:
				continue
			var mmi := MultiMeshInstance3D.new()
			mmi.name = "TreeVisN_%s_%s" % [ck, key.replace("|", "-")]
			mmi.multimesh = _make_mm(mesh, per_cell[key], false)
			# 近景：95m 外淡出（含 10m 渐隐带）
			mmi.visibility_range_end = NEAR_END
			mmi.visibility_range_end_margin = NEAR_MARGIN
			host.add_child(mmi)
			built_near += 1
			tris += _mesh_triangles(mesh) * per_cell[key].size()
	for ck in far_buckets:
		var lst: Array = far_buckets[ck]
		if lst.is_empty():
			continue
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "TreeVisF_%s" % ck
		mmi.multimesh = _make_mm_colors(far_mesh, lst)
		# 远景：90m 外淡入（含 8m 渐隐带）；远树不投影
		mmi.visibility_range_begin = FAR_BEGIN
		mmi.visibility_range_begin_margin = FAR_MARGIN
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		host.add_child(mmi)
		built_far += 1
		tris += _mesh_triangles(far_mesh) * lst.size()
	stats["replaced"] += positions.size()   # 累加语义：Main 与 OuterCity 各调一次
	stats["variants"] += built_near
	stats["far_nodes"] += built_far
	stats["triangles"] += tris
	stats["old_removed"] += removed
	print("TreeGen upgrade: trees=%d near_nodes=%d far_nodes=%d tris=%d old_removed=%d" %
		[positions.size(), built_near, built_far, tris, removed])


static func _make_mm(mesh: Mesh, xforms: Array, colors: bool = false) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.use_colors = colors
	mm.instance_count = xforms.size()
	for i in xforms.size():
		var v: Variant = xforms[i]
		mm.set_instance_transform(i, v if v is Transform3D else (v as Array)[0])
	return mm


static func _make_mm_colors(mesh: Mesh, pairs: Array) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.use_colors = true
	mm.instance_count = pairs.size()
	for i in pairs.size():
		var pr: Array = pairs[i]
		mm.set_instance_transform(i, pr[0])
		mm.set_instance_color(i, pr[1])
	return mm


## 远景简化树：与近景同轮廓（同簇布局、低模球、无枝干），避免"近处细树 /
## 远处球树"两套模型观感冲突。单面材质，实例色保留树间深浅。
## 修复记录：旧版远景是"圆柱+单球"，形状等于旧版球形树，用户会误认为
## "还有老建模"；且与近景在 90~105m 双树叠加。现改为同轮廓 + 阈值对齐。
static func _build_far_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var v := 0
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("tree|broad|0")   # 与近景 broad 变体同种子 → 簇位一致
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.17
	trunk.bottom_radius = 0.26
	trunk.height = 3.4
	trunk.radial_segments = 5
	trunk.rings = 1
	v = _append(st, trunk, Transform3D(Basis(), Vector3(0, 1.7, 0)),
		Color(0.34, 0.27, 0.19), true, v)
	var blob := SphereMesh.new()
	blob.radius = 1.0
	blob.height = 2.0
	blob.radial_segments = 5
	blob.rings = 3
	# 与 _build_family_mesh("broad") 相同的簇布局参数，只取前 4 团、低模
	var crown_r := 3.1
	var crown_y := 4.7
	for c in 4:
		var a := TAU * float(c) / 8.0 + rng.randf_range(-0.3, 0.3)
		var t := rng.randf_range(0.15, 0.95)
		var rr := crown_r * (0.35 + 0.6 * t)
		var cy := crown_y + (crown_r * 0.42 * t) * (0.6 + 0.5 * rng.randf())
		var scl := rng.randf_range(0.85, 1.35) * (crown_r / 3.0) * 1.15
		var shade := 0.85 + 0.25 * rng.randf()
		v = _append(st, blob,
			Transform3D(Basis().scaled(Vector3(scl, scl * 0.82, scl)),
				Vector3(cos(a) * rr, cy, sin(a) * rr)),
			Color(0.22 * shade, 0.38 * shade, 0.18 * shade), true, v)
	v = _append(st, blob,
		Transform3D(Basis().scaled(Vector3(crown_r * 0.6, crown_r * 0.44, crown_r * 0.6)),
			Vector3(0, crown_y + crown_r * 0.42, 0)),
		Color(0.24, 0.41, 0.19), true, v)
	var mesh := ArrayMesh.new()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.95
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, st.commit_to_arrays())
	mesh.surface_set_material(0, mat)
	return mesh


## 移除旧树视觉节点（前缀匹配，含 Godot 自动改名的 xxx2 副本），
## 同时清掉上一次 upgrade 留下的 TreeVis* ——保证 upgrade() 可重入不叠加
static func _remove_old(host: Node) -> int:
	var n := 0
	for c in host.get_children():
		var nm := str(c.name)
		if nm.begins_with("TreeTrunksMM") or nm.begins_with("TreeLeavesMM") \
				or nm.begins_with("TreeVisN_") or nm.begins_with("TreeVisF_"):
			host.remove_child(c)
			c.queue_free()
			n += 1
	return n


## 位置哈希（确定性伪随机 0~1）：不消耗任何 rng，跨运行一致
static func _hash01(p: Vector3, salt: int) -> float:
	var xi := int(round(p.x * 7.0))
	var zi := int(round(p.z * 7.0))
	var h := hash((xi * 73856093) ^ (zi * 19349663) ^ (salt * 83492791))
	return float(h & 0x7FFFFFFF) / float(0x7FFFFFFF)


# ---------------------------------------------------------------- 网格构建
## 单个变体的合并网格：bark 面（干+枝+土墩）+ leaf 面（叶簇，顶点色明暗）
static func _build_family_mesh(family: String, tint: int,
		leaf_kit: Dictionary, bark_kit: Dictionary) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("tree|%s|%d" % [family, tint])   # 固定种子：同变体逐字节一致

	var bark := SurfaceTool.new()
	bark.begin(Mesh.PRIMITIVE_TRIANGLES)
	var leaf := SurfaceTool.new()
	leaf.begin(Mesh.PRIMITIVE_TRIANGLES)
	var bark_v := 0   # SurfaceTool 无 get_vertex_count()，手动维护基址
	var leaf_v := 0

	# ---- 形态参数（计划 B4：三族）----
	var trunk_h := 3.4
	var crown_y := 4.6
	var crown_r := 3.0
	var clusters := 7
	var branches := 4
	match family:
		"broad":
			trunk_h = 3.4; crown_y = 4.7; crown_r = 3.1; clusters = 8; branches = 4
		"narrow":
			trunk_h = 4.6; crown_y = 5.7; crown_r = 2.0; clusters = 6; branches = 3
		"low":
			trunk_h = 2.6; crown_y = 3.3; crown_r = 2.5; clusters = 6; branches = 5

	# ---- 主干（上细下粗）+ 根部土墩 ----
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.15
	trunk.bottom_radius = 0.26
	trunk.height = trunk_h
	trunk.radial_segments = 7
	trunk.rings = 1
	bark_v = _append(bark, trunk, Transform3D(Basis(), Vector3(0, trunk_h * 0.5, 0)),
		Color(1, 1, 1), false, bark_v)
	var mound := CylinderMesh.new()
	mound.top_radius = 0.62
	mound.bottom_radius = 0.78
	mound.height = 0.12
	mound.radial_segments = 9
	bark_v = _append(bark, mound, Transform3D(Basis(), Vector3(0, 0.05, 0)),
		Color(0.42, 0.34, 0.24), false, bark_v)   # 树池/土壤色（B4 根部要求）

	# ---- 一级枝干（自主干斜向上伸向叶簇中心）----
	var tip_dirs: Array[Vector3] = []
	for b in branches:
		var a := TAU * float(b) / float(branches) + rng.randf_range(-0.35, 0.35)
		var up := rng.randf_range(0.55, 0.85)
		var dir := Vector3(cos(a) * (1.0 - up), up, sin(a) * (1.0 - up)).normalized()
		var start := Vector3(cos(a) * 0.14, trunk_h * rng.randf_range(0.72, 0.95),
			sin(a) * 0.14)
		var length := crown_r * rng.randf_range(0.52, 0.78)
		var bl := CylinderMesh.new()
		bl.top_radius = 0.045
		bl.bottom_radius = 0.10
		bl.height = length
		bl.radial_segments = 5
		var q := Quaternion(Vector3.UP, dir)
		var mid := start + dir * (length * 0.5)
		bark_v = _append(bark, bl, Transform3D(Basis(q), mid), Color(1, 1, 1),
			false, bark_v)
		tip_dirs.append(start + dir * length)

	# ---- 叶簇：沿冠壳分布的不透明低模球（顶点色明暗）----
	var leaf_prim := SphereMesh.new()
	leaf_prim.radius = 1.0
	leaf_prim.height = 2.0
	leaf_prim.radial_segments = 7
	leaf_prim.rings = 4
	var tsc: float = TINT_SCALE[tint]
	for c in clusters:
		var a := TAU * float(c) / float(clusters) + rng.randf_range(-0.3, 0.3)
		var t := (0.35 + 0.65 * rng.randf()) if family == "narrow" \
			else rng.randf_range(0.15, 0.95)
		var rr := crown_r * (0.35 + 0.6 * t)
		var cy := crown_y + (crown_r * 0.42 * t) * (0.6 + 0.5 * rng.randf())
		if family == "narrow":
			cy = crown_y - crown_r * 0.55 + t * (crown_r * 1.5)
		var center := Vector3(cos(a) * rr, cy, sin(a) * rr)
		var scl := rng.randf_range(0.85, 1.35) * (crown_r / 3.0)
		var shade := 0.82 + 0.30 * rng.randf()
		var col := Color(LEAF_BASE.r * tsc * shade, LEAF_BASE.g * tsc * shade,
			LEAF_BASE.b * tsc * shade)
		var xf := Transform3D(
			Basis().scaled(Vector3(scl, scl * 0.82, scl)), center)
		leaf_v = _append(leaf, leaf_prim, xf, col, true, leaf_v)
	# 冠顶合拢簇
	var top := Vector3(0, crown_y + crown_r * 0.45, 0)
	leaf_v = _append(leaf, leaf_prim,
		Transform3D(Basis().scaled(Vector3(crown_r * 0.55, crown_r * 0.4, crown_r * 0.55)), top),
		Color(LEAF_BASE.r * tsc * 1.08, LEAF_BASE.g * tsc * 1.08, LEAF_BASE.b * tsc * 1.08),
		true, leaf_v)

	# ---- 组装 ArrayMesh + 材质 ----
	var mesh := ArrayMesh.new()
	var bark_mat := StandardMaterial3D.new()
	bark_mat.albedo_color = Color(1, 1, 1)
	bark_mat.roughness = 0.92
	if bark_kit.get("albedo") != null:
		bark_mat.albedo_texture = bark_kit["albedo"]
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bark.commit_to_arrays())
	mesh.surface_set_material(0, bark_mat)

	var leaf_mat := StandardMaterial3D.new()
	leaf_mat.vertex_color_use_as_albedo = true   # 顶点色 × 贴图 = 簇间明暗
	leaf_mat.roughness = 0.85
	if leaf_kit.get("albedo") != null:
		leaf_mat.albedo_texture = leaf_kit["albedo"]
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, leaf.commit_to_arrays())
	mesh.surface_set_material(1, leaf_mat)

	# ---- LOD：由 upgrade() 的分块 + visibility_range 承担（本构建无
	# ArrayMesh.generate_lod，见文件头注释），网格本身不再处理 ----
	return mesh


## 把一个 PrimitiveMesh 经变换追加进 SurfaceTool；返回新的顶点基址
##（SurfaceTool 无 get_vertex_count()，调用方须传入并回收当前计数）
static func _append(st: SurfaceTool, prim: PrimitiveMesh, xf: Transform3D,
		tint: Color, use_color: bool, base: int) -> int:
	var arrays := prim.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	for i in verts.size():
		st.set_normal((xf.basis * norms[i]).normalized())
		if uvs.size() > i:
			st.set_uv(uvs[i])
		if use_color:
			st.set_color(tint)
		st.add_vertex(xf * verts[i])
	for i in idx.size():
		st.add_index(base + idx[i])
	return base + verts.size()


static func _mesh_triangles(mesh: ArrayMesh) -> int:
	var n := 0
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		if idx.size() > 0:
			n += idx.size() / 3
	return n


static func stats_text() -> String:
	return "TreeGen replaced=%d near=%d far=%d tris=%d old_removed=%d" % [
		stats["replaced"], stats["variants"], stats["far_nodes"],
		stats["triangles"], stats["old_removed"]]
