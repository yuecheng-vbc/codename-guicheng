extends Node3D
## 剧情世界搭建（StoryWorld）
## ---------------------------------------------------------------------------
## - 机场小场景（城市西侧外围，只在剧情模式生成）
## - 注册语义位置（WorldLocationRegistry）
## - 占领设施目标 + 卫兵的生成 / 清理
## 不改现有城市布局；自由模式不创建本节点。

const OccupationTarget = preload("res://scripts/story/OccupationTarget.gd")
const PoliceAssault = preload("res://scripts/story/PoliceAssault.gd")
const CompanionController = preload("res://scripts/story/CompanionController.gd")
const BankHeist = preload("res://scripts/story/BankHeist.gd")
const SiegeAssault = preload("res://scripts/story/SiegeAssault.gd")
const RegionalHQ = preload("res://scripts/story/RegionalHQ.gd")
const TankChase = preload("res://scripts/story/TankChase.gd")
const IntelContact = preload("res://scripts/story/IntelContact.gd")
const DockMission = preload("res://scripts/story/DockMission.gd")
const IslandMission = preload("res://scripts/story/IslandMission.gd")

var main: Node
var player: Node
var reg: Node                     # WorldLocationRegistry
var enc: Node                     # StoryEncounter
var boot: Node                    # StoryBootstrap（对话 / 奖励桥接）

var assault: Node = null          # M03/M04 警局攻坚
var companion: Node = null        # M05/M06 长官
var heist: Node = null            # M07 金库
var siege: Node = null            # M08 六星围剿
var hq: Node = null               # M09 地区指挥部
var tank: Node = null             # M10 铁甲追猎
var intel: Node = null            # M11 情报站
var dock: Node = null             # M12 码头
var island: Node = null           # M13 岛屿

var targets: Array = []           # OccupationTarget 节点
var spawned := false

var fade_layer: CanvasLayer = null
var fade_rect: ColorRect = null
var epilogue_done := false

func setup(m: Node, p: Node, registry: Node, bootstrap: Node = null) -> void:
	main = m
	player = p
	reg = registry
	boot = bootstrap
	_build_fade()
	enc = load("res://scripts/story/StoryEncounter.gd").new()
	enc.name = "StoryEncounter"
	add_child(enc)
	enc.setup(main, player)
	# ---- 第二章模块（M03-M07）：只做世界侧，不推进任务 ----
	assault = PoliceAssault.new()
	assault.name = "PoliceAssault"
	add_child(assault)
	assault.setup(main, player, self)
	companion = CompanionController.new()
	companion.name = "CompanionController"
	add_child(companion)
	companion.setup(main, player, self, reg, boot)
	heist = BankHeist.new()
	heist.name = "BankHeist"
	add_child(heist)
	heist.setup(main, player, self, reg, boot)
	# ---- 第三章模块（M08-M10）----
	siege = SiegeAssault.new()
	siege.name = "SiegeAssault"
	add_child(siege)
	siege.setup(main, player, self, reg, boot)
	hq = RegionalHQ.new()
	hq.name = "RegionalHQ"
	add_child(hq)
	hq.setup(main, player, self, reg, boot)
	tank = TankChase.new()
	tank.name = "TankChase"
	add_child(tank)
	tank.setup(main, player, self, reg, boot)
	# ---- 第四章模块（M11-M13）----
	intel = IntelContact.new()
	intel.name = "IntelContact"
	add_child(intel)
	intel.setup(main, player, self, reg, boot)
	dock = DockMission.new()
	dock.name = "DockMission"
	add_child(dock)
	dock.setup(main, player, self, reg, boot)
	island = IslandMission.new()
	island.name = "IslandMission"
	add_child(island)
	island.setup(main, player, self, reg, boot)

