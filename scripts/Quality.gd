extends Node
## 画质管理器（独立模块）
## ---------------------------------------------------------------------------
## 只调整 Environment / 视口 / 阴影 / 太阳参数，不参与城市生成、车辆、武器逻辑。
## 所有改动都在运行时覆盖 WorldEnvironment，因此 Main.gd 里的原始配置仍然有效，
## 这个脚本只是在其之上做画质分级，随时可以整个删掉而不影响游戏运行。
##
## 快捷键：F1 低 / F2 中 / F3 高 / F4 电影 / N 下一时段 / B 天气
## 注意：天气原来挂在 M 上，但 M 已被全城地图（Minimap）用 set_input_as_handled 吃掉，
##       Quality 的 _unhandled_input 收不到事件 → 按 M 只会开地图，改到 B 才按得出来
##
## 自动循环（默认开，auto_weather 可关）：
##   白天 → 傍晚 → 夜晚 → 黎明 四段循环，换段时用 14~18 秒整体插值过去
##   （原来是白天/夜晚二值硬翻面，天黑天亮之间缺过渡，天际线会"啪"地一下变色）

const TIER_NAMES := ["低", "中", "高", "电影"]
const DEFAULT_TIER := 2

## 帧率低于此值时自动降一档（只降一次，避免来回横跳）
const ADAPTIVE_FPS := 45.0
const ADAPTIVE_WINDOW := 4.0
## 载入宽限期：城市生成 + 首帧渲染的尖峰不参与降档判定
## （VIS-00 实测教训：原 4 秒窗口把高档运行误降为中档，污染 A/B 数据）
const ADAPTIVE_GRACE := 6.0

## ---- 自动昼夜 / 自动降雨
## 一天拆成四段：昼 → 傍晚 → 夜 → 黎明。每段一套独立的天空 / 太阳 / 雾取值，
## 换段时整段插值过去，所以既不会"黑夜一秒变白天"，也能看见日出与日落的暖色
const MOOD_DAY := "day"
const MOOD_DUSK := "dusk"
const MOOD_NIGHT := "night"
const MOOD_DAWN := "dawn"
const MOODS := [MOOD_DAY, MOOD_DUSK, MOOD_NIGHT, MOOD_DAWN]
const PHASE_LEN := {
	MOOD_DAY: 260.0,     # 白天：天光大亮
	MOOD_DUSK: 90.0,     # 傍晚：暖橙低角度太阳，街灯开始亮
	MOOD_NIGHT: 200.0,   # 夜晚：万家灯火
	MOOD_DAWN: 90.0,     # 黎明：冷蓝天 + 桃色地平线，太阳爬升
}
## 换段过渡时长（秒）。傍晚/黎明给得长一点，让色温是"慢慢染上去"的
const PHASE_FADE := {
	MOOD_DAY: 16.0,
	MOOD_DUSK: 18.0,
	MOOD_NIGHT: 14.0,
	MOOD_DAWN: 16.0,
}
const MOOD_LABEL := {
	MOOD_DAY: "白天 · 天光大亮",
	MOOD_DUSK: "傍晚 · 天色转橙",
	MOOD_NIGHT: "入夜 · 万家灯火",
	MOOD_DAWN: "清晨 · 天光初亮",
}
const RAIN_ROLL_PERIOD := 60.0    # 每分钟掷一次"下不下雨"
const RAIN_CHANCE := 0.20         # 20% 概率
const RAIN_DURATION := 60.0       # 下起来就下满一分钟
const RAIN_FADE := 3.0            # 雨天色温渐变（秒），避免天空一秒变灰
## 雾的"空气透视"随档位放大：高档远景更通透，低档压一点
const AERIAL_TIER := [0.54, 0.77, 1.0, 1.23]

var env: Environment
var sun: DirectionalLight3D
var tier := -1
var rain := false
var mood := MOOD_DAY        # 当前时段：day / dusk / night / dawn
var _night := false

## 街灯 / 车灯 / 店招的总闸：傍晚亮、黎明灭（傍晚不亮会显得天黑了街还没开灯）
## 外部脚本（截图、A/B 基准）历来直接写 night，这里保留同名属性：
## 赋值即视为"立刻切到夜晚 / 白天"，不走过渡，老脚本无需改
var night: bool:
	get:
		return _night
	set(value):
		_night = value
		if _mood_lock:
			return
		_set_mood(MOOD_NIGHT if value else MOOD_DAY, 0.0)

