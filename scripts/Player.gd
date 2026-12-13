extends CharacterBody3D
## 第一人称控制器：步行 / 飞行 / 驾驶（F）/ 商店（E）/ 持枪射击（左键）
## 初始资金 100 万，可在军火超市购买 7 种枪械，射击行人

const WALK_SPEED := 4.2    # 4.2m/s ≈ 15km/h：慢跑，和 Walk/Run 动画对得上
const RUN_SPEED := 9.6     # 9.6m/s ≈ 35km/h：冲刺
const FLY_SPEED := 30.0
const ACCEL := 14.0
const AIR_ACCEL := 3.2    # 空中的水平修正力：腾空后动量守恒，只能微调方向
const GRAVITY := 24.0
const JUMP_SPEED := 7.2   # 空格起跳初速度（约跳 1.1m，能上路缘和矮台阶）
const STEP_HEIGHT := 0.34
const ENTER_RANGE := 5.0
const START_MONEY := 1000000
const SPAWN_POS := Vector3(-80.0, 1.2, -95.0)
const MAX_HP := 100.0
const KO_FINE := 200    # 被击倒的医疗费（死亡：扣 200 + 医院复活，装备保留）

## 甩开警察所需秒数，按通缉星级查表：★1 20 秒 → ★6 180 秒（三分钟封顶）
## 星级越高，警力搜捕越久；被咬住时倒计时不会推进，脱离视线后才开始读秒。
## 注意：这个时间是"多久算甩掉"，甩掉之后整条通缉直接清零，不再逐颗掉星
const ESCAPE_TIME := [20.0, 40.0, 70.0, 100.0, 140.0, 180.0]

const Weapons = preload("res://scripts/Weapons.gd")
const VehicleKit = preload("res://scripts/VehicleKit.gd")
const CombatBalance = preload("res://scripts/CombatBalance.gd")
const S_PISTOL := preload("res://audio/gun_pistol.wav")
const S_SMG := preload("res://audio/gun_smg.wav")
const S_RIFLE := preload("res://audio/gun_rifle.wav")
const S_SHOTGUN := preload("res://audio/gun_shotgun.wav")
const S_SNIPER := preload("res://audio/gun_sniper.wav")
const S_MINIGUN := preload("res://audio/gun_minigun.wav")
const S_RPG := preload("res://audio/rocket_launch.wav")
const S_THROW := preload("res://audio/throw.wav")
const S_CLICK := preload("res://audio/click.wav")
const S_RELOAD := preload("res://audio/reload.wav")

const HUD_WALK := "WASD 移动 · Shift 疾跑 · 空格 跳跃 · C 第一/第三人称 · F 上车 · E 进店选购 · 左键射击 · R 换弹 · 1-9 换枪 · V 飞行 · M 地图"
const HUD_FLY := "飞行模式 · Space 上升 / Ctrl 下降 · WASD 平移 · V 返回步行 · M 地图"
const HUD_DRIVE := "W 加速 · S 刹车/倒车 · A D 转向 · H 喇叭 · F 下车 · M 地图"

var camera: Camera3D
var avatar: Node3D = null        # 第三人称角色模型（PlayerAvatar.gd）
var third_person := false        # T 键切换：false = 第一人称
var face_cam_t := 0.0            # 开火后短时间内身体对齐镜头（否则朝移动方向）
var cam_pivot_y := 1.52          # 第三人称绕这个高度转
var tp_dist := 3.20              # 第三人称默认距离（和平精英式越肩）
var tp_side := 0.72              # 越肩偏移（右侧）：既让准星不被身体挡，也能从背后看到枪
var cam_cur_dist := 3.20         # 实际距离（撞墙后收短）
var hud: Label
var hint: Label
var car_hint: Label
var interact_hint: Label
var col_shape: CollisionShape3D
var main_node: Node
var was_in_water := false
var water_level := -999.0
var shop: Node
var bank: Node

var pitch := 0.0
var fly_mode := false
var space_held := false    # 空格跳的边沿检测：按住不连跳，松开再按才能再跳
var current_car: Node = null
var current_heli: Node = null
var max_hp_scale := 1.0
var ui_lock := false
var map_open := false
var minimap: Control = null

# ---------------- 经济 / 库存
var money := START_MONEY
var inventory: Dictionary = {}
var current_id := ""
var kills := 0
var wanted := 0            # 通缉星级 0~5（只在有追击单元时挂着，甩掉 / 死亡立刻归零）
var wanted_cd := 0.0       # 没有被追时的兜底倒计时（到点整条通缉清零，不是逐颗掉星）
var wanted_max := 5        # 通缉上限（剧情模式可抬到 6）
var _was_chased := false   # 上一帧是否正被追击：用来抓"追击刚结束"这一刻
var story_spawn := SPAWN_POS  # 剧情模式死亡重生点（检查点锚点）
var story_mode := false      # 剧情模式标记（自由模式不受影响）
var goal_flags := {"gun": false, "kill": false, "car": false, "bridge": false}
var goal_t := 0.0
var has_driven := false
var goal_rewarded := false

# ---------------- 生命
var hp := MAX_HP
var hurt_t := 0.0    # 受伤红闪剩余时间
var calm_t := 0.0    # 距上次受伤的秒数（8 秒后缓慢回血）
var death_weapon := ""          # 倒下时手上的枪：复活后原样拿回来（装备不再掉落）
var hp_fg: ColorRect
var hurt_rect: ColorRect
var fade_rect: ColorRect
var police_label: Label
var wanted_label: Label
var goal_labels: Array = []
var goal_panel: Control = null
var quest_phone: Control = null

# ---------------- HUD
var money_label: Label
var ammo_label: Label
var weapon_label: Label
var kills_label: Label
var cash_label: Label
var cash_t := 0.0
var toast_label: Label
var object_label: Label
var crosshair: Control
var ch_parts: Array[ColorRect] = []
var hitmark: Control
var hm_parts: Array[ColorRect] = []
var scope: Control
var hud_layer: CanvasLayer

# ---------------- 武器状态
var vm_root: Node3D
var vm_gun: Node3D
var hand_root: Node3D
var vm_muzzle: Node3D
var flash_mesh: MeshInstance3D
var flash_light: OmniLight3D
var fire_cd := 0.0
var reload_t := 0.0
var recoil := 0.0
var vm_kick := 0.0
var vm_sway := Vector2.ZERO
var semi_queued := false
var aiming := false
var flash_t := 0.0
var hit_t := 0.0
var hit_head := false      # 这一枪是不是爆头（命中标记变金色、停留更久）
var toast_t := 0.0
var bob_t := 0.0
var walk_cycle := 0.0

var sfx: Array[AudioStreamPlayer] = []
var sfx_i := 0

# 手持武器摆位参数（集中放这里，方便调）
var vm_scale_override := 0.95
var vm_pos_override := Vector3(0.23, -0.11, -0.46)
var vm_model: Node3D = null      # 第一人称手臂（PlayerViewmodel.gd，复用第三人称模型）
var vm_yaw_override := 0.22
var vm_gun_z := -0.04

func _ready() -> void:
	main_node = get_parent()
	shop = main_node.get("shop")
	bank = main_node.get("bank")

	col_shape = CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	cap.height = 1.7
	col_shape.shape = cap
	col_shape.position = Vector3(0.0, 0.85, 0.0)
	add_child(col_shape)

	camera = Camera3D.new()
	camera.name = "PlayerCamera"
	camera.position = Vector3(0.0, 1.55, 0.0)
	camera.fov = 72.0
	camera.near = 0.05
	camera.far = 3000.0
	add_child(camera)
	camera.make_current()

	for i in 3:
		var ap := AudioStreamPlayer.new()
		ap.volume_db = -3.0
		add_child(ap)
		sfx.append(ap)

	_build_hud()
	_build_scope()
	_build_overlays()
	_build_viewmodel()
	_build_avatar()
	_update_hud()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

## 第三人称角色：模型全部程序化生成，默认隐藏（第一人称看不见自己）
func _build_avatar() -> void:
	avatar = load("res://scripts/PlayerAvatar.gd").new()
	avatar.name = "Avatar"
	add_child(avatar)
	avatar.call("setup")
	avatar.visible = false

