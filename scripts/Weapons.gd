extends RefCounted
## 武器数据表 + 低多边形枪械模型工厂
## 商店陈列与玩家手持共用同一套模型，保证「买到的就是看到的」

const DATA := [
	{
		"id": "p92", "name": "P92 手枪", "en": "P92 PISTOL", "kind": "pistol",
		"price": 3200, "ammo_cost": 900, "ammo_pack": 60,
		"damage": 28.0, "interval": 0.16, "auto": false, "mag": 15, "start_ammo": 45,
		"pellets": 1, "spread": 0.007, "recoil": 0.020, "noise": 24.0,
		"zoom": 0.0, "sound": "pistol", "tag": "入门",
		"desc": "警用制式手枪，可靠、便宜、弹匣容量够用。"
	},
	{
		"id": "socom", "name": "SOCOM 消音手枪", "en": "SOCOM SUPPRESSED", "kind": "pistol_sd",
		"price": 9800, "ammo_cost": 1600, "ammo_pack": 60,
		"damage": 24.0, "interval": 0.20, "auto": false, "mag": 12, "start_ammo": 36,
		"pellets": 1, "spread": 0.006, "recoil": 0.016, "noise": 7.0,
		"zoom": 0.0, "sound": "pistol", "tag": "隐蔽",
		"desc": "带消音器，枪声传得不远，附近行人不容易被惊动。"
	},
	{
		"id": "smg", "name": "MP-5 冲锋枪", "en": "MP-5 SMG", "kind": "smg",
		"price": 28000, "ammo_cost": 2600, "ammo_pack": 120,
		"damage": 19.0, "interval": 0.075, "auto": true, "mag": 30, "start_ammo": 90,
		"pellets": 1, "spread": 0.016, "recoil": 0.011, "noise": 30.0,
		"zoom": 0.0, "sound": "smg", "tag": "自动",
		"desc": "全自动，射速快、后坐力小，近距离压制力强。"
	},
	{
		"id": "shotgun", "name": "泵动霰弹枪", "en": "PUMP SHOTGUN", "kind": "shotgun",
		"price": 42000, "ammo_cost": 2200, "ammo_pack": 24,
		"damage": 12.0, "interval": 0.72, "auto": false, "mag": 6, "start_ammo": 18,
		"pellets": 9, "spread": 0.062, "recoil": 0.055, "noise": 42.0,
		"zoom": 0.0, "sound": "shotgun", "tag": "近战",
		"desc": "一发九颗弹丸，近距离一枪撂倒，远距离基本打不中。"
	},
	{
		"id": "rifle", "name": "AK 突击步枪", "en": "AK ASSAULT RIFLE", "kind": "rifle",
		"price": 78000, "ammo_cost": 3600, "ammo_pack": 120,
		"damage": 31.0, "interval": 0.105, "auto": true, "mag": 30, "start_ammo": 90,
		"pellets": 1, "spread": 0.012, "recoil": 0.020, "noise": 38.0,
		"zoom": 0.0, "sound": "rifle", "tag": "全能",
		"desc": "全自动，单发伤害高，中远距离都能打。"
	},
	{
		"id": "sniper", "name": "M-40 精确步枪", "en": "M-40 SNIPER", "kind": "sniper",
		"price": 168000, "ammo_cost": 2800, "ammo_pack": 20,
		"damage": 145.0, "interval": 1.05, "auto": false, "mag": 5, "start_ammo": 10,
		"pellets": 1, "spread": 0.0015, "recoil": 0.070, "noise": 46.0,
		"zoom": 3.4, "sound": "sniper", "tag": "远程",
		"desc": "栓动，右键开镜放大 3.4 倍，一发就能放倒。"
	},
	{
		"id": "minigun", "name": "M134 加特林", "en": "M134 MINIGUN", "kind": "minigun",
		"price": 320000, "ammo_cost": 9000, "ammo_pack": 300,
		"damage": 17.0, "interval": 0.048, "auto": true, "mag": 200, "start_ammo": 400,
		"pellets": 1, "spread": 0.030, "recoil": 0.009, "noise": 48.0,
		"zoom": 0.0, "sound": "minigun", "tag": "重火力",
		"desc": "六管旋转机枪，每分钟 1250 发，准星会跟着抖。"
	},
	{
		"id": "rpg", "name": "RPG-7 火箭筒", "en": "RPG-7 LAUNCHER", "kind": "rpg",
		"price": 268000, "ammo_cost": 12000, "ammo_pack": 3,
		"damage": 240.0, "interval": 1.20, "auto": false, "mag": 1, "start_ammo": 4,
		"pellets": 1, "spread": 0.003, "recoil": 0.080, "noise": 60.0,
		"zoom": 0.0, "sound": "rpg", "tag": "爆炸",
		"desc": "肩扛火箭筒，一发就能把汽车和直升机炸成火球，别在贴脸时开火。"
	},
	{
		"id": "grenade", "name": "M67 手雷", "en": "M67 FRAG", "kind": "grenade",
		"price": 3200, "ammo_cost": 1800, "ammo_pack": 6,
		"damage": 165.0, "interval": 0.85, "auto": false, "mag": 1, "start_ammo": 6,
		"pellets": 1, "spread": 0.0, "recoil": 0.015, "noise": 34.0,
		"zoom": 0.0, "sound": "throw", "tag": "投掷",
		"desc": "扔出去 3 秒后爆炸，冲击波能炸毁车辆，也能把警察掀翻。"
	},
]

