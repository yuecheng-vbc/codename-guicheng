extends Node3D
## 警察局：可进入的三层办公楼 + 内部楼梯 + 楼顶停机坪（玩家直升机）
## 局前停 4 辆警车、站 5 名警察 + 1 名加特林重装兵，平时不主动攻击；
## 一旦直升机被开走 → 4 辆警车（每车 3 名警察）+ 重装兵全体出动追击

const PlayerHeli = preload("res://scripts/PlayerHeli.gd")
const Heavy = preload("res://scripts/Heavy.gd")
const PoliceSquad = preload("res://scripts/Police.gd")
const Weapons = preload("res://scripts/Weapons.gd")
const HitBody = preload("res://scripts/HitBody.gd")
const CombatBalance = preload("res://scripts/CombatBalance.gd")
const BulletBlock = preload("res://scripts/BulletBlock.gd")
const S_PISTOL := preload("res://audio/gun_pistol.wav")

## 站岗警察：有独立血量，可以被子弹 / 爆炸打死；玩家不动手就绝不开枪
class StationCop:
	var node: Node3D
	var hp := 110.0 / 3.0           # 原 110，警察血量降到 1/3
	var alive := true
	var hostile := false      # 只有被玩家打过才还击
	var base_y := 0.0
	var fall_t := 0.0
	var fall_target := 0.0
	var fire_cd := 1.2
	var gun: Node3D
	var muzzle: OmniLight3D
	var snd: AudioStreamPlayer3D
	var home := Vector3.ZERO   # 岗哨原点
	var shuffle_t := 0.0       # 交火后左右挪位的倒计时
	var shuffle_dir := 1.0
	var acquire_t := 0.0       # 被惊动后抬枪瞄准的延迟
	var knock := Vector3.ZERO  # 被车撞飞的初速度
	var stun := 0.0            # 被撞后的硬直：>0 时不开枪
	var ram_cool := 0.0        # 被车撞的重复结算冷却（车碾过去不是每帧都扣血）
	var ram_spd := 0.0         # 冷却期间已结算过的撞击车速（更快的一击仍算数）

const W := 30.0
const D := 20.0
const FH := 3.4
const FLOORS := 3
const H := FH * float(FLOORS)
const DOOR_W := 6.0

## 出警投放：偷直升机 / 袭警都按同一套"远处 + 分批"规则，
## 绝不在玩家旁边（尤其是停机坪上）一口气变出一堆警察。
const SQUAD_COUNT := 4
const SQUAD_CREW := 3
const SQUAD_FIRST_DELAY := 3.5   # 第一批也要等 3.5 秒，给玩家起飞的时间
const SQUAD_GAP := 3.4           # 队与队之间的间隔，不整批同时刷出
const SPAWN_MIN_DIST := 70.0     # 最小投放水平距离（硬底线 > 50m）

var main: Node
var player: Node
var solid: StaticBody3D
var bullet_blockers: StaticBody3D   # 子弹专用碰撞层（只挡子弹，不挡人 / 车）
var heli: Node3D
var heavy: Node3D
var squads: Array = []
var squad_q: Array = []      # 待赶到的追击小队（错峰出场）
var idle_cops: Array = []
var yard_cars: Array = []
var chasing := false
var hostile := false          # 警察局是否已进入敌对（玩家袭警 / 偷直升机）
var cops_down := 0            # 被击倒的警察局警力数（站岗警察 + 重装兵），任务判定用
var heavy_counted := false    # 重装兵阵亡只计一次
var far_t := 0.0              # 追兵被拉开的累计时间
var cleared_notified := false

func setup(main_node: Node) -> void:
	main = main_node
	player = main_node.player_node
	solid = StaticBody3D.new()
	solid.name = "PoliceSolid"
	add_child(solid)
	# 子弹专用层：楼梯踏步这类「该挡子弹、但不该挡人」的东西挂这里
	bullet_blockers = BulletBlock.make_host(self, "StationBulletBlockers")
	_shell()
	_facade_details()
	_stairs()
	_helipad()
	_yard()
	_signs()

# ---------------------------------------------------------------- 工具
func _mat(c: Color, rough := 0.8, metal := 0.0) -> StandardMaterial3D:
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
	return m

## 只有碰撞、不画出来的挡墙
func _invisible_wall(pos: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	body.add_child(cs)
	add_child(body)

func _box(pos: Vector3, size: Vector3, mat: Material, collide := false, parent: Node = null) -> MeshInstance3D:
	var p: Node = self if parent == null else parent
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
	var p: Node = self if parent == null else parent
	var l := Label3D.new()
	l.text = text
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["Microsoft YaHei", "SimHei", "Noto Sans CJK SC", "sans-serif"])
	l.font = f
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

