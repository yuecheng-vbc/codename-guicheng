extends Node3D
## 地区指挥部主楼（RegionalHQBuilding）
## ---------------------------------------------------------------------------
## M09「指挥链断裂」的舞台本体：外城 (40,360) 街区里一栋两层、可以真的走进去的指挥楼。
## 与警局（PoliceStation）同一套做法：整块街区分给这栋楼，不与合批建筑抢位置。
##
## 楼层平面（局部坐标：X = 进深，西立面在 x=-12；Z = 面宽，南墙在 z=-12）：
##   一层 z ∈ [-9.4, 12]：主走廊 z ∈ [-2, 2] 贯通东西；
##        通讯室 (x -12..-4, z 2..12) / 作战大厅 (x -4..12, z 2..12)
##        军械库 (x -12..-4, z -9.4..-2) / 值班室 (x -4..12, z -9.4..-2)
##        楼梯厅 z ∈ [-11.8, -9.4]（南侧通长），楼梯沿 +X 方向爬升
##   二层 z ∈ [-9.4, 12]：档案室 / 指挥室（司令）/ 休息室 / 警卫室
##        楼梯井：二层楼板在楼梯段留通槽 x ∈ [-10, 1.4]，玩家从楼梯顶直接踏上二层
##
## 剧情内容（守卫 / 司令 / 提示）由 scripts/story/RegionalHQ.gd 负责，
## 本脚本只管"楼本身"：外壳、隔墙、楼梯、房间设施、防御工事、灯光。

const BulletBlock = preload("res://scripts/BulletBlock.gd")

# ---------------------------------------------------------------- 尺寸常量
const W := 24.0          # 进深（X）
const D := 24.0          # 面宽（Z）
const FH := 4.0          # 层高
const SLAB := 0.26       # 楼板厚
const F1 := 0.13         # 一层行走面（局部 Y）
const F2 := F1 + FH      # 二层行走面 = 4.13
const RF := F1 + FH * 2.0  # 屋面 = 8.13
const WT := 0.30         # 外墙厚
const IT := 0.24         # 内隔墙厚
const DOOR_H := 2.40     # 门洞净高

# 楼梯（南侧通长带）
const STAIR_Z := -10.6   # 楼梯中心 Z
const STAIR_W := 2.40    # 楼梯净宽
const STAIR_X0 := -10.0  # 梯脚（局部 X）
const STAIR_X1 := 1.4    # 梯顶（局部 X）

var main: Node
var solid: StaticBody3D
var bullet_blockers: StaticBody3D

var door_node: Node3D = null       # 入口防爆门（剧情切开指挥链后升起）
var stair_gate: Node3D = null      # 楼梯口路障（楼内清场后撤掉）
var door_open := false
var stair_locked := true

# ---------------------------------------------------------------- 材质
var m_concrete: StandardMaterial3D
var m_wall: StandardMaterial3D
var m_floor: StandardMaterial3D
var m_ceil: StandardMaterial3D
var m_metal: StandardMaterial3D
var m_dark: StandardMaterial3D
var m_sand: StandardMaterial3D
var m_olive: StandardMaterial3D
var m_wood: StandardMaterial3D
var m_glass: StandardMaterial3D
var m_screen: StandardMaterial3D
var m_red: StandardMaterial3D

func setup(m: Node) -> void:
	main = m
	solid = StaticBody3D.new()
	solid.name = "HQSolid"
	add_child(solid)
	bullet_blockers = BulletBlock.make_host(self, "HQBulletBlockers")
	_make_materials()
	_shell()
	_interior()
	_stairs()
	_facilities()
	_fortifications()
	_lights()

# ---------------------------------------------------------------- 基础工具
func _mat(c: Color, rough := 0.85, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

func _glow(c: Color, energy := 1.2) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.emission_enabled = true
	m.emission = c
	m.emission_energy_multiplier = energy
	m.roughness = 0.4
	return m

func _make_materials() -> void:
	m_concrete = _mat(Color(0.52, 0.53, 0.55), 0.88)
	# 室内隔墙比外墙沉一档：屋里有顶灯，外墙不亮，墙面太白会被打爆
	m_wall = _mat(Color(0.38, 0.39, 0.41), 0.9)
	m_floor = _mat(Color(0.30, 0.31, 0.33), 0.75, 0.05)
	m_ceil = _mat(Color(0.40, 0.41, 0.43), 0.9)
	m_metal = _mat(Color(0.30, 0.32, 0.35), 0.5, 0.55)
	m_dark = _mat(Color(0.13, 0.14, 0.16), 0.7, 0.25)
	m_sand = _mat(Color(0.52, 0.45, 0.32), 0.95)
	m_olive = _mat(Color(0.25, 0.28, 0.21), 0.82)
	m_wood = _mat(Color(0.34, 0.26, 0.18), 0.9)
	m_glass = StandardMaterial3D.new()
	m_glass.albedo_color = Color(0.20, 0.28, 0.34, 0.55)
	m_glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m_glass.roughness = 0.12
	m_glass.metallic = 0.5
	m_screen = _glow(Color(0.25, 0.62, 0.85), 1.4)
	m_red = _glow(Color(0.85, 0.20, 0.16), 1.2)

## 盒子：可选碰撞（碰撞统一挂到 solid 上，坐标与本体一致）
func _box(pos: Vector3, size: Vector3, mat: Material, collide := false) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = mat
	add_child(mi)
	if collide:
		var cs := CollisionShape3D.new()
		var sh := BoxShape3D.new()
		sh.size = size
		cs.shape = sh
		cs.position = pos
		solid.add_child(cs)
	return mi

func _label(text: String, pos: Vector3, size: int, color: Color, yaw := 0.0) -> Label3D:
	var l := Label3D.new()
	l.text = text
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["Microsoft YaHei", "SimHei", "Noto Sans CJK SC", "sans-serif"])
	l.font = f
	l.font_size = size
	l.pixel_size = 0.0062
	l.modulate = color
	l.outline_size = 4
	l.outline_modulate = Color(0, 0, 0, 0.8)
	l.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	l.shaded = false
	l.position = pos
	l.rotation.y = yaw
	add_child(l)
	return l

