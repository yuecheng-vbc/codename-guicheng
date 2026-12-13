extends SceneTree
## VIS-01 自检脚本：工厂单元测试 + 游戏内贴图断言 + 城市布局指纹
## 用法：
##   godot --headless --path . -s scripts/self_check.gd
## 输出：
##   [SELFCHK] PASS/FAIL/INFO 行 + 最后一行 FINGERPRINT <sha256>
## 指纹用途：对比改造前（main）与改造后（feature/visual-upgrade）的城市静态布局
## 是否逐节点一致——证明 rng 消耗、建筑/树/灯/碰撞位置零变化（计划硬性保护规则）。
## 注意：只统计静态子树，排除车辆/行人/警察/直升机/红绿灯读秒/Quality 横幅等
## 随物理与时间变化的动态节点，否则指纹必然不同。

# 动态子树黑名单：这些脚本挂接的节点及其后代随时间变化，不参与指纹
const DYNAMIC_SCRIPTS := [
	"Car.gd", "Police.gd", "PoliceHQ.gd", "Heavy.gd", "Helicopter.gd",
	"PlayerHeli.gd", "Player.gd", "CityTraffic.gd", "Yacht.gd",
	"TrafficLights.gd", "Quality.gd", "Sfx.gd", "Minimap.gd",
]

var fails := 0
var checks := 0


func _initialize() -> void:
	print("[SELFCHK] === VIS-01 self check (headless) ===")
	# VIS-04 诊断开关：ML_OFF=1 在建城前关材质库，用于隔离"指纹变化是否与 ML 有关"
	if OS.get_environment("ML_OFF") == "1":
		if ResourceLoader.exists("res://scripts/visual/MaterialLibrary.gd"):
			(load("res://scripts/visual/MaterialLibrary.gd") as GDScript).set("enabled", false)
			print("[SELFCHK] INFO ML_OFF=1 -> MaterialLibrary disabled before city build")
	_unit_tests()
	await process_frame
	var city: Node = (load("res://main.tscn") as PackedScene).instantiate()
	# 第 0 帧捕获：Main._ready 同步建城完毕，行人摆臂/车辆物理/Quality 横幅
	# 都还没跑第一帧——任何时间驱动的状态都停在确定性初始值
	root.add_child(city)
	var fp := _fingerprint(city)
	print("FINGERPRINT %s" % fp.sha256_text())
	_ingame_checks(city)
	print("[SELFCHK] checks=%d fails=%d" % [checks, fails])
	print("[SELFCHK] done")
	quit(1 if fails > 0 else 0)


func _check(cond: bool, name: String) -> void:
	checks += 1
	if cond:
		print("[SELFCHK] PASS %s" % name)
	else:
		fails += 1
		print("[SELFCHK] FAIL %s" % name)


