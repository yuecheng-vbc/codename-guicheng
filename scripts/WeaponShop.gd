extends Node3D
## 军火超市 · 可进入的室内商店
## 自动门 / 柜台店员 / 七款枪械陈列墙 / GTA 式购买面板

const Weapons = preload("res://scripts/Weapons.gd")
const SND_BUY := preload("res://audio/buy.wav")
const SND_DENY := preload("res://audio/denied.wav")

const W := 18.0          # 店面宽度
const D := 13.0          # 进深
const H := 3.6           # 层高
const DOOR_W := 2.5

var player: Node = null
var is_open := false
var at_counter := false

var solid: StaticBody3D
var door_l: Node3D
var door_r: Node3D
var door_l_body: StaticBody3D   # 左扇玻璃门的碰撞体（关着时挡子弹）
var door_r_body: StaticBody3D   # 右扇玻璃门的碰撞体
var door_shift := 0.0

var ui: CanvasLayer
var panel: Control
var money_label: Label
var rows: Array = []
var snd: AudioStreamPlayer
var font: SystemFont
var tip_label: Label
var flash := 0.0

func _ready() -> void:
	solid = StaticBody3D.new()
	solid.name = "ShopSolid"
	add_child(solid)

	font = SystemFont.new()
	font.font_names = PackedStringArray(["Microsoft YaHei", "SimHei", "Noto Sans CJK SC", "sans-serif"])

	snd = AudioStreamPlayer.new()
	snd.volume_db = -4.0
	add_child(snd)

	_build_shell()
	_build_signs()
	_build_interior()
	_build_clerk()
	_build_racks()
	_build_ui()