## 沿 X 方向的墙，可开若干门洞（门洞 = [起点, 终点]，默认净高 DOOR_H）
func _wall_x(z: float, x0: float, x1: float, y0: float, y1: float, thick: float,
		openings: Array, mat: Material) -> void:
	var ops := openings.duplicate()
	ops.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
	var cur := x0
	for o in ops:
		var os := float(o[0])
		var oe := float(o[1])
		if os > cur:
			_seg_x(cur, os, z, y0, y1, thick, mat)
		# 门洞上方的过梁
		if oe > cur:
			_seg_x(os, oe, z, y0 + DOOR_H, y1, thick, mat)
		cur = maxf(cur, oe)
	if cur < x1:
		_seg_x(cur, x1, z, y0, y1, thick, mat)

func _seg_x(x0: float, x1: float, z: float, y0: float, y1: float, thick: float, mat: Material) -> void:
	var w := x1 - x0
	if w <= 0.04 or y1 - y0 <= 0.04:
		return
	_box(Vector3((x0 + x1) * 0.5, (y0 + y1) * 0.5, z), Vector3(w, y1 - y0, thick), mat, true)

## 沿 Z 方向的墙，可开门洞
func _wall_z(x: float, z0: float, z1: float, y0: float, y1: float, thick: float,
		openings: Array, mat: Material) -> void:
	var ops := openings.duplicate()
	ops.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
	var cur := z0
	for o in ops:
		var os := float(o[0])
		var oe := float(o[1])
		if os > cur:
			_seg_z(cur, os, x, y0, y1, thick, mat)
		if oe > cur:
			_seg_z(os, oe, x, y0 + DOOR_H, y1, thick, mat)
		cur = maxf(cur, oe)
	if cur < z1:
		_seg_z(cur, z1, x, y0, y1, thick, mat)

func _seg_z(z0: float, z1: float, x: float, y0: float, y1: float, thick: float, mat: Material) -> void:
	var w := z1 - z0
	if w <= 0.04 or y1 - y0 <= 0.04:
		return
	_box(Vector3(x, (y0 + y1) * 0.5, (z0 + z1) * 0.5), Vector3(thick, y1 - y0, w), mat, true)

## 门框（门套 + 门楣），纯装饰 + 一点碰撞
func _door_frame(x: float, z: float, w: float, axis := "x") -> void:
	var fr := _mat(Color(0.22, 0.24, 0.27), 0.6, 0.5)
	if axis == "x":
		_box(Vector3(x, DOOR_H + 0.14, z), Vector3(0.26, 0.28, w + 0.5), fr, false)
		for sz in [-1.0, 1.0]:
			_box(Vector3(x, DOOR_H * 0.5, z + sz * (w * 0.5 + 0.13)),
				Vector3(0.26, DOOR_H, 0.26), fr, false)
	else:
		_box(Vector3(x, DOOR_H + 0.14, z), Vector3(w + 0.5, 0.28, 0.26), fr, false)
		for sx in [-1.0, 1.0]:
			_box(Vector3(x + sx * (w * 0.5 + 0.13), DOOR_H * 0.5, z),
				Vector3(0.26, DOOR_H, 0.26), fr, false)