# ---------------------------------------------------------------- HUD
func _build_hud() -> void:
	hud_layer = CanvasLayer.new()
	add_child(hud_layer)

	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Microsoft YaHei", "SimHei", "Noto Sans CJK SC", "sans-serif"])

	hud = Label.new()
	hud.text = HUD_WALK
	hud.position = Vector2(18.0, 16.0)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_theme_font_override("font", font)
	# VIS-13（计划 E）：操作提示占屏比降低——字号 14→13、底板更透，
	# 10 秒后自动淡到 55% 透明度（仍可读，不消失，无需新增按键）
	hud.add_theme_font_size_override("font_size", 13)
	hud.add_theme_color_override("font_color", Color(1, 1, 1, 0.92))
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.09, 0.13, 0.40)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 12.0
	sb.content_margin_right = 12.0
	sb.content_margin_top = 8.0
	sb.content_margin_bottom = 8.0
	hud.add_theme_stylebox_override("normal", sb)
	hud_layer.add_child(hud)
	# VIS-13：10 秒后淡到 55%，减少常驻遮挡
	var tw := create_tween()
	tw.tween_interval(10.0)
	tw.tween_property(hud, "modulate:a", 0.55, 1.2)

	# 右上：资金 / 击倒 / 商店距离
	var right := Panel.new()
	right.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	right.offset_left = -318.0
	right.offset_top = 16.0
	right.offset_right = -18.0
	right.offset_bottom = 200.0
	right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var rsb := StyleBoxFlat.new()
	rsb.bg_color = Color(0.05, 0.07, 0.10, 0.62)
	rsb.set_corner_radius_all(8)
	rsb.border_width_left = 3
	rsb.border_color = Color(0.72, 0.58, 0.20, 0.9)
	right.add_theme_stylebox_override("panel", rsb)
	hud_layer.add_child(right)

	var cap := Label.new()
	cap.text = "资 金"
	cap.position = Vector2(14, 8)
	cap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cap.add_theme_font_override("font", font)
	cap.add_theme_font_size_override("font_size", 12)
	cap.add_theme_color_override("font_color", Color(0.62, 0.66, 0.72))
	right.add_child(cap)

	money_label = Label.new()
	money_label.text = "¥ 1,000,000"
	money_label.position = Vector2(14, 24)
	money_label.size = Vector2(270, 32)
	money_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	money_label.add_theme_font_override("font", font)
	money_label.add_theme_font_size_override("font_size", 26)
	money_label.add_theme_color_override("font_color", Color(0.62, 1.0, 0.55))
	right.add_child(money_label)

	kills_label = Label.new()
	kills_label.text = "击倒  0"
	kills_label.position = Vector2(14, 62)
	kills_label.size = Vector2(140, 22)
	kills_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	kills_label.add_theme_font_override("font", font)
	kills_label.add_theme_font_size_override("font_size", 15)
	kills_label.add_theme_color_override("font_color", Color(1.0, 0.72, 0.66))
	right.add_child(kills_label)

	# 击杀奖励浮字（+¥ XXX，向上飘淡出）
	cash_label = Label.new()
	cash_label.text = ""
	cash_label.position = Vector2(78, 61)
	cash_label.size = Vector2(120, 24)
	cash_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cash_label.add_theme_font_override("font", font)
	cash_label.add_theme_font_size_override("font_size", 15)
	cash_label.add_theme_color_override("font_color", Color(1.0, 0.86, 0.36))
	cash_label.visible = false
	right.add_child(cash_label)

	object_label = Label.new()
	object_label.text = ""
	object_label.position = Vector2(142, 152)
	object_label.size = Vector2(158, 26)
	object_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	object_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	object_label.add_theme_font_override("font", font)
	object_label.add_theme_font_size_override("font_size", 13)
	object_label.add_theme_color_override("font_color", Color(1.0, 0.85, 0.45))
	right.add_child(object_label)

	# 生命条
	var hp_cap := Label.new()
	hp_cap.text = "生命"
	hp_cap.position = Vector2(14, 92)
	hp_cap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hp_cap.add_theme_font_override("font", font)
	hp_cap.add_theme_font_size_override("font_size", 12)
	hp_cap.add_theme_color_override("font_color", Color(0.62, 0.66, 0.72))
	right.add_child(hp_cap)

	var hp_bg := ColorRect.new()
	hp_bg.position = Vector2(14, 114)
	hp_bg.size = Vector2(272, 12)
	hp_bg.color = Color(0.12, 0.14, 0.18, 0.9)
	hp_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right.add_child(hp_bg)

	hp_fg = ColorRect.new()
	hp_fg.position = Vector2(14, 114)
	hp_fg.size = Vector2(272, 12)
	hp_fg.color = Color(0.82, 0.24, 0.19)
	hp_fg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right.add_child(hp_fg)

	# 通缉星级
	var wc := Label.new()
	wc.text = "通 缉"
	wc.position = Vector2(14, 134)
	wc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wc.add_theme_font_override("font", font)
	wc.add_theme_font_size_override("font_size", 12)
	wc.add_theme_color_override("font_color", Color(0.62, 0.66, 0.72))
	right.add_child(wc)

	wanted_label = Label.new()
	wanted_label.text = "☆☆☆☆☆"
	wanted_label.position = Vector2(12, 150)
	wanted_label.size = Vector2(280, 34)
	wanted_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wanted_label.add_theme_font_override("font", font)
	wanted_label.add_theme_font_size_override("font_size", 24)
	wanted_label.add_theme_color_override("font_color", Color(0.45, 0.47, 0.5))
	right.add_child(wanted_label)

	# 顶部追击状态提示
	police_label = Label.new()
	police_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	police_label.offset_left = -240.0
	police_label.offset_top = 18.0
	police_label.offset_right = 240.0
	police_label.offset_bottom = 44.0
	police_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	police_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	police_label.add_theme_font_override("font", font)
	police_label.add_theme_font_size_override("font_size", 17)
	police_label.add_theme_color_override("font_color", Color(1.0, 0.5, 0.42))
	police_label.visible = false
	hud_layer.add_child(police_label)

	# 左下：目标清单（新手引导）
	var gp := Panel.new()
	gp.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	gp.offset_left = 18.0
	gp.offset_top = -166.0
	gp.offset_right = 330.0
	gp.offset_bottom = -18.0
	gp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var gsb := StyleBoxFlat.new()
	# VIS-13：非活跃时降低视觉权重（底板/边线更透），进行中内容仍清晰
	gsb.bg_color = Color(0.05, 0.07, 0.10, 0.38)
	gsb.set_corner_radius_all(8)
	gsb.border_width_left = 3
	gsb.border_color = Color(0.30, 0.55, 0.78, 0.60)
	gp.add_theme_stylebox_override("panel", gsb)
	hud_layer.add_child(gp)
	goal_panel = gp

	var gcap := Label.new()
	gcap.text = "目 标"
	gcap.position = Vector2(14, 8)
	gcap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gcap.add_theme_font_override("font", font)
	gcap.add_theme_font_size_override("font_size", 12)
	gcap.add_theme_color_override("font_color", Color(0.62, 0.72, 0.82))
	gp.add_child(gcap)

	var goal_texts := ["买一把枪", "击倒一名行人", "抢一辆车开走", "开车上一次大桥"]
	for i in goal_texts.size():
		var gl := Label.new()
		gl.text = "□  " + str(goal_texts[i])
		gl.position = Vector2(14, 30 + float(i) * 26)
		gl.size = Vector2(290, 24)
		gl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		gl.add_theme_font_override("font", font)
		gl.add_theme_font_size_override("font_size", 14)
		gl.add_theme_color_override("font_color", Color(0.78, 0.80, 0.84))
		gp.add_child(gl)
		goal_labels.append(gl)

	# 右下：任务指引手机屏
	quest_phone = load("res://scripts/QuestPhone.gd").new()
	quest_phone.name = "QuestPhone"
	hud_layer.add_child(quest_phone)
	quest_phone.setup(self, main_node)

	# 右下：武器 / 弹药
	weapon_label = Label.new()
	weapon_label.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	weapon_label.offset_left = -330.0
	weapon_label.offset_top = -104.0
	weapon_label.offset_right = -26.0
	weapon_label.offset_bottom = -78.0
	weapon_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	weapon_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	weapon_label.add_theme_font_override("font", font)
	weapon_label.add_theme_font_size_override("font_size", 17)
	weapon_label.add_theme_color_override("font_color", Color(0.88, 0.9, 0.94))
	hud_layer.add_child(weapon_label)

	ammo_label = Label.new()
	ammo_label.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	ammo_label.offset_left = -330.0
	ammo_label.offset_top = -78.0
	ammo_label.offset_right = -26.0
	ammo_label.offset_bottom = -26.0
	ammo_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	ammo_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ammo_label.add_theme_font_override("font", font)
	ammo_label.add_theme_font_size_override("font_size", 42)
	ammo_label.add_theme_color_override("font_color", Color(1, 1, 1))
	hud_layer.add_child(ammo_label)

	# 准星
	crosshair = Control.new()
	crosshair.set_anchors_preset(Control.PRESET_CENTER)
	crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud_layer.add_child(crosshair)
	for i in 4:
		var t := ColorRect.new()
		t.color = Color(1, 1, 1, 0.82)
		t.mouse_filter = Control.MOUSE_FILTER_IGNORE
		crosshair.add_child(t)
		ch_parts.append(t)
	var dot := ColorRect.new()
	dot.color = Color(1, 1, 1, 0.9)
	dot.size = Vector2(2, 2)
	dot.position = Vector2(-1, -1)
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	crosshair.add_child(dot)

	# 命中标记
	hitmark = Control.new()
	hitmark.set_anchors_preset(Control.PRESET_CENTER)
	hitmark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hitmark.visible = false
	hud_layer.add_child(hitmark)
	for i in 4:
		var t2 := ColorRect.new()
		t2.color = Color(1.0, 0.35, 0.3, 0.95)
		t2.size = Vector2(10, 2)
		t2.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hitmark.add_child(t2)
		hm_parts.append(t2)

	# 交互提示
	interact_hint = Label.new()
	interact_hint.set_anchors_preset(Control.PRESET_CENTER)
	interact_hint.offset_left = -210.0
	interact_hint.offset_top = 74.0
	interact_hint.offset_right = 210.0
	interact_hint.offset_bottom = 112.0
	interact_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	interact_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	interact_hint.add_theme_font_override("font", font)
	interact_hint.add_theme_font_size_override("font_size", 19)
	interact_hint.add_theme_color_override("font_color", Color(1.0, 0.9, 0.62))
	var isb := StyleBoxFlat.new()
	isb.bg_color = Color(0.05, 0.07, 0.10, 0.7)
	isb.set_corner_radius_all(6)
	isb.content_margin_left = 14.0
	isb.content_margin_right = 14.0
	isb.content_margin_top = 6.0
	isb.content_margin_bottom = 6.0
	isb.border_width_bottom = 2
	isb.border_color = Color(0.85, 0.62, 0.22, 0.9)
	interact_hint.add_theme_stylebox_override("normal", isb)
	interact_hint.visible = false
	hud_layer.add_child(interact_hint)

	# 提示条
	toast_label = Label.new()
	toast_label.set_anchors_preset(Control.PRESET_CENTER)
	toast_label.offset_left = -320.0
	toast_label.offset_top = 150.0
	toast_label.offset_right = 320.0
	toast_label.offset_bottom = 190.0
	toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	toast_label.add_theme_font_override("font", font)
	toast_label.add_theme_font_size_override("font_size", 20)
	toast_label.add_theme_color_override("font_color", Color(0.7, 1.0, 0.7))
	toast_label.visible = false
	hud_layer.add_child(toast_label)

	# 中央提示（点击锁定鼠标）
	hint = Label.new()
	hint.text = "点击画面锁定鼠标"
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint.add_theme_font_override("font", font)
	hint.add_theme_font_size_override("font_size", 22)
	hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.95))
	hint.set_anchors_preset(Control.PRESET_CENTER)
	hint.offset_left = -160.0
	hint.offset_top = 48.0
	hint.offset_right = 160.0
	hint.offset_bottom = 88.0
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.visible = false
	hud_layer.add_child(hint)

	car_hint = Label.new()
	car_hint.text = "按 F 上车"
	car_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	car_hint.add_theme_font_override("font", font)
	car_hint.add_theme_font_size_override("font_size", 18)
	car_hint.add_theme_color_override("font_color", Color(1, 1, 0.85))
	var sb2 := StyleBoxFlat.new()
	sb2.bg_color = Color(0.06, 0.09, 0.13, 0.62)
	sb2.set_corner_radius_all(8)
	sb2.content_margin_left = 14.0
	sb2.content_margin_right = 14.0
	sb2.content_margin_top = 8.0
	sb2.content_margin_bottom = 8.0
	car_hint.add_theme_stylebox_override("normal", sb2)
	car_hint.set_anchors_preset(Control.PRESET_CENTER)
	car_hint.offset_left = -110.0
	car_hint.offset_top = 96.0
	car_hint.offset_right = 110.0
	car_hint.offset_bottom = 140.0
	car_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	car_hint.visible = false
	hud_layer.add_child(car_hint)

	# 左上角实时地图：最后加入，放大时盖住其它 HUD；点击地图/按 M 看全城
	minimap = load("res://scripts/Minimap.gd").new()
	minimap.name = "Minimap"
	hud_layer.add_child(minimap)
	minimap.call("setup", main_node, self)

