extends Node3D
## 城市银行 · 可进入的室内场景
##
## 【本次实现】独立建筑 + 物理门洞（不是传送）+ 正门自动门 + 二层石材立面 +
##            营业厅 / 柜台 / 金库；玩家从正门可直接走进走出。
##            银行只有正门一个出入口（2026-11-21 按反馈封闭后墙员工通道，
##            否则玩家可从建筑后方直接进入金库，绕过金库门与破门流程）。
##            已接入 Main 街区生成与 Player 交互提示 / 地标距离。
##
## 【抢劫玩法扩展指南】玩法尚未实现，但下面这些已经铺好，后续接入不需要改结构：
##   1) 空间分区（局部坐标，原点=建筑中心，+z=正门方向）
##      大堂      z ∈ [ 0, +14]   中央 20×12m 完全留空 → 放人质 / 排队 / 交火掩体
##      柜台      z ≈ -1         4 个窗口，柜后员工区 z ∈ [-4.6, -1.6]
##      金库      z ∈ [-14, -6]  独立房间，圆形金库门在 z=-6；后墙为实体墙，
##                金库唯一的入口就是金库门（炸开 / open_vault 后才能进）
##      门前广场  z ∈ [14, 24]   ATM / 旗杆 / 接应车辆位置
##   2) 交互点：_build_interact_points() 生成的 Marker3D，命名 "类别_序号"，
##      用 points("Counter") / point("Vault", 1) 取，统一在 "bank_point" 组。
##   3) 状态机：State 枚举 + set_state()，切换会发 state_changed 信号。
##   4) 公开 API：start_robbery() / raise_alarm() / open_vault() / collect_cash() /
##      lock_down() / reset_robbery() —— 目前只维护状态与信号，不含玩法判定。
##   5) 对接追击：bind_player() 会顺带拿到 main，raise_alarm() 里留了
##      main.on_bank_alarm() 的软调用注释，接 Police.gd 时取消注释即可。
##
## 设计取向：所有墙体碰撞都集中在 solid 这个 StaticBody3D 上，门洞处不放碰撞盒，
## 玻璃橱窗用「可见 mesh 无碰撞 + 隐藏碰撞盒」的方式，和 WeaponShop.gd 保持一致。

# ---------------------------------------------------------------- 尺寸常量
const W := 36.0            # 建筑宽度（x ∈ [-18, 18]）
const D := 28.0            # 进深（z ∈ [-14, 14]）
const H := 6.2             # 层高
const FRONT_Z := 14.0      # 正门所在前墙
const BACK_Z := -14.0      # 后墙
const DOOR_W := 4.4        # 正门净宽
const DOOR_H := 3.0        # 正门净高
const COUNTER_Z := -1.0    # 柜台中心线
const VAULT_WALL_Z := -6.0 # 金库隔墙 / 金库门

# ---------------------------------------------------------------- 抢劫状态机（扩展点）
enum State { CLOSED, OPEN, ROBBERY, ALARM, LOCKDOWN, COOLDOWN }

signal player_entered()
signal player_exited()
signal state_changed(from_state: int, to_state: int)
signal robbery_started()
signal alarm_raised()
signal vault_opened()
signal cash_collected(amount: int, total: int)

# 对外状态：后续玩法直接读写这些，不需要重新设计数据结构
var state: int = State.OPEN
var cash_total := 500000
var cash_collected_amount := 0
var alarm_on := false
var vault_open := false
var robbery_active := false
var wanted_level := 0
var player_inside := false
var robbery_done := false      # 金库钱已经被拿走
## 剧情门闩（FIX M07）："" = 自由沙盒原行为；locked = 剧情未到 M07，炸不开；
## armed = M07 进行中，可炸开且奖金由剧情资金袋发放；cleared = 剧情结束
var story_gate := ""
var story_funds_owned := false  # true 时 _try_collect 不再自动加钱（避免双倍）

# ---------------------------------------------------------------- 运行时引用
var player: Node = null
var main: Node = null

var solid: StaticBody3D
var points_root: Node3D
var door_l: Node3D
var door_r: Node3D
var door_l_body: StaticBody3D   # 左扇玻璃门的碰撞体（关着时挡子弹）
var door_r_body: StaticBody3D   # 右扇玻璃门的碰撞体
var vault_door: Node3D
var vault_gate_cs: CollisionShape3D
var back_gate_cs: CollisionShape3D
var alarm_light: OmniLight3D
var font: SystemFont

var door_shift := 0.0
var vault_shift := 0.0
var alarm_t := 0.0

# 复用材质，避免几百个一次性 StandardMaterial3D
var m_wall: StandardMaterial3D
var m_marble: StandardMaterial3D
var m_dark: StandardMaterial3D
var m_steel: StandardMaterial3D
var m_gold: StandardMaterial3D
var m_glass: StandardMaterial3D

