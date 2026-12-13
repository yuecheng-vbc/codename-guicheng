extends Node3D
## 城北国际机场：跑道 / 平行滑行道 / 停机坪 / 航站楼 / 塔台 / 机库 / 围界
## 停放 4 架可驾驶飞机（3 款战斗机 + 1 款宽体客机），走 x=0 北向大道与外城贯通
##
##   z -568 .. -700  连接大道（x=0，宽 40m 含路肩）
##   z -700 .. -920  机场围场
##   跑道  x -650..650, z=-866, 宽 46m；滑行道 z=-810；停机坪 z -800..-745
##   航站楼 z -742..-716；塔台 (150,-735)；机库两座（西段）

const Jet = preload("res://scripts/Jet.gd")

var main: Node
var jets: Array[Node3D] = []

func setup(m: Node) -> void:
	main = m
	_build_field()
	_build_connector()
	_build_runway()
	_build_taxiway_apron()
	_build_terminal()
	_build_tower()
	_build_hangars()
	_build_fence()
	_build_scenery()
	_spawn_aircraft()

# ---------------------------------------------------------------- 工具
func _mat(c: Color, rough := 0.85, metal := 0.05) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

func _emit(c: Color, energy := 1.5) -> StandardMaterial3D:
	var m := _mat(c, 0.4, 0.1)
	m.emission_enabled = true
	m.emission = c
	m.emission_energy_multiplier = energy
	return m

func _box(pos: Vector3, size: Vector3, mat: Material, collide := false,
		parent: Node = null) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = mat
	(parent if parent != null else self).add_child(mi)
	if collide:
		var body := StaticBody3D.new()
		body.position = pos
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

func _label(text: String, pos: Vector3, size: int, color: Color, yaw := 0.0) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font_size = size
	l.pixel_size = 0.005
	l.modulate = color
	l.outline_size = 10
	l.outline_modulate = Color(0, 0, 0, 0.85)
	l.position = pos
	l.rotation.y = yaw
	add_child(l)
	return l

# ---------------------------------------------------------------- 场地
## 机场整片地坪（含碰撞）：外城以北是一片"虚空"，这里补上地面
func _build_field() -> void:
	var grass := _mat(Color(0.30, 0.34, 0.24), 0.95)
	var field := _mat(Color(0.42, 0.43, 0.44), 0.92)
	# 大草地（视觉）
	_box(Vector3(0, 0.01, -830), Vector3(2050, 0.04, 310), grass)
	# 场内混凝土地坪（含碰撞，机轮/行人都踩得住）
	_box(Vector3(0, 0.04, -812), Vector3(1900, 0.08, 225), field, true)
	# 连接大道两侧的草地碰撞（防下路踩空）
	_collider_box(Vector3(-62, -0.05, -634), Vector3(84, 0.2, 134))
	_collider_box(Vector3(62, -0.05, -634), Vector3(84, 0.2, 134))

## 北向连接大道：外城最外沿 → 机场大门
func _build_connector() -> void:
	var asphalt := _mat(Color(0.20, 0.20, 0.22), 0.95)
	var line := _mat(Color(0.92, 0.9, 0.8), 0.7)
	_box(Vector3(0, 0.03, -634), Vector3(20, 0.06, 134), asphalt)
	_collider_box(Vector3(0, -0.05, -634), Vector3(20, 0.2, 134))
	for i in 9:
		_box(Vector3(0, 0.07, -574.0 - float(i) * 14.0), Vector3(0.3, 0.02, 6.0), line)
	_label("国际机场", Vector3(0, 4.2, -706), 60, Color(1.0, 0.95, 0.85))
	_label("INTERNATIONAL  AIRPORT", Vector3(0, 3.4, -706), 26, Color(0.72, 0.84, 1.0))