static func all() -> Array:
	return DATA

static func get_def(id: String) -> Dictionary:
	for d in DATA:
		if d["id"] == id:
			return d
	return {}

static func exists(id: String) -> bool:
	return not get_def(id).is_empty()

## 数字加千分位：1000000 -> 1,000,000
static func money_text(v: int) -> String:
	var s := str(absi(v))
	var out := ""
	var c := 0
	for i in range(s.length() - 1, -1, -1):
		out = s[i] + out
		c += 1
		if c % 3 == 0 and i > 0:
			out = "," + out
	return ("-" if v < 0 else "") + out

# ---------------------------------------------------------------- 材质
static func _mat(c: Color, rough := 0.5, metal := 0.4) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

static func _mats() -> Dictionary:
	return {
		"steel": _mat(Color(0.27, 0.28, 0.30), 0.34, 0.92),
		"steel_l": _mat(Color(0.40, 0.41, 0.43), 0.27, 0.95),
		"dark": _mat(Color(0.135, 0.14, 0.15), 0.52, 0.7),
		"poly": _mat(Color(0.155, 0.16, 0.168), 0.74, 0.05),
		"rubber": _mat(Color(0.055, 0.055, 0.06), 0.96, 0.0),
		"wood": _mat(Color(0.47, 0.27, 0.13), 0.54, 0.02),
		"wood_d": _mat(Color(0.35, 0.19, 0.085), 0.60, 0.02),
		"alu": _mat(Color(0.46, 0.48, 0.50), 0.30, 0.94),
		"brass": _mat(Color(0.75, 0.57, 0.22), 0.25, 0.96),
		"glass": _mat(Color(0.05, 0.09, 0.13), 0.05, 0.9),
		"red": _mat(Color(0.50, 0.07, 0.06), 0.55, 0.15),
	}

# ---------------------------------------------------------------- 基础零件
## 超椭球圆角方块：e 越小越方正（1=球，0.25≈带圆边的钢块）
static func _rb(parent: Node3D, pos: Vector3, size: Vector3, mat: Material, e := 0.34) -> MeshInstance3D:
	var su := 14
	var sv := 9
	var h := size * 0.5
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	for iv in range(sv + 1):
		var v := -PI * 0.5 + PI * float(iv) / float(sv)
		var cv := _sp(cos(v), e)
		var sv2 := _sp(sin(v), e)
		for iu in range(su + 1):
			var u := -PI + TAU * float(iu) / float(su)
			var cu := _sp(cos(u), e)
			var su2 := _sp(sin(u), e)
			verts.append(Vector3(h.x * cv * cu, h.y * sv2, h.z * cv * su2))
	for iv in range(sv):
		for iu in range(su):
			var a := iv * (su + 1) + iu
			idx.append_array([a, a + su + 1, a + 1, a + 1, a + su + 1, a + su + 2])
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in idx.size():
		st.add_vertex(verts[idx[i]])
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)
	return mi

static func _sp(x: float, e: float) -> float:
	if absf(x) < 0.000001:
		return 0.0
	return signf(x) * pow(absf(x), e)

static func _bx(parent: Node3D, pos: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)
	return mi

## 圆柱：axis 指定轴向；z 轴时 rt 在 +Z、rb 在 -Z
static func _cy(parent: Node3D, pos: Vector3, rt: float, rb: float, h: float, mat: Material, axis := "y") -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = rt
	cm.bottom_radius = rb
	cm.height = h
	cm.radial_segments = 16
	mi.mesh = cm
	mi.position = pos
	mi.material_override = mat
	match axis:
		"z":
			mi.rotation.x = PI * 0.5
		"x":
			mi.rotation.z = PI * 0.5
	parent.add_child(mi)
	return mi

static func _sph(parent: Node3D, pos: Vector3, r: float, mat: Material, squash := Vector3.ONE) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = r
	sm.height = r * 2.0
	sm.radial_segments = 14
	sm.rings = 8
	mi.mesh = sm
	mi.position = pos
	mi.scale = squash
	mi.material_override = mat
	parent.add_child(mi)
	return mi

static func _tor(parent: Node3D, pos: Vector3, inner: float, outer: float, mat: Material, axis := "y") -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = inner
	tm.outer_radius = outer
	tm.rings = 16
	tm.ring_segments = 7
	mi.mesh = tm
	mi.position = pos
	mi.material_override = mat
	match axis:
		"z":
			mi.rotation.x = PI * 0.5
		"x":
			mi.rotation.z = PI * 0.5
	parent.add_child(mi)
	return mi

## 扳机护圈：用细环做出真正的"环"，侧视能看穿
static func _guard(root: Node3D, pos: Vector3, hole: float, tube: float, mat: Material) -> void:
	_tor(root, pos, hole, hole + tube, mat, "x")