# ---------------------------------------------------------------- 材质 / 几何
func _m(c: Color, rough := 0.85, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

func _emit(c: Color, energy := 1.4) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.emission_enabled = true
	m.emission = c
	m.emission_energy_multiplier = energy
	return m

func _box(pos: Vector3, size: Vector3, mat: Material, collide := false, parent: Node = null) -> MeshInstance3D:
	var p := self if parent == null else parent
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = mat
	p.add_child(mi)
	if collide:
		var cs := CollisionShape3D.new()
		var sh := BoxShape3D.new()
		sh.size = size
		cs.shape = sh
		cs.position = pos
		solid.add_child(cs)
	return mi

func _label(text: String, pos: Vector3, size: int, color: Color, yaw := 0.0, parent: Node = null) -> Label3D:
	var p := self if parent == null else parent
	var l := Label3D.new()
	l.text = text
	l.font = font
	l.font_size = size
	l.pixel_size = 0.0062
	l.modulate = color
	l.outline_size = 4
	l.outline_modulate = Color(0, 0, 0, 0.75)
	l.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	l.shaded = false
	l.position = pos
	l.rotation.y = yaw
	p.add_child(l)
	return l

# ---------------------------------------------------------------- 店面外壳
func _build_shell() -> void:
	var wall := _m(Color(0.41, 0.39, 0.36), 0.9)
	var trim := _m(Color(0.22, 0.23, 0.25), 0.7, 0.25)
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.55, 0.68, 0.76, 0.13)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.roughness = 0.05
	glass.metallic = 0.5
	glass.metallic_specular = 0.7

	var floor_mat := _m(Color(0.23, 0.23, 0.25), 0.55, 0.1)
	var tile_mat := _m(Color(0.32, 0.32, 0.34), 0.5, 0.1)

	# 室内地面（比人行道高 4cm，玩家可正常跨上去）
	_box(Vector3(0, 0.02, -0.5), Vector3(W - 0.4, 0.05, D - 0.4), floor_mat, true)
	_box(Vector3(0, 0.045, 1.0), Vector3(7.2, 0.02, D - 2.6), tile_mat, false)

	# 侧墙 / 后墙 / 顶
	_box(Vector3(-W * 0.5, H * 0.5, -0.425), Vector3(0.32, H, D + 0.05), wall, true)
	_box(Vector3(W * 0.5, H * 0.5, -0.425), Vector3(0.32, H, D + 0.05), wall, true)
	_box(Vector3(0, H * 0.5, -D * 0.5 - 0.5), Vector3(W, H, 0.32), wall, true)
	_box(Vector3(0, H + 0.1, -0.4), Vector3(W + 0.4, 0.25, D + 0.3), _m(Color(0.30, 0.30, 0.32), 0.9), true)

	# 前墙：两侧橱窗 + 中间门洞
	var side_w := (W - DOOR_W) * 0.5
	for sx in [-1.0, 1.0]:
		var cx: float = sx * (DOOR_W * 0.5 + side_w * 0.5)
		_box(Vector3(cx, 0.35, 6.0), Vector3(side_w, 0.7, 0.34), wall, false)          # 勒脚
		_box(Vector3(cx, 1.75, 6.0), Vector3(side_w, 2.1, 0.10), glass, false)          # 橱窗玻璃
		_box(Vector3(cx, 3.25, 6.0), Vector3(side_w, 0.7, 0.34), wall, false)           # 门头墙
		# 整面碰撞（玻璃不能穿）
		_box(Vector3(cx, H * 0.5, 6.0), Vector3(side_w, H, 0.3), wall, true).visible = false
		# 窗棂
		var n := int(side_w / 1.6)
		for i in range(1, n):
			var mx := cx - side_w * 0.5 + float(i) * (side_w / float(n))
			_box(Vector3(mx, 1.75, 5.93), Vector3(0.08, 2.1, 0.12), trim, false)
		_box(Vector3(cx, 0.72, 5.9), Vector3(side_w, 0.08, 0.2), trim, false)

	# 门洞上方过梁
	_box(Vector3(0, 3.08, 6.0), Vector3(DOOR_W, 1.05, 0.34), wall, false)
	_box(Vector3(0, 2.56, 5.92), Vector3(DOOR_W + 0.2, 0.1, 0.2), trim, false)

	# 自动门（透明玻璃，关着时挡子弹，靠近自动滑开）
	var door_mat := StandardMaterial3D.new()
	door_mat.albedo_color = Color(0.60, 0.74, 0.82, 0.15)
	door_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	door_mat.roughness = 0.06
	door_mat.metallic = 0.4
	door_l = Node3D.new()
	door_r = Node3D.new()
	door_l.position = Vector3(-DOOR_W * 0.25, 0, 6.0)
	door_r.position = Vector3(DOOR_W * 0.25, 0, 6.0)
	add_child(door_l)
	add_child(door_r)
	for d in [door_l, door_r]:
		var g := MeshInstance3D.new()
		var gm := BoxMesh.new()
		gm.size = Vector3(DOOR_W * 0.5 - 0.04, 2.5, 0.05)
		g.mesh = gm
		g.position = Vector3(0, 1.25, 0)
		g.material_override = door_mat
		d.add_child(g)
		var bar := MeshInstance3D.new()
		var bm2 := BoxMesh.new()
		bm2.size = Vector3(0.05, 0.9, 0.07)
		bar.mesh = bm2
		bar.position = Vector3(-0.28 if d == door_l else 0.28, 1.15, 0)
		bar.material_override = _m(Color(0.55, 0.57, 0.6), 0.35, 0.7)
		d.add_child(bar)
		# 玻璃门碰撞体：关着时挡子弹，滑开后 collision_layer 归零放行
		var dbody := StaticBody3D.new()
		var dcs := CollisionShape3D.new()
		var dsh := BoxShape3D.new()
		dsh.size = Vector3(DOOR_W * 0.5 - 0.04, 2.5, 0.05)
		dcs.shape = dsh
		dcs.position = Vector3(0, 1.25, 0)
		dbody.add_child(dcs)
		d.add_child(dbody)
		if d == door_l:
			door_l_body = dbody
		else:
			door_r_body = dbody

	# 门垫 + 红地毯
	var carpet := _m(Color(0.22, 0.05, 0.06), 0.98)
	_box(Vector3(0, 0.055, 3.3), Vector3(1.9, 0.02, 5.2), carpet, false)
	_box(Vector3(0, 0.05, 6.55), Vector3(3.0, 0.03, 1.0), _m(Color(0.10, 0.10, 0.11), 1.0), false)

	# 天花板灯带
	var lamp_mat := _emit(Color(1.0, 0.97, 0.9), 1.6)
	for z in [4.2, 1.0, -2.4, -5.2]:
		_box(Vector3(0, H - 0.06, z), Vector3(6.4, 0.06, 0.34), lamp_mat, false)
		var ol := OmniLight3D.new()
		ol.position = Vector3(0, H - 0.35, z)
		ol.light_color = Color(1.0, 0.95, 0.88)
		ol.light_energy = 3.2
		ol.omni_range = 16.0
		ol.omni_attenuation = 1.0
		add_child(ol)
	# 两侧补光：把货架和角落拉亮
	for sx in [-1.0, 1.0]:
		for z2 in [3.4, -0.6, -4.8]:
			var sl2 := OmniLight3D.new()
			sl2.position = Vector3(sx * 6.6, H - 0.5, z2)
			sl2.light_color = Color(1.0, 0.93, 0.84)
			sl2.light_energy = 2.2
			sl2.omni_range = 10.0
			add_child(sl2)

	# 后墙货架灯带
	var strip := _emit(Color(1.0, 0.55, 0.15), 1.1)
	_box(Vector3(-3.6, 3.05, -6.55), Vector3(7.6, 0.06, 0.06), strip, false)
	_box(Vector3(8.55, 3.05, -2.2), Vector3(0.06, 0.06, 7.0), strip, false)

# ---------------------------------------------------------------- 招牌
func _build_signs() -> void:
	# 门头招牌底板
	_box(Vector3(0, 4.12, 6.22), Vector3(W + 0.6, 1.15, 0.22), _m(Color(0.09, 0.09, 0.10), 0.7, 0.3), false)
	_box(Vector3(0, 4.12, 6.34), Vector3(W - 1.2, 0.95, 0.06), _m(Color(0.42, 0.07, 0.07), 0.6, 0.3), false)
	# 招牌灯
	var red := _emit(Color(1.0, 0.24, 0.16), 1.5)
	_box(Vector3(0, 3.62, 6.36), Vector3(W - 1.2, 0.05, 0.05), red, false)
	_box(Vector3(0, 4.62, 6.36), Vector3(W - 1.2, 0.05, 0.05), red, false)

	_label("军 火 超 市", Vector3(0, 4.28, 6.4), 96, Color(1.0, 0.94, 0.86))
	_label("ANVIL  ARMS  ·  GUNS  &  AMMO", Vector3(0, 3.84, 6.4), 38, Color(1.0, 0.58, 0.38))

	# 立柱灯箱：远处也能看见
	var pole := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 0.09
	pm.bottom_radius = 0.12
	pm.height = 6.2
	pm.radial_segments = 10
	pole.mesh = pm
	pole.position = Vector3(10.2, 3.1, 7.6)
	pole.material_override = _m(Color(0.22, 0.23, 0.25), 0.5, 0.6)
	add_child(pole)
	_box(Vector3(10.2, 6.55, 7.6), Vector3(1.5, 1.9, 0.5), _m(Color(0.10, 0.06, 0.06), 0.6, 0.2), true)
	_box(Vector3(10.2, 6.55, 7.86), Vector3(1.3, 1.7, 0.05), _emit(Color(1.0, 0.72, 0.2), 1.2), true)
	_label("GUNS", Vector3(10.2, 6.72, 7.92), 76, Color(0.22, 0.03, 0.03))
	_label("弹药 · 装备", Vector3(10.2, 6.18, 7.92), 34, Color(0.25, 0.05, 0.04))
	var pl := OmniLight3D.new()
	pl.position = Vector3(10.2, 6.4, 8.4)
	pl.light_color = Color(1.0, 0.62, 0.2)
	pl.light_energy = 2.4
	pl.omni_range = 12.0
	add_child(pl)

	# 橱窗前的「营业中」
	_label("营 业 中", Vector3(-5.2, 1.9, 5.95), 46, Color(0.35, 1.0, 0.55))
	_label("OPEN  24H", Vector3(-5.2, 1.62, 5.95), 28, Color(0.9, 0.95, 1.0))