# ---------------------------------------------------------------- 跑道
func _build_runway() -> void:
	var rw := _mat(Color(0.155, 0.16, 0.17), 0.94)
	var mark := _mat(Color(0.93, 0.93, 0.9), 0.6)
	var edge := _emit(Color(1.0, 0.94, 0.7), 1.8)
	# 跑道主体 + 碰撞
	_box(Vector3(0, 0.10, -866), Vector3(1700, 0.10, 60), rw, true)
	# 中线虚线（30m 段 / 20m 空）
	for i in 34:
		_box(Vector3(-824.0 + float(i) * 50.0, 0.16, -866), Vector3(30, 0.02, 0.9), mark)
	# 跑道边线
	for sz in [-1.0, 1.0]:
		_box(Vector3(0, 0.16, -866 + sz * 29.4), Vector3(1700, 0.02, 0.7), mark)
	# 接地带标线（两侧各 6 条粗条）
	for sz in [-1.0, 1.0]:
		for i in 6:
			_box(Vector3(-800.0 + float(i) * 24.0, 0.16, -866 + sz * 15.0),
				Vector3(22, 0.02, 1.7), mark)
			_box(Vector3(800.0 - float(i) * 24.0, 0.16, -866 + sz * 15.0),
				Vector3(22, 0.02, 1.7), mark)
	# 跑道号码（平贴地面，两端互为 180°）
	var n1 := _label("09", Vector3(-836, 0.20, -866), 300, Color(0.95, 0.95, 0.92))
	n1.rotation.x = -PI * 0.5
	n1.rotation.z = PI * 0.5
	n1.pixel_size = 0.02
	var n2 := _label("27", Vector3(836, 0.20, -866), 300, Color(0.95, 0.95, 0.92))
	n2.rotation.x = -PI * 0.5
	n2.rotation.z = -PI * 0.5
	n2.pixel_size = 0.02
	# 边灯（每 50m 一对，夜航自发光）
	for i in 34:
		var x := -825.0 + float(i) * 50.0
		for sz in [-1.0, 1.0]:
			_box(Vector3(x, 0.22, -866 + sz * 31.4), Vector3(0.5, 0.22, 0.5), edge)

# ---------------------------------------------------------------- 滑行道 / 停机坪
func _build_taxiway_apron() -> void:
	var tw := _mat(Color(0.22, 0.225, 0.235), 0.92)
	var mark := _mat(Color(0.93, 0.93, 0.9), 0.6)
	# 平行滑行道 + 两条联络道
	_box(Vector3(0, 0.08, -806), Vector3(1620, 0.08, 20), tw, true)
	for x in [-810.0, 0.0, 810.0]:
		_box(Vector3(x, 0.08, -826), Vector3(20, 0.08, 40), tw, true)
	# 滑行道中线（黄线）
	for i in 40:
		_box(Vector3(-800.0 + float(i) * 40.0, 0.14, -806), Vector3(22, 0.02, 0.5),
			_mat(Color(0.95, 0.78, 0.2), 0.6))
	# 停机坪 + 车位线
	_box(Vector3(0, 0.08, -772), Vector3(1000, 0.08, 60), tw, true)
	for i in 7:
		_box(Vector3(-390.0 + float(i) * 130.0, 0.14, -772), Vector3(0.35, 0.02, 48), mark)
	# 停机坪引导线（滑行道 → 机位）
	for x in [-90.0, 0.0, 90.0, 180.0]:
		_box(Vector3(x, 0.14, -788), Vector3(0.5, 0.02, 26), mark)