## ---------------------------------------------------------------- 工厂单元测试
func _unit_tests() -> void:
	if not ResourceLoader.exists("res://scripts/TextureFactory.gd"):
		print("[SELFCHK] INFO TextureFactory 不存在（main 分支状态），跳过单元测试")
		return
	var TF: GDScript = load("res://scripts/TextureFactory.gd")

	# T1 enabled=false 逐字节等价旧行为：直通不补 mipmap
	TF.set("enabled", false)
	var img_a := Image.create_empty(96, 96, true, Image.FORMAT_RGBA8)
	img_a.fill(Color(0.3, 0, 0, 0.5))
	var t_a: ImageTexture = TF.call("tex_fx", img_a, "t1")
	_check(t_a != null and t_a.get_size() == Vector2(96, 96), "T1 disabled passthrough returns texture")

	# T2 enabled=true 修复全零链：level1 出现非零字节（改造前全零）
	TF.set("enabled", true)
	var img_b := Image.create_empty(96, 96, true, Image.FORMAT_RGBA8)
	img_b.fill(Color(0.3, 0, 0, 0.5))
	var t_b: ImageTexture = TF.call("tex_fx", img_b, "t2", true)
	var img_check: Image = t_b.get_image()
	var level0_size := 96 * 96 * 4
	var data := img_check.get_data()
	var level1_nonzero := false
	for i in range(level0_size, mini(level0_size * 2, data.size())):
		if data[i] != 0:
			level1_nonzero = true
			break
	_check(img_check.has_mipmaps() and level1_nonzero, "T2 zeroed chain fixed (level1 nonzero)")

	# T3 缓存：同 key 返回同一实例
	var c0: int = TF.get("stats")["cache_hits"]
	var t_c1: ImageTexture = TF.call("tex_3d", _mk_test_img(), "t3")
	var t_c2: ImageTexture = TF.call("tex_3d", _mk_test_img(), "t3")
	var hits: int = TF.get("stats")["cache_hits"]
	_check(t_c1 == t_c2 and hits >= c0 + 1, "T3 cache returns same instance")

	# T4 NPOT + alpha 经工厂路径可生成 mipmap
	var img_np := Image.create_empty(96, 48, true, Image.FORMAT_RGBA8)
	img_np.fill(Color(1, 1, 1, 1))
	var t_np: ImageTexture = TF.call("tex_3d", img_np, "t4")
	_check(t_np != null and t_np.get_image().has_mipmaps(), "T4 NPOT mipmap via factory")

	# 恢复默认，避免影响后续流程
	TF.set("enabled", true)

	# ---------------------------------------------------------------- VIS-03 材质库
	if not ResourceLoader.exists("res://scripts/visual/MaterialLibrary.gd"):
		print("[SELFCHK] INFO MaterialLibrary 不存在（main 分支状态），跳过 ML 测试")
		return
	var ML: GDScript = load("res://scripts/visual/MaterialLibrary.gd")

	# T5 全部种类可构建；未知类/变体返回 null
	var kinds: Array = ML.get("SPECS").keys()
	var all_ok := true
	for k in kinds:
		if ML.call("get_material", str(k)) == null:
			all_ok = false
	_check(all_ok and kinds.size() >= 13, "T5 all %d kinds build" % kinds.size())
	_check(ML.call("get_material", "nope") == null, "T5b unknown kind -> null")
	_check(ML.call("get_material", "brick", "nope") == null, "T5c unknown variant -> null")

	# T6 缓存：同 (kind,variant) 返回同一实例
	var h0: int = ML.get("stats")["cache_hits"]
	var m1: StandardMaterial3D = ML.call("get_material", "brick", "red")
	var m2: StandardMaterial3D = ML.call("get_material", "brick", "red")
	_check(m1 == m2 and int(ML.get("stats")["cache_hits"]) >= h0 + 1, "T6 material cache same instance")

	# T7 确定性：清缓存重建，反照率纹理逐字节一致（固定种子 RNG）
	var tex_a: Texture2D = m1.get("albedo_texture")
	var bytes_a: PackedByteArray = (tex_a.get_image() as Image).get_data()
	ML.call("clear_cache")
	var m3: StandardMaterial3D = ML.call("get_material", "brick", "red")
	var tex_b: Texture2D = m3.get("albedo_texture")
	var bytes_b: PackedByteArray = (tex_b.get_image() as Image).get_data()
	_check(bytes_a == bytes_b, "T7 deterministic rebuild (bytes equal)")

	# T8 质量档位：低档无法线、纹理减半；高档有法线
	ML.call("set_quality", 0)
	var m_low: StandardMaterial3D = ML.call("get_material", "sidewalk", "tile")
	var tex_low: Texture2D = m_low.get("albedo_texture")
	_check(not bool(m_low.get("normal_enabled")) and tex_low.get_size().x == 128,
		"T8a low tier: no normal, 128px")
	ML.call("set_quality", 2)
	var m_high: StandardMaterial3D = ML.call("get_material", "sidewalk", "tile")
	var tex_high: Texture2D = m_high.get("albedo_texture")
	_check(bool(m_high.get("normal_enabled")) and tex_high.get_size().x == 256,
		"T8b high tier: normal + 256px")

	# T9 湿润响应：沥青全湿后粗糙度下降
	var m_as: StandardMaterial3D = ML.call("get_material", "asphalt", "fresh")
	var r_dry: float = m_as.roughness
	ML.call("apply_wetness", m_as, 1.0)
	var r_wet: float = m_as.roughness
	_check(r_wet < r_dry - 0.2, "T9 wetness lowers roughness (%.2f -> %.2f)" % [r_dry, r_wet])

	# T10 一键回退：enabled=false 返回无纹理纯色材质
	ML.set("enabled", false)
	ML.call("clear_cache")
	var m_off: StandardMaterial3D = ML.call("get_material", "concrete", "clean")
	_check(m_off.get("albedo_texture") == null and not bool(m_off.get("normal_enabled")),
		"T10 disabled returns plain material")
	ML.set("enabled", true)
	ML.call("clear_cache")
	ML.call("set_quality", 2)

	# T11 表面纹理套件（VIS-04 接入口）：asphalt 有粗糙度图；disabled 返回空
	var kit: Dictionary = ML.tex_kit("asphalt", "fresh")
	_check(not kit.is_empty() and kit.get("albedo") != null and kit.get("rough") != null,
		"T11a asphalt kit has albedo+rough")
	var kit_ln: Dictionary = ML.tex_kit("marking", "worn")
	_check(not kit_ln.is_empty() and kit_ln.get("albedo") != null, "T11b marking kit albedo")
	ML.set("enabled", false)
	_check(bool(ML.tex_kit("asphalt", "fresh").is_empty()), "T11c disabled kit -> empty")
	ML.set("enabled", true)
	ML.call("set_quality", 2)
	ML.call("clear_cache")