# ---------------------------------------------------------------- 室内陈设
func _build_interior() -> void:
	var wood := _m(Color(0.26, 0.17, 0.11), 0.6, 0.05)
	var steel := _m(Color(0.22, 0.24, 0.27), 0.4, 0.65)
	var dark := _m(Color(0.10, 0.11, 0.13), 0.7, 0.2)

	# 柜台：柜体 + 台面 + 前方灯带
	_box(Vector3(-3.9, 0.47, -3.3), Vector3(6.8, 0.94, 0.8), wood, true)
	_box(Vector3(-3.9, 0.98, -3.3), Vector3(7.0, 0.08, 1.0), _m(Color(0.13, 0.13, 0.14), 0.35, 0.5), false)
	_box(Vector3(-3.9, 0.06, -3.3), Vector3(6.9, 0.08, 0.86), steel, false)
	_box(Vector3(-3.9, 0.58, -2.88), Vector3(6.6, 0.04, 0.04), _emit(Color(0.85, 0.75, 0.55), 0.8), false)
	_label("在 此 结 账", Vector3(-3.9, 0.74, -2.83), 30, Color(1.0, 0.92, 0.72))
	_label("CHECKOUT", Vector3(-3.9, 0.57, -2.83), 18, Color(0.62, 0.64, 0.68))
	# 收银机
	_box(Vector3(-6.5, 1.17, -3.4), Vector3(0.62, 0.30, 0.5), _m(Color(0.18, 0.19, 0.21), 0.5, 0.3), false)
	_box(Vector3(-6.5, 1.33, -3.55), Vector3(0.42, 0.14, 0.06), _emit(Color(0.35, 0.62, 0.85), 0.8), false)

	# 柜台玻璃展示柜（手枪）
	var case_glass := StandardMaterial3D.new()
	case_glass.albedo_color = Color(0.60, 0.75, 0.82, 0.22)
	case_glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	case_glass.roughness = 0.05
	case_glass.metallic = 0.4
	# 玻璃罩只做"顶盖 + 四角柱"，枪能一眼看见，不是闷在实心玻璃里
	_box(Vector3(-2.4, 1.10, -3.35), Vector3(2.5, 0.06, 0.74), _m(Color(0.14, 0.14, 0.16), 0.5, 0.4), false)
	for sx3 in [-1.0, 1.0]:
		for sz3 in [-1.0, 1.0]:
			_box(Vector3(-2.4 + sx3 * 1.2, 1.30, -3.35 + sz3 * 0.34), Vector3(0.025, 0.40, 0.025),
				_m(Color(0.55, 0.57, 0.60), 0.3, 0.8), false)
	_box(Vector3(-2.4, 1.51, -3.35), Vector3(2.5, 0.02, 0.74), case_glass, false)
	_label("展 示 品", Vector3(-2.4, 1.56, -3.36), 22, Color(0.85, 0.88, 0.92))
	var p92 := Weapons.build_model("pistol", 1.9)
	p92.position = Vector3(-3.05, 1.20, -3.35)
	p92.rotation.y = PI * 0.5
	add_child(p92)
	var socom := Weapons.build_model("pistol_sd", 1.45)
	socom.position = Vector3(-2.0, 1.20, -3.35)
	socom.rotation.y = PI * 0.5
	add_child(socom)

	# 弹药箱
	for i in 3:
		_box(Vector3(6.4 + i * 0.55, 0.20, 3.6), Vector3(0.5, 0.36, 0.6), _m(Color(0.36, 0.30, 0.11), 0.9), false)
		_box(Vector3(6.4 + i * 0.55, 0.39, 3.6), Vector3(0.42, 0.03, 0.5), _m(Color(0.85, 0.72, 0.2), 0.7, 0.3), false)
		_label("AMMO", Vector3(6.4 + i * 0.55, 0.22, 3.9), 22, Color(0.95, 0.88, 0.6), 0.0)
	_box(Vector3(7.2, 0.55, 3.35), Vector3(1.4, 0.34, 0.75), _m(Color(0.33, 0.28, 0.10), 0.9), true)

	# 墙上的告示
	_label("禁止未成年人购买", Vector3(3.6, 2.5, -6.78), 40, Color(0.95, 0.9, 0.85))
	_label("NO REFUNDS · 概不退换", Vector3(3.6, 2.15, -6.78), 32, Color(1.0, 0.42, 0.32))
	_label("购枪需出示证件", Vector3(-7.4, 2.55, -2.0), 30, Color(0.85, 0.88, 0.92), PI * 0.5)

	# 角落监控 / 灭火器
	_box(Vector3(-8.2, 3.2, 5.2), Vector3(0.3, 0.3, 0.6), dark, false)
	_box(Vector3(8.1, 0.5, 5.0), Vector3(0.24, 0.7, 0.24), _m(Color(0.55, 0.10, 0.08), 0.7), true)

	# 踢脚线
	var skirting := _m(Color(0.14, 0.14, 0.15), 0.85)
	_box(Vector3(0, 0.07, -6.8), Vector3(17.0, 0.14, 0.08), skirting, false)
	_box(Vector3(-8.8, 0.07, -0.5), Vector3(0.08, 0.14, 12.4), skirting, false)
	_box(Vector3(8.8, 0.07, -0.5), Vector3(0.08, 0.14, 12.4), skirting, false)

	# 中岛展示台
	_box(Vector3(3.6, 0.45, 2.0), Vector3(2.6, 0.9, 1.4), wood, true)
	_box(Vector3(3.6, 0.92, 2.0), Vector3(2.75, 0.06, 1.55), _m(Color(0.12, 0.12, 0.13), 0.35, 0.5), false)
	var island_glass := StandardMaterial3D.new()
	island_glass.albedo_color = Color(0.62, 0.76, 0.84, 0.20)
	island_glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	island_glass.roughness = 0.05
	island_glass.metallic = 0.4
	_box(Vector3(3.6, 1.16, 2.0), Vector3(2.5, 0.42, 1.3), island_glass, false)
	for i in 3:
		var gp := Weapons.build_model("pistol", 2.2)
		gp.position = Vector3(2.75 + float(i) * 0.85, 1.0, 1.95)
		gp.rotation.y = PI * 0.22
		add_child(gp)
	_label("特 价 套 装", Vector3(3.6, 0.62, 2.68), 30, Color(1.0, 0.9, 0.5))
	_label("全套 ¥ 12,800 起", Vector3(3.6, 0.44, 2.68), 24, Color(1.0, 0.72, 0.3))

	# 吊牌
	var rod := _m(Color(0.2, 0.2, 0.22), 0.5, 0.6)
	_box(Vector3(3.0, 3.1, 2.0), Vector3(0.03, 1.0, 0.03), rod, false)
	_box(Vector3(4.2, 3.1, 2.0), Vector3(0.03, 1.0, 0.03), rod, false)
	_box(Vector3(3.6, 2.48, 2.0), Vector3(1.7, 0.5, 0.05), _m(Color(0.45, 0.08, 0.07), 0.7), false)
	_label("弹 药 打 折", Vector3(3.6, 2.48, 2.04), 30, Color(1.0, 0.92, 0.72))
	_label("弹 药 打 折", Vector3(3.6, 2.48, 1.96), 30, Color(1.0, 0.92, 0.72), PI)

	# 海报
	_box(Vector3(6.3, 2.3, -6.76), Vector3(1.5, 2.0, 0.04), _m(Color(0.30, 0.06, 0.06), 0.9), false)
	_label("清 仓", Vector3(6.3, 2.55, -6.72), 40, Color(1.0, 0.85, 0.4))
	_label("UP TO 40% OFF", Vector3(6.3, 2.15, -6.72), 18, Color(1.0, 0.6, 0.45))
	_box(Vector3(-8.76, 2.3, 1.6), Vector3(0.04, 1.8, 1.4), _m(Color(0.12, 0.18, 0.28), 0.9), false)
	_label("新 到 货", Vector3(-8.72, 2.6, 1.6), 34, Color(0.75, 0.88, 1.0), PI * 0.5)
	_label("M134", Vector3(-8.72, 2.2, 1.6), 26, Color(1.0, 0.7, 0.4), PI * 0.5)