## 自动昼夜/降雨总开关（截图与 A/B 基准测试里会关掉，保证画面可复现）
var auto_weather := true
var _mood_lock := false
var _phase_t := 0.0   # 当前时段已走秒数
var _fade_t := 0.0    # 本段过渡已走秒数
var _fade_dur := 0.001
var _prof_from: Dictionary = {}   # 过渡起点（换段那一刻屏幕上的实际取值）
var _prof_to: Dictionary = {}     # 过渡终点
var _roll_t := 0.0    # 降雨掷骰已走秒数
var _rain_t := 0.0    # 本轮降雨剩余秒数
var _rain_mix := 0.0  # 雨天调色权重 0~1（渐变，不是开关）

var _hud: Label
var _hud_life := 0.0
var _sky_done := false
var _sky_mat: ProceduralSkyMaterial
var _fps_acc := 0.0
var _auto_used := false
var _boot_t := 0.0
var wetness := 0.0    # VIS-12：地表湿润度 0~1（连续渐变，约 12 秒全程）


func _ready() -> void:
	# 等两帧，确保 Main.gd 的 _ready 已经建好 WorldEnvironment 与方向光
	await get_tree().process_frame
	await get_tree().process_frame
	_bind()
	_build_hud()
	_apply(DEFAULT_TIER, true)
	_boot_t = Time.get_ticks_msec() / 1000.0


func _bind() -> void:
	var root := get_tree().root
	for n in root.find_children("*", "WorldEnvironment", true, false):
		var we := n as WorldEnvironment
		if we != null and we.environment != null:
			env = we.environment
			break
	# 场景里有两盏方向光（主光 + 补光），取开着阴影的那盏
	var fallback: DirectionalLight3D = null
	for n in root.find_children("*", "DirectionalLight3D", true, false):
		var dl := n as DirectionalLight3D
		if dl == null:
			continue
		if fallback == null:
			fallback = dl
		if dl.shadow_enabled:
			sun = dl
			break
	if sun == null:
		sun = fallback


