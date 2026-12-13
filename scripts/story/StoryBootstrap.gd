extends CanvasLayer
## 归城行动 · 模式选择与剧情启动（StoryBootstrap）
## ---------------------------------------------------------------------------
## - 开局弹出模式选择：自由沙盒（旧行为不变）/ 归城行动（新开或继续检查点）
## - 剧情模式：机场出生、独立启动资金、六星上限、任务链、存档恢复
## - 自由模式不创建机场与剧情目标，也不写剧情存档

const QuestPhoneScript := preload("res://scripts/QuestPhone.gd")
const STORY_MONEY := 2000

var main: Node
var player: Node
var save: Node
var missions: Node
var narr: Node
var world: Node
var reg: Node

var gate: Control = null
var started := false
var intro: Node = null
var ending_panel: Node = null
var _gate_buttons: Array = []
var _gate_actions: Array = []
var _gate_index := 0

func setup(m: Node) -> void:
	main = m
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS

	save = load("res://scripts/story/MissionSaveManager.gd").new()
	save.name = "MissionSave"
	add_child(save)
	reg = load("res://scripts/story/WorldLocationRegistry.gd").new()
	reg.name = "WorldLocations"
	add_child(reg)
	missions = load("res://scripts/story/MissionManager.gd").new()
	missions.name = "MissionManager"
	add_child(missions)
	narr = load("res://scripts/story/NarrativeDirector.gd").new()
	narr.name = "NarrativeDirector"
	add_child(narr)

	player = main.get("player_node")
	world = load("res://scripts/story/StoryWorld.gd").new()
	world.name = "StoryWorld"
	add_child(world)
	world.setup(main, player, reg, self)
	missions.setup(save, reg, self)
	missions.marker_changed.connect(_on_marker)
	missions.hint_changed.connect(_on_hint)
	narr.setup(player.get("quest_phone"), save, _call_defs())
	_bind_events()
	_show_gate()

# ---------------------------------------------------------------- 电话文案
func _call_defs() -> Dictionary:
	return {
		"intro": {
			"caller": "未知号码 · 加密频道",
			"lines": [
				"……信号接通了。听得见吗？",
				"你终于到了。这里曾经是我们的城市，现在每一条主干道都被占领军监控。",
				"先不要惊动他们。去旧城区的军火商店，拿上联络员给你留的装备。",
				"记住：行动只针对占领军设施。我们来，是把城市夺回来。",
			],
		},
		"m01_done": {
			"caller": "长官 · 加密频道",
			"lines": [
				"好。现在需要给他们点麻烦——但目标是占领军，不是街上的普通人。",
				"滨河绿带上有三处他们的设施：通信中继、补给点、还有一处检查站。",
				"打掉它们。让他们知道，有人开始反抗了。",
			],
		},
		"m02_done": {
			"caller": "长官 · 加密频道",
			"lines": [
				"漂亮。现在他们知道有人在反抗了。",
				"下一步：治安总署——他们的指挥中枢。楼顶还停着一架直升机。",
				"把那栋楼打下来。装备在路上会有人给你。",
			],
		},
		"m03_done": {
			"caller": "长官 · 加密频道",
			"lines": [
				"干得漂亮。指挥席的警报断了，他们的反应会慢一拍。",
				"楼顶那架直升机归你了。把它开走——别在原地恋战。",
				"飞远一点，把尾巴甩掉，我们换地方碰头。",
			],
		},
		"m04_done": {
			"caller": "长官 · 加密频道",
			"lines": [
				"很好，你已经脱离他们的搜索范围。",
				"我在老城区军火商店后面等你。别从大路进，走后巷。",
				"这次我要当面确认你是不是我的人。",
			],
		},
		"m05_done": {
			"caller": "长官 · 加密频道",
			"lines": [
				"身份确认通过。欢迎回来，特工。",
				"银行里有一笔我们的行动资金，被他们扣着。今天必须拿回来。",
				"跟紧我。路上别停，也别管别的目标——只有钱。",
			],
		},
		"m06_done": {
			"caller": "长官 · 加密频道",
			"lines": [
				"就是这儿。等我信号。",
				"给你带了家伙——火箭筒。金库门是军用工事，普通火力打不开。",
				"退到十米外再开火，别把自己一起炸了。",
			],
		},
		"m07_done": {
			"caller": "长官 · 加密频道",
			"lines": [
				"钱拿到了？好。",
				"记住我们的目标——不是钱，是把这座城夺回来。",
				"现在他们知道你是谁了。接下来会很难。",
			],
		},
		"m07_alarm": {
			"caller": "长官 · 加密频道",
			"lines": [
				"快跑！他们锁定了这个街区！六星围剿已经启动！",
				"别恋战，顶住空降兵，往南边滨河绿带突，到集结点找我。",
			],
		},
		"m08_done": {
			"caller": "长官 · 加密频道",
			"lines": [
				"干得漂亮，你把他们的空中突击打退了。",
				"但六星还没撤——他们把你标成了头号目标。",
				"我们在城南外环找到了他们的地区指挥部。过来，把指挥链打断。",
			],
		},
		"m09_done": {
			"caller": "长官 · 加密频道",
			"lines": [
				"地区司令倒了，指挥链断了。但整座城都被惊动了。",
				"装甲单位出动——是坦克！我们的武器打不穿它。",
				"别硬拼！上车，往南桥跑。过了桥，他们就不敢再追。",
			],
		},
		"m10_done": {
			"caller": "长官 · 加密频道",
			"lines": [
				"桥这边安全了。坦克停在桥头，没敢过来。",
				"还有最后一步：码头。有人知道他们最高层躲在哪儿。",
				"先喘口气，检查装备。我们在情报站碰头。",
			],
		},
		"m11_done": {
			"caller": "情报员 · 安全频道",
			"lines": [
				"他们的大人物躲在私人岛上，别墅里还有整套指挥链资料。",
				"港口有一条补给船。夺下码头，沿航道向外走，就能到那座岛。",
				"这是最后一步。没有退路了。",
			],
		},
		"m12_done": {
			"caller": "长官 · 加密频道",
			"lines": [
				"看到别墅了？最高领导人就在里面。",
				"外围有巡逻，院墙里还有守卫。别指望悄悄进去。",
				"拿到指挥链证据，我们才能真正结束这场仗。",
			],
		},
		"ending": {
			"caller": "长官 · 加密频道",
			"lines": [
				"结束了。这个城市不属于占领者，从来都不属于。",
				"特工：那我们现在怎么办？",
				"回家。还要把城市真正地交还给这里的人。",
				"指挥网已经瘫痪，各城区正在恢复控制。归城行动——完成。",
			],
		},
	}