func _mk_test_img() -> Image:
	var img := Image.create_empty(64, 64, true, Image.FORMAT_RGB8)
	img.fill(Color(0.5, 0.5, 0.5))
	return img


## ---------------------------------------------------------------- 游戏内断言
func _ingame_checks(city: Node) -> void:
	# 血迹贴图：feature 分支应有有效 mipmap 链（level1 非零）；main 分支为已知旧态，仅 INFO
	var tex_blood: ImageTexture = city.get("tex_blood")
	if tex_blood == null:
		_check(false, "ingame tex_blood exists")
		return
	var img := tex_blood.get_image()
	var level0_size: int = img.get_width() * img.get_height() * 4
	var data := img.get_data()
	var level1_nonzero := false
	for i in range(level0_size, mini(level0_size * 2, data.size())):
		if data[i] != 0:
			level1_nonzero = true
			break
	if ResourceLoader.exists("res://scripts/TextureFactory.gd"):
		_check(img.has_mipmaps() and level1_nonzero, "ingame tex_blood level1 nonzero (fix landed)")
	else:
		print("[SELFCHK] INFO main-state tex_blood level1_nonzero=%s（旧态，预期全零）" % level1_nonzero)
	# 其余关键贴图非空
	for k in ["tex_asphalt", "tex_sidewalk", "tex_grass", "tex_shop", "tex_glass"]:
		var t: ImageTexture = city.get(k)
		_check(t != null and t.get_size().x > 0, "ingame %s valid" % k)
	var st: Array = city.get("style_textures")
	_check(st != null and st.size() == 6, "ingame 6 facade styles")

	# ---- VIS-05 树视觉重建校验 ----
	# 1) 旧树 MultiMesh 已被移除（TreeGenerator 启用时）
	# 2) 新 TreeVis_* MultiMesh 的实例位置集合 == tree_positions 集合（位置零变化）
	var tg_on := true
	if ResourceLoader.exists("res://scripts/visual/TreeGenerator.gd"):
		tg_on = bool((load("res://scripts/visual/TreeGenerator.gd") as GDScript).get("enabled"))
	var old_left := 0
	var new_origins := PackedVector3Array()
	for n in city.find_children("*", "MultiMeshInstance3D", true, false):
		if n.name in ["TreeTrunksMM", "TreeLeavesMM"]:
			old_left += 1
		elif str(n.name).begins_with("TreeVis"):
			var mm: MultiMesh = (n as MultiMeshInstance3D).multimesh
			for i in mm.instance_count:
				new_origins.append(mm.get_instance_transform(i).origin)
	if tg_on:
		_check(old_left == 0, "tree old MultiMesh removed by TreeGen")
		# 汇总两处 tree_positions（内城/公园/外圈 + 外城绿带）
		var want := PackedVector3Array()
		if city.get("tree_positions") != null:
			want.append_array(city.get("tree_positions"))
		for n2 in city.get_children():
			if n2.get_script() != null and str(n2.get_script().resource_path).contains("OuterCity"):
				if n2.get("tree_positions") != null:
					want.append_array(n2.get("tree_positions"))
		if want.size() > 0:
			# 逻辑层校验（无头可用）：TreeGen 报告的重生数 == 位置总数
			var tg: GDScript = load("res://scripts/visual/TreeGenerator.gd")
			var tg_stats: Dictionary = tg.get("stats")
			_check(int(tg_stats.get("replaced", 0)) == want.size(),
				"tree replaced count == positions (%d)" % want.size())
			# 位置回读校验：MultiMesh 实例数据走 RenderingServer，无头模式下
			# 不持久（读回全零，已实测），仅在真机渲染时逐棵校验
			if DisplayServer.get_name() != "headless":
				var got := {}
				for o in new_origins:
					got["%.1f,%.1f,%.1f" % [o.x, o.y, o.z]] = true
				var miss := 0
				for w in want:
					if not got.has("%.1f,%.1f,%.1f" % [w.x, w.y, w.z]):
						miss += 1
				_check(miss == 0 and got.size() == want.size(),
					"tree positions preserved (%d trees, miss=%d)" % [want.size(), miss])
			else:
				print("[SELFCHK] INFO headless: MultiMesh data not persisted, skip origin readback")
		else:
			print("[SELFCHK] INFO tree_positions 为空（旧树状态），跳过位置校验")
	else:
		print("[SELFCHK] INFO TreeGenerator 未启用，跳过树校验")


