extends RefCounted
## 车辆规格表 + 低多边形车模生成器
## 五类车：轿车 sedan / 跑车 sports / 吉普 jeep / 公交车 bus / 警车 police
## 每类车带 3~4 种现实品牌配色，车头统一朝 -Z（与 Car.gd 的行驶方向一致）
##
## 规格字段：
##   size        碰撞盒尺寸（宽, 高, 长）
##   hp          车辆耐久（子弹 / 爆炸）
##   mass        整车装备质量（kg），撞击动量结算用真实值：
##                 轿车 1500 · 跑车 1400 · 吉普 2200 · 警车 1800 · 公交 11000
##   hp_scale    乘坐时玩家生命上限倍率（吉普 2 倍，其余 1 倍）
##   crash_limit 跑车专属：累计几次超限撞击后进入即将爆炸状态
##   cam_dist / cam_height 第三人称相机距离 / 高度

## 碰撞恢复系数：0 = 完全非弹性（撞完一起走），1 = 完全弹性（弹开）
## 0.15 是真实轿车正面碰撞的实测值：动能大部分被车体溃缩吃掉，撞后两车分离很小。
## 不再对速度做人为封顶 —— 冲量由真实质量和接近速度决定，动量守恒天然限制结果。
const CRASH_E := 0.15

static var _specs: Dictionary = {}

## 一维碰撞冲量（沿单位法线 nh，由对方指向本车）
##   j = (1+e)·v_接近 / (1/m1 + 1/m2)
## 本车速度变化 +nh·j/m1，对方 -nh·j/m2，两边动量变化大小相等方向相反
static func crash_impulse(m1: float, v1: Vector3, m2: float, v2: Vector3,
		nh: Vector3, e := CRASH_E) -> float:
	var v1f := Vector3(v1.x, 0.0, v1.z)
	var v2f := Vector3(v2.x, 0.0, v2.z)
	var closing := (v2f - v1f).dot(nh)
	if closing <= 0.0 or m1 <= 0.0 or m2 <= 0.0:
		return 0.0
	var m_red := 1.0 / (1.0 / m1 + 1.0 / m2)
	# 真·一维冲量：不封顶。质量差的物理后果由 m_red 自然给出
	# （公交撞轿车，轿车拿到大 dv；轿车撞公交，轿车自己被弹回）。
	return (1.0 + e) * closing * m_red

static func specs() -> Dictionary:
	if _specs.is_empty():
		_build_specs()
	return _specs

static func spec(kind: String) -> Dictionary:
	var all := specs()
	return all.get(kind, all["sedan"])

static func brand(kind: String, idx: int) -> Dictionary:
	var arr: Array = spec(kind)["brands"]
	return arr[posmod(idx, arr.size())]

static func brand_count(kind: String) -> int:
	var arr: Array = spec(kind)["brands"]
	return arr.size()

static func label(kind: String) -> String:
	return str(spec(kind)["label"])

## "跑车 · 法拉利 488 GTB"
static func display_name(kind: String, idx: int) -> String:
	var b := brand(kind, idx)
	return "%s · %s" % [label(kind), str(b["name"])]