## 任务动作转发（M03 警局 / M05-06 长官 / M07 金库 / M08-10 围剿-指挥部-坦克）
func module_action(module: String, verb: String) -> void:
	match module:
		"police_assault":
			if assault != null and is_instance_valid(assault):
				assault.call(verb)
		"commander":
			if companion != null and is_instance_valid(companion):
				companion.call(verb)
		"bank":
			if heist != null and is_instance_valid(heist):
				heist.call(verb)
		"siege":
			if siege != null and is_instance_valid(siege):
				siege.call(verb)
		"hq":
			if hq != null and is_instance_valid(hq):
				hq.call(verb)
		"tank":
			if tank != null and is_instance_valid(tank):
				tank.call(verb)
		"intel":
			if intel != null and is_instance_valid(intel):
				intel.call(verb)
		"dock":
			if dock != null and is_instance_valid(dock):
				dock.call(verb)
		"island":
			if island != null and is_instance_valid(island):
				island.call(verb)
		_:
			push_warning("[Story] 未知剧情模块: %s" % module)

## 存档：世界侧额外状态（银行 / 长官 / 围剿 / 指挥部 / 坦克 / 情报 / 码头 / 岛屿）
func snapshot_extra() -> Dictionary:
	return {
		"bank": heist.snapshot() if heist != null else {},
		"companion": companion.snapshot() if companion != null else {},
		"siege": siege.snapshot() if siege != null and siege.has_method("snapshot") else {},
		"hq": hq.snapshot() if hq != null and hq.has_method("snapshot") else {},
		"tank": tank.snapshot() if tank != null and tank.has_method("snapshot") else {},
		"intel": {"done": bool(intel.get("done"))} if intel != null else {},
		"dock": {"secured": bool(dock.get("secured"))} if dock != null else {},
		"island": {"gate": bool(island.get("gate_reached")),
			"boss_down": bool(island.get("boss_down")),
			"evidence": bool(island.get("evidence"))} if island != null else {},
	}

func apply_save_extra(data: Dictionary, mission_id: String) -> void:
	if heist != null:
		heist.apply_save(data.get("bank", {}))
	if companion != null:
		companion.apply_save(mission_id, data.get("companion", {}))

# ---------------------------------------------------------------- 转场黑幕
func _build_fade() -> void:
	if fade_layer != null:
		return
	fade_layer = CanvasLayer.new()
	fade_layer.name = "StoryFade"
	fade_layer.layer = 90
	add_child(fade_layer)
	fade_rect = ColorRect.new()
	fade_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	fade_rect.color = Color(0.0, 0.0, 0.0, 0.0)
	fade_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fade_layer.add_child(fade_rect)

func fade_out(dur := 0.5) -> void:
	if fade_rect == null:
		return
	fade_rect.color.a = 1.0
	var tw := create_tween()
	fade_rect.color.a = 0.0
	tw.tween_property(fade_rect, "color:a", 1.0, maxf(0.05, dur))

func fade_in(dur := 0.7) -> void:
	if fade_rect == null:
		return
	var tw := create_tween()
	tw.tween_property(fade_rect, "color:a", 0.0, maxf(0.05, dur))

# ---------------------------------------------------------------- 死亡重置
## 玩家倒下：停掉会跨地图追击的剧情单位（六星敌机 / 坦克），并让警局小队撤离。
## 任务进度是否重置由 StoryBootstrap 决定（只重置 M08/M10，避免终端/金库软锁）。
func on_story_death(mission_id: String) -> void:
	var st = main.get("station") if main != null else null
	if st != null and is_instance_valid(st) and st.has_method("despawn_all"):
		st.call("despawn_all")
	if mission_id == "M08" and siege != null and is_instance_valid(siege):
		siege.call("abort")
	elif mission_id == "M10" and tank != null and is_instance_valid(tank):
		tank.call("abort")

# ---------------------------------------------------------------- 结局世界状态
## 通关后：在银行/警局/指挥部/机场/岛屿插上绿色旗帜，表示控制权恢复。
## 只做视觉与叙事反馈，不改交通/AI/通缉；读档会按 campaign_completed 重新应用。
func apply_epilogue() -> void:
	if epilogue_done:
		return
	epilogue_done = true
	var spots := [
		["bank_outer_rally", Vector3(8.0, 0.0, 4.0)],
		["police_station_entry", Vector3(-8.0, 0.0, 4.0)],
		["regional_hq_entry", Vector3(-4.0, 0.0, -6.0)],
		["airport_spawn", Vector3(5.0, 0.0, 4.0)],
		["island_extraction", Vector3(5.0, 0.0, 3.0)],
	]
	for sp in spots:
		if not reg.has(str(sp[0])):
			continue
		var pos: Vector3 = reg.pos(str(sp[0])) + (sp[1] as Vector3)
		_plant_flag(pos)

