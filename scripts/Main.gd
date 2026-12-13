extends Node3D
## 代号：归城（原《城市探索》）· Godot 版 v0.2
## 与 hd-city-explorer.html 相同的 4x4 街区布局
## 整座城市在运行时程序化生成，不依赖任何外部模型 / 贴图

const VehicleKit = preload("res://scripts/VehicleKit.gd")
const HitBody = preload("res://scripts/HitBody.gd")   # 人体受击胶囊（头/身/腿三段）
# VIS-01：程序贴图统一工厂（上传前强制 mipmap + key 缓存）。
# 一键回退：把这行下面所有 TexFactory.tex_3d / tex_fx 换回 ImageTexture.create_from_image，
# 或直接 git revert；开关 TexFactory.enabled = false 亦可恢复旧行为。
const TexFactory = preload("res://scripts/TextureFactory.gd")
const MatLib = preload("res://scripts/visual/MaterialLibrary.gd")   # VIS-03 材质库（VIS-04 接入表面）
const TreeGen = preload("res://scripts/visual/TreeGenerator.gd")    # VIS-05 树重建

const GRID := 4

## 警力投放硬底线：任何警察 / 警车都不许在玩家这个水平距离内凭空出现。
## 所有出警点（PoliceHQ / PoliceStation / 剧情追兵）都走 police_spawn_point_far()，
## 由它把调用方传进来的 min_dist 顶到这条下限之上。
const POLICE_SPAWN_MIN_DIST := 60.0

## 行人配色（模块常量）：原先是 _build_pedestrians 的局部数组，
## 抽成 _spawn_ped() 后必须提到模块级才能共用
const PED_SKINS := [Color(0.86, 0.71, 0.57), Color(0.76, 0.58, 0.44),
	Color(0.6, 0.45, 0.33), Color(0.9, 0.78, 0.67)]
const PED_HAIRS := [Color(0.09, 0.07, 0.06), Color(0.24, 0.15, 0.09),
	Color(0.42, 0.3, 0.17), Color(0.13, 0.12, 0.11)]
const PED_SHIRTS := [Color(0.72, 0.22, 0.18), Color(0.16, 0.42, 0.66),
	Color(0.18, 0.48, 0.3), Color(0.55, 0.42, 0.15), Color(0.35, 0.24, 0.55),
	Color(0.86, 0.86, 0.86), Color(0.16, 0.17, 0.19)]
const PED_PANTS := [Color(0.16, 0.18, 0.22), Color(0.12, 0.13, 0.19),
	Color(0.33, 0.31, 0.28), Color(0.2, 0.24, 0.32)]
const BLOCK := 64.0
const ROAD := 16.0
const PITCH := BLOCK + ROAD
const CITY_HALF := 168.0

# 外城（护城河外围环城新区）：与内城同一套 80m 路网模数
const OUTER_RIVER := 282.0
const OUTER_ASPHALT := 312.0
const OUTER_BOULEVARD := 320.0
const OUTER_PERIMETER := 560.0
const OUTER_EDGE := 568.0

# 池塘（公园街区 (1,1)，池心 = block_at(1)+14）
const POND_X := -26.0
const POND_Z := -26.0
const POND_R := 10.3
const POND_WATER_Y := -0.3
const POND_FLOOR_Y := -2.2
# 池塘分层几何（修复草地越界 + 池边缺建模）
const POND_WATER_R := 10.45      # 水面半径

# 环城河（把整座城市包围起来，北/南/东/西四面）
const RIVER_INNER := 176.0
const RIVER_OUTER := 282.0
const RIVER_WATER_Y := -1.6
const RIVER_BED_Y := -4.2
const POND_WALL_R := 10.6        # 池壁半径（草坪圆洞 = 这个值）
const POND_COPE_IN := 10.40      # 石沿内边
const POND_COPE_OUT := 11.25     # 石沿外边
const POND_APRON_OUT := 12.80    # 环池铺装外边
const SIDEWALK_Y := 0.14         # 人行道顶面高度

# ---------------------------------------------------------------- 路灯规格
## 整座城（内城 + 外城）共用一套灯型：立杆在人行道上、灯臂朝路心、灯头压车道
const INNER_CURB := 5.0          # 内城：路缘到路中线的距离（人行道 70m 宽盖住 3m 车道）
const OUTER_CURB := 7.0          # 外城：路缘到路中线（人行道 66m 宽）
const LAMP_PITCH := 40.0         # 同一条路同侧的灯杆间距（=半个街区，路口两侧各 20m）
const LAMP_CURB_GAP := 1.15      # 灯杆中心到路缘的退让（人走在灯外面，车擦不到）
const LAMP_ARM := 2.7            # 灯臂长度：灯头因此压在行车道上方
const LAMP_POLE_H := 7.4         # 灯杆高度
const LAMP_ARM_Y := 7.05         # 灯臂安装高度
const LAMP_CROSS_CLEAR := 11.0   # 路口净空：斑马线前后这么远不放灯
const LAMP_LIGHT_POOL := 30      # 同时点亮的真实点光数量（灯头几百个，点光必须有预算）
const LAMP_LIGHT_REFRESH := 0.35 # 点光就近重排的间隔（秒）

const PARK_GRASS_Y := 0.155      # 草坪高度（与人行道 0.14 齐平可走）
const PARK_APRON_Y := 0.168      # 环池铺装高度
const PARK_COPE_Y := 0.215       # 石沿顶面（比草坪高 6cm，跨得上去）

var rng := RandomNumberGenerator.new()
var statics: StaticBody3D

var styles: Array[Dictionary] = []
var style_textures: Array[ImageTexture] = []
var style_normals: Array[ImageTexture] = []
var tree_positions: Array[Vector3] = []
## 屋顶信息（x, z, w, d, top），由 _roof() 收集，供批量放置屋顶设备使用
var roof_info: Array[Dictionary] = []
var traffic: Array = []
var city_traffic: Node = null   # 路网交通（CityTraffic.gd）
var story_boot: Node = null     # 归城行动（StoryBootstrap），自由模式为 null
var story_enc: Node = null      # 剧情卫兵（StoryEncounter），接入射击/爆炸判定
var story_air: Node = null      # 剧情敌机（SiegeAssault），接入射击/爆炸/火箭判定
var traffic_lights: Node = null
var sfx: Node = null
var drivable_cars: Array = []
## 出生点样车的摆放档案（kind / brand / pos / yaw + 当前实例），死亡复位时按档案重建
var fleet_spawns: Array[Dictionary] = []
var buses: Array = []          # 公交线路上的车（沿固定环线行驶 + 站台停靠）
var bus_route: Array[Vector3] = []
var bus_stops: Array[Vector3] = []
var veh_serial := 0            # 车辆品牌轮换序号
var mat_cache: Dictionary = {}

var shop: Node3D = null
var bank: Node3D = null
var station: Node3D = null
var airport: Node3D = null
var hq_building: Node3D = null   # 地区指挥部主楼（外城 (40,360) 街区，M09 舞台）
var parked_cars: Array = []
var player_node: Node = null
var pause_menu: Node = null   # Esc 暂停菜单（继续 / 退出）
var police: Node = null   # 当前追击单元（同一时间只出一辆警车）

var tex_asphalt: ImageTexture
var tex_sidewalk: ImageTexture
var tex_grass: ImageTexture
var tex_shop: ImageTexture
var tex_glass: ImageTexture
var tex_hole: ImageTexture
var tex_blood: ImageTexture
var tex_flash: ImageTexture
var tex_soft: ImageTexture

# 法线贴图（由对应 albedo 的亮度用 Sobel 算子推导，让平面有真实凹凸）
var tex_asphalt_n: ImageTexture
var tex_sidewalk_n: ImageTexture
var tex_grass_n: ImageTexture
var tex_shop_n: ImageTexture
var tex_glass_n: ImageTexture

var mat_ground: StandardMaterial3D
var mat_sidewalk: StandardMaterial3D
var mat_grass: StandardMaterial3D
var mat_park: StandardMaterial3D
var mat_grass_far: StandardMaterial3D

var mat_hole: StandardMaterial3D

# 特效池
var tracers: Array = []
var holes: Array = []
var blood_pools: Array = []
var streaks: Array = []     # 火花拖尾（细长亮条，随速度拉长）
var bloods: Array = []
var debris: Array = []      # 墙屑碎渣
var smoke: Array = []       # 硝烟
var flash_pool: Array = []  # 命中闪光（贴片 + 瞬时点光）
var fx_i := 0
var fx_budget := 44
var loots: Array = []
var total_kills := 0
## 平民伤亡累计到 3 人才招警（车祸 / 枪击 / 爆炸都算）。
## 之前是死一个就刷一整支警察总局波次，轻轻蹭一下就是全城追捕。
const PED_ALARM_KILLS := 3
var ped_kills := 0
var ped_alarm := false

class Ped:
	var node: Node3D
	var torso: Node3D
	var hip_l: Node3D
	var hip_r: Node3D
	var knee_l: Node3D
	var knee_r: Node3D
	var shoulder_l: Node3D
	var shoulder_r: Node3D
	var elbow_l: Node3D
	var elbow_r: Node3D
	var base_y: float
	var stun: float = 0.0
	var knock: Vector3 = Vector3.ZERO
	var cx: float
	var cz: float
	var s: float
	var speed: float
	var phase: float
	var hp: float = 100.0
	var dead := false
	var dead_t := 0.0
	var rest_y := 0.24
	var fall_x := PI * 0.5
	var fall_z := 0.0
	var panic := 0.0
	var wet := false
	# 过马路：0 沿环线 / 1 站在路口等车 / 2 正在横穿
	var bi := 0
	var bj := 0
	var cross := 0
	var cross_from := Vector3.ZERO
	var cross_to := Vector3.ZERO
	var cross_t := 0.0
	var cross_dur := 9.0
	var cross_wait := 0.0
	var cross_cool := 0.0
	var cross_tcx := 0.0
	var cross_tcz := 0.0
	var cross_tbi := 0
	var cross_tbj := 0
	var cross_next_s := 0.0
	var anim_t := 0.0

var pedestrians: Array[Ped] = []
var _ped_parity := 0          # 远景行人奇偶分帧更新用

class Prop:
	var node: Node3D
	var kind: String
	var radius: float = 0.35
	var rest_h: float = 0.25
	var state: int = 0            # 0 直立 / 1 翻滚飞行 / 2 已倒地
	var vel: Vector3 = Vector3.ZERO
	var ang: Vector3 = Vector3.ZERO
	var ground_y: float = 0.14
	var settle_t: float = 0.0
	var cool: float = 0.0
	var rest_x: float = PI * 0.5
	var rest_z: float = 0.0
	var bounces: int = 0
	var floats := false
	var wet := false

var props: Array[Prop] = []

## 可被子弹 / 火箭 / 手雷摧毁的载具（路边停车、车流车、警车）
class Vehicle:
	var node: Node3D
	var body: Node
	var hp := 620.0
	var max_hp := 620.0
	var wreck := false
	var traffic: Dictionary = {}   # 车流车对应的 traffic 条目（被炸后要停下）
	var unit: Node = null          # 警车所属的警察小队
	var knock_vel := Vector3.ZERO  # 被撞后残余速度（m/s）：由冲量换算，按轮胎摩擦衰减

var vehicles: Array[Vehicle] = []

## 飞行中的火箭弹 / 手雷
class Proj:
	var node: Node3D
	var vel: Vector3
	var fuse := 0.0
	var kind := "rocket"
	var dmg := 240.0
	var bounces := 0
	var target: Node3D = null   # 直升机锁定的跟踪目标

var projectiles: Array[Proj] = []

var m_wood: StandardMaterial3D
var m_steel: StandardMaterial3D
var m_bin: StandardMaterial3D
var m_red: StandardMaterial3D
var m_blue: StandardMaterial3D
var m_white: StandardMaterial3D
var m_orange: StandardMaterial3D
var m_cabinet: StandardMaterial3D

# 路灯：夜里开自发光 + 就近分配全向光
var lamp_head_mat: StandardMaterial3D
var lamp_heads: Array[Vector3] = []
var lamp_lights: Array[OmniLight3D] = []
var shop_signs: Array[Label3D] = []   # VIS-11：夜间提亮用
var rain_wet := 0.0                   # VIS-12：地表湿润度 0~1（连续插值）
var lamp_night := false
var _lamp_light_t := 0.0
## 门口净空：军火超市 / 警察局正门（路灯别把大门和招牌挡住）
var lamp_keepout := [Vector2(-120.0, -85.8), Vector2(120.0, 74.2)]
var rain_fx: GPUParticles3D

# 车灯：所有车共用这两个材质，夜里统一开自发光
var car_head_mat: StandardMaterial3D
var car_tail_mat: StandardMaterial3D

func _ready() -> void:
	rng.seed = 20261024
	_build_textures()
	_build_styles()
	_init_prop_materials()
	_init_car_materials()

	statics = StaticBody3D.new()
	statics.name = "Statics"
	add_child(statics)

	_setup_environment()
	_setup_ground()
	_build_blocks()
	_build_rooftop_props()
	_build_pedestrians()
	_build_street_props()
	_build_trees()
	_build_markings()
	_build_road_decals()
	_build_ground_details()
	_build_rain()
	_build_curbs()
	_build_lamps()
	_build_hospital()
	_build_outer_city()
	_spawn_airport()
	_build_skyline()
	_build_bus_line()
	_setup_river()
	_setup_signals()
	_build_traffic()
	_spawn_player()
	pause_menu = load("res://scripts/PauseMenu.gd").new()
	pause_menu.name = "PauseMenu"
	pause_menu.set("player", player_node)
	add_child(pause_menu)
	_spawn_station()
	_spawn_drivable_cars()
	_setup_story()

## 剧情模式入口：先弹模式选择；自由模式不做任何改动
func _setup_story() -> void:
	story_boot = load("res://scripts/story/StoryBootstrap.gd").new()
	story_boot.name = "StoryBootstrap"
	add_child(story_boot)
	story_boot.setup(self)
	if story_boot.get("world") != null:
		var sw = story_boot.get("world")
		if sw.get("enc") != null:
			story_enc = sw.get("enc")
		if sw.get("siege") != null:
			story_air = sw.get("siege")

# ---------------------------------------------------------------- 坐标换算
func road_at(i: int) -> float:
	return -CITY_HALF + ROAD * 0.5 + i * PITCH

func block_at(i: int) -> float:
	return -CITY_HALF + ROAD + BLOCK * 0.5 + i * PITCH

## 外城街区中心：同一套 80m 网格，跳过护城河占用的内圈，
## 形成环绕内城的三圈街区（共 132 个），外沿 568m
func outer_block_centers() -> Array[Vector2]:
	var out: Array[Vector2] = []
	var coords := [-520.0, -440.0, -360.0, -280.0, -200.0, -120.0, -40.0,
		40.0, 120.0, 200.0, 280.0, 360.0, 440.0, 520.0]
	for z in coords:
		for x in coords:
			if absf(x) < 360.0 and absf(z) < 360.0:
				continue
			out.append(Vector2(x, z))
	return out

# ---------------------------------------------------------------- 环境 / 光照
func _setup_environment() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY

	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.16, 0.34, 0.66)
	sm.sky_horizon_color = Color(0.68, 0.8, 0.92)
	sm.ground_bottom_color = Color(0.18, 0.19, 0.21)
	sm.ground_horizon_color = Color(0.5, 0.56, 0.62)
	sm.sun_angle_max = 6.0
	sm.sun_curve = 0.1
	sky.sky_material = sm
	env.sky = sky

	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.7
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 0.95

	env.ssao_enabled = true
	env.ssao_radius = 1.6
	env.ssao_intensity = 1.7
	env.ssao_light_affect = 0.25

	env.ssil_enabled = true
	env.ssil_radius = 4.0
	env.ssil_intensity = 0.8
	env.ssil_normal_rejection = 1.0

	env.glow_enabled = true
	env.glow_intensity = 0.3
	env.glow_hdr_threshold = 1.2

	env.fog_enabled = true
	env.fog_light_color = Color(0.74, 0.82, 0.9)
	env.fog_density = 0.0007
	env.fog_sky_affect = 0.45

	env.adjustment_enabled = true
	env.adjustment_contrast = 1.1
	env.adjustment_saturation = 1.12

	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-32.0, -75.0, 0.0)
	sun.light_color = Color(1.0, 0.96, 0.9)
	sun.light_energy = 1.35
	sun.shadow_blur = 2.0
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 220.0
	sun.shadow_bias = 0.03
	sun.shadow_normal_bias = 1.0
	add_child(sun)

	# 补光：从背光侧补一点天空色，压住纯黑阴影
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-25.0, 60.0, 0.0)
	fill.light_color = Color(0.72, 0.82, 0.95)
	fill.light_energy = 0.55
	fill.shadow_enabled = false
	add_child(fill)

# ---------------------------------------------------------------- 贴图工厂
## 由灰度（按红通道近似）用 Sobel 算子推导法线贴图。
## 直接读 PackedByteArray 而不是逐像素 get_pixel，512² 约 0.15 秒。
## strength 越大凹凸越夸张；平铺尺度大的材质（沥青）要调小，否则会像砂纸。
## pre_blur=true 先做一次 3×3 均值，压掉 2px 级噪点，只留窗框这种大结构——
## 立面贴图里有 2200 个装饰小方点，不模糊的话会被转成一墙的疙瘩。
func _height_to_normal(src: Image, strength := 2.0, pre_blur := false) -> Image:
	var w := src.get_width()
	var h := src.get_height()
	var sd := src.get_data()
	var lum := PackedByteArray()
	lum.resize(w * h)
	var q := 0
	for y in h:
		var row := y * w * 3
		for x in w:
			lum[q] = sd[row + x * 3]
			q += 1

	if pre_blur:
		# 两遍 3×3 ≈ 5×5，才压得住 2px 的装饰噪点
		for _pass in 2:
			var bl := PackedByteArray()
			bl.resize(w * h)
			for y in h:
				var bm := ((y - 1 + h) % h) * w
				var bc := y * w
				var bp := ((y + 1) % h) * w
				for x in w:
					var xm := (x - 1 + w) % w
					var xp := (x + 1) % w
					bl[bc + x] = (lum[bm + xm] + lum[bm + x] + lum[bm + xp]
						+ lum[bc + xm] + lum[bc + x] + lum[bc + xp]
						+ lum[bp + xm] + lum[bp + x] + lum[bp + xp]) / 9
			lum = bl

	var out := PackedByteArray()
	out.resize(w * h * 3)
	var p := 0
	for y in h:
		var rm := ((y - 1 + h) % h) * w
		var rc := y * w
		var rp := ((y + 1) % h) * w
		for x in w:
			var xm := (x - 1 + w) % w
			var xp := (x + 1) % w
			var gx := (lum[rm + xp] + 2 * lum[rc + xp] + lum[rp + xp]) \
				- (lum[rm + xm] + 2 * lum[rc + xm] + lum[rp + xm])
			var gy := (lum[rp + xm] + 2 * lum[rp + x] + lum[rp + xp]) \
				- (lum[rm + xm] + 2 * lum[rm + x] + lum[rm + xp])
			var nx := -float(gx) * strength / 255.0
			var ny := -float(gy) * strength / 255.0
			var inv := 1.0 / sqrt(nx * nx + ny * ny + 1.0)
			out[p] = int((nx * inv * 0.5 + 0.5) * 255.0)
			out[p + 1] = int((ny * inv * 0.5 + 0.5) * 255.0)
			out[p + 2] = int((inv * 0.5 + 0.5) * 255.0)
			p += 3
	var nrm := Image.create_from_data(w, h, false, Image.FORMAT_RGB8, out)
	nrm.generate_mipmaps()
	return nrm


func _make_asphalt_image() -> Image:
	var S := 512
	var img := Image.create_empty(S, S, true, Image.FORMAT_RGB8)
	var base := Color(0.2, 0.21, 0.23)
	img.fill(base)
	for i in 12000:
		var c := base.lightened(rng.randf_range(-0.02, 0.14))
		img.fill_rect(Rect2i(rng.randi_range(0, S - 2), rng.randi_range(0, S - 2), 2, 2), c)
	for i in 10:
		var x := rng.randi_range(0, S)
		var y := rng.randi_range(0, S)
		for k in 40:
			img.fill_rect(Rect2i(clampi(x, 0, S - 2), clampi(y, 0, S - 2), 2, 2), base.darkened(0.3))
			x += rng.randi_range(-3, 3)
			y += rng.randi_range(-3, 3)
	img.generate_mipmaps()
	return img

func _make_sidewalk_image() -> Image:
	var S := 512
	var img := Image.create_empty(S, S, true, Image.FORMAT_RGB8)
	var base := Color(0.42, 0.43, 0.45)
	img.fill(base)
	var cell := 128
	for by in 4:
		for bx in 4:
			img.fill_rect(Rect2i(bx * cell, by * cell, cell - 3, cell - 3),
				base.lightened(rng.randf_range(-0.03, 0.05)))
	for i in 5:
		img.fill_rect(Rect2i(i * cell - 2, 0, 4, S), base.darkened(0.22))
		img.fill_rect(Rect2i(0, i * cell - 2, S, 4), base.darkened(0.22))
	for i in 2600:
		img.fill_rect(Rect2i(rng.randi_range(0, S - 2), rng.randi_range(0, S - 2), 2, 2),
			base.darkened(rng.randf_range(0.0, 0.1)))
	img.generate_mipmaps()
	return img

func _make_grass_image() -> Image:
	var S := 512
	var img := Image.create_empty(S, S, true, Image.FORMAT_RGB8)
	var base := Color(0.33, 0.45, 0.24)
	img.fill(base)
	# 大块明暗起伏（圆斑按行填充，速度快）
	# 注意：这里的 rng 调用次数必须保持不变，否则整座城的布局都会跟着变
	for i in 26:
		var cx := rng.randf_range(0.0, float(S))
		var cy := rng.randf_range(0.0, float(S))
		var r := rng.randf_range(28.0, 72.0)
		var tone := base.lerp(base.lightened(rng.randf_range(-0.1, 0.13)), 0.30)
		for dy in range(-int(r), int(r) + 1):
			var y := int(cy) + dy
			if y < 0 or y >= S:
				continue
			var half := sqrt(r * r - float(dy * dy))
			var x0 := maxi(0, int(cx - half))
			var x1 := mini(S, int(cx + half))
			if x1 > x0:
				img.fill_rect(Rect2i(x0, y, x1 - x0, 1), tone)
	# 细微噪点（1px，避免远处看成色块）
	for i in 14000:
		img.fill_rect(Rect2i(rng.randi_range(0, S - 1), rng.randi_range(0, S - 1), 1, 2),
			base.lightened(rng.randf_range(-0.04, 0.05)))
	img.generate_mipmaps()
	return img

func _make_glass_image() -> Image:
	var W := 128
	var H := 128
	var img := Image.create_empty(W, H, true, Image.FORMAT_RGB8)
	for row in H:
		var t := float(row) / float(H)
		img.fill_rect(Rect2i(0, row, W, 1), Color(0.15, 0.19, 0.23).lerp(Color(0.06, 0.075, 0.09), t))
	for i in range(5):
		img.fill_rect(Rect2i(i * 32, 0, 3, H), Color(0.045, 0.05, 0.055))
	img.fill_rect(Rect2i(0, 46, W, 3), Color(0.05, 0.055, 0.06))
	img.fill_rect(Rect2i(38, 56, 20, 62), Color(0.13, 0.12, 0.105))
	img.fill_rect(Rect2i(96, 56, 16, 40), Color(0.115, 0.12, 0.115))
	img.generate_mipmaps()
	return img

func _make_shop_image() -> Image:
	# 一个 tile = 4m 宽 × 3.2m 高的单间店面（深色玻璃 + 细窗棂 + 顶部小招牌）
	var W := 128
	var H := 128
	var img := Image.create_empty(W, H, true, Image.FORMAT_RGB8)
	img.fill(Color(0.09, 0.1, 0.11))
	# 玻璃
	img.fill_rect(Rect2i(6, 26, 116, 94), Color(0.13, 0.16, 0.19))
	# 室内暖光（局部，不铺满）
	img.fill_rect(Rect2i(12, 34, 30, 80), Color(0.19, 0.16, 0.12))
	img.fill_rect(Rect2i(60, 34, 14, 40), Color(0.17, 0.16, 0.15))
	img.fill_rect(Rect2i(6, 62, 116, 2), Color(0.07, 0.07, 0.08))
	# 玻璃反光斜条
	for row in 94:
		var a := row * 0.02
		img.fill_rect(Rect2i(6, 26 + row, 116, 1), Color(0.13 + a * 0.3, 0.16 + a * 0.35, 0.19 + a * 0.4))
	# 竖窗棂（每 0.9m 一根）
	for i in range(6):
		img.fill_rect(Rect2i(6 + i * 23, 26, 3, 94), Color(0.05, 0.05, 0.06))
	# 门框
	img.fill_rect(Rect2i(84, 40, 34, 80), Color(0.11, 0.12, 0.13))
	img.fill_rect(Rect2i(88, 44, 26, 76), Color(0.17, 0.18, 0.2))
	# 顶部招牌
	img.fill_rect(Rect2i(0, 4, 128, 18), Color(0.14, 0.14, 0.15))
	img.fill_rect(Rect2i(8, 8, 44, 10), Color(0.62, 0.54, 0.38))
	img.generate_mipmaps()
	return img

func _build_textures() -> void:
	# 每张 albedo 顺手推一张法线，材质才有真正的凹凸而不只是一张彩色平面
	var img_asphalt := _make_asphalt_image()
	var img_sidewalk := _make_sidewalk_image()
	var img_grass := _make_grass_image()
	var img_shop := _make_shop_image()
	var img_glass := _make_glass_image()

	tex_asphalt = TexFactory.tex_3d(img_asphalt, "asphalt")
	tex_sidewalk = TexFactory.tex_3d(img_sidewalk, "sidewalk")
	tex_grass = TexFactory.tex_3d(img_grass, "grass")
	tex_shop = TexFactory.tex_3d(img_shop, "shop")
	tex_glass = TexFactory.tex_3d(img_glass, "glass")
	tex_hole = TexFactory.tex_fx(_make_hole_image(), "hole")
	# 血迹贴图此前从未生成过 mipmap（create_empty 预留的是全零链），
	# 这里补一次生成；材质仍是 FILTER_LINEAR 只采第 0 层，画面零变化
	tex_blood = TexFactory.tex_fx(_make_splat_image(), "blood", true)
	tex_flash = TexFactory.tex_fx(_make_flash_image(), "flash")
	tex_soft = TexFactory.tex_fx(_make_soft_image(), "soft")

	# 强度按平铺密度定：沥青一铺 55 次，强度高了会像砂纸；砖缝要留出缝隙的立体感
	tex_asphalt_n = TexFactory.tex_3d(_height_to_normal(img_asphalt, 0.9), "asphalt_n")
	tex_sidewalk_n = TexFactory.tex_3d(_height_to_normal(img_sidewalk, 2.6), "sidewalk_n")
	tex_grass_n = TexFactory.tex_3d(_height_to_normal(img_grass, 1.4), "grass_n")
	tex_shop_n = TexFactory.tex_3d(_height_to_normal(img_shop, 2.0), "shop_n")
	tex_glass_n = TexFactory.tex_3d(_height_to_normal(img_glass, 1.2), "glass_n")

	mat_ground = _textured_material(tex_asphalt, Vector3(55.0, 55.0, 1.0), 0.92, 0.0, tex_asphalt_n)
	mat_sidewalk = _textured_material(tex_sidewalk, Vector3(34.0, 34.0, 1.0), 0.9, 0.0, tex_sidewalk_n)
	mat_grass = _textured_material(tex_grass, Vector3(8.0, 8.0, 1.0), 1.0, 0.0, tex_grass_n)
	mat_park = _textured_material(tex_asphalt, Vector3(8.0, 8.0, 1.0), 0.92, 0.0, tex_asphalt_n)
	mat_grass_far = _textured_material(tex_grass, Vector3(420.0, 420.0, 1.0), 1.0)
	mat_park.albedo_color = Color(0.8, 0.8, 0.84)
	mat_sidewalk.normal_scale = 1.0
	mat_ground.normal_scale = 1.0

	_apply_ml_surface_upgrades()   # VIS-04：粗糙度变化/污渍细节图（材质层）

	mat_hole = StandardMaterial3D.new()
	mat_hole.albedo_texture = tex_hole
	mat_hole.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat_hole.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat_hole.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat_hole.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	mat_hole.no_depth_test = false