# ---------------------------------------------------------------- 外壳
func _shell() -> void:
	# 一层地坪（顶面 F1）
	_box(Vector3(0, 0.0, 0), Vector3(W + WT, SLAB, D + WT), m_floor, true)

	# 外墙：西立面（临街）留门洞；其余整面实墙（不给狙击角度）
	# 西墙 z ∈ [-12, 12]，门洞 z ∈ [-1.7, 1.7]
	_wall_z(-W * 0.5, -D * 0.5, D * 0.5, 0.0, FH, WT, [[-1.7, 1.7]], m_concrete)
	_wall_z(W * 0.5, -D * 0.5, D * 0.5, 0.0, FH, WT, [], m_concrete)
	_wall_x(-D * 0.5, -W * 0.5, W * 0.5, 0.0, FH, WT, [], m_concrete)
	# 北墙开两扇高窗（只在这一面，保证临街面无窗口）
	_wall_x(D * 0.5, -W * 0.5, W * 0.5, 0.0, FH, WT, [[-9.0, -6.6], [3.0, 5.4]], m_concrete)
	# 二层外墙
	_wall_z(-W * 0.5, -D * 0.5, D * 0.5, FH, FH * 2.0, WT, [], m_concrete)
	_wall_z(W * 0.5, -D * 0.5, D * 0.5, FH, FH * 2.0, WT, [], m_concrete)
	_wall_x(-D * 0.5, -W * 0.5, W * 0.5, FH, FH * 2.0, WT, [], m_concrete)
	_wall_x(D * 0.5, -W * 0.5, W * 0.5, FH, FH * 2.0, WT, [[-9.0, -6.6], [3.0, 5.4]], m_concrete)

	# 二层楼板：主区 z ∈ [-9.4, 12] 全铺；南侧楼梯带只铺 x ∈ [1.4, 12]（其余是楼梯井）
	_box(Vector3(0, F2 - SLAB * 0.5, 1.3), Vector3(W, SLAB, 21.4), m_ceil, true)
	_box(Vector3(6.7, F2 - SLAB * 0.5, -10.6), Vector3(10.6, SLAB, 2.4), m_ceil, true)

	# 屋面 + 女儿墙
	_box(Vector3(0, RF - SLAB * 0.5, 0), Vector3(W + WT, SLAB, D + WT), m_ceil, true)
	for sx in [-1.0, 1.0]:
		_box(Vector3(sx * (W * 0.5 - 0.15), RF + 0.45, 0), Vector3(0.3, 0.9, D), m_concrete, true)
	for sz in [-1.0, 1.0]:
		_box(Vector3(0, RF + 0.45, sz * (D * 0.5 - 0.15)), Vector3(W, 0.9, 0.3), m_concrete, true)

	# 窗（北墙）：玻璃必须有碰撞，否则子弹能从窗洞穿楼
	for fy in [0.0, FH]:
		for wx in [-7.8, 4.2]:
			_box(Vector3(wx, fy + 1.75, D * 0.5 - 0.08), Vector3(2.4, 1.5, 0.10), m_glass, true)
			_box(Vector3(wx, fy + 1.75, D * 0.5 - 0.16), Vector3(2.5, 0.09, 0.14), m_metal, false)

	# 立面：勒脚 / 腰线 / 壁柱 / 入口雨棚 / 台阶
	_box(Vector3(-W * 0.5 - 0.02, 0.30, 0), Vector3(0.24, 0.60, D + 0.4), m_dark, false)
	_box(Vector3(-W * 0.5 - 0.04, FH - 0.18, 0), Vector3(0.28, 0.36, D + 0.4), m_dark, false)
	for sz in [-1.0, 1.0]:
		_box(Vector3(-W * 0.5 - 0.04, FH * 1.5, sz * 8.0), Vector3(0.22, RF, 0.9), m_dark, false)
	# 入口雨棚 + 柱
	_box(Vector3(-W * 0.5 - 1.6, 2.95, 0), Vector3(3.4, 0.20, 5.4), m_metal, false)
	for sz2 in [-1.0, 1.0]:
		_box(Vector3(-W * 0.5 - 2.9, 1.45, sz2 * 2.3), Vector3(0.24, 2.9, 0.24), m_metal, true)
	# 门前台阶（街沿 y=0 → 室内 y=0.13）
	_box(Vector3(-W * 0.5 - 0.55, 0.065, 0), Vector3(1.1, 0.13, 4.6), m_concrete, true)
	_door_frame(-W * 0.5 + 0.02, 0.0, 3.4, "z")

	# 入口防爆门：卷帘门，切断指挥链后升起
	# 必须是 CollisionObject3D：CollisionShape3D 挂在普通 Node3D 下不产生碰撞，
	# 门就等于没有（玩家会直接穿门进去）。
	door_node = StaticBody3D.new()
	door_node.name = "HQBlastDoor"
	add_child(door_node)
	for i in 5:
		var y := 0.28 + float(i) * 0.50
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.22, 0.46, 3.30)
		mi.mesh = bm
		mi.material_override = m_metal
		mi.position = Vector3(-W * 0.5 + 0.06, y, 0.0)
		door_node.add_child(mi)
	var dcs := CollisionShape3D.new()
	var dsh := BoxShape3D.new()
	dsh.size = Vector3(0.30, 2.60, 3.30)
	dcs.shape = dsh
	dcs.position = Vector3(-W * 0.5 + 0.06, 1.30, 0.0)
	door_node.add_child(dcs)
	# 门上的红色警示灯
	var dl := OmniLight3D.new()
	dl.position = Vector3(-W * 0.5 - 0.45, 2.55, 0.0)
	dl.light_color = Color(1.0, 0.22, 0.18)
	dl.light_energy = 1.1
	dl.omni_range = 6.0
	add_child(dl)

	# 楼顶设备（空调机组 + 通风管），让远看有体量
	for i in 3:
		var ax := -6.0 + float(i) * 6.0
		_box(Vector3(ax, RF + 0.45, 5.0), Vector3(2.2, 0.9, 1.6), m_metal, false)
		_box(Vector3(ax, RF + 0.95, 5.0), Vector3(2.4, 0.14, 1.8), m_dark, false)
	_box(Vector3(7.0, RF + 0.7, -3.0), Vector3(1.1, 1.4, 1.1), m_dark, false)