func _ready() -> void:
	solid = StaticBody3D.new()
	solid.name = "BankSolid"
	add_child(solid)

	points_root = Node3D.new()
	points_root.name = "InteractPoints"
	add_child(points_root)

	font = SystemFont.new()
	font.font_names = PackedStringArray(["Microsoft YaHei", "SimHei", "Noto Sans CJK SC", "sans-serif"])

	m_wall = _m(Color(0.62, 0.60, 0.55), 0.88)
	m_marble = _m(Color(0.76, 0.74, 0.70), 0.35, 0.05)
	m_dark = _m(Color(0.12, 0.13, 0.15), 0.7, 0.2)
	m_steel = _m(Color(0.38, 0.40, 0.44), 0.35, 0.72)
	m_gold = _m(Color(0.72, 0.55, 0.22), 0.32, 0.78)
	m_glass = StandardMaterial3D.new()
	m_glass.albedo_color = Color(0.58, 0.70, 0.78, 0.16)
	m_glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m_glass.roughness = 0.06
	m_glass.metallic = 0.45

	_build_shell()
	_build_portico()
	_build_upper_facade()
	_build_lobby()
	_build_counters()
	_build_vault()
	_build_back_wall()
	_build_lights()
	_build_signs()
	_build_interact_points()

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

## 注意：collide=true 时 parent 必须为 null，碰撞盒坐标是相对本节点的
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

## 注意：collide=true 时 parent 必须为 null（碰撞盒坐标相对本节点）
func _cyl(pos: Vector3, radius: float, height: float, mat: Material, collide := false, rot_x := 0.0, parent: Node = null) -> MeshInstance3D:
	var p := self if parent == null else parent
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = height
	cm.radial_segments = 20
	mi.mesh = cm
	mi.position = pos
	mi.rotation.x = rot_x
	mi.material_override = mat
	p.add_child(mi)
	if collide:
		var cs := CollisionShape3D.new()
		var sh := CylinderShape3D.new()
		sh.radius = radius
		sh.height = height
		cs.shape = sh
		cs.position = pos
		cs.rotation.x = rot_x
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

func _light(pos: Vector3, color: Color, energy: float, range_m: float) -> OmniLight3D:
	var ol := OmniLight3D.new()
	ol.position = pos
	ol.light_color = color
	ol.light_energy = energy
	ol.omni_range = range_m
	ol.omni_attenuation = 1.0
	add_child(ol)
	return ol

# ---------------------------------------------------------------- 外壳 / 门洞
func _build_shell() -> void:
	var floor_mat := _m(Color(0.68, 0.66, 0.62), 0.42, 0.05)
	var ceil_mat := _m(Color(0.62, 0.61, 0.59), 0.9)

	# 室内地面：比人行道高 2cm，Player._try_step() 能正常跨上来
	_box(Vector3(0, 0.02, 0), Vector3(W - 0.3, 0.05, D - 0.3), floor_mat, true)
	# 大堂大理石拼花（纯视觉，不碰撞）
	_box(Vector3(0, 0.048, 7.0), Vector3(16.0, 0.012, 11.0), _m(Color(0.82, 0.80, 0.76), 0.3), false)
	_box(Vector3(0, 0.052, 7.0), Vector3(9.0, 0.012, 6.0), _m(Color(0.60, 0.58, 0.54), 0.35), false)

	# 侧墙 / 后墙 / 天花板
	_box(Vector3(-W * 0.5, H * 0.5, 0), Vector3(0.34, H, D), m_wall, true)
	_box(Vector3(W * 0.5, H * 0.5, 0), Vector3(0.34, H, D), m_wall, true)
	_box(Vector3(0, H + 0.12, 0), Vector3(W + 0.5, 0.26, D + 0.4), ceil_mat, true)

	# 前墙：中段门洞 + 两侧橱窗（可见玻璃无碰撞，另放隐藏碰撞盒）
	var side_w := (W - DOOR_W) * 0.5
	for sx in [-1.0, 1.0]:
		var cx: float = sx * (DOOR_W * 0.5 + side_w * 0.5)
		_box(Vector3(cx, 0.42, FRONT_Z), Vector3(side_w, 0.84, 0.36), m_wall, false)
		_box(Vector3(cx, 1.95, FRONT_Z), Vector3(side_w, 2.2, 0.10), m_glass, false)
		_box(Vector3(cx, 3.55, FRONT_Z), Vector3(side_w, 1.0, 0.36), m_wall, false)
		_box(Vector3(cx, H * 0.5, FRONT_Z), Vector3(side_w, H, 0.32), m_wall, true).visible = false
		# 窗棂
		var n := int(side_w / 2.6)
		for i in range(1, n):
			var mx := cx - side_w * 0.5 + float(i) * (side_w / float(n))
			_box(Vector3(mx, 1.95, FRONT_Z - 0.08), Vector3(0.10, 2.2, 0.14), m_steel, false)
		_box(Vector3(cx, 0.86, FRONT_Z - 0.10), Vector3(side_w, 0.10, 0.22), m_steel, false)

	# 门洞过梁（下方 DOOR_H 内完全无碰撞，玩家可直接走进去）
	# 过梁本身是墙：必须有碰撞，否则子弹会从门楣穿进银行里
	_box(Vector3(0, (DOOR_H + H) * 0.5, FRONT_Z), Vector3(DOOR_W, H - DOOR_H, 0.36), m_wall, true)
	_box(Vector3(0, DOOR_H + 0.05, FRONT_Z - 0.10), Vector3(DOOR_W + 0.3, 0.14, 0.24), m_gold, false)
	for sx2 in [-1.0, 1.0]:
		_box(Vector3(sx2 * DOOR_W * 0.5, DOOR_H * 0.5, FRONT_Z - 0.06), Vector3(0.18, DOOR_H, 0.22), m_gold, false)

	# 自动门：两扇玻璃，关着时挡子弹，靠近滑开
	door_l = Node3D.new()
	door_r = Node3D.new()
	door_l.name = "FrontDoorL"
	door_r.name = "FrontDoorR"
	door_l.position = Vector3(-DOOR_W * 0.25, 0, FRONT_Z)
	door_r.position = Vector3(DOOR_W * 0.25, 0, FRONT_Z)
	add_child(door_l)
	add_child(door_r)
	for d in [door_l, door_r]:
		_box(Vector3(0, DOOR_H * 0.5, 0), Vector3(DOOR_W * 0.5 - 0.06, DOOR_H - 0.1, 0.06),
			m_glass, false, d)
		_box(Vector3(-0.30 if d == door_l else 0.30, 1.15, -0.06),
			Vector3(0.06, 0.85, 0.08), m_gold, false, d)
		# 玻璃门碰撞体：挂在门节点下，跟着门一起滑。
		# 门关上时必须挡子弹（不能穿玻璃打进行内），
		# 滑开时把 collision_layer 归零，人和子弹都过得去。
		var dbody := StaticBody3D.new()
		var dcs := CollisionShape3D.new()
		var dsh := BoxShape3D.new()
		dsh.size = Vector3(DOOR_W * 0.5 - 0.06, DOOR_H - 0.1, 0.06)
		dcs.shape = dsh
		dcs.position = Vector3(0, DOOR_H * 0.5, 0)
		dbody.add_child(dcs)
		d.add_child(dbody)
		if d == door_l:
			door_l_body = dbody
		else:
			door_r_body = dbody

	# 门内地毯（引导动线，纯视觉）
	_box(Vector3(0, 0.056, 10.0), Vector3(3.2, 0.012, 7.0), _m(Color(0.20, 0.09, 0.09), 0.95), false)
	_box(Vector3(0, 0.056, FRONT_Z + 1.6), Vector3(5.0, 0.012, 3.0), _m(Color(0.18, 0.18, 0.19), 0.9), false)