static func _build_specs() -> void:
	_specs = {
		"sedan": {
			"label": "轿车",
			"size": Vector3(1.86, 1.45, 4.4),
			"hp": 680.0,
			"mass": 1500.0,
			"hp_scale": 1.0,
			"crash_limit": 0,
			"max_speed": 24.0,
			"max_reverse": 8.0,
			"accel": 10.0,
			"brake": 20.0,
			"friction": 5.0,
			"cam_dist": 8.4,
			"cam_height": 3.7,
			"engine_pitch": 0.8,
			"brands": [
				{"name": "丰田 卡罗拉", "paint": Color(0.88, 0.89, 0.90), "accent": Color(0.60, 0.62, 0.65)},
				{"name": "大众 帕萨特", "paint": Color(0.10, 0.16, 0.30), "accent": Color(0.74, 0.76, 0.80)},
				{"name": "本田 雅阁", "paint": Color(0.54, 0.57, 0.61), "accent": Color(0.80, 0.82, 0.85)},
				{"name": "比亚迪 秦 PLUS", "paint": Color(0.52, 0.12, 0.14), "accent": Color(0.82, 0.84, 0.86)},
			],
		},
		"sports": {
			"label": "跑车",
			"size": Vector3(2.00, 1.15, 4.5),
			"hp": 520.0,
			"mass": 1400.0,
			"hp_scale": 1.0,
			"crash_limit": 2,
			"max_speed": 40.0,
			"max_reverse": 9.0,
			"accel": 17.0,
			"brake": 24.0,
			"friction": 6.0,
			"cam_dist": 9.2,
			"cam_height": 3.3,
			"engine_pitch": 1.0,
			"brands": [
				{"name": "法拉利 488 GTB", "paint": Color(0.83, 0.09, 0.07), "accent": Color(0.09, 0.09, 0.10)},
				{"name": "保时捷 911 GT3", "paint": Color(0.94, 0.74, 0.08), "accent": Color(0.10, 0.10, 0.11)},
				{"name": "兰博基尼 Huracán", "paint": Color(0.55, 0.84, 0.16), "accent": Color(0.08, 0.08, 0.09)},
				{"name": "日产 GT-R", "paint": Color(0.60, 0.63, 0.68), "accent": Color(0.12, 0.13, 0.15)},
			],
		},
		"jeep": {
			"label": "吉普车",
			"size": Vector3(2.05, 1.98, 4.95),
			"hp": 900.0,
			"mass": 2200.0,
			"hp_scale": 2.0,
			"crash_limit": 0,
			"max_speed": 24.0,
			"max_reverse": 8.0,
			"accel": 11.0,
			"brake": 20.0,
			"friction": 5.0,
			"cam_dist": 9.0,
			"cam_height": 4.2,
			"engine_pitch": 0.7,
			"brands": [
				{"name": "Jeep 牧马人", "paint": Color(0.38, 0.47, 0.30), "accent": Color(0.13, 0.14, 0.13)},
				{"name": "路虎 卫士", "paint": Color(0.86, 0.84, 0.78), "accent": Color(0.16, 0.17, 0.17)},
				{"name": "奔驰 G 级", "paint": Color(0.09, 0.09, 0.10), "accent": Color(0.76, 0.78, 0.81)},
			],
		},
		"bus": {
			"label": "公交车",
			"size": Vector3(2.50, 3.25, 11.0),
			"hp": 1700.0,
			"mass": 11000.0,
			"hp_scale": 1.0,
			"crash_limit": 0,
			"max_speed": 16.0,
			"max_reverse": 5.0,
			"accel": 5.5,
			"brake": 12.0,
			"friction": 4.0,
			"cam_dist": 15.5,
			"cam_height": 6.4,
			"engine_pitch": 0.5,
			"brands": [
				{"name": "宇通 ZK6120", "paint": Color(0.90, 0.92, 0.94), "accent": Color(0.09, 0.36, 0.68)},
				{"name": "比亚迪 K9", "paint": Color(0.87, 0.93, 0.89), "accent": Color(0.05, 0.55, 0.30)},
				{"name": "申沃 SWB6120", "paint": Color(0.94, 0.92, 0.88), "accent": Color(0.72, 0.18, 0.16)},
			],
		},
		"police": {
			"label": "警车",
			"size": Vector3(1.90, 1.55, 4.45),
			"hp": 780.0,
			"mass": 1800.0,
			"hp_scale": 1.0,
			"crash_limit": 0,
			"max_speed": 26.0,
			"max_reverse": 8.0,
			"accel": 12.0,
			"brake": 22.0,
			"friction": 5.0,
			"cam_dist": 8.4,
			"cam_height": 3.7,
			"engine_pitch": 0.85,
			"brands": [
				{"name": "警用巡逻车", "paint": Color(0.90, 0.91, 0.93), "accent": Color(0.06, 0.16, 0.44)},
			],
		},
	}