# ------------------------------------------------------------------ 应用档位
func _apply(t: int, force := false) -> void:
	t = clampi(t, 0, 3)
	if env == null:
		return
	if t == tier and not force:
		return
	tier = t

	var mid := t >= 1
	var high := t >= 2
	var cine := t >= 3

	_tune_sky()

	# ---- 动态全局光照：这是画质跃升的最大一项
	env.sdfgi_enabled = high
	if high:
		env.sdfgi_use_occlusion = true
		env.sdfgi_read_sky_light = true
		env.sdfgi_min_cell_size = 0.45 if cine else 0.55
		env.sdfgi_max_distance = 420.0 if cine else 340.0
		env.sdfgi_cascades = 4
		env.sdfgi_bounce_feedback = 0.55
		env.sdfgi_energy = 1.35

	# ---- 屏幕空间：接触阴影 / 间接光 / 反射
	env.ssao_enabled = true
	env.ssao_radius = 1.6
	env.ssao_intensity = 1.7
	env.ssao_light_affect = 0.3 if high else 0.0

	env.ssil_enabled = high
	if high:
		env.ssil_radius = 4.5
		env.ssil_intensity = 0.9
		env.ssil_normal_rejection = 1.0

	env.ssr_enabled = high
	if high:
		env.ssr_max_steps = 64 if cine else 48
		env.ssr_fade_in = 0.15
		env.ssr_fade_out = 2.0
		env.ssr_depth_tolerance = 0.5

	# ---- 体积雾：让空气变成可见介质，斜射阳光出现光柱
	env.volumetric_fog_enabled = mid
	if mid:
		env.volumetric_fog_density = 0.0022 if high else 0.0045
		env.volumetric_fog_albedo = Color(0.95, 0.96, 0.99)
		env.volumetric_fog_anisotropy = 0.5
		env.volumetric_fog_length = 120.0
		env.volumetric_fog_gi_inject = 0.35 if high else 0.0
		env.volumetric_fog_ambient_inject = 0.12
		env.volumetric_fog_temporal_reprojection_enabled = true
		env.volumetric_fog_temporal_reprojection_amount = 0.9

	# ---- 距离雾 / 大气透视：只给一层极淡的空气感，不能盖住场景
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.80, 0.85, 0.90)
	env.fog_light_energy = 0.9
	env.fog_density = 0.00022 if high else 0.00042
	env.fog_sky_affect = 0.25
	env.fog_aerial_perspective = [0.14, 0.20, 0.26, 0.32][t]
	env.fog_sun_scatter = 0.08 if high else 0.0
	env.fog_height = 2.5
	env.fog_height_density = 0.0

	# ---- 环境光配比：环境光压下去，直射光提上来，阴影才有对比
	env.ambient_light_sky_contribution = 0.58
	env.ambient_light_energy = 0.74

	# ---- 色调映射
	env.tonemap_mode = _agx() if high else Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 0.88 if high else 0.9
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.18
	env.adjustment_saturation = 1.12 if cine else 1.16
	env.adjustment_brightness = 1.0

	# ---- 泛光：日间场景阈值要高，否则整片天空会糊成白斑
	env.glow_enabled = mid
	if mid:
		env.glow_intensity = 0.38 if high else 0.3
		env.glow_bloom = 0.02
		env.glow_hdr_threshold = 1.35
		env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN

	# ---- 主光：压低太阳角度，拉长阴影，色温偏暖
	if sun != null:
		sun.rotation_degrees = Vector3(-26.0, -75.0, 0.0)
		sun.light_color = Color(1.0, 0.93, 0.82)
		sun.light_energy = 1.8
		sun.shadow_blur = 1.5 if cine else 1.0
		sun.directional_shadow_max_distance = 300.0 if cine else (210.0 if high else 160.0)
		sun.light_volumetric_fog_energy = 0.55 if mid else 0.0

	# ---- 视口：抗锯齿与分辨率缩放
	var vp := get_viewport()
	if vp != null:
		vp.use_taa = mid
		match t:
			0:
				vp.msaa_3d = Viewport.MSAA_DISABLED
			1:
				vp.msaa_3d = Viewport.MSAA_2X
			2:
				vp.msaa_3d = Viewport.MSAA_2X
			_:
				vp.msaa_3d = Viewport.MSAA_4X
	# 3D 渲染比例：低档降一点分辨率换帧率，其它档保持原生
	if vp != null:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		vp.scaling_3d_scale = 0.85 if t == 0 else 1.0

	# 阴影图：8192 只有电影档才值——它不随 3D 缩放变便宜，是纯 GPU 常数开销。
	# 实测同场景 8192→4096 约省 1.9ms（47→52fps），肉眼看不出差别。
	RenderingServer.directional_shadow_atlas_set_size(8192 if cine else 4096, false)

	_tune_tree_lod()   # VIS-08：树木分块 LOD 距离随档位收缩
	_apply_mood()
	_sync_world()
	_flash("画质：%s    F1~F4 切换" % TIER_NAMES[tier])


## VIS-08：树木 LOD 距离随档位收缩（计划 F3：低档树木更早切换）。
## 树节点由 TreeGenerator 按 TreeVisN_/TreeVisF_ 命名并带 visibility_range，
## 这里只在运行时改阈值——低档近景范围更短、远景简化树更早接管。
func _tune_tree_lod() -> void:
	var near_end := 95.0
	var far_begin := 95.0
	match tier:
		0:
			near_end = 55.0
			far_begin = 55.0
		1:
			near_end = 75.0
			far_begin = 75.0
		_:
			pass
	var p := get_parent()
	if p == null:
		return
	for n in p.find_children("TreeVisN_*", "MultiMeshInstance3D", true, false):
		(n as MultiMeshInstance3D).visibility_range_end = near_end
	for n in p.find_children("TreeVisF_*", "MultiMeshInstance3D", true, false):
		(n as MultiMeshInstance3D).visibility_range_begin = far_begin


# ------------------------------------------------------------------ 天空调优
func _tune_sky() -> void:
	if _sky_done or env == null or env.sky == null:
		return
	var mat := env.sky.sky_material
	if mat is ProceduralSkyMaterial:
		var p := mat as ProceduralSkyMaterial
		# 天空形状参数只设一次；颜色由 _mood_profile 按时段给（见下）
		p.sky_curve = 0.13
		p.ground_bottom_color = Color(0.14, 0.15, 0.17)
		p.sun_angle_max = 2.5
		p.sun_curve = 0.15
		p.use_debanding = true
		env.sky.sky_material = p
		_sky_mat = p
	# 环境反射贴图提到 512，玻璃幕墙与水面倒影更清晰
	env.sky.radiance_size = Sky.RADIANCE_SIZE_512
	_sky_done = true