# ---------------------------------------------------------------- 门廊 / 外立面
func _build_portico() -> void:
	var stone := _m(Color(0.70, 0.68, 0.63), 0.8)
	var trim := _m(Color(0.80, 0.76, 0.66), 0.7)

	# 门前地台（压得很薄、不加碰撞，避免把玩家卡在台阶上）
	_box(Vector3(0, 0.035, FRONT_Z + 3.2), Vector3(14.0, 0.05, 6.2), stone, false)
	for i in 3:
		_box(Vector3(0, 0.06 + float(i) * 0.012, FRONT_Z + 6.0 - float(i) * 0.9),
			Vector3(10.0 - float(i) * 0.6, 0.02, 0.8), trim, false)

	# 四根门廊立柱 + 楣饰
	for sx in [-1.0, -0.42, 0.42, 1.0]:
		var px: float = sx * 15.0
		_box(Vector3(px, 3.1, FRONT_Z + 3.0), Vector3(1.0, 6.2, 1.0), stone, true)
		_box(Vector3(px, 0.25, FRONT_Z + 3.0), Vector3(1.35, 0.5, 1.35), trim, false)
		_box(Vector3(px, 6.05, FRONT_Z + 3.0), Vector3(1.45, 0.42, 1.45), trim, false)
		_box(Vector3(px, 6.42, FRONT_Z + 3.0), Vector3(1.05, 0.55, 1.05), stone, false)
	_box(Vector3(0, 7.15, FRONT_Z + 3.0), Vector3(32.0, 1.70, 2.6), stone, false)
	_box(Vector3(0, 8.10, FRONT_Z + 3.0), Vector3(33.0, 0.22, 2.9), trim, false)
	_box(Vector3(0, 6.28, FRONT_Z + 4.35), Vector3(32.0, 0.14, 0.22), m_gold, false)
	_box(Vector3(0, 8.02, FRONT_Z + 4.35), Vector3(32.0, 0.14, 0.22), m_gold, false)

	# 招牌底板
	_box(Vector3(0, 5.25, FRONT_Z + 0.30), Vector3(15.0, 1.5, 0.24), m_dark, true)
	_box(Vector3(0, 5.25, FRONT_Z + 0.45), Vector3(14.4, 1.3, 0.06), _emit(Color(0.10, 0.18, 0.28), 0.55), true)

	# 两侧 ATM（有碰撞，但不挡正门）
	for sx3 in [-1.0, 1.0]:
		var ax: float = sx3 * 8.6
		_box(Vector3(ax, 0.85, FRONT_Z + 1.3), Vector3(1.25, 1.7, 0.85), m_steel, true)
		_box(Vector3(ax, 1.25, FRONT_Z + 0.86), Vector3(0.85, 0.55, 0.06), _emit(Color(0.20, 0.42, 0.62), 0.9), false)
		_box(Vector3(ax, 0.72, FRONT_Z + 0.86), Vector3(0.72, 0.10, 0.08), m_dark, false)
		_box(Vector3(ax, 1.78, FRONT_Z + 1.3), Vector3(1.35, 0.14, 0.95), m_gold, false)

	# 旗杆
	for sx4 in [-1.0, 1.0]:
		var fx: float = sx4 * 14.5
		_cyl(Vector3(fx, 4.0, FRONT_Z + 8.0), 0.07, 8.0, m_steel, false)
		_box(Vector3(fx + sx4 * 0.8, 7.1, FRONT_Z + 8.0), Vector3(1.6, 0.9, 0.05),
			_m(Color(0.12, 0.28, 0.52), 0.8), false)

	_light(Vector3(-8.0, 4.8, FRONT_Z + 3.5), Color(1.0, 0.93, 0.80), 2.0, 12.0)
	_light(Vector3(8.0, 4.8, FRONT_Z + 3.5), Color(1.0, 0.93, 0.80), 2.0, 12.0)

	# 门廊营业指示
	_label("营 业 中", Vector3(-6.4, 2.1, FRONT_Z - 0.12), 40, Color(0.40, 1.0, 0.60))
	_label("OPEN  09:00 - 17:00", Vector3(-6.4, 1.75, FRONT_Z - 0.12), 22, Color(0.88, 0.92, 0.96))

