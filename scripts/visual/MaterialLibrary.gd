extends RefCounted
## ---------------------------------------------------------------------------
## VIS-03 程序化 PBR 材质库（阶段 B1：建库 + 示例，不接入城市）
## ---------------------------------------------------------------------------
## 中央材质工厂：按 (kind, variant, quality) 生成并缓存 StandardMaterial3D，
## 全城共享实例，避免 170 栋楼重复创建相同资源（计划 1.2 硬性规则）。
##
## 设计要点：
## - 确定性：所有纹理生成使用本库自带的固定种子 RNG（按 kind|variant 播种），
##   **绝不触碰 Main.gd 的共享 rng**——城市布局指纹不受任何影响（self_check 验证）。
## - 贴图上传统一走 TextureFactory.tex_3d（mipmap 治理 + GPU 缓存，VIS-01 纪律）。
## - 法线图：由高度图 Sobel 推导（与 Main._height_to_normal 同算法的静态实现，
##   后续 VIS-04 可统一收口到本库）。
## - 质量档位：低/中档不生成法线图、纹理尺寸减半；高档/电影全量。
## - 湿润响应：每类材质带 wet 元数据（粗糙度目标 + 变暗系数），apply_wetness()
##   按 0~1 湿度插值；D1/VIS-12 的 wetness 系统可直接调用。
## - 一键回退：enabled = false → 返回无纹理纯色材质（与未接库等效）；
##   或直接不调用本库（本工单未改动任何城市生成代码）。
##
## 材质分类（计划 B1）：混凝土 / 砖墙 / 沥青 / 人行道 / 路缘石 / 玻璃 / 车漆 /
## 橡胶 / 金属 / 塑料 / 木材 / 树皮 / 叶片。

static var enabled := true
static var quality := 2            # 0 低 / 1 中 / 2 高 / 3 电影（与 Quality 档位对齐）
static var _mats: Dictionary = {}  # key -> StandardMaterial3D
static var _rng := RandomNumberGenerator.new()

const TexFactory = preload("res://scripts/TextureFactory.gd")

const TEX_SIZE := 256              # 示例与建库阶段用 256；VIS-04 接入时可按类调大