# ---------------------------------------------------------------- 面对面对话
## 长官会面（M05）：现场对话，不走电话
func _dialogue_defs() -> Dictionary:
	return {
		"commander_meet": {
			"lines": [
				{"who": "男人", "text": "你迟到了，特工。"},
				{"who": "特工", "text": "证明你是电话里的那个人。"},
				{"who": "男人", "text": "归途未绝，城门终开。"},
				{"who": "特工", "text": "……原来是你。"},
				{"who": "长官", "text": "我不会让整座城都靠一个陌生号码来救。跟我来，银行里有我们的行动资金。"},
			],
		},
		"commander_wait": {
			"lines": [
				{"who": "长官", "text": "别停。银行那边的时间不多了。"},
			],
		},
		"commander_hq": {
			"lines": [
				{"who": "长官", "text": "我只能送你到这儿。指挥终端在楼里，切了它，他们的调度就瘫了。"},
				{"who": "特工", "text": "你呢？"},
				{"who": "长官", "text": "我在外围盯着。别让我等太久。"},
			],
		},
		"intel_meet": {
			"lines": [
				{"who": "情报员", "text": "你们把整座城区的追兵都引出来了。好消息是，他们的大人物躲在一座私人岛上。"},
				{"who": "长官", "text": "我们怎么进去？"},
				{"who": "情报员", "text": "港口有一条补给船。夺下码头，沿航道向外走，就能到那座岛。"},
				{"who": "长官", "text": "这是最后一步。没有退路了。"},
			],
		},
	}

# ---------------------------------------------------------------- 模式选择
func _show_gate() -> void:
	get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	gate = Control.new()
	gate.name = "ModeGate"
	gate.set_anchors_preset(Control.PRESET_FULL_RECT)
	gate.process_mode = Node.PROCESS_MODE_ALWAYS
	gate.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(gate)
	var hl = player.get("hud_layer") if player != null else null
	if hl != null and is_instance_valid(hl):
		hl.visible = false
	_gate_buttons.clear()
	_gate_actions.clear()

	var bg := ColorRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.color = Color(0.02, 0.03, 0.05, 0.78)
	gate.add_child(bg)

	var panel := Panel.new()
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -240.0
	panel.offset_top = -235.0
	panel.offset_right = 240.0
	panel.offset_bottom = 235.0
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.09, 0.12, 0.97)
	sb.set_corner_radius_all(14)
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_color = Color(0.42, 0.52, 0.64, 0.9)
	panel.add_theme_stylebox_override("panel", sb)
	gate.add_child(panel)

	_add_label(panel, Vector2(30, 24), "代号：归城", 20,
		Color(0.94, 0.96, 1.0))
	_add_label(panel, Vector2(30, 56), "选择游戏模式 · 鼠标点击或 ↑↓ 后按 Enter", 12,
		Color(0.6, 0.68, 0.78))

	var y := 94.0
	_add_button(panel, Vector2(30, y), Vector2(420, 62), "自由沙盒",
		"原有玩法：出生在老城区，¥1,000,000，0-5 星通缉",
		Color(0.16, 0.24, 0.34), func(): _pick("sandbox"))
	y += 74.0
	var has_save: bool = save.has_save()
	var story_txt := "归城行动 · 继续" if has_save else "归城行动"
	var story_sub := ("从检查点 %s 继续" % str(save.data.get("checkpoint_id", ""))) \
		if has_save else "机场潜入 · 独立启动资金 ¥2,000 · 六星围剿"
	_add_button(panel, Vector2(30, y), Vector2(420, 62), story_txt, story_sub,
		Color(0.30, 0.20, 0.14), func(): _pick("story"))
	y += 74.0
	if has_save:
		_add_button(panel, Vector2(30, y), Vector2(420, 52), "归城行动 · 重新开始",
			"清除剧情存档，从机场重新开始（不可撤销）", Color(0.26, 0.17, 0.12),
			func(): _pick("story_new"))
		y += 62.0

	_add_label(panel, Vector2(30, y + 8), "↑ / ↓ 或 W / S 选择 · Enter 确认 · 鼠标可直接点选", 12,
		Color(0.78, 0.84, 0.92))
	_add_label(panel, Vector2(30, y + 32), "剧情模式：机场来电 → 军火店 → 占领目标 → 治安总署 → ……",
		11, Color(0.52, 0.6, 0.7))
	_select_gate(0)