# ---------------------------------------------------------------- 建筑外壳
func _shell() -> void:
	var wall := _mat(Color(0.62, 0.63, 0.66), 0.85)
	var band := _mat(Color(0.30, 0.34, 0.42), 0.8)
	var trim := _mat(Color(0.22, 0.23, 0.25), 0.7, 0.3)
	var ceil_mat := _mat(Color(0.40, 0.41, 0.43), 0.85)
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.19, 0.29, 0.38, 0.74)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.roughness = 0.10
	glass.metallic = 0.55
	var floor_mat := _mat(Color(0.36, 0.37, 0.39), 0.6, 0.05)

	# 地面层地坪
	_box(Vector3(0, 0.03, 0), Vector3(W - 0.4, 0.06, D - 0.4), floor_mat, true)

	# 一层：门洞 + 两侧橱窗（窗下矮墙 + 窗上过梁 + 两端收边柱）
	var side_w := (W - DOOR_W) * 0.5
	for sx in [-1.0, 1.0]:
		var cx: float = sx * (DOOR_W * 0.5 + side_w * 0.5)
		_box(Vector3(cx, 0.45, D * 0.5), Vector3(side_w, 0.90, 0.34), band, false)
		_box(Vector3(cx, 2.85, D * 0.5), Vector3(side_w, 0.30, 0.34), band, false)
		for edge in [-1.0, 1.0]:
			var ex: float = cx + edge * (side_w * 0.5 - 0.30)
			_box(Vector3(ex, 1.80, D * 0.5), Vector3(0.60, 1.80, 0.34), wall, false)
		_box(Vector3(cx, 1.80, D * 0.5 - 0.02), Vector3(side_w - 1.2, 1.80, 0.12), glass, false)
		# 整面碰撞（不可见）
		_box(Vector3(cx, 1.5, D * 0.5), Vector3(side_w, 3.0, 0.30), wall, true).visible = false
	# 门楣
	_box(Vector3(0, 3.15, D * 0.5), Vector3(DOOR_W, 0.5, 0.34), band, true)

	# 二层 / 三层：窗带填满上下两道横梁之间的空隙
	# （原来只做了 1.7m 高的窗，上下各留 0.45 / 0.15m 的缝，从街上能直接看进楼层板，
	#   整栋楼看着像没有外墙的停车楼）
	for f in range(1, FLOORS):
		var y0 := float(f) * FH
		_box(Vector3(0, y0 + 0.3, D * 0.5), Vector3(W, 0.6, 0.34), band, true)
		_box(Vector3(0, y0 + 1.75, D * 0.5 - 0.02), Vector3(W - 2.0, 2.30, 0.12), glass, false)
		_box(Vector3(0, y0 + FH - 0.25, D * 0.5), Vector3(W, 0.5, 0.34), wall, true)
		_box(Vector3(0, y0 + 1.9, D * 0.5), Vector3(W, 1.7, 0.30), wall, true).visible = false
		for sx3 in [-1.0, 1.0]:
			_box(Vector3(sx3 * 14.5, y0 + 1.75, D * 0.5), Vector3(1.0, 2.30, 0.34), wall, false)

	# 侧墙 / 后墙：窗洞分段砌（原来整面实墙把玻璃埋在里面，从侧面看就是一块白板）
	for sx2 in [-1.0, 1.0]:
		var wx: float = sx2 * W * 0.5
		_box(Vector3(wx, H * 0.5, -9.0), Vector3(0.34, H, 2.0), wall, true)
		_box(Vector3(wx, H * 0.5, 9.0), Vector3(0.34, H, 2.0), wall, true)
		for f2 in FLOORS:
			var fy := float(f2) * FH
			_box(Vector3(wx, fy + 0.55, 0.0), Vector3(0.34, 1.10, 16.0), wall, true)
			_box(Vector3(wx, fy + 3.05, 0.0), Vector3(0.34, 0.70, 16.0), wall, true)
			# 侧墙窗洞里的玻璃：必须有碰撞，否则子弹从警局侧窗直接穿墙打进来
			_box(Vector3(wx - sx2 * 0.09, fy + 1.90, 0.0), Vector3(0.10, 1.70, 16.0), glass, true)
			for i in 7:
				_box(Vector3(wx, fy + 1.90, -8.0 + 2.4 * float(i)),
					Vector3(0.36, 1.70, 0.18), wall, true)
	# 后墙：同样按窗洞分段
	_box(Vector3(-14.0, H * 0.5, -D * 0.5), Vector3(2.0, H, 0.34), wall, true)
	_box(Vector3(14.0, H * 0.5, -D * 0.5), Vector3(2.0, H, 0.34), wall, true)
	for f3 in FLOORS:
		var by := float(f3) * FH
		_box(Vector3(0.0, by + 0.55, -D * 0.5), Vector3(26.0, 1.10, 0.34), wall, true)
		_box(Vector3(0.0, by + 3.05, -D * 0.5), Vector3(26.0, 0.70, 0.34), wall, true)
		# 后墙窗洞玻璃：同样要挡子弹（警局后墙不能是筛子）
		_box(Vector3(0.0, by + 1.90, -D * 0.5 + 0.09), Vector3(26.0, 1.70, 0.10), glass, true)
		for i2 in 11:
			_box(Vector3(-13.0 + 2.6 * float(i2), by + 1.90, -D * 0.5),
				Vector3(0.18, 1.70, 0.36), wall, true)

	# 楼层井口护栏：每层沿 z=-6.8 挡一道隐形墙，只在楼梯经过的 x 留 2.4m 缺口，
	# 免得玩家在楼层上直走掉进楼梯井
	# （缺口位置按该层高度对应的楼梯 x 计算）

	# 楼层板（二层、三层）：沿楼梯位置留一条通槽，否则楼梯会被楼板切断
	for f4 in range(1, FLOORS):
		var y := float(f4) * FH
		_box(Vector3(0.0, y, 1.5), Vector3(W - 0.6, 0.26, 16.6), ceil_mat, true)      # 前半区
		_box(Vector3(0.0, y, -9.5), Vector3(W - 0.6, 0.26, 0.6), ceil_mat, true)      # 楼梯后面
		_box(Vector3(14.1, y, -8.0), Vector3(1.2, 0.26, 2.4), ceil_mat, true)         # 楼梯右侧补板
		var stair_x := -12.0 + 24.0 * (y / H)
		var left_len := stair_x - 1.2 + 14.7
		if left_len > 0.4:
			_invisible_wall(Vector3((-14.7 + stair_x - 1.2) * 0.5, y + 0.85, -6.75),
				Vector3(left_len, 1.7, 0.12))
		var right_len := 13.5 - stair_x - 1.2
		if right_len > 0.4:
			_invisible_wall(Vector3((stair_x + 1.2 + 13.5) * 0.5, y + 0.85, -6.75),
				Vector3(right_len, 1.7, 0.12))

	# 屋顶板（留出楼梯出口 + 停机坪）
	_roof_slab()

	# 大堂：前台 + 长椅 + 立柱
	_box(Vector3(-6.0, 0.55, 2.0), Vector3(5.0, 1.0, 0.9), _mat(Color(0.24, 0.28, 0.36), 0.6, 0.2), true)
	_box(Vector3(-6.0, 1.08, 2.0), Vector3(5.2, 0.08, 1.05), _mat(Color(0.16, 0.17, 0.19), 0.5, 0.3), false)
	_label("接 待 台", Vector3(-6.0, 0.72, 2.5), 26, Color(1.0, 0.92, 0.7))
	for sx3 in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_box(Vector3(sx3 * 8.0, FH * 0.5, sz * 5.0), Vector3(0.6, FH, 0.6), trim, true)
	for i in 3:
		_box(Vector3(4.0, 0.45, 4.0 + float(i) * 1.4), Vector3(3.2, 0.1, 0.5), _mat(Color(0.42, 0.30, 0.18), 0.9), false)
		_box(Vector3(4.0, 0.22, 4.0 + float(i) * 1.4), Vector3(3.2, 0.44, 0.4), _mat(Color(0.3, 0.31, 0.33), 0.7, 0.4), false)

	# 天花板灯带 + 大厅灯
	for z in [7.0, 3.0, -1.0, -5.5]:
		_box(Vector3(0, FH - 0.12, z), Vector3(6.0, 0.06, 0.3), _glow(Color(1.0, 0.97, 0.9), 1.5), false)
		var ol := OmniLight3D.new()
		ol.position = Vector3(0, FH - 0.4, z)
		ol.light_color = Color(1.0, 0.95, 0.88)
		ol.light_energy = 3.4
		ol.omni_range = 17.0
		add_child(ol)
	# 楼梯口补光
	for z2 in [-6.0, -9.0]:
		var sl := OmniLight3D.new()
		sl.position = Vector3(-4.0, 8.4, z2)
		sl.light_color = Color(1.0, 0.95, 0.9)
		sl.light_energy = 3.0
		sl.omni_range = 16.0
		add_child(sl)