# ---------------------------------------------------------------- 开镜遮罩
func _build_scope() -> void:
	scope = Control.new()
	scope.set_anchors_preset(Control.PRESET_FULL_RECT)
	scope.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scope.visible = false
	hud_layer.add_child(scope)

	var shade := ColorRect.new()
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = """
shader_type canvas_item;
void fragment() {
	vec2 uv = UV * 2.0 - 1.0;
	uv.x *= 1.7778;
	float d = length(uv);
	float edge = smoothstep(0.325, 0.332, d);
	float vign = smoothstep(0.24, 0.33, d) * 0.55;
	COLOR = vec4(0.0, 0.0, 0.0, clamp(edge + vign, 0.0, 1.0));
}
"""
	var sm := ShaderMaterial.new()
	sm.shader = sh
	shade.material = sm
	scope.add_child(shade)

	# 十字分划
	for i in 2:
		var l := ColorRect.new()
		l.color = Color(0, 0, 0, 0.9)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if i == 0:
			l.set_anchors_preset(Control.PRESET_CENTER)
			l.offset_left = -1.0
			l.offset_top = -180.0
			l.offset_right = 1.0
			l.offset_bottom = 180.0
		else:
			l.set_anchors_preset(Control.PRESET_CENTER)
			l.offset_left = -180.0
			l.offset_top = -1.0
			l.offset_right = 180.0
			l.offset_bottom = 1.0
		scope.add_child(l)
	var dot2 := ColorRect.new()
	dot2.color = Color(0.95, 0.25, 0.2, 0.95)
	dot2.set_anchors_preset(Control.PRESET_CENTER)
	dot2.offset_left = -2.0
	dot2.offset_top = -2.0
	dot2.offset_right = 2.0
	dot2.offset_bottom = 2.0
	scope.add_child(dot2)

# ---------------------------------------------------------------- 手持武器视图
func _build_viewmodel() -> void:
	vm_root = Node3D.new()
	vm_root.name = "ViewModel"
	camera.add_child(vm_root)
	vm_gun = null

	# 第一人称手臂：直接复用第三人称的 Soldier 模型（同一个人），
	# 身体落在相机后方被近裁剪面切掉，只留两条手臂和枪。
	vm_model = load("res://scripts/PlayerViewmodel.gd").new()
	vm_model.name = "FPArms"
	vm_root.add_child(vm_model)
	vm_model.call("setup")

	flash_mesh = MeshInstance3D.new()
	var qm := QuadMesh.new()
	# 枪口径约 0.021m（枪管半径 0.0105），火光贴片与枪口相当即可，别挡视野
	qm.size = Vector2(0.022, 0.022)
	flash_mesh.mesh = qm
	var fm := StandardMaterial3D.new()
	fm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fm.albedo_color = Color(1.0, 0.92, 0.55)
	fm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	fm.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	flash_mesh.material_override = fm
	flash_mesh.visible = false
	vm_root.add_child(flash_mesh)

	flash_light = OmniLight3D.new()
	flash_light.light_color = Color(1.0, 0.86, 0.55)
	flash_light.light_energy = 0.0
	flash_light.omni_range = 7.0
	vm_root.add_child(flash_light)

	# 手部材质走专用假光照 shader（unshaded），不参与场景灯光：
	# 白天 / 夜里 / 隧道里手都是一个样，也不会被近距离灯光打爆成白块。

# ---------------------------------------------------------------- 受伤 / 倒下遮罩
## 放在 hud_layer 最后，保证盖住准星与开镜遮罩
func _build_overlays() -> void:
	hurt_rect = ColorRect.new()
	hurt_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	hurt_rect.color = Color(0.72, 0.02, 0.02, 0.0)
	hurt_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud_layer.add_child(hurt_rect)

	fade_rect = ColorRect.new()
	fade_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	fade_rect.color = Color(0.0, 0.0, 0.0, 0.0)
	fade_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud_layer.add_child(fade_rect)

# ---------------------------------------------------------------- 输入
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_IN:
		if not ui_lock and not map_open:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			if hint != null:
				hint.visible = false

func _process(delta: float) -> void:
	_heal_vehicle_refs()
	_update_camera(delta)
	if hint != null:
		hint.visible = current_car == null and not ui_lock and not map_open and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED
	if car_hint != null:
		var near := _nearest_car()
		car_hint.visible = current_car == null and not ui_lock and not map_open \
			and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and near != null
		if car_hint.visible:
			car_hint.text = "按 F 上车 · " + _car_label(near)

	# 通缉：只有被追的时候才挂着星级。追击一结束（甩掉 / 警力全灭 / 直升机被击落 /
	# 被击倒）整条通缉直接清零——旧版是按星级一颗一颗地掉，★6 要再等 6 分钟才干净
	if wanted > 0:
		var chased := false
		if main_node != null:
			var pol = main_node.get("police")
			chased = pol != null and is_instance_valid(pol)
		if chased:
			# 被咬住期间星级原样挂着，计时一分不走（旧版就是这里在偷偷掉星）
			_was_chased = true
		elif _was_chased:
			# 追击刚结束这一刻：星级直接归 0
			_was_chased = false
			clear_wanted(true)
		else:
			# 没有任何追击单元却在通缉（银行警报、剧情外挂的星级）：兜底到点也整条清零。
			# cd 为 0 说明是刚读档 / 外部直接置星，先补一段完整倒计时，别一帧就清掉
			if wanted_cd <= 0.0:
				wanted_cd = escape_time()
			wanted_cd = maxf(0.0, wanted_cd - delta)
			if wanted_cd <= 0.0:
				clear_wanted(true)
	# 目标清单
	goal_t -= delta
	if goal_t <= 0.0:
		goal_t = 0.25
		_update_goals()

	# 追击状态提示
	if police_label != null:
		var pol = main_node.get("police") if main_node != null else null
		if pol != null and pol.has_method("hud_text"):
			police_label.visible = true
			police_label.text = str(pol.hud_text())
		else:
			police_label.visible = false

	# 受伤红闪 / 低血量脉动
	if hurt_rect != null:
		if hurt_t > 0.0:
			hurt_t -= delta
		var low := 0.0
		if hp > 0.0 and hp < 35.0:
			low = 0.10 + 0.05 * sin(Time.get_ticks_msec() * 0.008)
		hurt_rect.color.a = clampf(maxf(low, hurt_t * 1.4), 0.0, 0.7)

	# map_open 必须在这里一起处理：大地图是全屏 CanvasLayer，而瞄准镜遮罩
	# 是"后加入"的 Control（盖在地图之上）。_physics_process 在 map_open 时
	# 直接 return，不会去关 scope，所以只在这里兜住，开镜状态按 M 不会留下镜筒黑边。
	if ui_lock or map_open or current_car != null or current_heli != null:
		if interact_hint != null:
			interact_hint.visible = false
		if scope != null:
			scope.visible = false
		return

	_update_interact()
	_update_viewmodel(delta)

	# 准星随扩散张开（与 _fire 的弹道扩散共用 _shot_spread，两边不会各算一套）
	var wdef: Dictionary = {}
	if current_id != "":
		wdef = Weapons.get_def(current_id)
	var spread := _shot_spread(wdef)
	var gap := 5.0 + clampf(spread * 900.0, 0.0, 34.0)
	var tick_len := 7.0
	if aiming and not wdef.is_empty() and float(wdef["zoom"]) > 0.0:
		gap = 0.0
	ch_parts[0].size = Vector2(1.5, tick_len)
	ch_parts[0].position = Vector2(-0.75, -gap - tick_len)
	ch_parts[1].size = Vector2(1.5, tick_len)
	ch_parts[1].position = Vector2(-0.75, gap)
	ch_parts[2].size = Vector2(tick_len, 1.5)
	ch_parts[2].position = Vector2(-gap - tick_len, -0.75)
	ch_parts[3].size = Vector2(tick_len, 1.5)
	ch_parts[3].position = Vector2(gap, -0.75)

	# 命中标记淡出
	if hit_t > 0.0:
		hit_t -= delta
		hitmark.visible = hit_t > 0.0
		var s := 1.0 + maxf(0.0, hit_t) * 2.4
		for p in hm_parts:
			p.scale = Vector2(s, s)
			p.pivot_offset = Vector2(5, 1)

	# 提示条淡出
	if toast_t > 0.0:
		toast_t -= delta
		toast_label.modulate.a = clampf(toast_t / 0.6, 0.0, 1.0)
		if toast_t <= 0.0:
			toast_label.visible = false

	# 击杀奖励浮字：向上飘 + 淡出
	if cash_t > 0.0:
		cash_t -= delta
		cash_label.position.y = 61.0 - (1.6 - cash_t) * 16.0
		cash_label.modulate.a = clampf(cash_t / 0.7, 0.0, 1.0)
		if cash_t <= 0.0:
			cash_label.visible = false

	# 右上地标距离：军火超市 / 银行，显示离得更近的那个
	if object_label != null and not ui_lock:
		var sd: float = global_position.distance_to(shop.global_position) if shop != null else 1.0e9
		var bd: float = bank.door_global_position().distance_to(global_position) if bank != null else 1.0e9
		if bd < sd:
			object_label.text = "城市银行  %d m" % int(bd)
		else:
			object_label.text = "军火超市  %d m" % int(sd)

# ---------------------------------------------------------------- 相机（第一 / 第三人称）
## 是否必须用第一人称：开镜时回到眼睛高度，否则身体和枪会挡住镜筒
func _want_fp() -> bool:
	if not third_person:
		return true
	if aiming and current_id != "":
		var d := Weapons.get_def(current_id)
		if not d.is_empty() and float(d["zoom"]) > 0.0:
			return true
	return false

func _update_camera(delta: float) -> void:
	if camera == null:
		return
	var show_avatar: bool = third_person and not _want_fp() \
		and current_car == null and current_heli == null and not ui_lock \
		and cam_cur_dist > 1.05   # 贴墙时镜头已经怼到脸上，先把角色藏掉
	if avatar != null and is_instance_valid(avatar) and avatar.visible != show_avatar:
		avatar.visible = show_avatar
		if not show_avatar:
			avatar.call("flash_off")
	if current_car != null or current_heli != null:
		return
	var target := Vector3(0.0, 1.55, 0.0)
	if show_avatar:
		target = _tp_cam_pos(delta)
	camera.position = camera.position.lerp(target, 1.0 - exp(-16.0 * delta))
	if camera.position.distance_to(target) < 0.004:
		camera.position = target
	camera.rotation.x = pitch + recoil
	camera.rotation.y = 0.0
	camera.rotation.z = 0.0