# ---------------------------------------------------------------- 内部隔墙
func _interior() -> void:
	# ---- 一层 ----
	# 走廊北墙 z=+2：通讯室门 (-9.6,-7.6)，作战大厅门 (-3.6,-1.6)
	_wall_x(2.0, -W * 0.5, W * 0.5, 0.0, FH, IT, [[-9.6, -7.6], [-3.6, -1.6]], m_wall)
	# 走廊南墙 z=-2：军械库门 (-9.6,-7.6)，值班室门 (1.2,3.2)
	_wall_x(-2.0, -W * 0.5, W * 0.5, 0.0, FH, IT, [[-9.6, -7.6], [1.2, 3.2]], m_wall)
	# 南北房间之间的纵墙 x=-4
	_wall_z(-4.0, 2.0, D * 0.5, 0.0, FH, IT, [], m_wall)
	_wall_z(-4.0, -9.4, -2.0, 0.0, FH, IT, [], m_wall)
	# 楼梯厅与南侧房间之间的墙 z=-9.4，只在西端留一个门（正对梯脚）
	_wall_x(-9.4, -W * 0.5, W * 0.5, 0.0, FH, IT, [[-11.7, -10.1]], m_wall)
	_door_frame(-4.0, 2.0, 2.0, "x")
	_door_frame(-4.0, -2.0, 2.0, "x")
	_door_frame(-9.4, -10.9, 1.6, "x")

	# ---- 二层 ----
	# 走廊北墙 z=2：指挥室门（x 5.4~7.4）
	_wall_x(2.0, -W * 0.5, W * 0.5, FH, FH * 2.0, IT, [[5.4, 7.4]], m_wall)
	# 走廊南墙 z=-2：两个门洞
	#   [-8.4,-6.4] 通休息室；[-3.4,-1.4] 通警卫室（楼梯上来后必须能从警卫室进走廊，
	#   否则玩家上到二楼就被困在警卫室里，永远摸不到指挥室）
	_wall_x(-2.0, -W * 0.5, W * 0.5, FH, FH * 2.0, IT, [[-8.4, -6.4], [-3.4, -1.4]], m_wall)
	_wall_z(-4.0, 2.0, D * 0.5, FH, FH * 2.0, IT, [], m_wall)
	_wall_z(-4.0, -9.4, -2.0, FH, FH * 2.0, IT, [], m_wall)
	_door_frame(6.4, 2.0, 2.0, "x")
	_door_frame(-7.4, -2.0, 2.0, "x")
	_door_frame(-2.4, -2.0, 2.0, "x")

	# 二层走廊护栏（楼梯井边）
	_box(Vector3(-4.3, F2 + 0.5, -9.55), Vector3(11.4, 1.0, 0.12), m_metal, true)
	_box(Vector3(-10.15, F2 + 0.5, -10.6), Vector3(0.12, 1.0, 2.4), m_metal, true)

	# 楼梯口路障：楼内守军没清干净时堵死上二楼的通道
	# 必须是 CollisionObject3D —— CollisionShape3D 挂在普通 Node3D 下不产生碰撞，
	# 那样这排沙袋只是"看得见却穿得过"的布景（和防爆门踩过同一个坑）。
	stair_gate = StaticBody3D.new()
	stair_gate.name = "HQStairGate"
	add_child(stair_gate)
	for i in 3:
		var g := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.34, 0.30, 2.30)
		g.mesh = bm
		g.material_override = m_sand
		g.position = Vector3(-10.5, F1 + 0.35 + float(i) * 0.62, -10.6)
		stair_gate.add_child(g)
	var gcs := CollisionShape3D.new()
	var gsh := BoxShape3D.new()
	# 只挡住"上梯段"这一步，门口留出落脚的地方（否则玩家一进门就被卡在路障里）
	gsh.size = Vector3(0.42, 2.0, 2.36)
	gcs.shape = gsh
	gcs.position = Vector3(-10.5, F1 + 1.0, -10.6)
	stair_gate.add_child(gcs)
	_label("↑ 二层 · 指挥室", Vector3(-10.55, F1 + 2.25, -10.6), 30, Color(1.0, 0.86, 0.45), -PI * 0.5)

# ---------------------------------------------------------------- 楼梯
func _stairs() -> void:
	var run := STAIR_X1 - STAIR_X0
	var rise := F2 - F1
	var ang := atan2(rise, run)
	var ramp_len := sqrt(run * run + rise * rise)
	var steps := 22
	for i in steps:
		var h := rise * float(i + 1) / float(steps)
		var x := STAIR_X0 + run * (float(i) + 0.5) / float(steps)
		# 踏步只做外观：碰撞交给整块斜面，否则玩家一级级被顶回去
		_box(Vector3(x, h * 0.5, STAIR_Z), Vector3(run / float(steps) * 1.05, h, STAIR_W), m_concrete, false)
		BulletBlock.add(bullet_blockers, Vector3(x, h * 0.5, STAIR_Z),
			Vector3(run / float(steps) * 1.05, h, STAIR_W))
	# 整块斜面碰撞体（沿斜面平滑走上去）
	var body := StaticBody3D.new()
	body.position = Vector3((STAIR_X0 + STAIR_X1) * 0.5 + sin(ang) * 0.18,
		(F1 + F2) * 0.5 - cos(ang) * 0.18, STAIR_Z)
	body.rotation.z = ang
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(ramp_len, 0.36, STAIR_W)
	cs.shape = sh
	body.add_child(cs)
	add_child(body)
	# 扶手 + 挡墙（楼梯只有 2.4m 宽，斜着走会从侧面掉下去）
	for sz in [-1.0, 1.0]:
		var z: float = STAIR_Z + sz * (STAIR_W * 0.5 - 0.05)
		var bar := _box(Vector3((STAIR_X0 + STAIR_X1) * 0.5, (F1 + F2) * 0.5 + 0.92, z),
			Vector3(ramp_len, 0.08, 0.08), m_metal, false)
		bar.rotation.z = ang
		var wall := StaticBody3D.new()
		wall.position = Vector3((STAIR_X0 + STAIR_X1) * 0.5 + sin(ang) * 0.34,
			(F1 + F2) * 0.5 + 0.36 - cos(ang) * 0.34, z)
		wall.rotation.z = ang
		var wcs := CollisionShape3D.new()
		var wsh := BoxShape3D.new()
		wsh.size = Vector3(ramp_len, 1.20, 0.10)
		wcs.shape = wsh
		wall.add_child(wcs)
		add_child(wall)
	# 梯顶平台（接二层楼板）
	_box(Vector3(STAIR_X1 + 0.5, F2 - 0.18, STAIR_Z), Vector3(1.2, 0.36, STAIR_W), m_concrete, true)
	# 地面引导箭头（指向二楼）
	for k in 3:
		_box(Vector3(-8.0 + float(k) * 0.5, F1 + 0.02, STAIR_Z - 0.9),
			Vector3(0.32, 0.02, 0.14), _glow(Color(0.95, 0.78, 0.3), 0.8), false)