## 枪托：从前到后逐渐变高，做出真枪的收腰轮廓
static func _stock(root: Node3D, z0: float, z1: float, top_y: float, h0: float, h1: float,
		w: float, mat: Material, segs := 4) -> void:
	for i in segs:
		var t := (float(i) + 0.5) / float(segs)
		var h := lerpf(h0, h1, t)
		var zc := lerpf(z0, z1, t)
		_rb(root, Vector3(0, top_y - h * 0.5, zc), Vector3(w, h, absf(z1 - z0) / float(segs) * 1.05), mat, 0.34)

## 弯弹匣：逐段前倾，做出 AK / MP5 的弧度
static func _mag(root: Node3D, pos: Vector3, seg_w: float, seg_h: float, seg_d: float,
		segs: int, mat: Material, curve := 0.12) -> void:
	var node := Node3D.new()
	node.position = pos
	root.add_child(node)
	var off := Vector3.ZERO
	for i in segs:
		var seg := _rb(node, off + Vector3(0, -seg_h * 0.5, 0), Vector3(seg_w, seg_h, seg_d), mat, 0.3)
		seg.rotation.x = float(i) * curve
		off += Vector3(0, -seg_h * 0.98, -sin(float(i) * curve) * seg_h * 0.9)
	# 底板
	_bx(node, off + Vector3(0, -seg_h * 0.5, 0), Vector3(seg_w * 0.98, 0.008, seg_d * 1.05), mat)

# ---------------------------------------------------------------- 各枪模型
## 手枪（suppressed = 加消音器）
static func _build_pistol(root: Node3D, m: Dictionary, suppressed: bool) -> void:
	var steel: Material = m["steel"]
	var steel_l: Material = m["steel_l"]
	var dark: Material = m["dark"]
	var poly: Material = m["poly"]

	# 套筒
	_rb(root, Vector3(0, 0.032, -0.042), Vector3(0.030, 0.038, 0.186), steel, 0.26)
	_bx(root, Vector3(0, 0.052, -0.060), Vector3(0.012, 0.005, 0.130), steel_l)
	# 后段防滑纹
	for i in 5:
		_bx(root, Vector3(0, 0.032, 0.008 + float(i) * 0.011), Vector3(0.0315, 0.026, 0.0035), dark)
	# 抛壳口 / 前后准星
	_bx(root, Vector3(0.0135, 0.038, -0.012), Vector3(0.005, 0.012, 0.042), dark)
	_bx(root, Vector3(0, 0.0555, -0.120), Vector3(0.005, 0.008, 0.007), dark)
	_bx(root, Vector3(-0.0065, 0.0555, 0.030), Vector3(0.006, 0.008, 0.006), dark)
	_bx(root, Vector3(0.0065, 0.0555, 0.030), Vector3(0.006, 0.008, 0.006), dark)
	# 枪管
	_cy(root, Vector3(0, 0.032, -0.142), 0.0085, 0.0085, 0.020, dark, "z")

	if suppressed:
		_cy(root, Vector3(0, 0.032, -0.160), 0.0110, 0.0110, 0.014, steel_l, "z")
		_cy(root, Vector3(0, 0.032, -0.226), 0.0190, 0.0190, 0.116, dark, "z")
		for i in 3:
			_tor(root, Vector3(0, 0.032, -0.186 - float(i) * 0.038), 0.0190, 0.0205, steel, "z")
		_cy(root, Vector3(0, 0.032, -0.286), 0.0175, 0.0175, 0.008, steel, "z")
	else:
		_cy(root, Vector3(0, 0.032, -0.154), 0.0105, 0.0105, 0.007, steel_l, "z")

	# 套筒座 / 导轨
	_rb(root, Vector3(0, -0.006, -0.028), Vector3(0.027, 0.030, 0.156), poly, 0.30)
	_bx(root, Vector3(0, -0.024, -0.078), Vector3(0.022, 0.008, 0.056), poly)
	for i in 3:
		_bx(root, Vector3(0, -0.029, -0.100 + float(i) * 0.020), Vector3(0.021, 0.004, 0.006), dark)

	# 扳机护圈 / 扳机 / 击锤
	_guard(root, Vector3(0, -0.026, -0.012), 0.013, 0.005, poly)
	_bx(root, Vector3(0, -0.030, -0.010), Vector3(0.006, 0.017, 0.005), dark)
	var hammer := _bx(root, Vector3(0, 0.030, 0.048), Vector3(0.010, 0.017, 0.008), dark)
	hammer.rotation.x = 0.35

	# 握把（整体带后倾角，贴片和底板跟着走）
	_rb(root, Vector3(0, -0.014, 0.020), Vector3(0.028, 0.028, 0.034), poly, 0.42)
	var grip := Node3D.new()
	grip.position = Vector3(0, -0.012, 0.046)
	grip.rotation.x = -0.22
	root.add_child(grip)
	_rb(grip, Vector3(0, -0.046, 0), Vector3(0.029, 0.086, 0.050), poly, 0.36)
	_rb(grip, Vector3(0, -0.046, 0.025), Vector3(0.026, 0.080, 0.012), poly, 0.5)
	for sx in [-1.0, 1.0]:
		_bx(grip, Vector3(sx * 0.0155, -0.046, 0), Vector3(0.003, 0.062, 0.038), dark)
	_bx(grip, Vector3(0, -0.090, 0.002), Vector3(0.030, 0.007, 0.048), dark)
	# 套筒释放杆 / 分解杆
	_bx(root, Vector3(-0.015, -0.004, 0.004), Vector3(0.003, 0.006, 0.030), steel_l)
	_cy(root, Vector3(0.0145, -0.006, -0.020), 0.005, 0.005, 0.004, steel_l, "x")