## ---------------------------------------------------------------- 布局指纹
func _fingerprint(city: Node) -> String:
	var lines: Array[String] = []
	_count_walk(city, lines, false)
	lines.sort()
	return "\n".join(lines)


func _is_dynamic(n: Node) -> bool:
	var s: Script = n.get_script()
	if s == null:
		return false
	var p := s.resource_path
	for d in DYNAMIC_SCRIPTS:
		if p.ends_with(d):
			return true
	return false


func _count_walk(n: Node, lines: Array[String], dynamic: bool) -> void:
	var dyn := dynamic or _is_dynamic(n)
	if not dyn:
		var cls := n.get_class()
		if cls == "MultiMeshInstance3D":
			var mm: MultiMesh = (n as MultiMeshInstance3D).multimesh
			if mm != null:
				lines.append("MMI|%d|%d" % [mm.instance_count, int(mm.transform_format)])
				if mm.transform_format == MultiMesh.TRANSFORM_3D:
					for i in mm.instance_count:
						var o := mm.get_instance_transform(i).origin
						lines.append("MM|%d|%.2f|%.2f|%.2f" % [i * 0, o.x, o.y, o.z])
		elif cls == "MeshInstance3D" or cls == "CollisionShape3D" or cls == "CollisionPolygon3D":
			var n3 := n as Node3D
			var gp := n3.global_position if n3.is_inside_tree() else n3.position
			lines.append("%s|%.2f|%.2f|%.2f" % [cls, gp.x, gp.y, gp.z])
		elif cls == "Label3D":
			var l3 := n as Label3D
			var gp2 := l3.global_position if l3.is_inside_tree() else l3.position
			lines.append("Label3D|%s|%.2f|%.2f|%.2f" % [l3.text, gp2.x, gp2.y, gp2.z])
		elif cls == "OmniLight3D" or cls == "SpotLight3D" or cls == "DirectionalLight3D":
			var l := n as Light3D
			var gp3 := l.global_position if l.is_inside_tree() else l.position
			lines.append("%s|%.2f|%.2f|%.2f|%.2f" % [cls, gp3.x, gp3.y, gp3.z, l.light_energy])
	for c in n.get_children():
		_count_walk(c, lines, dyn)