# ---------------------------------------------------------------- 房间设施
func _facilities() -> void:
	# ---- 一层 · 通讯室（西北）：电台机柜 + 值班桌 ----
	for i in 4:
		_box(Vector3(-11.0 + float(i) * 1.5, F1 + 0.95, 11.2), Vector3(1.2, 1.9, 0.8), m_dark, true)
		_box(Vector3(-11.0 + float(i) * 1.5, F1 + 1.35, 10.78), Vector3(0.9, 0.5, 0.06), m_screen, false)
	_box(Vector3(-6.0, F1 + 0.38, 9.0), Vector3(2.6, 0.76, 1.0), m_wood, true)
	_box(Vector3(-6.0, F1 + 0.78, 9.0), Vector3(2.7, 0.06, 1.1), m_metal, false)
	_box(Vector3(-6.0, F1 + 0.95, 9.2), Vector3(0.7, 0.34, 0.08), m_screen, false)
	# ---- 一层 · 作战大厅（东北）：沙盘 + 会议桌 + 挂图 ----
	_box(Vector3(2.0, F1 + 0.45, 8.0), Vector3(4.4, 0.9, 2.6), m_wood, true)
	_box(Vector3(2.0, F1 + 0.93, 8.0), Vector3(4.2, 0.06, 2.4), m_dark, false)
	_box(Vector3(2.0, F1 + 1.05, 8.0), Vector3(3.2, 0.16, 1.4), m_dark, false)
	_box(Vector3(8.6, F1 + 1.6, 11.6), Vector3(3.6, 2.4, 0.12), m_dark, false)
	_box(Vector3(8.6, F1 + 1.6, 11.52), Vector3(3.2, 2.0, 0.04), m_screen, false)
	# ---- 一层 · 军械库（西南）：武器架 + 弹药箱 ----
	# 武器架必须放在 x ≥ -9.5 一段：梯脚门在 x ∈ [-11.7, -10.1]，
	# 原来第一排架子（x=-11.0，跨 -11.9~-10.1）正堵在门口，
	# 加上 z=-8.6 那排沙袋，整条"值班室 → 楼梯厅"的路被彻底封死。
	for i in 3:
		_box(Vector3(-8.4 + float(i) * 2.2, F1 + 0.95, -8.9), Vector3(1.8, 1.9, 0.7), m_dark, true)
		for r in 3:
			_box(Vector3(-8.4 + float(i) * 2.2, F1 + 0.45 + float(r) * 0.6, -8.5),
				Vector3(1.5, 0.12, 0.14), m_metal, false)
	# ---- 一层 · 值班室（东南）：办公桌 + 铺 + 文件柜 ----
	_box(Vector3(-1.0, F1 + 0.38, -5.0), Vector3(2.4, 0.76, 1.1), m_wood, true)
	_box(Vector3(-1.0, F1 + 0.78, -5.0), Vector3(2.5, 0.06, 1.2), m_metal, false)
	_box(Vector3(4.0, F1 + 0.95, -8.6), Vector3(1.4, 1.9, 0.8), m_dark, true)
	_box(Vector3(9.0, F1 + 0.30, -5.5), Vector3(2.2, 0.6, 3.4), m_olive, true)
	_box(Vector3(9.0, F1 + 0.68, -5.5), Vector3(2.0, 0.22, 3.0), m_olive, false)
	# ---- 一层 · 门厅：接待台 + 公告板 ----
	_box(Vector3(-9.4, F1 + 0.55, -2.6), Vector3(1.2, 1.1, 3.4), m_wood, true)
	_box(Vector3(-9.4, F1 + 1.12, -2.6), Vector3(1.3, 0.06, 3.5), m_metal, false)
	_box(Vector3(-11.7, F1 + 1.7, 4.0), Vector3(0.10, 1.4, 2.6), m_dark, false)
	# ---- 一层 · 走廊：文件柜 + 灭火器 ----
	for i in 3:
		_box(Vector3(-2.0 + float(i) * 3.0, F1 + 0.85, 1.55), Vector3(1.2, 1.7, 0.55), m_dark, true)
	_box(Vector3(4.0, F1 + 0.55, -1.55), Vector3(0.35, 1.1, 0.35), m_red, true)

	# ---- 二层 · 档案室（西北）：档案架 ----
	for i in 4:
		_box(Vector3(-11.0 + float(i) * 1.6, F1 + 0.95 + FH, 11.0), Vector3(1.3, 1.9, 0.9), m_dark, true)
	# ---- 二层 · 指挥室（东北）：作战地图桌 + 屏墙 + 座椅 ----
	_box(Vector3(4.0, F2 + 0.42, 5.0), Vector3(5.0, 0.84, 2.6), m_wood, true)
	_box(Vector3(4.0, F2 + 0.86, 5.0), Vector3(4.8, 0.06, 2.4), m_dark, false)
	_box(Vector3(4.0, F2 + 0.98, 5.0), Vector3(3.4, 0.18, 1.6), m_screen, false)
	for i in 3:
		_box(Vector3(1.6 + float(i) * 2.4, F2 + 1.9, 11.7), Vector3(2.2, 1.7, 0.10), m_dark, false)
		_box(Vector3(1.6 + float(i) * 2.4, F2 + 1.9, 11.62), Vector3(1.9, 1.4, 0.04), m_screen, false)
	_label("地区指挥部 · 作战室", Vector3(4.0, F2 + 2.6, 11.5), 34, Color(1.0, 0.45, 0.35), PI)
	for i in 3:
		_box(Vector3(2.6 + float(i) * 1.4, F2 + 0.25, 3.6), Vector3(0.6, 0.5, 0.6), m_dark, true)
	# ---- 二层 · 休息室（西南）：铺 + 桌 ----
	_box(Vector3(-9.5, F2 + 0.28, -4.0), Vector3(2.2, 0.56, 3.6), m_olive, true)
	_box(Vector3(-9.5, F2 + 0.62, -4.0), Vector3(2.0, 0.18, 3.2), m_olive, false)
	_box(Vector3(-6.2, F2 + 0.38, -7.6), Vector3(1.6, 0.76, 1.0), m_wood, true)
	# ---- 二层 · 警卫室（东南）：值班桌 + 武器架 ----
	_box(Vector3(2.0, F2 + 0.38, -4.0), Vector3(2.4, 0.76, 1.1), m_wood, true)
	for i in 2:
		_box(Vector3(8.0 + float(i) * 1.6, F2 + 0.95, -8.4), Vector3(1.2, 1.9, 0.7), m_dark, true)