# ---------------------------------------------------------------- 航站楼 / 塔台
func _build_terminal() -> void:
	var wall := _mat(Color(0.78, 0.79, 0.81), 0.5, 0.15)
	var glass := _mat(Color(0.16, 0.26, 0.34, 0.85), 0.08, 0.7)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var trim := _mat(Color(0.14, 0.15, 0.16), 0.6, 0.3)
	var roof := _mat(Color(0.30, 0.32, 0.34), 0.7, 0.2)
	var lamp := _emit(Color(1.0, 0.97, 0.9), 1.5)

	_box(Vector3(0, 6.0, -729), Vector3(200, 12.0, 26), wall, true)          # 主楼
	# 两面幕墙：必须有碰撞，子弹不能从玻璃幕墙直接打进航站楼
	_box(Vector3(0, 6.2, -729), Vector3(201, 10.0, 0.4), glass, true)         # 面向停机坪幕墙
	_box(Vector3(0, 6.2, -715.6), Vector3(201, 10.0, 0.4), glass, true)       # 面向广场幕墙
	_box(Vector3(0, 12.4, -729), Vector3(206, 0.8, 30), roof, true)          # 屋顶
	# 玻璃肋条
	for i in 20:
		_box(Vector3(-95.0 + float(i) * 10.0, 6.2, -728.7), Vector3(0.3, 10.0, 0.3), trim)
	# 门头雨棚 + 标牌
	_box(Vector3(0, 8.4, -714.0), Vector3(40, 0.5, 6), trim, true)
	_label("国际机场 · 航站楼", Vector3(0, 11.2, -715.4), 56, Color(1.0, 0.96, 0.88))
	_label("国内出发 → →", Vector3(-24, 5.6, -728.4), 30, Color(0.82, 0.9, 1.0), PI)
	# 屋顶灯带
	for z in [-738.0, -729.0, -720.0]:
		_box(Vector3(0, 12.9, z), Vector3(180, 0.12, 0.4), lamp)
	# 廊桥四座（伸向停机坪）
	for x in [-75.0, -25.0, 25.0, 75.0]:
		_box(Vector3(x, 5.0, -748), Vector3(6, 4.5, 34), wall, true)
		_box(Vector3(x, 7.4, -762), Vector3(9, 0.5, 8), roof, true)
	# 楼前广场 + 停车位
	var lot := _mat(Color(0.24, 0.245, 0.255), 0.92)
	_box(Vector3(0, 0.08, -700), Vector3(320, 0.08, 26), lot, true)

func _build_tower() -> void:
	var body_m := _mat(Color(0.72, 0.73, 0.75), 0.5, 0.2)
	var glass := _mat(Color(0.13, 0.22, 0.30), 0.06, 0.85)
	var dark := _mat(Color(0.12, 0.13, 0.14), 0.6, 0.3)
	var cab := _emit(Color(0.5, 0.75, 1.0), 0.6)
	var base := Vector3(240, 0, -732)
	_cyl_tower(base + Vector3(0, 11, 0), 5.0, 22.0, body_m)
	# 顶部管制舱（八棱玻璃舱）
	var cab_node := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 7.0
	cm.bottom_radius = 6.0
	cm.height = 4.0
	cm.radial_segments = 8
	cab_node.mesh = cm
	cab_node.position = base + Vector3(0, 24.0, 0)
	cab_node.material_override = glass
	add_child(cab_node)
	_box(base + Vector3(0, 26.4, 0), Vector3(11, 0.8, 11), dark, true)
	_box(base + Vector3(0, 27.6, 0), Vector3(0.4, 1.6, 0.4), cab)
	_label("塔台", base + Vector3(0, 20.5, 5.2), 42, Color(1.0, 0.95, 0.85))
	# 天线
	_box(base + Vector3(0, 30.5, 0), Vector3(0.15, 3.5, 0.15), dark)