## 模式选择：高亮 + 键盘焦点
func _select_gate(i: int) -> void:
	if _gate_buttons.is_empty():
		return
	_gate_index = wrapi(i, 0, _gate_buttons.size())
	for k in _gate_buttons.size():
		var b: Button = _gate_buttons[k]
		b.modulate = Color(1.0, 1.0, 1.0) if k == _gate_index else Color(0.74, 0.77, 0.82)
	_gate_buttons[_gate_index].grab_focus()

func _confirm_gate() -> void:
	if _gate_index < 0 or _gate_index >= _gate_actions.size():
		return
	var cb: Callable = _gate_actions[_gate_index]
	if cb.is_valid():
		cb.call()

## 键盘导航：必须在 _input 里处理，避免被聚焦按钮先吃掉 Enter
func _input(event: InputEvent) -> void:
	if gate == null or not is_instance_valid(gate):
		return
	if not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	match k.keycode:
		KEY_UP, KEY_W:
			_select_gate(_gate_index - 1)
			get_viewport().set_input_as_handled()
		KEY_DOWN, KEY_S:
			_select_gate(_gate_index + 1)
			get_viewport().set_input_as_handled()
		KEY_ENTER, KEY_KP_ENTER:
			_confirm_gate()
			get_viewport().set_input_as_handled()

func _add_label(parent: Control, pos: Vector2, text: String, size: int, col: Color) -> void:
	var l := Label.new()
	l.text = text
	l.position = pos
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_override("font", _font())
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	parent.add_child(l)

func _add_button(parent: Control, pos: Vector2, size: Vector2, title: String, sub: String,
		col: Color, on_press: Callable) -> Button:
	var b := Button.new()
	b.position = pos
	b.size = size
	b.text = ""
	b.focus_mode = Control.FOCUS_ALL
	var sb := StyleBoxFlat.new()
	sb.bg_color = col
	sb.set_corner_radius_all(10)
	sb.border_width_left = 3
	sb.border_color = Color(1.0, 0.82, 0.35, 0.8)
	b.add_theme_stylebox_override("normal", sb)
	var sbh := sb.duplicate()
	sbh.bg_color = col.lightened(0.18)
	b.add_theme_stylebox_override("hover", sbh)
	b.add_theme_stylebox_override("pressed", sbh)
	var sbf := sb.duplicate()
	sbf.bg_color = col.lightened(0.08)
	sbf.border_width_left = 3
	sbf.border_width_right = 2
	sbf.border_width_top = 2
	sbf.border_width_bottom = 2
	sbf.border_color = Color(1.0, 0.86, 0.40, 1.0)
	b.add_theme_stylebox_override("focus", sbf)
	var idx := _gate_buttons.size()
	b.mouse_entered.connect(func(): _select_gate(idx))
	_gate_buttons.append(b)
	_gate_actions.append(on_press)
	b.pressed.connect(on_press)
	parent.add_child(b)
	var t := Label.new()
	t.text = title
	t.position = Vector2(16, 10)
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	t.add_theme_font_override("font", _font())
	t.add_theme_font_size_override("font_size", 18)
	t.add_theme_color_override("font_color", Color(0.95, 0.97, 1.0))
	b.add_child(t)
	var s := Label.new()
	s.text = sub
	s.position = Vector2(16, 36)
	s.mouse_filter = Control.MOUSE_FILTER_IGNORE
	s.add_theme_font_override("font", _font())
	s.add_theme_font_size_override("font_size", 11)
	s.add_theme_color_override("font_color", Color(0.72, 0.78, 0.86))
	b.add_child(s)
	return b

var _font_cache: Font = null
func _font() -> Font:
	if _font_cache == null:
		var f := SystemFont.new()
		f.font_names = PackedStringArray(["Microsoft YaHei", "PingFang SC", "SimHei", "Arial"])
		_font_cache = f
	return _font_cache

func _pick(mode: String) -> void:
	if gate != null and is_instance_valid(gate):
		gate.queue_free()
	gate = null
	_gate_buttons.clear()
	_gate_actions.clear()
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var hl = player.get("hud_layer") if player != null else null
	if hl != null and is_instance_valid(hl):
		hl.visible = true
	GameEventBus.mode_started.emit(mode)
	if mode == "sandbox":
		return
	if mode == "story_new":
		save.wipe()
		_start_story(false)
		return
	_start_story(save.has_save())