# ---------------------------------------------------------------- 店员
func _build_clerk() -> void:
	_box(Vector3(-4.0, 0.15, -4.85), Vector3(7.2, 0.3, 1.5), _m(Color(0.22, 0.17, 0.13), 0.9), true)
	var root := Node3D.new()
	root.position = Vector3(-4.0, 0.32, -4.95)
	add_child(root)
	var skin := _m(Color(0.82, 0.66, 0.53), 0.8)
	var hair := _m(Color(0.10, 0.08, 0.07), 0.9)
	var shirt := _m(Color(0.62, 0.10, 0.11), 0.85)
	var pant := _m(Color(0.12, 0.13, 0.17), 0.9)
	var shoe := _m(Color(0.06, 0.06, 0.07), 0.8)

	_box(Vector3(0, 1.30, 0), Vector3(0.38, 0.30, 0.23), shirt, false, root)
	_box(Vector3(0, 1.05, 0), Vector3(0.33, 0.26, 0.20), shirt, false, root)
	_box(Vector3(0, 1.46, 0), Vector3(0.10, 0.09, 0.10), skin, false, root)
	var head := MeshInstance3D.new()
	var hs := SphereMesh.new()
	hs.radius = 0.107
	hs.height = 0.214
	hs.radial_segments = 12
	hs.rings = 8
	head.mesh = hs
	head.position = Vector3(0, 1.58, 0)
	head.material_override = skin
	root.add_child(head)
	var cap := MeshInstance3D.new()
	var cm := SphereMesh.new()
	cm.radius = 0.114
	cm.height = 0.228
	cm.radial_segments = 12
	cm.rings = 8
	cap.mesh = cm
	cap.position = Vector3(0, 1.61, 0)
	cap.scale = Vector3(1.02, 0.62, 1.02)
	cap.material_override = hair
	root.add_child(cap)
	# 手臂扶在柜台上
	for sx in [-1.0, 1.0]:
		var sh := Node3D.new()
		sh.position = Vector3(sx * 0.24, 1.39, 0)
		sh.rotation.x = -0.85
		root.add_child(sh)
		_box(Vector3(0, -0.15, 0), Vector3(0.10, 0.30, 0.11), shirt, false, sh)
		_box(Vector3(0, -0.32, 0), Vector3(0.09, 0.16, 0.10), skin, false, sh)
	for sx2 in [-1.0, 1.0]:
		_box(Vector3(sx2 * 0.10, 0.45, 0), Vector3(0.14, 0.9, 0.16), pant, false, root)
		_box(Vector3(sx2 * 0.10, 0.03, 0.05), Vector3(0.13, 0.07, 0.24), shoe, false, root)