## 每类材质的 PBR 规格：
## base 反照率基色 / jitter 色差幅度 / rough 粗糙度 / metal 金属度
## nstr 法线强度 / uv 每 1 米重复次数（uv1_scale 提示）/ wet_r 湿态粗糙度 /
## wet_d 湿态变暗 / variants 受控变体列表（禁止全随机）
const SPECS := {
	"concrete": {
		"base": Color(0.62, 0.62, 0.60), "jitter": 0.06, "rough": 0.82, "metal": 0.0,
		"nstr": 1.2, "uv": 0.5, "wet_r": 0.55, "wet_d": 0.10,
		"variants": ["clean", "stained", "dark"],
	},
	"brick": {
		"base": Color(0.52, 0.28, 0.20), "jitter": 0.10, "rough": 0.78, "metal": 0.0,
		"nstr": 2.0, "uv": 1.6, "wet_r": 0.50, "wet_d": 0.12,
		"variants": ["red", "aged", "dark"],
	},
	"asphalt": {
		"base": Color(0.20, 0.21, 0.23), "jitter": 0.08, "rough": 0.92, "metal": 0.0,
		"nstr": 0.9, "uv": 0.35, "wet_r": 0.28, "wet_d": 0.05,
		"variants": ["fresh", "worn"],
	},
	"sidewalk": {
		"base": Color(0.58, 0.57, 0.55), "jitter": 0.05, "rough": 0.80, "metal": 0.0,
		"nstr": 1.6, "uv": 1.2, "wet_r": 0.52, "wet_d": 0.10,
		"variants": ["tile", "worn"],
	},
	"curb": {
		"base": Color(0.66, 0.65, 0.62), "jitter": 0.04, "rough": 0.75, "metal": 0.0,
		"nstr": 1.0, "uv": 0.8, "wet_r": 0.50, "wet_d": 0.10,
		"variants": ["concrete"],
	},
	"glass": {
		"base": Color(0.35, 0.48, 0.62), "jitter": 0.03, "rough": 0.10, "metal": 0.85,
		"nstr": 0.8, "uv": 0.6, "wet_r": 0.06, "wet_d": 0.02,
		"variants": ["curtain", "window"],
	},
	"car_paint": {
		"base": Color(0.55, 0.12, 0.10), "jitter": 0.02, "rough": 0.22, "metal": 0.65,
		"nstr": 0.5, "uv": 1.0, "wet_r": 0.14, "wet_d": 0.03,
		"variants": ["red", "blue", "white"],
	},
	"rubber": {
		"base": Color(0.045, 0.048, 0.052), "jitter": 0.02, "rough": 0.95, "metal": 0.0,
		"nstr": 0.7, "uv": 2.0, "wet_r": 0.75, "wet_d": 0.04,
		"variants": ["tire"],
	},
	"metal": {
		"base": Color(0.55, 0.56, 0.58), "jitter": 0.04, "rough": 0.35, "metal": 0.90,
		"nstr": 0.8, "uv": 1.0, "wet_r": 0.22, "wet_d": 0.02,
		"variants": ["steel", "rust"],
	},
	"plastic": {
		"base": Color(0.30, 0.34, 0.38), "jitter": 0.03, "rough": 0.55, "metal": 0.0,
		"nstr": 0.4, "uv": 1.0, "wet_r": 0.40, "wet_d": 0.04,
		"variants": ["generic"],
	},
	"wood": {
		"base": Color(0.48, 0.34, 0.20), "jitter": 0.07, "rough": 0.70, "metal": 0.0,
		"nstr": 1.4, "uv": 1.0, "wet_r": 0.45, "wet_d": 0.10,
		"variants": ["plank", "crate"],
	},
	"bark": {
		"base": Color(0.30, 0.24, 0.18), "jitter": 0.06, "rough": 0.92, "metal": 0.0,
		"nstr": 2.2, "uv": 1.4, "wet_r": 0.70, "wet_d": 0.10,
		"variants": ["generic"],
	},
	"leaf": {
		"base": Color(0.22, 0.42, 0.16), "jitter": 0.10, "rough": 0.62, "metal": 0.0,
		"nstr": 0.8, "uv": 1.0, "wet_r": 0.50, "wet_d": 0.06,
		"variants": ["generic"],
	},
	"marking": {
		"base": Color(0.92, 0.93, 0.94), "jitter": 0.04, "rough": 0.72, "metal": 0.0,
		"nstr": 0.4, "uv": 1.0, "wet_r": 0.45, "wet_d": 0.04,
		"variants": ["worn"],
	},
}

static var stats := {
	"materials": 0,      # 缓存中的材质数
	"cache_hits": 0,     # get_material 命中次数
	"built": 0,          # 实际构建次数
	"normals_built": 0,  # 法线图构建次数（低/中档不构建）
}


## 取材质。variant 传空串时用该类第一个变体。
## 未知 kind/variant 返回 null 并 push_warning（调用方应回退到自有材质）。
static func get_material(kind: String, variant: String = "") -> StandardMaterial3D:
	if not SPECS.has(kind):
		push_warning("MaterialLibrary: 未知材质类 %s" % kind)
		return null
	var spec: Dictionary = SPECS[kind]
	var vars: Array = spec["variants"]
	if variant == "":
		variant = str(vars[0])
	if not vars.has(variant):
		push_warning("MaterialLibrary: %s 无变体 %s（可用：%s）" % [kind, variant, ", ".join(vars)])
		return null
	var key := "%s|%s|q%d" % [kind, variant, quality]
	if _mats.has(key):
		stats["cache_hits"] += 1
		return _mats[key]
	var m := _build(kind, variant, spec, key)
	if m != null:
		_mats[key] = m
		stats["materials"] = _mats.size()
	return m


## 质量档位切换：低/中不生成法线、纹理减半；切换后旧缓存清空（按需重建）。
static func set_quality(tier: int) -> void:
	tier = clampi(tier, 0, 3)
	if tier == quality:
		return
	quality = tier
	_mats.clear()
	stats["materials"] = 0


static func clear_cache() -> void:
	_mats.clear()
	stats["materials"] = 0


## 湿态副本：返回按 w 湿化的独立材质实例（不改共享缓存）。
## 用于局部积水/演示等"部分表面湿"的场景；全城统一湿化可直接对缓存实例
## 调 apply_wetness（全城一起变湿时共享实例正是想要的语义）。
static func get_wet_material(kind: String, variant: String = "", w: float = 1.0) -> StandardMaterial3D:
	var base := get_material(kind, variant)
	if base == null:
		return null
	var copy := base.duplicate() as StandardMaterial3D
	apply_wetness(copy, w)
	return copy