# ---------------------------------------------------------------- 剧情启动
func _start_story(continue_save: bool) -> void:
	if started:
		return
	started = true
	var loaded: bool = bool(continue_save and save.load_save())
	if loaded:
		world.build_airport()
		world.register_locations()
		_apply_save()
		print("[Story] 已恢复检查点 %s · 任务 %s" % [
			str(save.data.get("checkpoint_id", "?")),
			str(save.data.get("current_mission_id", "?"))])
	else:
		# 计划 §9.5：坏档要"清晰告知"，不能把玩家硬锁在坏进度里
		if continue_save:
			push_warning("[Story] 存档与备份都无法读取（可能损坏或版本不符），改从机场重新开始")
			if player != null and is_instance_valid(player) and player.has_method("show_toast"):
				player.show_toast("存档损坏 · 已从机场重新开始", Color(1.0, 0.62, 0.42))
		save.wipe()
		world.build_airport()
		world.register_locations()
		player.money = STORY_MONEY
		player.story_spawn = reg.pos("airport_spawn")
		player.global_position = reg.pos("airport_spawn")
		player.velocity = Vector3.ZERO
		player.set("wanted_max", 6)
		player.set("wanted", 0)
		player.set("wanted_cd", 0.0)
		# 新开剧情必须从零开始：清掉自由模式（或上一局）留下的武器与装备，
		# 否则"第一把枪"的任务目标开局就满足，任务链会乱
		player.inventory.clear()
		player.call("_equip", "")
		player.story_mode = true
		player.call("_update_hud")
		player.call("_update_wanted_hud")
		# 剧情金库门：M07 之前任何爆炸都打不开
		var bank = main.get("bank")
		if bank != null and is_instance_valid(bank) and bank.has_method("set_story_gate"):
			bank.call("set_story_gate", "locked")
		save.data["game_mode"] = "story"
		save.data["story_started_unix"] = int(Time.get_unix_time_from_system())
		save.commit_snapshot(build_snapshot())
		# 注意：M00 的 on_enter 里已经有 "call:intro"，start_mission 会把电话播出去。
		# 这里**不能**再调一次 narr.play_call("intro")——NarrativeDirector 对重复
		# call_id 的处理是"直接补发 call_finished"，第二次调用会让 M00 的目标在开局
		# 第一帧就被判定完成（连带写出 CP00、直接跳到 M01）。
		# 开场标题演出期间先静默：演出结束再放行来电（否则响铃全在隐藏的 HUD 里过完）。
		narr.set_quiet(true)
		missions.start_mission("M00")
		_play_intro(Callable(narr, "release_quiet"))
		print("[Story] 归城行动开始 · 机场出生 · 资金 ¥%d" % STORY_MONEY)

## 读档：按 9.3 顺序恢复
func _apply_save() -> void:
	var d: Dictionary = save.data
	player.money = int(d.get("player", {}).get("money", STORY_MONEY))
	player.hp = float(d.get("player", {}).get("health", 100.0))
	player.set("wanted_max", int(d.get("wanted", {}).get("max", 6)))
	player.set("wanted", int(d.get("wanted", {}).get("level", 0)))
	var w: Dictionary = d.get("player", {}).get("weapons", {})
	player.inventory = w.duplicate(true)
	# 必须走 _equip 而不是直接写 current_id：_equip 会重建第一人称枪模、
	# 清掉开镜/后坐状态并刷新 HUD。只写字段的话读档后是"空手但能开枪"。
	player.call("_equip", str(d.get("player", {}).get("current_weapon", "")))
	var pos: Array = d.get("player", {}).get("pos", [])
	if pos.size() == 3:
		player.global_position = Vector3(float(pos[0]), float(pos[1]), float(pos[2]))
	player.story_spawn = player.global_position
	var anchor := str(d.get("player", {}).get("spawn_anchor", ""))
	if reg.has(anchor):
		player.story_spawn = reg.pos(anchor)
	# 通关存档（END / campaign_completed）读档一律回城市码头自由探索，
	# 避免"继续剧情"把玩家丢在私人岛别墅撤离点。
	if str(d.get("current_mission_id", "")) == "END" or bool(save.flag("campaign_completed")):
		if reg.has("dock_entry"):
			player.global_position = reg.pos("dock_entry")
			player.velocity = Vector3.ZERO
			player.story_spawn = player.global_position
	player.call("_update_hud")
	player.call("_update_wanted_hud")
	var mm = player.get("minimap")
	if mm != null and is_instance_valid(mm) and mm.has_method("set_island_mode"):
		mm.call("set_island_mode", absf(player.global_position.z) > 800.0)
	missions.restore(d.get("objective_progress", {}),
		str(d.get("current_mission_id", "")))
	world.apply_target_states(d.get("world", {}).get("targets_done", {}))
	if world.has_method("apply_save_extra"):
		world.apply_save_extra(d.get("world", {}), str(d.get("current_mission_id", "")))
	if bool(save.flag("campaign_completed")) and world.has_method("apply_epilogue"):
		world.call("apply_epilogue")
	_seed_done_seen()
	player.story_mode = true
	if missions.current == "" and str(d.get("current_mission_id", "")) not in ["", "END"] \
			and not missions.is_wip(str(d.get("current_mission_id", ""))):
		missions.start_mission(str(d.get("current_mission_id", "")))

# ---------------------------------------------------------------- 供任务系统回调
func get_player() -> Node:
	return player

## M00 开场标题演出（新开剧情才播；测试/跳过走 intro_skip）
func _play_intro(on_done: Callable = Callable()) -> void:
	if intro != null and is_instance_valid(intro):
		if on_done.is_valid():
			on_done.call()
		return
	var sc = load("res://scripts/story/StoryIntro.gd")
	if sc == null:
		if on_done.is_valid():
			on_done.call()
		return
	intro = sc.new()
	intro.setup(player)
	add_child(intro)
	intro.call("play", on_done)

func intro_skip() -> void:
	# 程序化跳过：立即结束演出并放行开场来电（测试/调试用，不等淡出）
	if intro != null and is_instance_valid(intro):
		intro.call("skip", true)

func play_call(call_id: String) -> void:
	narr.play_call(call_id)

## 面对面对话（长官会面）：转给 NarrativeDirector 的底部面板
func play_dialogue(dialogue_id: String, on_done := Callable()) -> void:
	var d: Dictionary = _dialogue_defs().get(dialogue_id, {})
	if d.is_empty():
		push_warning("[Story] 未定义对话: %s" % dialogue_id)
		if on_done.is_valid():
			on_done.call()
		return
	narr.start_dialogue(dialogue_id, d.get("lines", []), on_done)