# ---------------------------------------------------------------- 枪械陈列
func _build_racks() -> void:
	# 后墙 4 把
	var back := [-7.5, -5.1, -2.7, -0.3]
	var back_ids := ["p92", "socom", "smg", "shotgun"]
	for i in back.size():
		_rack(back[i], 1.72, -6.80, 0.0, back_ids[i])

	# 右墙 3 把（朝店内 -X 方向）
	var right := [1.0, -1.6, -4.2]
	var right_ids := ["rifle", "sniper", "minigun"]
	for i in right.size():
		_rack(8.80, 1.72, right[i], -PI * 0.5, right_ids[i])
		# 侧墙射灯
		var sl := OmniLight3D.new()
		sl.position = Vector3(7.1, 2.9, right[i])
		sl.light_color = Color(1.0, 0.92, 0.8)
		sl.light_energy = 2.6
		sl.omni_range = 5.5
		add_child(sl)
	# 左墙：火箭筒单独一个展位（重火力，和枪械分开摆）
	_rack(-8.80, 1.72, -2.4, PI * 0.5, "rpg")
	var rl := OmniLight3D.new()
	rl.position = Vector3(-7.1, 2.9, -2.4)
	rl.light_color = Color(1.0, 0.85, 0.7)
	rl.light_energy = 2.6
	rl.omni_range = 5.5
	add_child(rl)

	# 手雷木箱：摆三颗样品
	_box(Vector3(-1.9, 0.16, 3.55), Vector3(1.1, 0.32, 0.75), _m(Color(0.30, 0.26, 0.14), 0.92), true)
	_box(Vector3(-1.9, 0.33, 3.55), Vector3(1.02, 0.03, 0.68), _m(Color(0.42, 0.36, 0.18), 0.9), false)
	for i in 3:
		var g := Weapons.build_model("grenade", 1.5)
		g.position = Vector3(-2.25 + float(i) * 0.34, 0.42, 3.55)
		g.rotation.y = float(i) * 0.8
		add_child(g)
	_label("M67 手雷", Vector3(-1.9, 0.40, 3.95), 26, Color(0.95, 0.9, 0.72))
	# 后墙射灯
	for i in 2:
		var bl := OmniLight3D.new()
		bl.position = Vector3(-5.4 + float(i) * 4.8, 2.9, -5.6)
		bl.light_color = Color(1.0, 0.92, 0.8)
		bl.light_energy = 3.0
		bl.omni_range = 5.5
		add_child(bl)

func _rack(x: float, y: float, z: float, yaw: float, id: String) -> void:
	var d := Weapons.get_def(id)
	var root := Node3D.new()
	root.position = Vector3(x, y, z)
	root.rotation.y = yaw
	add_child(root)

	var peg := _m(Color(0.42, 0.41, 0.39), 0.95)
	var frame := _m(Color(0.16, 0.16, 0.17), 0.8, 0.2)
	# 洞洞板 + 金属边框
	_box(Vector3(0, 0, 0.02), Vector3(2.1, 1.32, 0.06), peg, false, root)
	_box(Vector3(0, 0.68, 0.02), Vector3(2.2, 0.07, 0.08), frame, false, root)
	_box(Vector3(0, -0.68, 0.02), Vector3(2.2, 0.07, 0.08), frame, false, root)
	for sx in [-1.0, 1.0]:
		_box(Vector3(sx * 1.06, 0, 0.02), Vector3(0.07, 1.40, 0.08), frame, false, root)
	# 挂钩
	for sx2 in [-0.6, 0.6]:
		_box(Vector3(sx2, 0.26, 0.08), Vector3(0.05, 0.05, 0.06), _m(Color(0.6, 0.62, 0.66), 0.3, 0.8), false, root)

	# 枪（横挂在板上，枪口朝左，侧面朝外——像真枪架）
	var kind := str(d["kind"])
	var sc := 1.7
	if kind == "pistol":
		sc = 3.0
	elif kind == "pistol_sd":
		sc = 2.4
	elif kind == "smg":
		sc = 1.95
	elif kind == "shotgun":
		sc = 1.8
	elif kind == "rifle":
		sc = 1.75
	elif kind == "rpg":
		sc = 1.35
	var gun := Weapons.build_model(kind, sc)
	gun.position = Vector3(0.09, 0.10, 0.11)
	gun.rotation.y = PI * 0.5
	root.add_child(gun)

	# 名称 + 价格
	_label(str(d["en"]), Vector3(0, 0.50, 0.12), 20, Color(0.28, 0.29, 0.31), 0.0, root)
	_label(str(d["name"]), Vector3(0, -0.25, 0.12), 30, Color(0.09, 0.09, 0.10), 0.0, root)
	_label("¥ " + Weapons.money_text(int(d["price"])), Vector3(0, -0.47, 0.12), 40, Color(0.52, 0.09, 0.05), 0.0, root)