## 湿润响应（D1/VIS-12 的接入口）：w=0 干燥，1 全湿。
## 按规格插值粗糙度并轻微压暗反照率；材质需由本库创建（带 ml_* 元数据）。
static func apply_wetness(mat: StandardMaterial3D, w: float) -> void:
	if mat == null or not mat.has_meta("ml_kind"):
		return
	var spec: Dictionary = SPECS.get(str(mat.get_meta("ml_kind")), {})
	if spec.is_empty():
		return
	w = clampf(w, 0.0, 1.0)
	var r0: float = mat.get_meta("ml_rough0")
	var wet_r: float = spec["wet_r"]
	var wet_d: float = spec["wet_d"]
	mat.roughness = lerpf(r0, wet_r, w)
	var a0: Color = mat.get_meta("ml_albedo0")
	var dark := 1.0 - wet_d * w
	mat.albedo_color = Color(a0.r * dark, a0.g * dark, a0.b * dark, a0.a)


# ---------------------------------------------------------------- 构建
static func _build(kind: String, variant: String, spec: Dictionary, key: String) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = _tinted_base(kind, variant, spec)
	m.roughness = spec["rough"]
	m.metallic = spec["metal"]
	m.metallic_specular = 0.5
	m.uv1_scale = Vector3(float(spec["uv"]), float(spec["uv"]), 1.0)
	m.set_meta("ml_kind", kind)
	m.set_meta("ml_variant", variant)
	m.set_meta("ml_rough0", float(spec["rough"]))
	m.set_meta("ml_albedo0", m.albedo_color)

	if not enabled:
		# 一键回退：无纹理纯色材质，调用方无需感知
		stats["built"] += 1
		return m

	# 纹理尺寸：低/中档减半（示例与远景足够），高档全量
	var S := TEX_SIZE
	if quality <= 1:
		S = TEX_SIZE / 2
	var albedo := _make_albedo_image(kind, variant, spec, S)
	var tkey := "ml_%s_%s_q%d_a" % [kind, variant, mini(quality, 2)]
	m.albedo_texture = TexFactory.tex_3d(albedo, tkey)

	# 法线：高档/电影才构建（低/中档省 CPU 与显存）
	if quality >= 2:
		var height := _height_from_albedo(albedo)
		var nrm := _height_to_normal(height, float(spec["nstr"]))
		m.normal_enabled = true
		m.normal_scale = 1.0
		m.normal_texture = TexFactory.tex_3d(nrm, "ml_%s_%s_q%d_n" % [kind, variant, quality])
		stats["normals_built"] += 1
	stats["built"] += 1
	return m


## 变体色偏移：受控色差（同系色深浅/冷暖），不做随机漂移
static func _tinted_base(kind: String, variant: String, spec: Dictionary) -> Color:
	var c: Color = spec["base"]
	match kind + "/" + variant:
		"concrete/stained": c = c.darkened(0.08)
		"concrete/dark": c = c.darkened(0.20)
		"brick/aged": c = c.lerp(Color(0.55, 0.48, 0.38), 0.45)   # 褪成灰橙
		"brick/dark": c = c.darkened(0.25)
		"asphalt/worn": c = c.lightened(0.05)
		"sidewalk/worn": c = c.darkened(0.08)
		"glass/window": c = c.lerp(Color(0.55, 0.62, 0.70), 0.4)
		"car_paint/blue": c = Color(0.10, 0.18, 0.42)
		"car_paint/white": c = Color(0.82, 0.83, 0.85)
		"metal/rust": c = Color(0.42, 0.24, 0.12)
		"wood/crate": c = c.lightened(0.10)
	return c