# ================================================================ 材质
## 材质按 (颜色, 金属度, 粗糙度) 共享：一台车原来要新建 7 个材质，全城 100 多台
## 车就是 700 个互不相同的材质实例，渲染器每次换材质都要重设一次状态。
## 品牌色一共就那么几种，缓存后全城只剩几十个材质。
static var _mat_cache: Dictionary = {}
static var _emi_cache: Dictionary = {}

static func _mat(c: Color, metallic: float, roughness: float) -> StandardMaterial3D:
	var key := "%s|%.2f|%.2f" % [c.to_html(), metallic, roughness]
	var hit = _mat_cache.get(key)
	if hit != null:
		return hit
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.metallic = metallic
	m.roughness = roughness
	_mat_cache[key] = m
	return m

static func _emissive(c: Color, energy: float) -> StandardMaterial3D:
	var key := "%s|%.2f" % [c.to_html(), energy]
	var hit = _emi_cache.get(key)
	if hit != null:
		return hit
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.emission_enabled = true
	m.emission = c
	m.emission_energy_multiplier = energy
	m.roughness = 0.3
	_emi_cache[key] = m
	return m

# ================================================================ 基础几何
static func _box(parent: Node3D, pos: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)
	return mi

static func _cyl(parent: Node3D, pos: Vector3, radius: float, height: float,
		axis: String, mat: Material, segs := 12) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = height
	cm.radial_segments = segs
	mi.mesh = cm
	mi.position = pos
	if axis == "x":
		mi.rotation.z = PI * 0.5
	elif axis == "z":
		mi.rotation.x = PI * 0.5
	mi.material_override = mat
	parent.add_child(mi)
	return mi

## 车轮：轮胎 + 轮毂（轴向 X，左右通用）
## VIS-09：加 5 根实体轮辐（合并进轮毂材质 surface，draw call 不变）
static var spokes_enabled := true

static func _wheel(parent: Node3D, pos: Vector3, radius: float, width: float,
		tire: Material, rim: Material) -> void:
	_cyl(parent, pos, radius, width, "x", tire, 14)
	_cyl(parent, pos, radius * 0.56, width + 0.02, "x", rim, 10)
	# 中心盖
	_cyl(parent, pos, radius * 0.2, width + 0.04, "x", rim, 8)
	if not spokes_enabled:
		return
	for i in 5:
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(width + 0.048, radius * 0.92, 0.055)
		mi.mesh = bm
		mi.position = pos
		mi.rotation.x = TAU * float(i) / 5.0
		mi.material_override = rim
		parent.add_child(mi)

# ================================================================ 入口
static func build(parent: Node3D, kind: String, b: Dictionary,
		head_mat: Material, tail_mat: Material) -> void:
	var paint := _mat(b["paint"], 0.55, 0.22)
	paint.metallic_specular = 0.62   # VIS-09：清漆高光更集中，车漆层次更接近真车
	var accent := _mat(b["accent"], 0.35, 0.35)
	var glass := _mat(Color(0.07, 0.11, 0.15), 0.75, 0.08)
	var dark := _mat(Color(0.05, 0.05, 0.06), 0.15, 0.88)
	var chrome := _mat(Color(0.76, 0.78, 0.82), 0.92, 0.15)
	var tire := _mat(Color(0.045, 0.045, 0.05), 0.0, 0.95)
	var rim := _mat(Color(0.70, 0.72, 0.76), 0.88, 0.28)
	var hmat: Material = head_mat if head_mat != null else _emissive(Color(1.0, 0.95, 0.8), 0.5)
	var tmat: Material = tail_mat if tail_mat != null else _emissive(Color(0.8, 0.1, 0.08), 0.5)

	match kind:
		"bus":
			_bus(parent, paint, accent, glass, dark, chrome, tire, rim, hmat, tmat)
		"sports":
			_sports(parent, paint, accent, glass, dark, chrome, tire, rim, hmat, tmat)
		"jeep":
			_jeep(parent, paint, accent, glass, dark, chrome, tire, rim, hmat, tmat)
		"police":
			_police(parent, paint, accent, glass, dark, chrome, tire, rim, hmat, tmat)
		_:
			_sedan(parent, paint, accent, glass, dark, chrome, tire, rim, hmat, tmat)
	_merge(parent)