# ---------------------------------------------------------------- 交互
func bind_player(p: Node) -> void:
	player = p

func is_inside() -> bool:
	if player == null:
		return false
	var lp := to_local(player.global_position)
	return absf(lp.x) < W * 0.5 - 0.34 and lp.z < 5.85 and lp.z > -D * 0.5 + 0.2

func near_counter() -> bool:
	if player == null:
		return false
	var lp := to_local(player.global_position)
	return lp.z > -3.0 and lp.z < 1.2 and lp.x > -7.6 and lp.x < 0.4

func _process(delta: float) -> void:
	# 自动门
	var target := 0.0
	if player != null:
		var lp := to_local(player.global_position)
		if Vector2(lp.x, lp.z - 6.0).length() < 3.6:
			target = 1.18
	door_shift = lerpf(door_shift, target, 1.0 - exp(-9.0 * delta))
	door_l.position.x = -DOOR_W * 0.25 - door_shift
	door_r.position.x = DOOR_W * 0.25 + door_shift
	# 玻璃门滑开后收起碰撞：关着的门要挡子弹，开着的门不能挡路
	var door_layer := 0 if door_shift > 0.08 else 1
	if door_l_body != null:
		door_l_body.collision_layer = door_layer
	if door_r_body != null:
		door_r_body.collision_layer = door_layer
	at_counter = near_counter()

func _input(event: InputEvent) -> void:
	if not is_open:
		return
	var k := event as InputEventKey
	if k != null and k.pressed and not k.echo and (k.keycode == KEY_ESCAPE or k.keycode == KEY_E):
		close_shop()
		get_viewport().set_input_as_handled()

func open_shop() -> void:
	if is_open:
		return
	is_open = true
	refresh()
	panel.visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if player != null:
		player.ui_lock = true
		player.show_toast("货架就在眼前，挑一件吧", Color(1.0, 0.86, 0.4))

func close_shop() -> void:
	if not is_open:
		return
	is_open = false
	panel.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	if player != null:
		player.ui_lock = false

# ---------------------------------------------------------------- 购买界面
func _build_ui() -> void:
	ui = CanvasLayer.new()
	ui.layer = 6
	add_child(ui)

	panel = Control.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.visible = false
	ui.add_child(panel)

	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.045, 0.72)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_child(dim)

	var card := Panel.new()
	card.set_anchors_preset(Control.PRESET_CENTER)
	card.custom_minimum_size = Vector2(1180, 748)
	card.offset_left = -590
	card.offset_right = 590
	card.offset_top = -374
	card.offset_bottom = 374
	var cs := StyleBoxFlat.new()
	cs.bg_color = Color(0.075, 0.08, 0.092, 0.985)
	cs.border_width_left = 2
	cs.border_width_right = 2
	cs.border_width_top = 2
	cs.border_width_bottom = 2
	cs.border_color = Color(0.32, 0.33, 0.36)
	cs.set_corner_radius_all(6)
	cs.shadow_size = 24
	cs.shadow_color = Color(0, 0, 0, 0.55)
	card.add_theme_stylebox_override("panel", cs)
	panel.add_child(card)

	# 标题条
	var head := ColorRect.new()
	head.color = Color(0.47, 0.075, 0.07)
	head.position = Vector2(0, 0)
	head.size = Vector2(1180, 76)
	card.add_child(head)
	var stripe := ColorRect.new()
	stripe.color = Color(0.95, 0.32, 0.18)
	stripe.position = Vector2(0, 76)
	stripe.size = Vector2(1180, 3)
	card.add_child(stripe)

	var title := Label.new()
	title.text = "军 火 超 市"
	title.position = Vector2(28, 16)
	title.add_theme_font_override("font", font)
	title.add_theme_font_size_override("font_size", 30)
	title.add_theme_color_override("font_color", Color(1.0, 0.94, 0.88))
	card.add_child(title)

	var sub := Label.new()
	sub.text = "ANVIL ARMS  ·  持证经营  ·  概不退换"
	sub.position = Vector2(210, 26)
	sub.add_theme_font_override("font", font)
	sub.add_theme_font_size_override("font_size", 15)
	sub.add_theme_color_override("font_color", Color(1.0, 0.72, 0.62))
	card.add_child(sub)

	money_label = Label.new()
	money_label.position = Vector2(830, 18)
	money_label.size = Vector2(320, 40)
	money_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	money_label.add_theme_font_override("font", font)
	money_label.add_theme_font_size_override("font_size", 26)
	money_label.add_theme_color_override("font_color", Color(0.65, 1.0, 0.6))
	card.add_child(money_label)

	# 表头
	var th := Label.new()
	th.text = "枪械                        伤害 / 射速 / 精度 / 机动                      单价"
	th.position = Vector2(30, 92)
	th.size = Vector2(1120, 20)
	th.add_theme_font_override("font", font)
	th.add_theme_font_size_override("font_size", 13)
	th.add_theme_color_override("font_color", Color(0.55, 0.58, 0.63))
	card.add_child(th)

	# 列表区域：可滚动（枪械 + 爆炸物一共 9 件，一屏放不下）
	var scroll := ScrollContainer.new()
	scroll.position = Vector2(0, 104)
	scroll.size = Vector2(1176, 552)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	var ssb := StyleBoxFlat.new()
	ssb.bg_color = Color(0, 0, 0, 0)
	scroll.add_theme_stylebox_override("panel", ssb)
	card.add_child(scroll)

	var list := Control.new()
	list.custom_minimum_size = Vector2(1156, 0)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)

	var y := 0.0
	for d in Weapons.all():
		rows.append(_build_row(list, d, y))
		y += 78.0
	list.custom_minimum_size = Vector2(1156, y + 6.0)

	# 底栏
	var foot := ColorRect.new()
	foot.color = Color(0.055, 0.06, 0.07)
	foot.position = Vector2(0, 664)
	foot.size = Vector2(1180, 84)
	card.add_child(foot)

	tip_label = Label.new()
	tip_label.text = "点击右侧按钮购买 · 枪械购买后自动装备 · ESC / E 离开商店"
	tip_label.position = Vector2(30, 686)
	tip_label.add_theme_font_override("font", font)
	tip_label.add_theme_font_size_override("font_size", 15)
	tip_label.add_theme_color_override("font_color", Color(0.62, 0.66, 0.72))
	card.add_child(tip_label)

	var restock := _button(card, "全部补给弹药", Vector2(770, 682), Vector2(190, 42), Color(0.16, 0.32, 0.2), Color(0.22, 0.44, 0.27))
	restock.pressed.connect(_restock_all)

	var leave := _button(card, "离 开  (ESC)", Vector2(972, 682), Vector2(178, 42), Color(0.24, 0.24, 0.27), Color(0.33, 0.33, 0.36))
	leave.pressed.connect(close_shop)