## MP-5 冲锋枪
static func _build_smg(root: Node3D, m: Dictionary) -> void:
	var steel: Material = m["steel"]
	var steel_l: Material = m["steel_l"]
	var dark: Material = m["dark"]
	var poly: Material = m["poly"]

	_rb(root, Vector3(0, 0.020, -0.010), Vector3(0.048, 0.070, 0.270), steel, 0.26)
	_rb(root, Vector3(0, 0.058, -0.020), Vector3(0.040, 0.026, 0.245), dark, 0.34)
	# 左侧拉机柄套管 + 拉机柄
	_cy(root, Vector3(-0.020, 0.060, -0.190), 0.0115, 0.0115, 0.150, dark, "z")
	_cy(root, Vector3(-0.031, 0.060, -0.190), 0.007, 0.007, 0.024, steel_l, "x")
	_sph(root, Vector3(-0.043, 0.060, -0.190), 0.010, steel_l)
	# 护木
	_rb(root, Vector3(0, 0.006, -0.190), Vector3(0.044, 0.050, 0.140), poly, 0.30)
	for i in 3:
		for sx in [-1.0, 1.0]:
			_bx(root, Vector3(sx * 0.0225, 0.006, -0.230 + float(i) * 0.040), Vector3(0.002, 0.030, 0.006), dark)
	# 枪管护套 / 枪管 / 枪口
	_cy(root, Vector3(0, 0.036, -0.268), 0.018, 0.018, 0.095, steel, "z")
	_cy(root, Vector3(0, 0.036, -0.335), 0.0095, 0.0095, 0.060, dark, "z")
	_cy(root, Vector3(0, 0.036, -0.368), 0.0125, 0.0125, 0.010, steel_l, "z")
	# 环形照门 + 准星座
	_tor(root, Vector3(0, 0.082, -0.302), 0.0075, 0.0125, steel, "z")
	_bx(root, Vector3(0, 0.062, -0.302), Vector3(0.018, 0.020, 0.014), steel)
	_cy(root, Vector3(0, 0.083, 0.052), 0.012, 0.012, 0.024, dark, "x")
	_bx(root, Vector3(0, 0.092, 0.052), Vector3(0.003, 0.008, 0.012), steel_l)
	# 弹匣（略前弯）
	_mag(root, Vector3(0, -0.022, -0.012), 0.028, 0.050, 0.042, 3, dark, 0.10)
	# 握把
	var grip := Node3D.new()
	grip.position = Vector3(0, -0.020, 0.078)
	grip.rotation.x = -0.18
	root.add_child(grip)
	_rb(grip, Vector3(0, -0.048, 0), Vector3(0.030, 0.082, 0.048), poly, 0.36)
	for sx in [-1.0, 1.0]:
		_bx(grip, Vector3(sx * 0.016, -0.048, 0), Vector3(0.003, 0.058, 0.036), dark)
	_bx(grip, Vector3(0, -0.088, 0), Vector3(0.031, 0.006, 0.046), dark)
	# 扳机组
	_guard(root, Vector3(0, -0.024, 0.024), 0.014, 0.005, poly)
	_bx(root, Vector3(0, -0.026, 0.020), Vector3(0.006, 0.016, 0.005), dark)
	# 伸缩托
	for sx2 in [-1.0, 1.0]:
		_cy(root, Vector3(sx2 * 0.017, 0.030, 0.175), 0.006, 0.006, 0.150, dark, "z")
	_rb(root, Vector3(0, 0.030, 0.252), Vector3(0.040, 0.058, 0.018), poly, 0.30)
	_bx(root, Vector3(0, 0.056, 0.190), Vector3(0.030, 0.010, 0.090), poly)
	_tor(root, Vector3(-0.026, 0.020, 0.200), 0.006, 0.010, steel_l, "x")