# ---------------------------------------------------------------- 立面细节
## 石材勒脚 / 幕墙竖梃 / 角柱 / 檐口 / 门廊雨棚 / 台阶 / 门套 / 壁灯
## 都是薄装饰件，除了台阶和雨棚柱（有碰撞）都不参与物理
func _facade_details() -> void:
	var stone := _mat(Color(0.30, 0.31, 0.34), 0.85, 0.1)
	var frame := _mat(Color(0.20, 0.22, 0.26), 0.55, 0.55)
	var canopy_mat := _mat(Color(0.24, 0.26, 0.30), 0.5, 0.45)
	var glow := _glow(Color(0.55, 0.72, 1.0), 1.4)
	var step_mat := _mat(Color(0.46, 0.47, 0.49), 0.8)

	# 基座：把楼体与人行道之间收一道深色石材勒脚，顺便压住地面接缝
	_box(Vector3(-9.0, 0.28, D * 0.5 + 0.12), Vector3(12.0, 0.56, 0.20), stone, false)
	_box(Vector3(9.0, 0.28, D * 0.5 + 0.12), Vector3(12.0, 0.56, 0.20), stone, false)
	_box(Vector3(0.0, 0.28, -D * 0.5 - 0.12), Vector3(W + 0.4, 0.56, 0.20), stone, false)
	for sx in [-1.0, 1.0]:
		_box(Vector3(sx * (W * 0.5 + 0.12), 0.28, 0.0), Vector3(0.20, 0.56, D + 0.4), stone, false)

	# 四角角柱：给玻璃幕墙收边，远看有体量
	for sx2 in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_box(Vector3(sx2 * W * 0.5, H * 0.5, sz * D * 0.5),
				Vector3(0.9, H, 0.9), frame, false)

	# 檐口：屋顶下沿一道出挑
	_box(Vector3(0.0, H - 0.18, D * 0.5 + 0.14), Vector3(W + 0.5, 0.36, 0.36), frame, false)
	_box(Vector3(0.0, H - 0.18, -D * 0.5 - 0.14), Vector3(W + 0.5, 0.36, 0.36), frame, false)
	for sx3 in [-1.0, 1.0]:
		_box(Vector3(sx3 * (W * 0.5 + 0.14), H - 0.18, 0.0), Vector3(0.36, 0.36, D + 0.5), frame, false)

	# 幕墙竖梃：2~3 层前立面
	for f in range(1, FLOORS):
		var y0 := float(f) * FH
		for i in 13:
			var mx := -14.0 + 2.3333 * float(i)
			_box(Vector3(mx, y0 + 1.75, D * 0.5 + 0.08), Vector3(0.07, 2.3, 0.14), frame, false)
	# 一层两侧橱窗竖梃（中间 6m 是门洞，不放）
	for sx4 in [-1.0, 1.0]:
		for i2 in 5:
			var mx2: float = sx4 * (3.6 + 2.4 * float(i2))
			_box(Vector3(mx2, 1.80, D * 0.5 + 0.08), Vector3(0.07, 1.8, 0.14), frame, false)
	# 侧立面 / 背立面竖梃
	for sx5 in [-1.0, 1.0]:
		for f2 in FLOORS:
			for i3 in 7:
				var mz := -7.8 + 2.6 * float(i3)
				_box(Vector3(sx5 * (W * 0.5 + 0.07), float(f2) * FH + 1.9, mz),
					Vector3(0.14, 1.6, 0.07), frame, false)
	for f3 in FLOORS:
		for i4 in 11:
			var mx3 := -13.0 + 2.6 * float(i4)
			_box(Vector3(mx3, float(f3) * FH + 1.9, -D * 0.5 - 0.07),
				Vector3(0.07, 1.6, 0.14), frame, false)

	# 门廊：雨棚 + 两根柱子 + 蓝色灯带
	_box(Vector3(0.0, 3.36, D * 0.5 + 1.9), Vector3(13.0, 0.22, 3.8), canopy_mat, false)
	_box(Vector3(0.0, 3.23, D * 0.5 + 1.6), Vector3(11.0, 0.05, 0.14), glow, false)
	_box(Vector3(0.0, 3.36, D * 0.5 + 3.82), Vector3(13.0, 0.07, 0.06), glow, false)
	for sx6 in [-1.0, 1.0]:
		_box(Vector3(sx6 * 5.7, 1.6, D * 0.5 + 2.7), Vector3(0.34, 3.2, 0.34), frame, true)

	# 门套
	for sx7 in [-1.0, 1.0]:
		_box(Vector3(sx7 * 3.12, 1.55, D * 0.5 + 0.04), Vector3(0.28, 3.1, 0.42), frame, false)
	_box(Vector3(0.0, 3.12, D * 0.5 + 0.04), Vector3(6.6, 0.30, 0.42), frame, false)

	# 台阶：广场 0.14 → 室内 0.20，两级各 3cm
	_box(Vector3(0.0, 0.015, D * 0.5 + 0.62), Vector3(7.4, 0.03, 1.24), step_mat, true)
	_box(Vector3(0.0, 0.045, D * 0.5 + 0.20), Vector3(6.8, 0.03, 0.60), step_mat, true)

	# 门廊壁灯
	for sx8 in [-1.0, 1.0]:
		_box(Vector3(sx8 * 7.6, 2.95, D * 0.5 + 0.12), Vector3(0.46, 0.10, 0.06), glow, false)

func _roof_slab() -> void:
	var trim := _mat(Color(0.30, 0.31, 0.33), 0.9)
	var y := H + 0.13
	# 围绕楼梯井 (x 10.0..13.4, z -9.2..-6.8) 拼板
	# 楼梯从 x -12 一路升到 x 12，所以 z -9.2..-6.8 这条通槽整段都不能盖板，否则爬到一半撞头
	_box(Vector3(-2.5, y, 1.6), Vector3(25.0, 0.26, 16.8), trim, true)     # x -15..10, z -6.8..10
	_box(Vector3(-2.5, y, -9.6), Vector3(25.0, 0.26, 0.8), trim, true)     # x -15..10, z -10..-9.2
	# 楼梯井西半段封顶：玩家在楼梯 x<7.6 处头顶低于楼板，不会撞头；
	# 只留 x 7.6~13.4 的井口当出口（原来整条 29m 的长洞，从屋顶走过去必掉）
	_box(Vector3(-3.85, y, -8.0), Vector3(22.3, 0.26, 2.4), trim, true)
	_box(Vector3(14.2, y, 0.0), Vector3(1.6, 0.26, D), trim, true)
	_box(Vector3(11.7, y, -9.6), Vector3(3.4, 0.26, 0.8), trim, true)
	# 楼梯井只留 z -9.2~-6.8 这一段，其余全部封顶（原来 z 3.2 起才铺板，中间 10m 是空洞）
	_box(Vector3(11.7, y, 1.6), Vector3(3.4, 0.26, 16.8), trim, true)
	# 楼梯井口护栏：西 / 南 / 北三面围住，北侧只留 x 12.1~13.4 的出口
	var rail_h := 0.95
	var rail_t := 0.18
	_box(Vector3(7.25, y + rail_h * 0.5, -8.0), Vector3(rail_t, rail_h, 2.4), trim, true)
	_box(Vector3(10.5, y + rail_h * 0.5, -9.2), Vector3(5.9, rail_h, rail_t), trim, true)
	_box(Vector3(9.6, y + rail_h * 0.5, -6.8), Vector3(4.1, rail_h, rail_t), trim, true)
	# 女儿墙
	for sx in [-1.0, 1.0]:
		_box(Vector3(sx * (W * 0.5 - 0.2), H + 0.75, 0), Vector3(0.3, 1.0, D), trim, true)
	for sz in [-1.0, 1.0]:
		_box(Vector3(0, H + 0.75, sz * (D * 0.5 - 0.2)), Vector3(W, 1.0, 0.3), trim, true)