## 弹孔贴图：中心焦黑洞 + 不规则碎裂外圈 + 11 条放射裂纹
func _make_hole_image() -> Image:
	var S := 128
	var trng := RandomNumberGenerator.new()
	trng.seed = 9317
	var img := Image.create_empty(S, S, true, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var c := float(S) * 0.5
	var cracks: Array = []
	for i in 11:
		cracks.append({
			"a": trng.randf() * TAU,
			"len": trng.randf_range(0.34, 0.96),
			"w": trng.randf_range(0.030, 0.070),
		})
	for y in S:
		for x in S:
			var p := Vector2((float(x) + 0.5 - c) / c, (float(y) + 0.5 - c) / c)
			var d := p.length()
			var ang := atan2(p.y, p.x)
			var wob := 0.070 * sin(ang * 4.0 + 1.3) + 0.045 * sin(ang * 9.0 + 0.6)
			var r := 0.235 + wob
			var a := 0.0
			var col := Color(0.02, 0.02, 0.022)
			if d < r:
				a = 1.0
				col = Color(0.012, 0.012, 0.014).lerp(Color(0.055, 0.05, 0.046), clampf(d / r, 0.0, 1.0) * 0.85)
			else:
				# 碎裂外圈：越往外越淡
				var chip := 1.0 - smoothstep(r, r + 0.17, d)
				a = chip * 0.5
				col = Color(0.105, 0.10, 0.095)
				# 放射裂纹
				for cr in cracks:
					var da: float = absf(fposmod(ang - float(cr["a"]) + PI, TAU) - PI)
					var w2: float = float(cr["w"]) * (1.0 + 2.2 * clampf((d - r) * 3.0, 0.0, 1.0))
					var ln: float = float(cr["len"])
					if da < w2 and d < ln:
						var ca := (1.0 - da / w2) * (1.0 - smoothstep(r, ln, d))
						if ca * 0.85 > a:
							a = ca * 0.85
							col = Color(0.04, 0.038, 0.036)
			if a > 0.01:
				img.set_pixel(x, y, Color(col.r, col.g, col.b, minf(a, 0.96)))
	img.generate_mipmaps()
	return img

## 命中闪光贴图：白热核心 + 十字光芒 + 橙色衰减
func _make_flash_image() -> Image:
	var S := 64
	var img := Image.create_empty(S, S, true, Image.FORMAT_RGBA8)
	var c := float(S) * 0.5
	for y in S:
		for x in S:
			var p := Vector2((float(x) + 0.5 - c) / c, (float(y) + 0.5 - c) / c)
			var d := p.length()
			var core := 1.0 - smoothstep(0.0, 1.0, d)
			var a := pow(core, 1.5)
			var cross := maxf(0.0, 1.0 - absf(p.x) * 11.0) + maxf(0.0, 1.0 - absf(p.y) * 11.0)
			a = clampf(a + cross * 0.22 * (1.0 - smoothstep(0.0, 0.8, d)), 0.0, 1.0)
			var col := Color(1.0, 0.96, 0.82).lerp(Color(1.0, 0.5, 0.12), smoothstep(0.0, 0.75, d))
			img.set_pixel(x, y, Color(col.r, col.g, col.b, a))
	img.generate_mipmaps()
	return img

## 软边圆斑（硝烟 / 通用柔光）
func _make_soft_image() -> Image:
	var S := 64
	var img := Image.create_empty(S, S, true, Image.FORMAT_RGBA8)
	var c := float(S) * 0.5
	for y in S:
		for x in S:
			var p := Vector2((float(x) + 0.5 - c) / c, (float(y) + 0.5 - c) / c)
			var d := p.length()
			var a := pow(clampf(1.0 - smoothstep(0.0, 1.0, d), 0.0, 1.0), 1.8)
			img.set_pixel(x, y, Color(1, 1, 1, a))
	img.generate_mipmaps()
	return img

## 血迹贴图：不规则深红摊开
func _make_splat_image() -> Image:
	var S := 96
	var trng := RandomNumberGenerator.new()
	trng.seed = 7717
	var img := Image.create_empty(S, S, true, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var blobs: Array[Vector3] = []
	blobs.append(Vector3(0.0, 0.0, 0.42))
	for i in 7:
		var a := trng.randf() * TAU
		var r := trng.randf_range(0.18, 0.52)
		blobs.append(Vector3(cos(a) * r, sin(a) * r, trng.randf_range(0.10, 0.30)))
	var c := float(S) * 0.5
	for y in S:
		for x in S:
			var p := Vector2((float(x) + 0.5 - c) / c, (float(y) + 0.5 - c) / c)
			var a2 := 0.0
			for b in blobs:
				var d := Vector2(p.x - b.x, p.y - b.y).length() / b.z
				a2 = maxf(a2, 1.0 - smoothstep(0.55, 1.0, d))
			if a2 > 0.02:
				var shade := 0.75 + 0.25 * (1.0 - clampf(p.length(), 0.0, 1.0))
				img.set_pixel(x, y, Color(0.30 * shade, 0.025, 0.02, a2 * 0.88))
	return img

func _textured_material(tex: Texture2D, uv: Vector3, rough := 0.9, metal := 0.0, nrm: Texture2D = null) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex
	m.uv1_scale = uv
	m.roughness = rough
	m.metallic = metal
	if nrm != null:
		m.normal_enabled = true
		m.normal_texture = nrm
		m.normal_scale = 1.0
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m

func _simple_material(color: Color, roughness := 0.9, metallic := 0.0) -> StandardMaterial3D:
	var key := "%s|%.2f|%.2f" % [color.to_html(), roughness, metallic]
	if mat_cache.has(key):
		return mat_cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.metallic = metallic
	mat_cache[key] = m
	return m

# ---------------------------------------------------------------- VIS-04 表面升级
## 街道表面材质升级（计划 B3 材质层）：在现有沥青/人行道材质上叠加
## MaterialLibrary 生成的粗糙度变化图（宏观修补斑/污渍/抛光路径）。
## 硬性纪律：不改任何纹理生成调用（rng 消耗顺序 = 城市布局指纹），
## 不加几何；ML.enabled=false 时跳过全部升级，与旧行为逐字节等效。
## 一键回退：MaterialLibrary.enabled = false 或 git revert 本提交。
func _apply_ml_surface_upgrades() -> void:
	var kit_as: Dictionary = MatLib.tex_kit("asphalt", "fresh")
	if not kit_as.is_empty() and kit_as.get("rough") != null and mat_ground != null:
		mat_ground.roughness_texture = kit_as["rough"]
		mat_ground.roughness = 0.90        # 原 0.92；粗糙度图乘出干湿/修补斑驳
	var kit_sw: Dictionary = MatLib.tex_kit("sidewalk", "tile")
	if not kit_sw.is_empty() and kit_sw.get("rough") != null and mat_sidewalk != null:
		mat_sidewalk.roughness_texture = kit_sw["rough"]
		mat_sidewalk.roughness = 0.86      # 原 0.90；污渍块 + 常走抛光路径

# ---------------------------------------------------------------- 立面贴图
func _build_styles() -> void:
	styles = [
		{"wall": Color(0.58, 0.66, 0.74), "win": Color(0.62, 0.76, 0.88), "glass": true},
		{"wall": Color(0.32, 0.4, 0.47), "win": Color(0.55, 0.7, 0.8), "glass": true},
		{"wall": Color(0.74, 0.76, 0.79), "win": Color(0.42, 0.54, 0.64), "glass": false},
		{"wall": Color(0.78, 0.74, 0.67), "win": Color(0.5, 0.6, 0.68), "glass": false},
		{"wall": Color(0.78, 0.68, 0.57), "win": Color(0.45, 0.55, 0.63), "glass": false},
		{"wall": Color(0.36, 0.41, 0.46), "win": Color(0.58, 0.72, 0.82), "glass": true},
	]
	for st in styles:
		var img := _make_facade_image(st)
		# 缓存键带墙色+窗色：将来两种风格若共用墙色也不会互串贴图
		var fkey := "facade_%s_%s" % [st["wall"].to_html(), st["win"].to_html()]
		style_textures.append(TexFactory.tex_3d(img, fkey))
		# 窗框、窗台在亮度上比玻璃暗/亮，转成法线后立面就有厚度（先模糊掉装饰噪点）
		style_normals.append(TexFactory.tex_3d(_height_to_normal(img, 2.2, true),
			"facade_n_%s" % fkey))
	print(TexFactory.stats_text())

func _make_facade_image(st: Dictionary) -> Image:
	var S := 512
	var img := Image.create_empty(S, S, true, Image.FORMAT_RGB8)
	var wall: Color = st["wall"]
	var win: Color = st["win"]
	var glass := bool(st["glass"])
	img.fill(wall)

	# 先按原样消耗 2200 次随机（纹理生成与世界布局共用一个 rng，
	# 这里改了次数整座城市都会重新洗牌），只把对比度压到近乎不可见
	for i in 2200:
		img.fill_rect(Rect2i(rng.randi_range(0, S - 2), rng.randi_range(0, S - 2), 2, 2),
			wall.darkened(rng.randf_range(0.0, 0.012)))
	# 真正的污渍用独立随机生成：少量带竖向渐变的斑块，才像风吹雨打的墙面
	var lr := RandomNumberGenerator.new()
	lr.seed = absi(st["wall"].to_html().hash())
	for i in 300:
		var bw := lr.randi_range(5, 20)
		var bh := lr.randi_range(8, 34)
		var bx := lr.randi_range(0, S - bw)
		var by := lr.randi_range(0, S - bh)
		var tone := wall.darkened(lr.randf_range(0.015, 0.075))
		for r in bh:
			var edge := 1.0 - absf(float(r) / float(bh) - 0.5) * 2.0
			img.fill_rect(Rect2i(bx, by + r, bw, 1), wall.lerp(tone, 0.35 + edge * 0.65))
	for i in 3000:
		img.fill_rect(Rect2i(lr.randi_range(0, S - 2), lr.randi_range(0, S - 2), 1, 1),
			wall.darkened(lr.randf_range(0.0, 0.025)))

	var cell := 128
	var m := 10 if glass else 26
	for gy in 4:
		for gx in 4:
			var wx := gx * cell + m
			var wy := gy * cell + m
			var ww := cell - m * 2
			var wh := cell - m * 2
			img.fill_rect(Rect2i(wx - 4, wy - 4, ww + 8, wh + 8), wall.darkened(0.34))
			var base := win.lightened(rng.randf_range(-0.06, 0.1))
			img.fill_rect(Rect2i(wx, wy, ww, wh), base)
			for row in wh:
				var t := float(row) / float(wh)
				var c2 := base.lerp(Color(0.05, 0.09, 0.13), t * 0.5)
				c2 = c2.lightened((1.0 - t) * 0.16)
				img.fill_rect(Rect2i(wx, wy + row, ww, 1), c2)
			if rng.randf() < 0.3:
				var sh := int(wh * rng.randf_range(0.2, 0.6))
				img.fill_rect(Rect2i(wx, wy, ww, sh), Color(0.9, 0.88, 0.82).lerp(base, 0.4))
			if rng.randf() < 0.16:
				img.fill_rect(Rect2i(wx + ww / 2, wy, ww / 2, wh), base.darkened(0.45))
			img.fill_rect(Rect2i(wx + ww / 2 - 1, wy, 3, wh), base.darkened(0.45))
			img.fill_rect(Rect2i(wx, wy + wh / 2 - 1, ww, 3), base.darkened(0.45))
			img.fill_rect(Rect2i(wx - 4, wy + wh + 2, ww + 8, 4), wall.lightened(0.2))
	if glass:
		var lc := wall.darkened(0.4)
		for i in 5:
			img.fill_rect(Rect2i(i * cell - 2, 0, 4, S), lc)
			img.fill_rect(Rect2i(0, i * cell - 2, S, 4), lc)
	else:
		for i in 5:
			img.fill_rect(Rect2i(0, i * cell - 2, S, 4), wall.darkened(0.16))
	img.generate_mipmaps()
	return img

func _facade_material(idx: int, w: float, h: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = style_textures[idx]
	if idx < style_normals.size():
		mat.normal_enabled = true
		mat.normal_texture = style_normals[idx]
		mat.normal_scale = 0.9
	var glass := bool(styles[idx]["glass"])
	var win_w := 4.6 if glass else 3.9
	var rx := maxf(1.0, roundf(w / win_w)) / 4.0
	var ry := maxf(1.0, roundf(h / 3.3)) / 4.0
	mat.uv1_scale = Vector3(rx, ry, 1.0)
	mat.roughness = 0.28 if glass else 0.9
	mat.metallic = 0.5 if glass else 0.0
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return mat

# ---------------------------------------------------------------- 基础几何
func _add_box(parent: Node, pos: Vector3, size: Vector3, mat: Material, collision := false) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	if collision:
		# 碰撞盒挂在 statics（Main 根节点）下，坐标必须是世界坐标：
		# parent 不是 self 时（医院的招牌 / 立柱挂在自己节点下），
		# 直接把局部坐标塞进去会让碰撞体跑到别处去。
		var wpos: Vector3 = pos
		if parent is Node3D:
			wpos = (parent as Node3D).global_transform * pos
		_add_collider(size, statics.to_local(wpos))
	return mi

func _add_collider(size: Vector3, pos: Vector3) -> void:
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	cs.position = pos
	statics.add_child(cs)

func _build_multimesh(mesh: Mesh, xforms: Array[Transform3D], mat: Material, shadows := true) -> void:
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

# ---------------------------------------------------------------- 地面 / 街区
func _setup_ground() -> void:
	# 城区沥青 / 外围草地都切成 8 块：给公园池塘（低于地表 2.2m）留出开口，
	# 否则整块大平面会像盖板一样把池塘封在地下
	var pieces := [
		# [尺寸X, 尺寸Z, 中心X, 中心Z, 是否城区]
		[352.0, 104.0, 0.0, -124.0, true],
		[352.0, 184.0, 0.0, 84.0, true],
		[104.0, 64.0, -124.0, -40.0, true],
		[184.0, 64.0, 84.0, -40.0, true],
		[3000.0, 1218.0, 0.0, -891.0, false],
		[3000.0, 1218.0, 0.0, 891.0, false],
		[1218.0, 564.0, -891.0, 0.0, false],
		[1218.0, 564.0, 891.0, 0.0, false],
	]
	for pc in pieces:
		var mi := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(float(pc[0]), float(pc[1]))
		mi.mesh = pm
		mi.position = Vector3(float(pc[2]), -0.04 if not bool(pc[4]) else 0.0, float(pc[3]))
		mi.material_override = mat_grass_far if not bool(pc[4]) else mat_ground
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
	# 地面碰撞拆成 8 块：给公园池塘（低于地表 2.2m）让出地下空间
	# 城区（顶面 y=0），挖掉公园街区 [-72,-8]²
	_add_collider(Vector3(352.0, 1.0, 104.0), Vector3(0.0, -0.5, -124.0))
	_add_collider(Vector3(352.0, 1.0, 184.0), Vector3(0.0, -0.5, 84.0))
	_add_collider(Vector3(104.0, 1.0, 64.0), Vector3(-124.0, -0.5, -40.0))
	_add_collider(Vector3(184.0, 1.0, 64.0), Vector3(84.0, -0.5, -40.0))
	# 城外草地（顶面 y=-0.04）
	_add_collider(Vector3(3000.0, 1.0, 1218.0), Vector3(0.0, -0.54, -891.0))
	_add_collider(Vector3(3000.0, 1.0, 1218.0), Vector3(0.0, -0.54, 891.0))
	_add_collider(Vector3(1218.0, 1.0, 564.0), Vector3(-891.0, -0.54, 0.0))
	_add_collider(Vector3(1218.0, 1.0, 564.0), Vector3(891.0, -0.54, 0.0))

func _build_blocks() -> void:
	for i in GRID:
		for j in GRID:
			var cx := block_at(j)
			var cz := block_at(i)
			if i == 1 and j == 1:
				# 公园街区：人行道挖掉池塘那块，行人才能真的下水
				_add_sidewalk_pond(cx, cz)
				_add_trees_on_sidewalk(cx, cz)
				_build_park(cx, cz)
				continue
			if i == 2 and j == 3:
				# 警察局街区：人行道在局前广场处挖空，由警局自己的地坪补齐。
				# 原来两层地面都在 y=0.14，整块广场一直在 z-fighting（就是门口闪的那块）
				_add_sidewalk_hole(cx, cz, _police_yard_rect())
			else:
				_add_sidewalk(cx, cz)
			_add_trees_on_sidewalk(cx, cz)
			if i == 2 and j == 2:
				_build_parking(cx, cz)
			elif i == 0 and j == 1:
				_build_gunshop_block(cx, cz)
				_add_curb_cars(cx, cz)
			elif i == 2 and j == 3:
				# 警察局搬到东南街区（120, 40），离西北角的军火超市约 218m
				_build_police_block(cx, cz)
			elif i == 1 and j == 2:
				_build_bank_block(cx, cz)
			else:
				_build_block(cx, cz)
				_add_curb_cars(cx, cz)

## 警察局局前广场的矩形范围（世界坐标 x/z）。人行道在这里挖空，
## 由 PoliceStation._yard() 铺同高度地坪，两层不重叠就不会闪
func _police_yard_rect() -> Rect2:
	return Rect2(block_at(3) - 18.0, block_at(2) + 20.0, 36.0, 12.0)

# ---------------------------------------------------------------- 医院（死亡复活点）
## 医院不做完整建筑（有个招牌就行）：临街招牌 + 自发光红十字 + 复活落点标记。
## 玩家被击倒后在这里满血复活，装备保留（枪 / 弹药都不掉）。
const HOSPITAL_X := -40.0        # 街区(2,1) 南侧人行道，紧邻 z=0 的横向大路
const HOSPITAL_SIGN_Z := 9.5     # 招牌位置（板面朝向大路一侧）
var hospital_pos := Vector3(-40.0, 0.3, 11.5)   # 复活落点：招牌前的人行道

func _build_hospital() -> void:
	var root := Node3D.new()
	root.name = "Hospital"
	root.position = Vector3(HOSPITAL_X, 0.14, HOSPITAL_SIGN_Z)
	add_child(root)
	var board := _simple_material(Color(0.94, 0.95, 0.97), 0.55)
	var red := _simple_material(Color(0.86, 0.18, 0.16), 0.45)
	var post := _simple_material(Color(0.32, 0.34, 0.38), 0.7, 0.4)
	var pad := _simple_material(Color(0.90, 0.92, 0.95), 0.8)
	# 两根立柱（带碰撞）
	for sx in [-2.7, 2.7]:
		_add_box(root, Vector3(sx, 2.1, 0.0), Vector3(0.24, 4.2, 0.24), post, true)
	# 白底招牌板（正面在 -Z 侧，面向大路）
	# 招牌板要有碰撞：否则子弹会从牌面穿过去
	_add_box(root, Vector3(0.0, 4.5, 0.0), Vector3(6.6, 1.8, 0.26), board, true)
	_add_box(root, Vector3(0.0, 5.30, -0.15), Vector3(6.6, 0.10, 0.02), red, false)
	_add_box(root, Vector3(0.0, 3.70, -0.15), Vector3(6.6, 0.10, 0.02), red, false)
	# 红十字（自发光，夜里也醒目）
	var cross := StandardMaterial3D.new()
	cross.albedo_color = Color(0.88, 0.15, 0.14)
	cross.emission_enabled = true
	cross.emission = Color(0.85, 0.12, 0.10)
	cross.emission_energy_multiplier = 0.9
	cross.roughness = 0.5
	_add_box(root, Vector3(-2.45, 4.5, -0.15), Vector3(1.1, 0.30, 0.04), cross, false)
	_add_box(root, Vector3(-2.45, 4.5, -0.15), Vector3(0.30, 1.1, 0.04), cross, false)
	# 复活落点的地面标记（浅色接诊区）
	var ground := _add_box(root, Vector3(0.0, 0.008, 1.6), Vector3(7.0, 0.016, 3.6), pad, false)
	ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# 文字：板面朝 -Z，标签 yaw=PI 才能从大路一侧读正
	_hospital_label(root, "医    院", Vector3(0.55, 4.72, -0.16), 60, Color(0.10, 0.12, 0.16))
	_hospital_label(root, "HOSPITAL", Vector3(0.55, 4.10, -0.16), 26, Color(0.72, 0.16, 0.14))

func _hospital_label(parent: Node3D, text: String, pos: Vector3, size: int, color: Color) -> void:
	var l := Label3D.new()
	l.text = text
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["Microsoft YaHei", "SimHei", "Noto Sans CJK SC", "sans-serif"])
	l.font = f
	l.font_size = size
	l.pixel_size = 0.0062
	l.modulate = color
	l.outline_size = 2
	l.outline_modulate = Color(1, 1, 1, 0.55)
	l.position = pos
	l.rotation.y = PI
	parent.add_child(l)

func _add_sidewalk(cx: float, cz: float) -> void:
	var slab := _add_box(self, Vector3(cx, 0.07, cz), Vector3(70.0, 0.14, 70.0), mat_sidewalk, true)
	slab.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

## 人行道中间挖掉一块矩形（给警局广场 / 水池这类自带地坪的区域用），
## 剩下四块拼起来，边缘与人行道严丝合缝，不会和补进来的地坪重叠
func _add_sidewalk_hole(cx: float, cz: float, hole: Rect2) -> void:
	var x0 := cx - 35.0
	var x1 := cx + 35.0
	var z0 := cz - 35.0
	var z1 := cz + 35.0
	var hx0 := clampf(hole.position.x, x0, x1)
	var hx1 := clampf(hole.position.x + hole.size.x, x0, x1)
	var hz0 := clampf(hole.position.y, z0, z1)
	var hz1 := clampf(hole.position.y + hole.size.y, z0, z1)
	_sidewalk_slab(x0, x1, z0, hz0)
	_sidewalk_slab(x0, x1, hz1, z1)
	_sidewalk_slab(x0, hx0, hz0, hz1)
	_sidewalk_slab(hx1, x1, hz0, hz1)

func _sidewalk_slab(x0: float, x1: float, z0: float, z1: float) -> void:
	if x1 - x0 < 0.05 or z1 - z0 < 0.05:
		return
	var slab := _add_box(self, Vector3((x0 + x1) * 0.5, 0.07, (z0 + z1) * 0.5),
		Vector3(x1 - x0, 0.14, z1 - z0), mat_sidewalk, true)
	slab.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

# ---------------------------------------------------------------- 军火超市街区
func _build_gunshop_block(cx: float, cz: float) -> void:
	# 后方两栋错落的写字楼：商店嵌在它们前面，形成临街店面
	_add_box(self, Vector3(cx - 14.0, 15.0, cz - 6.5), Vector3(28.0, 30.0, 41.0),
		_facade_material(0, 28.0, 30.0), true)
	_roof(cx - 14.0, cz - 6.5, 28.0, 41.0, 30.1)
	_add_box(self, Vector3(cx + 13.0, 9.0, cz - 6.5), Vector3(26.0, 18.0, 41.0),
		_facade_material(1, 26.0, 18.0), true)
	_roof(cx + 13.0, cz - 6.5, 26.0, 41.0, 18.1)

	# 两侧邻铺，把这一侧做成商业街
	for sx in [-1.0, 1.0]:
		_add_box(self, Vector3(cx + sx * 18.0, 2.1, cz + 20.5), Vector3(18.0, 4.2, 13.0),
			_facade_material(3, 18.0, 4.2), true)
		_add_shop_band(cx + sx * 18.0, cz + 20.5, 18.0, 13.0)
		_roof(cx + sx * 18.0, cz + 20.5, 18.0, 13.0, 4.2)

	# 店前花箱 / 长椅
	var stone := _simple_material(Color(0.44, 0.42, 0.38), 0.95)
	var leaf := _simple_material(Color(0.22, 0.36, 0.18), 0.95)
	for sx2 in [-1.0, 1.0]:
		_add_box(self, Vector3(cx + sx2 * 7.6, 0.55, cz + 30.2), Vector3(1.6, 0.85, 1.6), stone, true)
		var bush := MeshInstance3D.new()
		var bm := SphereMesh.new()
		bm.radius = 0.7
		bm.height = 1.1
		bm.radial_segments = 8
		bm.rings = 5
		bush.mesh = bm
		bush.position = Vector3(cx + sx2 * 7.6, 1.15, cz + 30.2)
		bush.material_override = leaf
		add_child(bush)
	_make_prop("bench", Vector3(cx - 12.2, 0.14, cz + 29.0), PI * 0.5)
	_make_prop("bin", Vector3(cx + 12.2, 0.14, cz + 29.0), -PI * 0.5)

	# 商店本体
	shop = load("res://scripts/WeaponShop.gd").new()
	shop.name = "WeaponShop"
	shop.position = Vector3(cx, 0.14, cz + 21.0)
	add_child(shop)

## 银行街区 (1,2)：整块地留给银行本体 + 门前广场，
## 后续抢劫玩法的逃跑路线 / 接应车辆 / 警察包抄都在这块空地上展开，不要塞满道具
func _build_bank_block(cx: float, cz: float) -> void:
	# 后方一栋低层办公楼做背景（不与银行内部空间重叠）
	_add_box(self, Vector3(cx - 26.0, 6.0, cz - 24.0), Vector3(16.0, 12.0, 12.0),
		_facade_material(1, 16.0, 12.0), true)
	_roof(cx - 26.0, cz - 24.0, 16.0, 12.0, 12.14)
	# 中心放在 cz+10：正门在 cz+24，离南侧路灯 cz+34.2 还有 10m，不会被灯柱挡门
	bank = load("res://scripts/Bank.gd").new()
	bank.name = "CityBank"
	bank.position = Vector3(cx, 0.14, cz + 10.0)
	add_child(bank)

func _add_trees_on_sidewalk(cx: float, cz: float) -> void:
	for ox in [-33.0, 33.0]:
		for oz in [-33.0, 33.0]:
			if rng.randf() < 0.75:
				tree_positions.append(Vector3(cx + ox, 0.14, cz + oz))

func _build_block(cx: float, cz: float) -> void:
	var r := rng.randf()
	if r < 0.38:
		var ph := rng.randf_range(5.0, 7.5)
		_add_box(self, Vector3(cx, ph * 0.5 + 0.14, cz), Vector3(52.0, ph, 52.0),
			_facade_material(2, 52.0, ph), true)
		_add_shop_band(cx, cz, 52.0, 52.0)
		_roof(cx, cz, 52.0, 52.0, ph + 0.14)
		_tower(cx + rng.randf_range(-3.0, 3.0), cz + rng.randf_range(-3.0, 3.0),
			rng.randf_range(24.0, 28.0), rng.randf_range(62.0, 105.0))
	elif r < 0.74:
		var ph2 := rng.randf_range(4.0, 6.0)
		_add_box(self, Vector3(cx, ph2 * 0.5 + 0.14, cz), Vector3(54.0, ph2, 54.0),
			_facade_material(3, 54.0, ph2), true)
		_add_shop_band(cx, cz, 54.0, 54.0)
		_roof(cx, cz, 54.0, 54.0, ph2 + 0.14)
		for sx in [-1.0, 1.0]:
			var side := -1.0 if rng.randf() < 0.5 else 1.0
			_tower(cx + sx * rng.randf_range(11.0, 14.0), cz + side * rng.randf_range(11.0, 14.0),
				rng.randf_range(18.0, 22.0), rng.randf_range(30.0, 55.0))
	else:
		for sx in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				if rng.randf() < 0.12:
					continue
				var w := rng.randf_range(17.0, 23.0)
				var h := rng.randf_range(11.0, 22.0)
				var x: float = cx + sx * rng.randf_range(11.0, 13.0)
				var z: float = cz + sz * rng.randf_range(11.0, 13.0)
				_add_box(self, Vector3(x, h * 0.5 + 0.14, z), Vector3(w, h, w),
					_facade_material(2 + rng.randi() % 3, w, h), true)
				_add_shop_band(x, z, w, w)
				_roof(x, z, w, w, h + 0.14)
				_add_awning(x, z, w, sz)

func _add_shop_band(x: float, z: float, w: float, d: float) -> void:
	var band_h := 2.8
	# 深色反光玻璃幕墙店面：反射天空，比贴图案更像真店面
	var m := _textured_material(tex_glass, Vector3(maxf(1.0, w / 4.0), 1.0, 1.0), 0.16, 0.15)
	m.metallic_specular = 0.6
	_add_box(self, Vector3(x, band_h * 0.5 + 0.14, z), Vector3(w + 0.24, band_h, d + 0.24), m, false)
	# 招牌带压顶，分隔店面与上部立面
	_add_box(self, Vector3(x, band_h + 0.14 + 0.08, z), Vector3(w + 0.4, 0.16, d + 0.4),
		_simple_material(Color(0.2, 0.21, 0.23), 0.8), false)
	if w >= 15.0:
		_build_shop_signs(x, z, w, d)

# ---------------------------------------------------------------- 店招
const SHOP_WORDS := [
	"咖啡", "书店", "药房", "花店", "面包房", "茶室",
	"五金", "洗衣", "诊所", "眼镜", "面馆", "文具",
	"CAFE", "MARKET", "BOOKS", "BAKERY", "FLORIST", "DELI",
]

var _sign_font: Font = null


## 系统字体优先取中文，取不到会退回默认字体（英文招牌不受影响）
func _sign_typeface() -> Font:
	if _sign_font == null:
		var sf := SystemFont.new()
		sf.font_names = PackedStringArray([
			"Microsoft YaHei", "PingFang SC", "Noto Sans CJK SC",
			"Source Han Sans SC", "SimHei", "Arial",
		])
		_sign_font = sf
	return _sign_font


## 四面玻璃幕墙上挂店招。用独立随机（seed 由坐标推出），同一栋楼每次生成一致，
## 也不消耗全局 rng，城市布局不受影响。
func _build_shop_signs(x: float, z: float, w: float, d: float) -> void:
	var sr := RandomNumberGenerator.new()
	sr.seed = int(absf(x * 37.13 + z * 91.7))
	var cols := [
		Color(1.0, 0.95, 0.82), Color(1.0, 0.87, 0.63), Color(0.76, 0.93, 1.0),
		Color(1.0, 0.82, 0.88), Color(0.86, 1.0, 0.88), Color(0.92, 0.88, 1.0),
	]
	# [位置, 朝向, 沿墙偏移轴]
	var faces := [
		[Vector3(x + w * 0.5 + 0.16, 2.46, z), PI * 0.5, true],
		[Vector3(x - w * 0.5 - 0.16, 2.46, z), -PI * 0.5, true],
		[Vector3(x, 2.46, z + d * 0.5 + 0.16), 0.0, false],
		[Vector3(x, 2.46, z - d * 0.5 - 0.16), PI, false],
	]
	for f in faces:
		if sr.randf() < 0.22:
			continue
		var base: Vector3 = f[0]
		var ry: float = f[1]
		var along_z: bool = f[2]
		var l := Label3D.new()
		l.text = SHOP_WORDS[sr.randi() % SHOP_WORDS.size()]
		l.font = _sign_typeface()
		l.font_size = 76
		l.pixel_size = 0.0115
		l.modulate = cols[sr.randi() % cols.size()]
		l.set_meta("vis11_sign_col", l.modulate)   # VIS-11：夜间提亮的基色
		shop_signs.append(l)
		l.outline_size = 7
		l.outline_modulate = Color(0.06, 0.06, 0.08, 0.9)
		l.shaded = false
		l.double_sided = false
		l.alpha_cut = Label3D.ALPHA_CUT_DISCARD
		l.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		l.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var off := sr.randf_range(-0.16, 0.16) * (d if along_z else w)
		# 招牌沿墙排开时，文字方向本身就是横向的，只需沿墙平移
		if along_z:
			l.position = base + Vector3(0.0, 0.0, off)
		else:
			l.position = base + Vector3(off, 0.0, 0.0)
		l.rotation.y = ry
		add_child(l)

func _tower(x: float, z: float, w: float, h: float) -> void:
	var idx: int = [0, 1, 5][rng.randi() % 3]
	if h > 70.0:
		# 退台塔楼：下段 + 收分上段，天际线更有层次
		var h1 := h * 0.68
		var inset := 2.4
		_add_box(self, Vector3(x, h1 * 0.5 + 0.14, z), Vector3(w, h1, w),
			_facade_material(idx, w, h1), true)
		var w2 := w - inset * 2.0
		_add_box(self, Vector3(x, h1 + 0.14 + (h - h1) * 0.5, z), Vector3(w2, h - h1, w2),
			_facade_material(idx, w2, h - h1), true)
		_roof(x, z, w2, w2, h + 0.14)
	else:
		_add_box(self, Vector3(x, h * 0.5 + 0.14, z), Vector3(w, h, w),
			_facade_material(idx, w, h), true)
		_roof(x, z, w, w, h + 0.14)

func _roof(x: float, z: float, w: float, d: float, top_y: float) -> void:
	roof_info.append({"x": x, "z": z, "w": w, "d": d, "top": top_y + 0.4})
	var roof_mat := _simple_material(Color(0.46, 0.48, 0.51), 0.95)
	_add_box(self, Vector3(x, top_y + 0.2, z), Vector3(w + 0.3, 0.4, d + 0.3), roof_mat, false)
	var n := 1 + rng.randi() % 3
	for i in n:
		var sx := rng.randf_range(1.5, 2.5)
		var sy := rng.randf_range(0.8, 1.4)
		var sz := rng.randf_range(1.2, 2.0)
		_add_box(self,
			Vector3(x + rng.randf_range(-w * 0.25, w * 0.25), top_y + 0.4 + sy * 0.5, z + rng.randf_range(-d * 0.25, d * 0.25)),
			Vector3(sx, sy, sz),
			_simple_material(Color(0.55, 0.57, 0.6), 0.85), false)

func _add_awning(x: float, z: float, w: float, sz: float) -> void:
	var cols := [Color(0.75, 0.22, 0.17), Color(0.17, 0.48, 0.29),
		Color(0.17, 0.42, 0.69), Color(0.72, 0.48, 0.12)]
	var mat := _simple_material(cols[rng.randi() % cols.size()], 0.8)
	_add_box(self, Vector3(x, 3.4, z + sz * (w * 0.5 + 0.8)),
		Vector3(w * 0.55, 0.18, 1.6), mat, false)

# ---------------------------------------------------------------- 公园 / 停车场
func _build_park(cx: float, cz: float) -> void:
	# 草坪：圆形池塘洞口 -> 街区矩形，洞边正好卡在池壁上
	_build_pond_lawn(cx, cz)

	var px := cx + 14.0
	var pz := cz + 14.0

	# ---------------- 十字步道
	var path_mat := _simple_material(Color(0.62, 0.58, 0.5), 0.95)
	var p1 := _add_box(self, Vector3(cx, 0.155, cz), Vector3(64.0, 0.05, 3.6), path_mat, false)
	p1.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var p2 := _add_box(self, Vector3(cx, 0.155, cz), Vector3(3.6, 0.05, 64.0), path_mat, false)
	p2.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# ---------------- 池塘本体（池壁 / 池底 / 水面 / 石沿 / 环池铺装 / 芦苇 / 石头）
	_build_pond(px, pz)

	# ---------------- 池边长椅：四个斜角，正对水面，各自带一块石铺小台
	for k in 4:
		var a := PI * 0.25 + float(k) * PI * 0.5
		var bx := px + cos(a) * 13.9
		var bz := pz + sin(a) * 13.9
		var ry := atan2(px - bx, pz - bz)
		var pad := _add_box(self, Vector3(bx, PARK_GRASS_Y + 0.012, bz),
			Vector3(2.4, 0.03, 1.25), mat_sidewalk, false)
		pad.rotation.y = ry
		pad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_make_prop("bench", Vector3(bx, PARK_GRASS_Y + 0.03, bz), ry)

	# ---------------- 垃圾桶：错开长椅
	for k in 2:
		var a2 := 0.38 + float(k) * PI
		_make_prop("bin", Vector3(px + cos(a2) * 13.9, PARK_GRASS_Y, pz + sin(a2) * 13.9), 0.0)

	# ---------------- 公园树：手工点位，避开步道 / 铺装环 / 长椅
	for off in [
		Vector2(-27.0, -27.0), Vector2(27.0, -27.0), Vector2(-27.0, 27.0), Vector2(27.0, 27.0),
		Vector2(-14.0, -27.0), Vector2(14.0, -27.0), Vector2(-27.0, -14.0), Vector2(27.0, -14.0),
		Vector2(-27.0, 14.0), Vector2(-14.0, 27.0),
	]:
		tree_positions.append(Vector3(cx + off.x, PARK_GRASS_Y, cz + off.y))

# ---------------------------------------------------------------- 池塘
## 池塘：池壁 + 池底 + 水面 + 石沿压顶 + 环池铺装 + 岸边芦苇石头
func _build_pond(px: float, pz: float) -> void:
	var segs := 64

	# 池壁（泥土，双面可见）+ 池底沙地
	var wall_mat := _simple_material(Color(0.40, 0.33, 0.24), 0.98)
	wall_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var wall := MeshInstance3D.new()
	var wm := CylinderMesh.new()
	wm.top_radius = POND_WALL_R
	wm.bottom_radius = POND_WALL_R
	wm.height = 2.62
	wm.radial_segments = 48
	wm.cap_top = false
	wm.cap_bottom = false
	wall.mesh = wm
	wall.position = Vector3(px, -1.02, pz)
	wall.material_override = wall_mat
	add_child(wall)

	var floor_mi := MeshInstance3D.new()
	var fm := CylinderMesh.new()
	fm.top_radius = POND_WALL_R
	fm.bottom_radius = POND_WALL_R
	fm.height = 0.3
	fm.radial_segments = 48
	floor_mi.mesh = fm
	floor_mi.position = Vector3(px, POND_FLOOR_Y - 0.15, pz)
	floor_mi.material_override = _simple_material(Color(0.52, 0.46, 0.33), 1.0)
	add_child(floor_mi)
	_add_collider_cyl(POND_WALL_R, 0.3, Vector3(px, POND_FLOOR_Y - 0.15, pz))

	# 湿岸：水面之下的一圈深色带，水边不会像悬空的圆片
	var shore_mat := StandardMaterial3D.new()
	shore_mat.albedo_color = Color(0.19, 0.26, 0.23)
	shore_mat.roughness = 0.8
	shore_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var shore := MeshInstance3D.new()
	var sm := CylinderMesh.new()
	sm.top_radius = POND_WATER_R + 0.03
	sm.bottom_radius = POND_WATER_R + 0.03
	sm.height = 0.72
	sm.radial_segments = segs
	sm.cap_top = false
	sm.cap_bottom = false
	shore.mesh = sm
	shore.position = Vector3(px, POND_WATER_Y - 0.37, pz)
	shore.material_override = shore_mat
	add_child(shore)

	# 水面：单个圆盘（原来用圆柱体会出现扇形高光 + 双面叠加）
	var water_mat := StandardMaterial3D.new()
	water_mat.albedo_color = Color(0.14, 0.38, 0.44, 0.62)
	water_mat.roughness = 0.72
	water_mat.metallic = 0.0
	water_mat.metallic_specular = 0.10
	water_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	water_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_flat_disc("PondWater", px, pz, POND_WATER_R, POND_WATER_Y, segs, water_mat)

	# 石沿压顶：顶面（石砖贴图）+ 外立面 + 内立面（纯色，避免环向拉伸）
	var cope_side: StandardMaterial3D = _simple_material(Color(0.60, 0.59, 0.55), 0.86).duplicate()
	cope_side.cull_mode = BaseMaterial3D.CULL_DISABLED
	var cope_top: StandardMaterial3D = mat_sidewalk.duplicate()
	cope_top.albedo_color = Color(0.94, 0.93, 0.89)
	cope_top.roughness = 0.82
	cope_top.cull_mode = BaseMaterial3D.CULL_DISABLED
	_flat_ring("PondCope", px, pz, POND_COPE_IN, POND_COPE_OUT, PARK_COPE_Y, segs, cope_top, 0.4857)
	_ring_wall("PondCopeOut", px, pz, POND_COPE_OUT, PARK_COPE_Y + 0.02, -0.05, segs, cope_side)
	_ring_wall("PondCopeIn", px, pz, POND_COPE_IN, PARK_COPE_Y + 0.005, -0.55, segs, cope_side)

	# 环池铺装：石砖走道，草坪从它外缘开始
	var apron_mat: StandardMaterial3D = mat_sidewalk.duplicate()
	apron_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_flat_ring("PondApron", px, pz, POND_COPE_OUT, POND_APRON_OUT, PARK_APRON_Y, segs, apron_mat, 0.4857)
	# 铺装外缘压边，草坪与铺装之间不会出现"齐口"
	_ring_wall("PondApronEdge", px, pz, POND_APRON_OUT, PARK_APRON_Y, PARK_GRASS_Y - 0.02, segs, cope_side)

	# 岸边芦苇（贴水面的细秆丛）
	var reed_mat := _simple_material(Color(0.29, 0.40, 0.20), 0.9)
	var stem := CylinderMesh.new()
	stem.top_radius = 0.012
	stem.bottom_radius = 0.026
	stem.height = 1.0
	stem.radial_segments = 4
	for k in 7:
		var a := 0.55 + float(k) * TAU / 7.0
		var bx := px + cos(a) * (POND_WATER_R - 0.35)
		var bz := pz + sin(a) * (POND_WATER_R - 0.35)
		for j in 5:
			var off := Vector3(cos(float(j) * 2.1) * 0.28, 0.0, sin(float(j) * 2.1) * 0.28)
			var mi := MeshInstance3D.new()
			mi.mesh = stem
			mi.position = Vector3(bx + off.x, POND_WATER_Y + 0.34, bz + off.z)
			mi.rotation.x = sin(float(j) * 1.7) * 0.10
			mi.rotation.z = cos(float(j) * 1.3) * 0.10
			mi.scale = Vector3(1.0, 0.85 + 0.06 * float(j), 1.0)
			mi.material_override = reed_mat
			add_child(mi)
			var tip := MeshInstance3D.new()
			var tm := CylinderMesh.new()
			tm.top_radius = 0.028
			tm.bottom_radius = 0.018
			tm.height = 0.22
			tm.radial_segments = 5
			tip.mesh = tm
			tip.position = mi.position + Vector3(0.0, 0.48 * mi.scale.y, 0.0)
			tip.material_override = _simple_material(Color(0.45, 0.38, 0.20), 0.95)
			add_child(tip)

	# 岸边石头：半沉在水里，挡住"水面直接切到石沿"的硬边
	for k in 7:
		var a2 := 1.1 + float(k) * TAU / 7.0
		var rr := POND_WATER_R - 0.7 + float(k % 3) * 0.24
		var rock := MeshInstance3D.new()
		var rm := SphereMesh.new()
		rm.radius = 0.45 + float(k % 2) * 0.18
		rm.height = rm.radius * 1.2
		rm.radial_segments = 7
		rm.rings = 4
		rock.mesh = rm
		rock.position = Vector3(px + cos(a2) * rr, POND_WATER_Y + 0.1, pz + sin(a2) * rr)
		rock.scale = Vector3(1.3, 0.66, 1.0)
		rock.rotation.y = a2
		rock.material_override = _simple_material(Color(0.50, 0.49, 0.45), 0.92)
		add_child(rock)


func _build_parking(cx: float, cz: float) -> void:
	var lot := _add_box(self, Vector3(cx, 0.08, cz), Vector3(64.0, 0.15, 64.0), mat_park, true)
	lot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# ---------------- 车位标线：两排各 14 个车位（宽 3.35m），MultiMesh 一次画完
	var slot_w := 3.35
	var line_x: Array[Transform3D] = []
	for row in 2:
		var lz: float = cz + (12.0 if row == 0 else -12.0)
		for k in 15:
			var lx := cx - 23.45 + float(k) * slot_w
			line_x.append(Transform3D(Basis(), Vector3(lx, 0.162, lz)))
	var line_mesh := BoxMesh.new()
	line_mesh.size = Vector3(0.09, 0.012, 5.2)
	_build_multimesh(line_mesh, line_x, _simple_material(Color(0.82, 0.83, 0.80), 0.7), false)

	# ---------------- 挡车器：每个车位一只黄黑挡轮条
	var stop_xf: Array[Transform3D] = []
	for row in 2:
		var sz: float = cz + (14.45 if row == 0 else -14.45)
		for k in 14:
			var sx := cx - 23.45 + (float(k) + 0.5) * slot_w
			stop_xf.append(Transform3D(Basis(), Vector3(sx, 0.21, sz)))
	var stop_mesh := BoxMesh.new()
	stop_mesh.size = Vector3(1.7, 0.13, 0.16)
	_build_multimesh(stop_mesh, stop_xf, _simple_material(Color(0.82, 0.64, 0.10), 0.8), false)

	# ---------------- 中央行车通道：白色直行箭头
	var arrow_mat := _simple_material(Color(0.86, 0.87, 0.84), 0.7)
	for ax in [-15.0, 0.0, 15.0]:
		_add_box(self, Vector3(cx + ax, 0.163, cz), Vector3(0.26, 0.012, 2.0), arrow_mat, false)
		for side in [-1.0, 1.0]:
			var wing := _add_box(self, Vector3(cx + ax + side * 0.30, 0.163, cz - 0.72),
				Vector3(0.24, 0.012, 0.86), arrow_mat, false)
			wing.rotation.y = side * 0.62

	# ---------------- 停放车辆：车位内 7 辆（随机数消耗与旧版一致）
	for s in [1, 4, 7, 10]:
		_add_parked_car(cx - 23.45 + (float(s) + 0.5) * slot_w, cz + 12.0, PI, 0.155)
	for s in [2, 5, 8]:
		_add_parked_car(cx - 23.45 + (float(s) + 0.5) * slot_w, cz - 12.0, 0.0, 0.155)

	# ---------------- 入口道闸（靠道路一侧）：底座 + 立柱 + 红白抬杆 + 读卡器
	var gx := cx - 6.0
	var gz := cz - 30.6
	_add_box(self, Vector3(gx - 3.4, 0.24, gz), Vector3(0.36, 0.30, 0.36), m_cabinet, false)
	var pole := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 0.075
	pm.bottom_radius = 0.09
	pm.height = 1.15
	pm.radial_segments = 8
	pole.mesh = pm
	pole.position = Vector3(gx - 3.4, 0.85, gz)
	pole.material_override = _simple_material(Color(0.86, 0.87, 0.88), 0.35, 0.7)
	add_child(pole)
	var boom := Node3D.new()
	boom.position = Vector3(gx - 3.4, 1.36, gz)
	boom.rotation.z = 0.42   # 抬起状态
	add_child(boom)
	for k in 4:
		var seg := _add_box(boom, Vector3(0.66 + float(k) * 1.32, 0.0, 0.0),
			Vector3(1.28, 0.10, 0.09), _simple_material(
				Color(0.80, 0.10, 0.09) if k % 2 == 0 else Color(0.92, 0.92, 0.90), 0.6), false)
		seg.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var reader := _add_box(self, Vector3(gx - 1.6, 1.05, gz), Vector3(0.22, 0.32, 0.16),
		_simple_material(Color(0.16, 0.18, 0.20), 0.5, 0.3), false)
	reader.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# ---------------- 停车标志牌：蓝底白 P + 中文副牌
	var sx0 := cx - 13.0
	var sz0 := cz - 30.2
	var sp := MeshInstance3D.new()
	var spm := CylinderMesh.new()
	spm.top_radius = 0.055
	spm.bottom_radius = 0.07
	spm.height = 2.6
	spm.radial_segments = 8
	sp.mesh = spm
	sp.position = Vector3(sx0, 1.44, sz0)
	sp.material_override = _simple_material(Color(0.55, 0.57, 0.58), 0.4, 0.7)
	add_child(sp)
	_add_box(self, Vector3(sx0, 2.55, sz0), Vector3(0.92, 1.05, 0.06),
		_simple_material(Color(0.10, 0.32, 0.62), 0.6), false)
	_add_box(self, Vector3(sx0, 1.92, sz0), Vector3(0.86, 0.22, 0.05),
		_simple_material(Color(0.92, 0.92, 0.90), 0.7), false)
	var pfont := SystemFont.new()
	pfont.font_names = PackedStringArray(["Arial", "Microsoft YaHei", "sans-serif"])
	var p_label := Label3D.new()
	p_label.text = "P"
	p_label.font = pfont
	p_label.font_size = 128
	p_label.pixel_size = 0.0055
	p_label.modulate = Color(0.96, 0.97, 0.98)
	p_label.outline_size = 0
	p_label.shaded = false
	p_label.position = Vector3(sx0, 2.58, sz0 - 0.05)
	p_label.rotation.y = PI
	add_child(p_label)
	var p_label2 := p_label.duplicate() as Label3D
	p_label2.position = Vector3(sx0, 2.58, sz0 + 0.05)
	p_label2.rotation.y = 0.0
	add_child(p_label2)
	var c_label := Label3D.new()
	c_label.text = "停车场"
	c_label.font = pfont
	c_label.font_size = 40
	c_label.pixel_size = 0.0042
	c_label.modulate = Color(0.16, 0.18, 0.22)
	c_label.shaded = false
	c_label.position = Vector3(sx0, 1.92, sz0 + 0.04)
	add_child(c_label)

	# ---------------- 场地照明灯：四角四根
	for sx in [-26.0, 26.0]:
		for sz in [-26.0, 26.0]:
			var lp := MeshInstance3D.new()
			var lpm := CylinderMesh.new()
			lpm.top_radius = 0.07
			lpm.bottom_radius = 0.10
			lpm.height = 4.8
			lpm.radial_segments = 8
			lp.mesh = lpm
			lp.position = Vector3(cx + sx, 2.55, cz + sz)
			lp.material_override = _simple_material(Color(0.30, 0.32, 0.34), 0.45, 0.6)
			add_child(lp)
			var head := _add_box(self, Vector3(cx + sx, 5.0, cz + sz), Vector3(0.62, 0.14, 0.42),
				_simple_material(Color(0.20, 0.22, 0.24), 0.4, 0.5), false)
			head.rotation.x = -0.12
			_add_static_local(self, Vector3(cx + sx, 2.55, cz + sz), Vector3(0.28, 4.8, 0.28))

	# ---------------- 监控杆：入口旁，横臂挂两个摄像头
	var mpx := cx + 3.0
	var mpz := cz - 29.6
	var mp := MeshInstance3D.new()
	var mpm := CylinderMesh.new()
	mpm.top_radius = 0.06
	mpm.bottom_radius = 0.08
	mpm.height = 3.4
	mpm.radial_segments = 8
	mp.mesh = mpm
	mp.position = Vector3(mpx, 1.85, mpz)
	mp.material_override = _simple_material(Color(0.42, 0.44, 0.46), 0.5, 0.5)
	add_child(mp)
	_add_box(self, Vector3(mpx, 3.5, mpz + 0.7), Vector3(0.07, 0.07, 1.5),
		_simple_material(Color(0.42, 0.44, 0.46), 0.5, 0.5), false)
	for dz in [0.35, 1.1]:
		var cam := _add_box(self, Vector3(mpx, 3.4, mpz + dz), Vector3(0.16, 0.16, 0.34),
			_simple_material(Color(0.90, 0.90, 0.88), 0.55), false)
		cam.rotation.x = 0.45
	_add_static_local(self, Vector3(mpx, 1.85, mpz), Vector3(0.22, 3.4, 0.22))

	# ---------------- 地面油渍：旧车漏的（独立 rng，不动全局布局）
	var prng := RandomNumberGenerator.new()
	prng.seed = 770412
	for k in 3:
		var blob := MeshInstance3D.new()
		blob.mesh = _make_blob_mesh(prng.randf_range(0.65, 1.25), 16, prng)
		var bm := StandardMaterial3D.new()
		bm.albedo_color = Color(0.10, 0.10, 0.11)
		bm.roughness = 0.55
		bm.metallic = 0.1
		blob.material_override = bm
		blob.position = Vector3(cx + prng.randf_range(-20.0, 20.0), 0.159,
			cz + prng.randf_range(-8.0, 8.0))
		blob.scale = Vector3(1.0, 1.0, prng.randf_range(0.6, 1.0))
		blob.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(blob)

	# ---------------- 两侧绿篱 + 垃圾桶
	var hedge_mat := _simple_material(Color(0.20, 0.34, 0.17), 0.95)
	for k in 7:
		for side in [-1.0, 1.0]:
			var bush := MeshInstance3D.new()
			var bsm := SphereMesh.new()
			bsm.radius = prng.randf_range(0.55, 0.72)
			bsm.height = bsm.radius * 1.7
			bsm.radial_segments = 9
			bsm.rings = 5
			bush.mesh = bsm
			bush.position = Vector3(cx + side * 30.6, 0.5,
				cz - 21.0 + float(k) * 6.6)
			bush.material_override = hedge_mat
			add_child(bush)
	for bz2 in [cz - 20.0, cz + 20.0]:
		var bin := MeshInstance3D.new()
		var bnm := CylinderMesh.new()
		bnm.top_radius = 0.28
		bnm.bottom_radius = 0.24
		bnm.height = 0.72
		bnm.radial_segments = 12
		bin.mesh = bnm
		bin.position = Vector3(cx + 29.4, 0.51, bz2)
		bin.material_override = m_bin
		add_child(bin)

func _add_curb_cars(cx: float, cz: float) -> void:
	for side in 4:
		if rng.randf() > 0.45:
			continue
		var off: float = [-22.0, -10.0, 10.0, 22.0][rng.randi() % 4]
		var x := cx
		var z := cz
		var ry := 0.0
		# 停车带贴路缘：人行道 70m 宽 → 路缘在离街区中心 35m 处，车停在 36.0 正好压着路缘
		if side == 0:
			x = cx + 36.0
			z = cz + off
		elif side == 1:
			x = cx - 36.0
			z = cz + off
		elif side == 2:
			x = cx + off
			z = cz + 36.0
			ry = PI * 0.5
		else:
			x = cx + off
			z = cz - 36.0
			ry = PI * 0.5
		if Vector2(x, z).distance_to(Vector2(-80.0, -95.0)) < 26.0:
			continue
		_add_parked_car(x, z, ry + (0.0 if rng.randf() < 0.5 else PI))

func _add_parked_car(x: float, z: float, ry: float, base_y := 0.0) -> void:
	# 路边停车以轿车为主，偶尔停一台吉普 / 跑车
	var r := rng.randf()
	var kind := "sedan"
	if r < 0.10:
		kind = "jeep"
	elif r < 0.22:
		kind = "sports"
	var col := Color(0.72, 0.2, 0.16) if rng.randf() < 0.5 else Color(0.15, 0.4, 0.6)
	var car := _make_car(col, kind)
	car.position = Vector3(x, base_y, z)
	car.rotation.y = ry
	add_child(car)
	register_parked_car(car, col, false)

## 生成一台静态车（路边停车 / 车流 / 桥上车流共用）
## kind 为空时按权重随机（公交不参与随机，只在公交线路上跑）
func _make_car(color := Color(0.7, 0.2, 0.16), kind := "", brand_idx := -1) -> Node3D:
	if kind == "":
		var r := rng.randf()
		kind = "sports" if r < 0.12 else ("jeep" if r < 0.24 else "sedan")
	var bi := brand_idx
	if bi < 0:
		bi = veh_serial
	veh_serial += 1
	var spec: Dictionary = VehicleKit.spec(kind)
	var brand: Dictionary = VehicleKit.brand(kind, bi)
	var root := Node3D.new()
	# AI 车的车头朝 +Z（车流按 atan2(heading.x, heading.z) 定朝向），模型整体转 180°
	var model := Node3D.new()
	model.rotation.y = PI
	root.add_child(model)
	VehicleKit.build(model, kind, brand, car_head_mat, car_tail_mat)

	# 视距裁剪：AI 车超过 220m 就整台不画（此时车只有几个像素），
	# 大幅压低外城铺开后的 draw call；玩家自己开的车由 Car.gd 重建，不受影响
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var mmi := mi as MeshInstance3D
		if mmi != null:
			mmi.visibility_range_end = 220.0
			mmi.visibility_range_end_margin = 30.0

	# 实体碰撞：停车与交通车辆都能被撞到
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	var size: Vector3 = spec["size"]
	shape.size = size
	cs.shape = shape
	cs.position = Vector3(0.0, size.y * 0.5, 0.0)
	body.add_child(cs)
	root.add_child(body)
	root.set_meta("veh_kind", kind)
	root.set_meta("veh_brand", bi)
	root.set_meta("veh_mass", float(spec["mass"]))
	root.set_meta("veh_size", size)
	# 登记为可摧毁载具（子弹累计伤害 / 火箭 / 手雷）
	_register_vehicle(root, body, float(spec["hp"]))
	return root

# ---------------------------------------------------------------- 树木 / 路灯
func _build_trees() -> void:
	# 城外树带：给外城最外圈（568m）之外留一条自然过渡
	for i in 150:
		var a := rng.randf() * TAU
		var r := rng.randf_range(592.0, 720.0)
		tree_positions.append(Vector3(cos(a) * r, -0.04, sin(a) * r))
	if tree_positions.is_empty():
		return
	var trunk_mesh := CylinderMesh.new()
	trunk_mesh.top_radius = 0.22
	trunk_mesh.bottom_radius = 0.3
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

	for i in n:
		var p := tree_positions[i]
		var s := rng.randf_range(0.85, 1.25)
		var b := Basis().scaled(Vector3(s, s, s))
		trunk_mm.set_instance_transform(i, Transform3D(b, p + Vector3(0.0, 1.4 * s, 0.0)))
		leaf_mm.set_instance_transform(i, Transform3D(b, p + Vector3(0.0, 4.0 * s, 0.0)))
		leaf_mm.set_instance_color(i, Color(0.22, 0.38, 0.18).lightened(rng.randf_range(-0.06, 0.1)))

	var trunk_mi := MultiMeshInstance3D.new()
	trunk_mi.multimesh = trunk_mm
	trunk_mi.material_override = _simple_material(Color(0.42, 0.31, 0.21), 1.0)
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

	# 树干碰撞体：车和人都不能穿树
	for p in tree_positions:
		var cs := CollisionShape3D.new()
		var shape := CylinderShape3D.new()
		shape.radius = 0.36
		shape.height = 3.0
		cs.shape = shape
		cs.position = Vector3(p.x, p.y + 1.5, p.z)
		statics.add_child(cs)

	# VIS-05：树视觉重建（主干/枝干/叶簇 + 自动 LOD）——原 MultiMesh 照常构建
	#（rng 消耗保持不变），构建完成后被 TreeGenerator 移除替换；位置逐棵来自
	# tree_positions，零新增 rng 消耗。TreeGenerator.enabled=false 时原样保留。
	TreeGen.upgrade(self, tree_positions)

## 路灯规划（内城）：5 纵 5 横，每条路两侧各排一行灯，桩号等距。
## 立杆规则（避免"路灯长在马路中间"）：
##   1. 灯杆必须踩在街区人行道上（on_sidewalk 校验），路口 / 桥面 / 河岸一律跳过
##   2. 离路缘固定退让 LAMP_CURB_GAP，斑马线前后 LAMP_CROSS_CLEAR 内不放
##   3. 灯臂一律朝路心伸出，灯头压在行车道上方
func _build_lamps() -> void:
	_ensure_lamp_material()
	var spots: Array = []
	for k in GRID + 1:
		var r := road_at(k)
		_lamp_row(spots, r, true)    # 东西向道路（沿 X 走）
		_lamp_row(spots, r, false)   # 南北向道路（沿 Z 走)

	# 公园环池路灯：四盏立在铺装环上，灯臂朝池心
	for k in 4:
		var a := float(k) * PI * 0.5
		spots.append({
			"pos": Vector3(POND_X + cos(a) * 12.02, PARK_APRON_Y, POND_Z + sin(a) * 12.02),
			"to_road": Vector3(-cos(a), 0.0, -sin(a)),
		})
	build_lamp_instances(spots)
	_init_lamp_light_pool()

## 沿一条路排一行灯。road_center 是这条路中线的横断面坐标，along_x = 这条路沿 X 轴走
func _lamp_row(out: Array, road_center: float, along_x: bool) -> void:
	var s := first_lamp_station(-CITY_HALF)
	while s <= CITY_HALF:
		for side in [-1.0, 1.0]:
			var off := INNER_CURB + LAMP_CURB_GAP
			var p: Vector3
			var to_road: Vector3
			if along_x:
				p = Vector3(s, SIDEWALK_Y, road_center + side * off)
				to_road = Vector3(0.0, 0.0, -side)
			else:
				p = Vector3(road_center + side * off, SIDEWALK_Y, s)
				to_road = Vector3(-side, 0.0, 0.0)
			_try_lamp(out, p, to_road, s)
		s += LAMP_PITCH

## 灯位桩号：从 from 起第一个"离 80m 路口网格正好 20m"的位置。
## 这样整条路的灯是等距的（不会出现路口吞掉一根、间距忽长忽短）
func first_lamp_station(from: float) -> float:
	return ceilf((from - LAMP_PITCH * 0.5) / LAMP_PITCH) * LAMP_PITCH + LAMP_PITCH * 0.5

## 外城用的灯杆退让量 / 间距：与内城共用同一套规格
func outer_lamp_offset() -> float:
	return OUTER_CURB + LAMP_CURB_GAP

func lamp_pitch() -> float:
	return LAMP_PITCH

## 单根灯杆的准入判定：不满足就整根不生成（宁缺勿滥，绝不让杆子压到车道）
func _try_lamp(out: Array, p: Vector3, to_road: Vector3, along: float) -> void:
	if not on_sidewalk(p):
		return
	# 路口净空：斑马线前后 LAMP_CROSS_CLEAR 米不放灯（路灯挂在路口正中会挡视线）
	var m := fposmod(along + 10000.0, PITCH)
	if minf(m, PITCH - m) < LAMP_CROSS_CLEAR:
		return
	# 门口净空：军火超市 / 警察局正门
	for q in lamp_keepout:
		if Vector2(p.x - q.x, p.z - q.y).length() < 7.5:
			return
	out.append({"pos": p, "to_road": to_road.normalized()})

## 这个点是否踩在街区人行道铺装上（内城 70m / 外城 66m 方块）
## 路口、护城河、绿带、机场都不铺人行道，所以这个判定天然把灯挡在车道外
func on_sidewalk(p: Vector3) -> bool:
	for i in GRID:
		for j in GRID:
			if absf(p.x - block_at(j)) <= 34.9 and absf(p.z - block_at(i)) <= 34.9:
				return true
	for c in outer_block_centers():
		if absf(p.x - c.x) <= 33.0 and absf(p.z - c.y) <= 33.0:
			return true
	return false

## 灯头材质：夜里要开自发光，不能走 _simple_material 的共享缓存
func _ensure_lamp_material() -> void:
	if lamp_head_mat != null:
		return
	lamp_head_mat = StandardMaterial3D.new()
	lamp_head_mat.albedo_color = Color(0.2, 0.22, 0.24)
	lamp_head_mat.roughness = 0.4
	lamp_head_mat.metallic = 0.5
	lamp_head_mat.emission_enabled = false
	lamp_head_mat.emission = Color(1.0, 0.88, 0.66)
	lamp_head_mat.emission_energy_multiplier = 0.0

## 把一批灯位（{pos, to_road}）合成实例：灯杆 + 灯臂 + 灯头各一个 MultiMesh
## 内城与外城各调一次，保证全城的灯是同一套规格
func build_lamp_instances(spots: Array) -> void:
	if spots.is_empty():
		return
	_ensure_lamp_material()
	var pole_xf: Array[Transform3D] = []
	var arm_xf: Array[Transform3D] = []
	var head_xf: Array[Transform3D] = []
	for sp in spots:
		var pos: Vector3 = sp["pos"]
		var to_road: Vector3 = sp["to_road"]
		# 灯臂（局部 +X）指向路心：basis.x = to_road  =>  yaw = atan2(-z, x)
		var base := Transform3D(Basis(Vector3.UP, atan2(-to_road.z, to_road.x)), pos)
		pole_xf.append(base * Transform3D(Basis(), Vector3(0.0, LAMP_POLE_H * 0.5, 0.0)))
		arm_xf.append(base * Transform3D(Basis(), Vector3(LAMP_ARM * 0.5, LAMP_ARM_Y, 0.0)))
		head_xf.append(base * Transform3D(Basis(),
			Vector3(LAMP_ARM, LAMP_ARM_Y - 0.09, 0.0)))

	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = 0.085
	pole_mesh.bottom_radius = 0.135
	pole_mesh.height = LAMP_POLE_H
	pole_mesh.radial_segments = 8
	_build_multimesh(pole_mesh, pole_xf, _simple_material(Color(0.24, 0.26, 0.28), 0.5, 0.6))

	var arm_mesh := BoxMesh.new()
	arm_mesh.size = Vector3(LAMP_ARM, 0.10, 0.10)
	_build_multimesh(arm_mesh, arm_xf, _simple_material(Color(0.26, 0.28, 0.30), 0.5, 0.55), false)

	var head_mesh := BoxMesh.new()
	head_mesh.size = Vector3(0.92, 0.17, 0.36)
	_build_multimesh(head_mesh, head_xf, lamp_head_mat, false)

	# 灯杆碰撞：人和车都撞不过去
	for t in pole_xf:
		var cs := CollisionShape3D.new()
		var sh := CylinderShape3D.new()
		sh.radius = 0.26
		sh.height = LAMP_POLE_H
		cs.shape = sh
		cs.position = t.origin
		statics.add_child(cs)

	for t in head_xf:
		lamp_heads.append(t.origin)

## 夜里只给离玩家最近的若干盏灯配真实点光：
## 全城灯杆四百多根，逐盏挂 OmniLight 会把灯数量直接顶爆，帧率必崩
func _init_lamp_light_pool() -> void:
	for i in LAMP_LIGHT_POOL:
		var ol := OmniLight3D.new()
		ol.light_color = Color(1.0, 0.87, 0.66)
		ol.light_energy = 0.0
		ol.omni_range = 19.0
		ol.omni_attenuation = 1.1
		ol.shadow_enabled = false
		ol.visible = false
		add_child(ol)
		lamp_lights.append(ol)

## 就近分配点光：先挑最近 N 个灯头（简单选择，不做全排序）
func _refresh_lamp_lights() -> void:
	if not lamp_night or lamp_heads.is_empty():
		return
	var focus := Vector3.ZERO
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		focus = cam.global_position
	var bd := PackedFloat32Array()
	var bp := PackedVector3Array()
	for p in lamp_heads:
		var d := p.distance_squared_to(focus)
		if bd.size() < lamp_lights.size():
			bd.append(d)
			bp.append(p)
			continue
		var worst := 0
		for i in bd.size():
			if bd[i] > bd[worst]:
				worst = i
		if d < bd[worst]:
			bd[worst] = d
			bp[worst] = p
	for i in lamp_lights.size():
		var ol := lamp_lights[i]
		if i < bp.size():
			ol.global_position = bp[i] + Vector3(0.0, -0.2, 0.0)
			ol.visible = true
			ol.light_energy = 3.4
		else:
			ol.visible = false
			ol.light_energy = 0.0

## 夜间：灯头自发光 + 就近点亮全向光
func apply_night(on: bool) -> void:
	lamp_night = on
	if lamp_head_mat != null:
		lamp_head_mat.emission_enabled = on
		lamp_head_mat.emission_energy_multiplier = 3.2 if on else 0.0
	for l in lamp_lights:
		l.visible = on
		l.light_energy = 0.0
	if on:
		_refresh_lamp_lights()
	# 车灯：灯条走自发光，玩家驾驶的车另有真实聚光灯
	if car_head_mat != null:
		car_head_mat.emission_enabled = on
		car_head_mat.emission_energy_multiplier = 7.0 if on else 0.0
	if car_tail_mat != null:
		car_tail_mat.emission_enabled = on
		car_tail_mat.emission_energy_multiplier = 3.4 if on else 0.0
	for c in drivable_cars:
		if c != null and is_instance_valid(c) and c.has_method("set_lights"):
			c.call("set_lights", on)
	# VIS-11：店招夜间提亮（D2 亮度层级）——基色存于 meta，白天还原
	for s in shop_signs:
		if s != null and is_instance_valid(s):
			var bc: Color = s.get_meta("vis11_sign_col", Color.WHITE)
			var k := 1.16 if on else 1.0
			s.modulate = Color(minf(bc.r * k, 1.0), minf(bc.g * k, 1.0), minf(bc.b * k, 1.0))


## 雨幕：GPU 粒子，斜向落下的细长条。位置由 _process 每帧跟随相机
func _build_rain() -> void:
	var p := GPUParticles3D.new()
	p.name = "Rain"
	p.amount = 2200
	p.lifetime = 1.1
	p.visibility_aabb = AABB(Vector3(-50, -24, -50), Vector3(100, 48, 100))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(38, 1.5, 38)
	pm.direction = Vector3(0.12, -1.0, 0.0)
	pm.spread = 2.5
	pm.initial_velocity_min = 24.0
	pm.initial_velocity_max = 30.0
	pm.gravity = Vector3(0.0, -7.0, 0.0)
	pm.scale_min = 0.7
	pm.scale_max = 1.3
	p.process_material = pm

	var m := BoxMesh.new()
	m.size = Vector3(0.016, 0.52, 0.016)
	p.draw_pass_1 = m

	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.78, 0.84, 0.92, 0.42)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	# 镜头前的雨滴会糊成一根大白棍，用距离淡出掐掉近处
	mat.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	mat.distance_fade_min_distance = 1.3
	mat.distance_fade_max_distance = 3.8
	p.material_override = mat

	p.position = Vector3(0.0, 16.0, 0.0)
	p.emitting = false
	p.visible = false
	add_child(p)
	rain_fx = p


## 雨天：路面变湿——变暗、变光、金属度上升，配合 SSR 才出倒影
## 雨天开关：只负责雨幕粒子；地表湿润由 set_wetness 连续插值（VIS-12/D1：
## 天气切换不再瞬间变镜面，湿→干/干→湿约 12 秒渐变，由 Quality 每帧驱动）
func apply_rain(on: bool) -> void:
	if rain_fx != null:
		rain_fx.emitting = on
		rain_fx.visible = on


## 湿润度 0（干）~1（全湿）：路面/人行道/公园地表参数连续插值。
## roughness_texture（VIS-04）会乘在标量上，湿润变化仍有斑驳层次。
func set_wetness(w: float) -> void:
	rain_wet = clampf(w, 0.0, 1.0)
	if mat_ground != null:
		mat_ground.roughness = lerpf(0.92, 0.13, rain_wet)
		mat_ground.metallic = lerpf(0.0, 0.36, rain_wet)
		mat_ground.albedo_color = Color(1, 1, 1).lerp(
			Color(0.70, 0.71, 0.76), rain_wet)
	if mat_sidewalk != null:
		mat_sidewalk.roughness = lerpf(0.90, 0.26, rain_wet)
		mat_sidewalk.metallic = lerpf(0.0, 0.22, rain_wet)
		mat_sidewalk.albedo_color = Color(1, 1, 1).lerp(
			Color(0.82, 0.83, 0.86), rain_wet)
	if mat_park != null:
		mat_park.roughness = lerpf(0.92, 0.22, rain_wet)
		mat_park.metallic = lerpf(0.0, 0.24, rain_wet)


func _build_curbs() -> void:
	var cx_xf: Array[Transform3D] = []
	var cz_xf: Array[Transform3D] = []
	for i in GRID:
		for j in GRID:
			var cx := block_at(j)
			var cz := block_at(i)
			for s in [-1.0, 1.0]:
				cx_xf.append(Transform3D(Basis(), Vector3(cx, 0.08, cz + s * 35.12)))
				cz_xf.append(Transform3D(Basis(), Vector3(cx + s * 35.12, 0.08, cz)))
	var mat := _simple_material(Color(0.62, 0.63, 0.64), 0.9)
	var box_x := BoxMesh.new()
	box_x.size = Vector3(70.0, 0.16, 0.26)
	var box_z := BoxMesh.new()
	box_z.size = Vector3(0.26, 0.16, 70.0)
	_build_multimesh(box_x, cx_xf, mat)
	_build_multimesh(box_z, cz_xf, mat)

# ---------------------------------------------------------------- 路面标线
func _build_markings() -> void:
	var mat := _simple_material(Color(0.92, 0.93, 0.94), 0.75)

	var dash_mesh := PlaneMesh.new()
	dash_mesh.size = Vector2(0.28, 2.6)
	var dashes: Array[Transform3D] = []
	for i in 5:
		var rc := road_at(i)
		for j in 4:
			var a := road_at(j) + 9.5
			var b := road_at(j + 1) - 9.5
			var z := a
			while z <= b:
				dashes.append(Transform3D(Basis(), Vector3(rc, 0.02, z)))
				dashes.append(Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(z, 0.02, rc)))
				z += 7.0
	_build_multimesh(dash_mesh, dashes, mat, false)

	var zebra_mesh := PlaneMesh.new()
	zebra_mesh.size = Vector2(0.5, 2.6)
	var zebras: Array[Transform3D] = []
	for i in 5:
		for j in 5:
			var rx := road_at(i)
			var rz := road_at(j)
			for k in 8:
				var o := -3.5 + k * 1.0
				zebras.append(Transform3D(Basis(), Vector3(rx + o, 0.03, rz + 6.7)))
				zebras.append(Transform3D(Basis(), Vector3(rx + o, 0.03, rz - 6.7)))
				zebras.append(Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(rx + 6.7, 0.03, rz + o)))
				zebras.append(Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(rx - 6.7, 0.03, rz + o)))
	_build_multimesh(zebra_mesh, zebras, mat, false)