## 第三人称机位：绕胸口高度转、越肩右偏，往后拉 tp_dist；被墙 / 车挡住就收短
func _tp_cam_pos(delta: float) -> Vector3:
	var p := pitch
	var pivot := Vector3(0.0, cam_pivot_y, 0.0)
	var dir := Vector3(tp_side, -sin(p) * tp_dist, cos(p) * tp_dist)
	var from := global_transform * pivot
	var to := global_transform * (pivot + dir)
	var q := PhysicsRayQueryParameters3D.create(from, to, 0xFFFFFFFF, [get_rid()])
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(q)
	var d := dir.length()
	if not hit.is_empty():
		d = clampf(from.distance_to(hit["position"]) - 0.22, 0.55, dir.length())
	# 撞墙立刻收，离开时慢慢放，避免镜头穿墙的瞬间闪一下
	cam_cur_dist = lerpf(cam_cur_dist, d, 1.0 - exp(-(22.0 if d < cam_cur_dist else 5.0) * delta))
	return pivot + dir * (cam_cur_dist / dir.length())

## 第三人称：身体朝向 + 动作驱动
## 身体只在「朝移动方向」与「朝镜头」之间平滑切换，绝不硬切，跑动转身才不抽。
func _update_avatar(delta: float) -> void:
	if avatar == null or not is_instance_valid(avatar) or not avatar.visible:
		return
	face_cam_t = maxf(0.0, face_cam_t - delta)
	var spd := Vector2(velocity.x, velocity.z).length()
	var yaw_target := 0.0
	if spd > 0.8 and not aiming and face_cam_t <= 0.0 and not fly_mode:
		var local := global_transform.basis.inverse() * Vector3(velocity.x, 0.0, velocity.z)
		if Vector2(local.x, local.z).length() > 0.01:
			yaw_target = atan2(-local.x, -local.z)
	avatar.rotation.y = lerp_angle(avatar.rotation.y, yaw_target, 1.0 - exp(-11.0 * delta))
	avatar.call("animate", delta, spd, is_on_floor(), velocity.y, aiming)
	# 枪口火光：第一人称走 vm_root 那套，第三人称走角色枪口
	if flash_t > 0.0:
		flash_t = maxf(0.0, flash_t - delta)
		avatar.call("flash_on", flash_t)
	else:
		avatar.call("flash_off")

func _update_interact() -> void:
	var show := false
	var txt := ""
	if shop != null and shop.is_inside():
		show = true
		txt = "按 E  选购武器"
	elif shop != null and global_position.distance_to(shop.global_position) < 14.0 and not shop.is_inside():
		show = true
		txt = "军火超市 · 从红毯大门进入"
	elif bank != null and bank.is_inside():
		show = true
		txt = "城市银行 · 营业厅"
	elif bank != null and bank.is_near_entrance(16.0) and not bank.is_inside():
		show = true
		txt = "城市银行 · 从正门进入"
	elif _heli_near():
		show = true
		txt = "按 F  驾驶直升机"
	interact_hint.visible = show
	interact_hint.text = txt if show else ""

## 是否站在可驾驶的直升机旁边
func _heli_near() -> bool:
	if current_heli != null or current_car != null:
		return false
	if main_node == null or not main_node.has_method("nearest_heli"):
		return false
	return main_node.nearest_heli(global_position, 14.0) != null

func _update_viewmodel(delta: float) -> void:
	if vm_root == null:
		return
	vm_root.visible = current_id != "" and not scope.visible and not third_person
	if not vm_root.visible:
		return

	vm_kick = lerpf(vm_kick, 0.0, 1.0 - exp(-14.0 * delta))
	vm_sway = vm_sway.lerp(Vector2.ZERO, 1.0 - exp(-7.0 * delta))

	var spd := Vector2(velocity.x, velocity.z).length()
	if is_on_floor() and spd > 0.6:
		walk_cycle += delta * (6.0 + spd * 0.7)
	bob_t = lerpf(bob_t, 1.0 if (spd > 0.6 and is_on_floor()) else 0.0, 1.0 - exp(-6.0 * delta))

	var bob_x := sin(walk_cycle) * 0.012 * bob_t
	var bob_y := absf(cos(walk_cycle)) * 0.010 * bob_t
	var zoom_off := 0.0
	if aiming:
		zoom_off = 0.09
	# 枪和手臂都在 vm_root 里，晃动只作用在 vm_root 上，两者不会脱节
	vm_root.position = Vector3(
		bob_x + vm_sway.x - zoom_off * 0.9,
		bob_y + vm_sway.y + zoom_off * 0.35,
		vm_kick * 0.07
	)
	vm_root.rotation.x = vm_kick * 0.10 + bob_y * 0.6
	vm_root.rotation.y = 0.0
	vm_root.rotation.z = vm_sway.x * 1.6

	if flash_t > 0.0:
		flash_t -= delta
		flash_mesh.visible = true
		flash_mesh.rotation.z = randf() * TAU
		var k := clampf(flash_t / 0.055, 0.0, 1.0)
		flash_mesh.scale = Vector3.ONE * (0.7 + k * 0.8)
		flash_light.light_energy = k * 3.2
	else:
		flash_mesh.visible = false
		flash_light.light_energy = 0.0

func _input(event: InputEvent) -> void:
	if ui_lock:
		return
	if map_open:
		return
	if shop != null and shop.is_open:
		return
	# 开车时 Player 的 _input 是关掉的（_enter_car 里 set_process_input(false)），
	# 驾驶视角改由 Car._input 自己接鼠标事件。
	if current_car != null:
		return

	var mm := event as InputEventMouseMotion
	if mm != null:
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			var sens := 0.0025 * (0.38 if scope.visible else 1.0)
			rotate_y(-mm.relative.x * sens)
			pitch = clampf(pitch - mm.relative.y * sens, -1.45, 1.45)
			camera.rotation.x = pitch + recoil
			vm_sway += Vector2(-mm.relative.x, mm.relative.y) * 0.00035
			vm_sway.x = clampf(vm_sway.x, -0.02, 0.02)
			vm_sway.y = clampf(vm_sway.y, -0.02, 0.02)
		return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed:
			# 鼠标可见时点小地图：把事件让给 HUD，不要顺手把鼠标重新锁回去
			if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED \
					and minimap != null and minimap.has_method("is_map_point") \
					and minimap.is_map_point(mb.position):
				return
			if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
				return
			if mb.button_index == MOUSE_BUTTON_LEFT:
				semi_queued = true
			elif mb.button_index == MOUSE_BUTTON_RIGHT:
				var d := Weapons.get_def(current_id)
				if not d.is_empty() and float(d["zoom"]) > 0.0:
					aiming = true
		else:
			if mb.button_index == MOUSE_BUTTON_RIGHT:
				aiming = false
		return

	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_ESCAPE:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
				aiming = false
			KEY_V:
				fly_mode = not fly_mode
				hud.text = HUD_FLY if fly_mode else HUD_WALK
			KEY_C:
				third_person = not third_person
				aiming = false
				if scope != null:
					scope.visible = false
				camera.fov = 72.0
				cam_cur_dist = tp_dist
				show_toast("第三人称视角" if third_person else "第一人称视角",
					Color(0.72, 0.86, 1.0))
			KEY_F:
				_try_enter_car()
			KEY_H:
				# 警笛：只有警车能开，开了全城车辆靠边让行
				if current_car != null and is_instance_valid(current_car) \
						and current_car.has_method("toggle_siren"):
					current_car.call("toggle_siren")
					if bool(current_car.get("siren_on")):
						show_toast("警笛开启 · 全城车辆避让", Color(1.0, 0.55, 0.45))
					else:
						show_toast("警笛关闭", Color(0.75, 0.82, 0.9))
			KEY_E:
				if shop != null and shop.is_inside():
					aiming = false
					semi_queued = false
					shop.open_shop()
					# 同一个 E 事件别再传给商店，否则开了立刻又被判成"关闭"
					get_viewport().set_input_as_handled()
			KEY_R:
				_start_reload()
			KEY_X:
				_equip("")
			_:
				var kc: int = event.keycode
				if kc >= KEY_1 and kc <= KEY_9:
					var idx := kc - KEY_1
					var list := Weapons.all()
					if idx < list.size():
						_equip(str(list[idx]["id"]))

## 给 Player / Car 的鼠标点击判断：这个屏幕点是否落在左上角小地图上
func is_map_point(pos: Vector2) -> bool:
	return minimap != null and is_instance_valid(minimap) \
		and minimap.has_method("is_map_point") and minimap.is_map_point(pos)

## 小地图用：当前实际位置与朝向（开车时用车的位置/车头）
func map_pose() -> Dictionary:
	var n: Node3D = self
	if current_car != null and is_instance_valid(current_car) and current_car is Node3D:
		n = current_car as Node3D
	elif current_heli != null and is_instance_valid(current_heli) and current_heli is Node3D:
		n = current_heli as Node3D
	var f := -n.global_transform.basis.z
	return {
		"pos2": Vector2(n.global_position.x, n.global_position.z),
		"dir": Vector2(f.x, f.z),
		"in_car": n != self,
	}

func _nearest_car() -> Node:
	if main_node == null:
		return null
	# 优先用主场景的提示查询：包已经转换的可驾驶车和还没转换的路边车，
	# 这样站在任何一台车旁边都能看到"按 F 上车"，而不是先上车才发现上不去
	if main_node.has_method("nearest_car_hint"):
		return main_node.nearest_car_hint(global_position, ENTER_RANGE)
	var cars: Array = main_node.get("drivable_cars")
	if cars == null:
		return null
	var best: Node = null
	var best_d := ENTER_RANGE
	for c in cars:
		var d: float = global_position.distance_to(c.global_position)
		if d < best_d:
			best_d = d
			best = c
	return best

## 车上 HUD 用的车型名：可驾驶车读脚本变量，静态车读节点 meta
func _car_label(n: Node) -> String:
	if n == null or not is_instance_valid(n):
		return "车辆"
	if n.get("vehicle_label") != null:
		return str(n.get("vehicle_label"))
	var kind := ""
	if n.has_meta("veh_kind"):
		kind = str(n.get_meta("veh_kind"))
	elif n.get("veh_kind") != null:
		kind = str(n.get("veh_kind"))
	if kind == "":
		var sp = n.get_script()
		if sp != null and str(sp.resource_path).ends_with("Yacht.gd"):
			return "游艇"
		return "车辆"
	var bi := 0
	if n.has_meta("veh_brand"):
		bi = int(n.get_meta("veh_brand"))
	elif n.get("veh_brand") != null:
		bi = int(n.get("veh_brand"))
	return VehicleKit.display_name(kind, bi)