# ---------------------------------------------------------------- 大堂（中央留空）
## 二层石材立面：只堆在天花板以上，不占室内空间，
## 让银行从街上看起来是栋「大楼」而不是单层玻璃棚
func _build_upper_facade() -> void:
	var stone := _m(Color(0.66, 0.64, 0.60), 0.85)
	var trim := _m(Color(0.78, 0.75, 0.70), 0.75)
	var glass := _m(Color(0.16, 0.22, 0.28), 0.12, 0.60)
	_box(Vector3(0, 9.1, -3.0), Vector3(W - 1.0, 5.2, 20.0), stone, true)
	_box(Vector3(0, 11.85, -3.0), Vector3(W + 0.6, 0.40, 20.6), trim, false)
	_box(Vector3(0, 6.62, -3.0), Vector3(W + 0.2, 0.30, 20.2), trim, false)
	# 朝街的正面：竖向壁柱 + 长窗带
	for x in [-14.0, -7.0, 0.0, 7.0, 14.0]:
		_box(Vector3(x, 9.1, 7.16), Vector3(0.85, 4.4, 0.30), trim, false)
	for x2 in [-10.5, -3.5, 3.5, 10.5]:
		_box(Vector3(x2, 9.1, 7.20), Vector3(4.2, 2.4, 0.12), glass, false)
		_box(Vector3(x2, 7.85, 7.22), Vector3(4.3, 0.10, 0.16), m_gold, false)
	_label("CITY BANK", Vector3(0, 10.6, 7.25), 56, Color(0.92, 0.85, 0.62))

func _build_lobby() -> void:
	var stone := _m(Color(0.72, 0.70, 0.66), 0.7)
	var wood := _m(Color(0.28, 0.19, 0.13), 0.6)

	# 两根靠边立柱：中央 20m 宽完全留空，后续放人质 / 排队 / 掩体都不会被结构挡住
	for sx in [-1.0, 1.0]:
		_cyl(Vector3(sx * 13.0, H * 0.5, 6.0), 0.62, H, stone, true)
		_box(Vector3(sx * 13.0, 0.22, 6.0), Vector3(1.6, 0.44, 1.6), m_marble, false)
		_box(Vector3(sx * 13.0, H - 0.28, 6.0), Vector3(1.6, 0.5, 1.6), m_marble, false)

	# 排队栏杆：只占两侧，中间通道 8m 宽
	for sx2 in [-1.0, 1.0]:
		var bx: float = sx2 * 7.5
		for z in [2.5, 5.0, 7.5]:
			_cyl(Vector3(bx, 0.55, z), 0.055, 1.1, m_gold, false)
		_box(Vector3(bx, 1.02, 5.0), Vector3(0.07, 0.07, 5.4), m_gold, false)

	# 两侧等候椅（贴墙，不占动线）
	for sx3 in [-1.0, 1.0]:
		for z2 in [9.0, 11.0]:
			_box(Vector3(sx3 * 15.6, 0.48, z2), Vector3(2.4, 0.14, 0.75), wood, true)
			_box(Vector3(sx3 * 15.6, 0.95, z2 + 0.38), Vector3(2.4, 0.9, 0.13), wood, false)
			for lx in [-1.05, 1.05]:
				_box(Vector3(sx3 * 15.6 + lx, 0.24, z2), Vector3(0.10, 0.48, 0.68), m_steel, false)

	# 墙上信息栏 / 汇率屏
	_box(Vector3(-17.75, 2.7, 9.0), Vector3(0.08, 1.5, 5.0), _emit(Color(0.08, 0.22, 0.34), 0.7), false)
	_label("今日汇率 · 业务办理", Vector3(-17.68, 3.1, 9.0), 26, Color(0.85, 0.94, 1.0), PI * 0.5)
	_label("CITY BANK  ·  您身边的银行", Vector3(0, 4.35, BACK_Z + 0.22), 46, Color(0.28, 0.32, 0.38))

	#  ceiling 灯带（发光材质，实际照明在 _build_lights）
	var lamp := _emit(Color(1.0, 0.96, 0.88), 1.5)
	for z3 in [11.0, 5.0, -1.0, -9.0]:
		_box(Vector3(0, H - 0.10, z3), Vector3(20.0, 0.06, 0.40), lamp, false)