# ---------------------------------------------------------------- 路面贴花
## 生成一块不规则多边形补丁（三角扇）。不用贴图与 alpha 混合——
## 半透明平面在这套场景里实测渲染不出来，实心多边形更可靠且参与正常深度测试。
func _make_blob_mesh(radius: float, segs: int, pr: RandomNumberGenerator) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pts: Array[Vector2] = []
	for i in segs:
		var ang := TAU * float(i) / float(segs)
		var r := radius * pr.randf_range(0.62, 1.0)
		pts.append(Vector2(cos(ang) * r, sin(ang) * r))
	for i in segs:
		var a := pts[i]
		var b := pts[(i + 1) % segs]
		st.set_normal(Vector3.UP)
		st.add_vertex(Vector3.ZERO)
		st.set_normal(Vector3.UP)
		st.add_vertex(Vector3(a.x, 0.0, a.y))
		st.set_normal(Vector3.UP)
		st.add_vertex(Vector3(b.x, 0.0, b.y))
	return st.commit()


## 沿 5 纵 5 横的道路铺修补痕迹与油渍。用独立随机数，不干扰城市布局。
func _build_road_decals() -> void:
	var m_patch := _simple_material(Color(0.148, 0.148, 0.156), 0.96)
	var m_stain := _simple_material(Color(0.108, 0.110, 0.116), 0.92)
	var dr := RandomNumberGenerator.new()
	dr.seed = 90417
	var made := 0
	for i in 5:
		var rc := road_at(i)
		for j in 4:
			var a := road_at(j) + 10.0
			var b := road_at(j + 1) - 10.0
			for k in 2:
				var p: Vector3
				if k == 0:
					p = Vector3(rc + dr.randf_range(-6.0, 6.0), 0.025, dr.randf_range(a, b))
				else:
					p = Vector3(dr.randf_range(a, b), 0.025, rc + dr.randf_range(-6.0, 6.0))
				var mi := MeshInstance3D.new()
				mi.name = "RoadDecal%d" % made
				mi.mesh = _make_blob_mesh(dr.randf_range(1.4, 3.2), dr.randi_range(14, 20), dr)
				mi.material_override = m_patch if dr.randf() < 0.45 else m_stain
				mi.position = p
				mi.rotation.y = dr.randf() * TAU
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				add_child(mi)
				made += 1
	print("ROAD_DECALS=", made)

