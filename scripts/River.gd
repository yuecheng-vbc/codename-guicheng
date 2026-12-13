extends Node3D
## 环城河 + 四座跨河大桥 + 跨河车流 + 桥下游艇
## 河面比城区低 1.6m，两岸是石砌河岸；西岸有下水坡道，人可以走下水游泳
## 东/西/南/北四条城市主轴各有一座桥，把内城与外城连成一张路网

const INNER := 176.0          # 城区边缘（河内岸）
const OUTER := 282.0          # 河外岸
const RIVER_W := OUTER - INNER
const WATER_Y := -1.6
const BED_Y := -4.2
const BRIDGE_Z := 0.0
const PIER_Z := 26.0          # 游艇码头位置（避开桥洞与下水坡道）
const DECK_Y := 4.8
const RAMP_LEN := 20.0        # 引桥水平长度
const RAMP_BACK := 3.0        # 引桥起点往引道里多探 3m，和引道地面没有接缝/坎
const RAMP_TOE := 6.0         # 引桥低端再往地里埋 6m：不让"桥板端面"变成车头撞上的墙
const DECK_T := 0.95
const HALF_W := 12.0          # 桥面半宽（双向四车道 + 两侧余量）
const APPROACH_IN := 22.0     # 城内引道长度
const APPROACH_OUT := 30.0    # 外城引道长度（穿过滨河绿带，接到外城环路）
const TRAFFIC_LIMIT := 568.0  # 跨河车流折返点（外城边缘）

var main: Node
var bridge_cars: Array = []
var yacht: Node3D = null
var _time := 0.0

## 四条桥：局部坐标 +x 从内岸指向外岸
const BRIDGES := [
	{"tag": "E", "yaw": 0.0, "origin": Vector3(176.0, 0.0, 0.0)},
	{"tag": "W", "yaw": PI, "origin": Vector3(-176.0, 0.0, 0.0)},
	{"tag": "S", "yaw": -PI * 0.5, "origin": Vector3(0.0, 0.0, 176.0)},
	{"tag": "N", "yaw": PI * 0.5, "origin": Vector3(0.0, 0.0, -176.0)},
]

func setup(m: Node) -> void:
	main = m
	_build_bed()
	_build_water()
	_build_quays()
	_build_boat_ramps()
	_build_bridges()
	_build_pier()
	_spawn_arterial_traffic()
	_spawn_yacht()