func _plant_flag(pos: Vector3) -> void:
	var steel := _mat(Color(0.34, 0.35, 0.36), 0.5, 0.6)
	var pole := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.06
	cm.bottom_radius = 0.08
	cm.height = 4.0
	pole.mesh = cm
	pole.material_override = steel
	pole.position = pos + Vector3(0.0, 2.0, 0.0)
	add_child(pole)
	var cloth := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(1.35, 0.85, 0.05)
	cloth.mesh = bm
	var green := StandardMaterial3D.new()
	green.albedo_color = Color(0.12, 0.52, 0.26)
	green.emission_enabled = true
	green.emission = Color(0.10, 0.38, 0.18)
	green.emission_energy_multiplier = 0.5
	green.roughness = 0.8
	cloth.material_override = green
	cloth.position = pos + Vector3(0.70, 3.55, 0.0)
	add_child(cloth)
	var l := OmniLight3D.new()
	l.position = pos + Vector3(0.0, 3.2, 0.0)
	l.light_color = Color(0.35, 1.0, 0.5)
	l.light_energy = 0.5
	l.omni_range = 7.0
	add_child(l)

# ---------------------------------------------------------------- 位置注册
func register_locations() -> void:
	if main == null:
		return
	var shop = main.get("shop")
	var bank = main.get("bank")
	var station = main.get("station")
	var river = main.get("River")
	if shop != null and is_instance_valid(shop):
		reg.register("weapon_shop_entry", (shop as Node3D).global_position,
			{"scene": "city"})
	if bank != null and is_instance_valid(bank):
		var bp: Vector3 = (bank as Node3D).global_position
		reg.register("bank_vault_door",
			(bank as Node3D).call("vault_door_pos"), {"scene": "city"})
		# 银行正门在 local z=+14；门前的街沿广场在 z≈+18（不是马路正中）
		reg.register("bank_outer_rally", bp + Vector3(0.0, 0.0, 18.0), {"scene": "city"})
		reg.register("bank_funds_pickup", bp + Vector3(0.0, 0.0, -10.2), {"scene": "city"})
	if station != null and is_instance_valid(station):
		var sp: Vector3 = (station as Node3D).global_position
		# 局前广场在 local z>10（正门在 z=+10），入口标记放在院门里侧
		reg.register("police_station_entry", sp + Vector3(0.0, 0.0, 18.0), {"scene": "city"})
		reg.register("police_station_roof", sp + Vector3(-2.0, 10.6, 0.0), {"scene": "city"})
		reg.register("police_helicopter_pad", sp + Vector3(-2.0, 10.7, 0.0), {"scene": "city"})
		# 一层指挥席终端（与 PoliceAssault 的位置一致）
		reg.register("police_control_console", sp + Vector3(-10.4, 1.4, -3.2), {"scene": "city"})
	if shop != null and is_instance_valid(shop):
		# 会合点：军火店门前的街沿（不是马路正中）
		reg.register("commander_meet_point",
			(shop as Node3D).global_position + Vector3(5.0, 0.0, 10.0), {"scene": "city"})
	if river != null and is_instance_valid(river):
		# 四座桥的内外两端（东西南北主轴），供 M10 桥梁判定使用
		for axis in ["x", "z"]:
			for sgn in [1.0, -1.0]:
				var inner := Vector3(150.0 * sgn, 0.1, 0.0) if axis == "x" \
					else Vector3(0.0, 0.1, 150.0 * sgn)
				var outer := Vector3(330.0 * sgn, 0.1, 0.0) if axis == "x" \
					else Vector3(0.0, 0.1, 330.0 * sgn)
				reg.register("bridge_%s_%s_entry" % [axis, "p" if sgn > 0.0 else "n"],
					inner, {"scene": "city"})
				reg.register("bridge_%s_%s_exit" % [axis, "p" if sgn > 0.0 else "n"],
					outer, {"scene": "city"})
	# 占领设施位置（滨河绿带，空旷、可达、离主路近）
	reg.register("occupation_relay_01", Vector3(286.0, 0.2, 150.0), {"scene": "city"})
	reg.register("occupation_supply_01", Vector3(-286.0, 0.2, -150.0), {"scene": "city"})
	reg.register("occupation_checkpoint_01", Vector3(150.0, 0.2, 286.0), {"scene": "city"})

	# ---- 第三章（M08-M10）----
	# 突围区：城南内环路边（银行往南约 190m），玩家从银行突围后到这里集结
	reg.register("siege_escape_zone", Vector3(40.0, 0.2, 160.0), {"scene": "city"})
	# 地区指挥部：外城 (40,360) 街区临街一侧（x=0 外环大道东侧人行道）
	reg.register("regional_hq_entry", Vector3(9.0, 0.3, 352.0), {"scene": "city"})
	# 指挥终端在主楼大门旁的雨棚下（避开沙袋/路障/守军刷新位）
	reg.register("regional_hq_control", Vector3(10.6, 0.3, 350.0), {"scene": "city"})
	# 主楼一层（楼内守军战场）与楼梯口
	reg.register("regional_hq_interior", Vector3(21.0, 0.27, 352.0), {"scene": "city"})
	reg.register("regional_hq_stairs", Vector3(14.4, 0.27, 341.4), {"scene": "city"})
	# 地区司令：主楼二层指挥室
	reg.register("regional_boss_room", Vector3(29.0, 4.27, 359.0), {"scene": "city"})
	# 坦克出生与逃生车：外环大道 x=0 / 南桥路口一带
	reg.register("tank_spawn_road", Vector3(0.0, 0.2, 400.0), {"scene": "city"})
	reg.register("tank_escape_vehicle", Vector3(-6.0, 0.2, 396.0), {"scene": "city"})
	# 南桥三段：外侧引道 → 桥面 → 内侧安全出口（与 River.BRIDGES 的 S 桥一致）
	reg.register("tank_escape_bridge_entry", Vector3(0.0, 2.5, 322.0), {"scene": "city"})
	reg.register("tank_escape_bridge_span", Vector3(0.0, 5.0, 229.0), {"scene": "city"})
	reg.register("tank_escape_bridge_safe_exit", Vector3(0.0, 2.0, 148.0), {"scene": "city"})

	# ---- 第四章（M11-M13）----
	# 情报站：停车场东北角（底商棚屋，不新增大场景）
	reg.register("intel_safehouse", Vector3(62.0, 0.2, 62.0), {"scene": "city"})
	# 码头：复用 River 的内岸码头（pier z=26）与游艇，仅在水岸加终端/守卫
	reg.register("dock_entry", Vector3(170.0, 0.2, 26.0), {"scene": "city"})
	reg.register("dock_console", Vector3(172.0, 0.2, 26.0), {"scene": "city"})
	reg.register("dock_boat_boarding", Vector3(177.0, 0.4, 26.0), {"scene": "city"})
	# 海岛：同场景远区（中心 z=1600，岛面 y=1.2），避免常驻城市扩图
	reg.register("island_landing", Vector3(0.0, 1.4, 904.0), {"scene": "island"})
	reg.register("island_return_dock", Vector3(0.0, 1.4, 896.0), {"scene": "island"})
	reg.register("island_villa_gate", Vector3(0.0, 1.4, 1010.0), {"scene": "island"})
	reg.register("island_boss_room", Vector3(0.0, 1.4, 1042.0), {"scene": "island"})
	reg.register("island_evidence", Vector3(6.0, 1.4, 1048.0), {"scene": "island"})
	reg.register("island_extraction", Vector3(-30.0, 1.4, 1062.0), {"scene": "island"})