## 泵动霰弹枪
static func _build_shotgun(root: Node3D, m: Dictionary) -> void:
	var steel: Material = m["steel"]
	var steel_l: Material = m["steel_l"]
	var dark: Material = m["dark"]
	var wood: Material = m["wood"]
	var wood_d: Material = m["wood_d"]
	var brass: Material = m["brass"]
	var red: Material = m["red"]
	var rubber: Material = m["rubber"]

	_rb(root, Vector3(0, 0.015, 0.030), Vector3(0.042, 0.078, 0.190), steel, 0.26)
	_bx(root, Vector3(0.0205, 0.020, 0.012), Vector3(0.004, 0.026, 0.070), dark)
	# 枪管 + 弹仓管
	_cy(root, Vector3(0, 0.040, -0.310), 0.0135, 0.0135, 0.520, steel, "z")
	_cy(root, Vector3(0, 0.008, -0.270), 0.0115, 0.0115, 0.470, dark, "z")
	_cy(root, Vector3(0, 0.040, -0.572), 0.0145, 0.0145, 0.012, steel_l, "z")
	_bx(root, Vector3(0, 0.024, -0.400), Vector3(0.032, 0.054, 0.014), dark)
	_sph(root, Vector3(0, 0.058, -0.560), 0.0045, brass)
	# 泵动护木（带防滑棱）
	_rb(root, Vector3(0, 0.008, -0.190), Vector3(0.046, 0.044, 0.150), wood_d, 0.32)
	for i in 4:
		_bx(root, Vector3(0, -0.004 + float(i) * 0.010, -0.190), Vector3(0.047, 0.004, 0.140), wood)
	# 枪托（托颈 + 托身 + 抵肩垫）
	_stock(root, 0.096, 0.302, 0.038, 0.048, 0.084, 0.038, wood, 4)
	_bx(root, Vector3(0, 0.046, 0.240), Vector3(0.032, 0.012, 0.110), wood_d)
	_rb(root, Vector3(0, -0.004, 0.306), Vector3(0.040, 0.088, 0.014), rubber, 0.5)
	# 握把 / 扳机
	var grip := Node3D.new()
	grip.position = Vector3(0, -0.022, 0.086)
	grip.rotation.x = -0.24
	root.add_child(grip)
	_rb(grip, Vector3(0, -0.044, 0), Vector3(0.030, 0.078, 0.046), wood_d, 0.36)
	_guard(root, Vector3(0, -0.028, 0.026), 0.015, 0.005, dark)
	_bx(root, Vector3(0, -0.030, 0.022), Vector3(0.006, 0.016, 0.005), steel_l)
	# 侧面弹架（4 发备用弹）
	for i in 4:
		_cy(root, Vector3(-0.0255, 0.018, -0.008 + float(i) * 0.022), 0.0062, 0.0062, 0.028, red, "z")
		_cy(root, Vector3(-0.0255, 0.018, -0.024 + float(i) * 0.022), 0.0066, 0.0066, 0.008, brass, "z")

## AK 突击步枪
static func _build_rifle(root: Node3D, m: Dictionary) -> void:
	var steel: Material = m["steel"]
	var steel_l: Material = m["steel_l"]
	var dark: Material = m["dark"]
	var wood: Material = m["wood"]
	var wood_d: Material = m["wood_d"]

	# 机匣 / 上盖 / 照门座
	_rb(root, Vector3(0, 0.005, 0.015), Vector3(0.044, 0.072, 0.250), dark, 0.24)
	_rb(root, Vector3(0, 0.048, 0.020), Vector3(0.038, 0.026, 0.210), steel, 0.42)
	_bx(root, Vector3(0, 0.064, -0.072), Vector3(0.030, 0.020, 0.042), steel)
	_bx(root, Vector3(0, 0.076, -0.072), Vector3(0.013, 0.006, 0.030), dark)
	# 上护木 / 导气管 / 下护木
	_rb(root, Vector3(0, 0.052, -0.185), Vector3(0.036, 0.030, 0.140), wood, 0.40)
	_cy(root, Vector3(0, 0.062, -0.238), 0.010, 0.010, 0.120, steel, "z")
	_rb(root, Vector3(0, 0.010, -0.190), Vector3(0.044, 0.048, 0.150), wood, 0.36)
	for sx in [-1.0, 1.0]:
		_bx(root, Vector3(sx * 0.023, 0.010, -0.195), Vector3(0.002, 0.020, 0.120), wood_d)
	# 导气箍
	var gas := _bx(root, Vector3(0, 0.048, -0.300), Vector3(0.034, 0.058, 0.030), steel)
	gas.rotation.x = 0.10
	# 枪管 / 准星座 / 消焰器
	_cy(root, Vector3(0, 0.032, -0.352), 0.0090, 0.0090, 0.200, dark, "z")
	_bx(root, Vector3(0, 0.042, -0.398), Vector3(0.028, 0.050, 0.022), steel)
	for sx2 in [-1.0, 1.0]:
		_bx(root, Vector3(sx2 * 0.010, 0.072, -0.398), Vector3(0.006, 0.020, 0.014), steel)
	_bx(root, Vector3(0, 0.080, -0.398), Vector3(0.004, 0.012, 0.006), dark)
	_cy(root, Vector3(0, 0.032, -0.468), 0.0140, 0.0130, 0.050, steel_l, "z")
	for i in 2:
		_bx(root, Vector3(0, 0.032, -0.480 + float(i) * 0.022), Vector3(0.030, 0.006, 0.008), dark)
	# 弯弹匣
	_mag(root, Vector3(0, -0.030, 0.000), 0.028, 0.048, 0.045, 3, dark, 0.13)
	# 握把
	var grip := Node3D.new()
	grip.position = Vector3(0, -0.022, 0.086)
	grip.rotation.x = -0.28
	root.add_child(grip)
	_rb(grip, Vector3(0, -0.048, 0), Vector3(0.030, 0.080, 0.046), wood_d, 0.36)
	_bx(grip, Vector3(0, -0.088, 0), Vector3(0.031, 0.006, 0.044), dark)
	# 扳机组
	_guard(root, Vector3(0, -0.026, 0.026), 0.015, 0.005, dark)
	_bx(root, Vector3(0, -0.028, 0.022), Vector3(0.006, 0.016, 0.005), steel_l)
	# 枪托（托颈 + 托身 + 托底板）
	_stock(root, 0.100, 0.318, 0.040, 0.050, 0.096, 0.036, wood, 4)
	_bx(root, Vector3(0, -0.008, 0.322), Vector3(0.040, 0.098, 0.008), dark)
	# 快慢机 / 拉机柄 / 背带环
	_bx(root, Vector3(0.0235, 0.030, 0.010), Vector3(0.004, 0.008, 0.130), steel_l)
	_bx(root, Vector3(0.024, 0.050, 0.062), Vector3(0.006, 0.010, 0.020), steel)
	_tor(root, Vector3(-0.026, 0.010, 0.190), 0.006, 0.010, steel_l, "x")