func _try_enter_car() -> void:
	# 先看能不能上直升机（警察局楼顶）
	var h: Node = null
	if main_node != null and main_node.has_method("nearest_heli"):
		h = main_node.nearest_heli(global_position, 12.0)
	if h != null:
		_enter_heli(h)
		return
	var car := _nearest_car()
	# 路边静态车要走一次"现场转成可驾驶"的流程
	if (car == null or not car.has_method("enter")) and main_node != null \
			and main_node.has_method("nearest_enterable_car"):
		car = main_node.nearest_enterable_car(global_position, ENTER_RANGE)
	if car == null or not car.has_method("enter"):
		return
	_enter_car(car)

func _enter_car(car: Node) -> void:
	current_car = car
	has_driven = true
	visible = false
	set_physics_process(false)
	set_process_input(false)
	col_shape.set_deferred("disabled", true)
	velocity = Vector3.ZERO
	aiming = false
	if vm_root != null:
		vm_root.visible = false
	if scope != null:
		scope.visible = false
	camera.fov = 72.0
	car.enter(self)
	camera.current = false
	var label := _car_label(car)
	if car.get("enter_hud_text") != null:
		hud.text = str(car.get("enter_hud_text"))
	if str(car.get("veh_kind")) == "police":
		show_toast("警用车 · 按 H 开启警笛", Color(0.55, 0.75, 1.0))
	else:
		hud.text = "%s · W 加速 · S 刹车/倒车 · A D 转向 · H 喇叭 · F 下车" % label
	car_hint.visible = false
	hint.visible = false
	interact_hint.visible = false

func _enter_heli(h: Node) -> void:
	current_heli = h
	visible = false
	set_physics_process(false)
	set_process_input(false)
	col_shape.set_deferred("disabled", true)
	velocity = Vector3.ZERO
	aiming = false
	if vm_root != null:
		vm_root.visible = false
	if scope != null:
		scope.visible = false
	camera.fov = 72.0
	h.enter(self)
	camera.current = false
	hud.text = "直升机 · W/S 前后 · A/D 横移 · Space/Ctrl 升降 · 左键机枪 · 右键导弹 · F 下机"
	car_hint.visible = false
	hint.visible = false
	interact_hint.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func on_heli_exit() -> void:
	current_heli = null
	visible = true
	set_physics_process(true)
	set_process_input(true)
	col_shape.set_deferred("disabled", false)
	velocity = Vector3.ZERO
	set_hp_scale(1.0)
	camera.make_current()
	hud.text = HUD_WALK

## 上车改变生命上限：直升机 ×5（直接满血）、吉普车 ×2（按比例换算）
## keep_ratio = true 时不白送满血，只把当前血量按比例放大
func set_hp_scale(mult: float, keep_ratio := false) -> void:
	var old_max := MAX_HP * max_hp_scale
	max_hp_scale = maxf(1.0, mult)
	var new_max := MAX_HP * max_hp_scale
	if keep_ratio and old_max > 0.0:
		hp = clampf(hp / old_max * new_max, 1.0, new_max)
	else:
		hp = new_max
	_update_hp_bar()

## 警笛上报：驾驶警车且开着警笛时，把状态同步给交通系统（车辆靠边避让）
func _sync_siren_to_traffic() -> void:
	if main_node == null:
		return
	var ct = main_node.get("city_traffic")
	if ct == null or not ct.has_method("set_siren"):
		return
	var on := false
	var sp := Vector3.ZERO
	var src: Node3D = null
	if current_car != null and is_instance_valid(current_car):
		if bool(current_car.get("siren_on")):
			on = true
			src = current_car as Node3D
			if src != null:
				sp = src.global_position
	ct.call("set_siren", on, sp, src)


func exit_from_car(car: Node) -> void:
	# 下车自动关警笛（否则空车长鸣）
	if car != null and is_instance_valid(car) and car.has_method("toggle_siren"):
		if bool(car.get("siren_on")):
			car.call("toggle_siren")
	current_car = null
	var inherit := Vector3.ZERO
	if car is Node3D:
		var cn := car as Node3D
		var spd = car.get("speed")
		if spd != null:
			inherit = -cn.global_transform.basis.z * float(spd)
		var pv = car.get("push_vel")
		if pv != null:
			inherit += pv as Vector3
	# 限幅：从飞机上跳下来不该被甩出地图（30m/s 已经很快了）
	if inherit.length() > 30.0:
		inherit = inherit.normalized() * 30.0
	if car.has_method("exit_pos"):
		global_position = car.exit_pos()
	else:
		var side: Vector3 = car.global_transform.basis.x * 2.5
		global_position = car.global_position + side + Vector3(0.0, 0.3, 0.0)
	# 惯性：从行驶中的车跳下来，人会带着车速继续走，不会被地面瞬间"刹住"
	var hop := clampf(inherit.length() * 0.10, 0.0, 2.2)
	velocity = Vector3(inherit.x * 0.9, hop, inherit.z * 0.9)
	visible = true
	set_physics_process(true)
	set_process_input(true)
	col_shape.set_deferred("disabled", false)
	camera.make_current()
	car.leave()
	set_hp_scale(1.0)
	hud.text = HUD_WALK


# ---------------------------------------------------------------- 武器 / 经济
func has_weapon(id: String) -> bool:
	return inventory.has(id)

func give_weapon(id: String) -> void:
	var d := Weapons.get_def(id)
	if d.is_empty():
		return
	var fresh := not inventory.has(id)
	if fresh:
		inventory[id] = {"mag": int(d["mag"]), "ammo": int(d["start_ammo"])}
	_equip(id)
	_update_hud()
	# 剧情事件：取得新武器（autoload 直接按类名访问）
	GameEventBus.weapon_acquired.emit(id, "player")

func add_ammo(id: String, n: int) -> void:
	if inventory.has(id):
		inventory[id]["ammo"] = int(inventory[id]["ammo"]) + n
		_update_hud()

func spend(n: int) -> void:
	money = maxi(0, money - n)
	_update_hud()

func _equip(id: String) -> void:
	if id != "" and not inventory.has(id):
		return
	current_id = id
	reload_t = 0.0
	fire_cd = 0.0
	semi_queued = false
	aiming = false
	recoil = 0.0
	vm_kick = 0.0
	if scope != null:
		scope.visible = false
		camera.fov = 72.0
	_rebuild_gun_model()
	if avatar != null and is_instance_valid(avatar):
		avatar.call("set_weapon", id)
	_update_hud()

func _rebuild_gun_model() -> void:
	if vm_gun != null:
		vm_gun.queue_free()
		vm_gun = null
	if flash_mesh != null:
		flash_mesh.position = Vector3(0, -0.1, -0.6)
	if current_id == "":
		if vm_model != null:
			vm_model.call("hold", null, Vector3.ZERO, null)   # 收枪：手臂复位
		return
	var d := Weapons.get_def(current_id)
	var kind := str(d["kind"])
	# 每类枪的握持位置不同：手枪短，往画面中间靠一些。
	# 加了持枪手之后整体上抬 ~7cm、后撤 ~8cm、内收 ~5cm：
	# 否则握把与两只手都贴在画面下缘 / 右缘外面，看不到"手握枪"。
	match kind:
		"pistol", "pistol_sd":
			vm_pos_override = Vector3(0.115, -0.090, -0.420)
			vm_yaw_override = 0.10
			vm_scale_override = 1.05
		"smg":
			vm_pos_override = Vector3(0.110, -0.115, -0.435)
			vm_yaw_override = 0.12
			vm_scale_override = 0.90
		"minigun":
			vm_pos_override = Vector3(0.120, -0.145, -0.470)
			vm_yaw_override = 0.14
			vm_scale_override = 0.62
		"shotgun":
			vm_pos_override = Vector3(0.110, -0.115, -0.440)
			vm_yaw_override = 0.14
			vm_scale_override = 0.78
		"rifle":
			vm_pos_override = Vector3(0.110, -0.115, -0.440)
			vm_yaw_override = 0.14
			vm_scale_override = 0.80
		"sniper":
			vm_pos_override = Vector3(0.115, -0.120, -0.450)
			vm_yaw_override = 0.12
			vm_scale_override = 0.78
		"rpg":
			# 肩扛：炮管压在画面右侧偏下，弹头指向准星
			vm_pos_override = Vector3(0.110, -0.130, -0.410)
			vm_yaw_override = 0.10
			vm_scale_override = 0.50
		"grenade":
			vm_pos_override = Vector3(0.060, -0.045, -0.320)
			vm_yaw_override = 0.12
			vm_scale_override = 0.58
		_:
			vm_pos_override = Vector3(0.230, -0.110, -0.460)
			vm_yaw_override = 0.12
			vm_scale_override = 0.90
	vm_gun = Weapons.build_model(kind, vm_scale_override)
	# 第一人称把枪托藏掉：枪托在机匣后面 30cm，正好怼在镜头前 10cm，
	# 不藏的话半个屏幕都是枪身（CF 这类游戏的第一人称也是没有枪托的）。
	for c in vm_gun.get_children():
		if c is MeshInstance3D and (c as MeshInstance3D).position.z > 0.10:
			(c as MeshInstance3D).visible = false
	vm_gun.position = vm_pos_override + Vector3(0, 0, vm_gun_z)
	vm_gun.rotation = Vector3(0.030, vm_yaw_override, -0.020)
	vm_root.add_child(vm_gun)
	var mz: Vector3 = vm_gun.transform * Weapons.muzzle_local(kind)
	flash_mesh.position = mz
	flash_light.position = mz + Vector3(0, 0, -0.04)
	# 第一人称手臂跟着这把枪摆（同一个 Soldier 模型，和第三人称是同一个人）
	if vm_model != null:
		var h: Dictionary = Weapons.hands(kind)
		var sup = h["support"]
		if sup != null:
			sup = (sup as Vector3) + Vector3(0.0, -0.006, 0.012)
		vm_model.call("hold", vm_gun, h["grip"], sup)

func _start_reload() -> void:
	if current_id == "" or reload_t > 0.0:
		return
	var d0 := Weapons.get_def(current_id)
	if str(d0["kind"]) == "grenade":
		return    # 手雷没有弹匣，直接扔
	var slot: Dictionary = inventory[current_id]
	if int(slot["mag"]) >= int(d0["mag"]) or int(slot["ammo"]) <= 0:
		return
	reload_t = 1.5 if str(d0["kind"]) == "rpg" else 0.85
	_play(S_RELOAD, 0.0)

func _finish_reload() -> void:
	var d := Weapons.get_def(current_id)
	var slot: Dictionary = inventory[current_id]
	var need := int(d["mag"]) - int(slot["mag"])
	var take := mini(need, int(slot["ammo"]))
	slot["mag"] = int(slot["mag"]) + take
	slot["ammo"] = int(slot["ammo"]) - take
	_update_hud()

func _play(stream: AudioStream, pitch := 0.0) -> void:
	if sfx.is_empty():
		return
	var p := sfx[sfx_i % sfx.size()]
	sfx_i += 1
	p.stream = stream
	p.pitch_scale = 1.0 + randf_range(-pitch, pitch)
	p.play()