## 任务动作 → 世界模块（M03 警局 / M05-06 长官 / M07 金库）
func module_action(module: String, verb: String) -> void:
	if world != null and world.has_method("module_action"):
		world.module_action(module, verb)

## 一次性发钱（剧情资金袋）：事务 ID 幂等，读档/重放都不会重复发
func grant_once(amount: int, txn: String) -> void:
	if missions != null and missions.has_method("grant_once"):
		missions.grant_once(amount, txn)

func set_voucher(weapon_id: String) -> void:
	var shop = main.get("shop")
	if shop != null and is_instance_valid(shop):
		shop.set("story_voucher", weapon_id)
		if player.has_method("show_toast"):
			player.show_toast("行动领取券已生效 · 军火店内可免费领取 %s" % weapon_id.to_upper(),
				Color(0.72, 0.9, 1.0))

func set_wanted_max(n: int) -> void:
	player.set("wanted_max", n)

func spawn_occupation_targets() -> void:
	world.spawn_targets()

func clear_targets() -> void:
	world.clear_targets()

func on_mission_reset(_mission_id: String) -> void:
	# 玩家倒下：回到当前检查点锚点，任务目标重新计数
	player.story_spawn = _checkpoint_anchor()
	if player.has_method("show_toast"):
		player.show_toast("任务重新开始 · 目标已重置", Color(1.0, 0.72, 0.5))

func _checkpoint_anchor() -> Vector3:
	var cp := str(save.data.get("checkpoint_id", ""))
	var anchor := str(save.data.get("player", {}).get("spawn_anchor", ""))
	if anchor != "" and reg.has(anchor):
		return reg.pos(anchor)
	if reg.has("airport_spawn"):
		return reg.pos("airport_spawn")
	return player.global_position

func on_checkpoint(cp: String) -> void:
	# 检查点锚点：死亡后回到这里（按检查点映射，比按 current 推断更可靠）
	var anchor := "airport_spawn"
	match cp:
		"CP00":
			anchor = "airport_spawn"
		"CP01":
			anchor = "weapon_shop_entry"
		"CP02":
			anchor = "occupation_relay_01"
		"CP03", "CP04":
			anchor = "police_station_entry"
		"CP05", "CP06":
			anchor = "commander_meet_point"
		"CP07":
			anchor = "bank_outer_rally"
		"CP08", "CP09":
			anchor = "regional_hq_entry"
		"CP10":
			anchor = "tank_escape_bridge_safe_exit"
		"CP11":
			anchor = "dock_entry"
		"CP12":
			anchor = "island_landing"
		"CP13":
			anchor = "island_extraction"
		_:
			var mid: String = str(missions.current)
			if mid == "M08":
				anchor = "siege_escape_zone"
			elif mid == "M09":
				anchor = "regional_hq_entry"
			elif mid == "M10":
				anchor = "tank_escape_bridge_entry"
			elif mid == "M11":
				anchor = "intel_safehouse"
			elif mid == "M12":
				anchor = "dock_entry"
			elif mid == "M13":
				anchor = "island_landing"
	if not reg.has(anchor):
		anchor = "airport_spawn"
	save.data["player"]["spawn_anchor"] = anchor
	save.commit_snapshot(build_snapshot())
	if player.has_method("show_toast"):
		player.show_toast("检查点已保存 · %s" % cp, Color(0.72, 1.0, 0.72))

## 供存档收集的世界侧状态
func build_snapshot() -> Dictionary:
	var inv: Dictionary = player.get("inventory")
	var world_state := {"targets_done": _targets_done()}
	if world != null and world.has_method("snapshot_extra"):
		world_state.merge(world.snapshot_extra())
	return {
		"game_mode": "story",
		"chapter": _chapter_of(str(missions.current) if str(missions.current) != ""
			else str(missions.parked_at)),
		"story_flags": save.data.get("story_flags", {}),
		"played_calls": save.data.get("played_calls", []),
		"committed_rewards": save.data.get("committed_rewards", {}),
		"player": {
			"scene_id": "city",
			"spawn_anchor": str(save.data.get("player", {}).get("spawn_anchor", "airport_spawn")),
			"money": int(player.get("money")),
			"health": float(player.get("hp")),
			"weapons": inv.duplicate(true),
			"current_weapon": str(player.get("current_id")),
			"pos": [player.global_position.x, player.global_position.y, player.global_position.z],
		},
		"wanted": {
			"level": int(player.get("wanted")),
			"max": int(player.get("wanted_max")),
		},
		"world": world_state,
	}

func _targets_done() -> Dictionary:
	var out := {}
	for t in world.targets:
		if is_instance_valid(t):
			out[str(t.get("id"))] = bool(t.get("done"))
	return out

func on_checkpoint_restore() -> void:
	pass

# ---------------------------------------------------------------- 开发调试
## 仅 debug 构建生效：
##   F9  = 把当前任务推进一步（走正常事件管线，不直接改任务状态）
##   F10 = 手动写一次检查点
##   F11 = 清档并回到机场重开剧情
func _unhandled_key_input(event: InputEvent) -> void:
	if not OS.is_debug_build() or not started:
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	match k.keycode:
		KEY_F9:
			_debug_advance()
			get_viewport().set_input_as_handled()
		KEY_F10:
			save.commit_snapshot(build_snapshot())
			if player.has_method("show_toast"):
				player.show_toast("已手动保存检查点", Color(0.7, 1.0, 0.8))
			get_viewport().set_input_as_handled()
		KEY_F11:
			save.wipe()
			started = false
			_start_story(false)
			get_viewport().set_input_as_handled()