## 反照率纹理：微噪声 + 斑驳 + 污渍，逐类生成器。
## 用固定种子 RNG（key 由 kind|variant 决定），重复调用逐字节一致。
static func _make_albedo_image(kind: String, variant: String, spec: Dictionary, S: int) -> Image:
	_rng.seed = hash(kind + "/" + variant)
	var img := Image.create_empty(S, S, true, Image.FORMAT_RGB8)
	var base: Color = _tinted_base(kind, variant, spec)
	img.fill(base)
	match kind:
		"concrete":
			_mottle(img, _rng, base, 26, 18, spec["jitter"])       # 低频斑驳块
			_grime_top(img, _rng, 0.16)                            # 顶部挂尘竖痕
			_noise(img, _rng, 1800, 0.045)
		"brick":
			_brick_pattern(img, _rng, base, spec["jitter"])
			_noise(img, _rng, 900, 0.035)
		"asphalt":
			_speckle(img, _rng, base, 5200, 0.10)
			_patch(img, _rng, base, 14)
		"sidewalk":
			_tile_pattern(img, _rng, base, spec["jitter"])
			_noise(img, _rng, 700, 0.03)
		"curb":
			_stripes(img, _rng, base, 9, 0.05)
			_noise(img, _rng, 600, 0.03)
		"glass":
			_glass_panel(img, _rng, base, variant == "window")
		"car_paint":
			_flake(img, _rng, base, 2400)
		"rubber":
			_speckle(img, _rng, base, 2600, 0.05)
		"metal":
			if variant == "rust":
				_mottle(img, _rng, base, 40, 10, 0.14)
				_noise(img, _rng, 1500, 0.08)
			else:
				_stripes(img, _rng, base, 42, 0.035)
		"plastic":
			_noise(img, _rng, 400, 0.02)
		"wood":
			_plank(img, _rng, base, variant == "crate")
		"bark":
			_stripes_v(img, _rng, base, 26, 0.10)
			_noise(img, _rng, 1200, 0.07)
		"leaf":
			_mottle(img, _rng, base, 30, 12, spec["jitter"])
			_noise(img, _rng, 2000, 0.06)
		"marking":
			_marking_wear(img, _rng, base)
	return img


## 标线磨损：白漆基底 + 漆面剥落灰斑（露出沥青）+ 轮迹压痕 + 细裂纹
static func _marking_wear(img: Image, rng: RandomNumberGenerator, base: Color) -> void:
	var S := img.get_width()
	var asphalt := Color(0.20, 0.21, 0.23)
	for i in 26:                                   # 剥落斑（不规则灰块）
		var c := base.lerp(asphalt, _rng.randf_range(0.35, 0.75))
		var w := _rng.randi_range(6, 22)
		var h := _rng.randi_range(4, 14)
		var x := _rng.randi_range(0, S - 1)
		var y := _rng.randi_range(0, S - 1)
		for sy in h:
			for sx in w:
				if _rng.randf() < 0.8:
					img.set_pixel((x + sx) % S, (y + sy) % S, c)
	for i in 3:                                    # 轮迹压痕（横向磨亮/磨暗条）
		var y0 := _rng.randi_range(S / 4, S * 3 / 4)
		var c := base.darkened(_rng.randf_range(0.10, 0.22))
		for x in S:
			for dy in _rng.randi_range(3, 6):
				img.set_pixel(x, (y0 + dy) % S, c)
	for i in 14:                                   # 细裂纹
		var x := _rng.randi_range(0, S - 1)
		var y := _rng.randi_range(0, S - 1)
		for k in _rng.randi_range(8, 24):
			img.set_pixel((x + k) % S, (y + (k / 3) % S) % S, base.darkened(0.3))