# ---------------------------------------------------------------- 屋顶 / 墙面 / 地面细节
## 屋顶空调外机、水箱、天线，贴墙竖管与窗下空调。
## 全部走 MultiMesh，五类合计 5 个 draw call。用独立随机数，不干扰城市布局。
func _build_rooftop_props() -> void:
	if roof_info.is_empty():
		return
	var pr := RandomNumberGenerator.new()
	pr.seed = 515023
	var ac: Array[Transform3D] = []
	var tanks: Array[Transform3D] = []
	var masts: Array[Transform3D] = []
	var pipes: Array[Transform3D] = []
	var wall_ac: Array[Transform3D] = []
	var parapets: Array[Transform3D] = []
	var stairs: Array[Transform3D] = []

	for r in roof_info:
		var x: float = r["x"]
		var z: float = r["z"]
		var w: float = r["w"]
		var d: float = r["d"]
		var top: float = r["top"]

		# 屋顶空调外机：成组，朝向略错开
		for i in pr.randi_range(2, 4):
			ac.append(Transform3D(
				Basis(Vector3.UP, pr.randf_range(-0.35, 0.35)),
				Vector3(x + pr.randf_range(-w * 0.32, w * 0.32), top + 0.36,
					z + pr.randf_range(-d * 0.32, d * 0.32))))

		# 水箱
		if pr.randf() < 0.34:
			tanks.append(Transform3D(Basis(),
				Vector3(x + pr.randf_range(-w * 0.28, w * 0.28), top + 1.15,
					z + pr.randf_range(-d * 0.28, d * 0.28))))

		# 天线
		if pr.randf() < 0.26:
			masts.append(Transform3D(Basis(),
				Vector3(x + w * 0.32, top + 2.3, z - d * 0.32)))

		# 贴墙竖管：对角两根，从地面通到檐口
		var ph := maxf(1.5, top - 0.3)
		for k in 2:
			var px := x + (w * 0.5 + 0.14) * (1.0 if k == 0 else -1.0)
			var pz := z + (d * 0.5 + 0.14) * (1.0 if pr.randf() < 0.5 else -1.0)
			pipes.append(Transform3D(Basis().scaled(Vector3(1.0, ph, 1.0)),
				Vector3(px, ph * 0.5 + 0.14, pz)))

		# 女儿墙：屋顶边缘一圈矮墙，真实建筑几乎都有
		var th := 0.5
		var tk := 0.24
		parapets.append(Transform3D(Basis().scaled(Vector3(w, th, tk)),
			Vector3(x, top + th * 0.5, z - d * 0.5 + tk * 0.5)))
		parapets.append(Transform3D(Basis().scaled(Vector3(w, th, tk)),
			Vector3(x, top + th * 0.5, z + d * 0.5 - tk * 0.5)))
		parapets.append(Transform3D(Basis().scaled(Vector3(tk, th, d - tk * 2.0)),
			Vector3(x - w * 0.5 + tk * 0.5, top + th * 0.5, z)))
		parapets.append(Transform3D(Basis().scaled(Vector3(tk, th, d - tk * 2.0)),
			Vector3(x + w * 0.5 - tk * 0.5, top + th * 0.5, z)))

		# 屋顶楼梯间
		if pr.randf() < 0.55:
			var sw := pr.randf_range(1.9, 2.7)
			stairs.append(Transform3D(
				Basis().scaled(Vector3(sw, 2.6, sw * pr.randf_range(0.8, 1.2))),
				Vector3(x + pr.randf_range(-w * 0.26, w * 0.26), top + 1.3,
					z + pr.randf_range(-d * 0.26, d * 0.26))))

		# 窗下空调：四面都放，保证任意视角都能看到
		for face in 4:
			for i in pr.randi_range(1, 2):
				var fy := pr.randf_range(3.2, maxf(3.8, top - 2.2))
				var lat := pr.randf_range(-0.34, 0.34)
				var pos := Vector3.ZERO
				var ry := 0.0
				match face:
					0:
						pos = Vector3(x + w * 0.5 + 0.22, fy, z + lat * d)
						ry = 0.0
					1:
						pos = Vector3(x - w * 0.5 - 0.22, fy, z + lat * d)
						ry = PI
					2:
						pos = Vector3(x + lat * w, fy, z + d * 0.5 + 0.22)
						ry = PI * 0.5
					_:
						pos = Vector3(x + lat * w, fy, z - d * 0.5 - 0.22)
						ry = -PI * 0.5
				wall_ac.append(Transform3D(Basis(Vector3.UP, ry), pos))

	var ac_mesh := BoxMesh.new()
	ac_mesh.size = Vector3(0.92, 0.68, 0.46)
	_build_multimesh(ac_mesh, ac, _simple_material(Color(0.63, 0.65, 0.67), 0.72))

	var wall_mesh := BoxMesh.new()
	wall_mesh.size = Vector3(0.74, 0.52, 0.34)
	_build_multimesh(wall_mesh, wall_ac, _simple_material(Color(0.70, 0.71, 0.72), 0.68))

	var tank_mesh := CylinderMesh.new()
	tank_mesh.top_radius = 1.05
	tank_mesh.bottom_radius = 1.05
	tank_mesh.height = 1.9
	tank_mesh.radial_segments = 10
	_build_multimesh(tank_mesh, tanks, _simple_material(Color(0.76, 0.74, 0.69), 0.85))

	var mast_mesh := CylinderMesh.new()
	mast_mesh.top_radius = 0.04
	mast_mesh.bottom_radius = 0.07
	mast_mesh.height = 4.6
	mast_mesh.radial_segments = 5
	_build_multimesh(mast_mesh, masts, _simple_material(Color(0.32, 0.33, 0.35), 0.6, 0.4), false)

	var pipe_mesh := CylinderMesh.new()
	pipe_mesh.top_radius = 0.085
	pipe_mesh.bottom_radius = 0.085
	pipe_mesh.height = 1.0
	pipe_mesh.radial_segments = 6
	_build_multimesh(pipe_mesh, pipes, _simple_material(Color(0.40, 0.42, 0.44), 0.55, 0.35), false)

	var par_mesh := BoxMesh.new()
	par_mesh.size = Vector3.ONE
	_build_multimesh(par_mesh, parapets, _simple_material(Color(0.54, 0.56, 0.58), 0.95), false)

	var stair_mesh := BoxMesh.new()
	stair_mesh.size = Vector3.ONE
	_build_multimesh(stair_mesh, stairs, _simple_material(Color(0.60, 0.62, 0.63), 0.9))

	print("ROOF_PROPS ac=", ac.size(), " tank=", tanks.size(), " mast=", masts.size(),
		" pipe=", pipes.size(), " wallac=", wall_ac.size(),
		" parapet=", parapets.size(), " stair=", stairs.size())


## 路面井盖 + 沿路缘的排水沟长条
func _build_ground_details() -> void:
	var pr := RandomNumberGenerator.new()
	pr.seed = 771102
	var covers: Array[Transform3D] = []
	var grates: Array[Transform3D] = []
	for i in 5:
		var rc := road_at(i)
		for j in 4:
			var a := road_at(j) + 11.0
			var b := road_at(j + 1) - 11.0
			var mid := (a + b) * 0.5
			var ln := b - a
			# 井盖：纵向路与横向路各一个（留在可见路面内，人行道从 5m 处开始）
			covers.append(Transform3D(Basis(),
				Vector3(rc + pr.randf_range(1.6, 4.2), 0.035, pr.randf_range(a, b))))
			covers.append(Transform3D(Basis(),
				Vector3(pr.randf_range(a, b), 0.035, rc + pr.randf_range(1.6, 4.2))))
			# 排水沟：贴着路缘内侧拉两条长条（BoxMesh 缩放，仍是 1 个实例）
			grates.append(Transform3D(Basis().scaled(Vector3(0.42, 0.06, ln)),
				Vector3(rc - 4.75, 0.03, mid)))
			grates.append(Transform3D(Basis().scaled(Vector3(0.42, 0.06, ln)),
				Vector3(rc + 4.75, 0.03, mid)))
			grates.append(Transform3D(Basis().scaled(Vector3(ln, 0.06, 0.42)),
				Vector3(mid, 0.03, rc - 4.75)))
			grates.append(Transform3D(Basis().scaled(Vector3(ln, 0.06, 0.42)),
				Vector3(mid, 0.03, rc + 4.75)))

	var cover_mesh := CylinderMesh.new()
	cover_mesh.top_radius = 0.40
	cover_mesh.bottom_radius = 0.40
	cover_mesh.height = 0.07
	cover_mesh.radial_segments = 12
	_build_multimesh(cover_mesh, covers, _simple_material(Color(0.125, 0.125, 0.135), 0.7, 0.3), false)

	var grate_mesh := BoxMesh.new()
	grate_mesh.size = Vector3(1.0, 1.0, 1.0)
	_build_multimesh(grate_mesh, grates, _simple_material(Color(0.085, 0.085, 0.095), 0.85), false)

	print("GROUND_DETAILS covers=", covers.size(), " grates=", grates.size())

# ---------------------------------------------------------------- 外城 / 远景
## 外城：护城河外围的三圈街区，由独立模块生成，建筑走 MultiMesh 合批
## 城北国际机场：跑道 + 4 架可驾驶飞机（3 战斗机 + 1 客机）
func _spawn_airport() -> void:
	airport = load("res://scripts/Airport.gd").new()
	airport.name = "Airport"
	add_child(airport)
	airport.setup(self)

func _build_outer_city() -> void:
	var oc: Node3D = load("res://scripts/OuterCity.gd").new()
	oc.name = "OuterCity"
	add_child(oc)
	oc.setup(self)

# ---------------------------------------------------------------- 小地图数据
## 内城建筑来自 _roof() 收集的屋顶信息；外城合批建筑由 OuterCity 提供。
## 只读数据，不参与碰撞/渲染，左上角小地图每次重绘时按可见范围裁剪。
func map_buildings() -> Array:
	var out: Array = []
	for r in roof_info:
		out.append({
			"x": float(r.get("x", 0.0)), "z": float(r.get("z", 0.0)),
			"w": float(r.get("w", 8.0)), "d": float(r.get("d", 8.0)),
			"h": float(r.get("top", 10.0)),
		})
	var oc := get_node_or_null("OuterCity")
	if oc != null and oc.has_method("map_buildings"):
		var extra: Array = oc.map_buildings()
		out.append_array(extra)
	return out

func map_zones() -> Array:
	var out: Array = [
		{"x": -40.0, "z": -40.0, "w": 64.0, "d": 64.0, "kind": "park"},
		{"x": 40.0, "z": 40.0, "w": 64.0, "d": 64.0, "kind": "lot"},
	]
	var oc := get_node_or_null("OuterCity")
	if oc != null and oc.has_method("map_zones"):
		var extra: Array = oc.map_zones()
		out.append_array(extra)
	return out

func map_landmarks() -> Array:
	var out: Array = []
	if shop != null and is_instance_valid(shop):
		out.append({"x": shop.global_position.x, "z": shop.global_position.z,
			"w": 18.0, "d": 13.0, "kind": "gun", "label": "枪店"})
	if bank != null and is_instance_valid(bank):
		out.append({"x": bank.global_position.x, "z": bank.global_position.z,
			"w": 36.0, "d": 28.0, "kind": "bank", "label": "银行"})
	if station != null and is_instance_valid(station):
		out.append({"x": station.global_position.x, "z": station.global_position.z,
			"w": 30.0, "d": 20.0, "kind": "police", "label": "警局"})
	out.append({"x": HOSPITAL_X, "z": HOSPITAL_SIGN_Z,
		"w": 9.0, "d": 6.0, "kind": "hospital", "label": "医院"})
	# 滨河绿地（M08 突围区）：常驻显示区域名，避免六星围剿时找不到方向
	var green := Vector3(40.0, 0.0, 160.0)
	if story_boot != null and is_instance_valid(story_boot):
		var sw = story_boot.get("world")
		if sw != null and is_instance_valid(sw):
			var rg = sw.get("reg")
			if rg != null and rg.has("siege_escape_zone"):
				green = rg.pos("siege_escape_zone")
	out.append({"x": green.x, "z": green.z, "w": 64.0, "d": 32.0,
		"kind": "park", "label": "滨河绿地"})
	return out

func _build_skyline() -> void:
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	var xforms: Array[Transform3D] = []
	var sizes: Array[Vector3] = []
	# 外城之外再围一圈连续的低层城市边缘，避免远景变成散落的方块
	for i in 300:
		var a := TAU * float(i) / 300.0 + rng.randf_range(-0.006, 0.006)
		var r := rng.randf_range(730.0, 868.0)
		var px := cos(a) * r
		var pz := sin(a) * r
		# 避开城北国际机场空域（跑道/航站楼/进近通道），别把楼盖进机场
		if pz < -660.0 and absf(px) < 1000.0:
			continue
		var h := rng.randf_range(18.0, 62.0)
		var w := rng.randf_range(20.0, 38.0)
		xforms.append(Transform3D(Basis().scaled(Vector3(w, h, w)), Vector3(px, h * 0.5, pz)))
		sizes.append(Vector3(w, h, w))
	_build_multimesh(box, xforms, _simple_material(Color(0.40, 0.45, 0.52), 0.95), false)
	# 远景楼补碰撞体：否则飞行模式可以一路穿过这些楼（玩家坐标能到 ±1400）
	for i in xforms.size():
		_add_collider(sizes[i], xforms[i].origin)

func _build_traffic() -> void:
	# 路网交通：节点图 + A* 规划 + 沿路行驶，见 scripts/CityTraffic.gd
	city_traffic = load("res://scripts/CityTraffic.gd").new()
	city_traffic.name = "CityTraffic"
	add_child(city_traffic)
	# VIS_TRAFFIC=NN 可临时指定车流数量（性能对照用，默认 72）
	var tcount := 72
	var t_env := OS.get_environment("VIS_TRAFFIC")
	if not t_env.is_empty():
		tcount = clampi(int(t_env), 0, 160)
	city_traffic.setup(self, tcount)

# ---------------------------------------------------------------- 公交线路
## 内环公交：沿中央四个街区的内环路绕圈，全线两座站台（西侧 / 北侧各一座）
## 外城环线：沿护城河外 320m 环路绕圈，四座站台
## 公交车开得慢（巡航 6.2m/s，玩家驾驶极速 16），进站减速、停稳 3.5 秒再起步
func _build_bus_line() -> void:
	bus_route = [
		Vector3(-80.0, 0.0, -80.0),   # 西南角
		Vector3(80.0, 0.0, -80.0),    # 东南角
		Vector3(80.0, 0.0, 80.0),     # 东北角
		Vector3(-80.0, 0.0, 80.0),    # 西北角
	]
	bus_stops = [Vector3(-80.0, 0.0, -30.0), Vector3(30.0, 0.0, 80.0)]
	_spawn_bus(bus_route, bus_stops, Vector3(-80.0, 0.0, 34.0), 0)
	_spawn_bus(bus_route, bus_stops, Vector3(80.0, 0.0, 18.0), 1)

	# 外城环线（320m 环路），四个站台分布在东 / 西两侧
	var oroute := [
		Vector3(320.0, 0.0, -320.0),
		Vector3(320.0, 0.0, 320.0),
		Vector3(-320.0, 0.0, 320.0),
		Vector3(-320.0, 0.0, -320.0),
	]
	var ostops := [
		Vector3(320.0, 0.0, -120.0), Vector3(320.0, 0.0, 120.0),
		Vector3(-320.0, 0.0, -120.0), Vector3(-320.0, 0.0, 120.0),
	]
	_spawn_bus(oroute, ostops, Vector3(320.0, 0.0, -250.0), 1)
	_spawn_bus(oroute, ostops, Vector3(-320.0, 0.0, 250.0), 3)

func _spawn_bus(route: Array, stops: Array, pos: Vector3, start_i: int) -> void:
	var car := _make_car(Color(0.90, 0.92, 0.94), "bus", buses.size())
	car.position = pos
	var tgt: Vector3 = route[start_i % route.size()]
	var d: Vector3 = tgt - car.position
	car.rotation.y = atan2(d.x, d.z)
	add_child(car)
	var entry := {
		"node": car, "i": start_i, "cur": 0.0, "speed": 6.2,
		"dwell": 0.0, "done": {}, "bus": true,
		"route": route, "stops": stops,
	}
	buses.append(entry)
	var vv := _vehicle_of(car)
	if vv != null:
		vv.traffic = entry
	register_parked_car(car, Color(0.90, 0.92, 0.94), false, entry)

## 公交每帧：沿环线行驶 → 前方有站台就减速 → 停稳开门 → 计时后起步
func _update_buses(delta: float) -> void:
	if buses.is_empty():
		return
	var pcar := _driving_car()
	for b in buses:
		var raw = b["node"]
		if raw == null or not is_instance_valid(raw):
			continue
		var node: Node3D = raw
		if bool(b.get("dead", false)):
			continue
		# 停站中：原地等 3.5 秒
		if float(b.get("dwell", 0.0)) > 0.0:
			b["dwell"] = float(b["dwell"]) - delta
			b["cur"] = 0.0
			continue
		var i: int = int(b["i"])
		var route: Array = b.get("route", bus_route)
		var stops: Array = b.get("stops", bus_stops)
		var target: Vector3 = route[i % route.size()]
		var to := target - node.position
		to.y = 0.0
		if to.length() < 3.2:
			b["i"] = (i + 1) % route.size()
			if int(b["i"]) == 0:
				b["done"] = {}   # 跑完一圈，站台重新算
			continue
		var dirn := to.normalized()
		var right := Vector3(dirn.z, 0.0, -dirn.x)
		var want: float = float(b["speed"])
		var done: Dictionary = b["done"]

		# 站台：进入 18m 开始减速，停在站牌前 4m
		for si in stops.size():
			if done.has(si):
				continue
			var rel: Vector3 = stops[si] - node.position
			rel.y = 0.0
			var d := rel.length()
			if d < 18.0 and rel.normalized().dot(dirn) > 0.35:
				want = minf(want, maxf(0.0, (d - 2.6) * 0.90))
				if d < 3.0:
					b["dwell"] = 3.5
					done[si] = true
					want = 0.0

		# 前方有车 / 玩家把车停在路上 → 跟车减速，不硬顶
		var gap := 16.0
		for v in vehicles:
			var vn: Node3D = v.node
			if vn == null or vn == node or not is_instance_valid(vn):
				continue
			var rel2 := vn.global_position - node.position
			rel2.y = 0.0
			var along := rel2.dot(dirn)
			if along < 2.0 or along > 16.0:
				continue
			if absf(rel2.dot(right)) > 3.4:
				continue
			gap = minf(gap, along - 3.2)
		if pcar != null and is_instance_valid(pcar):
			var rel3: Vector3 = pcar.global_position - node.position
			rel3.y = 0.0
			var along3 := rel3.dot(dirn)
			if along3 > 1.5 and along3 < 13.0 and absf(rel3.dot(right)) < 3.6:
				gap = minf(gap, along3 - 2.6)
		want = minf(want, clampf(gap * 1.2, 0.0, float(b["speed"])))

		var cur: float = float(b.get("cur", 0.0))
		cur = move_toward(cur, want, 3.2 * delta)
		b["cur"] = cur
		node.position += dirn * cur * delta
		# 长车身转弯慢一点，不会在路口瞬间扭 90°
		node.rotation.y = lerp_angle(node.rotation.y, atan2(dirn.x, dirn.z),
			minf(1.0, 3.2 * delta))


func _process(delta: float) -> void:
	fx_budget = 44
	# 海岛终局（M13）时城市在 1km 外、完全不可见：车流/行人/街具的 AI 全部停摆，
	# 否则决战帧率会被一整套"看不见的 AI"拖住（计划 §11.3 要求两场景不同时跑满 AI）。
	# 阈值取 880（岛岸线在 904 附近）：800~880 这段城市天际线还看得见，车流保持运行，
	# 免得玩家在近岸抬头发现远处的车全冻住了。
	var far_from_city := player_node != null and is_instance_valid(player_node) \
		and (player_node as Node3D).global_position.z > 880.0
	if not far_from_city:
		_update_pedestrians(delta)
		_update_props(delta)
		_update_buses(delta)
		_update_knocked_cars(delta)
		if city_traffic != null:
			city_traffic.update(delta)
	# 这几项是玩家身边的，海岛上也要跑
	_update_projectiles(delta)
	_update_loot(delta)
	_update_fx(delta)
	# 雨幕跟随相机，否则走出粒子范围就没雨了
	if rain_fx != null and rain_fx.visible:
		var vc := get_viewport().get_camera_3d()
		if vc != null:
			rain_fx.global_position = vc.global_position + Vector3(0.0, 15.0, 0.0)
	# 夜间点光就近重排：跟着相机走，帧率开销与灯数无关
	if lamp_night:
		_lamp_light_t -= delta
		if _lamp_light_t <= 0.0:
			_lamp_light_t = LAMP_LIGHT_REFRESH
			_refresh_lamp_lights()

func _driving_car() -> Node:
	for c in drivable_cars:
		# 被炸毁的车会留在数组里成为悬空引用（复位时才会清），
		# 直接摸 .driving 会每帧报 "previously freed"
		if c == null or not is_instance_valid(c):
			continue
		if bool(c.driving):
			return c
	return null

# ---------------------------------------------------------------- 可驾驶车辆
## 出生点附近停放的可驾驶样车：轿车 / 跑车 / 吉普 / 公交各一台，方便直接试车
## 摆放前先清掉落在车位上的随机路边停车，避免两台车叠在一起
func _spawn_drivable_cars() -> void:
	var specs := [
		{"pos": Vector3(-83.2, 0.0, -91.5), "yaw": 0.0, "kind": "sedan", "brand": 0},
		{"pos": Vector3(76.8, 0.0, -62.0), "yaw": PI, "kind": "sedan", "brand": 1},
		{"pos": Vector3(-76.8, 0.0, -99.0), "yaw": 0.0, "kind": "sports", "brand": 0},
		{"pos": Vector3(-83.6, 0.0, -106.5), "yaw": PI, "kind": "jeep", "brand": 0},
		{"pos": Vector3(-80.0, 0.0, -118.0), "yaw": 0.0, "kind": "bus", "brand": 0},
		# VIS-C：警车入列（可驾驶，按 H 开警笛 → 全城车辆避让）
		{"pos": Vector3(-83.2, 0.0, -142.0), "yaw": 0.0, "kind": "police", "brand": 0},
	]
	fleet_spawns.clear()
	for s in specs:
		var rec: Dictionary = (s as Dictionary).duplicate()
		rec["node"] = _spawn_fleet_car(rec)
		fleet_spawns.append(rec)

## 按档案造一台出生点样车（开局与死亡复位共用，保证两次摆放完全一致）
func _spawn_fleet_car(rec: Dictionary) -> Node:
	var kind: String = rec["kind"]
	var pos: Vector3 = rec["pos"]
	_clear_parked_near(pos, 7.0)
	var car := CharacterBody3D.new()
	car.set_script(load("res://scripts/Car.gd"))
	car.set("veh_kind", kind)
	car.set("veh_brand", int(rec["brand"]))
	car.position = pos
	car.rotation.y = rec["yaw"]
	add_child(car)
	drivable_cars.append(car)
	_register_vehicle(car, car, float(VehicleKit.spec(kind)["hp"]))
	return car

# ---------------------------------------------------------------- 载具复位
## 玩家倒下后把全城载具归位：出生点样车 / 机场飞机 / 停机坪直升机 / 码头游艇全部按
## 出生档案重建，顺走的车打爆后留下的焦黑残骸一并清场（警用载具由 police_clear 单独撤离）
func reset_vehicles() -> void:
	_reset_fleet_cars()
	if airport != null and is_instance_valid(airport) and airport.has_method("reset_aircraft"):
		airport.reset_aircraft()
	if station != null and is_instance_valid(station) and station.has_method("reset_heli"):
		station.reset_heli()
	var river := get_node_or_null("River")
	if river != null and river.has_method("reset_yacht"):
		river.reset_yacht()
	_clear_loose_wrecks()
	_sweep_freed_vehicles()

## 释放载具前先收掉它挂在父节点上的相机
## （Car / Jet / PlayerHeli / Yacht 的相机都是 add_child 到父节点，不随车一起释放，
##   反复复位会越攒越多，所以重建前统一清掉）
func free_vehicle_camera(v: Node) -> void:
	if v == null or not is_instance_valid(v):
		return
	var c = v.get("cam")
	if c != null and is_instance_valid(c):
		c.queue_free()