# ------------------------------------------------------------------ 时段配色
## 四个时段各一套完整取值。白天 / 夜晚两组与原实现逐项一致（高档下画面不变），
## 傍晚 / 黎明是新加的：低角度太阳 + 暖色地平线，把昼夜之间填满
func _mood_profile(m: String) -> Dictionary:
	match m:
		MOOD_DAWN:
			return {
				"sky_top": Color(0.24, 0.41, 0.69),      # 头顶还是清晨的冷蓝
				"sky_hor": Color(0.97, 0.75, 0.61),      # 地平线被日出的桃色染开
				"ground_hor": Color(0.62, 0.56, 0.55),
				"sky_energy": 0.74,
				"ground_energy": 0.62,
				"sun_color": Color(1.00, 0.77, 0.57),    # 晨光：暖，但不至于烧红
				"sun_energy": 1.25,
				"sun_pitch": -8.0,                       # 起步贴着地平线，整段爬到 -18
				"ambient": 0.62,
				"exposure": 0.92,
				"glow": 0.40,
				"fog_color": Color(0.90, 0.82, 0.78),
				"fog_density": 0.00032,
				"fog_aerial": 0.28,
				"sat_add": 0.02,
			}
		MOOD_DUSK:
			return {
				"sky_top": Color(0.15, 0.20, 0.42),      # 天顶先暗下来
				"sky_hor": Color(0.98, 0.52, 0.33),      # 落日把地平线烧成橙红
				"ground_hor": Color(0.52, 0.40, 0.38),
				"sky_energy": 0.48,
				"ground_energy": 0.42,
				"sun_color": Color(1.00, 0.50, 0.30),    # 夕阳更红、能量更低
				"sun_energy": 0.85,
				"sun_pitch": -18.0,                      # 起步 -18，整段沉到 -8
				"ambient": 0.40,
				"exposure": 1.00,
				"glow": 0.52,
				"fog_color": Color(0.82, 0.60, 0.54),
				"fog_density": 0.00045,
				"fog_aerial": 0.32,
				"sat_add": 0.05,
			}
		MOOD_NIGHT:
			return {
				"sky_top": Color(0.030, 0.050, 0.110),
				"sky_hor": Color(0.070, 0.090, 0.150),
				"ground_hor": Color(0.14, 0.16, 0.22),
				"sky_energy": 0.055,
				"ground_energy": 0.05,
				"sun_color": Color(0.42, 0.55, 0.85),    # 月光：冷蓝、极弱
				"sun_energy": 0.10,
				"sun_pitch": -26.0,
				"ambient": 0.22,
				"exposure": 1.10,
				"glow": 0.82,
				"fog_color": Color(0.10, 0.13, 0.20),
				"fog_density": 0.00034,
				"fog_aerial": 0.30,
				"sat_add": 0.0,
			}
		_:
			return {
				"sky_top": Color(0.135, 0.30, 0.63),
				"sky_hor": Color(0.70, 0.80, 0.88),
				"ground_hor": Color(0.54, 0.60, 0.65),
				"sky_energy": 1.0,
				"ground_energy": 1.0,
				"sun_color": Color(1.0, 0.93, 0.82),
				"sun_energy": 1.8,
				"sun_pitch": -26.0,
				"ambient": 0.74,
				"exposure": 0.88,
				"glow": 0.38,
				"fog_color": Color(0.80, 0.85, 0.90),
				"fog_density": 0.00022,
				"fog_aerial": 0.26,
				"sat_add": 0.0,
			}


## 黎明太阳继续爬升、傍晚继续下沉：整段定格不动会像一张贴图。
## 漂移作用在"目标"上，过渡途中也是朝漂移后的位置走，所以换段不会跳一下
func _prof_drift(p: Dictionary) -> Dictionary:
	if mood != MOOD_DAWN and mood != MOOD_DUSK:
		return p
	var o := p.duplicate()
	var u := clampf(_phase_t / maxf(float(PHASE_LEN.get(mood, 90.0)), 0.001), 0.0, 1.0)
	o["sun_pitch"] = lerpf(-8.0, -18.0, u) if mood == MOOD_DAWN else lerpf(-18.0, -8.0, u)
	# 整段的明暗也在走：傍晚越走越暗、清晨越走越亮（幅度压小，否则像换了两个时段）
	var dim := lerpf(1.0, 0.88, u) if mood == MOOD_DUSK else lerpf(0.88, 1.0, u)
	o["sky_energy"] = float(p["sky_energy"]) * dim
	o["ambient"] = float(p["ambient"]) * dim
	o["sun_energy"] = float(p["sun_energy"]) * dim
	return o