# ---------------------------------------------------------------- 楼梯
func _stairs() -> void:
	var step_n := 36
	# 楼梯要一路升到屋顶板【顶面】(H+0.26)，否则楼梯顶、平台、屋顶之间差 0.26，
	# 玩家会在板边卡住甚至穿进板里
	var top := H + 0.26
	var rise := top / float(step_n)
	var run := 24.0 / float(step_n)
	var mat := _mat(Color(0.44, 0.45, 0.47), 0.9)
	var rail := _mat(Color(0.26, 0.28, 0.32), 0.5, 0.6)
	for i in step_n:
		var h: float = rise * float(i + 1)
		var x: float = -12.0 + run * (float(i) + 0.5)
		# 台阶只做外观：碰撞交给下面那块整斜面，否则实心台阶会把玩家一级级顶回去
		_box(Vector3(x, h * 0.5, -8.0), Vector3(run * 1.02, h, 2.0), mat, false)
		# 但子弹得挡住：楼梯是实心结构，子弹不能从台阶里穿过去。
		# 用子弹专用层——玩家仍然走斜面，不会被一级级台阶顶回来。
		BulletBlock.add(bullet_blockers, Vector3(x, h * 0.5, -8.0),
			Vector3(run * 1.02, h, 2.0))
	# 整块斜面碰撞体（玩家沿斜面平滑走上去，不会被台阶卡住）
	var ang := atan2(top, 24.0)
	var ramp_len := sqrt(24.0 * 24.0 + top * top)
	var body := StaticBody3D.new()
	body.position = Vector3(0.0, top * 0.5 - 0.18, -8.0)
	body.rotation.z = ang
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(ramp_len, 0.36, 2.0)
	cs.shape = sh
	body.add_child(cs)
	add_child(body)
	# 扶手 + 碰撞挡墙：楼梯只有 2m 宽，玩家斜着走会从侧面掉下去
	for sz in [-1.0, 1.0]:
		var bar := _box(Vector3(0.0, top * 0.5 + 0.9, -8.0 + sz * 1.02), Vector3(24.6, 0.08, 0.08), rail, false)
		bar.rotation.z = -ang
		var wall := StaticBody3D.new()
		wall.position = Vector3(0.0, top * 0.5 + 0.35, -8.0 + sz * 1.04)
		wall.rotation.z = ang
		var wcs := CollisionShape3D.new()
		var wsh := BoxShape3D.new()
		wsh.size = Vector3(ramp_len, 1.25, 0.10)
		wcs.shape = wsh
		wall.add_child(wcs)
		add_child(wall)
	# 顶端平台：接斜面与屋顶板（楼梯井 x 10~13.4 / z -9.2~-6.8 的后半段）
	_box(Vector3(12.7, top - 0.18, -8.0), Vector3(1.5, 0.36, 2.4), mat, true)
	# 顶端通往屋顶的门框：给玩家一个明确的"从这里出去"的目标
	var door_mat := _mat(Color(0.26, 0.28, 0.31), 0.6, 0.5)
	for dx in [11.78, 13.22]:
		_box(Vector3(dx, top + 0.95, -6.74), Vector3(0.22, 1.9, 0.22), door_mat, true)
	_box(Vector3(12.5, top + 1.86, -6.74), Vector3(1.88, 0.16, 0.24), door_mat, true)
	_label("停 机 坪", Vector3(12.5, top + 1.62, -6.66), 26, Color(1.0, 0.92, 0.66), PI)
	# 地面引导箭头
	var arrow_mat := _mat(Color(0.95, 0.78, 0.3), 0.7)
	for k in 3:
		_box(Vector3(12.5, top + 0.02, -7.9 + float(k) * 0.42), Vector3(0.5, 0.02, 0.16), arrow_mat, false)
	# 梯口提示
	_label("↑ 楼顶停机坪", Vector3(-11.0, 1.9, -6.6), 30, Color(1.0, 0.9, 0.55))

# ---------------------------------------------------------------- 楼顶停机坪
func _helipad() -> void:
	var pad := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 7.0
	cm.bottom_radius = 7.0
	cm.height = 0.08
	cm.radial_segments = 40
	pad.mesh = cm
	# 圆盘底面正好坐在屋顶板上（板顶 H+0.26），顶面 H+0.34
	pad.position = Vector3(-2.0, H + 0.30, 0.0)
	pad.material_override = _mat(Color(0.17, 0.18, 0.20), 0.9)
	add_child(pad)
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 6.4
	tm.outer_radius = 7.0
	tm.rings = 44
	tm.ring_segments = 6
	ring.mesh = tm
	# 压扁成一道贴地黄环，不再是一个半埋在圆盘里的粗圆环
	ring.position = Vector3(-2.0, H + 0.345, 0.0)
	ring.scale = Vector3(1.0, 0.06, 1.0)
	ring.material_override = _glow(Color(0.95, 0.78, 0.25), 0.7)
	add_child(ring)
	# H 标识（原来埋在圆盘里，看不见）
	var hm := _mat(Color(0.92, 0.92, 0.90), 0.8)
	for sx in [-1.0, 1.0]:
		_box(Vector3(-2.0 + sx * 1.6, H + 0.345, 0.0), Vector3(0.55, 0.012, 4.6), hm, false)
	_box(Vector3(-2.0, H + 0.345, 0.0), Vector3(3.2, 0.012, 0.55), hm, false)
	# 边灯
	for i in 8:
		var a := TAU * float(i) / 8.0
		var lp := OmniLight3D.new()
		lp.position = Vector3(-2.0 + cos(a) * 7.6, H + 0.7, sin(a) * 7.6)
		lp.light_color = Color(0.4, 0.62, 1.0)
		lp.light_energy = 0.9
		lp.omni_range = 5.0
		add_child(lp)

	# 玩家直升机（起落架贴着停机坪，不再悬空半米）
	_spawn_station_heli()

## 停机坪直升机：开局与死亡复位共用同一套摆放（位置 / 朝向一致）
func _spawn_station_heli() -> void:
	heli = PlayerHeli.new()
	heli.name = "StationHeli"
	heli.position = Vector3(-2.0, H + 0.24, 0.0)
	heli.rotation.y = PI * 0.5
	heli.main = main
	heli.owner_station = self
	add_child(heli)

## 载具复位：停机坪直升机回坪、机体血量与导弹补满（被击落的那架也重新造一台）
func reset_heli() -> void:
	if heli != null and is_instance_valid(heli):
		# 玩家可能正开着这一架：直接 queue_free 会让 player.current_heli 变悬空引用，
		# 之后任何 get_rid()/global_position 都会抛 previously freed instance。
		# 先在原地请他下机（exit_heli 会清掉 current_heli 并恢复步行状态），再释放。
		if player != null and is_instance_valid(player) \
				and player.get("current_heli") == heli and heli.has_method("exit_heli"):
			heli.call("exit_heli")
		if main != null and main.has_method("free_vehicle_camera"):
			main.free_vehicle_camera(heli)
		heli.queue_free()
	heli = null
	_spawn_station_heli()