## 按档案重建出生点样车：被打爆 / 撞飞 / 开走的样车都会回到原位，血量与外观全新
func _reset_fleet_cars() -> void:
	for rec in fleet_spawns:
		# 档案里的 node 可能是已释放实例（车被打爆清场过），
		# 直接 var old: Node = rec.get("node") 会抛 previously freed instance
		var old_ref: Variant = rec.get("node")
		var old: Node = null
		if old_ref != null and is_instance_valid(old_ref):
			old = old_ref
		if old != null:
			if player_node != null and player_node.get("current_car") == old:
				continue    # 玩家还坐在车上（正常死亡流程不会出现，保险起见不动它）
			deregister_vehicle(old)
			free_vehicle_camera(old)
			# 先停掉旧车的物理与渲染再排队释放：新旧同帧同位置，避免互相顶一下
			old.set_physics_process(false)
			if old is Node3D:
				(old as Node3D).visible = false
			old.queue_free()
		rec["node"] = _spawn_fleet_car(rec)

## 清掉玩家顺走 / 打爆后留在街上的可驾驶车残骸
## （样车与机场飞机已经按档案重建，这里只剩"偷来的车"的焦壳）
func _clear_loose_wrecks() -> void:
	var dead: Array = []
	for c in drivable_cars:
		if c == null or not is_instance_valid(c):
			continue
		if bool(c.get_meta("veh_wreck", false)):
			dead.append(c)
	for c in dead:
		deregister_vehicle(c)
		free_vehicle_camera(c)
		c.queue_free()

## 清掉已释放载具留下的空引用（坠机 / 沉船时 deregister 漏掉的），防止复位后再摸到悬空节点
func _sweep_freed_vehicles() -> void:
	for i in range(drivable_cars.size() - 1, -1, -1):
		var c = drivable_cars[i]
		if c == null or not is_instance_valid(c):
			drivable_cars.remove_at(i)
	for i in range(vehicles.size() - 1, -1, -1):
		var v = vehicles[i]
		if v == null or v.node == null or not is_instance_valid(v.node):
			vehicles.remove_at(i)

## 清掉某点附近的路边停车（给玩家样车腾位置，避免和随机停车重叠）
func _clear_parked_near(pos: Vector3, radius: float) -> void:
	for i in range(parked_cars.size() - 1, -1, -1):
		var pc: Dictionary = parked_cars[i]
		var n: Node3D = pc["node"]
		if n == null or not is_instance_valid(n):
			parked_cars.remove_at(i)
			continue
		if n.global_position.distance_to(pos) > radius:
			continue
		var entry: Dictionary = pc.get("traffic", {})
		if not entry.is_empty():
			traffic.erase(entry)
		for v in vehicles.duplicate():
			if v.node == n:
				vehicles.erase(v)
				break
		parked_cars.remove_at(i)
		n.free()

# ---------------------------------------------------------------- 玩家
func _spawn_player() -> void:
	var p := CharacterBody3D.new()
	p.name = "Player"
	p.set_script(load("res://scripts/Player.gd"))
	add_child(p)
	player_node = p
	# 人形敌人（警察 / 剧情卫兵）在专用层 4（值 8）上：车不撞他们（车 mask 只有 1|2），
	# 但玩家步行仍然会被他们挡住，所以这里把这一层补进玩家掩码。
	p.set_collision_mask_value(4, true)
	p.position = Vector3(-80.0, 1.2, -95.0)
	p.rotation_degrees.y = -84.0
	if shop != null:
		shop.bind_player(p)
	if bank != null:
		bank.bind_player(p)


# ---------------------------------------------------------------- 行人 / 街景 / 云
func _ped_point(cx: float, cz: float, r: float, s: float) -> Dictionary:
	var side := 2.0 * r
	var peri := 8.0 * r
	var t := fposmod(s, peri)
	var k := int(t / side)
	var u := t - float(k) * side
	if k == 0:
		return {"x": cx - r + u, "z": cz - r, "hd": PI * 0.5}
	elif k == 1:
		return {"x": cx + r, "z": cz - r + u, "hd": 0.0}
	elif k == 2:
		return {"x": cx + r - u, "z": cz + r, "hd": -PI * 0.5}
	return {"x": cx - r, "z": cz + r - u, "hd": PI}

func _build_pedestrians() -> void:
	# 内城 16 个街区各 2 人；外城每 5 个街区放 1 人，避免一次性堆太多角色
	var blocks: Array = []
	for b in GRID * GRID:
		blocks.append({"cx": block_at(b % GRID), "cz": block_at(int(b / GRID)),
			"bi": b % GRID, "bj": int(b / GRID), "n": 2, "cross": true})
	var oi := 0
	for c in outer_block_centers():
		oi += 1
		if oi % 4 != 0:
			continue
		blocks.append({"cx": c.x, "cz": c.y, "bi": -1, "bj": -1, "n": 1, "cross": false})

	for spec in blocks:
		var cx: float = float(spec["cx"])
		var cz: float = float(spec["cz"])
		for k in int(spec["n"]):
			if rng.randf() < 0.22:
				continue
			_spawn_ped(cx, cz, spec, rng)


	# ---- 追加人流（VIS-C 商业街 + 人流加密；独立固定种子，不消耗共享 rng，
	# 城市布局与指纹零影响）----
	# PED_WAVE2=0 可关闭追加人流（性能对照用）
	var wave2 := OS.get_environment("PED_WAVE2") != "0"
	var er := RandomNumberGenerator.new()
	er.seed = 20261113
	if wave2:
		# 商业街：中央十字路口两侧的 4 个街区（选已有区域，不新增建筑）。
		# 密集的慢速逛街人流，与普通行人形成密度对比
		for bi in [1, 2]:
			for bj in [1, 2]:
				for k2 in 8:
					_spawn_ped(block_at(bj), block_at(bi),
						{"bi": bj, "bj": bi, "n": 1, "cross": false}, er, true)
		# 其余内城街区每块追加 1 人（50%）
		for b in GRID * GRID:
			if er.randf() < 0.5:
				_spawn_ped(block_at(b % GRID), block_at(int(b / GRID)),
					{"bi": b % GRID, "bj": int(b / GRID), "n": 1, "cross": false}, er)
	print("PED_WAVE2=%s pedestrians=%d" % [str(wave2), pedestrians.size()])

## 造一个行人（rng 由调用方提供：wave1 用共享 rng 保持布局指纹，
## wave2/商业街用独立固定种子，零消耗共享 rng）
func _spawn_ped(cx: float, cz: float, spec: Dictionary,
		r: RandomNumberGenerator, leisure := false) -> void:
	var p := Ped.new()
	var root := Node3D.new()
	root.scale = Vector3.ONE * r.randf_range(0.95, 1.07)

	var skin := _simple_material(PED_SKINS[r.randi() % PED_SKINS.size()], 0.75)
	var hair := _simple_material(PED_HAIRS[r.randi() % PED_HAIRS.size()], 0.85)
	# VIS-10：存下衬衫色再建材质——rng 抽取次数与旧版完全一致（每次 1 次 randi）
	var shirt_col: Color = PED_SHIRTS[r.randi() % PED_SHIRTS.size()]
	var shirt := _simple_material(shirt_col, 0.9)
	var collar := _simple_material(shirt_col.darkened(0.25), 0.9)
	var pant := _simple_material(PED_PANTS[r.randi() % PED_PANTS.size()], 0.9)
	var shoe := _simple_material(Color(0.09, 0.09, 0.1), 0.7)

	# 躯干：胸宽腰窄，轮廓更像人
	var torso := _add_box(root, Vector3(0, 1.30, 0), Vector3(0.36, 0.28, 0.22), shirt, false)
	_add_box(root, Vector3(0, 1.06, 0), Vector3(0.31, 0.26, 0.19), shirt, false)
	_add_box(root, Vector3(0, 0.92, 0), Vector3(0.29, 0.14, 0.19), pant, false)
	_add_box(root, Vector3(0, 1.47, 0), Vector3(0.09, 0.08, 0.09), skin, false)

	# 头 + 头发
	var head := MeshInstance3D.new()
	var hs := SphereMesh.new()
	hs.radius = 0.105
	hs.height = 0.21
	hs.radial_segments = 12
	hs.rings = 8
	head.mesh = hs
	head.position = Vector3(0, 1.58, 0)
	head.material_override = skin
	root.add_child(head)

	var hair_mesh := MeshInstance3D.new()
	var hm := SphereMesh.new()
	hm.radius = 0.112
	hm.height = 0.224
	hm.radial_segments = 12
	hm.rings = 8
	hair_mesh.mesh = hm
	hair_mesh.position = Vector3(0, 1.61, -0.006)
	hair_mesh.scale = Vector3(1.02, 0.66, 1.02)
	hair_mesh.material_override = hair
	root.add_child(hair_mesh)

	# VIS-10：面部双眼 + 衣领色块（低成本，近景可辨；无 rng）
	for ex in [-0.038, 0.038]:
		_add_box(root, Vector3(ex, 1.592, 0.094), Vector3(0.026, 0.018, 0.012),
			shoe, false)
	_add_box(root, Vector3(0, 1.452, 0), Vector3(0.245, 0.05, 0.175), collar, false)

	# 手臂：肩 → 肘
	var shoulder_l := Node3D.new()
	shoulder_l.position = Vector3(-0.23, 1.39, 0)
	root.add_child(shoulder_l)
	_add_box(shoulder_l, Vector3(0, -0.15, 0), Vector3(0.1, 0.3, 0.11), shirt, false)
	var elbow_l := Node3D.new()
	elbow_l.position = Vector3(0, -0.3, 0)
	shoulder_l.add_child(elbow_l)
	_add_box(elbow_l, Vector3(0, -0.14, 0), Vector3(0.09, 0.28, 0.1), skin, false)
	_add_box(elbow_l, Vector3(0, -0.3, 0), Vector3(0.08, 0.1, 0.09), skin, false)

	var shoulder_r := Node3D.new()
	shoulder_r.position = Vector3(0.23, 1.39, 0)
	root.add_child(shoulder_r)
	_add_box(shoulder_r, Vector3(0, -0.15, 0), Vector3(0.1, 0.3, 0.11), shirt, false)
	var elbow_r := Node3D.new()
	elbow_r.position = Vector3(0, -0.3, 0)
	shoulder_r.add_child(elbow_r)
	_add_box(elbow_r, Vector3(0, -0.14, 0), Vector3(0.09, 0.28, 0.1), skin, false)
	_add_box(elbow_r, Vector3(0, -0.3, 0), Vector3(0.08, 0.1, 0.09), skin, false)

	# 腿：髋 → 膝 → 鞋
	var hip_l := Node3D.new()
	hip_l.position = Vector3(-0.1, 0.9, 0)
	root.add_child(hip_l)
	_add_box(hip_l, Vector3(0, -0.22, 0), Vector3(0.15, 0.44, 0.17), pant, false)
	var knee_l := Node3D.new()
	knee_l.position = Vector3(0, -0.44, 0)
	hip_l.add_child(knee_l)
	_add_box(knee_l, Vector3(0, -0.21, 0), Vector3(0.13, 0.42, 0.15), pant, false)
	_add_box(knee_l, Vector3(0, -0.43, 0.04), Vector3(0.13, 0.07, 0.24), shoe, false)

	var hip_r := Node3D.new()
	hip_r.position = Vector3(0.1, 0.9, 0)
	root.add_child(hip_r)
	_add_box(hip_r, Vector3(0, -0.22, 0), Vector3(0.15, 0.44, 0.17), pant, false)
	var knee_r := Node3D.new()
	knee_r.position = Vector3(0, -0.44, 0)
	hip_r.add_child(knee_r)
	_add_box(knee_r, Vector3(0, -0.21, 0), Vector3(0.13, 0.42, 0.15), pant, false)
	_add_box(knee_r, Vector3(0, -0.43, 0.04), Vector3(0.13, 0.07, 0.24), shoe, false)

	# 部分人背双肩包
	if r.randf() < 0.28:
		_add_box(root, Vector3(0, 1.16, 0.17), Vector3(0.26, 0.34, 0.12),
			_simple_material(Color(0.19, 0.23, 0.29), 0.8), false)

	p.node = root
	p.torso = torso
	p.hip_l = hip_l
	p.hip_r = hip_r
	p.knee_l = knee_l
	p.knee_r = knee_r
	p.shoulder_l = shoulder_l
	p.shoulder_r = shoulder_r
	p.elbow_l = elbow_l
	p.elbow_r = elbow_r
	p.base_y = torso.position.y

	p.cx = cx
	p.cz = cz
	p.bi = int(spec["bi"])
	p.bj = int(spec["bj"])
	p.s = r.randf() * 252.0
	p.speed = r.randf_range(0.35, 0.70) if leisure else r.randf_range(0.9, 1.35)
	p.phase = r.randf() * TAU
	p.anim_t = r.randf() * TAU
	p.cross_cool = r.randf_range(2.0, 14.0) if not leisure else 1.0e9
	if not bool(spec["cross"]):
		# 外城行人只沿街区人行道走，不参与“跨街区过马路”的索引逻辑
		p.cross_cool = 1.0e9
	pedestrians.append(p)

	var q := _ped_point(cx, cz, 31.5, p.s)
	root.position = Vector3(float(q["x"]), 0.14, float(q["z"]))
	root.rotation.y = float(q["hd"])
	add_child(root)
	# 150m 外的行人只有一两个像素，直接裁掉
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var pmi := mi as MeshInstance3D
		if pmi != null:
			pmi.visibility_range_end = 70.0
			pmi.visibility_range_end_margin = 12.0
			# 人形只有二十来个小盒子，投影代价远大于收益：全部关阴影
			pmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _update_pedestrians(delta: float) -> void:
	var near_limb_sq := 78.0 * 78.0     # 与 visibility_range_end(70+12) 对齐
	# 40m 外的行人隔帧更新（位置+动画）：95 个行人的逐帧推进实测要 2.8ms，
	# 而 40m 外一个行人只有十几像素，25Hz 的步进看不出来。奇偶分组避免同帧集中跳过。
	var far_sq := 40.0 * 40.0
	_ped_parity = 1 - _ped_parity
	var pp := Vector3.ZERO
	var have_pp := player_node != null and is_instance_valid(player_node)
	if have_pp:
		pp = (player_node as Node3D).global_position
	for pi in pedestrians.size():
		var p: Ped = pedestrians[pi]
		if p.dead:
			_update_corpse(p, delta)
			continue

		var ddx := p.node.position.x - pp.x
		var ddz := p.node.position.z - pp.z
		var d2 := ddx * ddx + ddz * ddz
		if d2 > far_sq and (pi & 1) != _ped_parity:
			continue

		p.panic = maxf(0.0, p.panic - delta)

		if p.stun > 0.0:
			# 被车撞到：被撞飞 + 短暂眩晕（重力 20，落地按恢复系数 0.3 反弹）
			p.stun -= delta
			var in_pond := Vector2(p.node.position.x - POND_X, p.node.position.z - POND_Z).length() < POND_R
			if in_pond and p.node.position.y < POND_WATER_Y + 0.05:
				# 落水：水的阻力 + 浮力，扑腾着浮在水面
				if not p.wet:
					p.wet = true
					play_crash_at("splash", p.node.position, -12.0, rng.randf_range(0.9, 1.1))
				p.knock.y = minf(p.knock.y + 26.0 * delta, 1.2)
				p.knock.x *= 1.0 - minf(0.9, 3.0 * delta)
				p.knock.z *= 1.0 - minf(0.9, 3.0 * delta)
				if p.node.position.y < POND_WATER_Y - 0.55:
					p.node.position.y = POND_WATER_Y - 0.55
			else:
				p.knock.y -= 20.0 * delta
			p.node.position += p.knock * delta
			if p.node.position.y < 0.14 and not in_pond:
				p.node.position.y = 0.14
				if p.knock.y < -3.0:
					p.knock.y = -p.knock.y * 0.3
					p.knock.x *= 0.55
					p.knock.z *= 0.55
				else:
					p.knock = Vector3.ZERO
			p.node.rotation.z = clampf(p.knock.length() * 0.05, 0.0, 0.9)
			if p.stun <= 0.0:
				p.node.rotation.z = 0.0
				p.cross = 0
				p.cross_cool = 4.0
				_ped_snap_to_path(p)
				var q0 := _ped_point(p.cx, p.cz, 31.5, p.s)
				p.node.position = Vector3(float(q0["x"]), 0.14, float(q0["z"]))
			continue

		# 78m 外的行人只有一两像素：位置照常更新（保证射击/爆炸判定用的是真实坐标），
		# 但四肢的十几次旋转写入可以省掉——这是 95 个行人里最贵的一块。
		var anim := true
		if have_pp:
			var dx := p.node.position.x - pp.x
			var dz := p.node.position.z - pp.z
			anim = dx * dx + dz * dz < near_limb_sq
		_ped_walk(p, delta, anim)

## 中枪倒地 → 一段时间后尸体沉入地面，换个位置重新出现
func _update_corpse(p: Ped, delta: float) -> void:
	p.dead_t += delta
	var t := clampf(p.dead_t / 0.55, 0.0, 1.0)
	var e := 1.0 - pow(1.0 - t, 3.0)
	p.node.rotation.x = p.fall_x * e
	p.node.rotation.z = p.fall_z * e
	p.node.position.y = lerpf(0.14, p.rest_y, e)
	if p.dead_t > 22.0:
		p.node.position.y -= delta * 1.5
		if p.dead_t > 23.4:
			_respawn_ped(p)

func _respawn_ped(p: Ped) -> void:
	p.dead = false
	p.dead_t = 0.0
	p.hp = 100.0
	p.panic = 0.0
	p.stun = 0.0
	p.knock = Vector3.ZERO
	p.node.rotation = Vector3.ZERO
	p.cross = 0
	p.cross_cool = 5.0
	p.s = rng.randf() * 252.0
	var q := _ped_point(p.cx, p.cz, 31.5, p.s)
	p.node.position = Vector3(float(q["x"]), 0.14, float(q["z"]))
	p.node.rotation.y = float(q["hd"])

## 眩晕结束后，把行人吸回最近的人行道环线位置
func _ped_snap_to_path(p: Ped) -> void:
	var r := 31.5
	var lx: float = p.node.position.x - p.cx
	var lz: float = p.node.position.z - p.cz
	var d0 := absf(lz + r)
	var d1 := absf(lx - r)
	var d2 := absf(lz - r)
	var d3 := absf(lx + r)
	var best := 0
	var bd := d0
	if d1 < bd:
		best = 1
		bd = d1
	if d2 < bd:
		best = 2
		bd = d2
	if d3 < bd:
		best = 3
	match best:
		0:
			p.s = clampf(lx, -r, r) + r
		1:
			p.s = 2.0 * r + clampf(lz, -r, r) + r
		2:
			p.s = 4.0 * r + (r - clampf(lx, -r, r))
		_:
			p.s = 6.0 * r + (r - clampf(lz, -r, r))

## 车辆撞击玩家所见的所有警察单位：车头盒范围内的人按车速扣血并被掀翻。
## 各警力单位自己实现 car_hit_cops（与 scan_hit / hit_cop / blast 同一套接口）。
func car_hit_cops(car_pos: Vector3, forward: Vector3, speed: float,
		half_w := 1.5, nose := 2.2) -> bool:
	var hit := false
	for src in [police, station, story_enc, story_air]:
		if src == null or not is_instance_valid(src):
			continue
		if not src.has_method("car_hit_cops"):
			continue
		if bool(src.call("car_hit_cops", car_pos, forward, speed, half_w, nose)):
			hit = true
	return hit

## 车辆撞击行人：按动能 E=½mv² 结算伤害——速度越快撞得越远，足够快直接撞死
## 车撞行人。half_w / nose 由 Car 传入，按车型实际宽长判定
## （原来是"车心前方 0.6~4.4m、左右 ±1.5m"的固定盒子：公交车头在 5.5m，
##   站在车头前反而撞不到；而且完全没有高度判定，从桥下开过会把桥上的行人撞飞）
func car_hit_pedestrians(car_pos: Vector3, forward: Vector3, speed: float,
		half_w := 1.5, nose := 2.2) -> bool:
	var hit := false
	var right := Vector3(forward.z, 0.0, -forward.x)
	for p in pedestrians:
		if p.stun > 0.0 or p.dead:
			continue
		var to := p.node.global_position - car_pos
		to.y = 0.0
		var along := to.dot(forward)
		if along < -nose or along > nose + 2.4:
			continue
		if absf(to.dot(right)) > half_w + 0.35:
			continue
		if absf(p.node.global_position.y - car_pos.y) > 2.2:
			continue
		hit = true
		# 伤害曲线（GTA 式）：低速只把人推开、不掉血；
		# 4.5m/s（16km/h）以下完全不伤，约 15.7m/s（56km/h）以上才可能致死。
		# 原来 0.5·v²·1.35 在 10m/s 就扣 68 点，两次就死，太脆。
		var dmg := 0.0
		if speed > 4.5:
			dmg = maxf(0.0, 0.5 * speed * speed * 1.05 - 30.0)
		var gp: Vector3 = p.node.global_position
		p.panic = 16.0
		p.stun = maxf(1.15, 0.9 + speed * 0.05)
		# 动量传递也跟着速度走：慢速只是踉跄，高速才飞出去
		p.knock = forward * (speed * 0.55) + Vector3(0.0, 0.55 + speed * 0.20, 0.0)
		if dmg >= 55.0:
			blood_fx(gp + Vector3(0.0, 1.05, 0.0), forward)
		var killed: bool = shot_ped(p, dmg, forward, car_pos)
		if killed:
			_award_kill()
	return hit

## 玩家所致击杀（枪 / 车 / 爆炸）→ 现金奖励 100~1000 由 Player 展示
func _award_kill() -> void:
	if player_node != null and player_node.has_method("reward_kill"):
		player_node.reward_kill()

## 是否位于池塘水域：车/警车掉进水面以下时用于水阻与缓沉
## 是否在水里（池塘 + 环城河）：车会缓沉，人会自动游泳
func in_pond(pos: Vector3, margin := 0.0) -> bool:
	if pos.y <= POND_WATER_Y + 0.9:
		if Vector2(pos.x - POND_X, pos.z - POND_Z).length() < POND_WATER_R + margin:
			return true
	if pos.y <= RIVER_WATER_Y + 0.9:
		var m := maxf(absf(pos.x), absf(pos.z))
		if m > RIVER_INNER + 0.5 and m < RIVER_OUTER - 0.5:
			return true
	return false

## 水面高度（给游泳用）；不在水里返回 -999
func water_level_at(pos: Vector3) -> float:
	if Vector2(pos.x - POND_X, pos.z - POND_Z).length() < POND_WATER_R:
		return POND_WATER_Y
	var m := maxf(absf(pos.x), absf(pos.z))
	if m > RIVER_INNER + 1.6 and m < RIVER_OUTER - 1.6:
		return RIVER_WATER_Y
	return -999.0

## 这个 XZ 位置的地面是不是"水面"（护城河 / 池塘），**跟高度无关**。
## in_pond() 带高度条件（给游泳 / 落水 / 车泡水用），站在岸上（y≈0.2）的人
## 用它永远判不到水；而"人不许走进水里 / 守卫不能刷在水上"需要的是平面判定。
func over_water_xz(pos: Vector3) -> bool:
	var m := maxf(absf(pos.x), absf(pos.z))
	if m > RIVER_INNER + 0.4 and m < RIVER_OUTER - 0.4:
		return true
	if Vector2(pos.x - POND_X, pos.z - POND_Z).length() < POND_WATER_R:
		return true
	return false

## 游艇登记成可驾驶载具（按 F 就能上船）
func register_yacht(y: Node) -> void:
	if y == null:
		return
	if not drivable_cars.has(y):
		drivable_cars.append(y)

func _setup_river() -> void:
	var river: Node3D = load("res://scripts/River.gd").new()
	river.name = "River"
	add_child(river)
	river.setup(self)

## 被撞车辆的轮胎摩擦减速度（m/s²）：真实干沥青 μ≈1.0 → a≈9.8。
## 10 m/s 的撞击滑约 5 米 —— 这是物理该有的距离，不再人为压到 2.5 米。
const KNOCK_DECEL := 9.8
## 残速安全阀（m/s）：只防"顶着车一路狂推"的数值发散，
## 正常撞击的速度由动量守恒决定，不会碰到这个上限。
const KNOCK_SPEED_MAX := 60.0

## 停车车被撞：动量为唯一输入 —— 冲量给出初速度，之后按轮胎摩擦滑停
##   滑行距离 d = v²/(2a) 由物理决定，不再是"固定平移 9 米"
##   同一台车被反复顶：它的残速已经变大，闭合速度随之变小，冲量自然减小 → 不会越推越远
func shove_parked(collider: Object, dv: Vector3) -> bool:
	var v := _vehicle_of(collider)
	if v == null or v.node == null:
		return false
	if v.wreck:
		return false
	var v0 := Vector3(dv.x, 0.0, dv.z)
	if v0.length() < 0.35:
		return true
	# 车流车：位置每帧由 CityTraffic 铺在车道上 → 给它一个真实【速度】初值，
	# 由 CityTraffic 每帧积分位移 + 轮胎摩擦衰减（knock / knock_off）。
	if not v.traffic.is_empty():
		var c: Dictionary = v.traffic
		var prev: Vector3 = c.get("knock", Vector3.ZERO)
		c["knock"] = (prev + v0).limit_length(KNOCK_SPEED_MAX)
		# 被撞后司机失控：大撞击直接把巡航速度掐掉，让滑行距离由冲量决定
		if v0.length() > 4.0:
			c["cur"] = minf(float(c.get("cur", 0.0)), 1.2)
			c["slow_t"] = maxf(float(c.get("slow_t", 0.0)), 1.6)
		return true
	# 路边停放车：残速累积（限幅），由 _update_knocked_cars 逐帧滑行
	v.knock_vel = (v.knock_vel + v0).limit_length(KNOCK_SPEED_MAX)
	_knock_tilt(v, v0.length())
	return true

## 被撞车的滑行：每帧位移 v·dt，轮胎摩擦按定减速度吃掉速度，撞到墙/车就停
func _update_knocked_cars(delta: float) -> void:
	for v in vehicles:
		if v.knock_vel.length_squared() < 0.0001:
			v.knock_vel = Vector3.ZERO
			continue
		if v.node == null or not is_instance_valid(v.node):
			v.knock_vel = Vector3.ZERO
			continue
		# 会自己跑的载具（玩家车 / 警车）在各自的脚本里结算，别在这里重复推
		if v.node is CharacterBody3D:
			v.knock_vel = Vector3.ZERO
			continue
		var step := v.knock_vel * delta
		if _knock_blocked(v, step):
			v.knock_vel = Vector3.ZERO
			continue
		v.node.global_position += step
		v.knock_vel = v.knock_vel.move_toward(Vector3.ZERO, KNOCK_DECEL * delta)

## 滑行前方是否被挡：从车身中心沿速度方向打一条射线，碰到建筑/别的车就停下
func _knock_blocked(v: Vehicle, step: Vector3) -> bool:
	if step.length_squared() < 0.000001:
		return false
	var from: Vector3 = v.node.global_position + Vector3(0.0, 0.7, 0.0)
	# 车头到车身中心有多远就多打多远（公交车 11 米长，不能只探 2.4 米）
	var half := 2.4
	var vs = v.node.get_meta("veh_size", Vector3.ZERO)
	if vs is Vector3 and (vs as Vector3).z > 0.1:
		half = (vs as Vector3).z * 0.5
	var to := from + step.normalized() * (step.length() + half)
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collision_mask = 1
	var ex: Array[RID] = []
	if v.body is CollisionObject3D:
		ex.append((v.body as CollisionObject3D).get_rid())
	if v.node is CollisionObject3D:
		ex.append((v.node as CollisionObject3D).get_rid())
	q.exclude = ex
	return not get_world_3d().direct_space_state.intersect_ray(q).is_empty()

## 被撞时车身侧倾一下（纯视觉，不参与位移）
func _knock_tilt(v: Vehicle, spd: float) -> void:
	var node: Node3D = v.node
	if node.has_meta("knock_tw"):
		var old = node.get_meta("knock_tw")
		if old is Tween and (old as Tween).is_valid():
			(old as Tween).kill()
	var tilt := clampf(spd * 0.008, 0.012, 0.075) * (1.0 if rng.randf() < 0.5 else -1.0)
	var tw := create_tween()
	node.set_meta("knock_tw", tw)
	tw.tween_property(node, "rotation:z", tilt, 0.14).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(node, "rotation:z", 0.0, 0.5)

## 静态车身（停放车 / 车流车）的质量：撞击结算按质量分配动量
func vehicle_mass(obj: Object) -> float:
	var v := _vehicle_of(obj)
	if v == null or v.node == null:
		return 0.0
	return float(v.node.get_meta("veh_mass", 1500.0))

## 静态车身的当前速度：车流车按车道速度走，被撞过的停放车带着残余滑行速度
## （撞击结算要用它算闭合速度，否则反复顶同一台车会当成"静止车"每次都吃满冲量）
func vehicle_velocity(obj: Object) -> Vector3:
	var v := _vehicle_of(obj)
	if v == null:
		return Vector3.ZERO
	if not v.traffic.is_empty():
		var c: Dictionary = v.traffic
		var yaw := float(c.get("yaw", 0.0))
		return Vector3(sin(yaw), 0.0, cos(yaw)) * float(c.get("cur", 0.0))
	return v.knock_vel

func _build_street_props() -> void:
	# ---------------- 公交站台（重物：立柱与玻璃挡板有碰撞，人和车都穿不过去）
	# 两座站台都落在内环公交线上：西侧一座、北侧一座，公交车会在这里减速停靠
	for spec in [[Vector3(-86.4, 0.14, -30.0), PI * 0.5], [Vector3(30.0, 0.14, 86.4), 0.0]]:
		var rot: float = spec[1]
		var root := Node3D.new()
		root.position = spec[0]
		root.rotation.y = rot
		add_child(root)
		_add_box(root, Vector3(0, 2.55, 0), Vector3(3.4, 0.12, 1.5),
			_simple_material(Color(0.2, 0.23, 0.27), 0.5, 0.4), false)
		for x in [-1.5, 1.5]:
			var leg := MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = 0.05
			cm.bottom_radius = 0.05
			cm.height = 2.55
			cm.radial_segments = 6
			leg.mesh = cm
			leg.position = Vector3(x, 1.28, -0.6)
			leg.material_override = _simple_material(Color(0.3, 0.33, 0.36), 0.4, 0.6)
			root.add_child(leg)
			_add_static_local(root, Vector3(x, 1.28, -0.6), Vector3(0.16, 2.55, 0.16))
		_add_box(root, Vector3(0, 1.6, -0.68), Vector3(2.6, 1.2, 0.05),
			_simple_material(Color(0.55, 0.68, 0.75), 0.15, 0.3), false)
		_add_static_local(root, Vector3(0, 1.6, -0.68), Vector3(2.7, 1.25, 0.1))

	# ---------------- 每个街区的四个人行道中段各一件街道设施
	var slots := [0.06, 0.56, 1.06, 1.56]
	for b in GRID * GRID:
		var cx := block_at(b % GRID)
		var cz := block_at(int(b / GRID))
		for si in 4:
			var a := (float(slots[si]) + float(b % 4) * 0.03) * PI
			var px: float = cx + cos(a) * 33.0
			var pz: float = cz + sin(a) * 33.0
			# 警局局前广场是净空区，别把消防栓 / 长椅摆在警车位上
			if _police_yard_rect().has_point(Vector2(px, pz)):
				continue
			var yaw: float = atan2(px - cx, pz - cz)
			match si:
				0:
					_make_prop("bin", Vector3(px, 0.14, pz), yaw)
				1:
					_make_prop("hydrant", Vector3(px, 0.14, pz), yaw)
				2:
					_make_prop("sign", Vector3(px, 0.14, pz), yaw)
				_:
					if b % 3 != 0:
						_make_prop("bench", Vector3(px, 0.14, pz), yaw)
					else:
						_make_prop("meter", Vector3(px, 0.14, pz), yaw)

	# ---------------- 邮筒 / 咪表（放在街角内侧，避开行道树）
	for b in [1, 4, 11, 14]:
		var cx2 := block_at(b % GRID)
		var cz2 := block_at(int(b / GRID))
		_make_prop("mailbox", Vector3(cx2 - 30.2, 0.14, cz2 + 30.2), PI * 0.25)
		_make_prop("meter", Vector3(cx2 + 30.2, 0.14, cz2 - 30.2), PI * 1.25)

	# ---------------- 交通锥（停车场入口 / 公交站旁，撞一下就飞）
	for spec2 in [[2, 2, 0.9, 30.0], [0, 0, 1.5, 34.0]]:
		var cx3 := block_at(spec2[0])
		var cz3 := block_at(spec2[1])
		var rad: float = spec2[3]
		for k in 4:
			var a2 := float(spec2[2]) + float(k) * 0.12
			_make_prop("cone", Vector3(cx3 + cos(a2) * rad, 0.14, cz3 + sin(a2) * rad), 0.0)

	# ---------------- 配电箱（重物：撞不动，会挡住车）
	for b in [2, 6, 9, 13]:
		var cx4 := block_at(b % GRID)
		var cz4 := block_at(int(b / GRID))
		var cab := Node3D.new()
		cab.position = Vector3(cx4 + 30.0, 0.14, cz4 - 30.0)
		cab.rotation.y = PI * 0.25
		add_child(cab)
		_add_box(cab, Vector3(0, 0.78, 0), Vector3(1.25, 1.5, 0.7), m_cabinet, false)
		_add_box(cab, Vector3(0, 1.56, 0), Vector3(1.32, 0.08, 0.76), m_steel, false)
		for k in 6:
			_add_box(cab, Vector3(0, 0.3 + float(k) * 0.16, 0.356), Vector3(0.72, 0.05, 0.02), m_steel, false)
		_add_static_local(cab, Vector3(0, 0.78, 0), Vector3(1.25, 1.5, 0.7))