## 当前这一刻应该呈现的取值：时段过渡插值（不含雨，雨在 _apply_mood 里最后叠）
func _current_profile() -> Dictionary:
	if _prof_to.is_empty():
		_prof_to = _mood_profile(mood)
		_prof_from = _prof_to.duplicate()
	var to := _prof_drift(_prof_to)
	if _fade_t < _fade_dur:
		var k: float = smoothstep(0.0, 1.0, _fade_t / _fade_dur)
		return _prof_mix(_prof_from, to, k)
	return to


func _prof_mix(a: Dictionary, b: Dictionary, k: float) -> Dictionary:
	var out := {}
	for key in b:
		var bv: Variant = b[key]
		var av: Variant = a.get(key, bv)
		if bv is Color:
			out[key] = (av as Color).lerp(bv as Color, k)
		else:
			out[key] = lerpf(float(av), float(bv), k)
	return out


## 雨天：在时段结果上压一层灰。dark 由天空亮度反推，夜里下雨自动更暗、灯更亮
func _prof_rain(p: Dictionary, k: float) -> Dictionary:
	var dark := clampf(1.0 - float(p["sky_energy"]), 0.0, 1.0)
	var o := p.duplicate()
	o["sky_top"] = (p["sky_top"] as Color).lerp(
		Color(0.30, 0.34, 0.40).lerp(Color(0.045, 0.060, 0.100), dark), k)
	o["sky_hor"] = (p["sky_hor"] as Color).lerp(
		Color(0.48, 0.52, 0.57).lerp(Color(0.085, 0.100, 0.140), dark), k)
	o["sky_energy"] = lerpf(p["sky_energy"], lerpf(0.42, 0.060, dark), k)
	o["ground_energy"] = lerpf(p["ground_energy"], lerpf(0.40, 0.050, dark), k)
	o["sun_color"] = (p["sun_color"] as Color).lerp(
		Color(0.80, 0.85, 0.92).lerp(Color(0.55, 0.60, 0.75), dark), k)
	o["sun_energy"] = lerpf(p["sun_energy"], lerpf(0.55, 0.10, dark), k)
	o["ambient"] = lerpf(p["ambient"], lerpf(0.50, 0.22, dark), k)
	o["exposure"] = lerpf(p["exposure"], lerpf(0.92, 1.10, dark), k)
	o["glow"] = lerpf(p["glow"], lerpf(0.50, 0.95, dark), k)
	o["fog_color"] = (p["fog_color"] as Color).lerp(
		Color(0.55, 0.60, 0.66).lerp(Color(0.12, 0.15, 0.23), dark), k)
	o["fog_density"] = lerpf(p["fog_density"], lerpf(0.00090, 0.00062, dark), k)
	o["fog_aerial"] = lerpf(p["fog_aerial"], lerpf(0.45, 0.30, dark), k)
	o["sat_add"] = lerpf(p["sat_add"], -0.05, k)
	return o


## 把一套取值落到 Environment / 天空 / 太阳上。档位相关的偏差在这里统一换算
func _apply_profile(p: Dictionary) -> void:
	if env == null:
		return
	var high := tier >= 2
	if _sky_mat != null:
		_sky_mat.sky_top_color = p["sky_top"]
		_sky_mat.sky_horizon_color = p["sky_hor"]
		_sky_mat.ground_horizon_color = p["ground_hor"]
		_sky_mat.sky_energy_multiplier = p["sky_energy"]
		_sky_mat.ground_energy_multiplier = p["ground_energy"]
	if sun != null:
		sun.light_color = p["sun_color"]
		sun.light_energy = p["sun_energy"]
		sun.rotation_degrees = Vector3(p["sun_pitch"], -75.0, 0.0)
	env.ambient_light_energy = p["ambient"]
	env.tonemap_exposure = p["exposure"] + (0.0 if high else 0.02)
	env.glow_intensity = p["glow"] * (1.0 if high else 0.8)
	env.fog_light_color = p["fog_color"]
	env.fog_density = p["fog_density"] * (1.0 if high else 1.9)
	env.fog_aerial_perspective = p["fog_aerial"] * AERIAL_TIER[clampi(tier, 0, 3)]
	env.adjustment_saturation = (1.12 if tier >= 3 else 1.16) + p["sat_add"]