# ---------------------------------------------------------------- 柜台 / 员工区
func _build_counters() -> void:
	var wood := _m(Color(0.30, 0.20, 0.13), 0.55)
	var top := _m(Color(0.16, 0.16, 0.17), 0.3, 0.35)

	# 柜台主体（有碰撞，玩家走不过去）
	_box(Vector3(0, 0.55, COUNTER_Z), Vector3(26.0, 1.1, 1.2), wood, true)
	_box(Vector3(0, 1.13, COUNTER_Z), Vector3(26.4, 0.09, 1.45), top, false)
	_box(Vector3(0, 0.10, COUNTER_Z + 0.62), Vector3(26.0, 0.10, 0.06), m_gold, false)

	# 四个窗口：玻璃隔断切成 5 段，窗口处留空（这就是以后「递钞 / 威胁柜员」的位置）
	# 玻璃隔断必须有碰撞：否则子弹会穿过柜台玻璃打中后面的柜员 / 人质
	var edges := [-13.0, -11.05, -8.45, -4.55, -1.95, 1.95, 4.55, 8.45, 11.05, 13.0]
	for i in range(0, edges.size(), 2):
		var a: float = float(edges[i])
		var b: float = float(edges[i + 1])
		_box(Vector3((a + b) * 0.5, 2.0, COUNTER_Z - 0.08), Vector3(b - a, 1.7, 0.07), m_glass, true)
		_box(Vector3((a + b) * 0.5, 2.88, COUNTER_Z - 0.08), Vector3(b - a, 0.09, 0.12), m_steel, false)
	var centers := [-9.75, -3.25, 3.25, 9.75]
	for i in centers.size():
		var wx: float = float(centers[i])
		_box(Vector3(wx, 1.20, COUNTER_Z + 0.74), Vector3(2.2, 0.06, 0.30), m_gold, false)
		_label("%d 号窗口" % (i + 1), Vector3(wx, 2.35, COUNTER_Z - 0.02), 30, Color(0.95, 0.88, 0.62))
		# 柜员位（纯视觉的小电脑）
		_box(Vector3(wx, 1.30, COUNTER_Z - 1.05), Vector3(0.55, 0.34, 0.06),
			_emit(Color(0.16, 0.36, 0.52), 0.8), false)
		_box(Vector3(wx, 1.14, COUNTER_Z - 0.85), Vector3(0.60, 0.05, 0.35), m_dark, false)

	# 柜后员工通道的办公桌
	for dx in [-10.0, -5.0, 5.0, 10.0]:
		_box(Vector3(dx, 0.42, -3.4), Vector3(3.0, 0.08, 1.1), wood, true)
		_box(Vector3(dx, 0.21, -3.9), Vector3(2.8, 0.42, 0.10), m_dark, false)

	# 柜台后的警示灯 / 报警按钮（交互点 Alarm_1 就在这附近）
	_box(Vector3(-11.0, 1.30, COUNTER_Z - 0.5), Vector3(0.22, 0.22, 0.22),
		_emit(Color(0.9, 0.12, 0.10), 1.2), false)
	_label("紧急报警", Vector3(-11.0, 1.62, COUNTER_Z - 0.35), 20, Color(1.0, 0.5, 0.45))