# ---------------------------------------------------------------- 音效 / 信号灯
func _setup_signals() -> void:
	sfx = preload("res://scripts/Sfx.gd").new()
	sfx.name = "Sfx"
	add_child(sfx)

	# 内城环路四角信号灯：只负责显示；车流由 CityTraffic 主动询问 must_stop()
	traffic_lights = preload("res://scripts/TrafficLights.gd").new()
	traffic_lights.name = "TrafficLights"
	add_child(traffic_lights)

	# 外城 320m 环路四角信号灯
	var tl2: Node3D = preload("res://scripts/TrafficLights.gd").new()
	tl2.name = "TrafficLightsOuter"
	tl2.set("ring", 320.0)
	add_child(tl2)

## kind: metal / plastic / heavy
func play_crash_at(kind: String, pos: Vector3, volume_db := -8.0, pitch := 1.0) -> void:
	if sfx != null:
		sfx.play(kind, pos, volume_db, pitch)

# ---------------------------------------------------------------- 街道设施物理
## 车灯材质：整车共用，夜里统一开自发光。不能走 _simple_material 的缓存，
## 否则和其他同色材质绑死，一开灯整座城跟着亮。
func _init_car_materials() -> void:
	car_head_mat = StandardMaterial3D.new()
	car_head_mat.albedo_color = Color(0.95, 0.94, 0.86)
	car_head_mat.roughness = 0.18
	car_head_mat.metallic = 0.2
	car_head_mat.emission_enabled = false
	car_head_mat.emission = Color(1.0, 0.94, 0.80)
	car_head_mat.emission_energy_multiplier = 0.0

	car_tail_mat = StandardMaterial3D.new()
	car_tail_mat.albedo_color = Color(0.55, 0.08, 0.08)
	car_tail_mat.roughness = 0.25
	car_tail_mat.metallic = 0.2
	car_tail_mat.emission_enabled = false
	car_tail_mat.emission = Color(1.0, 0.12, 0.08)
	car_tail_mat.emission_energy_multiplier = 0.0


func _init_prop_materials() -> void:
	m_wood = _simple_material(Color(0.5, 0.38, 0.24), 0.9)
	m_steel = _simple_material(Color(0.25, 0.27, 0.3), 0.5, 0.5)
	m_bin = _simple_material(Color(0.16, 0.3, 0.22), 0.8)
	m_red = _simple_material(Color(0.68, 0.16, 0.12), 0.6)
	m_blue = _simple_material(Color(0.1, 0.28, 0.52), 0.55)
	m_white = _simple_material(Color(0.9, 0.9, 0.88), 0.7)
	m_orange = _simple_material(Color(0.85, 0.35, 0.08), 0.75)
	m_cabinet = _simple_material(Color(0.42, 0.45, 0.44), 0.85, 0.15)

## 把碰撞体挂在带旋转的道具节点下面（自动跟随朝向）
func _add_static_local(parent: Node3D, pos: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	body.add_child(cs)
	parent.add_child(body)

func _make_prop(kind: String, pos: Vector3, yaw: float) -> void:
	var root := Node3D.new()
	root.position = pos
	root.rotation.y = yaw
	add_child(root)
	var p := Prop.new()
	p.node = root
	p.kind = kind
	p.ground_y = pos.y

	match kind:
		"bin":
			_add_box(root, Vector3(0, 0.02, 0), Vector3(0.56, 0.04, 0.56), m_steel, false)
			var bin_body := MeshInstance3D.new()
			var bm := CylinderMesh.new()
			bm.top_radius = 0.27
			bm.bottom_radius = 0.23
			bm.height = 0.78
			bm.radial_segments = 12
			bin_body.mesh = bm
			bin_body.position = Vector3(0, 0.42, 0)
			bin_body.material_override = m_bin
			root.add_child(bin_body)
			var ring := MeshInstance3D.new()
			var tm := TorusMesh.new()
			tm.inner_radius = 0.24
			tm.outer_radius = 0.29
			tm.rings = 14
			tm.ring_segments = 6
			ring.mesh = tm
			ring.position = Vector3(0, 0.8, 0)
			ring.material_override = m_steel
			root.add_child(ring)
			p.radius = 0.36
			p.rest_h = 0.28
			p.floats = true
		"bench":
			_add_box(root, Vector3(0, 0.45, 0), Vector3(2.0, 0.1, 0.5), m_wood, false)
			_add_box(root, Vector3(0, 0.78, -0.22), Vector3(2.0, 0.42, 0.08), m_wood, false)
			_add_box(root, Vector3(-0.8, 0.22, 0), Vector3(0.1, 0.44, 0.44), m_steel, false)
			_add_box(root, Vector3(0.8, 0.22, 0), Vector3(0.1, 0.44, 0.44), m_steel, false)
			p.radius = 0.8
			p.rest_h = 0.3
		"hydrant":
			var hy_body := MeshInstance3D.new()
			var hm := CylinderMesh.new()
			hm.top_radius = 0.13
			hm.bottom_radius = 0.15
			hm.height = 0.5
			hm.radial_segments = 10
			hy_body.mesh = hm
			hy_body.position = Vector3(0, 0.28, 0)
			hy_body.material_override = m_red
			root.add_child(hy_body)
			var cap := MeshInstance3D.new()
			var sm := SphereMesh.new()
			sm.radius = 0.14
			sm.height = 0.22
			sm.radial_segments = 10
			sm.rings = 6
			cap.mesh = sm
			cap.position = Vector3(0, 0.55, 0)
			cap.material_override = m_red
			root.add_child(cap)
			for sx in [-1.0, 1.0]:
				var noz := MeshInstance3D.new()
				var nm := CylinderMesh.new()
				nm.top_radius = 0.055
				nm.bottom_radius = 0.055
				nm.height = 0.16
				nm.radial_segments = 8
				noz.mesh = nm
				noz.rotation.z = PI * 0.5
				noz.position = Vector3(sx * 0.17, 0.36, 0)
				noz.material_override = m_steel
				root.add_child(noz)
			_add_box(root, Vector3(0, 0.03, 0), Vector3(0.42, 0.06, 0.42), m_steel, false)
			p.radius = 0.3
			p.rest_h = 0.22
		"sign":
			var pole := MeshInstance3D.new()
			var pm := CylinderMesh.new()
			pm.top_radius = 0.05
			pm.bottom_radius = 0.06
			pm.height = 2.2
			pm.radial_segments = 8
			pole.mesh = pm
			pole.position = Vector3(0, 1.1, 0)
			pole.material_override = m_steel
			root.add_child(pole)
			_add_box(root, Vector3(0, 1.95, 0.035), Vector3(0.7, 0.7, 0.04), m_white, false)
			_add_box(root, Vector3(0, 1.95, 0.062), Vector3(0.62, 0.62, 0.03), m_blue, false)
			_add_box(root, Vector3(0, 1.95, 0.082), Vector3(0.3, 0.1, 0.02), m_white, false)
			p.radius = 0.32
			p.rest_h = 0.12
		"mailbox":
			_add_box(root, Vector3(0, 0.72, 0), Vector3(0.46, 0.62, 0.36), m_blue, false)
			_add_box(root, Vector3(0, 1.05, 0), Vector3(0.5, 0.06, 0.4), m_steel, false)
			_add_box(root, Vector3(0, 0.86, -0.19), Vector3(0.3, 0.05, 0.03), m_white, false)
			for sx in [-1.0, 1.0]:
				_add_box(root, Vector3(sx * 0.15, 0.2, 0), Vector3(0.06, 0.4, 0.3), m_steel, false)
			p.radius = 0.34
			p.rest_h = 0.24
			p.floats = true
		"meter":
			_add_box(root, Vector3(0, 0.62, 0), Vector3(0.1, 1.24, 0.1), m_steel, false)
			_add_box(root, Vector3(0, 1.3, 0), Vector3(0.24, 0.3, 0.16), m_steel, false)
			_add_box(root, Vector3(0, 1.34, -0.085), Vector3(0.15, 0.1, 0.01), m_white, false)
			p.radius = 0.22
			p.rest_h = 0.12
		"cone":
			_add_box(root, Vector3(0, 0.03, 0), Vector3(0.4, 0.06, 0.4), m_orange, false)
			var cone := MeshInstance3D.new()
			var cm2 := CylinderMesh.new()
			cm2.top_radius = 0.04
			cm2.bottom_radius = 0.17
			cm2.height = 0.62
			cm2.radial_segments = 10
			cone.mesh = cm2
			cone.position = Vector3(0, 0.36, 0)
			cone.material_override = m_orange
			root.add_child(cone)
			_add_box(root, Vector3(0, 0.42, 0), Vector3(0.24, 0.08, 0.24), m_white, false)
			p.radius = 0.28
			p.rest_h = 0.2
			p.floats = true

	props.append(p)

## 向下打一条射线取地面高度（道具飞到人行道 / 草地 / 车顶都能正确落地）
func _ground_height_at(x: float, z: float, fallback: float, max_y := 1e9) -> float:
	var space := get_world_3d().direct_space_state
	if space == null:
		return fallback
	# 只从道具当前位置附近往下打，避免打到旁边建筑的屋顶把道具"吸"上去
	var start_y := clampf(max_y + 0.5, 1.0, 8.0)
	var q := PhysicsRayQueryParameters3D.create(Vector3(x, start_y, z), Vector3(x, -3.0, z))
	q.collision_mask = 1
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return fallback
	var hp: Vector3 = hit["position"]
	if hp.y > max_y:
		return fallback
	return hp.y

## 把道具打飞：给线速度 + 角速度，之后自己翻滚落地
func knock_prop(p: Prop, dir: Vector3, speed: float) -> void:
	var d := Vector3(dir.x, 0.0, dir.z)
	if d.length() < 0.01:
		d = Vector3(1.0, 0.0, 0.0)
	d = d.normalized()
	var power := clampf(speed, 0.8, 26.0)
	p.state = 1
	p.cool = 0.4
	p.bounces = 0
	p.ground_y = _ground_height_at(p.node.global_position.x, p.node.global_position.z, p.ground_y, p.node.global_position.y)
	# 动量传递：设施质量远小于车，几乎带走全部车速
	p.vel = d * power * 0.95 + Vector3.UP * (0.6 + power * 0.16)
	p.ang = Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-0.6, 0.6), rng.randf_range(-1.0, 1.0)) * (2.6 + power * 0.22)
	var ck := "plastic"
	if p.kind == "hydrant" or p.kind == "sign" or p.kind == "mailbox":
		ck = "metal"
	play_crash_at(ck, p.node.global_position, -13.0 + clampf(power * 0.45, 0.0, 6.0), rng.randf_range(0.9, 1.15))

## 车辆撞击判定：车头前方 5m、横向 2m 内的可动设施全部撞飞
func car_hit_props(pos: Vector3, forward: Vector3, speed: float) -> bool:
	var hit := false
	var fwd := Vector3(forward.x, 0.0, forward.z)
	if fwd.length() < 0.01:
		return false
	fwd = fwd.normalized()
	var right := Vector3(fwd.z, 0.0, -fwd.x)
	for p in props:
		if p.cool > 0.0:
			continue
		var to := p.node.global_position - pos
		to.y = 0.0
		var along := to.dot(fwd)
		if along < -0.8 or along > 5.0:
			continue
		if absf(to.dot(right)) > 2.0:
			continue
		knock_prop(p, fwd, speed)
		hit = true
	return hit

func _update_props(delta: float) -> void:
	for p in props:
		if p.cool > 0.0:
			p.cool -= delta
		if p.state == 1:
			var in_water := _in_pond(p.node.position) and p.node.position.y < POND_WATER_Y + 0.05
			if in_water:
				# 入水：浮力（阿基米德）+ 水的阻力；会浮的往上冒，不会浮的缓慢下沉
				if not p.wet:
					p.wet = true
					play_crash_at("splash", p.node.position, -12.0, rng.randf_range(0.9, 1.1))
				if p.floats:
					p.vel.y += 30.0 * delta
				else:
					p.vel.y -= 6.0 * delta
				var drag := 1.0 - minf(0.85, 2.6 * delta)
				p.vel.x *= drag
				p.vel.z *= drag
				p.vel.y *= 1.0 - minf(0.75, 2.0 * delta)
				p.ang *= 1.0 - minf(0.9, 3.5 * delta)
			else:
				p.vel.y -= 24.0 * delta
			p.node.position += p.vel * delta
			p.node.rotation.x += p.ang.x * delta
			p.node.rotation.y += p.ang.y * delta
			p.node.rotation.z += p.ang.z * delta
			if in_water and p.floats and p.node.position.y >= POND_WATER_Y - p.rest_h * 0.45 and p.vel.y > 0.0:
				# 浮到水面：动能交给水（非弹性），半浸漂浮
				p.node.position.y = POND_WATER_Y - p.rest_h * 0.45
				p.vel = Vector3.ZERO
				p.ang = Vector3.ZERO
				p.ground_y = POND_WATER_Y - p.rest_h * 1.45
				p.state = 2
				p.settle_t = 0.0
				p.rest_x = PI * 0.5 * (1.0 if p.node.rotation.x >= 0.0 else -1.0)
				p.rest_z = roundf(p.node.rotation.z / PI) * PI
			else:
				var floor_y := p.ground_y + p.rest_h
				if in_water:
					floor_y = POND_FLOOR_Y + p.rest_h
				if p.node.position.y <= floor_y and p.vel.y < 0.0:
					p.node.position.y = floor_y
					p.vel.y = -p.vel.y * 0.3
					p.vel.x *= 0.6
					p.vel.z *= 0.6
					p.ang *= 0.5
					if p.bounces == 0:
						var lk := "plastic"
						if p.kind == "hydrant" or p.kind == "sign" or p.kind == "mailbox":
							lk = "metal"
						play_crash_at(lk, p.node.position, -17.0 - (7.0 if in_water else 0.0), rng.randf_range(1.02, 1.3))
					p.bounces += 1
					var old_gy := p.ground_y
					p.ground_y = _ground_height_at(p.node.position.x, p.node.position.z, p.ground_y, p.node.position.y)
					# 只有当地面没有"塌掉"才允许静止；地面突然变低（脚下变成池塘）
					# 时必须继续下落，否则会隔空压实到新地面
					if p.vel.length() < 1.5 and p.ground_y >= old_gy - 0.05:
						p.state = 2
						p.settle_t = 0.0
						p.rest_x = PI * 0.5 * (1.0 if p.node.rotation.x >= 0.0 else -1.0)
						p.rest_z = roundf(p.node.rotation.z / PI) * PI
						p.node.position.y = p.ground_y + p.rest_h
		elif p.state == 2:
			p.settle_t += delta
			var t := clampf(p.settle_t / 0.22, 0.0, 1.0)
			p.node.position.y = lerpf(p.node.position.y, p.ground_y + p.rest_h, t)
			p.node.rotation.x = lerp_angle(p.node.rotation.x, p.rest_x, t)
			p.node.rotation.z = lerp_angle(p.node.rotation.z, p.rest_z, t)

# ---------------------------------------------------------------- 射击：命中判定
## 从相机发一条射线：先判定墙体，再看墙前面的行人与街道设施
## extra_exclude：调用方（如警察开火）要求额外穿透的物理体 RID
func trace_shot(origin: Vector3, dir: Vector3, extra_exclude: Array = []) -> Dictionary:
	var max_dist := 260.0
	var res := {"kind": "air", "pos": origin + dir * max_dist, "normal": Vector3.UP, "ped": null, "prop": null}

	var space := get_world_3d().direct_space_state
	if space != null:
		var q := PhysicsRayQueryParameters3D.create(origin, origin + dir * max_dist)
		q.collide_with_areas = false
		var ex: Array = []
		if player_node != null:
			ex.append(player_node.get_rid())
			# 开直升机时，从相机/机炮发出的射线不能打中自己的机身
			if player_node.current_heli != null and is_instance_valid(player_node.current_heli):
				ex.append(player_node.current_heli.get_rid())
		# 警察本体由球体近似判定，胶囊碰撞体不能挡住射线
		for src0 in [police, station, story_enc, story_air]:
			if src0 != null and is_instance_valid(src0) and src0.has_method("cop_rids"):
				for rid in src0.cop_rids():
					ex.append(rid)
		for e in extra_exclude:
			ex.append(e)
		q.exclude = ex
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			# 命中载具：转成"车"目标，累计伤害可以打爆
			var veh := _vehicle_of(hit.get("collider"))
			if veh != null and not veh.wreck:
				res["kind"] = "car"
				res["veh"] = veh
			else:
				res["kind"] = "static"
			res["pos"] = hit["position"]
			res["normal"] = hit["normal"]
			max_dist = origin.distance_to(hit["position"])

	# 行人：竖直胶囊（脚踝 → 头顶），比原来的胸口球体更贴合建模，
	# 并且能区分头 / 身 / 腿（倍率见 HitBody.part_of）
	var best_d := max_dist
	var best_ped = null
	var best_part := {"part": "body", "mul": 1.0}
	for p in pedestrians:
		if p.dead:
			continue
		var s: float = 1.0
		if p.node is Node3D:
			s = (p.node as Node3D).scale.y
		var body := HitBody.body_for(p.node.global_position, s)
		var hb: Dictionary = HitBody.ray_hit(origin, dir, body, best_d)
		if hb.is_empty():
			continue
		var along := float(hb["d"])
		best_d = along
		best_ped = p
		best_part = HitBody.part_of(float(hb["y"]) - p.node.global_position.y, s)

	# 追击中的警察 / 直升机：与行人同样的球体近似判定（一波可能有好几个）
	var cop_hit := false
	var cop_unit: Node = null
	var cop_idx := -1
	var cop_part := {"part": "body", "mul": 1.0}
	var scanned: Node = null
	for src in [police, station, story_enc, story_air]:
		if src == null or not is_instance_valid(src) or src == scanned:
			continue
		scanned = src
		if not src.has_method("scan_hit"):
			continue
		var ch: Dictionary = src.scan_hit(origin, dir, best_d)
		if not ch.is_empty() and float(ch["d"]) <= best_d:
			best_d = float(ch["d"])
			cop_unit = ch.get("unit")
			cop_idx = int(ch.get("idx", -1))
			cop_part = {"part": str(ch.get("part", "body")),
				"mul": float(ch.get("mul", 1.0))}
			cop_hit = true

	# 街道设施（垃圾桶 / 长椅 / 锥筒……）
	var best_prop = null
	for p in props:
		if p.cool > 0.0:
			continue
		var c2: Vector3 = p.node.global_position + Vector3(0.0, 0.35, 0.0)
		var to2 := c2 - origin
		var along2 := to2.dot(dir)
		if along2 < 0.0 or along2 > best_d:
			continue
		if (to2 - dir * along2).length() < maxf(0.30, float(p.radius) * 0.9):
			best_d = along2
			best_prop = p

	if cop_hit:
		res["kind"] = "cop"
		res["pos"] = origin + dir * best_d
		res["unit"] = cop_unit
		res["idx"] = cop_idx
		res["part"] = str(cop_part.get("part", "body"))
		res["mul"] = float(cop_part.get("mul", 1.0))
	elif best_ped != null:
		res["kind"] = "ped"
		res["ped"] = best_ped
		res["pos"] = origin + dir * best_d
		res["part"] = str(best_part.get("part", "body"))
		res["mul"] = float(best_part.get("mul", 1.0))
	elif best_prop != null:
		res["kind"] = "prop"
		res["prop"] = best_prop
		res["pos"] = origin + dir * best_d
	return res

## 子弹命中行人：扣血 / 倒地 / 血迹
func shot_ped(p: Ped, dmg: float, dir: Vector3, _from: Vector3) -> bool:
	if p == null or p.dead:
		return false
	p.hp -= dmg
	p.panic = 14.0
	if p.hp <= 0.0:
		_ped_die(p)
		return true
	return false

## 行人死亡：倒地、血迹、惊动周围、出警（枪击 / 车撞 / 爆炸共用同一套尸体逻辑）
func _ped_die(p: Ped) -> void:
	if p.dead:
		return
	p.dead = true
	p.dead_t = 0.0
	var gp: Vector3 = p.node.global_position
	p.rest_y = _ground_height_at(gp.x, gp.z, 0.14) + 0.11
	p.fall_x = PI * 0.5 * (1.0 if rng.randf() < 0.5 else -1.0)
	p.fall_z = rng.randf_range(-0.18, 0.18)
	p.node.rotation.z = 0.0
	# 失去意识：四肢松垮摊开，不再保持走路姿势
	p.hip_l.rotation.x = 0.16
	p.hip_r.rotation.x = -0.08
	p.knee_l.rotation.x = 0.30
	p.knee_r.rotation.x = 0.48
	p.shoulder_l.rotation.x = 0.0
	p.shoulder_r.rotation.x = 0.0
	p.shoulder_l.rotation.z = -0.55
	p.shoulder_r.rotation.z = 0.42
	p.elbow_l.rotation.x = 0.35
	p.elbow_r.rotation.x = 0.25
	_add_blood_pool(gp)
	panic_near(gp, 26.0)
	total_kills += 1
	# 前两个人只有目击者尖叫；第三个人才开始全城追捕（GTA 式）。
	# 达到阈值后保持"热"状态：之后每死一个照常 +1 星并出警。
	ped_kills += 1
	if not ped_alarm and ped_kills >= PED_ALARM_KILLS:
		ped_alarm = true
		if player_node != null and player_node.has_method("show_toast"):
			player_node.show_toast("连环伤亡 · 全城警方出动！", Color(1.0, 0.42, 0.34))
	if ped_alarm:
		if player_node != null and player_node.has_method("add_wanted"):
			player_node.add_wanted(1)
		_notify_kill(gp)

## 有行人被击杀 → 出警。警察总局按波次放人：1 车 1 警 → 3 车 12 警 → 直升机
func _notify_kill(_at: Vector3) -> void:
	if police != null:
		return
	# 剧情六星围剿期间由 SiegeAssault 独占刷敌权：这里再起一套 PoliceHQ 波次
	# 会变成"空降兵 + 警车"两套追兵同时压过来（计划 §6.2）。
	if story_air != null and is_instance_valid(story_air) and bool(story_air.get("active")):
		return
	police = preload("res://scripts/PoliceHQ.gd").new()
	police.name = "PoliceHQ"
	add_child(police)
	police.setup(self)
	police.start()
	if player_node != null:
		player_node.show_toast("你被警察追击了！", Color(1.0, 0.45, 0.38))

## 银行报警 → 常规警力出动（持续增援：警车不断从远处鸣笛开来，直到玩家甩掉他们）
func on_bank_alarm(_bank: Node = null) -> void:
	# 剧情六星围剿期间由 SiegeAssault 独占刷敌权，这里不再起第二套警力
	if story_air != null and is_instance_valid(story_air) and bool(story_air.get("active")):
		return
	if police != null and is_instance_valid(police):
		# 已经在被追：升级成持续增援
		if police.has_method("set_sustain"):
			police.call("set_sustain", true)
		return
	police = preload("res://scripts/PoliceHQ.gd").new()
	police.name = "PoliceHQ"
	add_child(police)
	police.setup(self)
	if police.has_method("set_sustain"):
		police.call("set_sustain", true)
	police.start()
	if player_node != null:
		player_node.show_toast("银行警报 · 警力持续增援", Color(1.0, 0.45, 0.38))

## 警车刷出点：玩家最近的道路线上、沿路推到 55m 以外，避免卡在楼宇里
## 敌方视线：from → to 之间有没有硬遮挡（墙 / 车 / 箱子都算）
## tol 只用来吸收"射线擦到目标本体"的误差，绝不能放大到 0.6m 以上——
## 旧代码用了 0.6~1.2m 的容差，玩家贴着墙站就会被"隔着墙打中"。
func los_clear(from: Vector3, to: Vector3, exclude: Array = [], tol := 0.15) -> bool:
	var space := get_world_3d().direct_space_state
	if space == null:
		return true
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collide_with_areas = false
	q.exclude = exclude
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return true
	return from.distance_to(hit["position"]) >= from.distance_to(to) - tol

## 敌人射击命中率：贴脸准、中距离明显下降、远距离基本靠运气；
## 玩家跑得越快越难打中（开车/飞行另有系数）。返回 0.03~base。
func enemy_hit_chance(dist: float, base := 0.62, falloff := 58.0, floor_chance := 0.07) -> float:
	var p := clampf(1.0 - dist / falloff, 0.0, 1.0)
	var chance := floor_chance + (base - floor_chance) * p * p
	if player_node != null and is_instance_valid(player_node):
		var sp := Vector2(player_node.velocity.x, player_node.velocity.z).length()
		chance *= clampf(1.0 - sp / 30.0, 0.32, 1.0)
	return clampf(chance, 0.03, base)

func _police_spawn_point() -> Vector3:
	return police_spawn_point_far(POLICE_SPAWN_MIN_DIST)

## 出警点：跟随玩家所在道路层级，且保证离玩家的**水平**距离不小于 min_dist。
## 规则（所有警力都必须走这里）：
##   1) 任何单位都不许在玩家 50m 内凭空出现，实际下限锁死在 POLICE_SPAWN_MIN_DIST（60m）；
##   2) 只在道路车道上取点，避免整队警车卡进楼里；
##   3) 地图边缘 clamp 到 ±540 后如果反而拉近了距离，就先试反方向，再沿背离方向硬推。
## dir_seed >= 0 时用它固定从第几个方位来（0~3 四个象限），方便多队警车分散包抄；
## 传 -1 则随机。所有调用方都只能拿到 60m 以外的点。
func police_spawn_point_far(min_dist := POLICE_SPAWN_MIN_DIST, dir_seed := -1) -> Vector3:
	var pp: Vector3 = player_node.global_position if player_node != null else Vector3.ZERO
	var need := maxf(min_dist, POLICE_SPAWN_MIN_DIST)
	# 出警点跟随玩家所在的道路层级：内城用小网格，外城用 320~560 的大网格，
	# 否则玩家跑到外城后警车会被夹在 ±150 的内城里永远追不上
	var roads := [-560.0, -480.0, -400.0, -320.0, -160.0, -80.0, 0.0,
		80.0, 160.0, 320.0, 400.0, 480.0, 560.0]
	var bx := 0.0
	var bz := 0.0
	var dx := 1.0e9
	var dz := 1.0e9
	for r in roads:
		if absf(r - pp.x) < dx:
			dx = absf(r - pp.x)
			bx = r
		if absf(r - pp.z) < dz:
			dz = absf(r - pp.z)
			bz = r
	var sx := 1.0
	var sz := 1.0
	if dir_seed >= 0:
		sx = 1.0 if (dir_seed & 1) == 0 else -1.0
		sz = 1.0 if (dir_seed & 2) == 0 else -1.0
	else:
		sx = 1.0 if rng.randf() < 0.5 else -1.0
		sz = 1.0 if rng.randf() < 0.5 else -1.0
	var lim := 540.0
	# 沿车道推到 130m 外：远超下限，玩家开车 / 飞行时也不会被刷在脸上
	var along_x := absf(bx - pp.x) > absf(bz - pp.z)
	var p := _road_point_far(pp, bx, bz, 130.0, sx, sz, lim, along_x)
	p.y = road_spawn_y(p.x, p.z)
	# 贴地图边缘时上面的点可能被 clamp 回来：换反方向再取一次
	if _flat_dist(p, pp) < need:
		p = _road_point_far(pp, bx, bz, 130.0, -sx, -sz, lim, along_x)
		p.y = road_spawn_y(p.x, p.z)
	# 兜底：沿"背离玩家"的方向硬推，仍把横轴锁回车道中心线
	var guard := 0
	while _flat_dist(p, pp) < need and guard < 10:
		guard += 1
		var away := Vector3(p.x - pp.x, 0.0, p.z - pp.z)
		if away.length() < 1.0:
			away = Vector3(sx, 0.0, sz)
		away = away.normalized() * (need + 10.0 * float(guard))
		p = Vector3(pp.x + away.x, 0.6, pp.z + away.z)
		p.x = clampf(p.x, -lim, lim)
		p.z = clampf(p.z, -lim, lim)
		if along_x:
			p.z = bz + sz * 2.6
		else:
			p.x = bx + sx * 2.6
	p.y = road_spawn_y(p.x, p.z)
	# 落水保护：出警点压到护城河上（只有桥轴该在水上，其余都是岸）→ 沿离城心方向推到岸上
	if in_pond(p, 0.0):
		if absf(p.x) >= absf(p.z):
			p.x = signf(p.x) * (RIVER_OUTER + 6.0)
		else:
			p.z = signf(p.z) * (RIVER_OUTER + 6.0)
		p.y = road_spawn_y(p.x, p.z)
	return p

## 出警点 / 载具投放点的"路面高度"：桥面按桥的纵断面，其余贴地。
## 以前这里写死 0.6：出警点一落到跨河大桥上，车就被刷在桥面下 4 米的水面上，
## 警员下车后整队站在河里（"警车开在水上 / 警察集体跳水里"）。
func road_spawn_y(x: float, z: float) -> float:
	var ax := absf(x)
	var az := absf(z)
	var deck := 0.02
	var rv := get_node_or_null("River")
	if rv != null and rv.has_method("surface_y"):
		if az < 13.0:
			deck = maxf(deck, float(rv.call("surface_y", ax)))
		elif ax < 13.0:
			deck = maxf(deck, float(rv.call("surface_y", az)))
	# 抬高半米：别让车身/人直接和地面互相穿插，落地时自然压下去
	return deck + 0.55

## 沿车道取一个距 pp 至少 dist 的点（不变式：另一轴锁在车道中心线上）
func _road_point_far(pp: Vector3, bx: float, bz: float, dist: float,
		sx: float, sz: float, lim: float, along_x: bool) -> Vector3:
	if along_x:
		return Vector3(clampf(pp.x + sx * dist, -lim, lim), 0.6, bz + sz * 2.6)
	return Vector3(bx + sx * 2.6, 0.6, clampf(pp.z + sz * dist, -lim, lim))

## 水平距离（出警投放只看平面距离：玩家在楼顶 / 空中时，垂直差不能顶替水平安全距离）
func _flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

## 子弹命中警察 / 直升机
func shot_cop(dmg: float, unit: Node = null, idx: int = -1) -> bool:
	if unit == null or not is_instance_valid(unit):
		return false
	# 小队 / 重装兵 / 站岗警察各自实现 hit_cop；直升机没有，交给警察总部转发
	var killed := false
	if unit.has_method("hit_cop"):
		killed = unit.hit_cop(idx, dmg)
	elif police != null and police.has_method("hit_cop"):
		killed = police.hit_cop(unit, idx, dmg)
	if killed:
		drop_loot(_unit_position(unit, idx), "ammo" if rng.randf() < 0.6 else "cash")
	return killed

## 单位（小队 / 重装兵 / 站岗警察）的死亡位置
func _unit_position(unit: Node, idx: int) -> Vector3:
	if unit == null or not is_instance_valid(unit):
		return Vector3.ZERO
	if unit.has_method("drop_position"):
		return unit.drop_position(idx)
	return unit.global_position

## 兼容旧接口：单个小队清空后，波次推进由 PoliceHQ 统一处理
func police_finished() -> void:
	pass