func _button(parent: Control, text: String, pos: Vector2, size: Vector2, bg: Color, hover: Color) -> Button:
	var b := Button.new()
	b.text = text
	b.position = pos
	b.size = size
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", font)
	b.add_theme_font_size_override("font_size", 16)
	b.add_theme_color_override("font_color", Color(1, 1, 1))
	b.add_theme_color_override("font_hover_color", Color(1, 1, 1))
	b.add_theme_color_override("font_pressed_color", Color(0.85, 0.85, 0.85))
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(4)
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	var hb := StyleBoxFlat.new()
	hb.bg_color = hover
	hb.set_corner_radius_all(4)
	var pb := StyleBoxFlat.new()
	pb.bg_color = bg.darkened(0.25)
	pb.set_corner_radius_all(4)
	b.add_theme_stylebox_override("normal", sb)
	b.add_theme_stylebox_override("hover", hb)
	b.add_theme_stylebox_override("pressed", pb)
	parent.add_child(b)
	return b

func _build_row(card: Control, d: Dictionary, y: float) -> Dictionary:
	var bg := ColorRect.new()
	bg.color = Color(0.10, 0.105, 0.12, 0.9)
	bg.position = Vector2(20, y)
	bg.size = Vector2(1140, 70)
	card.add_child(bg)

	var accent := ColorRect.new()
	accent.color = Color(0.55, 0.12, 0.10)
	accent.position = Vector2(20, y)
	accent.size = Vector2(4, 70)
	card.add_child(accent)

	var name := Label.new()
	name.text = str(d["name"])
	name.position = Vector2(38, y + 8)
	name.add_theme_font_override("font", font)
	name.add_theme_font_size_override("font_size", 21)
	name.add_theme_color_override("font_color", Color(1.0, 0.95, 0.9))
	card.add_child(name)

	var en := Label.new()
	if str(d["kind"]) == "grenade":
		en.text = "%s  ·  %s  ·  每包 %d 颗" % [str(d["en"]), str(d["tag"]), int(d["ammo_pack"])]
	else:
		en.text = "%s  ·  %s  ·  弹匣 %d" % [str(d["en"]), str(d["tag"]), int(d["mag"])]
	en.position = Vector2(38, y + 34)
	en.add_theme_font_override("font", font)
	en.add_theme_font_size_override("font_size", 12)
	en.add_theme_color_override("font_color", Color(0.58, 0.62, 0.68))
	card.add_child(en)

	var desc := Label.new()
	desc.text = str(d["desc"])
	desc.position = Vector2(38, y + 50)
	desc.add_theme_font_override("font", font)
	desc.add_theme_font_size_override("font_size", 12)
	desc.add_theme_color_override("font_color", Color(0.46, 0.50, 0.56))
	card.add_child(desc)

	# 四项数值条
	var stats := [
		["伤害", clampf(float(d["damage"]) * float(d["pellets"]) / 145.0, 0.05, 1.0), Color(0.86, 0.30, 0.24)],
		["射速", clampf(0.62 / float(d["interval"]), 0.05, 1.0), Color(0.90, 0.62, 0.18)],
		["精度", clampf(1.0 - float(d["spread"]) * 11.0, 0.05, 1.0), Color(0.28, 0.62, 0.86)],
		["机动", clampf(1.0 - float(d["recoil"]) * 9.0 - float(d["mag"]) / 900.0, 0.05, 1.0), Color(0.36, 0.76, 0.42)],
	]
	var bars: Array = []
	for i in stats.size():
		var col: int = i % 2
		var row_i: int = int(i / 2)
		var bx := 470.0 + float(col) * 168.0
		var by := y + 12.0 + float(row_i) * 24.0
		var lab := Label.new()
		lab.text = str(stats[i][0])
		lab.position = Vector2(bx, by - 2)
		lab.size = Vector2(36, 16)
		lab.add_theme_font_override("font", font)
		lab.add_theme_font_size_override("font_size", 11)
		lab.add_theme_color_override("font_color", Color(0.6, 0.64, 0.7))
		card.add_child(lab)
		var track := ColorRect.new()
		track.color = Color(0.18, 0.19, 0.21)
		track.position = Vector2(bx + 40, by + 3)
		track.size = Vector2(110, 8)
		card.add_child(track)
		var fill := ColorRect.new()
		fill.color = stats[i][2]
		fill.position = Vector2(bx + 40, by + 3)
		fill.size = Vector2(110.0 * float(stats[i][1]), 8)
		card.add_child(fill)
		bars.append(fill)

	# 价格
	var price := Label.new()
	price.text = "¥ " + Weapons.money_text(int(d["price"]))
	price.position = Vector2(824, y + 6)
	price.size = Vector2(150, 24)
	price.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	price.add_theme_font_override("font", font)
	price.add_theme_font_size_override("font_size", 20)
	price.add_theme_color_override("font_color", Color(1.0, 0.84, 0.35))
	card.add_child(price)

	var state := Label.new()
	state.position = Vector2(824, y + 32)
	state.size = Vector2(150, 16)
	state.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	state.add_theme_font_override("font", font)
	state.add_theme_font_size_override("font_size", 12)
	state.add_theme_color_override("font_color", Color(0.55, 0.6, 0.66))
	card.add_child(state)

	var btn := _button(card, "购 买", Vector2(990, y + 14), Vector2(154, 34), Color(0.44, 0.10, 0.09), Color(0.60, 0.15, 0.12))
	btn.pressed.connect(_on_buy.bind(str(d["id"])))

	return {"id": str(d["id"]), "bg": bg, "price": price, "state": state, "btn": btn, "accent": accent, "def": d}