## 昼夜 / 雨天：只改氛围相关参数，画质档位部分保持不变
func _apply_mood() -> void:
	if env == null:
		return
	var p := _current_profile()
	if _rain_mix > 0.001:
		p = _prof_rain(p, _rain_mix)
	_apply_profile(p)


## 通知 Main 切换路灯 / 湿路面
func _sync_world() -> void:
	var m := get_parent()
	if m == null:
		return
	if m.has_method("apply_night"):
		m.call("apply_night", night)
	if m.has_method("apply_rain"):
		m.call("apply_rain", rain)


## AGX 是 Godot 4.5+ 才有的色调映射，取不到就退回 ACES
func _agx() -> int:
	if ClassDB.class_has_integer_constant("Environment", "TONE_MAPPER_AGX"):
		return ClassDB.class_get_integer_constant("Environment", "TONE_MAPPER_AGX")
	return Environment.TONE_MAPPER_ACES


# ------------------------------------------------------------------ 屏显提示
func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "QualityHud"
	layer.layer = 90
	add_child(layer)

	_hud = Label.new()
	_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_hud.anchor_left = 1.0
	_hud.anchor_right = 1.0
	_hud.anchor_top = 0.0
	_hud.anchor_bottom = 0.0
	_hud.offset_left = -320.0
	_hud.offset_right = -24.0
	_hud.offset_top = 18.0
	_hud.offset_bottom = 48.0
	_hud.add_theme_font_size_override("font_size", 17)
	_hud.add_theme_color_override("font_color", Color(1, 1, 1, 0.92))
	_hud.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.55))
	_hud.add_theme_constant_override("shadow_offset_x", 1)
	_hud.add_theme_constant_override("shadow_offset_y", 1)
	_hud.modulate.a = 0.0
	layer.add_child(_hud)


func _flash(text: String) -> void:
	if _hud == null:
		return
	_hud.text = text
	_hud.modulate.a = 1.0
	_hud_life = 2.4


func _process(delta: float) -> void:
	# 自动昼夜 / 自动降雨（游戏暂停时本节点不 process，计时天然停住）
	if auto_weather:
		_auto_weather(delta)
	# 时段过渡：白天→傍晚、夜→黎明这类换段用十几秒插值过去，绝不硬切
	if _fade_t < _fade_dur:
		_fade_t = minf(_fade_t + delta, _fade_dur)
		# 街灯跟着天色走：天还亮着就开灯太假，等暗下来再逐盏点亮
		var k := _fade_t / _fade_dur
		if mood == MOOD_DUSK and k >= 0.35:
			if _set_night_flag(true):
				_sync_world()
		elif mood == MOOD_DAWN and k >= 0.6:
			if _set_night_flag(false):
				_sync_world()
		_apply_mood()
	# 雨天调色也走渐变，天空不会一秒变灰
	var r_target := 1.0 if rain else 0.0
	if absf(_rain_mix - r_target) > 0.001:
		_rain_mix = move_toward(_rain_mix, r_target, delta / RAIN_FADE)
		_apply_mood()
	# VIS-12：地表湿润连续渐变（下雨→约 12s 变湿，雨停→约 12s 恢复；
	# 不再瞬间镜面/瞬间全干，符合计划 D1"天气开关不得瞬间把全城变镜面"）
	var w_target := 1.0 if rain else 0.0
	if absf(wetness - w_target) > 0.001:
		wetness = move_toward(wetness, w_target, delta * 0.085)
		var m0 := get_parent()
		if m0 != null and m0.has_method("set_wetness"):
			m0.call("set_wetness", wetness)
	if _hud_life > 0.0:
		_hud_life -= delta
		if _hud_life < 0.7:
			_hud.modulate.a = maxf(_hud_life / 0.7, 0.0)
	# 帧率兜底：只自动降一档，防止误伤到用户手动选择的档位
	if _auto_used or tier <= 0 or env == null:
		return
	# 载入宽限期内不判定，避免把生成尖峰当成"帧率偏低"
	if Time.get_ticks_msec() / 1000.0 - _boot_t < ADAPTIVE_GRACE:
		return
	_fps_acc += delta
	if _fps_acc >= ADAPTIVE_WINDOW:
		_fps_acc = 0.0
		if Engine.get_frames_per_second() < ADAPTIVE_FPS:
			_auto_used = true
			_apply(tier - 1)
			_flash("帧率偏低，已自动降到：%s" % TIER_NAMES[tier])