## 玩家被击倒：整支警力撤离
func police_clear() -> void:
	if police != null:
		police.despawn_all()
		police = null

## 追猎结束（击落直升机 / 甩掉警察）：解除引用，之后杀人可以重新出警
func police_hunt_over() -> void:
	police = null

## 击杀警察掉落补给：弹药箱（绿）/ 现金袋（金），走近自动拾取
## kind="weapon" 时 data 携带 {"weapon": id, "mag": n, "ammo": n}：
## 掉落物自动贴地、永不过期（玩家死亡已经不再掉装备，这里只服务警察击杀奖励）
func drop_loot(pos: Vector3, kind: String, data: Dictionary = {}) -> void:
	if kind == "weapon":
		pos = _ground_snap(pos)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.32, 0.22, 0.32)
	mi.mesh = bm
	var mat := StandardMaterial3D.new()
	if kind == "cash":
		mat.albedo_color = Color(1.0, 0.82, 0.32)
		mat.emission = Color(1.0, 0.74, 0.25)
	elif kind == "weapon":
		mat.albedo_color = Color(0.45, 0.72, 1.0)
		mat.emission = Color(0.40, 0.66, 1.0)
	else:
		mat.albedo_color = Color(0.35, 0.82, 0.48)
		mat.emission = Color(0.30, 0.80, 0.45)
	mat.emission_enabled = true
	mat.emission_energy_multiplier = 0.7
	mat.roughness = 0.45
	mi.material_override = mat
	mi.position = Vector3(pos.x, pos.y + 0.30, pos.z)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.28
	tm.outer_radius = 0.36
	tm.rings = 16
	tm.ring_segments = 6
	ring.mesh = tm
	ring.position = Vector3(pos.x, pos.y + 0.06, pos.z)
	ring.material_override = mat
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ring)
	# 武器掉落不过期（life<0），补给仍 24 秒回收
	var life := -1.0 if kind == "weapon" else 24.0
	loots.append({"node": mi, "ring": ring, "t": 0.0, "life": life, "kind": kind, "data": data})

## 从空中位置往下找静态地面（只打地面/建筑层，避开车/水面），死亡掉装备用
func _ground_snap(pos: Vector3) -> Vector3:
	var space := get_world_3d().direct_space_state
	if space == null:
		return pos
	var q := PhysicsRayQueryParameters3D.create(
		pos + Vector3(0.0, 1.2, 0.0), Vector3(pos.x, pos.y - 220.0, pos.z))
	q.collision_mask = 1
	if player_node != null and player_node is CollisionObject3D:
		q.exclude = [(player_node as CollisionObject3D).get_rid()]
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return pos
	return hit["position"]

func _update_loot(delta: float) -> void:
	if loots.is_empty():
		return
	for i in range(loots.size() - 1, -1, -1):
		var it: Dictionary = loots[i]
		var n: Node3D = it["node"]
		var rg: Node3D = it["ring"]
		if n == null or not is_instance_valid(n):
			loots.remove_at(i)
			continue
		var t: float = float(it["t"]) + delta
		it["t"] = t
		n.rotation.y += delta * 2.2
		n.position.y += sin(t * 4.0) * 0.004
		if player_node != null and player_node.global_position.distance_to(n.global_position) < 1.9:
			if player_node.has_method("pickup_loot"):
				player_node.pickup_loot(str(it["kind"]), it.get("data", {}))
			n.queue_free()
			if rg != null and is_instance_valid(rg):
				rg.queue_free()
			loots.remove_at(i)
			continue
		if float(it["life"]) > 0.0 and t > float(it["life"]):
			n.queue_free()
			if rg != null and is_instance_valid(rg):
				rg.queue_free()
			loots.remove_at(i)

## 子弹命中街道设施：直接打飞
func shot_prop(p: Prop, dir: Vector3) -> void:
	if p == null:
		return
	knock_prop(p, dir, 11.0)

## 枪声惊动：范围内行人举手逃跑
func panic_near(pos: Vector3, radius: float) -> void:
	for p in pedestrians:
		if p.dead:
			continue
		var d: Vector3 = p.node.global_position - pos
		d.y = 0.0
		if d.length() < radius:
			p.panic = maxf(p.panic, 7.5)

# ---------------------------------------------------------------- 载具毁伤 / 爆炸物
## 载具被彻底移除（如飞机坠毁后释放）时清掉所有引用，防止悬空指针
func deregister_vehicle(node: Node) -> void:
	for i in range(drivable_cars.size() - 1, -1, -1):
		if drivable_cars[i] == node:
			drivable_cars.remove_at(i)
	for i in range(vehicles.size() - 1, -1, -1):
		if vehicles[i] != null and vehicles[i].node == node:
			vehicles.remove_at(i)
	for i in range(parked_cars.size() - 1, -1, -1):
		if parked_cars[i]["node"] == node:
			parked_cars.remove_at(i)

func _register_vehicle(node: Node3D, body: Node, hp_max := 620.0, unit: Node = null) -> Vehicle:
	var v := Vehicle.new()
	v.node = node
	v.body = body
	v.hp = hp_max
	v.max_hp = hp_max
	v.unit = unit
	vehicles.append(v)
	return v

## 从射线命中的碰撞体找回载具记录
func _vehicle_of(collider: Object) -> Vehicle:
	if collider == null:
		return null
	for v in vehicles:
		if v.body == collider or v.node == collider:
			return v
	return null

## 子弹打在车身上：累计伤害，够了就炸
func shot_car(v, dmg: float, at: Vector3) -> void:
	if v == null or v.wreck:
		return
	v.hp -= dmg
	if v.hp <= 0.0:
		wreck_vehicle(v)
	elif rng.randf() < 0.25:
		# 打中车身冒火星
		_flash_at(at)

## 车辆报废：爆炸、烧成空壳、持续冒黑烟，并波及周围
func wreck_vehicle(v: Vehicle) -> void:
	if v.wreck or v.node == null:
		return
	v.wreck = true
	v.node.set_meta("veh_wreck", true)
	# 飞机被打爆：接管成失控坠落（还在天上时不原地爆炸）
	if v.body != null and is_instance_valid(v.body) and v.body.has_method("mark_wrecked"):
		v.body.mark_wrecked()
	var p: Vector3 = v.node.global_position + Vector3(0.0, 0.75, 0.0)
	boom_fx(p, 1.15)
	boom_at(p, 4.0, rng.randf_range(0.92, 1.06))
	for n in v.node.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.material_override is StandardMaterial3D:
			var c: StandardMaterial3D = (mi.material_override as StandardMaterial3D).duplicate()
			c.albedo_color = c.albedo_color.darkened(0.52)
			c.emission_enabled = false
			c.metallic = 0.15
			mi.material_override = c
		elif mi.mesh is ArrayMesh:
			# 合并过的车模：逐 surface 换材质，整台车烧成焦黑
			var am: ArrayMesh = (mi.mesh as ArrayMesh).duplicate() as ArrayMesh
			for si in am.get_surface_count():
				var sm := am.surface_get_material(si)
				if sm is StandardMaterial3D:
					var c2: StandardMaterial3D = (sm as StandardMaterial3D).duplicate()
					c2.albedo_color = c2.albedo_color.darkened(0.52)
					c2.emission_enabled = false
					c2.metallic = 0.15
					am.surface_set_material(si, c2)
			mi.mesh = am
	v.node.rotation.z += rng.randf_range(-0.09, 0.09)
	_add_wreck_smoke(v.node)
	_add_wreck_fire(v.node)
	if not v.traffic.is_empty():
		v.traffic["dead"] = true
		v.traffic["cur"] = 0.0
	if v.unit != null and v.unit.has_method("on_wrecked"):
		v.unit.on_wrecked()
	if v.node.has_method("on_destroyed"):
		v.node.on_destroyed()
	blast_at(p, 6.8, 100.0, 420.0)

## 冲击波：行人、警察、载具、街道设施、玩家一起结算
func blast_at(pos: Vector3, radius: float, dmg: float, car_dmg := 0.0, affect_player := true) -> void:
	for p in pedestrians:
		if p.dead:
			continue
		var gp: Vector3 = p.node.global_position
		var d := gp.distance_to(pos)
		if d > radius:
			continue
		var f := clampf(1.0 - d / radius, 0.2, 1.0)
		var away := gp - pos
		away.y = 0.0
		if away.length() < 0.01:
			away = Vector3(1.0, 0.0, 0.0)
		p.knock += away.normalized() * 9.0 * f + Vector3.UP * 5.5 * f
		p.stun = maxf(p.stun, 1.4)
		p.panic = 16.0
		if shot_ped(p, dmg * f, away.normalized(), pos):
			_award_kill()

	if bank != null and is_instance_valid(bank) and bank.has_method("on_blast"):
		bank.on_blast(pos, radius)
	if story_enc != null and is_instance_valid(story_enc) and story_enc.has_method("blast"):
		story_enc.blast(pos, radius, dmg)
	if story_air != null and is_instance_valid(story_air) and story_air.has_method("blast"):
		story_air.blast(pos, radius, dmg)
	if police != null and police.has_method("blast"):
		police.blast(pos, radius, dmg)
	if station != null and is_instance_valid(station) and station != police and station.has_method("blast"):
		station.blast(pos, radius, dmg)

	for v in vehicles:
		if v.wreck or v.node == null:
			continue
		var dd: float = v.node.global_position.distance_to(pos)
		if dd > radius + 3.0:
			continue
		v.hp -= car_dmg * clampf(1.0 - dd / (radius + 3.0), 0.25, 1.0)
		if v.hp <= 0.0:
			wreck_vehicle(v)

	for pr in props:
		if pr.node == null:
			continue
		var pd: float = pr.node.global_position.distance_to(pos)
		if pd < radius * 1.5:
			knock_prop(pr, pr.node.global_position - pos, 18.0)

	if affect_player and player_node != null:
		var ppos: Vector3 = player_node.global_position
		var in_heli: bool = player_node.current_heli != null \
			and is_instance_valid(player_node.current_heli)
		if in_heli:
			ppos = player_node.current_heli.global_position
		elif player_node.current_car != null:
			ppos = player_node.current_car.global_position
		var pd2 := ppos.distance_to(pos)
		if pd2 < radius:
			var dmg_p := dmg * 0.6 * clampf(1.0 - pd2 / radius, 0.15, 1.0)
			# 爆炸也一样：玩家在直升机里时炸的是机体
			if in_heli:
				player_node.current_heli.take_hit(dmg_p * 2.0)
			else:
				player_node.take_damage(dmg_p)

func boom_at(pos: Vector3, volume_db := 2.0, pitch := 1.0) -> void:
	if sfx != null:
		sfx.boom(pos, volume_db, pitch)

## 爆炸视觉：火球 + 瞬时强光 + 烟 / 火星 / 碎屑
func boom_fx(pos: Vector3, sc := 1.0) -> void:
	_ensure_fx()
	var ball := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 1.0
	sm.height = 2.0
	sm.radial_segments = 12
	sm.rings = 7
	ball.mesh = sm
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(1.0, 0.66, 0.22, 0.92)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	ball.material_override = m
	ball.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ball)
	ball.global_position = pos
	ball.scale = Vector3.ONE * 0.35 * sc

	var lt := OmniLight3D.new()
	lt.light_color = Color(1.0, 0.72, 0.36)
	lt.omni_range = 24.0 * sc
	lt.light_energy = 16.0
	lt.shadow_enabled = false
	add_child(lt)
	lt.global_position = pos + Vector3(0.0, 0.8, 0.0)

	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(ball, "scale", Vector3.ONE * 3.6 * sc, 0.34).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	tw.tween_property(m, "albedo_color:a", 0.0, 0.46)
	tw.tween_property(lt, "light_energy", 0.0, 0.55)
	tw.set_parallel(false)
	tw.tween_callback(ball.queue_free)
	tw.tween_callback(lt.queue_free)

	for i in 5:
		_particle_burst(smoke,
			pos + Vector3(rng.randf_range(-1.2, 1.2), rng.randf_range(0.0, 1.6), rng.randf_range(-1.2, 1.2)) * sc,
			Vector3.UP)
	_spark_burst(pos + Vector3(0.0, 0.4, 0.0), 16, 15.0 * sc)
	_particle_burst(debris, pos + Vector3(0.0, 0.3, 0.0), Vector3.UP)

## 四散的爆炸火花（复用火花拖尾池）
func _spark_burst(pos: Vector3, count: int, power: float) -> void:
	for i in count:
		if fx_budget <= 0:
			break
		fx_budget -= 1
		var st: Dictionary = _fx_take(streaks)
		var ang := rng.randf() * TAU
		var elev := rng.randf_range(0.15, 1.0)
		var flat := sqrt(maxf(0.0, 1.0 - elev * elev))
		var dir := Vector3(cos(ang) * flat, elev, sin(ang) * flat).normalized()
		var spd := rng.randf_range(power * 0.35, power)
		st["vel"] = dir * spd
		st["t"] = rng.randf_range(0.32, 0.55)
		st["life"] = float(st["t"])
		st["hot"] = 1.0
		var snode: MeshInstance3D = st["node"]
		snode.global_position = pos + dir * 0.2
		snode.scale = Vector3.ONE
		snode.visible = true

func _grad_dark_smoke() -> Gradient:
	var g := Gradient.new()
	g.set_color(0, Color(0.09, 0.085, 0.08, 0.0))
	g.set_color(1, Color(0.18, 0.17, 0.16, 0.0))
	g.add_point(0.12, Color(0.10, 0.095, 0.09, 0.80))
	g.add_point(0.55, Color(0.19, 0.18, 0.17, 0.42))
	return g

## 残骸上的火光：橙红点光由亮到暗，几秒后熄灭
func _add_wreck_fire(node: Node3D) -> void:
	var lt := OmniLight3D.new()
	lt.light_color = Color(1.0, 0.52, 0.16)
	lt.omni_range = 7.5
	lt.light_energy = 2.8
	lt.omni_attenuation = 1.6
	lt.shadow_enabled = false
	lt.position = Vector3(0.0, 0.9, 0.0)
	node.add_child(lt)
	var tw := create_tween()
	tw.tween_property(lt, "light_energy", 0.0, 9.0).set_trans(Tween.TRANS_QUAD)
	tw.tween_callback(lt.queue_free)

## 残骸持续冒黑烟（挂在车体上，跟着残骸走）
func _add_wreck_smoke(node: Node3D) -> void:
	var p := CPUParticles3D.new()
	p.amount = 26
	p.lifetime = 3.6
	p.one_shot = false
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.55
	p.direction = Vector3.UP
	p.spread = 14.0
	p.initial_velocity_min = 1.2
	p.initial_velocity_max = 2.8
	p.gravity = Vector3(0.0, 1.0, 0.0)
	p.scale_amount_min = 1.1
	p.scale_amount_max = 2.0
	var qm := QuadMesh.new()
	qm.size = Vector2(0.9, 0.9)
	p.mesh = qm
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex_soft
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.vertex_color_use_as_albedo = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	p.material_override = m
	var grow := Curve.new()
	grow.add_point(Vector2(0.0, 0.55))
	grow.add_point(Vector2(1.0, 2.7))
	p.scale_amount_curve = grow
	p.color_ramp = _grad_dark_smoke()
	p.preprocess = 3.0      # 一炸出来就是一股成型的黑烟，不用等它慢慢攒
	p.position = Vector3(0.0, 1.15, 0.0)
	node.add_child(p)
	p.emitting = true

## 跑车撞到第 2 次超限：车头冒烟 + 一点火光，提示"即将爆炸"（还没炸）
func warn_vehicle_damage(node: Node3D) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node.has_meta("warned_smoke"):
		return
	node.set_meta("warned_smoke", true)
	# 车头一股贴地灰烟：比报废车的黑烟小，但一直冒，提醒玩家这车快炸了
	var p := CPUParticles3D.new()
	p.amount = 22
	p.lifetime = 2.4
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.40
	p.direction = Vector3.UP
	p.spread = 12.0
	p.initial_velocity_min = 0.8
	p.initial_velocity_max = 1.8
	p.gravity = Vector3(0.0, 0.9, 0.0)
	p.scale_amount_min = 0.8
	p.scale_amount_max = 1.6
	var qm := QuadMesh.new()
	qm.size = Vector2(0.8, 0.8)
	p.mesh = qm
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex_soft
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.vertex_color_use_as_albedo = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	p.material_override = m
	var grow := Curve.new()
	grow.add_point(Vector2(0.0, 0.5))
	grow.add_point(Vector2(1.0, 2.0))
	p.scale_amount_curve = grow
	var g := Gradient.new()
	g.set_color(0, Color(0.14, 0.14, 0.15, 0.0))
	g.add_point(0.10, Color(0.26, 0.26, 0.27, 0.78))
	g.add_point(0.55, Color(0.42, 0.42, 0.44, 0.34))
	g.set_color(1, Color(0.5, 0.5, 0.52, 0.0))
	p.color_ramp = g
	p.position = Vector3(0.0, 0.95, -1.25)
	var bs: Variant = node.get("body_size")
	if typeof(bs) == TYPE_VECTOR3:
		p.position.z = -float((bs as Vector3).z) * 0.28
	p.preprocess = 0.8
	node.add_child(p)
	p.emitting = true
	var lt := OmniLight3D.new()
	lt.light_color = Color(1.0, 0.46, 0.12)
	lt.omni_range = 4.2
	lt.light_energy = 1.1
	lt.omni_attenuation = 1.4
	lt.position = Vector3(0.0, 0.75, 0.0)
	lt.shadow_enabled = false
	node.add_child(lt)
	play_crash_at("heavy", node.global_position, -6.0, 1.15)

# ---------------------------------------------------------------- 火箭弹 / 手雷
func spawn_rocket(pos: Vector3, dir: Vector3, dmg := 240.0, target: Node3D = null) -> void:
	var n := Node3D.new()
	n.name = "Rocket"
	var body := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.045
	cm.bottom_radius = 0.045
	cm.height = 0.6
	cm.radial_segments = 8
	body.mesh = cm
	body.rotation.x = PI * 0.5
	body.material_override = _simple_material(Color(0.30, 0.32, 0.28), 0.55, 0.55)
	n.add_child(body)
	var tip := MeshInstance3D.new()
	var tm := CylinderMesh.new()
	tm.top_radius = 0.0
	tm.bottom_radius = 0.055
	tm.height = 0.16
	tm.radial_segments = 8
	tip.mesh = tm
	tip.rotation.x = -PI * 0.5
	tip.position = Vector3(0.0, 0.0, -0.36)
	tip.material_override = _simple_material(Color(0.45, 0.12, 0.09), 0.5, 0.4)
	n.add_child(tip)
	var flame := MeshInstance3D.new()
	var fm := SphereMesh.new()
	fm.radius = 0.10
	fm.height = 0.42
	fm.radial_segments = 8
	fm.rings = 5
	flame.mesh = fm
	flame.position = Vector3(0.0, 0.0, 0.42)
	var fmat := StandardMaterial3D.new()
	fmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fmat.albedo_color = Color(1.0, 0.78, 0.35, 0.9)
	fmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fmat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	fmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	flame.material_override = fmat
	n.add_child(flame)
	var lt := OmniLight3D.new()
	lt.light_color = Color(1.0, 0.72, 0.4)
	lt.omni_range = 9.0
	lt.light_energy = 3.4
	lt.shadow_enabled = false
	lt.position = Vector3(0.0, 0.0, 0.5)
	n.add_child(lt)
	add_child(n)
	n.global_position = pos
	var d := dir.normalized()
	if d.length() > 0.1:
		n.look_at(pos + d, Vector3.UP if absf(d.y) < 0.96 else Vector3.FORWARD)
	var p := Proj.new()
	p.node = n
	p.vel = d * 66.0
	p.fuse = 5.0
	p.kind = "rocket"
	p.dmg = dmg
	p.target = target
	projectiles.append(p)

func throw_grenade(pos: Vector3, vel: Vector3, dmg := 165.0) -> void:
	var n := Node3D.new()
	n.name = "Grenade"
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.075
	sm.height = 0.15
	sm.radial_segments = 10
	sm.rings = 6
	mi.mesh = sm
	mi.material_override = _simple_material(Color(0.22, 0.26, 0.15), 0.72)
	n.add_child(mi)
	var cap := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.03
	cm.bottom_radius = 0.036
	cm.height = 0.05
	cm.radial_segments = 8
	cap.mesh = cm
	cap.position = Vector3(0.0, 0.085, 0.0)
	cap.material_override = _simple_material(Color(0.34, 0.34, 0.36), 0.4, 0.6)
	n.add_child(cap)
	add_child(n)
	n.global_position = pos
	var p := Proj.new()
	p.node = n
	p.vel = vel
	p.fuse = 3.0
	p.kind = "grenade"
	p.dmg = dmg
	projectiles.append(p)

func _detonate(p: Proj, pos: Vector3, normal: Vector3) -> void:
	if p.kind == "rocket":
		boom_fx(pos, 1.3)
		boom_at(pos, 5.0, rng.randf_range(0.92, 1.06))
		blast_at(pos, 8.5, p.dmg, 900.0)
		# 地面被炸出焦黑坑（只有打在近似水平面上才铺）
		if normal.y > 0.72:
			_add_crater(pos + normal.normalized() * 0.02, 1.25)
	else:
		boom_fx(pos, 0.85)
		boom_at(pos, 1.5, rng.randf_range(1.0, 1.12))
		blast_at(pos, 7.0, p.dmg, 750.0)

var _crater_rng := RandomNumberGenerator.new()

## 爆炸焦痕：不规则实心多边形（半透明贴片在这套场景里渲染不出来）
func _add_crater(at: Vector3, r: float) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = _make_blob_mesh(r, 16, _crater_rng)
	mi.material_override = _simple_material(Color(0.085, 0.08, 0.075), 1.0)
	mi.position = at
	mi.rotation.y = _crater_rng.randf() * TAU
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)

func _update_projectiles(delta: float) -> void:
	if projectiles.is_empty():
		return
	var space := get_world_3d().direct_space_state
	var i := projectiles.size() - 1
	while i >= 0:
		var p: Proj = projectiles[i]
		if p.node == null or not is_instance_valid(p.node):
			projectiles.remove_at(i)
			i -= 1
			continue
		p.fuse -= delta
		var node := p.node
		# 锁定导弹：朝目标持续修正航向（追踪能力有限，太急的转弯甩得掉）
		if p.target != null and is_instance_valid(p.target):
			var tp: Vector3 = p.target.global_position + Vector3(0.0, 0.9, 0.0)
			var want: Vector3 = (tp - node.global_position).normalized() * p.vel.length()
			p.vel = p.vel.lerp(want, clampf(3.4 * delta, 0.0, 1.0))
			node.look_at(tp, Vector3.UP if absf(p.vel.normalized().y) < 0.96 else Vector3.FORWARD)
		var from := node.global_position
		var step: Vector3 = p.vel * delta
		var to := from + step

		# 直升机没有物理体，单独做球体命中
		var pr := 1.9 if p.kind == "rocket" else 0.9
		var air_hit: bool = police != null and police.has_method("proj_hit") and bool(police.proj_hit(to, pr))
		if not air_hit and story_air != null and is_instance_valid(story_air) \
				and story_air.has_method("proj_hit"):
			air_hit = bool(story_air.proj_hit(to, pr))
		if air_hit:
			node.global_position = to
			_detonate(p, to, Vector3.UP)
			node.queue_free()
			projectiles.remove_at(i)
			i -= 1
			continue

		var hit := {}
		if space != null:
			var q := PhysicsRayQueryParameters3D.create(from, to)
			q.collision_mask = 3
			var ex: Array = []
			if player_node != null:
				ex.append(player_node.get_rid())
				# 载具可能已经被剧情重置 / 复位释放：悬空引用在物理回调里
				# 取 get_rid() 会直接抛 previously freed instance
				if player_node.current_car != null \
						and is_instance_valid(player_node.current_car):
					ex.append(player_node.current_car.get_rid())
				if player_node.current_heli != null \
						and is_instance_valid(player_node.current_heli):
					ex.append(player_node.current_heli.get_rid())
			q.exclude = ex
			hit = space.intersect_ray(q)

		if not hit.is_empty():
			var hp2: Vector3 = hit["position"]
			var hn: Vector3 = hit.get("normal", Vector3.UP)
			if p.kind == "grenade" and p.vel.length() > 2.0:
				# 手雷弹跳：贴地反弹，越跳越低
				node.global_position = hp2 + hn * 0.08
				p.vel = p.vel.bounce(hn) * 0.36
				p.vel.x *= 0.82
				p.vel.z *= 0.82
				p.bounces += 1
				if p.vel.length() < 1.2:
					p.vel = Vector3.ZERO
				play_crash_at("plastic", hp2, -20.0, 1.3)
			else:
				node.global_position = hp2
				_detonate(p, hp2, hn)
				node.queue_free()
				projectiles.remove_at(i)
				i -= 1
				continue
		else:
			node.global_position = to

		if p.kind == "rocket":
			var vdir := p.vel.normalized()
			if vdir.length() > 0.1:
				node.look_at(to + vdir, Vector3.UP if absf(vdir.y) < 0.96 else Vector3.FORWARD)
		else:
			p.vel.y -= 22.0 * delta
			node.rotation.x += delta * 6.0
			node.rotation.z += delta * 4.0

		if p.fuse <= 0.0:
			_detonate(p, node.global_position, Vector3.UP)
			node.queue_free()
			projectiles.remove_at(i)
			i -= 1
			continue
		i -= 1

# ---------------------------------------------------------------- 射击：特效
func _ensure_fx() -> void:
	if not streaks.is_empty():
		return
	# 火花：细长亮条，飞出去随速度拉长、逐渐冷却变橙
	for i in 56:
		var sk := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.011, 0.011, 1.0)
		sk.mesh = bm
		var skm := StandardMaterial3D.new()
		skm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		skm.albedo_color = Color(1.0, 0.9, 0.6, 0.95)
		skm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		skm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		skm.cull_mode = BaseMaterial3D.CULL_DISABLED
		skm.disable_receive_shadows = true
		sk.material_override = skm
		sk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		sk.visible = false
		add_child(sk)
		streaks.append({"node": sk, "mat": skm, "vel": Vector3.ZERO, "t": 0.0, "life": 0.3, "hot": 0.0})



	# ---------------- 墙屑：小块碎渣，带重力落下去
	for i in 4:
		var db := CPUParticles3D.new()
		db.amount = 7
		db.lifetime = 0.62
		db.one_shot = true
		db.explosiveness = 0.9
		db.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		db.emission_sphere_radius = 0.04
		db.spread = 50.0
		db.initial_velocity_min = 1.2
		db.initial_velocity_max = 3.8
		db.gravity = Vector3(0.0, -16.0, 0.0)
		db.scale_amount_min = 0.6
		db.scale_amount_max = 1.4
		db.particle_flag_align_y = true
		var chip := BoxMesh.new()
		chip.size = Vector3(0.013, 0.006, 0.019)
		db.mesh = chip
		var dmat := StandardMaterial3D.new()
		dmat.albedo_color = Color(0.42, 0.40, 0.36)
		dmat.roughness = 1.0
		db.material_override = dmat
		db.emitting = false
		add_child(db)
		debris.append(db)

	# ---------------- 硝烟：软边贴片，边升边放大边散
	for i in 4:
		var smk := CPUParticles3D.new()
		smk.amount = 6
		smk.lifetime = 0.75
		smk.one_shot = true
		smk.explosiveness = 0.85
		smk.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		smk.emission_sphere_radius = 0.06
		smk.spread = 42.0
		smk.initial_velocity_min = 0.4
		smk.initial_velocity_max = 1.6
		smk.gravity = Vector3(0.0, 0.9, 0.0)
		smk.scale_amount_min = 0.7
		smk.scale_amount_max = 1.2
		var qm2 := QuadMesh.new()
		qm2.size = Vector2(0.24, 0.24)
		smk.mesh = qm2
		var kmat := StandardMaterial3D.new()
		kmat.albedo_texture = tex_soft
		kmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		kmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		kmat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		kmat.vertex_color_use_as_albedo = true
		kmat.cull_mode = BaseMaterial3D.CULL_DISABLED
		smk.material_override = kmat
		var grow := Curve.new()
		grow.add_point(Vector2(0.0, 0.5))
		grow.add_point(Vector2(1.0, 2.2))
		smk.scale_amount_curve = grow
		smk.color_ramp = _grad_smoke()
		smk.emitting = false
		add_child(smk)
		smoke.append(smk)

	# ---------------- 血：细条飞溅，不是一颗颗小红球
	for i in 6:
		var bp := CPUParticles3D.new()
		bp.amount = 18
		bp.lifetime = 0.55
		bp.one_shot = true
		bp.explosiveness = 0.95
		bp.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		bp.emission_sphere_radius = 0.06
		bp.spread = 65.0
		bp.initial_velocity_min = 1.5
		bp.initial_velocity_max = 5.0
		bp.gravity = Vector3(0.0, -14.0, 0.0)
		bp.scale_amount_min = 0.6
		bp.scale_amount_max = 1.5
		bp.particle_flag_align_y = true
		var bb := BoxMesh.new()
		bb.size = Vector3(0.010, 0.032, 0.010)
		bp.mesh = bb
		var bmat := StandardMaterial3D.new()
		bmat.albedo_color = Color(1.0, 1.0, 1.0)
		bmat.roughness = 0.35
		bmat.vertex_color_use_as_albedo = true
		bp.material_override = bmat
		bp.color_ramp = _grad_blood()
		bp.emitting = false
		add_child(bp)
		bloods.append(bp)

	# ---------------- 弹道曳光
	for i in 10:
		var tr := MeshInstance3D.new()
		var bm2 := BoxMesh.new()
		bm2.size = Vector3(0.012, 0.012, 1.0)
		tr.mesh = bm2
		var tm := StandardMaterial3D.new()
		tm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		tm.albedo_color = Color(1.0, 0.9, 0.66, 0.6)
		tm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		tm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		tm.cull_mode = BaseMaterial3D.CULL_DISABLED
		tr.material_override = tm
		tr.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		tr.visible = false
		add_child(tr)
		tracers.append({"node": tr, "t": 0.0, "mat": tm})

	# ---------------- 弹孔贴花
	for i in 40:
		var hq := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2(0.17, 0.17)
		hq.mesh = qm
		hq.material_override = mat_hole
		hq.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		hq.visible = false
		add_child(hq)
		holes.append(hq)

	# ---------------- 命中闪光（贴片 + 瞬时点光）
	for i in 4:
		var root := Node3D.new()
		var quad := MeshInstance3D.new()
		var qm3 := QuadMesh.new()
		qm3.size = Vector2(0.34, 0.34)
		quad.mesh = qm3
		var fmat := StandardMaterial3D.new()
		fmat.albedo_texture = tex_flash
		fmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		fmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		fmat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		fmat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		fmat.cull_mode = BaseMaterial3D.CULL_DISABLED
		quad.material_override = fmat
		quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(quad)
		var lt := OmniLight3D.new()
		lt.light_color = Color(1.0, 0.74, 0.38)
		lt.light_energy = 0.0
		lt.omni_range = 4.2
		lt.omni_attenuation = 1.8
		root.add_child(lt)
		root.visible = false
		add_child(root)
		flash_pool.append({"node": root, "mat": fmat, "light": lt, "t": 0.0})

func _grad_spark() -> Gradient:
	var g := Gradient.new()
	g.set_color(0, Color(1.0, 1.0, 0.94, 1.0))
	g.set_color(1, Color(0.55, 0.10, 0.02, 0.0))
	g.add_point(0.18, Color(1.0, 0.90, 0.48, 1.0))
	g.add_point(0.52, Color(1.0, 0.42, 0.10, 0.85))
	return g

func _grad_smoke() -> Gradient:
	var g := Gradient.new()
	g.set_color(0, Color(0.62, 0.60, 0.58, 0.0))
	g.set_color(1, Color(0.52, 0.50, 0.48, 0.0))
	g.add_point(0.15, Color(0.66, 0.64, 0.61, 0.42))
	g.add_point(0.55, Color(0.58, 0.56, 0.54, 0.22))
	return g

func _grad_blood() -> Gradient:
	var g := Gradient.new()
	g.set_color(0, Color(0.62, 0.03, 0.02, 1.0))
	g.set_color(1, Color(0.24, 0.01, 0.01, 0.0))
	g.add_point(0.45, Color(0.44, 0.02, 0.015, 0.9))
	return g