func _debug_advance() -> void:
	var mid: String = str(missions.current)
	if mid == "":
		return
	var d: Dictionary = missions.def(mid)
	for o in d.get("objectives", []):
		var got := int(missions.progress.get(mid, {}).get(str(o["id"]), 0))
		if got >= int(o.get("required", 1)):
			continue
		var ev := str(o.get("event", ""))
		var vals: Array = o.get("match_values", [])
		var val := str(vals[0]) if vals.size() > 0 else ""
		match ev:
			"call_finished":
				if narr.state == 0:
					narr.play_call(val)
				elif narr.cur != "":
					narr.call("_finish")
			"weapon_acquired":
				player.give_weapon("p92")
			"occupation_target_disabled":
				for t in world.targets:
					if is_instance_valid(t) and str(t.get("id")) == val \
							and not bool(t.get("done")):
						t.call("_complete")
						break
			"police_assault_started":
				var asl = world.get("assault")
				if asl != null and asl.has_method("debug_force_assault"):
					asl.call("debug_force_assault")
			"police_console_disabled":
				var asl2 = world.get("assault")
				var con = asl2.get("console") if asl2 != null else null
				if con != null and is_instance_valid(con):
					con.call("_fire")
			"police_roof_secured":
				GameEventBus.police_roof_secured.emit()
			"helicopter_extracted":
				GameEventBus.helicopter_extracted.emit("station_heli")
			"commander_contact_verified":
				GameEventBus.commander_contact_verified.emit("commander")
			"companion_reached":
				GameEventBus.companion_reached.emit("bank_outer_rally")
			"bank_vault_breached":
				GameEventBus.bank_vault_breached.emit("bank_vault")
			"bank_funds_collected":
				# 走真实的资金袋交互（发钱 + 事务 ID + 事件），而不是只补发事件：
				# 否则调试跳关会跳过 ¥ 奖励，和真实流程不一致，也没法验证幂等。
				var hs = world.get("heist")
				var bg = hs.get("bag") if hs != null else null
				if bg != null and is_instance_valid(bg) and not bool(bg.get("done")):
					bg.call("_fire")
				else:
					GameEventBus.bank_funds_collected.emit("bank_vault", "cash_01")
			"siege_wave_cleared":
				var sg = world.get("siege")
				if sg != null and sg.has_method("debug_clear_wave"):
					sg.call("debug_clear_wave")
			"siege_escaped":
				var sg2 = world.get("siege")
				if sg2 != null and sg2.has_method("debug_escape"):
					sg2.call("debug_escape")
			"hq_outer_secured":
				var hq = world.get("hq")
				if hq != null and hq.has_method("debug_clear_outer"):
					hq.call("debug_clear_outer")
			"hq_control_room_open":
				var hq2 = world.get("hq")
				var t = hq2.get("terminal") if hq2 != null else null
				if t != null and is_instance_valid(t):
					t.call("_fire")
			"hq_interior_cleared":
				var hq2b = world.get("hq")
				if hq2b != null and hq2b.has_method("debug_clear_interior"):
					hq2b.call("debug_clear_interior")
			"regional_commander_defeated":
				var hq3 = world.get("hq")
				var b = hq3.get("boss") if hq3 != null else null
				if b != null and is_instance_valid(b):
					b.call("take_hit", 99999.0)
			"tank_bridge_escape":
				var tk = world.get("tank")
				if tk != null and tk.has_method("debug_escape"):
					tk.call("debug_escape")
			"intel_contact_finished":
				var it = world.get("intel")
				if it != null and it.has_method("debug_finish"):
					it.call("debug_finish")
			"dock_secured":
				var dk = world.get("dock")
				if dk != null and dk.has_method("debug_secure"):
					dk.call("debug_secure")
			"mission_boat_boarded":
				var dk2 = world.get("dock")
				if dk2 != null and dk2.has_method("debug_board"):
					dk2.call("debug_board")
			"island_landfall":
				var dk3 = world.get("dock")
				if dk3 != null and dk3.has_method("debug_landfall"):
					dk3.call("debug_landfall")
			"villa_gate_reached":
				var isl = world.get("island")
				if isl != null and isl.has_method("debug_gate"):
					isl.call("debug_gate")
			"final_leader_defeated":
				var isl2 = world.get("island")
				if isl2 != null and isl2.has_method("debug_kill_boss"):
					isl2.call("debug_kill_boss")
			"final_evidence_collected":
				var isl3 = world.get("island")
				if isl3 != null and isl3.has_method("debug_evidence"):
					isl3.call("debug_evidence")
			"mission_extraction_reached":
				var isl4 = world.get("island")
				if isl4 != null and isl4.has_method("debug_extract"):
					isl4.call("debug_extract")
			_:
				pass
		return

# ---------------------------------------------------------------- 事件转发
func _bind_events() -> void:
	missions.mission_changed.connect(_on_mission_changed)
	missions.objective_changed.connect(_on_objective_changed)
	missions.campaign_paused.connect(_on_campaign_paused)
	GameEventBus.campaign_completed.connect(_on_campaign_completed)
	GameEventBus.player_knocked_out.connect(_on_story_knocked_out)