## 自动循环：白天 → 傍晚 → 夜晚 → 黎明 依次推进；换段时走 PHASE_FADE 秒过渡。
## 降雨每分钟掷一次 20%，命中就下满一分钟。
## 计时用 -= 而不是清零，避免长跑累积漂移；降雨计时只在本轮下雨期间走。
func _auto_weather(delta: float) -> void:
	_phase_t += delta
	var plen := maxf(float(PHASE_LEN.get(mood, 260.0)), 0.001)
	if _phase_t >= plen:
		# 先取快照再清零：过渡起点要按"旧时段末尾"的样子算（太阳高度等）
		_advance_mood()
		_phase_t = 0.0
	_roll_t += delta
	if _roll_t >= RAIN_ROLL_PERIOD:
		_roll_t -= RAIN_ROLL_PERIOD
		if randf() < RAIN_CHANCE:
			_set_rain(true)
	if rain:
		_rain_t = maxf(0.0, _rain_t - delta)
		if _rain_t <= 0.0:
			_set_rain(false)


## 推进到下一时段。fade < 0 表示按该时段预设的过渡时长
func _advance_mood(fade := -1.0) -> void:
	var i := MOODS.find(mood)
	_set_mood(MOODS[(i + 1) % MOODS.size()], fade)


## 切时段：先把"屏幕现在的样子"存成过渡起点，再插值到新时段。
## 中途被下一次切换打断也不会跳变（起点永远是当前画面）
func _set_mood(m: String, fade := -1.0) -> void:
	var dur := float(PHASE_FADE.get(m, 14.0)) if fade < 0.0 else fade
	if _prof_to.is_empty():
		_prof_from = _mood_profile(mood)
	else:
		_prof_from = _current_profile()
	_prof_to = _mood_profile(m)
	mood = m
	_fade_dur = maxf(dur, 0.001)
	_fade_t = 0.0 if dur > 0.0 else _fade_dur
	if dur <= 0.0:
		_prof_from = _prof_to.duplicate()
	# 街灯：入夜直接亮；白天直接灭；傍晚 / 黎明留到过渡中途再开关（见 _process），
	# 天还亮着就把全城灯点起来会很假
	if dur <= 0.0:
		_set_night_flag(m == MOOD_NIGHT or m == MOOD_DUSK)
	elif m == MOOD_NIGHT:
		_set_night_flag(true)
	elif m == MOOD_DAY:
		_set_night_flag(false)
	_apply_mood()
	_sync_world()
	_flash(String(MOOD_LABEL.get(m, "")))


## 街灯 / 车灯 / 店招总闸。外部脚本仍可直接写 night，所以赋值走属性。
## 返回是否真的变了（变了才需要通知 Main 重排点光，避免每帧全城遍历）
func _set_night_flag(on: bool) -> bool:
	if _night == on:
		return false
	_mood_lock = true
	night = on
	_mood_lock = false
	return true


## 兼容旧调用（测试 / 截图脚本）：直接切白天或夜晚，不参与四段循环
func _set_night(on: bool) -> void:
	_set_mood(MOOD_NIGHT if on else MOOD_DAY, 0.0)


## 切降雨：粒子幕立刻开关，地表按 12 秒渐变变湿；时长固定一分钟
func _set_rain(on: bool) -> void:
	rain = on
	_rain_t = RAIN_DURATION if on else 0.0
	_apply_mood()
	_sync_world()
	_flash("下雨了 · 下满一分钟" if on else "雨停了")


func _unhandled_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	var t := -1
	match k.keycode:
		KEY_F1:
			t = 0
		KEY_F2:
			t = 1
		KEY_F3:
			t = 2
		KEY_F4:
			t = 3
		KEY_N:
			# 手动切下一时段（白天 → 傍晚 → 夜 → 黎明），立刻生效并从本段重新计时
			_phase_t = 0.0
			_advance_mood(0.0)
			return
		KEY_B:
			# 手动切完重新起算一分钟（下一轮掷骰从此刻数 60 秒）
			_roll_t = 0.0
			_set_rain(not rain)
			return
	if t < 0:
		return
	_auto_used = true  # 手动选过档位就不再自动降档
	_apply(t)