## 把一台车的几十个零件按材质合并成一个多 surface 网格：
## 每台车的绘制批次从 60+ 降到 8 左右，全城 60 多台车能省下几千次 draw call
static func _merge(parent: Node3D) -> void:
	var parts: Array[MeshInstance3D] = []
	for ch in parent.get_children():
		var mi := ch as MeshInstance3D
		if mi != null and mi.mesh != null:
			parts.append(mi)
	if parts.size() < 2:
		return
	var tools: Array = []
	for mi2 in parts:
		var mat: Material = mi2.material_override
		var st: SurfaceTool = null
		for rec in tools:
			if rec[0] == mat:
				st = rec[1]
				break
		if st == null:
			st = SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			tools.append([mat, st])
		st.append_from(mi2.mesh, 0, mi2.transform)
		parent.remove_child(mi2)
		mi2.free()
	var am := ArrayMesh.new()
	for rec2 in tools:
		var st2: SurfaceTool = rec2[1]
		st2.set_material(rec2[0])
		st2.commit(am)
	var out := MeshInstance3D.new()
	out.name = "Body"
	out.mesh = am
	parent.add_child(out)

# ================================================================ 轿车
static func _sedan(parent: Node3D, paint: Material, accent: Material, glass: Material,
		dark: Material, chrome: Material, tire: Material, rim: Material,
		hmat: Material, tmat: Material) -> void:
	# 车身三段：下裙 / 主车身 / 引擎盖与尾箱
	_box(parent, Vector3(0.0, 0.36, 0.0), Vector3(1.72, 0.20, 4.24), dark)
	_box(parent, Vector3(0.0, 0.60, 0.0), Vector3(1.84, 0.46, 4.34), paint)
	_box(parent, Vector3(0.0, 0.86, -1.32), Vector3(1.78, 0.14, 1.62), paint)
	_box(parent, Vector3(0.0, 0.87, 1.56), Vector3(1.78, 0.16, 1.18), paint)

	# 座舱：玻璃带 + 车顶 + B 柱
	_box(parent, Vector3(0.0, 1.06, -0.06), Vector3(1.56, 0.40, 2.02), glass)
	_box(parent, Vector3(0.0, 1.30, -0.08), Vector3(1.62, 0.10, 1.92), paint)
	_box(parent, Vector3(0.0, 1.06, 0.10), Vector3(1.585, 0.41, 0.07), paint)
	_box(parent, Vector3(0.0, 1.06, -1.02), Vector3(1.585, 0.41, 0.07), paint)
	# 前后风挡（略倾斜）
	var windshield := _box(parent, Vector3(0.0, 1.05, -1.09), Vector3(1.5, 0.44, 0.05), glass)
	windshield.rotation.x = -0.42
	var rear_glass := _box(parent, Vector3(0.0, 1.06, 0.96), Vector3(1.5, 0.42, 0.05), glass)
	rear_glass.rotation.x = 0.40

	# 前后保险杠 / 格栅 / 镀铬条
	_box(parent, Vector3(0.0, 0.50, -2.19), Vector3(1.86, 0.26, 0.14), dark)
	_box(parent, Vector3(0.0, 0.50, 2.19), Vector3(1.86, 0.24, 0.12), dark)
	_box(parent, Vector3(0.0, 0.74, -2.22), Vector3(1.10, 0.18, 0.06), dark)
	_box(parent, Vector3(0.0, 0.84, -2.21), Vector3(1.42, 0.04, 0.05), chrome)
	_box(parent, Vector3(0.0, 0.44, -2.24), Vector3(0.52, 0.12, 0.03), chrome)
	_box(parent, Vector3(0.0, 0.44, 2.24), Vector3(0.52, 0.12, 0.03), chrome)

	# 车灯
	for sx in [-0.62, 0.62]:
		_box(parent, Vector3(sx, 0.80, -2.22), Vector3(0.44, 0.13, 0.07), hmat)
		_box(parent, Vector3(sx, 0.82, 2.22), Vector3(0.40, 0.14, 0.06), tmat)
	# 后视镜 / 门把手 / 侧裙
	for sx2 in [-0.96, 0.96]:
		_box(parent, Vector3(sx2, 1.00, -0.82), Vector3(0.15, 0.09, 0.13), paint)
		_box(parent, Vector3(sx2, 0.79, -0.34), Vector3(0.05, 0.04, 0.20), chrome)
		_box(parent, Vector3(sx2, 0.79, 0.52), Vector3(0.05, 0.04, 0.20), chrome)
		_box(parent, Vector3(sx2, 0.38, 0.0), Vector3(0.06, 0.14, 3.1), dark)
	# 车顶天线
	_cyl(parent, Vector3(0.0, 1.40, 0.82), 0.015, 0.28, "y", dark, 6)

	for sx3 in [-0.86, 0.86]:
		for sz in [-1.42, 1.42]:
			_wheel(parent, Vector3(sx3, 0.34, sz), 0.34, 0.26, tire, rim)