## 停机坪直升机被击毁：立刻清掉字段（PlayerHeli._crash 里回调）。
## 不能等 queue_free 之后靠 _update 轮询兜底——在那之前外部读 station.heli
## 拿到的是已释放实例，按 Node 类型赋值会抛 "previously freed instance"
func on_heli_destroyed(h: Node) -> void:
	if heli == h or heli == null or not is_instance_valid(heli):
		heli = null

# ---------------------------------------------------------------- 局前：警车 / 警力
func _make_police_car(pos: Vector3, yaw: float) -> Node3D:
	var root := Node3D.new()
	root.position = pos
	root.rotation.y = yaw
	add_child(root)
	var white := _mat(Color(0.88, 0.89, 0.91), 0.35, 0.25)
	var black := _mat(Color(0.07, 0.08, 0.09), 0.55, 0.3)
	var blue := _mat(Color(0.06, 0.16, 0.42), 0.4, 0.3)
	var glass := _mat(Color(0.09, 0.13, 0.18), 0.1, 0.8)

	_box(Vector3(0, 0.62, 0), Vector3(1.86, 0.56, 4.4), white, false, root)
	_box(Vector3(0, 0.60, 0.1), Vector3(1.88, 0.20, 4.42), blue, false, root)
	_box(Vector3(0, 1.02, -0.2), Vector3(1.62, 0.46, 2.0), glass, false, root)
	_box(Vector3(0, 1.26, -0.2), Vector3(1.68, 0.08, 2.05), white, false, root)
	for sx in [-1.0, 1.0]:
		_box(Vector3(sx * 0.52, 1.32, -0.2), Vector3(0.5, 0.10, 0.6), _glow(Color(0.25, 0.4, 1.0) if sx < 0 else Color(1.0, 0.2, 0.15), 1.4), false, root)
	for sx2 in [-0.86, 0.86]:
		for sz in [-1.42, 1.42]:
			var wheel := MeshInstance3D.new()
			var wm := CylinderMesh.new()
			wm.top_radius = 0.34
			wm.bottom_radius = 0.34
			wm.height = 0.26
			wm.radial_segments = 10
			wheel.mesh = wm
			wheel.rotation.z = PI * 0.5
			wheel.position = Vector3(sx2, 0.34, sz)
			wheel.material_override = black
			root.add_child(wheel)
	_box(Vector3(0, 0.62, 2.2), Vector3(1.5, 0.12, 0.06), _glow(Color(1.0, 0.95, 0.8), 0.6), false, root)
	_box(Vector3(0, 0.62, -2.2), Vector3(1.5, 0.1, 0.06), _glow(Color(0.8, 0.12, 0.1), 0.6), false, root)

	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(1.9, 1.3, 4.4)
	cs.shape = sh
	cs.position = Vector3(0, 0.66, 0)
	body.add_child(cs)
	root.add_child(body)
	main.register_parked_car(root, Color(0.88, 0.89, 0.91), true, {}, "police")
	return root

func _station_cop(pos: Vector3, yaw: float) -> StationCop:
	var c := StationCop.new()
	c.node = _cop(pos, yaw)
	c.base_y = pos.y
	c.fire_cd = randf_range(0.9, 2.0)
	return c

## 敌对时才拔枪：手枪模型 + 枪口光 + 枪声
func _arm_cop(c: StationCop) -> void:
	if c == null or not c.alive or c.gun != null:
		return
	if c.node == null or not is_instance_valid(c.node):
		return
	var g := Weapons.build_model("pistol", 0.62)
	g.position = Vector3(0.228, 1.10, -0.20)
	g.rotation.y = 0.06
	g.rotation.x = -0.18
	c.node.add_child(g)
	c.gun = g
	var lt := OmniLight3D.new()
	lt.light_color = Color(1.0, 0.86, 0.52)
	lt.light_energy = 0.0
	lt.omni_range = 5.5
	lt.position = Vector3(0.228, 1.10, -0.44)
	c.node.add_child(lt)
	c.muzzle = lt
	var ap := AudioStreamPlayer3D.new()
	ap.stream = S_PISTOL
	ap.volume_db = -7.0
	ap.max_distance = 110.0
	c.node.add_child(ap)
	c.snd = ap

func _cop(pos: Vector3, yaw: float) -> Node3D:
	var root := Node3D.new()
	root.position = pos
	root.rotation.y = yaw
	add_child(root)
	var uniform := _mat(Color(0.10, 0.15, 0.28), 0.85)
	var skin := _mat(Color(0.82, 0.66, 0.53), 0.8)
	var dark := _mat(Color(0.07, 0.07, 0.08), 0.8)
	_box(Vector3(0, 1.30, 0), Vector3(0.38, 0.30, 0.23), uniform, false, root)
	_box(Vector3(0, 1.05, 0), Vector3(0.33, 0.26, 0.20), uniform, false, root)
	_box(Vector3(0, 1.46, 0), Vector3(0.10, 0.09, 0.10), skin, false, root)
	var head := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.11
	sm.height = 0.22
	sm.radial_segments = 12
	sm.rings = 7
	head.mesh = sm
	head.position = Vector3(0, 1.58, 0)
	head.material_override = skin
	root.add_child(head)
	var cap := MeshInstance3D.new()
	var cm := SphereMesh.new()
	cm.radius = 0.117
	cm.height = 0.234
	cm.radial_segments = 12
	cm.rings = 6
	cap.mesh = cm
	cap.position = Vector3(0, 1.61, 0)
	cap.scale = Vector3(1.02, 0.6, 1.02)
	cap.material_override = uniform
	root.add_child(cap)
	for sx in [-1.0, 1.0]:
		_box(Vector3(sx * 0.24, 1.26, 0), Vector3(0.10, 0.44, 0.11), uniform, false, root)
		_box(Vector3(sx * 0.10, 0.45, 0), Vector3(0.14, 0.9, 0.16), uniform, false, root)
		_box(Vector3(sx * 0.10, 0.03, 0.05), Vector3(0.13, 0.07, 0.24), dark, false, root)
	# 腰带 + 枪套
	_box(Vector3(0, 0.92, 0), Vector3(0.35, 0.06, 0.22), dark, false, root)
	_box(Vector3(0.19, 0.80, 0.02), Vector3(0.08, 0.16, 0.10), dark, false, root)
	return root