# ---------------------------------------------------------------- 金库（独立房间）
func _build_vault() -> void:
	var vault_wall := _m(Color(0.44, 0.45, 0.47), 0.65, 0.25)
	var vault_w := 2.8
	var side_w := (W - vault_w) * 0.5
	# 隔墙：中间留金库门洞
	for sx in [-1.0, 1.0]:
		var cx: float = sx * (vault_w * 0.5 + side_w * 0.5)
		_box(Vector3(cx, H * 0.5, VAULT_WALL_Z), Vector3(side_w, H, 0.42), vault_wall, true)
	# 门洞上方的隔墙也要挡子弹，否则能从金库门上方穿墙打进金库
	_box(Vector3(0, (2.7 + H) * 0.5, VAULT_WALL_Z), Vector3(vault_w, H - 2.7, 0.42), vault_wall, true)

	# 金库门：圆形钢门，默认关闭；open_vault() 会横向滑开并解除碰撞
	vault_door = Node3D.new()
	vault_door.name = "VaultDoor"
	vault_door.position = Vector3(0, 0, VAULT_WALL_Z + 0.25)
	add_child(vault_door)
	_cyl(Vector3(0, 1.4, 0), 1.30, 0.28, m_steel, false, PI * 0.5, vault_door)
	_cyl(Vector3(0, 1.4, 0.16), 1.05, 0.06, m_gold, false, PI * 0.5, vault_door)
	_cyl(Vector3(0, 1.4, 0.22), 0.28, 0.12, m_dark, false, PI * 0.5, vault_door)
	for i in 6:
		var a := float(i) * TAU / 6.0
		var spoke := _box(Vector3(cos(a) * 0.62, 1.4 + sin(a) * 0.62, 0.24),
			Vector3(0.09, 0.62, 0.09), m_steel, false, vault_door)
		spoke.rotation.z = a - PI * 0.5
	# 独立碰撞盒，开门时 disabled
	vault_gate_cs = CollisionShape3D.new()
	var vsh := BoxShape3D.new()
	vsh.size = Vector3(vault_w, 2.7, 0.35)
	vault_gate_cs.shape = vsh
	vault_gate_cs.position = Vector3(0, 1.35, VAULT_WALL_Z + 0.25)
	solid.add_child(vault_gate_cs)

	# 金库内部：现金堆 / 保险箱 / 钱架（这些都是以后 collect_cash() 的实体）
	var cash_green := _m(Color(0.28, 0.42, 0.26), 0.9)
	var band := _m(Color(0.86, 0.78, 0.46), 0.7)
	for sx2 in [-1.0, 0.0, 1.0]:
		var px: float = sx2 * 4.2
		_box(Vector3(px, 0.55, -10.2), Vector3(3.2, 1.1, 1.5), m_dark, true)
		for j in 4:
			_box(Vector3(px - 1.2 + float(j) * 0.8, 1.18, -10.2),
				Vector3(0.68, 0.16, 1.2), cash_green, false)
			_box(Vector3(px - 1.2 + float(j) * 0.8, 1.27, -10.2),
				Vector3(0.70, 0.03, 0.28), band, false)
	for sx3 in [-1.0, 1.0]:
		_box(Vector3(sx3 * 12.0, 1.2, -10.5), Vector3(2.4, 2.4, 1.2), m_steel, true)
		_box(Vector3(sx3 * 12.0, 1.6, -9.87), Vector3(1.9, 1.5, 0.06), m_dark, false)
		_cyl(Vector3(sx3 * 12.0, 1.6, -9.82), 0.22, 0.10, m_gold, false, PI * 0.5)
	_label("金 库 · VAULT", Vector3(0, 3.1, VAULT_WALL_Z + 0.30), 44, Color(0.95, 0.82, 0.48))
	_label("未经授权 禁止入内", Vector3(0, 2.55, VAULT_WALL_Z + 0.30), 24, Color(0.92, 0.55, 0.42))

	_light(Vector3(0, 4.8, -10.0), Color(1.0, 0.92, 0.78), 2.4, 16.0)

	# 警报灯（抢劫时闪烁，平时常亮微光）
	alarm_light = _light(Vector3(0, 4.4, VAULT_WALL_Z + 0.55), Color(1.0, 0.25, 0.18), 0.0, 14.0)
	_box(Vector3(0, 4.4, VAULT_WALL_Z + 0.30), Vector3(0.62, 0.62, 0.16), m_dark, false)
	_box(Vector3(0, 4.4, VAULT_WALL_Z + 0.40), Vector3(0.34, 0.28, 0.10),
		_emit(Color(0.55, 0.10, 0.08), 0.5), false)

# ---------------------------------------------------------------- 后门（第二条动线）
func _build_back_wall() -> void:
	# 后墙整面封死：银行只有正门一个出入口，金库只能从金库门进入。
	# 旧版在 (x=+14, z=-14) 留了"员工通道"，门洞没有碰撞，玩家从建筑后方
	# 可以直接走进金库，绕过金库门与破门流程 → 按反馈移除。
	_box(Vector3(0.0, H * 0.5, BACK_Z), Vector3(W, H, 0.36), m_wall, true)
	back_gate_cs = null
	# 后墙外侧补一条窄人行道，避免建筑背后出现悬空边缘（纯视觉，不开口）
	_box(Vector3(0.0, 0.03, BACK_Z - 2.2), Vector3(W + 2.0, 0.05, 4.2),
		_m(Color(0.55, 0.54, 0.51), 0.9), false)

# ---------------------------------------------------------------- 照明
func _build_lights() -> void:
	for z in [10.5, 4.0, -2.0]:
		_light(Vector3(-8.0, H - 0.5, z), Color(1.0, 0.95, 0.87), 3.0, 17.0)
		_light(Vector3(8.0, H - 0.5, z), Color(1.0, 0.95, 0.87), 3.0, 17.0)
	_light(Vector3(0, H - 0.5, -8.0), Color(1.0, 0.93, 0.82), 1.8, 13.0)

# ---------------------------------------------------------------- 招牌文字
func _build_signs() -> void:
	_label("城 市 银 行", Vector3(0, 7.30, FRONT_Z + 4.36), 118, Color(0.98, 0.90, 0.66))
	_label("CITY BANK  ·  EST. 1986", Vector3(0, 6.62, FRONT_Z + 4.36), 32, Color(0.72, 0.84, 0.96))
	_label("CITY BANK", Vector3(0, 5.40, FRONT_Z + 0.52), 52, Color(0.95, 0.87, 0.62))
	_label("存款 · 贷款 · 外汇", Vector3(-6.5, 2.75, FRONT_Z - 0.12), 26, Color(0.88, 0.90, 0.94))
	_label("24H 自助银行", Vector3(8.6, 2.10, FRONT_Z + 0.90), 22, Color(0.80, 0.92, 1.0))