## 粗糙度变化图（B3：缓慢变化的粗糙度/污渍）。返回 null = 该类无粗糙度图。
## 灰度直接作为 roughness_texture（乘以材质 roughness 标量）。
static func _make_rough_image(kind: String, variant: String, S: int) -> Image:
	match kind:
		"asphalt":
			_rng.seed = hash(kind + "/" + variant + "/rough")
			var img := Image.create_empty(S, S, true, Image.FORMAT_RGB8)
			img.fill(Color(0.94, 0.94, 0.94))            # 基准偏粗糙
			for i in 22:                                  # 宏观修补/压实斑（更光滑）
				var c := Color(0.62, 0.62, 0.62)
				var w := _rng.randi_range(S / 8, S / 3)
				var h := _rng.randi_range(S / 10, S / 5)
				var x := _rng.randi_range(0, S - 1)
				var y := _rng.randi_range(0, S - 1)
				for sy in h:
					for sx in w:
						if _rng.randf() < 0.9:
							img.set_pixel((x + sx) % S, (y + sy) % S, c)
			for i in 1400:                                # 细颗粒
				var x2 := _rng.randi_range(0, S - 1)
				var y2 := _rng.randi_range(0, S - 1)
				var d := _rng.randf_range(-0.10, 0.06)
				var p := img.get_pixel(x2, y2)
				img.set_pixel(x2, y2, Color(p.r + d, p.g + d, p.b + d))
			return img
		"sidewalk":
			_rng.seed = hash(kind + "/" + variant + "/rough")
			var img := Image.create_empty(S, S, true, Image.FORMAT_RGB8)
			img.fill(Color(0.88, 0.88, 0.88))
			for i in 16:                                  # 污渍块（更粗糙更暗）
				var c := Color(1.0, 1.0, 1.0)
				var w := _rng.randi_range(S / 10, S / 4)
				var h := _rng.randi_range(S / 12, S / 6)
				var x := _rng.randi_range(0, S - 1)
				var y := _rng.randi_range(0, S - 1)
				for sy in h:
					for sx in w:
						if _rng.randf() < 0.85:
							img.set_pixel((x + sx) % S, (y + sy) % S, c)
			for i in 8:                                   # 常走的抛光路径（更光滑）
				var c2 := Color(0.66, 0.66, 0.66)
				var y0 := _rng.randi_range(0, S - 1)
				for x in S:
					for dy in _rng.randi_range(6, 14):
						img.set_pixel(x, (y0 + dy) % S, c2)
			return img
		"marking":
			_rng.seed = hash(kind + "/" + variant + "/rough")
			var img := Image.create_empty(S, S, true, Image.FORMAT_RGB8)
			img.fill(Color(0.85, 0.85, 0.85))
			for i in 30:                                  # 剥落区粗糙度跳变
				var c := _rng.randf_range(0.45, 0.95)
				var w := _rng.randi_range(8, 26)
				var h := _rng.randi_range(5, 16)
				var x := _rng.randi_range(0, S - 1)
				var y := _rng.randi_range(0, S - 1)
				for sy in h:
					for sx in w:
						if _rng.randf() < 0.8:
							img.set_pixel((x + sx) % S, (y + sy) % S, Color(c, c, c))
			return img
	return null


## 表面纹理套件（VIS-04 接入口）：供已有材质按调用方的 uv/参数取用。
## 返回 {albedo, normal, rough}（Texture2D 或 null）；enabled=false 或未知类返回 {}。
## 与 get_material 共享同一批 TexFactory 缓存键，GPU 资源只建一份。
static func tex_kit(kind: String, variant: String = "") -> Dictionary:
	if not enabled or not SPECS.has(kind):
		return {}
	var spec: Dictionary = SPECS[kind]
	var vars: Array = spec["variants"]
	if variant == "":
		variant = str(vars[0])
	if not vars.has(variant):
		return {}
	var S := TEX_SIZE if quality >= 2 else TEX_SIZE / 2
	var q := mini(quality, 2)
	var out := {}
	var albedo := _make_albedo_image(kind, variant, spec, S)
	out["albedo"] = TexFactory.tex_3d(albedo, "ml_%s_%s_q%d_a" % [kind, variant, q])
	if quality >= 2:
		var nrm := _height_to_normal(_height_from_albedo(albedo), float(spec["nstr"]))
		out["normal"] = TexFactory.tex_3d(nrm, "ml_%s_%s_q%d_n" % [kind, variant, q])
	var rough := _make_rough_image(kind, variant, S)
	if rough != null:
		out["rough"] = TexFactory.tex_3d(rough, "ml_%s_%s_q%d_r" % [kind, variant, q])
	return out


## 低频色块斑驳（大块明暗差异，模拟水痕/褪色）
static func _mottle(img: Image, rng: RandomNumberGenerator, base: Color,
		count: int, size: int, amp: float) -> void:
	var S := img.get_width()
	for i in count:
		var c := base.lightened(_rng.randf_range(-amp, amp))
		var w := _rng.randi_range(size / 3, size)
		var h := _rng.randi_range(size / 3, size)
		var x := _rng.randi_range(0, S - 1)
		var y := _rng.randi_range(0, S - 1)
		for sy in h:
			for sx in w:
				var px := (x + sx) % S
				var py := (y + sy) % S
				var edge := 1.0 - 0.5 * (absf(sx - w * 0.5) / w + absf(sy - h * 0.5) / h)
				img.set_pixel(px, py, img.get_pixel(px, py).lerp(c, clampf(edge, 0.0, 0.8)))