## 章节停在这里（后续章节尚未接入）：给玩家明确交代，不是"任务消失"
## 剧情死亡：先发失败事件，再在下一帧（玩家已回医院、星级已清零）重置追猎任务
func _on_story_knocked_out() -> void:
	if missions != null:
		missions.call("on_player_knocked_out")
	if player != null and is_instance_valid(player) and bool(player.get("story_mode")):
		call_deferred("_reset_after_story_death")

func _reset_after_story_death() -> void:
	if missions == null or player == null or not is_instance_valid(player):
		return
	var mid := str(missions.current)
	if world != null and world.has_method("on_story_death"):
		world.call("on_story_death", mid)
	if mid == "M08" or mid == "M10":
		missions.call("reset_progress", mid)
		_push_objectives()
		if mid == "M08":
			missions.marker_changed.emit("bank_outer_rally")
			player.show_toast("任务已重置 · 回到城市银行重新开始围剿", Color(1.0, 0.82, 0.45))
		else:
			missions.marker_changed.emit("regional_hq_entry")
			player.show_toast("任务已重置 · 回到地区指挥部重新开始追击", Color(1.0, 0.82, 0.45))
	elif absf(player.global_position.z) > 800.0:
		player.show_toast("已复活在海岛登陆点 · 当前任务进度保留", Color(1.0, 0.82, 0.45))
	else:
		player.show_toast("已复活在医院 · 当前任务进度保留", Color(1.0, 0.82, 0.45))
	# 犯罪星级归零，防止剧情模块在下一帧把 6 星重新拉回来
	player.set("wanted", 0)
	player.set("wanted_cd", 0.0)
	if player.has_method("_update_wanted_hud"):
		player.call("_update_wanted_hud")


## 剧情死亡的落点（由 Player._respawn_after_ko 调用）。
## 城里一律回医院：检查点锚点常常就在敌人堆里，回去会形成"复活即死"的循环，
## 这是早期实测后刻意改掉的（story_audit 里"死亡回检查点锚点"的写法已作废）。
## 但海岛离城 1km，回医院会把玩家扔回大陆、小地图还卡在岛屿模式，
## 所以海岛就地回登陆点重试终局。
## 返回 {} 表示"没有特殊处理，按调用方的默认值（医院）走"。
func death_respawn() -> Dictionary:
	if player == null or not is_instance_valid(player):
		return {}
	if absf(player.global_position.z) <= 800.0:
		return {}
	if reg == null or not reg.has("island_landing"):
		return {}
	return {"pos": reg.pos("island_landing") + Vector3(0.0, 0.3, 0.0), "island": true}

## 通关：世界旗帜 + 统计面板 + 金色横幅
func _on_campaign_completed(_campaign_id: String) -> void:
	if world != null and world.has_method("apply_epilogue"):
		world.call("apply_epilogue")
	_show_ending()
	if player != null and is_instance_valid(player) and player.has_method("show_toast"):
		player.show_toast("城市控制权正在恢复 · 归城行动完成", Color(0.82, 1.0, 0.72))

func _show_ending() -> void:
	if ending_panel != null and is_instance_valid(ending_panel):
		return
	var sc = load("res://scripts/story/EndingPanel.gd")
	if sc == null:
		return
	ending_panel = sc.new()
	ending_panel.setup(player)
	add_child(ending_panel)
	var started := int(save.data.get("story_started_unix", 0))
	var secs := int(Time.get_unix_time_from_system()) - started if started > 0 else -1
	var kills := 0
	if main != null:
		kills = int(main.get("total_kills"))
	ending_panel.call("show_stats", {
		"missions": "14 / 14",
		"time": _fmt_duration(secs),
		"money": "¥ %d" % int(player.get("money")),
		"kills": kills,
		"checkpoint": str(save.data.get("checkpoint_id", "CP13")),
	})

func _fmt_duration(secs: int) -> String:
	if secs < 0:
		return "—"
	var h := secs / 3600
	var m := (secs % 3600) / 60
	var s := secs % 60
	if h > 0:
		return "%d 小时 %02d 分" % [h, m]
	return "%d 分 %02d 秒" % [m, s]

func _on_campaign_paused(reason: String) -> void:
	if player != null and is_instance_valid(player) and player.has_method("show_toast"):
		player.show_toast(reason, Color(1.0, 0.86, 0.45))
	var ph = player.get("quest_phone")
	if ph != null and is_instance_valid(ph) and ph.has_method("celebrate_all"):
		ph.call("celebrate_all", "第三章完成")

func _chapter_of(mid: String) -> int:
	if missions == null:
		return 1
	var d: Dictionary = missions.def(mid)
	return int(d.get("chapter", 1))

func _on_marker(loc_id: String) -> void:
	var mm = player.get("minimap") if player != null else null
	var list: Array = []
	if loc_id != "" and reg.has(loc_id):
		var p: Vector3 = reg.pos(loc_id)
		var item := {"x": p.x, "z": p.z, "label": _marker_label(loc_id)}
		# 突围区在地图上画成一片绿地范围，而不只是一个点
		if loc_id == "siege_escape_zone":
			item["area"] = 22.0
			item["kind"] = "park"
		list.append(item)
	if mm != null and is_instance_valid(mm):
		mm.call("set_story_markers", list)