# ---------------------------------------------------------------- 交互点（抢劫玩法锚点）
## 全部是 Marker3D，命名 "类别_序号"，统一加入 "bank_point" 组。
## 后续加 NPC / 任务 / 触发区时直接 point("Guard", 1).global_position 即可。
func _build_interact_points() -> void:
	_add_point("Counter", 1, Vector3(-9.75, 0, COUNTER_Z + 2.0))
	_add_point("Counter", 2, Vector3(-3.25, 0, COUNTER_Z + 2.0))
	_add_point("Counter", 3, Vector3(3.25, 0, COUNTER_Z + 2.0))
	_add_point("Counter", 4, Vector3(9.75, 0, COUNTER_Z + 2.0))
	_add_point("Vault", 1, Vector3(0, 0, VAULT_WALL_Z + 1.7))
	_add_point("Alarm", 1, Vector3(-11.0, 0, COUNTER_Z - 1.5))
	_add_point("Alarm", 2, Vector3(0, 0, BACK_Z + 1.2))
	_add_point("Cash", 1, Vector3(-4.2, 0, -9.0))
	_add_point("Cash", 2, Vector3(0, 0, -9.0))
	_add_point("Cash", 3, Vector3(4.2, 0, -9.0))
	_add_point("Guard", 1, Vector3(-14.0, 0, 10.0))
	_add_point("Guard", 2, Vector3(14.0, 0, 10.0))
	_add_point("Hostage", 1, Vector3(-5.0, 0, 6.0))
	_add_point("Hostage", 2, Vector3(0, 0, 6.0))
	_add_point("Hostage", 3, Vector3(5.0, 0, 6.0))
	_add_point("Camera", 1, Vector3(-16.5, 4.6, 12.0))
	_add_point("Camera", 2, Vector3(16.5, 4.6, 12.0))
	_add_point("Camera", 3, Vector3(-16.5, 4.6, -3.0))
	_add_point("Camera", 4, Vector3(16.5, 4.6, -3.0))
	_add_point("Exit", 1, Vector3(0, 0, FRONT_Z + 3.5))       # 正门外（唯一出口）
	_add_point("ATM", 1, Vector3(-8.6, 0, FRONT_Z + 2.6))
	_add_point("ATM", 2, Vector3(8.6, 0, FRONT_Z + 2.6))

func _add_point(kind: String, idx: int, pos: Vector3) -> void:
	var mk := Marker3D.new()
	mk.name = "%s_%d" % [kind, idx]
	mk.position = pos
	mk.add_to_group("bank_point")
	mk.add_to_group("bank_point_" + kind)
	points_root.add_child(mk)

# ---------------------------------------------------------------- 每帧
func _process(delta: float) -> void:
	# 正门自动门（玩家靠近 5m 内滑开；lock_down 时保持关闭）
	var target := 0.0
	var lp := Vector3.ZERO
	if player != null and is_instance_valid(player):
		lp = to_local(player.global_position)
		if state != State.LOCKDOWN and Vector2(lp.x, lp.z - FRONT_Z).length() < 5.0:
			target = DOOR_W * 0.5 - 0.10
	door_shift = lerpf(door_shift, target, 1.0 - exp(-9.0 * delta))
	if door_l != null:
		door_l.position.x = -DOOR_W * 0.25 - door_shift
		door_r.position.x = DOOR_W * 0.25 + door_shift
	# 玻璃门滑开后收起碰撞：关着的门要挡子弹，开着的门不能挡路
	var door_layer := 0 if door_shift > 0.08 else 1
	if door_l_body != null:
		door_l_body.collision_layer = door_layer
	if door_r_body != null:
		door_r_body.collision_layer = door_layer

	# 金库门滑开动画
	var vt: float = vault_w_slide() if vault_open else 0.0
	vault_shift = lerpf(vault_shift, vt, 1.0 - exp(-4.0 * delta))
	if vault_door != null:
		vault_door.position.x = vault_shift

	# 警报红灯闪烁
	if alarm_on:
		alarm_t += delta * 7.0
		if alarm_light != null:
			alarm_light.light_energy = 1.2 + 2.2 * (0.5 + 0.5 * sin(alarm_t))
	elif alarm_light != null:
		alarm_light.light_energy = 0.0

	_try_collect()

	# 进出事件（后续抢劫触发区可直接连这两个信号）
	if player != null and is_instance_valid(player):
		var now := is_inside()
		if now != player_inside:
			player_inside = now
			if now:
				player_entered.emit()
				if state == State.OPEN and player.has_method("show_toast"):
					player.show_toast("城市银行 · 营业中", Color(0.72, 0.88, 1.0))
			else:
				player_exited.emit()

## 金库门位置（世界坐标），给"火箭筒炸门"判定用
func vault_door_pos() -> Vector3:
	return global_position + Vector3(0.0, 1.4, VAULT_WALL_Z + 0.25)

## 爆炸波及金库门：开门 + 进入抢劫状态
func on_blast(pos: Vector3, radius: float) -> bool:
	if vault_open or robbery_done:
		return false
	var d := pos.distance_to(vault_door_pos())
	# ---- 剧情门闩：未到 M07 时任何爆炸都打不开（计划 3.9 / 11.1）----
	if story_gate == "locked":
		if d <= radius + 2.2 and player != null and player.has_method("show_toast"):
			player.show_toast("金库门是军用工事 · 现在的火力打不开", Color(1.0, 0.72, 0.45))
		return false
	if story_gate == "armed":
		# 必须打得够准：隔着大厅乱炸不算
		if d > radius * 0.75 + 1.0:
			if player != null and player.has_method("show_toast"):
				player.show_toast("火箭没吃到门上 · 再靠近几米开火", Color(1.0, 0.72, 0.45))
			return false
		start_robbery()
		open_vault()
		raise_alarm()
		story_funds_owned = true
		GameEventBus.bank_vault_breached.emit("bank_vault")
		if player != null and player.has_method("show_toast"):
			player.show_toast("金库门被炸开 · 进去取回行动资金", Color(1.0, 0.86, 0.42))
		return true
	if d > radius + 2.2:
		return false
	start_robbery()
	open_vault()
	raise_alarm()
	if player != null and player.has_method("add_wanted"):
		player.add_wanted(2)
	if player != null and player.has_method("show_toast"):
		player.show_toast("金库门被炸开 · 进去拿钱", Color(1.0, 0.86, 0.42))
	return true