func _yard() -> void:
	var pad := _mat(Color(0.30, 0.31, 0.33), 0.9)
	# 这块地坪正好填进人行道挖掉的洞里（顶面与人行道同为 y=0.14），
	# 所以必须自带碰撞，玩家 / 警车才站得住
	_box(Vector3(0, -0.025, D * 0.5 + 6.0), Vector3(W + 6.0, 0.05, 12.0), pad, true)
	# 车位线：4 台警车左右各一条，白色细线略高于地面
	var line := _mat(Color(0.82, 0.83, 0.84), 0.75)
	for i in 5:
		_box(Vector3(-12.0 + float(i) * 6.0, 0.008, D * 0.5 + 6.2),
			Vector3(0.09, 0.014, 4.4), line, false)
	# 4 辆警车（可驾驶）
	for i in 4:
		var x := -9.0 + float(i) * 6.0
		var pc := _make_police_car(Vector3(x, 0.0, D * 0.5 + 4.2), 0.0)
		yard_cars.append(pc)
	# 5 名警察 + 1 名重装兵
	var spots := [
		Vector3(-8.0, 0.0, D * 0.5 + 7.4), Vector3(-4.4, 0.0, D * 0.5 + 7.8),
		Vector3(4.2, 0.0, D * 0.5 + 7.6), Vector3(7.8, 0.0, D * 0.5 + 7.2),
		Vector3(0.0, 0.0, D * 0.5 + 8.4),
	]
	for i in spots.size():
		idle_cops.append(_station_cop(spots[i], PI + (float(i) - 2.0) * 0.25))
	heavy = Heavy.new()
	heavy.name = "StationHeavy"
	add_child(heavy)
	heavy.setup(main, Vector3(-2.0, 0.0, D * 0.5 + 6.2))
	heavy.visible = true

func _signs() -> void:
	# 门头警徽 + 文字
	_box(Vector3(0, 5.45, D * 0.5 + 0.3), Vector3(14.0, 1.5, 0.3), _mat(Color(0.10, 0.16, 0.34), 0.7, 0.2), false)
	_box(Vector3(0, 5.45, D * 0.5 + 0.46), Vector3(13.4, 1.2, 0.05), _mat(Color(0.12, 0.20, 0.44), 0.6, 0.2), false)
	_label("警 察 局", Vector3(0, 5.55, D * 0.5 + 0.52), 100, Color(1.0, 0.97, 0.9))
	_label("POLICE  DEPARTMENT", Vector3(0, 5.02, D * 0.5 + 0.52), 32, Color(0.72, 0.84, 1.0))
	_label("楼顶停机坪 · 禁止擅动警用航空器", Vector3(0, 4.5, D * 0.5 + 0.52), 24, Color(1.0, 0.72, 0.45))
	# 门口蓝色灯带
	_box(Vector3(0, 3.42, D * 0.5 + 0.42), Vector3(14.0, 0.06, 0.06), _glow(Color(0.3, 0.55, 1.0), 1.6), false)
	var bl := OmniLight3D.new()
	bl.position = Vector3(0, 3.2, D * 0.5 + 1.2)
	bl.light_color = Color(0.4, 0.6, 1.0)
	bl.light_energy = 2.0
	bl.omni_range = 12.0
	add_child(bl)

# ---------------------------------------------------------------- 追击
## 玩家先动手打警察 → 站岗警察与重装兵还击，同时 4 辆警车出动
func on_attacked() -> void:
	if hostile:
		return
	hostile = true
	if player != null and player.has_method("add_wanted"):
		player.add_wanted(3)
	for c in idle_cops:
		if c != null and c.alive:
			c.hostile = true
			_arm_cop(c)
	if heavy != null and is_instance_valid(heavy):
		heavy.set("hostile", true)
	if chasing:
		if player != null and player.has_method("show_toast"):
			player.show_toast("袭警 · 警察局进入警戒", Color(1.0, 0.55, 0.32))
		return
	_launch_squads("袭警 · 警察局全员出动！")

func on_heli_taken() -> void:
	if chasing:
		return
	# 重装兵是院子里本来就有的单位：活着才进入敌对，绝不在原位"复活"一个死人
	if heavy != null and is_instance_valid(heavy) and not bool(heavy.get("dead")):
		heavy.set("hostile", true)
	if player != null and player.has_method("add_wanted"):
		player.add_wanted(3)
	_launch_squads("警用直升机被盗 · 警力正从远处赶来！")

func _launch_squads(msg: String) -> void:
	chasing = true
	# 局门口一辆都不许原地刷：全部从玩家 70m 外的路口分批赶来，首批也要等 3.5 秒。
	# 偷直升机时玩家就在停机坪上，旧做法等于"脚边变出一堆警察"。
	squad_q.clear()
	for i in SQUAD_COUNT:
		squad_q.append({"crew": SQUAD_CREW,
			"t": SQUAD_FIRST_DELAY + SQUAD_GAP * float(i), "idx": i})
	if main != null:
		# 如果此前是总局的波次警力在追，先撤掉，别两套警察同时在场
		var old = main.get("police")
		if old != null and is_instance_valid(old) and old != self and old.has_method("despawn_all"):
			old.despawn_all()
		main.police = self
	if player != null and player.has_method("show_toast"):
		player.show_toast(msg, Color(1.0, 0.4, 0.32))

## 错峰出队：每队都从 70m 外的路口生成，让它们自己开车过来
func _process_squad_queue(delta: float) -> void:
	if squad_q.is_empty():
		return
	for it in squad_q:
		it["t"] = float(it["t"]) - delta
	while not squad_q.is_empty() and float(squad_q[0]["t"]) <= 0.0:
		var it: Dictionary = squad_q.pop_front()
		_spawn_squad_from_road(int(it["crew"]), int(it["idx"]))

func _spawn_squad_from_road(crew: int, idx: int) -> void:
	if main == null or not is_instance_valid(main) or main.player_node == null:
		return
	# 高度由 police_spawn_point_far 给（桥上就是桥面），不要压成 0.6
	var p: Vector3 = main.police_spawn_point_far(SPAWN_MIN_DIST, idx)
	var u := PoliceSquad.new()
	u.name = "StationSquad%d" % (idx + 1)
	main.add_child(u)
	u.setup(main, p, crew, self, 999.0, idx % 4)
	squads.append(u)

# ---------------------------------------------------------------- 供 Main 调用的查询接口
func scan_hit(origin: Vector3, dir: Vector3, max_d: float) -> Dictionary:
	var best: Dictionary = {}
	var bd := max_d
	for u in squads:
		if u == null or not is_instance_valid(u) or not u.has_method("scan_hit"):
			continue
		var r: Dictionary = u.scan_hit(origin, dir, bd)
		if not r.is_empty() and float(r["d"]) <= bd:
			bd = float(r["d"])
			best = r
	if heavy != null and is_instance_valid(heavy) and heavy.has_method("scan_hit"):
		var rh: Dictionary = heavy.scan_hit(origin, dir, bd)
		if not rh.is_empty() and float(rh["d"]) <= bd:
			bd = float(rh["d"])
			best = rh
	# 站岗警察（idx 用 2000+ 区分，unit 是警察局自己）
	for i in idle_cops.size():
		var c: StationCop = idle_cops[i]
		if c == null or not c.alive or c.node == null or not is_instance_valid(c.node):
			continue
		var body := HitBody.body_for(c.node.global_position, 1.0)
		var hb: Dictionary = HitBody.ray_hit(origin, dir, body, bd)
		if hb.is_empty():
			continue
		bd = float(hb["d"])
		var pt := HitBody.part_of(float(hb["y"]) - c.node.global_position.y, 1.0)
		best = {"d": bd, "unit": self, "idx": 2000 + i,
			"part": pt["part"], "mul": pt["mul"]}
	return best

func cop_rids() -> Array:
	var out: Array = []
	for u in squads:
		if u != null and is_instance_valid(u) and u.has_method("cop_rids"):
			out.append_array(u.cop_rids())
	return out