# ---------------------------------------------------------------- 防御工事
## 沙袋 / 混凝土路障 / 弹药箱：都在楼内，兼作掩体
func _sandbags(pos: Vector3, length: float, yaw := 0.0, height := 1.0) -> void:
	var n := int(length / 0.62)
	for r in 2:
		for i in n:
			var off := (float(i) - float(n - 1) * 0.5) * 0.62
			var p := pos + Vector3(off, 0.22 + float(r) * 0.42, 0.0)
			if absf(yaw) > 0.1:
				p = pos + Vector3(cos(yaw) * off, 0.22 + float(r) * 0.42, -sin(yaw) * off)
			_box(p, Vector3(0.60, 0.40, 0.86), m_sand, false)
	var cpos := pos + Vector3(0.0, height * 0.5, 0.0)
	var csize := Vector3(length, height, 0.80)
	if absf(yaw) > 0.1:
		csize = Vector3(0.80, height, length)
	_box(cpos, csize, m_sand, true)

func _barrier(pos: Vector3, yaw := 0.0, length := 2.4) -> void:
	var body := _mat(Color(0.46, 0.47, 0.49), 0.9)
	var size := Vector3(length, 1.05, 0.62)
	if absf(yaw) > 0.1:
		size = Vector3(0.62, 1.05, length)
	_box(pos + Vector3(0.0, 0.52, 0.0), size, body, true)
	_box(pos + Vector3(0.0, 1.06, 0.0), Vector3(size.x * 1.02, 0.08, size.z * 1.02), m_dark, false)

func _crates(pos: Vector3, n := 2) -> void:
	for i in n:
		var y := pos.y + 0.28 + float(i) * 0.56
		_box(pos + Vector3(float(i % 2) * 0.62, y - pos.y, float(i / 2) * 0.2),
			Vector3(1.1, 0.54, 0.8), m_olive, true)
		_box(pos + Vector3(float(i % 2) * 0.62, y - pos.y + 0.28, float(i / 2) * 0.2),
			Vector3(1.14, 0.05, 0.84), m_dark, false)