func _gun_sound(kind: String) -> AudioStream:
	match kind:
		"pistol", "pistol_sd":
			return S_PISTOL
		"smg":
			return S_SMG
		"rifle":
			return S_RIFLE
		"shotgun":
			return S_SHOTGUN
		"sniper":
			return S_SNIPER
		"minigun":
			return S_MINIGUN
		"rpg":
			return S_RPG
		"throw", "grenade":
			return S_THROW
	return S_PISTOL

## 弹道扩散系数：准星张开（_process）与实际弹道（_fire）共用这一份。
## 之前两边各写一套常数（准星 0.35/0.12、弹道 0.4/0.10），
## 开镜和移动时准星框的大小和真实散布对不上。
func _shot_spread(d: Dictionary) -> float:
	if d.is_empty():
		return 0.0
	var s := float(d["spread"]) * (0.4 if aiming else 1.0)
	var spd := Vector2(velocity.x, velocity.z).length()
	if spd > 1.0:
		s *= 1.0 + spd * 0.10
	return s

func _fire(d: Dictionary) -> void:
	var kind := str(d["kind"])
	var slot: Dictionary = inventory[current_id]
	hit_head = false

	# ---------------- 手雷：消耗备弹，抛出真实投掷物（3 秒引信）
	if kind == "grenade":
		if int(slot["ammo"]) <= 0:
			fire_cd = 0.5
			_play(S_CLICK)
			return
		slot["ammo"] = int(slot["ammo"]) - 1
		fire_cd = float(d["interval"])
		vm_kick = 1.0
		recoil += 0.014
		var cb := camera.global_transform.basis
		var cfwd := -cb.z
		var hand := camera.global_position + cfwd * 0.45 + cb.x * 0.18 - cb.y * 0.10
		if third_person and avatar != null and avatar.visible:
			hand = avatar.call("muzzle_global")
		var vel := cfwd * 15.0 + Vector3.UP * 4.6 + Vector3(velocity.x, 0.0, velocity.z) * 0.5
		main_node.throw_grenade(hand, vel, float(d["damage"]))
		_play(S_THROW, 0.06)
		main_node.panic_near(global_position, 14.0)
		_update_hud()
		return

	if int(slot["mag"]) <= 0:
		fire_cd = 0.35
		_play(S_CLICK)
		if int(slot["ammo"]) > 0:
			_start_reload()
		return

	slot["mag"] = int(slot["mag"]) - 1
	fire_cd = float(d["interval"])
	vm_kick = 1.0
	flash_t = 0.055
	recoil += float(d["recoil"]) * (0.55 if aiming else 1.0)
	_play(_gun_sound(kind), 0.06)
	face_cam_t = 1.4
	if avatar != null and is_instance_valid(avatar):
		avatar.call("kick")

	var spread := _shot_spread(d)
	var origin: Vector3 = camera.global_position
	var basis := camera.global_transform.basis
	var fwd := -basis.z
	var right := basis.x
	var up := basis.y
	# 第三人称：镜头在身后三米，弹道要从角色身前出膛，
	# 否则贴着墙开火会「从背后的墙里打出去」
	var tp_muzzle := Vector3.INF
	if third_person and avatar != null and is_instance_valid(avatar) and avatar.visible:
		tp_muzzle = avatar.call("muzzle_global")
		var chest := global_position + Vector3(0.0, 1.35, 0.0)
		origin += fwd * maxf((chest - origin).dot(fwd) + 0.45, 0.0)

	# ---------------- 火箭弹：发射真实飞行体，命中爆炸
	if kind == "rpg":
		# 起点跟着枪口走（第三人称），否则火箭会在角色身前 1 米凭空出现
		var rs := origin + fwd * 0.9
		if tp_muzzle != Vector3.INF:
			rs = tp_muzzle + fwd * 0.55
		main_node.spawn_rocket(rs, fwd, float(d["damage"]))
		main_node.play_crash_at("launch", origin, -6.0, randf_range(0.95, 1.05))
		main_node.panic_near(global_position, 40.0)
		_update_hud()
		return

	var hit_any := false
	for i in int(d["pellets"]):
		var dir := (fwd + right * randf_range(-spread, spread) + up * randf_range(-spread, spread)).normalized()
		var r: Dictionary = main_node.trace_shot(origin, dir)
		var endp: Vector3 = r["pos"]
		# 曳光弹从枪口画出去（第三人称）：判定仍走镜头轴，保证准星打哪儿中哪儿，
		# 只是把"子弹从胸口凭空冒出来"改成了从枪口出膛
		var tstart: Vector3 = origin + fwd * 0.45
		if tp_muzzle != Vector3.INF:
			tstart = tp_muzzle
		_tracer(tstart, endp)
		match str(r["kind"]):
			"ped":
				# 部位倍率：头 3.2× / 身 1.0× / 腿 0.55×（由 HitBody 按命中高度给出）
				var pm := float(r.get("mul", 1.0))
				var killed: bool = main_node.shot_ped(r["ped"], float(d["damage"]) * pm,
					dir, global_position)
				main_node.blood_fx(endp, dir)
				hit_any = true
				if pm > 2.0:
					hit_head = true
				if killed:
					kills += 1
					_update_hud()
					reward_kill()
			"cop":
				var cm := float(r.get("mul", 1.0))
				var cop_down: bool = main_node.shot_cop(float(d["damage"]) * cm,
					r.get("unit"), int(r.get("idx", -1)))
				main_node.blood_fx(endp, dir)
				hit_any = true
				if cm > 2.0:
					hit_head = true
				if cop_down:
					kills += 1
					_update_hud()
					reward_kill()
			"car":
				main_node.shot_car(r.get("veh"), float(d["damage"]), endp)
				main_node.impact_fx(endp, r["normal"], false)
				hit_any = true
			"prop":
				main_node.shot_prop(r["prop"], dir)
				main_node.impact_fx(endp, r["normal"], true)
			"static":
				main_node.impact_fx(endp, r["normal"], false)
	if hit_any:
		_mark_hit(hit_head)

	# 惊动附近行人
	main_node.panic_near(global_position, float(d["noise"]))

	_update_hud()

func _tracer(a: Vector3, b: Vector3) -> void:
	if main_node != null:
		main_node.tracer_fx(a, b)

## 命中标记：普通命中红色短闪，爆头金色长闪（部位判定见 HitBody）
func _mark_hit(head: bool) -> void:
	hit_t = 0.30 if head else 0.18
	var c := Color(1.0, 0.86, 0.35, 0.98) if head else Color(1.0, 0.35, 0.3, 0.95)
	for p in hm_parts:
		p.color = c
	if hitmark != null:
		hitmark.visible = true

# ---------------------------------------------------------------- 主循环
func _physics_process(delta: float) -> void:
	_heal_vehicle_refs()
	# 警笛同步给交通系统：开车时每帧上报（H 键在 _input 里切换）
	_sync_siren_to_traffic()
	if ui_lock or map_open:
		space_held = false
		return
	# 脱离战斗 8 秒后缓慢回血
	calm_t += delta
	if hp > 0.0 and hp < MAX_HP * max_hp_scale and calm_t > 8.0:
		hp = minf(MAX_HP * max_hp_scale, hp + 5.0 * delta)
		_update_hp_bar()
	var dir := Vector3.ZERO
	if Input.is_physical_key_pressed(KEY_W):
		dir -= transform.basis.z
	if Input.is_physical_key_pressed(KEY_S):
		dir += transform.basis.z
	if Input.is_physical_key_pressed(KEY_A):
		dir -= transform.basis.x
	if Input.is_physical_key_pressed(KEY_D):
		dir += transform.basis.x
	dir.y = 0.0
	if dir.length_squared() > 0.0:
		dir = dir.normalized()

	var in_water := _in_pond_water()
	var speed := WALK_SPEED
	if fly_mode:
		speed = FLY_SPEED
	elif in_water:
		speed = SWIM_SPEED
	elif Input.is_physical_key_pressed(KEY_SHIFT):
		speed = RUN_SPEED
	if aiming:
		speed *= 0.55

	var target := dir * speed
	# 惯性定律：脚离地后水平动量守恒——只有很小的空中修正力，
	# 不能像站着那样瞬间改向/急停（跳出去多快就飞多远）
	var airborne := not is_on_floor() and not fly_mode and not in_water
	var rate := AIR_ACCEL if airborne else ACCEL * speed
	velocity.x = move_toward(velocity.x, target.x, rate * delta)
	velocity.z = move_toward(velocity.z, target.z, rate * delta)

	if fly_mode:
		var vy := 0.0
		if Input.is_physical_key_pressed(KEY_SPACE):
			vy += speed
		if Input.is_physical_key_pressed(KEY_CTRL):
			vy -= speed
		velocity.y = move_toward(velocity.y, vy, ACCEL * speed * delta)
	elif in_water:
		# 浮力（阿基米德）：弹簧式浮到眼睛刚好露出水面的深度
		var float_y := water_level - 1.05
		var spring := clampf((float_y - position.y) * 5.0, -2.2, 2.6)
		velocity.y = move_toward(velocity.y, spring, 14.0 * delta)
		# 水底
		if position.y < water_level - 2.2:
			position.y = water_level - 2.2
			velocity.y = maxf(velocity.y, 0.0)
	else:
		velocity.y -= GRAVITY * delta
		if is_on_floor() and velocity.y < 0.0:
			velocity.y = -0.5
		# 空格跳跃：落地才能起跳；按住空格不连跳，松开再按才再跳
		var sp_down := Input.is_physical_key_pressed(KEY_SPACE)
		if sp_down and not space_held and is_on_floor():
			velocity.y = JUMP_SPEED
		space_held = sp_down

	move_and_slide()
	if not in_water:
		_try_step()
	_push_out_of_pedestrians()
	_push_out_of_props()

	# 游泳：贴着岸边往外游就撑上岸（池塘 / 环城河）
	if in_water and current_car == null and not _in_pond_circle():
		_try_exit_river(dir)
	elif in_water and current_car == null:
		var to_c := Vector2(position.x - POND_X, position.z - POND_Z)
		if to_c.length() > POND_MANTLE and dir.length_squared() > 0.0 \
				and Vector2(dir.x, dir.z).dot(to_c.normalized()) > 0.4:
			var out_dir := to_c.normalized()
			global_position = Vector3(POND_X + out_dir.x * 11.75, POND_LAND_Y, POND_Z + out_dir.y * 11.75)
			velocity = Vector3.ZERO
		elif to_c.length() > POND_EDGE:
			to_c = to_c.normalized() * POND_EDGE
			position.x = POND_X + to_c.x
			position.z = POND_Z + to_c.y
	# 入水声
	if in_water and not was_in_water and main_node != null and main_node.has_method("play_crash_at"):
		main_node.play_crash_at("splash", global_position, -8.0, randf_range(0.95, 1.1))
	was_in_water = in_water

	position.x = clampf(position.x, -1400.0, 1400.0)
	position.z = clampf(position.z, -1400.0, 1400.0)

	_update_avatar(delta)

	# 视野：疾跑拉远，开镜拉近
	var zoom := 0.0
	if not current_id.is_empty():
		zoom = float(Weapons.get_def(current_id)["zoom"])
	var target_fov := 72.0
	if Input.is_physical_key_pressed(KEY_SHIFT) and not fly_mode and dir.length_squared() > 0.0 and not aiming:
		target_fov = 78.0
	if aiming and zoom > 0.0:
		target_fov = 72.0 / zoom
	if absf(camera.fov - target_fov) > 0.05:
		camera.fov = lerpf(camera.fov, target_fov, minf(1.0, delta * 10.0))
	scope.visible = aiming and zoom > 0.0

	# 射击 / 换弹 / 后坐
	fire_cd = maxf(0.0, fire_cd - delta)
	recoil = lerpf(recoil, 0.0, 1.0 - exp(-9.0 * delta))
	camera.rotation.x = pitch + recoil
	if reload_t > 0.0:
		reload_t -= delta
		if reload_t <= 0.0:
			reload_t = 0.0
			if current_id != "":
				_finish_reload()
		semi_queued = false
		return
	if current_id == "":
		semi_queued = false
		return
	var d := Weapons.get_def(current_id)
	var want := false
	if bool(d["auto"]):
		want = Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
	else:
		want = semi_queued
	semi_queued = false
	if want and fire_cd <= 0.0 and not Input.is_physical_key_pressed(KEY_SHIFT):
		_fire(d)