## 顶部向下的挂尘竖痕（重力污迹，计划 B1 要求）
static func _grime_top(img: Image, rng: RandomNumberGenerator, strength: float) -> void:
	var S := img.get_width()
	for i in 7:
		var x := _rng.randi_range(0, S - 1)
		var w := _rng.randi_range(2, 5)
		var len := _rng.randi_range(S / 3, S)
		var c := Color(0.10, 0.10, 0.09)
		for y in len:
			var fade := 1.0 - float(y) / float(len)
			for sx in w:
				var px := (x + sx) % S
				var p := img.get_pixel(px, y % S)
				img.set_pixel(px, y % S, p.lerp(c, strength * fade * 0.5))


## 砖缝图案：砖行 + 灰缝 + 每砖色差 + 底部压痕
static func _brick_pattern(img: Image, rng: RandomNumberGenerator, base: Color, amp: float) -> void:
	var S := img.get_width()
	var rows := 8
	var bh := S / rows
	var bw := S / 4
	var mortar := Color(0.52, 0.50, 0.47)
	for r in rows:
		var off := (bw / 2) * (r % 2)
		for b in 5:
			var x0 := (b * bw + off) % S
			var c := base.lightened(_rng.randf_range(-amp, amp))
			for y in bh - 2:
				for x in bw - 2:
					var px := (x0 + x) % S
					var py := r * bh + y + 1
					var shade := 1.0 - 0.10 * float(bh - 1 - y) / float(bh)  # 砖底压痕
					img.set_pixel(px, py, Color(c.r * shade, c.g * shade, c.b * shade))
	for y in rows:
		for x in S:
			img.set_pixel(x, y * bh, mortar)
			img.set_pixel(x, mini(y * bh + bh - 1, S - 1), mortar)
	for r in rows:
		var off2 := (bw / 2) * (r % 2)
		for x in S:
			var px := (x - off2 + S) % S
			if px % bw == 0:
				img.set_pixel(x, r * bh, mortar)


## 方砖图案（人行道）：板缝 + 每砖明暗
static func _tile_pattern(img: Image, rng: RandomNumberGenerator, base: Color, amp: float) -> void:
	var S := img.get_width()
	var n := 4
	var t := S / n
	var grout := Color(0.42, 0.41, 0.39)
	for ty in n:
		for tx in n:
			var c := base.lightened(_rng.randf_range(-amp, amp))
			for y in t - 2:
				for x in t - 2:
					img.set_pixel(tx * t + x, ty * t + y + 1, c)
	for k in n + 1:
		var v := mini(k * t, S - 1)
		for x in S:
			img.set_pixel(x, v, grout)
		for y in S:
			img.set_pixel(v, y, grout)


## 细颗粒噪声（沥青/橡胶表面）
static func _speckle(img: Image, rng: RandomNumberGenerator, base: Color,
		count: int, amp: float) -> void:
	var S := img.get_width()
	for i in count:
		var c := base.lightened(_rng.randf_range(-amp, amp))
		var x := _rng.randi_range(0, S - 2)
		var y := _rng.randi_range(0, S - 2)
		img.fill_rect(Rect2i(x, y, 2, 2), c)


## 沥青修补块（不规则深色大块）
static func _patch(img: Image, rng: RandomNumberGenerator, base: Color, count: int) -> void:
	var S := img.get_width()
	for i in count:
		var c := base.darkened(_rng.randf_range(0.10, 0.22))
		var w := _rng.randi_range(18, 46)
		var h := _rng.randi_range(10, 30)
		var x := _rng.randi_range(0, S - 1)
		var y := _rng.randi_range(0, S - 1)
		for sy in h:
			for sx in w:
				if _rng.randf() < 0.85:
					img.set_pixel((x + sx) % S, (y + sy) % S, c)


## 高频细噪声（整体颗粒）
static func _noise(img: Image, rng: RandomNumberGenerator, count: int, amp: float) -> void:
	var S := img.get_width()
	for i in count:
		var x := _rng.randi_range(0, S - 1)
		var y := _rng.randi_range(0, S - 1)
		var d := _rng.randf_range(-amp, amp)
		var p := img.get_pixel(x, y)
		img.set_pixel(x, y, Color(p.r + d, p.g + d, p.b + d))