## 被车辆撞击：站岗警察 + 重装兵 + 派出的小队都算
func car_hit_cops(car_pos: Vector3, forward: Vector3, speed: float,
		half_w := 1.5, nose := 2.2) -> bool:
	var hit := false
	# 站岗警察
	for i in idle_cops.size():
		var c: StationCop = idle_cops[i]
		if c == null or not c.alive or c.node == null or not is_instance_valid(c.node):
			continue
		if not CombatBalance.car_box_hit(c.node.global_position, car_pos, forward,
				half_w, nose):
			continue
		hit = true
		_car_hit_station_cop(c, i, forward, speed)
	# 重装兵
	if heavy != null and is_instance_valid(heavy) and not bool(heavy.get("dead")):
		if CombatBalance.car_box_hit(heavy.global_position + Vector3(0.0, 1.0, 0.0),
				car_pos, forward, half_w, nose):
			hit = true
			heavy.call("car_hit", forward, speed)
	# 派出的小队
	for u in squads:
		if u == null or not is_instance_valid(u) or not u.has_method("car_hit_cops"):
			continue
		if bool(u.call("car_hit_cops", car_pos, forward, speed, half_w, nose)):
			hit = true
	return hit

## 站岗警察被车撞：扣血 + 掀翻
func _car_hit_station_cop(c: StationCop, idx: int, forward: Vector3, speed: float) -> void:
	# 0.45s 内同一名站岗警察只结算一次（否则车经过的每一帧都在扣血 / 刷新硬直）
	# 例外：冷却期间来了一记明显更快的撞击照常结算
	if c.ram_cool > 0.0 and speed <= c.ram_spd * 1.3 + 0.5:
		return
	c.ram_cool = 0.45
	c.ram_spd = speed
	var dmg := CombatBalance.car_ram_damage(speed)
	if dmg > 0.0:
		c.hp -= dmg
	if c.hp <= 0.0:
		_kill_cop(c)
		return
	# 没死：掀翻，硬直期间不开火
	c.stun = maxf(c.stun, 0.85)
	c.knock = forward * clampf(speed * 0.5, 0.0, 10.0)
	c.fall_t = 0.0
	c.fall_target = PI * 0.5 * (1.0 if randf() < 0.5 else -1.0)
	on_attacked()
	if c.hostile:
		_arm_cop(c)

func hit_cop(idx: int, dmg: float) -> bool:
	var i := idx - 2000
	if i < 0 or i >= idle_cops.size():
		return false
	var c: StationCop = idle_cops[i]
	if c == null or not c.alive or c.node == null or not is_instance_valid(c.node):
		return false
	c.hp -= dmg
	if c.hp <= 0.0:
		_kill_cop(c)
		return true
	# 只是中枪没倒：拔枪还击，并让整个警察局进入敌对
	on_attacked()
	if c.hostile:
		_arm_cop(c)
	return false

func dist_to_player() -> float:
	var best := 9999.0
	for u in squads:
		if u != null and is_instance_valid(u) and u.has_method("dist_to_player"):
			best = minf(best, float(u.dist_to_player()))
	if heavy != null and is_instance_valid(heavy) and not heavy.dead:
		best = minf(best, float(heavy.dist_to_player()))
	return best

func on_unit_cleared(unit: Node) -> void:
	squads.erase(unit)

## 玩家被击倒 / 被捕：追击小队撤离，警察局解除通缉
func despawn_all() -> void:
	for u in squads:
		if u != null and is_instance_valid(u) and u.has_method("despawn"):
			u.despawn()
	squads.clear()
	chasing = false
	cleared_notified = false
	if main != null and main.get("police") == self:
		main.police = null

func blast(pos: Vector3, radius: float, dmg: float) -> void:
	for u in squads:
		if u != null and is_instance_valid(u) and u.has_method("blast"):
			u.blast(pos, radius, dmg)
	if heavy != null and is_instance_valid(heavy) and heavy.has_method("blast"):
		heavy.blast(pos, radius, dmg)
	for c in idle_cops:
		if c == null or not c.alive or c.node == null or not is_instance_valid(c.node):
			continue
		var d: float = c.node.global_position.distance_to(pos)
		if d > radius:
			continue
		var f := clampf(1.0 - d / radius, 0.25, 1.0)
		c.hp -= dmg * f
		# 冲击波把人掀开一点
		var away: Vector3 = c.node.global_position - pos
		away.y = 0.0
		if away.length() > 0.05:
			c.node.global_position += away.normalized() * 0.35 * f
		if c.hp <= 0.0:
			_kill_cop(c)

func drop_position(idx: int) -> Vector3:
	var i := idx - 2000
	if i >= 0 and i < idle_cops.size() and idle_cops[i].node != null:
		return idle_cops[i].node.global_position
	return global_position

func _kill_cop(c: StationCop) -> void:
	if c == null or not c.alive:
		return
	c.hp = 0.0
	c.alive = false
	cops_down += 1
	c.fall_t = 0.0
	c.fall_target = (PI * 0.5) * (1.0 if randf() < 0.5 else -1.0)
	if c.muzzle != null:
		c.muzzle.light_energy = 0.0
	if main != null:
		if main.has_method("blood_fx"):
			main.blood_fx(c.node.global_position + Vector3(0.0, 1.1, 0.0), Vector3.UP)
		if main.has_method("_add_blood_pool"):
			main._add_blood_pool(c.node.global_position)
		if main.has_method("panic_near"):
			main.panic_near(c.node.global_position, 18.0)
	on_attacked()