func _marker_label(loc_id: String) -> String:
	var names := {
		"weapon_shop_entry": "军火商店",
		"occupation_relay_01": "通信中继",
		"occupation_supply_01": "补给点",
		"occupation_checkpoint_01": "检查站",
		"police_station_entry": "治安总署",
		"police_control_console": "指挥席终端",
		"police_station_roof": "楼顶停机坪",
		"police_helicopter_pad": "任务直升机",
		"bank_outer_rally": "城市银行",
		"bank_vault_door": "银行金库门",
		"bank_funds_pickup": "金库资金",
		"commander_meet_point": "会合点",
		"siege_escape_zone": "突围点",
		"regional_hq_entry": "地区指挥部",
		"regional_hq_control": "指挥终端",
		"regional_hq_interior": "主楼一层",
		"regional_hq_stairs": "楼梯口",
		"regional_boss_room": "地区司令",
		"tank_escape_bridge_entry": "南桥",
		"tank_escape_bridge_safe_exit": "城内安全区",
		"intel_safehouse": "情报站",
		"dock_entry": "码头",
		"dock_console": "码头终端",
		"dock_boat_boarding": "任务船",
		"island_landing": "岛屿海岸",
		"island_villa_gate": "别墅大门",
		"island_boss_room": "最高领导人",
		"island_evidence": "指挥证据",
		"island_extraction": "撤离点",
		"airport_spawn": "机场",
	}
	return str(names.get(loc_id, loc_id))

## 把主线任务状态推给右下角手机（剧情模式下接管手机显示）
func _on_mission_changed(mid: String) -> void:
	var ph = player.get("quest_phone")
	if ph == null or not is_instance_valid(ph):
		return
	ph.set("story_mode", true)
	# 全部任务做完（切到空任务）→ 金色庆祝横幅
	if mid == "" and _prev_mission != "":
		if ph.has_method("celebrate_all"):
			var campaign := str(missions.parked_at) == "END"
			if not campaign and save != null and save.has_method("flag"):
				campaign = bool(save.call("flag", "campaign_completed"))
			ph.call("celebrate_all", "归城行动完成" if campaign else "本章任务全部完成")
	_prev_mission = mid
	_push_objectives()

var _prev_mission := ""
var _done_seen := {}          # 已弹过完成横幅的 "任务/目标" 键
var _dist_t := 0.0

## 目标距离每 0.5 秒刷新一次（计划 M00：距离随位置更新）
func _process(delta: float) -> void:
	# 模式选择期间强制鼠标可见（暂停时 Player 的焦点回调可能把鼠标重新捕获）
	if gate != null and is_instance_valid(gate):
		if Input.mouse_mode != Input.MOUSE_MODE_VISIBLE:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		return
	if not started or missions == null or str(missions.current) == "":
		return
	_dist_t -= delta
	if _dist_t <= 0.0:
		_dist_t = 0.5
		_push_objectives()

## 目标计数变化：刚更新计数的这个目标若达到 required → 手机弹"任务完成"横幅
func _on_objective_changed(mid: String, oid: String, _done: int, _total: int) -> void:
	_push_objectives.call_deferred()
	var key := "%s/%s" % [mid, oid]
	if _done_seen.has(key):
		return
	var need := 0
	var d: Dictionary = missions.def(mid)
	for o in d.get("objectives", []):
		if str(o["id"]) == oid:
			need = int(o.get("required", 1))
			break
	if need <= 0:
		return
	if int(missions.progress.get(mid, {}).get(oid, 0)) < need:
		return
	_done_seen[key] = true
	var ph = player.get("quest_phone")
	if ph != null and is_instance_valid(ph) and ph.has_method("celebrate_step"):
		var txt := str(oid)
		for o in d.get("objectives", []):
			if str(o["id"]) == oid:
				txt = str(o.get("text", str(oid)))
				break
		ph.call("celebrate_step", txt)

## 读档恢复后：把档里已完成的目标记入已弹过集合（不再重复弹横幅）
func _seed_done_seen() -> void:
	_done_seen.clear()
	for mid in missions.progress.keys():
		var d: Dictionary = missions.def(str(mid))
		if d.is_empty():
			continue
		for o in d.get("objectives", []):
			var oid := str(o["id"])
			if int(missions.progress[mid].get(oid, 0)) >= int(o.get("required", 1)):
				_done_seen["%s/%s" % [mid, oid]] = true

func _push_objectives() -> void:
	var ph = player.get("quest_phone")
	if ph == null or not is_instance_valid(ph) or missions == null:
		return
	var mid: String = str(missions.current)
	if mid == "":
		ph.set("story_done", true)
		ph.set("story_tasks", [])
		return
	var d: Dictionary = missions.def(mid)
	ph.set("story_mode", true)
	ph.set("story_done", false)
	ph.set("story_title", "%s · %s" % [mid, str(d.get("title", ""))])
	var tasks: Array = []
	for o in d.get("objectives", []):
		var need := int(o.get("required", 1))
		var got := int(missions.progress.get(mid, {}).get(str(o["id"]), 0))
		var txt := str(o.get("text", str(o["id"])))
		if got < need:
			var loc := str(o.get("marker_loc", ""))
			if loc != "" and reg != null and reg.has(loc) and player != null \
					and is_instance_valid(player):
				var p: Vector3 = (player as Node3D).global_position
				var q: Vector3 = reg.pos(loc)
				var dm := int(round(Vector2(p.x - q.x, p.z - q.z).length()))
				if dm < 2000:
					txt += "  ·  %d m" % dm
		tasks.append({
			"text": txt,
			"done": got >= need,
			"count": "%d/%d" % [mini(got, need), need] if need > 1 else "",
		})
	ph.set("story_tasks", tasks)

func _on_hint(text: String) -> void:
	var ph = player.get("quest_phone")
	if ph != null and is_instance_valid(ph):
		ph.set("hint_text", text)