## 横向条纹（金属拉丝）
static func _stripes(img: Image, rng: RandomNumberGenerator, base: Color,
		count: int, amp: float) -> void:
	var S := img.get_width()
	for i in count:
		var y := _rng.randi_range(0, S - 1)
		var c := base.lightened(_rng.randf_range(-amp, amp))
		var th := 1 + (i % 2)
		for x in S:
			for dy in th:
				img.set_pixel(x, (y + dy) % S, c)


## 纵向条纹（树皮沟壑）
static func _stripes_v(img: Image, rng: RandomNumberGenerator, base: Color,
		count: int, amp: float) -> void:
	var S := img.get_width()
	for i in count:
		var x := _rng.randi_range(0, S - 1)
		var c := base.lightened(_rng.randf_range(-amp, amp))
		var th := 1 + (i % 2)
		for y in S:
			for dx in th:
				img.set_pixel((x + dx) % S, y, c)


## 玻璃幕墙分格：淡框线 + 对角高光渐变
static func _glass_panel(img: Image, rng: RandomNumberGenerator, base: Color, window: bool) -> void:
	var S := img.get_width()
	var n := 4 if window else 2
	var t := S / n
	for ty in n:
		for tx in n:
			var c := base.lightened(_rng.randf_range(-0.03, 0.05))
			for y in t:
				for x in t:
					img.set_pixel(tx * t + x, ty * t + y, c)
	var frame := Color(0.16, 0.20, 0.26)
	for k in n + 1:
		var v := mini(k * t, S - 1)
		for i in S:
			img.set_pixel(i, v, frame)
			img.set_pixel(v, i, frame)
	for y in S:   # 斜向天光渐变
		for x in S:
			var d := 0.06 * sin(float(x + y) * 0.05)
			var p := img.get_pixel(x, y)
			img.set_pixel(x, y, Color(p.r + d, p.g + d, p.b + d))


## 车漆金属闪粉（细密亮点）
static func _flake(img: Image, rng: RandomNumberGenerator, base: Color, count: int) -> void:
	var S := img.get_width()
	for i in count:
		var x := _rng.randi_range(0, S - 1)
		var y := _rng.randi_range(0, S - 1)
		var p := img.get_pixel(x, y)
		var lift := _rng.randf_range(0.0, 0.10)
		img.set_pixel(x, y, Color(p.r + lift, p.g + lift, p.b + lift))


## 木板纹：纵向板条 + 木纹线 + 节疤
static func _plank(img: Image, rng: RandomNumberGenerator, base: Color, crate: bool) -> void:
	var S := img.get_width()
	var n := 4 if crate else 5
	var t := S / n
	var dark := base.darkened(0.28)
	for p in n:
		var c := base.lightened(_rng.randf_range(-0.06, 0.06))
		for y in S:
			for x in t - 1:
				var grain := 0.045 * sin(float(y) * 0.35 + float(x) * 0.10 + float(p) * 2.1)
				var px := p * t + x
				var shade := 1.0 if x < t - 3 else 0.86   # 板条右缘阴影
				img.set_pixel(px, y, Color(
					(c.r + grain) * shade, (c.g + grain) * shade, (c.b + grain) * shade))
	for p in range(1, n):
		for y in S:
			img.set_pixel(p * t, y, dark)
	if crate:
		for e in [8, S / 2 - 8, S - 24]:   # 板条箱横带
			for y in 16:
				for x in S:
					img.set_pixel(x, (int(e) + y) % S, dark)


## 由反照率亮度生成高度图（法线推导的输入）
static func _height_from_albedo(src: Image) -> Image:
	var S := src.get_width()
	var out := Image.create_empty(S, S, false, Image.FORMAT_RGB8)
	for y in S:
		for x in S:
			var p := src.get_pixel(x, y)
			var l := p.r * 0.299 + p.g * 0.587 + p.b * 0.114
			out.set_pixel(x, y, Color(l, l, l))
	return out


## 高度图 → 法线图（Sobel；与 Main._height_to_normal 同算法的静态实现）
static func _height_to_normal(src: Image, strength: float) -> Image:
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


static func stats_text() -> String:
	return "MaterialLibrary quality=%d materials=%d built=%d cache_hits=%d normals=%d" % [
		quality, stats["materials"], stats["built"], stats["cache_hits"], stats["normals_built"],
	]