## M-40 精确步枪
static func _build_sniper(root: Node3D, m: Dictionary) -> void:
	var steel: Material = m["steel"]
	var steel_l: Material = m["steel_l"]
	var dark: Material = m["dark"]
	var glass: Material = m["glass"]
	var rubber: Material = m["rubber"]
	var poly: Material = m["poly"]

	# 机匣 / 枪管 / 枪口制退器
	_rb(root, Vector3(0, 0.010, 0.000), Vector3(0.040, 0.068, 0.240), dark, 0.24)
	_cy(root, Vector3(0, 0.034, -0.375), 0.0160, 0.0110, 0.570, steel, "z")
	_cy(root, Vector3(0, 0.034, -0.690), 0.0185, 0.0170, 0.058, dark, "z")
	for i in 3:
		_bx(root, Vector3(0, 0.034, -0.700 + float(i) * 0.018), Vector3(0.038, 0.008, 0.008), steel)
	# 枪机 + 拉机柄
	_cy(root, Vector3(0.018, 0.046, 0.055), 0.010, 0.010, 0.060, steel_l, "x")
	_cy(root, Vector3(0.058, 0.032, 0.070), 0.005, 0.005, 0.040, steel_l, "z")
	_sph(root, Vector3(0.058, 0.032, 0.090), 0.013, steel_l)
	# 瞄准镜：底座 / 镜环 / 镜身 / 物镜 / 目镜 / 调节旋钮
	_bx(root, Vector3(0, 0.062, -0.020), Vector3(0.022, 0.012, 0.200), dark)
	_tor(root, Vector3(0, 0.086, -0.072), 0.0185, 0.0240, dark, "z")
	_tor(root, Vector3(0, 0.086, 0.042), 0.0185, 0.0240, dark, "z")
	_cy(root, Vector3(0, 0.086, -0.012), 0.0185, 0.0185, 0.240, dark, "z")
	_cy(root, Vector3(0, 0.086, -0.168), 0.0200, 0.0300, 0.055, dark, "z")
	_cy(root, Vector3(0, 0.086, -0.200), 0.0310, 0.0310, 0.012, steel, "z")
	_cy(root, Vector3(0, 0.086, -0.206), 0.0270, 0.0270, 0.004, glass, "z")
	_cy(root, Vector3(0, 0.086, 0.118), 0.0240, 0.0200, 0.050, dark, "z")
	_cy(root, Vector3(0, 0.086, 0.145), 0.0245, 0.0245, 0.008, steel, "z")
	_cy(root, Vector3(0, 0.086, 0.150), 0.0210, 0.0210, 0.004, glass, "z")
	_cy(root, Vector3(0, 0.112, -0.012), 0.0110, 0.0110, 0.024, steel, "y")
	_cy(root, Vector3(0.026, 0.086, -0.012), 0.0110, 0.0110, 0.022, steel, "x")
	# 枪托：托颈 / 托身 / 贴腮板 / 抵肩垫
	_stock(root, 0.088, 0.320, 0.046, 0.060, 0.104, 0.040, dark, 4)
	_bx(root, Vector3(0, 0.056, 0.232), Vector3(0.030, 0.018, 0.100), poly)
	_rb(root, Vector3(0, -0.006, 0.325), Vector3(0.041, 0.106, 0.014), rubber, 0.5)
	# 握把 / 扳机组 / 弹仓
	var grip := Node3D.new()
	grip.position = Vector3(0, -0.020, 0.104)
	grip.rotation.x = -0.16
	root.add_child(grip)
	_rb(grip, Vector3(0, -0.044, 0), Vector3(0.030, 0.076, 0.046), dark, 0.36)
	_guard(root, Vector3(0, -0.026, 0.042), 0.015, 0.005, dark)
	_bx(root, Vector3(0, -0.028, 0.038), Vector3(0.006, 0.016, 0.005), steel_l)
	_bx(root, Vector3(0, -0.030, 0.008), Vector3(0.026, 0.026, 0.060), dark)
	# 两脚架
	_bx(root, Vector3(0, -0.012, -0.300), Vector3(0.024, 0.014, 0.030), dark)
	for sx in [-1.0, 1.0]:
		var leg := _cy(root, Vector3(sx * 0.026, -0.067, -0.300), 0.0045, 0.0045, 0.168, steel_l, "y")
		leg.rotation.z = sx * 0.22
		leg.rotation.x = 0.26
		_bx(root, Vector3(sx * 0.045, -0.150, -0.322), Vector3(0.014, 0.008, 0.022), dark)

