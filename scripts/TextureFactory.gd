extends RefCounted
## ---------------------------------------------------------------------------
## VIS-01 程序贴图统一工厂（Mipmap / 缓存治理）
## ---------------------------------------------------------------------------
## 本项目所有贴图都在运行时程序化生成（无外部图片资源）。
## 原实现里贴图直接 ImageTexture.create_from_image(img) 上传，存在两个问题：
##
## 1. Image.create_empty(w, h, true, fmt) 会预留 mipmap 链的存储空间，
##    但"预留 ≠ 生成"——如果忘了调 img.generate_mipmaps()，
##    上传的是一条全零的 mipmap 链（Godot 4.7 实测 has_mipmaps() 仍返回 true），
##    一旦材质开了 Mipmap 采样，远景就会采样到黑色/全透明。
##    已踩坑案例：tex_blood（_make_splat_image）从未调过 generate_mipmaps。
## 2. 同一张图在不同地方重复 create_from_image 会创建多份 GPU 资源。
##
## 本工厂统一收口：
##   - tex_3d()  3D 材质贴图（ALBEDO / NORMAL / 立面）：上传前强制从第 0 层
##     重新生成一遍 mipmap（对已生成过的图是幂等重算，代价一次性约几十毫秒）。
##   - tex_fx()  FX / 贴花（弹孔 / 血迹 / 闪光 / 柔光）：默认原样直通，
##     不改变既有采样行为；gen_mipmaps=true 时仅补齐缺失的生成步骤。
##   - cache     按 key 复用 ImageTexture，同一纹理只建一份。
##   - stats     计数器，供自检脚本与报告核对。
##
## 一键回退：TextureFactory.enabled = false → 所有方法等价于直接
## ImageTexture.create_from_image(img)（与改造前逐字节相同的旧行为）。
## 也可直接 git revert 本次提交回到改造前。

static var enabled := true
static var cache: Dictionary = {}
static var stats := {
	"created": 0,        # 实际新建的 ImageTexture 数
	"cache_hits": 0,     # 命中缓存的次数
	"mipmap_regen": 0,   # 上传前补做 mipmap 生成的次数
	"mipmap_failed": 0,  # 生成失败次数（NPOT 压缩格式等极端情况）
}


## 3D 材质贴图：ALBEDO / NORMAL / 立面等会被缩小、斜视、远观的纹理。
## key 传非空字符串时启用缓存（同一纹理只创建一份 GPU 资源）。
## 无论图上是否已预留 mipmap 链，都从第 0 层幂等重算一遍：
## 覆盖"预留了空间但从未生成"的全零链（has_mipmaps() 无法区分两种状态）。
static func tex_3d(img: Image, key: String = "") -> ImageTexture:
	if key != "" and cache.has(key):
		stats["cache_hits"] += 1
		return cache[key]
	if enabled:
		# 从第 0 层重新生成整条链（未预留的图会自动分配链再生成）
		if img.generate_mipmaps() == OK:
			stats["mipmap_regen"] += 1
		else:
			stats["mipmap_failed"] += 1
			push_warning("TextureFactory: mipmap 生成失败 key=%s" % key)
	var t := ImageTexture.create_from_image(img)
	if key != "":
		cache[key] = t
	stats["created"] += 1
	return t


## FX / 贴花贴图：弹孔、血迹、闪光、柔光这类特殊透明贴图。
## gen_mipmaps=false：完全直通（材质层采样策略由各材质自管，不受本工厂影响）。
## gen_mipmaps=true：仅补一次 mipmap 生成（未预留链的图会自动分配），修复
## "全零链"隐患；材质若只用 FILTER_LINEAR（只采第 0 层），画面不会有任何变化。
static func tex_fx(img: Image, key: String = "", gen_mipmaps := false) -> ImageTexture:
	if key != "" and cache.has(key):
		stats["cache_hits"] += 1
		return cache[key]
	if enabled and gen_mipmaps:
		if img.generate_mipmaps() == OK:
			stats["mipmap_regen"] += 1
		else:
			stats["mipmap_failed"] += 1
	var t := ImageTexture.create_from_image(img)
	if key != "":
		cache[key] = t
	stats["created"] += 1
	return t


static func clear_cache() -> void:
	cache.clear()


static func stats_text() -> String:
	return "TextureFactory created=%d cache_hits=%d mipmap_regen=%d mipmap_failed=%d" % [
		stats["created"], stats["cache_hits"], stats["mipmap_regen"], stats["mipmap_failed"],
	]