## 取一个当前没在发射的粒子节点
func _free_particle(arr: Array) -> CPUParticles3D:
	for p in arr:
		if not p.emitting:
			return p
	return arr[0]

## 命中闪光：贴片闪一下 + 点光打亮周围
func _flash_at(pos: Vector3) -> void:
	if flash_pool.is_empty():
		return
	var item: Dictionary = flash_pool[fx_i % flash_pool.size()]
	fx_i += 1
	var node: Node3D = item["node"]
	node.global_position = pos
	node.visible = true
	node.scale = Vector3.ONE * 0.5
	var mat: StandardMaterial3D = item["mat"]
	mat.albedo_color = Color(1.0, 0.96, 0.88, 1.0)
	var lt: OmniLight3D = item["light"]
	lt.light_energy = 3.6
	item["t"] = 0.09

## 弹道曳光
func tracer_fx(a: Vector3, b: Vector3) -> void:
	_ensure_fx()
	var d := b - a
	var length := d.length()
	if length < 0.4:
		return
	var item: Dictionary = tracers[fx_i % tracers.size()]
	fx_i += 1
	var node: MeshInstance3D = item["node"]
	var mat: StandardMaterial3D = item["mat"]
	node.visible = true
	node.global_position = a + d * 0.5
	node.look_at(b, Vector3.UP if absf(d.normalized().y) < 0.95 else Vector3.FORWARD)
	node.scale = Vector3(1.0, 1.0, length)
	mat.albedo_color.a = 0.85
	item["t"] = 0.055

## 一次性粒子（墙屑 / 硝烟）发射
func _particle_burst(pool: Array, pos: Vector3, dir: Vector3) -> void:
	if pool.is_empty():
		return
	var p: CPUParticles3D = _free_particle(pool)
	p.global_position = pos
	p.direction = dir
	p.emitting = false
	p.restart()
	p.emitting = true

## 从池里取一个空闲特效体；都被占用就轮替最旧的
func _fx_take(pool: Array) -> Dictionary:
	for it in pool:
		if float(it["t"]) <= 0.0:
			return it
	var it2: Dictionary = pool[fx_i % pool.size()]
	fx_i += 1
	return it2

## 打到墙 / 地面：闪光 + 火花拖尾 + 硝烟 + 弹孔
func impact_fx(pos: Vector3, normal: Vector3, soft: bool) -> void:
	_ensure_fx()
	var n := normal.normalized()
	var up_ref := Vector3.UP if absf(n.y) < 0.92 else Vector3.FORWARD
	var tangent := up_ref.cross(n).normalized()
	var bitangent := n.cross(tangent)

	# 命中闪光：贴片 + 瞬时点光打亮墙面
	_flash_at(pos + n * 0.03)
	# 火花拖尾（每帧有预算，霰弹九颗齐中也打不爆池）
	var count := 5 if soft else 12
	for i in count:
		if fx_budget <= 0:
			break
		fx_budget -= 1
		var st: Dictionary = _fx_take(streaks)
		var ang := rng.randf() * TAU
		var off := rng.randf_range(0.04, 1.0)
		var dir := (n * (1.0 - off * 0.55) + (tangent * cos(ang) + bitangent * sin(ang)) * off).normalized()
		st["vel"] = dir * rng.randf_range(2.2, 7.5)
		var snode: MeshInstance3D = st["node"]
		snode.visible = true
		snode.global_position = pos + n * 0.015 + Vector3(rng.randf_range(-0.02, 0.02), rng.randf_range(-0.02, 0.02), rng.randf_range(-0.02, 0.02))
		st["t"] = rng.randf_range(0.20, 0.42)
		st["life"] = float(st["t"])
		st["hot"] = 1.0 if rng.randf() < 0.3 else 0.0

	# 墙屑 + 硝烟
	_particle_burst(debris, pos + n * 0.03, n)
	if not soft:
		_particle_burst(smoke, pos + n * 0.07, n)

	if soft:
		return

	# 弹孔：循环复用
	var hq: MeshInstance3D = holes[0]
	for h in holes:
		if not h.visible:
			hq = h
			break
	hq.visible = true
	hq.global_position = pos + normal * 0.014
	var up := Vector3.UP if absf(normal.y) < 0.92 else Vector3.FORWARD
	hq.look_at(pos - normal * 0.5, up)
	hq.rotate_object_local(Vector3.FORWARD, rng.randf() * TAU)
	hq.scale = Vector3.ONE * rng.randf_range(0.85, 1.3)

## 血雾
func blood_fx(pos: Vector3, dir: Vector3) -> void:
	_ensure_fx()
	var bp: CPUParticles3D = bloods[0]
	for b in bloods:
		if not b.emitting:
			bp = b
			break
	bp.global_position = pos
	bp.direction = dir
	bp.emitting = false
	bp.restart()
	bp.emitting = true

## 地面血迹
func _add_blood_pool(at: Vector3) -> void:
	var y := _ground_height_at(at.x, at.z, 0.14) + 0.012
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(2.0, 2.0)
	mi.mesh = pm
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex_blood
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = Vector3(at.x, y, at.z)
	mi.rotation.y = rng.randf() * TAU
	mi.scale = Vector3.ONE * 0.2
	add_child(mi)
	blood_pools.append({"node": mi, "t": 0.0, "life": 26.0})
	if blood_pools.size() > 24:
		var old: Dictionary = blood_pools.pop_front()
		var on: Node3D = old["node"]
		on.queue_free()

func _update_fx(delta: float) -> void:
	for item in tracers:
		var t: float = float(item["t"])
		var node: MeshInstance3D = item["node"]
		if t <= 0.0:
			continue
		t -= delta
		item["t"] = t
		var tm: StandardMaterial3D = item["mat"]
		tm.albedo_color.a = clampf(t / 0.055, 0.0, 1.0)
		if t <= 0.0:
			node.visible = false

	for it2 in streaks:
		var st2: float = float(it2["t"])
		if st2 <= 0.0:
			continue
		st2 -= delta
		it2["t"] = st2
		var snode3: MeshInstance3D = it2["node"]
		if st2 <= 0.0:
			snode3.visible = false
			continue
		var vel: Vector3 = it2["vel"]
		vel.y -= 11.5 * delta
		it2["vel"] = vel
		snode3.global_position += vel * delta
		var spd := vel.length()
		if spd > 0.3:
			snode3.look_at(snode3.global_position + vel, Vector3.UP if absf(vel.normalized().y) < 0.95 else Vector3.FORWARD)
		snode3.scale = Vector3(1, 1, clampf(spd * 0.05, 0.05, 0.30))
		var k := clampf(st2 / float(it2["life"]), 0.0, 1.0)
		var skm2: StandardMaterial3D = it2["mat"]
		skm2.albedo_color = Color(1.0, 0.45 + 0.5 * k, 0.12 + 0.55 * k, clampf(k * 1.2, 0.0, 1.0))



	for fp in flash_pool:
		var ft2: float = float(fp["t"])
		if ft2 <= 0.0:
			continue
		ft2 -= delta
		fp["t"] = ft2
		var k3 := clampf(ft2 / 0.10, 0.0, 1.0)
		var fmat: StandardMaterial3D = fp["mat"]
		fmat.albedo_color.a = 0.85 * k3
		var lt2: OmniLight3D = fp["light"]
		lt2.light_energy = 3.6 * k3
		if ft2 <= 0.0:
			var fnode3: Node3D = fp["node"]
			fnode3.visible = false

	for b in blood_pools:
		var bt: float = float(b["t"]) + delta
		b["t"] = bt
		var node2: Node3D = b["node"]
		if bt < 1.2:
			node2.scale = Vector3.ONE * (0.2 + 0.8 * (bt / 1.2))
		elif bt > float(b["life"]):
			var a := clampf(1.0 - (bt - float(b["life"])) / 1.5, 0.0, 1.0)
			node2.scale = Vector3.ONE * (1.0 + (1.0 - a) * 0.3)
			var m: StandardMaterial3D = node2.material_override
			m.albedo_color.a = a
			if a <= 0.01:
				node2.visible = false


# ---------------------------------------------------------------- 池塘
func _in_pond(pos: Vector3) -> bool:
	return Vector2(pos.x - POND_X, pos.z - POND_Z).length() < POND_WATER_R

func _add_collider_cyl(radius: float, height: float, pos: Vector3) -> void:
	var cs := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = radius
	shape.height = height
	cs.shape = shape
	cs.position = pos
	statics.add_child(cs)

## 从矩形内的点 (ox,oz) 沿 (dx,dz) 打到矩形边界的距离
func _ray_to_rect(ox: float, oz: float, dx: float, dz: float,
		x0: float, x1: float, z0: float, z1: float) -> float:
	var t := 1e9
	if absf(dx) > 0.0001:
		t = minf(t, ((x1 - ox) / dx) if dx > 0.0 else ((x0 - ox) / dx))
	if absf(dz) > 0.0001:
		t = minf(t, ((z1 - oz) / dz) if dz > 0.0 else ((z0 - oz) / dz))
	return maxf(t, 0.0)

## 水平圆环网格（世界 XZ 推导 UV），法线统一朝上
func _flat_ring(nm: String, cx: float, cz: float, r0: float, r1: float, y: float,
		segs: int, mat: Material, uv_scale := 0.0227) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in segs:
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		var i0 := Vector3(cx + cos(a0) * r0, y, cz + sin(a0) * r0)
		var i1 := Vector3(cx + cos(a1) * r0, y, cz + sin(a1) * r0)
		var o0 := Vector3(cx + cos(a0) * r1, y, cz + sin(a0) * r1)
		var o1 := Vector3(cx + cos(a1) * r1, y, cz + sin(a1) * r1)
		for v in [i0, o0, o1, i0, o1, i1]:
			st.set_normal(Vector3.UP)
			st.set_uv(Vector2(v.x, v.z) * uv_scale)
			st.add_vertex(v)
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi

## 水平圆盘（三角扇），法线统一朝上
func _flat_disc(nm: String, cx: float, cz: float, r: float, y: float,
		segs: int, mat: Material) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var c := Vector3(cx, y, cz)
	for i in segs:
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		var p0 := Vector3(cx + cos(a0) * r, y, cz + sin(a0) * r)
		var p1 := Vector3(cx + cos(a1) * r, y, cz + sin(a1) * r)
		for v in [c, p0, p1]:
			st.set_normal(Vector3.UP)
			st.set_uv(Vector2(v.x, v.z) * 0.09)
			st.add_vertex(v)
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi

## 竖直圆筒面（只做侧壁，不做顶底）
func _ring_wall(nm: String, cx: float, cz: float, r: float,
		y_top: float, y_bottom: float, segs: int, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r
	cm.bottom_radius = r
	cm.height = maxf(0.01, y_top - y_bottom)
	cm.radial_segments = segs
	cm.cap_top = false
	cm.cap_bottom = false
	mi.name = nm
	mi.mesh = cm
	mi.position = Vector3(cx, (y_top + y_bottom) * 0.5, cz)
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi

## 带圆洞的草坪网格：池塘圆洞 -> 街区矩形，洞边就是池壁
func _build_pond_lawn(cx: float, cz: float) -> void:
	var px := cx + 14.0
	var pz := cz + 14.0
	var r := POND_WALL_R
	var x0 := cx - 32.0
	var x1 := cx + 32.0
	var z0 := cz - 32.0
	var z1 := cz + 32.0
	var segs := 72
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var gm: StandardMaterial3D = mat_grass.duplicate()
	gm.cull_mode = BaseMaterial3D.CULL_DISABLED
	for i in segs:
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		var c0 := Vector2(px + cos(a0) * r, pz + sin(a0) * r)
		var c1 := Vector2(px + cos(a1) * r, pz + sin(a1) * r)
		var d0 := _ray_to_rect(px, pz, cos(a0), sin(a0), x0, x1, z0, z1)
		var d1 := _ray_to_rect(px, pz, cos(a1), sin(a1), x0, x1, z0, z1)
		var s0 := Vector2(px + cos(a0) * d0, pz + sin(a0) * d0)
		var s1 := Vector2(px + cos(a1) * d1, pz + sin(a1) * d1)
		for tri in [[c0, s0, s1], [c0, s1, c1]]:
			for pt in tri:
				st.set_normal(Vector3.UP)
				st.set_uv(pt * 0.0227)
				st.add_vertex(Vector3(pt.x, PARK_GRASS_Y, pt.y))
	var mesh := st.commit()
	var mi := MeshInstance3D.new()
	mi.name = "PondLawn"
	mi.mesh = mesh
	mi.material_override = gm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	var cs := CollisionShape3D.new()
	cs.shape = mesh.create_trimesh_shape()
	statics.add_child(cs)

## 公园街区的人行道：挖掉池塘方形区 [P±10.9]²，剩下 4 块（角上由草坪补满）
func _add_sidewalk_pond(cx: float, cz: float) -> void:
	var px := POND_X
	var pz := POND_Z
	var h := 10.9
	_park_slab(cx - 35.0, cx + 35.0, cz - 35.0, pz - h)
	_park_slab(cx - 35.0, cx + 35.0, pz + h, cz + 35.0)
	_park_slab(cx - 35.0, px - h, pz - h, pz + h)
	_park_slab(px + h, cx + 35.0, pz - h, pz + h)

func _park_slab(x0: float, x1: float, z0: float, z1: float) -> void:
	if x1 - x0 < 0.05 or z1 - z0 < 0.05:
		return
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(x1 - x0, 0.14, z1 - z0)
	mi.mesh = bm
	mi.position = Vector3((x0 + x1) * 0.5, 0.07, (z0 + z1) * 0.5)
	mi.material_override = mat_sidewalk
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	_add_collider(Vector3(x1 - x0, 0.14, z1 - z0), Vector3((x0 + x1) * 0.5, 0.07, (z0 + z1) * 0.5))


# ---------------------------------------------------------------- 警察局街区
func _build_police_block(cx: float, cz: float) -> void:
	# 两侧附楼，把警察局夹在中间（往后挪 4m，给局前广场和警车留出完整进深）
	_add_box(self, Vector3(cx - 18.0, 9.0, cz - 16.0), Vector3(18.0, 18.0, 26.0),
		_facade_material(1, 18.0, 18.0), true)
	_roof(cx - 18.0, cz - 16.0, 18.0, 26.0, 18.1)
	_add_box(self, Vector3(cx + 18.0, 7.0, cz - 16.0), Vector3(18.0, 14.0, 26.0),
		_facade_material(0, 18.0, 14.0), true)
	_roof(cx + 18.0, cz - 16.0, 18.0, 26.0, 14.1)
	# 局前广场不在这里铺：人行道已经挖空（_add_sidewalk_hole），
	# 由 PoliceStation._yard() 铺同高度的地坪，避免两层地面重叠闪烁

## 地区指挥部街区 (40,360)：整块地留给指挥部主楼（可进入的两层建筑），
## 后面补两栋附楼把街区填满。做法与警局街区一致——主楼自己建，不走合批建筑。
func _build_hq_block(cx: float, cz: float) -> void:
	# 东侧附楼：把街区填满，主楼才有"在一片楼群里"的体量感
	_add_box(self, Vector3(cx + 13.0, 8.5, cz - 6.0), Vector3(28.0, 17.0, 32.0),
		_facade_material(1, 28.0, 17.0), true)
	_roof(cx + 13.0, cz - 6.0, 28.0, 32.0, 17.0)
	_add_box(self, Vector3(cx + 10.0, 5.0, cz + 24.0), Vector3(24.0, 10.0, 14.0),
		_facade_material(3, 24.0, 10.0), true)
	_roof(cx + 10.0, cz + 24.0, 24.0, 14.0, 10.0)
	# 主楼：西立面贴街（x = cx-27 = 13），门朝外环大道
	hq_building = load("res://scripts/RegionalHQBuilding.gd").new()
	hq_building.name = "RegionalHQBuilding"
	hq_building.position = Vector3(cx - 15.0, 0.14, cz - 8.0)
	add_child(hq_building)
	hq_building.setup(self)
	# 小地图轮廓（只登记数据，不再画一遍屋顶网格）
	roof_info.append({"x": cx - 15.0, "z": cz - 8.0, "w": 24.0, "d": 24.0, "top": 8.4})

func _spawn_station() -> void:
	station = load("res://scripts/PoliceStation.gd").new()
	station.name = "PoliceStation"
	station.position = Vector3(block_at(3), 0.14, block_at(2) + 10.0)
	add_child(station)
	station.setup(self)

# ---------------------------------------------------------------- 全部车辆可驾驶
## 登记一台路边 / 车流 / 警用车辆，按 F 就近上车时现场转成可驾驶车辆
func register_parked_car(node: Node3D, color: Color, police := false,
		entry: Dictionary = {}, kind := "", unit: Node = null) -> void:
	for pc in parked_cars:
		if pc["node"] == node:
			return   # 同一台车不重复登记，避免上车时出现两条记录
	var k := kind
	if k == "":
		k = str(node.get_meta("veh_kind", "sedan"))
	parked_cars.append({
		"node": node, "color": color, "police": police, "traffic": entry,
		"kind": k, "brand": int(node.get_meta("veh_brand", 0)), "unit": unit,
	})

## 注销一台静态车辆（例如警车被开走 / 炸毁）
func unregister_parked_car(node: Node3D) -> void:
	for i in range(parked_cars.size() - 1, -1, -1):
		var pc: Dictionary = parked_cars[i]
		if pc["node"] == node:
			parked_cars.remove_at(i)

## 仅供 HUD 提示：找最近能上的车，不触发车辆转换
func nearest_car_hint(pos: Vector3, radius := 6.0) -> Node:
	var best: Node = null
	var bd := INF
	for c in drivable_cars:
		if c == null or not is_instance_valid(c) or bool(c.driving):
			continue
		if bool(c.get_meta("veh_wreck", false)):
			continue
		var er = c.get("enter_range")
		var lim: float = maxf(radius, float(er) if er != null else 0.0)
		var d: float = pos.distance_to(c.global_position)
		if d < lim and d < bd:
			bd = d
			best = c
	for pc in parked_cars:
		# 先判有效再赋给 Node3D：车被炸毁后 parked_cars 里会留下悬空引用，
		# 直接写 `var n: Node3D = pc["node"]` 会每帧报 "previously freed"。
		var raw = pc["node"]
		if raw == null or not is_instance_valid(raw):
			continue
		var n: Node3D = raw
		if bool(n.get_meta("veh_wreck", false)):
			continue
		var d2: float = pos.distance_to(n.global_position)
		if d2 < radius and d2 < bd:
			bd = d2
			best = n
	return best

## 找最近可上车的车：先看已可驾驶的，再把最近的静态车转成可驾驶
func nearest_enterable_car(pos: Vector3, radius := 6.0) -> Node:
	# 两边一起比距离：不能"只要附近有台可驾驶车就直接返回"，
	# 否则站在路边车旁边按 F 会跑去开更远的那台样车。
	var best: Node = null
	var bd := INF
	for c in drivable_cars:
		if c == null or not is_instance_valid(c) or bool(c.driving):
			continue
		if bool(c.get_meta("veh_wreck", false)):
			continue
		var er = c.get("enter_range")
		var lim: float = maxf(radius, float(er) if er != null else 0.0)
		var d: float = pos.distance_to(c.global_position)
		if d < lim and d < bd:
			bd = d
			best = c
	var idx := -1
	for i in parked_cars.size():
		var pc: Dictionary = parked_cars[i]
		var n: Node3D = pc["node"]
		if n == null or not is_instance_valid(n):
			continue
		if bool(n.get_meta("veh_wreck", false)):
			continue
		var d2: float = pos.distance_to(n.global_position)
		if d2 < radius and d2 < bd:
			bd = d2
			idx = i
	# 路边车更近：现场转成可驾驶（转换后它自己就是最近的那台）
	if idx >= 0:
		var rec: Dictionary = parked_cars[idx]
		parked_cars.remove_at(idx)
		return _convert_parked(rec)
	return best

func _convert_parked(rec: Dictionary) -> Node:
	var src: Node3D = rec["node"]
	if src == null or not is_instance_valid(src):
		return null
	var entry: Dictionary = rec.get("traffic", {})
	if not entry.is_empty():
		traffic.erase(entry)
	# 桥上车流用的是自己的数组，开走前先从里面摘掉，避免每帧访问已释放的车
	var river := get_node_or_null("River")
	if river != null and river.has_method("on_car_taken"):
		river.on_car_taken(src)
	for v in vehicles.duplicate():
		if v.node == src:
			vehicles.erase(v)
			break
	var kind: String = str(rec.get("kind", "sedan"))
	var bi: int = int(rec.get("brand", 0))
	var car := CharacterBody3D.new()
	car.set_script(load("res://scripts/Car.gd"))
	car.set("veh_kind", kind)
	car.set("veh_brand", bi)
	var col2: Color = rec["color"]
	car.set("body_color", col2)
	car.position = src.global_position + Vector3(0.0, 0.05, 0.0)
	# 静态车的车头朝 +Z，可驾驶车的车头朝 -Z，转换时补 180°，车头方向不变
	car.rotation.y = src.rotation.y + PI
	add_child(car)
	drivable_cars.append(car)
	_register_vehicle(car, car, float(VehicleKit.spec(kind)["hp"]))
	# 这台车原本属于某支警察小队：通知它弃车，警察继续步战
	var u: Variant = rec.get("unit")
	if u != null and is_instance_valid(u) and u.has_method("on_car_stolen"):
		u.on_car_stolen()
	if bool(rec.get("police", false)) and player_node != null and player_node.has_method("show_toast"):
		player_node.show_toast("偷警车会被通缉", Color(1.0, 0.55, 0.4))
	src.queue_free()
	return car

## 就近可乘坐的直升机
func nearest_heli(pos: Vector3, radius := 12.0) -> Node:
	if station == null or not is_instance_valid(station):
		return null
	# 先用无类型取值 + 有效性校验，再赋给类型化变量：直升机坠毁释放后
	# station.heli 仍指向已释放实例，直接类型化赋值会抛
	# "Trying to assign invalid previously freed instance"
	var h_ref: Variant = station.get("heli")
	if h_ref == null or not (h_ref is Node) or not is_instance_valid(h_ref):
		return null
	var h: Node = h_ref
	if h.has_method("can_enter") and not bool(h.can_enter()):
		return null
	if pos.distance_to(h.global_position) < radius:
		return h
	return null

## 直升机被开走 → 警察局全体出动
func on_heli_stolen(_heli: Node) -> void:
	if station != null and is_instance_valid(station) and station.has_method("on_heli_taken"):
		station.on_heli_taken()

## 直升机机枪：用与玩家一致的命中判定
func heli_mg_shot(origin: Vector3, dir: Vector3, dmg: float) -> void:
	var r: Dictionary = trace_shot(origin, dir)
	var endp: Vector3 = r["pos"]
	tracer_fx(origin, endp)
	match str(r["kind"]):
		"ped":
			shot_ped(r["ped"], dmg, dir, origin)
			blood_fx(endp, dir)
		"cop":
			shot_cop(dmg, r.get("unit"), int(r.get("idx", -1)))
			blood_fx(endp, dir)
		"car":
			shot_car(r.get("veh"), dmg, endp)
			impact_fx(endp, r["normal"], false)
		"prop":
			shot_prop(r["prop"], dir)
			impact_fx(endp, r["normal"], true)
		"static":
			impact_fx(endp, r["normal"], false)
	if rng.randf() < 0.35:
		panic_near(origin, 26.0)

# ---------------------------------------------------------------- 行人行走 / 过马路
const PED_R := 31.5
const PED_PERI := 252.0
const PED_CROSS_SPEED := 1.7

## 走路动画 + 身体摆动（speed_now 用于步伐频率）
func _ped_swing(p: Ped, speed_now: float, delta: float) -> void:
	# VIS-10：步频与位移匹配（治"滑步"）——单周期步幅 ≈ 2×0.9m×sin(0.55)≈0.94m，
	# 周期距离 = speed×2π/ω，取 ω=speed×3.1 使周期距离≈2×0.94m，脚不打滑
	p.anim_t += delta * speed_now * 3.1
	var sw := sin(p.anim_t)
	p.hip_l.rotation.x = sw * 0.55
	p.hip_r.rotation.x = -sw * 0.55
	p.knee_l.rotation.x = maxf(0.0, -sw) * 0.9
	p.knee_r.rotation.x = maxf(0.0, sw) * 0.9
	p.torso.position.y = p.base_y + absf(cos(p.anim_t)) * 0.012
	p.torso.rotation.y = -sw * 0.06   # 躯干随步伐轻微反扭（髋部摆动的视觉补充）
	if p.panic > 0.0:
		# 听到枪声：举手乱跑
		var wave := sin(p.anim_t * 2.1) * 0.22
		p.shoulder_l.rotation.x = 0.0
		p.shoulder_r.rotation.x = 0.0
		p.shoulder_l.rotation.z = -2.25 + wave
		p.shoulder_r.rotation.z = 2.25 - wave
		p.elbow_l.rotation.x = 0.0
		p.elbow_r.rotation.x = 0.0
	else:
		p.shoulder_l.rotation.z = 0.0
		p.shoulder_r.rotation.z = 0.0
		p.shoulder_l.rotation.x = -sw * 0.4
		p.shoulder_r.rotation.x = sw * 0.4
		p.elbow_l.rotation.x = -maxf(0.0, sw) * 0.45
		p.elbow_r.rotation.x = -maxf(0.0, -sw) * 0.45

## 站在路口等车：身体朝向来车方向、手臂自然下垂、重心轻微晃动
func _ped_stand(p: Ped, delta: float) -> void:
	p.anim_t += delta * 0.9
	var b := sin(p.anim_t) * 0.04
	p.hip_l.rotation.x = b
	p.hip_r.rotation.x = -b
	p.knee_l.rotation.x = 0.02
	p.knee_r.rotation.x = 0.02
	p.shoulder_l.rotation.x = -0.05
	p.shoulder_r.rotation.x = -0.05
	p.shoulder_l.rotation.z = 0.0
	p.shoulder_r.rotation.z = 0.0
	p.elbow_l.rotation.x = -0.12
	p.elbow_r.rotation.x = -0.12
	p.torso.position.y = p.base_y + b * 0.2

func _ped_walk(p: Ped, delta: float, anim := true) -> void:
	# --- 正在横穿 ---
	if p.cross == 2:
		p.cross_t += delta / maxf(0.6, p.cross_dur)
		var t := clampf(p.cross_t, 0.0, 1.0)
		var pos := p.cross_from.lerp(p.cross_to, t)
		p.node.position = Vector3(pos.x, 0.14, pos.z)
		var dv := p.cross_to - p.cross_from
		p.node.rotation.y = atan2(dv.x, dv.z)
		if anim:
			_ped_swing(p, PED_CROSS_SPEED, delta)
		if t >= 1.0:
			p.cx = p.cross_tcx
			p.cz = p.cross_tcz
			p.bi = p.cross_tbi
			p.bj = p.cross_tbj
			p.s = p.cross_next_s
			p.cross = 0
			p.cross_cool = rng.randf_range(5.0, 15.0)
		return

	# --- 站在路口等车 ---
	if p.cross == 1:
		var mid := (p.cross_from + p.cross_to) * 0.5
		p.cross_wait += delta
		if p.cross_wait < 13.0 and _traffic_near_crossing(mid, p.cross_to - p.cross_from):
			if anim:
				_ped_stand(p, delta)
			return
		p.cross = 2
		p.cross_t = 0.0
		return

	# --- 沿人行道环线行走 ---
	var mul := 1.0
	if p.panic > 0.0:
		mul = 2.7
	p.s += p.speed * mul * delta
	var q := _ped_point(p.cx, p.cz, PED_R, p.s)
	p.node.position = Vector3(float(q["x"]), 0.14, float(q["z"]))
	p.node.rotation.y = float(q["hd"])
	if anim:
		_ped_swing(p, p.speed * mul, delta)

	# 走到街角时，有概率拐去过马路
	p.cross_cool = maxf(0.0, p.cross_cool - delta)
	if p.cross_cool <= 0.0 and p.panic <= 0.0:
		_maybe_start_crossing(p)

## 在街角尝试起一次过街；找不到可去的方向就什么也不做
func _maybe_start_crossing(p: Ped) -> void:
	var r := PED_R
	var t := fposmod(p.s, PED_PERI)
	var corners := [0.0, 2.0 * r, 4.0 * r, 6.0 * r]
	var ci := 0
	var cd := 1e9
	for k in 4:
		var d: float = absf(t - float(corners[k]))
		d = minf(d, PED_PERI - d)
		if d < cd:
			cd = d
			ci = k
	if cd > 3.6:
		return
	if rng.randf() > 0.45:
		p.cross_cool = 3.0
		return

	var lx := 0.0
	var lz := 0.0
	match ci:
		0:
			lx = -r
			lz = -r
		1:
			lx = r
			lz = -r
		2:
			lx = r
			lz = r
		_:
			lx = -r
			lz = r

	# 可走的方向（对面必须还有街区，不能走进城外）
	var opts: Array = []
	if lx > 0.0:
		if p.bi < GRID - 1:
			opts.append("+x")
	elif p.bi > 0:
		opts.append("-x")
	if lz > 0.0:
		if p.bj < GRID - 1:
			opts.append("+z")
	elif p.bj > 0:
		opts.append("-z")
	if opts.is_empty():
		p.cross_cool = 8.0
		return

	var pick: String = opts[rng.randi() % opts.size()]
	var fx := 0.0
	var fz := 0.0
	var tx := 0.0
	var tz := 0.0
	var tcx := p.cx
	var tcz := p.cz
	var tbi := p.bi
	var tbj := p.bj
	var next_s := 0.0
	match pick:
		"+x":
			fx = p.cx + r
			fz = p.cz + lz
			tx = p.cx + PITCH - r
			tz = fz
			tcx = p.cx + PITCH
			tbi = p.bi + 1
			next_s = 0.0 if lz < 0.0 else 6.0 * r
		"-x":
			fx = p.cx - r
			fz = p.cz + lz
			tx = p.cx - PITCH + r
			tz = fz
			tcx = p.cx - PITCH
			tbi = p.bi - 1
			next_s = 2.0 * r if lz < 0.0 else 4.0 * r
		"+z":
			fx = p.cx + lx
			fz = p.cz + r
			tx = fx
			tz = p.cz + PITCH - r
			tcz = p.cz + PITCH
			tbj = p.bj + 1
			next_s = 0.0 if lx < 0.0 else 2.0 * r
		_:
			fx = p.cx + lx
			fz = p.cz - r
			tx = fx
			tz = p.cz - PITCH + r
			tcz = p.cz - PITCH
			tbj = p.bj - 1
			next_s = 6.0 * r if lx < 0.0 else 4.0 * r

	var dist := Vector2(tx - fx, tz - fz).length()
	p.cross_from = Vector3(fx, 0.14, fz)
	p.cross_to = Vector3(tx, 0.14, tz)
	p.cross_dur = dist / PED_CROSS_SPEED
	p.cross_t = 0.0
	p.cross_wait = 0.0
	p.cross_tcx = tcx
	p.cross_tcz = tcz
	p.cross_tbi = tbi
	p.cross_tbj = tbj
	p.cross_next_s = next_s
	# 先站到路口边，看有没有车
	p.node.position = Vector3(fx, 0.14, fz)
	p.cross = 1

## 斑马线附近是否有车正在驶来（行人据此决定要不要等）
## 同时观察环线车流和玩家正在开的车——玩家开车过来时行人会站在路口等
func _traffic_near_crossing(mid: Vector3, dir: Vector3) -> bool:
	var d := Vector3(dir.x, 0.0, dir.z)
	if d.length_squared() < 0.0001:
		return false
	d = d.normalized()
	var perp := Vector3(d.z, 0.0, -d.x)
	for c in traffic:
		var node: Node3D = c["node"]
		if node == null:
			continue
		if _car_within(node.global_position, mid, d, perp):
			return true
	for c in drivable_cars:
		if c == null or not is_instance_valid(c):
			continue
		if not bool(c.driving):
			continue
		if _car_within(c.global_position, mid, d, perp):
			return true
	return false

func _car_within(pos: Vector3, mid: Vector3, d: Vector3, perp: Vector3) -> bool:
	var rel: Vector3 = pos - mid
	rel.y = 0.0
	return absf(rel.dot(d)) < 9.0 and absf(rel.dot(perp)) < 26.0