# ---------------------------------------------------------------- 生命 / 被击倒
## 载具引用自愈：剧情重置 / 载具复位会直接 queue_free 直升机或汽车，
## 此时 current_heli / current_car 会变成悬空引用，之后任何 get_rid()、
## global_position 都会抛 "previously freed instance"，在物理回调里还会直接崩。
## 每帧开头做一次体检，发现失效就当场把玩家放回步行状态。
func _heal_vehicle_refs() -> void:
	# 注意：GDScript 里"已释放实例"与 null 比较的结果是 **true**
	# （typeof 仍是 TYPE_OBJECT，is_instance_valid 为 false）。
	# 所以 `if x != null and not is_instance_valid(x)` 永远进不来，
	# 悬空引用会一直留着；必须用 typeof 判断"曾经是个对象"。
	if typeof(current_heli) == TYPE_OBJECT and not is_instance_valid(current_heli):
		current_heli = null
		_restore_walk_state()
	if typeof(current_car) == TYPE_OBJECT and not is_instance_valid(current_car):
		current_car = null
		_restore_walk_state()

func _restore_walk_state() -> void:
	visible = true
	set_physics_process(true)
	set_process_input(true)
	if col_shape != null:
		col_shape.set_deferred("disabled", false)
	velocity = Vector3.ZERO
	set_hp_scale(1.0)
	if camera != null and not camera.current:
		camera.make_current()

func take_damage(dmg: float) -> void:
	if hp <= 0.0:
		return
	# ui_lock 挡的是"演出/过场/死亡淡出"期间的伤害（这些状态里玩家没有操作权，
	# 被打了只能白挨）。但军火商店面板也算 ui_lock——站店里挑枪时警力照样能打到，
	# 所以商店开着的时候不享受这层保护。
	if ui_lock and not _shop_ui_open():
		return
	# 所有敌人伤害统一减半（CombatBalance.ENEMY_DMG_SCALE）：
	# 银行报警后警力大幅增援，不减半的话玩家会被自己招来的警察打死。
	hp = maxf(0.0, hp - dmg * CombatBalance.ENEMY_DMG_SCALE)
	hurt_t = 0.45
	calm_t = 0.0
	_update_hp_bar()
	if hp <= 0.0:
		_knock_out()

## 商店面板是否开着（只有它需要在 ui_lock 期间保留受击）
func _shop_ui_open() -> bool:
	return shop != null and is_instance_valid(shop) and bool(shop.get("is_open"))

## 受击路由：开直升机时子弹打在机体上（掉直升机血量），玩家本身不掉血。
## heli_mul 用于把轻武器的伤害折算到 2700 点机体血量上。
func take_damage_routed(dmg: float, heli_mul := 1.0) -> void:
	if current_heli != null and is_instance_valid(current_heli) \
			and current_heli.has_method("take_hit"):
		current_heli.take_hit(dmg * heli_mul * CombatBalance.ENEMY_DMG_SCALE)
		return
	take_damage(dmg)

func _update_hp_bar() -> void:
	if hp_fg != null:
		hp_fg.size.x = 272.0 * hp / (MAX_HP * max_hp_scale)
		hp_fg.color = Color(0.82, 0.24, 0.19) if hp > 35.0 else Color(1.0, 0.32, 0.2)

## 倒下：黑屏 → 扣医疗费 → 医院复活（装备保留、解除追击）→ 淡入
func _knock_out() -> void:
	# 商店面板开着时被打死：先关面板再锁输入，否则复活后会带着一张
	# 挂在屏幕上的购买界面（close_shop 会自己把 ui_lock 清掉，所以必须先关）。
	if _shop_ui_open() and shop.has_method("close_shop"):
		shop.call("close_shop")
	ui_lock = true
	aiming = false
	semi_queued = false
	# 记下倒下时手上的枪，复活后直接拿回来；背包与弹药一律不动
	death_weapon = current_id
	if scope != null:
		scope.visible = false
	var tw := create_tween()
	tw.tween_property(fade_rect, "color:a", 1.0, 0.7)
	tw.tween_callback(_respawn_after_ko)
	tw.tween_property(fade_rect, "color:a", 0.0, 0.7)
	tw.tween_callback(func() -> void: ui_lock = false)

## 医院复活点：主场景在医院招牌旁放置的落点；拿不到就回默认出生点
func _hospital_spawn() -> Vector3:
	# 死亡统一回医院：剧情任务由 StoryBootstrap 负责重置，
	# 不再把玩家丢回检查点（否则会在敌人堆里复活形成死循环）
	if main_node != null:
		var p = main_node.get("hospital_pos")
		if p != null and (p as Vector3) != Vector3.ZERO:
			return p
	return SPAWN_POS

func _respawn_after_ko() -> void:
	if current_car != null:
		exit_from_car(current_car)
	if current_heli != null and is_instance_valid(current_heli) and current_heli.has_method("exit_heli"):
		current_heli.exit_heli()
	# 装备保留：背包（枪 / 弹匣 / 备弹）原样带着复活，不再掉在死亡地点。
	# 只把手上的枪收起来再拿回，避免复活瞬间残留开镜 / 枪口特效状态。
	_equip("")
	if death_weapon != "" and inventory.has(death_weapon):
		_equip(death_weapon)
	death_weapon = ""
	GameEventBus.player_knocked_out.emit()
	# 落点：默认医院；剧情模式的海岛终局就地回登陆点。
	# 海岛离城 1km，回医院会把玩家扔回大陆、小地图还卡在岛屿模式，终局没法接着打。
	var spawn: Vector3 = _hospital_spawn()
	var on_island := false
	if story_mode and main_node != null:
		var sb = main_node.get("story_boot")
		if sb != null and is_instance_valid(sb) and sb.has_method("death_respawn"):
			var r: Dictionary = sb.call("death_respawn")
			if not r.is_empty():
				spawn = r.get("pos", spawn)
				on_island = bool(r.get("island", false))
	global_position = spawn
	velocity = Vector3.ZERO
	pitch = 0.0
	camera.rotation.x = 0.0
	hp = MAX_HP * max_hp_scale
	# 剧情模式不扣医疗费（行动资金是任务资源，扣钱会让玩家在军火店门口卡死）
	if not story_mode:
		money = maxi(0, money - KO_FINE)
	hurt_t = 0.0
	calm_t = 0.0
	# 犯罪等级归零：通缉星级、降星倒计时一起清空，警力撤离
	clear_wanted()
	_was_chased = false
	# 小地图跟着落点走：海岛死亡留在岛上，城区死亡回城市图
	if minimap != null and is_instance_valid(minimap) and minimap.has_method("set_island_mode"):
		minimap.call("set_island_mode", on_island)
	if main_node != null:
		main_node.police_clear()
		# 剧情模式：全城载具复位（样车 / 飞机 / 停机坪直升机回原位并修复）
		if story_mode and main_node.has_method("reset_vehicles"):
			main_node.reset_vehicles()
	_update_hud()
	_update_hp_bar()
	var msg := "你在枪战中倒下 · 通缉清零 · 医疗费 ¥ 200 · 装备已保留"
	if story_mode and on_island:
		msg = "你在枪战中倒下 · 通缉清零 · 已回到海岛登陆点 · 装备已保留"
	elif story_mode:
		msg = "你在枪战中倒下 · 通缉清零 · 全城载具已复位 · 装备已保留"
	show_toast(msg, Color(1.0, 0.72, 0.5))

# ---------------------------------------------------------------- 击杀奖励
## 通缉清零：甩掉警察 / 警力撤走 / 被击倒时调用。
## 星级是"整条"清的（旧版逐颗掉星要等好几分钟），HUD 立刻回到全空
func clear_wanted(announce := false) -> void:
	if wanted == 0 and wanted_cd == 0.0:
		return
	wanted = 0
	wanted_cd = 0.0
	_update_wanted_hud()
	if announce:
		show_toast("通缉解除 · 星级清零", Color(0.72, 1.0, 0.82))

## 玩家致使角色死亡：随机 ¥100~1000，资金旁边弹出 +¥ 浮字
## 通缉星级：+n 星，最多 5 星
func add_wanted(n: int) -> void:
	if n <= 0:
		return
	var before := wanted
	wanted = mini(wanted_max, wanted + n)
	wanted_cd = escape_time()
	_update_wanted_hud()
	if wanted > before and wanted >= 5:
		show_toast("通缉 ★★★★★ · 全城警力出动", Color(1.0, 0.35, 0.3))
	elif wanted > before and wanted == 1:
		show_toast("目击者报警 · 通缉 ★☆☆☆☆", Color(1.0, 0.72, 0.35))

## 当前星级下甩掉警察（降一颗星）需要的秒数：★1 20s → ★6 180s（三分钟封顶）
func escape_time(stars := -1) -> float:
	var s: int = wanted if stars < 0 else stars
	return float(ESCAPE_TIME[clampi(s, 1, ESCAPE_TIME.size()) - 1])

## 加钱（任务奖励、抢劫收益都走这里，顺带刷新 HUD）
func add_money(n: int) -> void:
	money += n
	_update_hud()