# ================================================================ 警车
static func _police(parent: Node3D, paint: Material, accent: Material, glass: Material,
		dark: Material, chrome: Material, tire: Material, rim: Material,
		hmat: Material, tmat: Material) -> void:
	_sedan(parent, paint, accent, glass, dark, chrome, tire, rim, hmat, tmat)
	# 蓝色腰线 + 车门警徽底版
	for sx in [-0.93, 0.93]:
		_box(parent, Vector3(sx, 0.62, 0.0), Vector3(0.015, 0.20, 4.30), accent)
		_box(parent, Vector3(sx, 0.66, 0.30), Vector3(0.02, 0.20, 0.52), paint)
		_box(parent, Vector3(sx, 0.66, 0.30), Vector3(0.025, 0.14, 0.10), chrome)
	# 车顶警灯：底座 + 红蓝灯罩 + 中间白色分隔
	_box(parent, Vector3(0.0, 1.36, -0.10), Vector3(1.14, 0.07, 0.32), dark)
	_box(parent, Vector3(-0.30, 1.43, -0.10), Vector3(0.46, 0.10, 0.26),
		_emissive(Color(1.0, 0.16, 0.12), 1.6))
	_box(parent, Vector3(0.30, 1.43, -0.10), Vector3(0.46, 0.10, 0.26),
		_emissive(Color(0.16, 0.34, 1.0), 1.6))
	_box(parent, Vector3(0.0, 1.43, -0.10), Vector3(0.06, 0.11, 0.27), chrome)
	# 前防撞杠
	_box(parent, Vector3(0.0, 0.62, -2.32), Vector3(1.60, 0.10, 0.08), dark)
	for sx2 in [-0.62, 0.62]:
		_box(parent, Vector3(sx2, 0.55, -2.30), Vector3(0.07, 0.34, 0.07), dark)
	# 车尾反光条
	_box(parent, Vector3(0.0, 0.62, 2.24), Vector3(1.50, 0.14, 0.04), accent)