func _fortifications() -> void:
	# ---- 一层 · 门厅：门内侧的沙袋机枪位（左右各一段，中间留通行口）----
	_sandbags(Vector3(-10.6, F1, -2.5), 2.4, 0.0, 1.0)
	_sandbags(Vector3(-10.6, F1, 2.5), 2.4, 0.0, 1.0)
	_barrier(Vector3(-8.4, F1, 1.4), 0.0, 2.2)
	# ---- 一层 · 走廊：路障 + 弹药箱，留出绕行缺口 ----
	_barrier(Vector3(-3.0, F1, -1.2), 0.0, 2.6)
	_barrier(Vector3(1.0, F1, 1.2), 0.0, 2.2)
	_crates(Vector3(5.6, F1, -1.3), 3)
	_sandbags(Vector3(8.6, F1, 1.3), 2.6, 0.0, 1.0)
	# ---- 一层 · 通讯室：机柜前的沙袋掩体 ----
	_sandbags(Vector3(-6.4, F1, 5.6), 3.0, 0.0, 1.0)
	_barrier(Vector3(-9.0, F1, 8.2), PI * 0.5, 2.4)
	# ---- 一层 · 作战大厅：沙盘四周的沙袋工事 ----
	_sandbags(Vector3(2.0, F1, 5.6), 4.6, 0.0, 1.0)
	_sandbags(Vector3(-1.2, F1, 8.0), 3.0, PI * 0.5, 1.0)
	_barrier(Vector3(6.6, F1, 8.4), 0.0, 2.4)
	# ---- 一层 · 军械库 / 值班室 ----
	# 沙袋挪到东侧：原来在 x=-8.6 / z=-8.6 那一排正好横在楼梯厅门口的通道上
	_sandbags(Vector3(-6.6, F1, -8.6), 2.6, 0.0, 1.0)
	_barrier(Vector3(2.6, F1, -4.2), 0.0, 2.2)
	_crates(Vector3(6.4, F1, -7.0), 2)
	# ---- 一层 · 军械库 → 楼梯厅：门口留出 1.6m 的清晰通道 ----
	# 掩体沙袋放在房间东侧（x > -7.6），别压到"军械库门口 → 梯脚门"的通道
	_sandbags(Vector3(-6.6, F1, -7.2), 2.0, 0.0, 1.0)
	# 指引：从走廊方向就能看到"二层"的标识，不至于在楼里找不到楼梯
	_label("↑ 二层 · 指挥室", Vector3(-8.6, F1 + 2.25, -5.9), 34, Color(1.0, 0.86, 0.45), 0.0)
	# 地面导光条：从军械库门口一路指向楼梯厅
	_box(Vector3(-8.6, F1 + 0.02, -6.8), Vector3(0.40, 0.03, 3.6),
		_glow(Color(1.0, 0.80, 0.38), 1.1), false)
	# 梯脚门楣上的指示牌（站在军械库里就能看到）
	_label("↑ 二层 · 指挥室", Vector3(-10.9, F1 + 2.18, -9.42), 30, Color(1.0, 0.88, 0.5), 0.0)

	# ---- 二层 · 指挥室：地图桌四周的环形工事 + 门口路障 ----
	_sandbags(Vector3(3.0, F2, 2.9), 4.0, 0.0, 1.05)
	_sandbags(Vector3(0.9, F2, 5.0), 3.4, PI * 0.5, 1.05)
	_sandbags(Vector3(8.4, F2, 5.0), 3.4, PI * 0.5, 1.05)
	_barrier(Vector3(2.0, F2, 7.4), 0.0, 3.2)
	_barrier(Vector3(10.6, F2, 3.6), PI * 0.5, 2.2)
	_crates(Vector3(-1.6, F2, 8.6), 2)
	# ---- 二层 · 警卫室 / 走廊 / 休息室 ----
	_sandbags(Vector3(3.4, F2, -3.2), 2.8, 0.0, 1.0)
	_barrier(Vector3(-2.0, F2, 1.2), 0.0, 2.4)
	_barrier(Vector3(6.4, F2, -1.2), 0.0, 2.4)
	_sandbags(Vector3(-9.6, F2, -6.4), 2.4, 0.0, 1.0)

# ---------------------------------------------------------------- 灯光
func _lights() -> void:
	# 一层：走廊灯 + 各房间顶灯
	for z in [0.0]:
		for x in [-8.0, -2.0, 4.0, 9.0]:
			_ceiling_light(Vector3(x, F1 + FH - 0.35, z), Color(1.0, 0.95, 0.88), 1.45, 10.0)
	_ceiling_light(Vector3(-8.0, F1 + FH - 0.35, 7.0), Color(0.90, 0.95, 1.0), 1.55, 11.0)
	_ceiling_light(Vector3(4.0, F1 + FH - 0.35, 7.0), Color(0.95, 0.92, 0.85), 1.6, 12.0)
	_ceiling_light(Vector3(-8.0, F1 + FH - 0.35, -5.5), Color(1.0, 0.90, 0.76), 1.35, 10.0)
	_ceiling_light(Vector3(4.0, F1 + FH - 0.35, -5.5), Color(1.0, 0.90, 0.76), 1.35, 11.0)
	_ceiling_light(Vector3(-5.0, F1 + FH - 0.35, -10.6), Color(0.85, 0.90, 1.0), 1.15, 8.5)
	# 二层：指挥室冷白光（比其他房间亮，司令所在）
	_ceiling_light(Vector3(4.0, F2 + FH - 0.35, 5.0), Color(0.92, 0.96, 1.0), 1.9, 13.0)
	_ceiling_light(Vector3(4.0, F2 + FH - 0.35, 9.6), Color(0.92, 0.96, 1.0), 1.45, 10.5)
	_ceiling_light(Vector3(-8.0, F2 + FH - 0.35, 7.0), Color(1.0, 0.92, 0.80), 1.25, 10.0)
	_ceiling_light(Vector3(4.0, F2 + FH - 0.35, -5.5), Color(1.0, 0.92, 0.80), 1.35, 11.0)
	_ceiling_light(Vector3(-8.0, F2 + FH - 0.35, -5.5), Color(1.0, 0.92, 0.80), 1.25, 9.5)
	_ceiling_light(Vector3(-5.0, F2 + FH - 0.35, -10.6), Color(0.85, 0.90, 1.0), 1.15, 8.5)
	# 楼梯厅沿梯段的三盏壁灯：玩家要在这里从一层爬到二层，不能是黑的
	for lamp in [[-8.2, 1.5], [-4.4, 2.6], [-0.6, 3.7]]:
		_wall_lamp(Vector3(float(lamp[0]), float(lamp[1]), -11.62), Color(1.0, 0.94, 0.82))
	# 应急灯（红色）：指挥室门口 + 走廊 + 梯脚
	for p in [Vector3(6.4, F2 + FH - 0.4, 2.6), Vector3(-1.0, F1 + FH - 0.4, 1.2)]:
		var el := OmniLight3D.new()
		el.position = p
		el.light_color = Color(1.0, 0.24, 0.20)
		el.light_energy = 1.3
		el.omni_range = 7.0
		add_child(el)

func _ceiling_light(pos: Vector3, col: Color, energy: float, rng: float) -> void:
	_box(pos + Vector3(0.0, 0.06, 0.0), Vector3(1.8, 0.08, 0.24), _glow(col, 1.6), false)
	var l := OmniLight3D.new()
	l.position = pos
	l.light_color = col
	l.light_energy = energy
	l.omni_range = rng
	add_child(l)