# ---------------------------------------------------------------- 站岗警察行为
func _update_idle_cops(delta: float) -> void:
	for c in idle_cops:
		if c == null or c.node == null or not is_instance_valid(c.node):
			continue
		# 倒地：绕脚底翻倒并轻微下沉
		if not c.alive:
			if c.fall_t < 1.0:
				c.fall_t = minf(1.0, c.fall_t + delta * 3.4)
				var k := 1.0 - pow(1.0 - c.fall_t, 3.0)
				c.node.rotation.z = c.fall_target * k
				c.node.position.y = c.base_y + 0.12 * k
			continue
		if c.muzzle != null and c.muzzle.light_energy > 0.0:
			c.muzzle.light_energy = maxf(0.0, c.muzzle.light_energy - delta * 42.0)
		# 被车撞飞：翻滚着滑出去，硬直期间不开枪
		if c.stun > 0.0:
			c.stun = maxf(0.0, c.stun - delta)
			c.node.global_position += c.knock * delta
			c.knock = c.knock.move_toward(Vector3.ZERO, 7.0 * delta)
			c.fall_t = minf(1.0, c.fall_t + delta * 3.4)
			var k := 1.0 - pow(1.0 - c.fall_t, 3.0)
			c.node.rotation.z = c.fall_target * k
			c.node.position.y = c.base_y + 0.12 * k
			continue
		# 硬直结束：站起来（回到站姿）
		if c.fall_t > 0.0:
			c.fall_t = maxf(0.0, c.fall_t - delta * 2.0)
			var k2 := 1.0 - pow(1.0 - c.fall_t, 3.0)
			c.node.rotation.z = c.fall_target * k2
			c.node.position.y = c.base_y + 0.12 * k2
		# 没被打过就一直站岗：不转身、不举枪、不开枪
		if not c.hostile:
			continue
		if c.gun == null:
			_arm_cop(c)
		if player == null or not is_instance_valid(player):
			continue
		var to: Vector3 = player.global_position - c.node.global_position
		to.y = 0.0
		var dist := to.length()
		var want_yaw := atan2(to.x, to.z)
		if dist > 0.15:
			c.node.rotation.y = lerp_angle(c.node.rotation.y, want_yaw, 1.0 - exp(-5.0 * delta))
		# 交火后不再钉死在岗哨上：每 1.2~2.2 秒沿横向挪 1~2.4m（左右交替）
		if c.home == Vector3.ZERO:
			c.home = c.node.global_position
		c.shuffle_t -= delta
		if c.shuffle_t <= 0.0:
			c.shuffle_t = randf_range(1.2, 2.2)
			c.shuffle_dir = 1.0 if randf() < 0.5 else -1.0
		var lateral: Vector3 = Vector3(to.z, 0.0, -to.x).normalized() * c.shuffle_dir * 1.7
		var goal: Vector3 = c.home + lateral
		if dist < 6.0:
			goal -= to.normalized() * 1.6      # 贴太近往后退
		var step: Vector3 = goal - c.node.global_position
		step.y = 0.0
		if step.length() > 0.05:
			c.node.global_position += step.limit_length(2.6 * delta)
		c.fire_cd -= delta
		if dist > 42.0 or c.fire_cd > 0.0:
			continue
		if float(player.get("hp")) <= 0.0:
			continue
		if absf(wrapf(want_yaw - c.node.rotation.y, -PI, PI)) > 0.38:
			continue
		c.fire_cd = randf_range(1.4, 2.3)
		_cop_fire(c)

func _cop_fire(c: StationCop) -> void:
	if c == null or not c.alive or c.node == null or not is_instance_valid(c.node):
		return
	var origin: Vector3 = c.node.global_position + Vector3(0.0, 1.16, 0.0) - c.node.global_transform.basis.z * 0.32
	var aim: Vector3 = player.global_position + Vector3(0.0, 1.1, 0.0)
	var dir := (aim - origin).normalized()
	var sp := 0.045
	dir = (dir + Vector3(randf_range(-sp, sp), randf_range(-sp, sp) * 0.5, randf_range(-sp, sp))).normalized()
	var endp: Vector3 = origin + dir * 70.0
	var wall_d := 70.0
	var space := get_world_3d().direct_space_state
	if space != null:
		var q := PhysicsRayQueryParameters3D.create(origin, endp)
		var ex: Array[RID] = []
		# 玩家本体必须排除，否则射线每次都停在玩家身上 → 被判 blocked，
		# 站岗警察其实一发都打不中（旧版就是这个症状）
		if player is CollisionObject3D:
			ex.append((player as CollisionObject3D).get_rid())
		if c.node is CollisionObject3D:
			ex.append((c.node as CollisionObject3D).get_rid())
		q.exclude = ex
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			endp = hit["position"]
			wall_d = origin.distance_to(endp)
	# 命中判定：弹道在打到墙之前擦中玩家才算
	var to_p := aim - origin
	var along := to_p.dot(dir)
	var hit_player := along > 0.5 and along < wall_d \
		and (to_p - dir * along).length() < 0.5
	if hit_player:
		endp = origin + dir * along
	if main != null and main.has_method("tracer_fx"):
		main.tracer_fx(origin, endp)
	if c.muzzle != null:
		c.muzzle.light_energy = 3.2
	if c.snd != null:
		c.snd.pitch_scale = randf_range(0.94, 1.08)
		c.snd.play()
	if not hit_player:
		if wall_d < 70.0 and main != null and main.has_method("impact_fx"):
			main.impact_fx(endp, (origin - endp).normalized(), false)
	elif player != null and player.has_method("take_damage_routed"):
		var d := origin.distance_to(player.global_position)
		var chance := 0.45
		if main != null and main.has_method("enemy_hit_chance"):
			chance = float(main.enemy_hit_chance(d, 0.55, 50.0, 0.06))
		if randf() < chance:
			player.take_damage_routed(4.5 * clampf(1.0 - d / 60.0, 0.5, 1.0), 4.0)

func _process(delta: float) -> void:
	# 撞人冷却
	for c in idle_cops:
		if c != null and c.ram_cool > 0.0:
			c.ram_cool = maxf(0.0, c.ram_cool - delta)
	# 根因修复：直升机坠毁后自身被释放，但 heli 字段仍指向已释放实例，
	# 外部（Main.nearest_heli 等）取用时会抛"invalid previously freed instance"
	# 注意：已释放实例 == null 会得到 true，写 `heli != null and not is_instance_valid`
	# 永远进不来；必须用 typeof 判断"曾经是个对象"
	if typeof(heli) == TYPE_OBJECT and not is_instance_valid(heli):
		heli = null
	if not squad_q.is_empty():
		_process_squad_queue(delta)
	# 重装兵阵亡也计入"警察局警力被击倒数"（任务完成判定用）
	if not heavy_counted and heavy != null and is_instance_valid(heavy) \
			and bool(heavy.get("dead")):
		heavy_counted = true
		cops_down += 1
	_update_idle_cops(delta)
	if cleared_notified:
		return
	# 甩掉追兵：所有小队都被拉开 110m 超过 30 秒，撤离并解除通缉
	if chasing and not squads.is_empty():
		var far := true
		for u in squads:
			if u != null and is_instance_valid(u) and u.has_method("dist_to_player"):
				if float(u.dist_to_player()) < 110.0:
					far = false
					break
		if far:
			far_t += delta
			if far_t > 30.0:
				far_t = 0.0
				if player != null and player.has_method("show_toast"):
					player.show_toast("甩掉了警车 · 通缉解除", Color(0.7, 1.0, 0.75))
				despawn_all()
				return
		else:
			far_t = 0.0
	var alive := false
	if chasing:
		# 还在路上的分队也算"警力未清空"，否则偷机后头 3.5 秒会被误判成全灭
		alive = not squad_q.is_empty()
		if not alive:
			for u in squads:
				if u != null and is_instance_valid(u) and not bool(u.is_cleared()):
					alive = true
					break
	else:
		for c in idle_cops:
			if c != null and c.alive:
				alive = true
				break
	if heavy != null and is_instance_valid(heavy) and not bool(heavy.get("dead")):
		alive = true
	if not alive:
		cleared_notified = true
		# 追击小队全灭 = 追猎结束：解除 police 引用并清空通缉，
		# 否则星级会一直挂着（police 引用还在，也不会再出新的警力）
		var was_chasing := chasing
		chasing = false
		if main != null and main.get("police") == self:
			main.police = null
		if player != null and player.has_method("clear_wanted"):
			player.call("clear_wanted")
		if player != null and player.has_method("show_toast"):
			player.show_toast("警察局警力已被清空 · 通缉解除" if was_chasing else "警察局警力已被清空",
				Color(0.7, 1.0, 0.72))