# ================================================================ 跑车
static func _sports(parent: Node3D, paint: Material, accent: Material, glass: Material,
		dark: Material, chrome: Material, tire: Material, rim: Material,
		hmat: Material, tmat: Material) -> void:
	# 低趴楔形车身
	_box(parent, Vector3(0.0, 0.28, 0.0), Vector3(1.90, 0.10, 4.36), dark)
	_box(parent, Vector3(0.0, 0.46, 0.0), Vector3(1.94, 0.34, 4.42), paint)
	_box(parent, Vector3(0.0, 0.63, -1.44), Vector3(1.80, 0.10, 1.52), paint)
	_box(parent, Vector3(0.0, 0.62, 1.52), Vector3(1.86, 0.14, 1.24), paint)
	_box(parent, Vector3(0.0, 0.30, -2.18), Vector3(1.98, 0.06, 0.42), dark)
	_box(parent, Vector3(0.0, 0.36, 2.18), Vector3(1.78, 0.16, 0.22), dark)

	# 座舱：前倾风挡 + 小面积车顶
	var ws := _box(parent, Vector3(0.0, 0.80, -0.72), Vector3(1.46, 0.38, 0.06), glass)
	ws.rotation.x = -0.62
	_box(parent, Vector3(0.0, 0.85, 0.22), Vector3(1.44, 0.36, 1.68), glass)
	_box(parent, Vector3(0.0, 1.02, 0.30), Vector3(1.28, 0.05, 1.16), paint)
	var rw := _box(parent, Vector3(0.0, 0.80, 1.30), Vector3(1.42, 0.34, 0.06), glass)
	rw.rotation.x = 0.52

	# 侧进气口 / 侧裙
	for sx in [-0.93, 0.93]:
		_box(parent, Vector3(sx, 0.44, 0.0), Vector3(0.07, 0.12, 2.5), dark)
		_box(parent, Vector3(sx, 0.56, 0.86), Vector3(0.10, 0.20, 0.86), dark)
		_box(parent, Vector3(sx, 0.57, -0.90), Vector3(0.08, 0.12, 0.55), dark)
		_box(parent, Vector3(sx * 0.94, 0.72, -0.36), Vector3(0.12, 0.07, 0.16), paint)

	# 尾翼
	for sx2 in [-0.60, 0.60]:
		_box(parent, Vector3(sx2, 0.88, 1.98), Vector3(0.06, 0.30, 0.12), dark)
	_box(parent, Vector3(0.0, 1.03, 1.99), Vector3(1.66, 0.055, 0.34), accent)

	# 车灯：细长前灯 + 贯穿式尾灯
	for sx3 in [-0.58, 0.58]:
		var hl := _box(parent, Vector3(sx3, 0.58, -2.22), Vector3(0.52, 0.09, 0.05), hmat)
		hl.rotation.z = -0.12 * signf(sx3)
	_box(parent, Vector3(0.0, 0.72, 2.25), Vector3(1.52, 0.075, 0.04), tmat)
	_box(parent, Vector3(0.0, 0.70, 2.26), Vector3(1.70, 0.16, 0.03), dark)
	_box(parent, Vector3(0.0, 0.46, -2.22), Vector3(1.60, 0.09, 0.05), chrome)

	for sx4 in [-0.90, 0.90]:
		for sz in [-1.43, 1.44]:
			_wheel(parent, Vector3(sx4, 0.365, sz), 0.365, 0.32, tire, rim)