func _update_wanted_hud() -> void:
	if wanted_label == null:
		return
	var st := ""
	for i in maxi(5, wanted_max):
		st += "★" if i < wanted else "☆"
	wanted_label.text = st
	var col := Color(0.45, 0.47, 0.5)
	if wanted >= 5:
		col = Color(1.0, 0.28, 0.24)
	elif wanted >= 3:
		col = Color(1.0, 0.58, 0.26)
	elif wanted > 0:
		col = Color(1.0, 0.84, 0.35)
	wanted_label.add_theme_color_override("font_color", col)

## 目标清单：每 0.25 秒检查一次
func _update_goals() -> void:
	# 剧情模式：左下角由任务手机接管，不显示沙盒目标（买枪/抢车/过桥）
	if story_mode:
		if goal_panel != null and goal_panel.visible:
			goal_panel.visible = false
		return
	if goal_panel != null and not goal_panel.visible:
		goal_panel.visible = true
	if goal_labels.is_empty():
		return
	var any_kill := kills > 0
	if main_node != null:
		any_kill = any_kill or int(main_node.get("total_kills")) > 0
	var done := [
		inventory.size() > 0,
		any_kill,
		has_driven,
		_in_bridge_area(),
	]
	var keys := ["gun", "kill", "car", "bridge"]
	for i in 4:
		var now: bool = done[i]
		var key: String = keys[i]
		if now and not bool(goal_flags.get(key, false)):
			goal_flags[key] = true
			var texts := ["买一把枪", "击倒一名行人", "抢一辆车开走", "开车上一次大桥"]
			show_toast("目标完成 · " + str(texts[i]), Color(0.62, 1.0, 0.6))
		var gl: Label = goal_labels[i]
		if bool(goal_flags.get(key, false)):
			gl.text = "✔  " + _goal_text(i)
			gl.add_theme_color_override("font_color", Color(0.55, 0.95, 0.6))
		else:
			gl.text = "□  " + _goal_text(i)
			gl.add_theme_color_override("font_color", Color(0.78, 0.80, 0.84))
	if not goal_rewarded:
		var all_done := true
		for k in keys:
			if not bool(goal_flags.get(k, false)):
				all_done = false
				break
		if all_done:
			goal_rewarded = true
			money += 5000
			_update_hud()
			show_toast("四个目标全部完成 · 奖励 ¥ 5,000", Color(1.0, 0.9, 0.42))

func _goal_text(i: int) -> String:
	var texts := ["买一把枪", "击倒一名行人", "抢一辆车开走", "开车上一次大桥"]
	return str(texts[i])

## 玩家（或所驾车辆）是否在桥面上
func _in_bridge_area() -> bool:
	var n: Node3D = self
	if current_car != null and is_instance_valid(current_car):
		n = current_car
	elif current_heli != null and is_instance_valid(current_heli):
		n = current_heli
	var p: Vector3 = n.global_position
	# 东/西/南/北四座桥都算“上了大桥”
	var ax := absf(p.x)
	var az := absf(p.z)
	var on_x := ax > 172.0 and ax < 286.0 and az < 13.0
	var on_z := az > 172.0 and az < 286.0 and ax < 13.0
	return (on_x or on_z) and p.y > 1.5

func reward_kill() -> void:
	var gain := randi_range(100, 1000)
	money += gain
	_update_hud()
	if cash_label != null:
		cash_label.text = "+ ¥ %s" % Weapons.money_text(gain)
		cash_label.visible = true
		cash_label.modulate.a = 1.0
		cash_label.position = Vector2(78, 61)
		cash_t = 1.6

# ---------------------------------------------------------------- 工具
## 拾取掉落物：警察掉的补给（现金/弹药），以及自己死亡时掉落的装备
func pickup_loot(kind: String, data: Dictionary = {}) -> void:
	if kind == "cash":
		money += 400
		_update_hud()
		show_toast("拾取  ¥ 400", Color(1.0, 0.86, 0.4))
	elif kind == "weapon":
		var wid := str(data.get("weapon", ""))
		var d := Weapons.get_def(wid)
		if d.is_empty():
			return
		var mag := int(data.get("mag", int(d["mag"])))
		var ammo := int(data.get("ammo", int(d["start_ammo"])))
		if inventory.has(wid):
			# 已经重新买了同款：只补备弹
			inventory[wid]["ammo"] = int(inventory[wid]["ammo"]) + ammo
		else:
			inventory[wid] = {"mag": mag, "ammo": ammo}
		_equip(wid)
		_update_hud()
		show_toast("拾回  " + str(d["name"]), Color(0.62, 0.82, 1.0))
	else:
		var add := 24
		if current_id != "" and inventory.has(current_id):
			inventory[current_id]["ammo"] = int(inventory[current_id]["ammo"]) + add
		else:
			money += 200
		_update_hud()
		show_toast("拾取  弹药 +%d" % add, Color(0.65, 1.0, 0.68))

func show_toast(text: String, color := Color(0.7, 1.0, 0.72)) -> void:
	if toast_label == null:
		return
	toast_label.text = text
	toast_label.add_theme_color_override("font_color", color)
	toast_label.visible = true
	toast_label.modulate.a = 1.0
	toast_t = 2.2

func _update_hud() -> void:
	if money_label != null:
		money_label.text = "¥ " + Weapons.money_text(money)
	if kills_label != null:
		kills_label.text = "击倒  %d" % kills
	if ammo_label == null:
		return
	if current_id == "":
		weapon_label.text = "徒手"
		ammo_label.text = "--"
		ammo_label.add_theme_color_override("font_color", Color(0.6, 0.63, 0.68))
		return
	var d := Weapons.get_def(current_id)
	var slot: Dictionary = inventory[current_id]
	weapon_label.text = str(d["name"]) + "   ·   " + str(d["tag"])
	# 手雷按"颗"计，不显示弹匣
	if str(d["kind"]) == "grenade":
		var n := int(slot["mag"]) + int(slot["ammo"])
		ammo_label.text = "× %d" % n
		ammo_label.add_theme_color_override("font_color", Color(1.0, 0.38, 0.32) if n <= 0 else Color(1, 1, 1))
		return
	ammo_label.text = "%d  /  %d" % [int(slot["mag"]), int(slot["ammo"])]
	var low := int(slot["mag"]) <= 0
	ammo_label.add_theme_color_override("font_color", Color(1.0, 0.38, 0.32) if low else Color(1, 1, 1))

func _try_step() -> void:
	if not is_on_floor() or fly_mode:
		return
	# 站在斜坡（引桥、楼梯坡面）上时不要走"抬腿上台阶"这套：
	# 斜坡交给 move_and_slide 贴着走，否则每帧抬 0.34m 会一路抖上去
	if get_floor_normal().y < 0.985:
		return
	var wish := Vector3(velocity.x, 0.0, velocity.z)
	if wish.length() < 0.2:
		return
	var probe := wish.normalized() * 0.35
	if not test_move(global_transform, probe):
		return
	var up := Vector3.UP * STEP_HEIGHT
	if test_move(global_transform, up):
		return
	if test_move(global_transform.translated(up), probe):
		return
	global_position += up + probe

func _push_out_of_pedestrians() -> void:
	if main_node == null:
		return
	var peds: Array = main_node.get("pedestrians")
	if peds == null:
		return
	for p in peds:
		if p.dead:
			continue
		var pnode: Node3D = p.node
		if pnode == null:
			continue
		var d: Vector3 = global_position - pnode.global_position
		d.y = 0.0
		var dist := d.length()
		if dist > 0.001 and dist < 0.62:
			global_position += d.normalized() * (0.62 - dist)

func _push_out_of_props() -> void:
	if main_node == null:
		return
	var list: Array = main_node.get("props")
	if list == null:
		return
	var speed_now := Vector2(velocity.x, velocity.z).length()
	for item in list:
		var node: Node3D = item.node
		if node == null:
			continue
		if int(item.state) != 0:
			continue
		var d: Vector3 = global_position - node.global_position
		d.y = 0.0
		var dist := d.length()
		var min_d: float = float(item.radius) + 0.42
		if dist >= min_d or dist < 0.001:
			continue
		var away := d.normalized()
		if speed_now > 6.5:
			main_node.knock_prop(item, -away, speed_now * 0.45)
		else:
			global_position += away * (min_d - dist)

const POND_X := -26.0
const POND_Z := -26.0
const POND_R := 10.45
const POND_WATER_Y := -0.3
const POND_FLOOR_Y := -2.2
const SWIM_SPEED := 3.0
const POND_EDGE := 10.15      # 游泳时贴边钳制半径（略小于水面半径）
const POND_MANTLE := 9.55     # 超过这个半径再往外游就撑上岸
const POND_LAND_Y := 0.175    # 上岸落点（环池铺装高度）
const RIVER_INNER := 176.0    # 环城河内岸（城区边缘）
const RIVER_OUTER := 282.0    # 环城河外岸

## 是否在水里（池塘或环城河，脚低于水面）
func _in_pond_water() -> bool:
	if fly_mode or current_car != null:
		return false
	if Vector2(position.x - POND_X, position.z - POND_Z).length() <= POND_R - 0.15:
		water_level = POND_WATER_Y
		return position.y < POND_WATER_Y + 0.15
	if main_node != null and main_node.has_method("water_level_at"):
		var lvl: float = main_node.water_level_at(position)
		if lvl > -900.0:
			water_level = lvl
			return position.y < lvl + 0.15
	return false

func _in_pond_circle() -> bool:
	return Vector2(position.x - POND_X, position.z - POND_Z).length() <= POND_R + 1.0

## 环城河：贴到石砌河岸就往岸上爬
func _try_exit_river(wish: Vector3) -> void:
	if wish.length_squared() < 0.01:
		return
	var ax := absf(position.x)
	var az := absf(position.z)
	if ax >= az:
		var sx := signf(position.x)
		if ax < RIVER_INNER + 2.8 and wish.x * sx < -0.4:
			global_position = Vector3(sx * (RIVER_INNER - 1.4), 0.06, position.z)
			velocity = Vector3.ZERO
		elif ax > RIVER_OUTER - 2.8 and wish.x * sx > 0.4:
			# 外岸现在是滨河绿带（铺装顶面 0.06），落在铺装上方
			global_position = Vector3(sx * (RIVER_OUTER + 1.4), 0.14, position.z)
			velocity = Vector3.ZERO
	else:
		var sz := signf(position.z)
		if az < RIVER_INNER + 2.8 and wish.z * sz < -0.4:
			global_position = Vector3(position.x, 0.06, sz * (RIVER_INNER - 1.4))
			velocity = Vector3.ZERO
		elif az > RIVER_OUTER - 2.8 and wish.z * sz > 0.4:
			global_position = Vector3(position.x, 0.14, sz * (RIVER_OUTER + 1.4))
			velocity = Vector3.ZERO