## M134 加特林
static func _build_minigun(root: Node3D, m: Dictionary) -> void:
	var steel: Material = m["steel"]
	var steel_l: Material = m["steel_l"]
	var dark: Material = m["dark"]
	var brass: Material = m["brass"]
	var poly: Material = m["poly"]

	# 六根枪管 + 前后固定环 + 枪口箍
	for i in 6:
		var a := TAU * float(i) / 6.0
		_cy(root, Vector3(cos(a) * 0.040, sin(a) * 0.040, -0.300), 0.0075, 0.0075, 0.420, steel_l, "z")
	_cy(root, Vector3(0, 0, -0.150), 0.050, 0.050, 0.012, dark, "z")
	_cy(root, Vector3(0, 0, -0.430), 0.048, 0.048, 0.012, dark, "z")
	_cy(root, Vector3(0, 0, -0.516), 0.052, 0.052, 0.016, dark, "z")
	_tor(root, Vector3(0, 0, -0.516), 0.030, 0.052, steel, "z")
	# 旋转体
	_cy(root, Vector3(0, 0, -0.020), 0.078, 0.082, 0.180, steel, "z")
	for i in 3:
		_tor(root, Vector3(0, 0, -0.090 + float(i) * 0.060), 0.078, 0.086, dark, "z")
	# 机匣 / 尾盖
	_rb(root, Vector3(0, 0, 0.115), Vector3(0.130, 0.120, 0.135), dark, 0.28)
	_cy(root, Vector3(0, 0, 0.186), 0.062, 0.062, 0.042, dark, "z")
	# 握把 / 扳机
	_bx(root, Vector3(-0.078, -0.030, 0.130), Vector3(0.020, 0.070, 0.026), poly)
	_bx(root, Vector3(0.078, -0.030, 0.130), Vector3(0.020, 0.070, 0.026), poly)
	_bx(root, Vector3(0, -0.062, 0.080), Vector3(0.060, 0.016, 0.020), dark)
	# 供弹槽 + 弹箱（露出弹链）
	var chute := _bx(root, Vector3(0.086, 0.036, 0.070), Vector3(0.060, 0.064, 0.120), dark)
	chute.rotation.y = 0.28
	_rb(root, Vector3(0.130, -0.030, 0.140), Vector3(0.095, 0.130, 0.160), poly, 0.25)
	_rb(root, Vector3(0.130, 0.040, 0.140), Vector3(0.100, 0.020, 0.165), steel_l, 0.3)
	for i in 4:
		_cy(root, Vector3(0.104 + float(i) * 0.014, 0.056, 0.140 - 0.050 + float(i) * 0.030), 0.0075, 0.0075, 0.030, brass, "y")
	# 挂架
	_bx(root, Vector3(0, -0.085, 0.060), Vector3(0.055, 0.050, 0.140), dark)
	_cy(root, Vector3(0, -0.100, 0.060), 0.012, 0.012, 0.090, steel, "x")

## RPG-7 火箭筒（发射管沿 -Z，原点在握把上方）
static func _build_rpg(root: Node3D, m: Dictionary) -> void:
	var steel: Material = m["steel"]
	var steel_l: Material = m["steel_l"]
	var dark: Material = m["dark"]
	var poly: Material = m["poly"]
	var wood: Material = m["wood_d"]
	var red: Material = m["red"]

	# 发射管 + 前喇叭口 + 后喷口
	_cy(root, Vector3(0, 0.03, -0.10), 0.045, 0.045, 0.86, steel, "z")
	_cy(root, Vector3(0, 0.03, -0.52), 0.058, 0.046, 0.10, steel_l, "z")
	_cy(root, Vector3(0, 0.03, 0.31), 0.052, 0.062, 0.14, steel_l, "z")
	_cy(root, Vector3(0, 0.03, 0.378), 0.066, 0.054, 0.04, dark, "z")
	# 隔热木护木
	_rb(root, Vector3(0, 0.005, -0.16), Vector3(0.086, 0.076, 0.30), wood, 0.35)
	for i in 3:
		_cy(root, Vector3(0, 0.005, -0.26 + float(i) * 0.09), 0.052, 0.052, 0.03, dark, "z")
	# 握把 / 前握把 / 扳机
	var grip := Node3D.new()
	grip.position = Vector3(0, -0.02, 0.02)
	grip.rotation.x = -0.16
	root.add_child(grip)
	_rb(grip, Vector3(0, -0.055, 0), Vector3(0.032, 0.105, 0.05), poly, 0.36)
	_bx(grip, Vector3(0, -0.106, 0.005), Vector3(0.033, 0.008, 0.048), dark)
	_bx(root, Vector3(0, -0.012, -0.20), Vector3(0.028, 0.09, 0.042), poly)
	_guard(root, Vector3(0, -0.03, 0.12), 0.016, 0.005, dark)
	_bx(root, Vector3(0, -0.032, 0.116), Vector3(0.006, 0.018, 0.005), steel_l)
	# 光学瞄具
	_bx(root, Vector3(-0.055, 0.088, -0.02), Vector3(0.03, 0.03, 0.16), dark)
	_cy(root, Vector3(-0.055, 0.10, -0.10), 0.018, 0.018, 0.03, steel_l, "z")
	# 已装填的弹头：锥形战斗部 + 引信
	_cy(root, Vector3(0, 0.03, -0.63), 0.062, 0.0, 0.17, steel_l, "z")
	_cy(root, Vector3(0, 0.03, -0.725), 0.020, 0.020, 0.03, red, "z")
	# 背带环
	_tor(root, Vector3(0, 0.03, 0.12), 0.006, 0.010, dark, "x")