func _cyl_tower(pos: Vector3, r: float, h: float, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r * 0.82
	cm.bottom_radius = r
	cm.height = h
	cm.radial_segments = 16
	mi.mesh = cm
	mi.position = pos
	mi.material_override = mat
	add_child(mi)
	var body := StaticBody3D.new()
	body.position = pos
	var cs := CollisionShape3D.new()
	var sh := CylinderShape3D.new()
	sh.radius = r
	sh.height = h
	cs.shape = sh
	body.add_child(cs)
	add_child(body)

# ---------------------------------------------------------------- 机库
func _build_hangars() -> void:
	var wall := _mat(Color(0.55, 0.56, 0.58), 0.6, 0.3)
	var roof_m := _mat(Color(0.35, 0.37, 0.39), 0.6, 0.4)
	var floor_m := _mat(Color(0.30, 0.31, 0.32), 0.9)
	var stripe := _emit(Color(0.4, 0.7, 1.0), 1.2)
	# 四座拱顶机库（正面朝停机坪 +z，开口可进）
	for i in 4:
		var cx := -760.0 + float(i) * 140.0
		var cz := -788.0
		# 侧墙 / 后墙
		_box(Vector3(cx - 55.0, 6.5, cz), Vector3(2.0, 13.0, 44), wall, true)
		_box(Vector3(cx + 55.0, 6.5, cz), Vector3(2.0, 13.0, 44), wall, true)
		_box(Vector3(cx, 6.5, cz - 22.0), Vector3(112.0, 13.0, 2.0), wall, true)
		# 拱顶：三段折板
		_box(Vector3(cx - 36.0, 10.0, cz), Vector3(40, 1.0, 44), roof_m).rotation.z = 0.30
		_box(Vector3(cx, 14.2, cz), Vector3(38, 1.0, 44), roof_m)
		_box(Vector3(cx + 36.0, 10.0, cz), Vector3(40, 1.0, 44), roof_m).rotation.z = -0.30
		_box(Vector3(cx, 0.05, cz), Vector3(108, 0.1, 42), floor_m, true)
		# 门楣 + 标识
		_box(Vector3(cx, 12.6, cz + 22.0), Vector3(110, 1.0, 1.5), roof_m, true)
		_label("机库 %d" % (i + 1), Vector3(cx, 13.8, cz + 22.6), 40, Color(0.85, 0.9, 1.0))
		_box(Vector3(cx, 12.0, cz + 21.0), Vector3(100, 0.15, 0.3), stripe)
		# 内部灯
		var ol := OmniLight3D.new()
		ol.position = Vector3(cx, 11.0, cz)
		ol.light_color = Color(1.0, 0.95, 0.88)
		ol.light_energy = 3.0
		ol.omni_range = 40.0
		add_child(ol)

# ---------------------------------------------------------------- 围界
func _build_fence() -> void:
	var post := _mat(Color(0.45, 0.47, 0.5), 0.6, 0.6)
	var mesh_m := _mat(Color(0.62, 0.65, 0.68, 0.45), 0.8, 0.3)
	mesh_m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	# 南 / 东 / 西 / 北 四面围栏，南面在 x=0 处留 24m 大门
	var segments := [
		[Vector3(900, 1.6, -830), Vector3(0.2, 3.2, 260)],           # 东
		[Vector3(-900, 1.6, -830), Vector3(0.2, 3.2, 260)],          # 西
		[Vector3(0, 1.6, -960), Vector3(1800, 3.2, 0.2)],            # 北
	]
	var skip_first := true
	for seg in segments:
		if skip_first and absf(float(seg[1].x)) > 600.0:
			skip_first = false
			# 南墙分左右两段，中间留大门
			_box(Vector3(-342, 1.6, -700), Vector3(640, 3.2, 0.2), mesh_m)
			_box(Vector3(342, 1.6, -700), Vector3(640, 3.2, 0.2), mesh_m)
			for x in [-664.0, -24.0, 24.0, 664.0]:
				_box(Vector3(x, 1.6, -700), Vector3(0.25, 3.2, 0.25), post, true)
			_collider_box(Vector3(-342, 1.6, -700), Vector3(640, 3.2, 0.4))
			_collider_box(Vector3(342, 1.6, -700), Vector3(640, 3.2, 0.4))
			_label(" Welcome  ·  欢 迎 光 临 ", Vector3(0, 4.0, -699.2), 30,
				Color(1.0, 0.92, 0.7))
			continue
		_box(seg[0], seg[1], mesh_m)
		_collider_box(seg[0], Vector3(seg[1].x + 0.2, seg[1].y, seg[1].z + 0.2))
	# 立柱
	var xs := [-900.0, -560.0, -220.0, 220.0, 560.0, 900.0]
	for x in xs:
		for z in [-960.0, -830.0, -700.0]:
			_box(Vector3(x, 1.6, z), Vector3(0.25, 3.2, 0.25), post, true)
	# 大门岗亭
	_box(Vector3(-16, 1.3, -695), Vector3(6, 2.6, 5), _mat(Color(0.70, 0.72, 0.74), 0.6), true)
	_label("机 场 大 道", Vector3(0, 3.0, -703.5), 34, Color(0.9, 0.95, 1.0), PI)

# ---------------------------------------------------------------- 场景摆件
func _build_scenery() -> void:
	var pole := _mat(Color(0.85, 0.85, 0.86), 0.6, 0.4)
	var sock := _mat(Color(0.9, 0.4, 0.15), 0.8)
	# 风向袋
	_box(Vector3(-130, 3.0, -742), Vector3(0.18, 6.0, 0.18), pole, true)
	_box(Vector3(-130, 5.6, -741.0), Vector3(0.55, 0.5, 2.4), sock).rotation.y = 0.5
	# 地勤车辆（停机坪西端装饰）
	var truck := _mat(Color(0.85, 0.62, 0.15), 0.6, 0.2)
	var cart := _mat(Color(0.55, 0.58, 0.6), 0.7, 0.2)
	_box(Vector3(-520, 1.1, -764), Vector3(2.4, 1.8, 6.0), truck, true)      # 油罐车
	_cyl_deco(Vector3(-520, 1.3, -764), 1.0, 4.2, truck)
	_box(Vector3(-500, 0.8, -758), Vector3(1.6, 1.0, 2.6), cart, true)       # 行李车
	_box(Vector3(-496, 0.8, -758), Vector3(1.6, 1.0, 2.6), cart, true)
	# 登机梯车
	_box(Vector3(320, 1.0, -758), Vector3(2.2, 1.6, 5.0), cart, true)
	_box(Vector3(320, 2.6, -760.4), Vector3(2.0, 0.3, 4.0), cart).rotation.x = -0.3
	# 停机坪高杆灯
	for x in [-360.0, -180.0, 0.0, 180.0, 360.0]:
		_box(Vector3(x, 9.0, -744), Vector3(0.5, 18.0, 0.5), pole, true)
		var head := _emit(Color(1.0, 0.96, 0.85), 2.2)
		_box(Vector3(x, 18.2, -744), Vector3(3.2, 0.5, 1.0), head)
		var ol := OmniLight3D.new()
		ol.position = Vector3(x, 16.0, -746)
		ol.light_color = Color(1.0, 0.94, 0.85)
		ol.light_energy = 4.0
		ol.omni_range = 60.0
		add_child(ol)

func _cyl_deco(pos: Vector3, r: float, h: float, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r
	cm.bottom_radius = r
	cm.height = h
	cm.radial_segments = 12
	mi.mesh = cm
	mi.rotation.z = PI * 0.5
	mi.position = pos
	mi.material_override = mat
	add_child(mi)

# ---------------------------------------------------------------- 停放飞机
## 机位：停机坪 z≈-770，机头朝航站楼（+z）→ rotation.y = PI
const APRON_SPOTS := [
	["fighter_stealth", Vector3(90, 0.1, -772), PI],
	["fighter_navy", Vector3(180, 0.1, -770), PI],
	["fighter_light", Vector3(-90, 0.1, -770), PI],
	["airliner", Vector3(0, 0.1, -774), PI],
]

var apron_labels_done := false

func _spawn_aircraft() -> void:
	if main == null:
		return
	for s in APRON_SPOTS:
		var jet := CharacterBody3D.new()
		jet.set_script(Jet)
		jet.name = "Jet_" + str(s[0])
		add_child(jet)
		jet.setup(main, str(s[0]))
		jet.position = s[1]
		jet.rotation.y = s[2]
		jet.set("enter_range", 12.0 if str(s[0]) != "airliner" else 20.0)
		main.drivable_cars.append(jet)
		main._register_vehicle(jet, jet, float(jet.get("hp")))
		jets.append(jet)
		# 机位号牌只立一次：复位重建飞机时不再重复叠字
		if not apron_labels_done:
			_label(str(jet.get("vehicle_label")).split(" · ")[1],
				s[1] + Vector3(0, 0.06, 16.0), 26, Color(0.95, 0.95, 0.9))
	apron_labels_done = true

## 载具复位：四架飞机全部回机位、油箱与挂弹补满
## （坠毁的飞机在空中已经 queue_free / 注销，复位时按机位表重新造一台）
func reset_aircraft() -> void:
	for jet in jets:
		if jet != null and is_instance_valid(jet):
			if main != null and main.has_method("deregister_vehicle"):
				main.deregister_vehicle(jet)
			if main != null and main.has_method("free_vehicle_camera"):
				main.free_vehicle_camera(jet)
			jet.queue_free()
	jets.clear()
	_spawn_aircraft()