# ---------------------------------------------------------------- 材质
func _mat(c: Color, rough := 0.9, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

func _box(pos: Vector3, size: Vector3, mat: Material, parent: Node = null, shadow := true) -> MeshInstance3D:
	var p: Node = self if parent == null else parent
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	if not shadow:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.add_child(mi)
	return mi

## 带旋转的方块（引桥 / 坡道用）
func _slab(pos: Vector3, size: Vector3, rot_z: float, mat: Material, collide := true) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	mi.rotation.z = rot_z
	add_child(mi)
	if collide:
		var body := StaticBody3D.new()
		body.position = pos
		body.rotation.z = rot_z
		var cs := CollisionShape3D.new()
		var sh := BoxShape3D.new()
		sh.size = size
		cs.shape = sh
		body.add_child(cs)
		add_child(body)
	return mi

func _collider_box(pos: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	body.add_child(cs)
	add_child(body)

# -- 局部坐标版本（整座桥挂在一个旋转过的 Node3D 下，四座桥共用同一套建模） --
func _box_local(parent: Node3D, pos: Vector3, size: Vector3, mat: Material, shadow := true) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	if not shadow:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi

func _collider_local(parent: Node3D, pos: Vector3, size: Vector3, rot_z := 0.0) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	# 斜放的板（引桥 / 过渡坡）碰撞体必须跟着转，否则会留下一块水平的隐形板挡路
	body.rotation.z = rot_z
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	body.add_child(cs)
	parent.add_child(body)

func _slab_local(parent: Node3D, pos: Vector3, size: Vector3, rot_z: float, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	mi.rotation.z = rot_z
	parent.add_child(mi)
	_collider_local(parent, pos, size, rot_z)
	return mi

## 沿坡面铺一段路板：顶面严格落在 (a0,y0)→(a1,y1) 这条线上，物理面 = 视觉面
## offset 是顶面沿法线再抬起的距离（车道线用 0.012，护栏用 1.1 相当于"从路面立起 1.1m"）
func _strip_local(g: Node3D, a0: float, y0: float, a1: float, y1: float,
		width: float, thick: float, mat: Material, offset := 0.0,
		collide := true, z := 0.0) -> void:
	var dx := a1 - a0
	var dy := y1 - y0
	var length := sqrt(dx * dx + dy * dy)
	if length < 0.01:
		return
	var ang := atan2(dy, dx)
	var nx := -sin(ang)
	var ny := cos(ang)
	var cx := (a0 + a1) * 0.5 + nx * (offset - thick * 0.5)
	var cy := (y0 + y1) * 0.5 + ny * (offset - thick * 0.5)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(length, thick, width)
	mi.mesh = bm
	mi.material_override = mat
	mi.position = Vector3(cx, cy, z)
	mi.rotation.z = ang
	if not collide:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	g.add_child(mi)
	if collide:
		_collider_local(g, Vector3(cx, cy, z), Vector3(length, thick, width), ang)


# ---------------------------------------------------------------- 河床 / 水面
func _build_bed() -> void:
	# 一整块河床（顺带把城区地下的空洞也封住，从水里看不到穿帮）
	var mi := _box(Vector3(0.0, BED_Y - 0.15, 0.0), Vector3(OUTER * 2.0 + 20.0, 0.3, OUTER * 2.0 + 20.0),
		_mat(Color(0.24, 0.22, 0.18), 1.0), null, false)
	mi.name = "RiverBed"
	_collider_box(Vector3(0.0, BED_Y - 0.15, 0.0), Vector3(OUTER * 2.0 + 20.0, 0.3, OUTER * 2.0 + 20.0))

func _build_water() -> void:
	var wm := StandardMaterial3D.new()
	wm.albedo_color = Color(0.15, 0.42, 0.50, 0.74)
	wm.roughness = 0.09
	wm.metallic = 0.0
	wm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	# 四条水面拼成环带（南北两条覆盖四角）
	var strips := [
		[OUTER * 2.0 + 4.0, OUTER - INNER, 0.0, -(INNER + OUTER) * 0.5],
		[OUTER * 2.0 + 4.0, OUTER - INNER, 0.0, (INNER + OUTER) * 0.5],
		[OUTER - INNER, (INNER) * 2.0, -(INNER + OUTER) * 0.5, 0.0],
		[OUTER - INNER, (INNER) * 2.0, (INNER + OUTER) * 0.5, 0.0],
	]
	for s in strips:
		var mi := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(float(s[0]), float(s[1]))
		mi.mesh = pm
		mi.position = Vector3(float(s[2]), WATER_Y, float(s[3]))
		mi.material_override = wm
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)

# ---------------------------------------------------------------- 石砌河岸
func _build_quays() -> void:
	var stone := _mat(Color(0.55, 0.53, 0.48), 0.92)
	var stone_dark := _mat(Color(0.44, 0.42, 0.38), 0.95)
	var h := 0.0 - BED_Y
	var cy := (0.0 + BED_Y) * 0.5
	# 内岸（城区一侧）：顶面与城区地面齐平，从水里看是一道 1.6m 高的石岸
	for s in [1.0, -1.0]:
		_box(Vector3(s * (INNER + 0.4), cy, 0.0), Vector3(0.8, h, INNER * 2.0), stone)
		_collider_box(Vector3(s * (INNER + 0.4), cy, 0.0), Vector3(0.8, h, INNER * 2.0))
		_box(Vector3(0.0, cy, s * (INNER + 0.4)), Vector3(INNER * 2.0, h, 0.8), stone)
		_collider_box(Vector3(0.0, cy, s * (INNER + 0.4)), Vector3(INNER * 2.0, h, 0.8))
	# 外岸（外城一侧）：顶面与滨河绿带齐平
	var oh := -0.04 - BED_Y
	var ocy := (-0.04 + BED_Y) * 0.5
	for s in [1.0, -1.0]:
		_box(Vector3(s * (OUTER - 0.4), ocy, 0.0), Vector3(0.8, oh, OUTER * 2.0), stone_dark)
		_collider_box(Vector3(s * (OUTER - 0.4), ocy, 0.0), Vector3(0.8, oh, OUTER * 2.0))
		_box(Vector3(0.0, ocy, s * (OUTER - 0.4)), Vector3(OUTER * 2.0, oh, 0.8), stone_dark)
		_collider_box(Vector3(0.0, ocy, s * (OUTER - 0.4)), Vector3(OUTER * 2.0, oh, 0.8))
	# 岸边压顶石
	for s in [1.0, -1.0]:
		_box(Vector3(s * (INNER + 0.4), 0.04, 0.0), Vector3(1.2, 0.12, INNER * 2.0),
			_mat(Color(0.68, 0.66, 0.6), 0.9), null, false)
		_box(Vector3(0.0, 0.04, s * (INNER + 0.4)), Vector3(INNER * 2.0, 0.12, 1.2),
			_mat(Color(0.68, 0.66, 0.6), 0.9), null, false)

## 下水坡道：从城区地面斜插到河床（人能走下去 / 走上来）
func _build_boat_ramps() -> void:
	var ramp_mat := _mat(Color(0.5, 0.49, 0.45), 0.95)
	for spec in [[INNER, 46.0, 1.0], [INNER, -46.0, 1.0], [-INNER, 46.0, -1.0], [-INNER, -46.0, -1.0]]:
		var x0: float = spec[0]
		var z: float = spec[1]
		var sgn: float = spec[2]
		var run := 9.0
		var drop := 0.0 - BED_Y
		var ang := atan2(drop, run)
		var length := sqrt(run * run + drop * drop)
		var cx := x0 + sgn * run * 0.5
		var cy2 := (0.0 + BED_Y) * 0.5
		_slab(Vector3(cx, cy2, z), Vector3(length, 0.45, 9.0), -sgn * ang, ramp_mat)

# ---------------------------------------------------------------- 大桥（四向）
## 桥轴路面的可行驶顶面高度（a = |x| 或 |z|）：
## 引道 0.02 → 引桥匀速爬升 → 主跨 5.275 → 外引桥下落 → 外城引道 0.02
## 车辆位置、引桥建模、碰撞体全部以这一条线为准，三者不会再打架
func surface_y(a: float) -> float:
	var top := DECK_Y + DECK_T * 0.5
	var seg := RAMP_LEN + RAMP_BACK
	if a <= INNER - RAMP_BACK:
		return 0.02
	if a < INNER + RAMP_LEN:
		return lerpf(0.02, top, (a - (INNER - RAMP_BACK)) / seg)
	if a <= OUTER - RAMP_LEN:
		return top
	if a < OUTER + RAMP_BACK:
		return lerpf(top, 0.02, (a - (OUTER - RAMP_LEN)) / seg)
	return 0.02

## 桥组局部坐标（内岸 = 0）下的路面高度
func _surface_local(a: float) -> float:
	return surface_y(a + INNER)

func deck_y(x: float) -> float:
	var a := absf(x)
	if a <= INNER:
		return 0.0
	if a < INNER + RAMP_LEN:
		return DECK_Y * (a - INNER) / RAMP_LEN
	if a <= OUTER - RAMP_LEN:
		return DECK_Y
	if a < OUTER:
		return DECK_Y * (OUTER - a) / RAMP_LEN
	return 0.0

func _build_bridges() -> void:
	for spec in BRIDGES:
		var g := Node3D.new()
		g.name = "Bridge_%s" % str(spec["tag"])
		g.position = spec["origin"]
		g.rotation.y = float(spec["yaw"])
		add_child(g)
		_build_bridge_local(g)
		_build_approach_local(g, str(spec["tag"]), float(spec["yaw"]))

func _build_bridge_local(g: Node3D) -> void:
	var deck := _mat(Color(0.30, 0.31, 0.33), 0.92)
	var rail := _mat(Color(0.72, 0.74, 0.76), 0.55, 0.35)
	var pier := _mat(Color(0.52, 0.51, 0.47), 0.95)
	var line := _mat(Color(0.92, 0.9, 0.8), 0.7)

	var mid_x := RIVER_W * 0.5
	var top := DECK_Y + DECK_T * 0.5      # 桥面可行驶顶面（车轮踩的就是这条线）

	# 引桥下方的实心路堤：桥板不再是悬空的一片薄板。
	# 顶面贴着桥板底面，起点埋进引道地面以下，路堤不会露在路面上。
	var fill := _mat(Color(0.52, 0.5, 0.45), 0.96)
	fill.cull_mode = BaseMaterial3D.CULL_DISABLED
	var under := top - DECK_T - 0.02
	_wedge_local(g, -RAMP_BACK, RAMP_LEN, -HALF_W, HALF_W, under, fill,
		0.02 - DECK_T - 0.02)
	# 外引桥是往下走的，陆堤从外端（低）倒着升到内端（高）
	_wedge_local(g, RIVER_W + RAMP_BACK, RIVER_W - RAMP_LEN, -HALF_W, HALF_W, under, fill,
		0.02 - DECK_T - 0.02)

	# 两端引桥：顶面从引道地面（0.02）一路升到桥面（5.275），物理面和视觉面同一条线。
	# 低端再往路面下埋 RAMP_TOE 米（表面沉到地平面以下），车从平路开上来时
	# 只会接触"坡面"（可行驶斜面），不会撞到桥板的端面（那是一堵向下的墙）
	var slope := (top - 0.02) / (RAMP_LEN + RAMP_BACK)
	var toe_y := 0.02 - slope * RAMP_TOE
	_strip_local(g, -RAMP_BACK - RAMP_TOE, toe_y, RAMP_LEN, top, HALF_W * 2.0, DECK_T, deck)
	_strip_local(g, RIVER_W - RAMP_LEN, top, RIVER_W + RAMP_BACK + RAMP_TOE, toe_y,
		HALF_W * 2.0, DECK_T, deck)
	# 主跨
	_strip_local(g, RAMP_LEN, top, RIVER_W - RAMP_LEN, top, HALF_W * 2.0, DECK_T, deck)

	# 纵向侧梁（桥的"脊"，让断面看起来有结构）：吊在桥板底下，通长一条
	var girder := _mat(Color(0.22, 0.23, 0.25), 0.9)
	for sz0 in [1.0, -1.0]:
		var gz: float = BRIDGE_Z + sz0 * (HALF_W - 0.28)
		_strip_local(g, -RAMP_BACK, 0.02, RAMP_LEN, top, 0.34, 0.7, girder,
			-(DECK_T + 0.02), false, gz)
		_strip_local(g, RAMP_LEN, top, RIVER_W - RAMP_LEN, top, 0.34, 0.7, girder,
			-(DECK_T + 0.02), false, gz)
		_strip_local(g, RIVER_W - RAMP_LEN, top, RIVER_W + RAMP_BACK, 0.02, 0.34, 0.7, girder,
			-(DECK_T + 0.02), false, gz)

	# 车道线：中线 + 两侧分道线，沿坡度铺，全程不断
	for lz in [0.0, -6.0, 6.0]:
		var w := 0.35 if absf(lz) < 0.01 else 0.16
		var trim := 4.0 if absf(lz) < 0.01 else 0.0
		_strip_local(g, -RAMP_BACK + 1.0, 0.02, RAMP_LEN, top, w, 0.02, line, 0.012, false, lz)
		_strip_local(g, RAMP_LEN, top, RIVER_W - RAMP_LEN, top, w, 0.02, line, 0.012, false, lz)
		_strip_local(g, RIVER_W - RAMP_LEN, top, RIVER_W + RAMP_BACK - 1.0, 0.02, w, 0.02,
			line, 0.012, false, lz)
		# 主跨两端留一小段空档，看着像路口前的断线
		if trim > 0.0:
			pass

	# 护栏（主跨 + 两段引桥，各两条）：从路面立起 1.1m，带碰撞，车不会飞出桥
	for sz in [1.0, -1.0]:
		var rz: float = BRIDGE_Z + sz * (HALF_W - 0.4)
		_strip_local(g, -RAMP_BACK, 0.02, RAMP_LEN, top, 0.2, 1.1, rail, 1.1, true, rz)
		_strip_local(g, RAMP_LEN, top, RIVER_W - RAMP_LEN, top, 0.2, 1.1, rail, 1.1, true, rz)
		_strip_local(g, RIVER_W - RAMP_LEN, top, RIVER_W + RAMP_BACK, 0.02, 0.2, 1.1, rail,
			1.1, true, rz)

	# 桥墩（伸到河床，挡住游艇）
	for px in [RAMP_LEN + 18.0, mid_x, RIVER_W - RAMP_LEN - 18.0]:
		var ptop := DECK_Y - DECK_T * 0.5
		var h2 := ptop - BED_Y
		_box_local(g, Vector3(px, BED_Y + h2 * 0.5, BRIDGE_Z), Vector3(3.6, h2, 6.0), pier)
		_collider_local(g, Vector3(px, BED_Y + h2 * 0.5, BRIDGE_Z), Vector3(3.6, h2, 6.0))
		# 桥墩顶部的盖梁
		_box_local(g, Vector3(px, ptop + 0.25, BRIDGE_Z), Vector3(4.6, 0.5, HALF_W * 1.7), pier, false)

	# 桥头堡装饰柱（圆柱 + 柱帽，比方块自然）：底端坐在引桥路面上
	for sx3 in [0.8, RIVER_W - 0.8]:
		var base_y := _surface_local(sx3)
		for sz3 in [1.0, -1.0]:
			var cz3: float = BRIDGE_Z + sz3 * (HALF_W - 0.5)
			var post := MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = 0.46
			cm.bottom_radius = 0.52
			cm.height = 4.8
			cm.radial_segments = 12
			post.mesh = cm
			post.position = Vector3(sx3, base_y + 2.4, cz3)
			post.material_override = pier
			g.add_child(post)
			_box_local(g, Vector3(sx3, base_y + 4.95, cz3), Vector3(1.25, 0.3, 1.25), pier, false)


## 引道：城内 22m + 外城 30m（穿过滨河绿带接外城环路）
func _build_approach_local(g: Node3D, tag: String, yaw: float) -> void:
	var asphalt := _mat(Color(0.20, 0.20, 0.22), 0.95)
	var kerb := _mat(Color(0.60, 0.58, 0.53), 0.9)
	var line := _mat(Color(0.92, 0.9, 0.8), 0.7)

	# 城内引道
	var cin := -APPROACH_IN * 0.5
	_box_local(g, Vector3(cin, 0.015, 0.0), Vector3(APPROACH_IN + 2.0, 0.05, HALF_W * 2.0), asphalt)
	_collider_local(g, Vector3(cin, -0.1, 0.0), Vector3(APPROACH_IN + 2.0, 0.2, HALF_W * 2.0))
	# 外城引道
	var cout := RIVER_W + APPROACH_OUT * 0.5
	_box_local(g, Vector3(cout, 0.015, 0.0), Vector3(APPROACH_OUT, 0.05, HALF_W * 2.0), asphalt)
	_collider_local(g, Vector3(cout, -0.1, 0.0), Vector3(APPROACH_OUT, 0.2, HALF_W * 2.0))

	# 中线
	_box_local(g, Vector3(cin, 0.05, 0.0), Vector3(APPROACH_IN, 0.02, 0.35), line, false)
	_box_local(g, Vector3(cout, 0.05, 0.0), Vector3(APPROACH_OUT - 1.0, 0.02, 0.35), line, false)

	# 两侧路缘石
	for sz in [-1.0, 1.0]:
		_box_local(g, Vector3(cin, 0.10, sz * 12.15), Vector3(APPROACH_IN + 2.0, 0.22, 0.45), kerb)
		_box_local(g, Vector3(cout, 0.10, sz * 12.15), Vector3(APPROACH_OUT, 0.22, 0.45), kerb)

	# 桥头不再单独做小过渡坡：引桥本身已经探进引道 3m 并直接落在路面上，
	# 多一块斜板反而会在接缝处顶出一个坎

	# 指路牌：进城方向一面，告诉玩家桥通向哪里
	_build_bridge_sign(g, tag)

func _build_bridge_sign(g: Node3D, tag: String) -> void:
	var m_post := _mat(Color(0.34, 0.36, 0.38), 0.5, 0.5)
	var m_board := _mat(Color(0.08, 0.24, 0.48), 0.55)
	var m_trim := _mat(Color(0.92, 0.94, 0.96), 0.6)
	var sx := -26.0   # 退到街区人行道上，别把指路牌立在内城环路车道里
	var sz := 10.4
	for dz in [-1.7, 1.7]:
		_box_local(g, Vector3(sx, 1.7, sz + dz), Vector3(0.12, 3.4, 0.12), m_post, false)
	# 指示牌面（在人头顶之上，不影响通行）：要有碰撞，子弹不能从牌面穿过去
	_box_local(g, Vector3(sx, 3.05, sz), Vector3(0.12, 1.55, 4.6), m_board, false)
	_collider_local(g, Vector3(sx, 3.05, sz), Vector3(0.12, 1.55, 4.6))
	_box_local(g, Vector3(sx - 0.075, 3.70, sz), Vector3(0.03, 0.10, 4.3), m_trim, false)

	var names := {"E": "东环路", "W": "西环路", "S": "南环路", "N": "北环路"}
	var l := Label3D.new()
	l.text = "外城 · %s\nOUTER CITY" % str(names.get(tag, "环路"))
	l.font = _sign_font()
	l.font_size = 56
	l.pixel_size = 0.0062
	l.modulate = Color(0.96, 0.98, 1.0)
	l.outline_size = 4
	l.outline_modulate = Color(0.02, 0.06, 0.14, 0.9)
	l.shaded = false
	l.double_sided = false
	l.position = Vector3(sx - 0.08, 3.02, sz)
	l.rotation.y = -PI * 0.5
	l.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	g.add_child(l)

var _sign_typeface_cached: Font = null
func _sign_font() -> Font:
	if _sign_typeface_cached == null:
		var sf := SystemFont.new()
		sf.font_names = PackedStringArray([
			"Microsoft YaHei", "PingFang SC", "Noto Sans CJK SC", "SimHei", "Arial",
		])
		_sign_typeface_cached = sf
	return _sign_typeface_cached

## 引桥下方的实心路堤（楔形棱柱）：把悬空的桥板填成路基
## 顶面从 (x0, y0) 升到 (x1, y_top)；y0 默认埋在地下
func _wedge_local(parent: Node3D, x0: float, x1: float, z0: float, z1: float,
		y_top: float, mat: Material, y0 := -0.3) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# 顶面（斜面）
	st.set_normal(Vector3(-(y_top - y0), x1 - x0, 0.0).normalized())
	st.add_vertex(Vector3(x0, y0, z0))
	st.add_vertex(Vector3(x1, y_top, z0))
	st.add_vertex(Vector3(x1, y_top, z1))
	st.add_vertex(Vector3(x0, y0, z0))
	st.add_vertex(Vector3(x1, y_top, z1))
	st.add_vertex(Vector3(x0, y0, z1))
	# 两端立面
	st.set_normal(Vector3(0, 0, -1))
	st.add_vertex(Vector3(x0, y0, z0))
	st.add_vertex(Vector3(x1, y0, z0))
	st.add_vertex(Vector3(x1, y_top, z0))
	st.set_normal(Vector3(0, 0, 1))
	st.add_vertex(Vector3(x0, y0, z1))
	st.add_vertex(Vector3(x1, y_top, z1))
	st.add_vertex(Vector3(x1, y0, z1))
	# 高端竖直面
	st.set_normal(Vector3(1, 0, 0) if x1 > x0 else Vector3(-1, 0, 0))
	st.add_vertex(Vector3(x1, y0, z0))
	st.add_vertex(Vector3(x1, y0, z1))
	st.add_vertex(Vector3(x1, y_top, z1))
	st.add_vertex(Vector3(x1, y0, z0))
	st.add_vertex(Vector3(x1, y_top, z1))
	st.add_vertex(Vector3(x1, y_top, z0))
	# 底面
	st.set_normal(Vector3(0, -1, 0))
	st.add_vertex(Vector3(x0, y0, z0))
	st.add_vertex(Vector3(x0, y0, z1))
	st.add_vertex(Vector3(x1, y0, z1))
	st.add_vertex(Vector3(x0, y0, z0))
	st.add_vertex(Vector3(x1, y0, z1))
	st.add_vertex(Vector3(x1, y0, z0))
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	parent.add_child(mi)

# ---------------------------------------------------------------- 跨河车流
## 桥上 / 过河的车现在由 CityTraffic 统一调度（同一套路网 + A* + 跟车），
## 会从内城一路开上桥、过河、进外城，不再在桥头瞬间折返。
## 这里只保留接口，方便旧的测试脚本调用。
func _spawn_arterial_traffic() -> void:
	pass

## 桥上 5.2m 车道 → 城区 4.2m 车道，进出桥时自然收窄
func _lane_width(a: float) -> float:
	if a <= 146.0:
		return 4.2
	if a < 154.0:
		return lerpf(4.2, 5.2, (a - 146.0) / 8.0)
	if a <= 312.0:
		return 5.2
	if a < 320.0:
		return lerpf(5.2, 4.2, (a - 312.0) / 8.0)
	return 4.2

## 车流实际行驶的路面高度：统一走 surface_y，和引桥建模 / 碰撞体是同一条线
func _axis_y(a: float) -> float:
	return surface_y(a)

func _arterial_pos(axis: String, s: float, lane_sign: float) -> Vector3:
	var a := absf(s)
	var lat: float = _lane_width(a) * lane_sign
	var y := _axis_y(a)
	if axis == "x":
		return Vector3(s, y, lat)
	return Vector3(lat, y, s)

func _place_arterial_car(car: Node3D, axis: String, dir: float, s: float, lane: float) -> void:
	var sign_lane := 1.0 if lane >= 0.0 else -1.0
	car.position = _arterial_pos(axis, s, sign_lane)
	var ahead_s := s + dir * 5.0
	var ahead := _arterial_pos(axis, ahead_s, sign_lane)
	if car.position.distance_to(ahead) > 0.1:
		car.look_at(ahead, Vector3.UP)

## 玩家把桥上的车开走（转成可驾驶车辆）→ 从跨河车流里摘掉
func on_car_taken(node: Node) -> void:
	for i in range(bridge_cars.size() - 1, -1, -1):
		if bridge_cars[i].get("node") == node:
			bridge_cars.remove_at(i)

## 兼容旧接口：返回某坐标处桥面的高度
func bridge_ground_y(x: float) -> float:
	return _axis_y(absf(x))

func _process(delta: float) -> void:
	if bridge_cars.is_empty():
		return
	for c in bridge_cars:
		var raw = c["node"]
		if raw == null or not is_instance_valid(raw):
			continue
		var node: Node3D = raw
		var axis: String = str(c["axis"])
		var dir: float = float(c["dir"])
		var s: float = float(c["s"])
		var lane: float = float(c["lane"])
		var base_speed: float = float(c["speed"])

		# 同轴同向跟车：前方 18m 内有车就减速
		var gap := 999.0
		for o in bridge_cars:
			if o == c:
				continue
			var oraw = o["node"]
			if oraw == null or not is_instance_valid(oraw):
				continue
			if str(o["axis"]) != axis or float(o["dir"]) != dir:
				continue
			if absf(float(o["lane"]) - lane) > 1.2:
				continue
			var ds: float = (float(o["s"]) - s) * dir
			if ds > 0.0 and ds < gap:
				gap = ds
		var want := base_speed * clampf((gap - 4.0) / 10.0, 0.05, 1.0)
		var cur: float = float(c.get("cur", base_speed))
		cur = move_toward(cur, want, 5.5 * delta)
		c["cur"] = cur
		s += dir * cur * delta
		if s > TRAFFIC_LIMIT:
			s = -TRAFFIC_LIMIT
			cur = base_speed
		elif s < -TRAFFIC_LIMIT:
			s = TRAFFIC_LIMIT
			cur = base_speed
		c["s"] = s
		_place_arterial_car(node, axis, dir, s, lane)

# ---------------------------------------------------------------- 游艇码头
## 内岸木质栈桥：从岸边伸到游艇左舷，玩家走上去按 F 上船
func _build_pier() -> void:
	var wood := _mat(Color(0.36, 0.26, 0.17), 0.92)
	var wood_d := _mat(Color(0.24, 0.17, 0.11), 0.95)
	var x0 := INNER - 0.6
	var x1 := INNER + 3.0
	var z := PIER_Z
	# 桥面
	_box(Vector3((x0 + x1) * 0.5, 0.10, z), Vector3(x1 - x0, 0.14, 3.0), wood)
	_collider_box(Vector3((x0 + x1) * 0.5, 0.10, z), Vector3(x1 - x0, 0.14, 3.0))
	# 木板缝
	for i in 7:
		var xx: float = x0 + 0.3 + float(i) * (x1 - x0 - 0.6) / 6.0
		_box(Vector3(xx, 0.172, z), Vector3(0.05, 0.02, 3.0), wood_d, null, false)
	# 桩（水里的立柱）
	for sz in [-1.0, 1.0]:
		for i in 2:
			var px: float = x0 + 0.8 + float(i) * 1.9
			var post := MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = 0.11
			cm.bottom_radius = 0.13
			cm.height = 2.6
			cm.radial_segments = 8
			post.mesh = cm
			post.position = Vector3(px, -1.0, z + sz * 1.45)
			post.material_override = wood_d
			add_child(post)
	# 系缆桩
	for sz2 in [-1.0, 1.0]:
		var boll := MeshInstance3D.new()
		var bcm := CylinderMesh.new()
		bcm.top_radius = 0.14
		bcm.bottom_radius = 0.18
		bcm.height = 0.5
		bcm.radial_segments = 8
		boll.mesh = bcm
		boll.position = Vector3(x1 - 0.4, 0.42, z + sz2 * 1.2)
		boll.material_override = wood_d
		add_child(boll)

func _spawn_yacht() -> void:
	if main == null:
		return
	var script: GDScript = load("res://scripts/Yacht.gd")
	if script == null:
		return
	yacht = script.new()
	yacht.name = "Yacht"
	# 靠内岸码头停
	yacht.position = Vector3(INNER + 5.2, WATER_Y + 0.16, PIER_Z)
	yacht.rotation.y = 0.0
	add_child(yacht)
	if main.has_method("register_yacht"):
		main.register_yacht(yacht)
	print("YACHT at ", yacht.position)

## 载具复位：游艇回到内岸码头（开走 / 搁浅后死亡都重新造一台，位置朝向与开局一致）
func reset_yacht() -> void:
	if yacht != null and is_instance_valid(yacht):
		if main != null and main.has_method("deregister_vehicle"):
			main.deregister_vehicle(yacht)
		if main != null and main.has_method("free_vehicle_camera"):
			main.free_vehicle_camera(yacht)
		yacht.queue_free()
	yacht = null
	_spawn_yacht()