## M67 手雷
static func _build_grenade(root: Node3D, m: Dictionary) -> void:
	var olive := _mat(Color(0.24, 0.28, 0.16), 0.72, 0.08)
	var dark: Material = m["dark"]
	var steel_l: Material = m["steel_l"]
	_sph(root, Vector3(0, 0, 0), 0.058, olive, Vector3(0.85, 1.05, 0.85))
	_bx(root, Vector3(0, 0.062, 0), Vector3(0.032, 0.032, 0.032), dark)
	_bx(root, Vector3(0, 0.028, 0.055), Vector3(0.024, 0.09, 0.008), steel_l)
	_tor(root, Vector3(0.03, 0.058, 0.03), 0.008, 0.013, steel_l, "x")

# ---------------------------------------------------------------- 对外接口
## 枪械模型（真实尺度，枪身沿 -Z 指向枪口，原点在机匣/握把交界）
static func build_model(kind: String, scale := 1.0) -> Node3D:
	var root := Node3D.new()
	root.scale = Vector3.ONE * scale
	var m := _mats()
	match kind:
		"pistol":
			_build_pistol(root, m, false)
		"pistol_sd":
			_build_pistol(root, m, true)
		"smg":
			_build_smg(root, m)
		"shotgun":
			_build_shotgun(root, m)
		"rifle":
			_build_rifle(root, m)
		"sniper":
			_build_sniper(root, m)
		"minigun":
			_build_minigun(root, m)
		"rpg":
			_build_rpg(root, m)
		"grenade":
			_build_grenade(root, m)
		_:
			_build_pistol(root, m, false)
	return root

## 枪口在模型局部空间的位置（枪身沿 -Z）
static func muzzle_local(kind: String) -> Vector3:
	match kind:
		"pistol":
			return Vector3(0.0, 0.032, -0.160)
		"pistol_sd":
			return Vector3(0.0, 0.032, -0.292)
		"smg":
			return Vector3(0.0, 0.036, -0.375)
		"shotgun":
			return Vector3(0.0, 0.040, -0.582)
		"rifle":
			return Vector3(0.0, 0.032, -0.500)
		"sniper":
			return Vector3(0.0, 0.034, -0.726)
		"minigun":
			return Vector3(0.0, 0.0, -0.530)
		"rpg":
			return Vector3(0.0, 0.03, -0.99)
		"grenade":
			return Vector3(0.0, 0.0, -0.05)
	return Vector3(0, 0, -0.2)

## 弹匣 / 备弹容量（用于商店文案）
static func ammo_line(d: Dictionary) -> String:
	return "%d / 发" % int(d["mag"])

# ---------------------------------------------------------------- 握持点
## 第一人称的手与第三人称角色的手共用同一张表，保证「拿枪的位置」只有一处定义。
##   grip    : 右手掌心（枪模型局部空间，原点在机匣 / 握把交界，-Z 指向枪口）
##   support : 左手托点（护木 / 前握把中心），null = 单手武器
##   tilt    : 握把相对枪身轴线的后倾角（弧度），手的朝向要跟着它歪
const HANDS := {
	"pistol":    {"grip": Vector3(0.0, -0.048, 0.046),  "support": null,                     "tilt": -0.22},
	"pistol_sd": {"grip": Vector3(0.0, -0.048, 0.046),  "support": null,                     "tilt": -0.22},
	"smg":       {"grip": Vector3(0.0, -0.058, 0.078),  "support": Vector3(0.0, 0.006, -0.190),   "tilt": -0.18},
	"rifle":     {"grip": Vector3(0.0, -0.062, 0.086),  "support": Vector3(0.0, 0.010, -0.190),   "tilt": -0.28},
	"shotgun":   {"grip": Vector3(0.0, -0.060, 0.086),  "support": Vector3(0.0, 0.008, -0.190),   "tilt": -0.24},
	"sniper":    {"grip": Vector3(0.0, -0.060, 0.104),  "support": Vector3(0.0, 0.030, -0.240),   "tilt": -0.16},
	"minigun":   {"grip": Vector3(0.078, -0.030, 0.130), "support": Vector3(-0.078, -0.030, 0.130), "tilt": 0.0},
	"rpg":       {"grip": Vector3(0.0, -0.070, 0.020),  "support": Vector3(0.0, 0.005, -0.160),   "tilt": -0.16},
	"grenade":   {"grip": Vector3(0.0, -0.052, 0.010),  "support": null,                     "tilt": 0.0},
}

static func hands(kind: String) -> Dictionary:
	return HANDS.get(kind, HANDS["pistol"])