## 壁灯：贴墙的小方灯（楼梯厅 / 走廊用）
func _wall_lamp(pos: Vector3, col: Color) -> void:
	_box(pos, Vector3(0.42, 0.16, 0.14), _glow(col, 1.5), false)
	var l := OmniLight3D.new()
	l.position = pos + Vector3(0.0, 0.0, 0.35)
	l.light_color = col
	l.light_energy = 1.5
	l.omni_range = 7.0
	add_child(l)

# ---------------------------------------------------------------- 剧情接口
## 入口防爆门升起（切断指挥链后调用）
func open_door() -> void:
	if door_open or door_node == null or not is_instance_valid(door_node):
		return
	door_open = true
	var tw := create_tween()
	tw.tween_property(door_node, "position:y", 2.75, 1.3).set_trans(Tween.TRANS_CUBIC)
	tw.tween_callback(func():
		if is_instance_valid(door_node):
			door_node.visible = false)

## 撤掉楼梯口路障（楼内清场后调用）
func unlock_stairs() -> void:
	if not stair_locked:
		return
	stair_locked = false
	if stair_gate != null and is_instance_valid(stair_gate):
		var g := stair_gate
		stair_gate = null
		var tw := create_tween()
		tw.tween_property(g, "position:y", -2.2, 0.8).set_trans(Tween.TRANS_BACK)
		tw.tween_callback(func():
			if is_instance_valid(g):
				g.queue_free())

## 守军活动范围（世界 XZ）：门内侧留 1m 余量，防止被挤到门外
func garrison_bounds() -> Rect2:
	var c := to_global(Vector3.ZERO)
	return Rect2(c.x - 11.0, c.z - 11.0, 22.0, 22.0)

## 局部坐标 → 世界坐标
func world(local: Vector3) -> Vector3:
	return to_global(local)

## 入口（世界坐标）
func entrance_pos() -> Vector3:
	return to_global(Vector3(-W * 0.5 - 1.4, F1, 0.0))

## 楼内中心（一层，世界坐标）
func interior_pos() -> Vector3:
	return to_global(Vector3(-4.0, F1, 0.0))

## 楼梯口（一层，世界坐标）
func stair_pos() -> Vector3:
	return to_global(Vector3(STAIR_X0 - 0.6, F1, STAIR_Z))

## 二层楼梯顶（世界坐标）
func stair_top_pos() -> Vector3:
	return to_global(Vector3(STAIR_X1 + 0.8, F2, STAIR_Z))

## 指挥室（世界坐标）
func command_pos() -> Vector3:
	return to_global(Vector3(4.0, F2, 5.0))

## 司令站位（世界坐标）
func commander_pos() -> Vector3:
	return to_global(Vector3(4.4, F2, 7.0))

## 一层守卫岗位（世界坐标 + 阵营）
func floor1_posts() -> Array:
	return [
		{"pos": to_global(Vector3(-10.0, F1, -1.2)), "faction": "military"},
		{"pos": to_global(Vector3(-10.0, F1, 1.2)), "faction": "police"},
		{"pos": to_global(Vector3(-6.0, F1, 0.8)), "faction": "military"},
		{"pos": to_global(Vector3(3.0, F1, -0.8)), "faction": "police"},
		{"pos": to_global(Vector3(-7.0, F1, 4.0)), "faction": "military"},
		{"pos": to_global(Vector3(-10.0, F1, -6.0)), "faction": "military"},
		{"pos": to_global(Vector3(4.6, F1, -5.6)), "faction": "police"},
		{"pos": to_global(Vector3(-5.0, F1, 8.0)), "faction": "military"},
	]

## 二层守卫岗位（世界坐标 + 阵营）
func floor2_posts() -> Array:
	return [
		{"pos": to_global(Vector3(-0.4, F2, 4.2)), "faction": "military"},
		{"pos": to_global(Vector3(7.4, F2, 4.6)), "faction": "military"},
		{"pos": to_global(Vector3(0.2, F2, 7.8)), "faction": "police"},
		{"pos": to_global(Vector3(-1.0, F2, 0.4)), "faction": "military"},
		{"pos": to_global(Vector3(7.0, F2, -0.6)), "faction": "police"},
	]

## 守卫视点（岗位 + 房间里的几个备用点）：驻防 AI 只在这些点之间移动
func garrison_posts(floor_index: int) -> Array:
	var out: Array = []
	var base := F1 if floor_index == 0 else F2
	var raw: Array = []
	if floor_index == 0:
		raw = [
			Vector3(-10.0, base, -1.2), Vector3(-10.0, base, 1.2),
			Vector3(-6.0, base, 0.8), Vector3(-6.0, base, -0.8),
			Vector3(3.0, base, -0.8), Vector3(3.0, base, 0.8),
			Vector3(-7.0, base, 4.0), Vector3(-7.0, base, 9.0),
			Vector3(-10.0, base, -6.0), Vector3(-10.0, base, -7.5),
			Vector3(4.6, base, -5.6), Vector3(5.6, base, -3.6),
			Vector3(-5.0, base, 8.0), Vector3(2.0, base, 7.6),
		]
	else:
		raw = [
			Vector3(-0.4, base, 4.2), Vector3(7.4, base, 4.6),
			Vector3(0.2, base, 7.8), Vector3(-1.0, base, 0.4),
			Vector3(7.0, base, -0.6), Vector3(8.6, base, 3.0),
			Vector3(2.4, base, -4.0), Vector3(8.0, base, -6.0),
		]
	for r in raw:
		out.append(to_global(r))
	return out