## 剧情门闩切换（StoryBootstrap / BankHeist 调用）
func set_story_gate(mode: String) -> void:
	story_gate = mode
	if mode == "armed" or mode == "locked":
		story_funds_owned = true

## 读档：金库已经是"被炸开过"的状态，但不重复给钱
func set_story_robbed() -> void:
	story_funds_owned = true
	robbery_active = true
	alarm_on = true
	robbery_done = true
	open_vault()
	set_state(State.ALARM)

## 玩家走进金库：把钱收走（只收一次）
func _try_collect() -> void:
	if not robbery_active or not vault_open or robbery_done:
		return
	# 剧情模式：钱只从任务资金袋里发（事务 ID 幂等），走进金库不能白拿
	if story_funds_owned:
		return
	if player == null or not is_instance_valid(player):
		return
	var lp := to_local(player.global_position)
	if lp.z > VAULT_WALL_Z - 1.2 or absf(lp.x) > W * 0.42:
		return
	var got := collect_cash(10000)
	if got <= 0:
		return
	robbery_done = true
	if player.get("money") != null:
		player.set("money", int(player.get("money")) + got)
	if player.has_method("_update_hud"):
		player.call("_update_hud")
	if player.has_method("show_toast"):
		player.show_toast("金库到手 · +¥%d" % got, Color(1.0, 0.92, 0.45))

func vault_w_slide() -> float:
	return 2.95

# ---------------------------------------------------------------- 对外查询
func bind_player(p: Node) -> void:
	player = p
	if p != null and p.get("main_node") != null:
		main = p.main_node

func bind_main(m: Node) -> void:
	main = m

## 玩家是否站在室内（建筑外壳范围内）
func is_inside() -> bool:
	if player == null or not is_instance_valid(player):
		return false
	var lp := to_local(player.global_position)
	return absf(lp.x) < W * 0.5 - 0.5 and lp.z < FRONT_Z - 0.4 and lp.z > BACK_Z + 0.4

func is_near_entrance(max_dist := 14.0) -> bool:
	if player == null or not is_instance_valid(player):
		return false
	return player.global_position.distance_to(door_global_position()) < max_dist

func door_global_position() -> Vector3:
	return to_global(Vector3(0, 0, FRONT_Z))

func points(kind: String) -> Array[Node3D]:
	var out: Array[Node3D] = []
	for c in points_root.get_children():
		if c is Node3D and str(c.name).begins_with(kind + "_"):
			out.append(c as Node3D)
	return out

func point(kind: String, idx: int) -> Node3D:
	var n := points_root.get_node_or_null("%s_%d" % [kind, idx])
	return n as Node3D

func debug_summary() -> String:
	return "state=%d inside=%s door=%.2f vault=%s alarm=%s cash=%d/%d points=%d" % [
		state, str(player_inside), door_shift, str(vault_open), str(alarm_on),
		cash_collected_amount, cash_total, points_root.get_child_count()]

# ---------------------------------------------------------------- 抢劫玩法扩展 API
## 以下方法目前只维护状态 / 视觉 / 信号，不含玩法判定、不给钱、不刷警察。
## 后续实现「抢银行」时在这些方法里补逻辑即可，调用方（UI / 触发区）不用改。

func set_state(s: int) -> void:
	if s == state:
		return
	var old := state
	state = s
	state_changed.emit(old, s)

func start_robbery() -> bool:
	if robbery_active:
		return false
	robbery_active = true
	set_state(State.ROBBERY)
	robbery_started.emit()
	return true

func raise_alarm() -> void:
	if alarm_on:
		return
	alarm_on = true
	set_state(State.ALARM)
	alarm_raised.emit()
	# 接追击系统：银行一响，全城警力出动（Main 侧提供 on_bank_alarm）
	if main != null and main.has_method("on_bank_alarm"):
		main.on_bank_alarm(self)

func open_vault() -> void:
	if vault_open:
		return
	vault_open = true
	if vault_gate_cs != null:
		vault_gate_cs.disabled = true
	vault_opened.emit()

func close_vault() -> void:
	vault_open = false
	if vault_gate_cs != null:
		vault_gate_cs.disabled = false

## 取钱：返回本次实际拿到多少，剩余不足时把剩余给出去
func collect_cash(amount: int) -> int:
	var got := mini(amount, cash_total - cash_collected_amount)
	if got <= 0:
		return 0
	cash_collected_amount += got
	cash_collected.emit(got, cash_collected_amount)
	return got

## 封锁：关正门 + 启用后门闸门（视觉/碰撞都已备好）
func lock_down(on: bool) -> void:
	if back_gate_cs != null:
		back_gate_cs.disabled = not on
	var gate := get_node_or_null("BackGate")
	if gate != null:
		gate.visible = on
	set_state(State.LOCKDOWN if on else State.OPEN)

func reset_robbery() -> void:
	robbery_active = false
	alarm_on = false
	wanted_level = 0
	cash_collected_amount = 0
	close_vault()
	lock_down(false)
	set_state(State.OPEN)