func refresh() -> void:
	var money := 0
	if player != null:
		money = int(player.money)
	money_label.text = "资金  ¥ " + Weapons.money_text(money)
	for r in rows:
		var id: String = r["id"]
		var d: Dictionary = r["def"]
		var owned: bool = player != null and player.has_weapon(id)
		if owned:
			var ammo: int = int(player.inventory[id]["ammo"])
			var mag: int = int(player.inventory[id]["mag"])
			r["bg"].color = Color(0.085, 0.13, 0.10, 0.95)
			r["accent"].color = Color(0.20, 0.62, 0.32)
			if str(d["kind"]) == "grenade":
				r["state"].text = "已拥有 · 剩 %d 颗" % (mag + ammo)
			else:
				r["state"].text = "已拥有 · 弹药 %d + %d" % [mag, ammo]
			r["state"].add_theme_color_override("font_color", Color(0.42, 0.85, 0.52))
			r["btn"].text = "补给  ¥%s" % Weapons.money_text(int(d["ammo_cost"]))
			r["btn"].add_theme_color_override("font_color", Color(0.85, 1.0, 0.85))
		else:
			r["bg"].color = Color(0.10, 0.105, 0.12, 0.9)
			r["accent"].color = Color(0.55, 0.12, 0.10)
			r["state"].text = "未拥有"
			r["state"].add_theme_color_override("font_color", Color(0.55, 0.6, 0.66))
			r["btn"].text = "购 买"
			r["btn"].add_theme_color_override("font_color", Color(1, 1, 1))
		var afford: bool = money >= int(d["price"] if not owned else d["ammo_cost"])
		r["btn"].modulate = Color(1, 1, 1, 1.0 if afford else 0.55)

var story_voucher := ""      # 剧情模式：可免费领取的武器 id（空 = 无券）

func _on_buy(id: String) -> void:
	if player == null:
		return
	var d := Weapons.get_def(id)
	# 行动领取券：只免一次，只免指定武器，走原有 give_weapon 管线
	if story_voucher != "" and id == story_voucher and not player.has_weapon(id):
		story_voucher = ""
		player.give_weapon(id)
		play_buy()
		player.show_toast("行动领取券已使用 · %s 已到手" % str(d["name"]),
			Color(0.72, 0.95, 1.0))
		refresh()
		return
	if not player.has_weapon(id):
		if int(player.money) < int(d["price"]):
			_deny()
			return
		player.spend(int(d["price"]))
		player.give_weapon(id)
		play_buy()
		player.show_toast("已购买 %s · 按 1-%d 切换武器" % [str(d["name"]), Weapons.all().size()],
			Color(0.6, 1.0, 0.65))
	else:
		if int(player.money) < int(d["ammo_cost"]):
			_deny()
			return
		player.spend(int(d["ammo_cost"]))
		player.add_ammo(id, int(d["ammo_pack"]))
		play_buy()
		player.show_toast("%s 弹药 +%d" % [str(d["name"]), int(d["ammo_pack"])], Color(0.7, 0.95, 1.0))
	refresh()

func _restock_all() -> void:
	if player == null:
		return
	var any := false
	for d in Weapons.all():
		var id: String = d["id"]
		if not player.has_weapon(id):
			continue
		if int(player.money) < int(d["ammo_cost"]):
			continue
		player.spend(int(d["ammo_cost"]))
		player.add_ammo(id, int(d["ammo_pack"]))
		any = true
	if any:
		play_buy()
		player.show_toast("所有枪械弹药已补满", Color(0.7, 0.95, 1.0))
	else:
		_deny()
	refresh()

func _deny() -> void:
	snd.stream = SND_DENY
	snd.play()
	if player != null:
		player.show_toast("资金不足", Color(1.0, 0.45, 0.4))

func play_buy() -> void:
	snd.stream = SND_BUY
	snd.play()
	flash = 1.0