# ---------------------------------------------------------------- 机场（精简）
## 布景机场已删除：可驾驶的城北国际机场（Airport.gd，x=0 大道向北）是唯一机场。
## 这里只保留剧情需要的位置注册与出发用车，全部指向城北机场。
func build_airport() -> void:
	var gate := Vector3(0.0, 0.0, -704.0)      # 机场大门（连接大道与南围界交口）
	# 出发用车：停在门岗旁，玩家开局可直接开走
	var car: Node3D = main._make_car(Color(0.16, 0.4, 0.6), "jeep")
	car.position = gate + Vector3(14.0, 0.12, 8.0)
	car.rotation.y = PI * 0.5
	add_child(car)
	main.register_parked_car(car, Color(0.16, 0.4, 0.6), false)

	# 剧情位置：出生点 = 大门内侧广场，出口 = 连接大道南段
	reg.register("airport_spawn", gate + Vector3(0.0, 0.3, 6.0), {"scene": "city"})
	reg.register("airport_exit", Vector3(0.0, 0.2, -620.0), {"scene": "city"})

# ---------------------------------------------------------------- 占领目标
func spawn_targets() -> void:
	if spawned:
		return
	spawned = true
	var specs := [
		# id / 设施类型 / 交互文案 / 坐标键 / 守军人数 / 守军血量
		# M02 是玩家第一次啃据点：人数与血量都上调，且同据点会联动（见 StoryEncounter.alert_around）
		["relay_01", "relay", "关闭通信中继", "occupation_relay_01", 5, 200.0],
		["supply_01", "supply", "取走补给清单", "occupation_supply_01", 5, 200.0],
		["checkpoint_01", "checkpoint", "拆除检查站", "occupation_checkpoint_01", 4, 190.0],
	]
	for sp in specs:
		var loc: Vector3 = reg.pos(str(sp[3]))
		if loc.x > 1e8:
			push_error("[Story] 目标位置缺失: %s" % sp[3])
			continue
		var t: Node3D = OccupationTarget.new()
		t.name = "Occupation_" + str(sp[0])
		t.position = loc
		add_child(t)
		t.setup(str(sp[0]), str(sp[1]), str(sp[2]), player, main, enc)
		targets.append(t)
		# 守军只在自己的据点附近活动（leash 18m）：这三个据点都贴着护城河，
		# 不设缰绳的话守军会追着玩家一路走进河里（"守卫自动跳海"）。
		enc.spawn_squad(loc + Vector3(0.0, 0.0, 0.0), int(sp[4]), str(sp[0]), float(sp[5]), 18.0)