# ================================================================ 吉普
static func _jeep(parent: Node3D, paint: Material, accent: Material, glass: Material,
		dark: Material, chrome: Material, tire: Material, rim: Material,
		hmat: Material, tmat: Material) -> void:
	# 梯形车身：底盘 + 主车身 + 平引擎盖
	_box(parent, Vector3(0.0, 0.42, 0.0), Vector3(1.92, 0.30, 4.90), dark)
	_box(parent, Vector3(0.0, 0.90, 0.0), Vector3(1.98, 0.66, 4.86), paint)
	_box(parent, Vector3(0.0, 1.22, -1.55), Vector3(1.90, 0.12, 1.54), paint)
	_box(parent, Vector3(0.0, 1.25, -1.55), Vector3(1.30, 0.05, 1.20), dark)
	# 车厢 + 车顶
	_box(parent, Vector3(0.0, 1.50, 0.48), Vector3(1.86, 0.78, 2.56), paint)
	_box(parent, Vector3(0.0, 1.90, 0.48), Vector3(1.90, 0.10, 2.62), paint)
	# 车窗
	for sx in [-0.94, 0.94]:
		_box(parent, Vector3(sx, 1.62, 0.10), Vector3(0.035, 0.48, 1.30), glass)
		_box(parent, Vector3(sx, 1.62, 1.34), Vector3(0.035, 0.48, 1.00), glass)
		_box(parent, Vector3(sx, 1.62, 0.78), Vector3(0.045, 0.50, 0.08), paint)
	var ws2 := _box(parent, Vector3(0.0, 1.64, -0.84), Vector3(1.72, 0.50, 0.06), glass)
	ws2.rotation.x = -0.14
	_box(parent, Vector3(0.0, 1.62, 1.78), Vector3(1.70, 0.46, 0.06), glass)

	# 前脸：七孔格栅 + 圆灯 + 保险杠
	_box(parent, Vector3(0.0, 1.06, -2.46), Vector3(1.52, 0.48, 0.10), dark)
	for i in 7:
		_box(parent, Vector3(-0.54 + float(i) * 0.18, 1.06, -2.48),
			Vector3(0.07, 0.42, 0.06), paint)
	_cyl(parent, Vector3(-0.62, 1.12, -2.48), 0.155, 0.07, "z", hmat, 12)
	_cyl(parent, Vector3(0.62, 1.12, -2.48), 0.155, 0.07, "z", hmat, 12)
	for sx2 in [-0.86, 0.86]:
		_box(parent, Vector3(sx2, 1.10, -2.47), Vector3(0.14, 0.12, 0.06),
			_emissive(Color(1.0, 0.55, 0.1), 0.6))
	_box(parent, Vector3(0.0, 0.74, -2.50), Vector3(2.10, 0.26, 0.28), dark)
	_box(parent, Vector3(0.0, 0.74, 2.50), Vector3(2.05, 0.24, 0.24), dark)
	_box(parent, Vector3(0.0, 0.84, 2.53), Vector3(0.60, 0.14, 0.03), chrome)

	# 轮眉 / 侧踏板 / 门把手
	for sx3 in [-1.00, 1.00]:
		for sz in [-1.58, 1.58]:
			_box(parent, Vector3(sx3, 0.98, sz), Vector3(0.15, 0.22, 1.52), dark)
		_box(parent, Vector3(sx3, 0.50, 0.0), Vector3(0.16, 0.09, 1.86), dark)
		_box(parent, Vector3(sx3 * 0.93, 1.16, 0.18), Vector3(0.06, 0.05, 0.22), chrome)
		_box(parent, Vector3(sx3 * 0.96, 1.48, -0.70), Vector3(0.16, 0.10, 0.14), paint)

	# 车顶行李架
	for sx4 in [-0.78, 0.78]:
		_box(parent, Vector3(sx4, 2.00, 0.48), Vector3(0.07, 0.08, 2.34), dark)
	for sz2 in [-0.42, 0.42, 1.30]:
		_box(parent, Vector3(0.0, 2.00, sz2), Vector3(1.58, 0.05, 0.06), dark)

	# 后备胎
	_cyl(parent, Vector3(0.0, 1.18, 2.58), 0.40, 0.22, "z", tire, 14)
	_cyl(parent, Vector3(0.0, 1.18, 2.66), 0.22, 0.05, "z", rim, 10)

	for sx5 in [-0.97, 0.97]:
		for sz3 in [-1.58, 1.58]:
			_wheel(parent, Vector3(sx5, 0.45, sz3), 0.45, 0.34, tire, rim)