## 读档恢复：生成目标并把已完成的标记成"已完成"（不重发事件）
func apply_target_states(states: Dictionary) -> void:
	spawn_targets()
	for t in targets:
		var id := str(t.get("id"))
		if bool(states.get(id, false)):
			t.call("mark_done_visual")

func clear_targets() -> void:
	for t in targets:
		if is_instance_valid(t):
			t.queue_free()
	targets.clear()
	enc.clear_all()
	spawned = false

func target_done(id: String) -> bool:
	for t in targets:
		if is_instance_valid(t) and str(t.get("id")) == id:
			return bool(t.get("done"))
	return false

# ---------------------------------------------------------------- 小工具
func _mat(c: Color, rough := 0.85, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

func _flat(c: Color) -> StandardMaterial3D:
	return _mat(c, 0.9, 0.0)

func _tex_mat(m: Node, c: Color) -> StandardMaterial3D:
	# 复用城市的沥青贴图，让停机坪和现有路面质感一致
	var mat := StandardMaterial3D.new()
	mat.albedo_color = c
	mat.roughness = 0.95
	if m != null and m.get("tex_asphalt") != null:
		mat.albedo_texture = m.get("tex_asphalt")
	return mat

func _box(parent: Node3D, pos: Vector3, size: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)

func _cyl2(parent: Node3D, pos: Vector3, radius: float, height: float, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = height
	mi.mesh = cm
	mi.material_override = mat
	mi.position = pos
	mi.rotation.x = PI * 0.5
	parent.add_child(mi)

func _slab(pos: Vector3, size: Vector3, mat: Material, collide: bool) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	if collide:
		_col(pos, size)

func _col_local(parent: Node3D, pos: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	body.add_child(cs)
	parent.add_child(body)

func _col(pos: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	body.add_child(cs)
	add_child(body)