# ================================================================ 公交车
static func _bus(parent: Node3D, paint: Material, accent: Material, glass: Material,
		dark: Material, chrome: Material, tire: Material, rim: Material,
		hmat: Material, tmat: Material) -> void:
	# 车身：下半 + 窗带 + 车顶
	_box(parent, Vector3(0.0, 0.56, 0.0), Vector3(2.40, 0.52, 10.86), dark)
	_box(parent, Vector3(0.0, 1.42, 0.0), Vector3(2.46, 1.40, 10.90), paint)
	_box(parent, Vector3(0.0, 2.14, 0.10), Vector3(2.48, 0.96, 10.30), glass)
	for i in 9:
		_box(parent, Vector3(0.0, 2.14, -4.80 + float(i) * 1.20),
			Vector3(2.50, 1.00, 0.09), paint)
	_box(parent, Vector3(0.0, 2.68, 0.0), Vector3(2.46, 0.16, 10.90), paint)
	# 车顶空调 / 换气扇
	_box(parent, Vector3(0.0, 2.86, 0.0), Vector3(1.30, 0.26, 2.40), dark)
	_box(parent, Vector3(0.0, 2.80, 3.20), Vector3(0.90, 0.10, 0.90), dark)

	# 前后围板 + 风挡（围板只做到窗台高度，风挡整块露出来）
	_box(parent, Vector3(0.0, 1.17, -5.46), Vector3(2.40, 0.90, 0.08), paint)
	_box(parent, Vector3(0.0, 2.05, -5.48), Vector3(2.30, 0.86, 0.06), glass)
	_box(parent, Vector3(0.0, 1.17, 5.46), Vector3(2.40, 0.90, 0.08), paint)
	_box(parent, Vector3(0.0, 2.05, 5.48), Vector3(2.26, 0.80, 0.06), glass)
	# 前后保险杠
	_box(parent, Vector3(0.0, 0.62, -5.52), Vector3(2.48, 0.30, 0.16), dark)
	_box(parent, Vector3(0.0, 0.62, 5.52), Vector3(2.48, 0.28, 0.16), dark)
	# 路牌（发光，压在风挡上沿、探出车头一点，不是飘在车顶）
	_box(parent, Vector3(0.0, 2.57, -5.52), Vector3(1.50, 0.24, 0.05),
		_emissive(Color(1.0, 0.62, 0.16), 0.8))
	_box(parent, Vector3(0.0, 2.57, 5.52), Vector3(1.10, 0.20, 0.05),
		_emissive(Color(1.0, 0.62, 0.16), 0.5))

	# 车灯
	for sx in [-0.86, 0.86]:
		_box(parent, Vector3(sx, 0.96, -5.53), Vector3(0.36, 0.20, 0.06), hmat)
		_box(parent, Vector3(sx, 1.12, 5.53), Vector3(0.30, 0.26, 0.06), tmat)
	# 侧面品牌色腰线
	for sx2 in [-1.24, 1.24]:
		_box(parent, Vector3(sx2, 1.06, 0.0), Vector3(0.02, 0.26, 10.40), accent)
	# 右侧车门（两扇，玻璃 + 深色门框）
	_box(parent, Vector3(1.235, 1.52, -3.55), Vector3(0.02, 2.02, 1.16), dark)
	_box(parent, Vector3(1.25, 1.66, -3.55), Vector3(0.02, 1.66, 1.00), glass)
	_box(parent, Vector3(1.235, 1.52, 1.30), Vector3(0.02, 2.02, 1.16), dark)
	_box(parent, Vector3(1.25, 1.66, 1.30), Vector3(0.02, 1.66, 1.00), glass)
	# 后视镜
	_box(parent, Vector3(-1.32, 2.02, -5.10), Vector3(0.20, 0.30, 0.10), dark)
	_box(parent, Vector3(1.32, 2.02, -5.10), Vector3(0.20, 0.30, 0.10), dark)

	for sx3 in [-1.12, 1.12]:
		_wheel(parent, Vector3(sx3, 0.50, -3.70), 0.50, 0.32, tire, rim)
		_wheel(parent, Vector3(sx3, 0.50, 3.16), 0.50, 0.32, tire, rim)
		_wheel(parent, Vector3(sx3, 0.50, 4.12), 0.50, 0.32, tire, rim)
