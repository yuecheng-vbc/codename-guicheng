extends Node
## 主线任务状态机（MissionManager）
## ---------------------------------------------------------------------------
## 唯一推进入口：世界事件 -> 目标计数 -> 全部达标 -> on_complete 动作 -> 下一任务。
## 不做纯延时推进；on_complete 副作用全部走本文件的 _do_action，带事务 ID 保证幂等。
## 剧情只认语义位置（WorldLocationRegistry），不写死世界坐标。

signal mission_changed(mission_id: String)
signal objective_changed(mission_id: String, objective_id: String, count: int, required: int)
signal marker_changed(location_id: String)
signal campaign_paused(reason: String)
signal hint_changed(text: String)

var save: Node                    # MissionSaveManager
var reg: Node                     # WorldLocationRegistry
var bootstrap: Node               # StoryBootstrap（提供 player / main / world）

var current := ""
var parked_at := ""               # 章节停靠点：current="" 时仍记录"下一章从哪开始"
var progress := {}                # mission_id -> {objective_id: count}
var started_once := {}            # 防止 on_enter 重复执行
var complete_once := {}           # 每个任务只结算一次
var pending_call := ""            # 当前任务进入时要求播放的电话
var marker_override := ""         # 剧情模块临时改指向的语义位置（空串 = 跟随目标）

# ---------------------------------------------------------------- 任务定义
# kind: "event"=监听 GameEventBus 事件 / "flag"=story_flags
# match: 事件 payload 的校验（key 必须在 values 里），不带则只要事件名对上就计数
# marker_loc: 该目标进行中时小地图指向的语义位置
const MISSIONS := [
	{
		"id": "M00", "title": "机场的来电", "chapter": 1, "next": "M01",
		"objectives": [
			{"id": "intro_call", "kind": "event", "event": "call_finished",
			 "match_key": "call_id", "match_values": ["intro"], "required": 1,
			 "text": "接听长官的加密电话"},
		],
		"on_enter": ["call:intro", "marker:"],
		"on_complete": ["save:CP00", "flag:intro_call_done"],
	},
	{
		"id": "M01", "title": "第一把枪", "chapter": 1, "next": "M02",
		"objectives": [
			{"id": "gun", "kind": "event", "event": "weapon_acquired", "required": 1,
			 "marker_loc": "weapon_shop_entry", "text": "到军火商店取得第一把枪"},
		],
		"on_enter": ["voucher:p92", "marker:weapon_shop_entry", "hint:按 E 进店，用行动领取券免费拿一把 P92"],
		"on_complete": ["save:CP01", "marker:", "call:m01_done", "hint:"],
	},
	{
		"id": "M02", "title": "扰乱占领", "chapter": 1, "next": "M03",
		"objectives": [
			{"id": "relay", "kind": "event", "event": "occupation_target_disabled",
			 "match_key": "target_id", "match_values": ["relay_01"], "required": 1,
			 "marker_loc": "occupation_relay_01", "text": "破坏滨河绿带的通信中继"},
			{"id": "supply", "kind": "event", "event": "occupation_target_disabled",
			 "match_key": "target_id", "match_values": ["supply_01"], "required": 1,
			 "marker_loc": "occupation_supply_01", "text": "夺取占领军补给点的物资清单"},
			{"id": "checkpoint", "kind": "event", "event": "occupation_target_disabled",
			 "match_key": "target_id", "match_values": ["checkpoint_01"], "required": 1,
			 "marker_loc": "occupation_checkpoint_01", "text": "清除检查站守卫并拆除设施"},
		],
		"on_enter": ["spawn_targets", "marker:occupation_relay_01",
			"hint:破坏三处占领设施：通信中继 / 补给点 / 检查站，顺序不限"],
		"on_complete": ["save:CP02", "marker:", "call:m02_done", "hint:"],
	},
	{
		"id": "M03", "title": "夺取治安总署", "chapter": 2, "next": "M04",
		"objectives": [
			{"id": "entry", "kind": "event", "event": "police_assault_started",
			 "required": 1, "marker_loc": "police_station_entry",
			 "text": "突入治安总署，触发交战"},
			{"id": "console", "kind": "event", "event": "police_console_disabled",
			 "match_key": "console_id", "match_values": ["ps_alarm"], "required": 1,
			 "marker_loc": "police_control_console",
			 "text": "关闭一层指挥席的警报终端"},
			{"id": "roof", "kind": "event", "event": "police_roof_secured",
			 "required": 1, "marker_loc": "police_station_roof",
			 "text": "清除楼顶守卫并占领停机坪"},
		],
		"on_enter": ["police_assault:prepare", "marker:police_station_entry",
			"hint:前往治安总署（东南街区）；进院即开战"],
		"on_complete": ["save:CP03", "marker:", "call:m03_done", "hint:"],
	},
	{
		"id": "M04", "title": "屋顶的翅膀", "chapter": 2, "next": "M05",
		"objectives": [
			{"id": "escape", "kind": "event", "event": "helicopter_extracted",
			 "match_key": "vehicle_id", "match_values": ["station_heli"], "required": 1,
			 "marker_loc": "police_helicopter_pad",
			 "text": "驾直升机飞离治安总署警戒区（100 米）"},
		],
		"on_enter": ["police_assault:heli", "marker:police_helicopter_pad",
			"hint:上停机坪的直升机（W/S 前后 · A/D 横移 · Space/Ctrl 升降）"],
		"on_complete": ["save:CP04", "marker:", "call:m04_done", "hint:"],
	},
	{
		"id": "M05", "title": "代号归城", "chapter": 2, "next": "M06",
		"objectives": [
			{"id": "contact", "kind": "event", "event": "commander_contact_verified",
			 "match_key": "npc_id", "match_values": ["commander"], "required": 1,
			 "marker_loc": "commander_meet_point",
			 "text": "在会合点与长官接头，验证身份"},
		],
		"on_enter": ["commander:meet", "marker:commander_meet_point",
			"hint:降落后到军火商店旁的会合点，按 E 与长官交谈"],
		"on_complete": ["save:CP05", "marker:bank_outer_rally",
			"call:m05_done", "hint:跟着长官前往城市银行"],
	},
	{
		"id": "M06", "title": "带路", "chapter": 2, "next": "M07",
		"objectives": [
			{"id": "arrive", "kind": "event", "event": "companion_reached",
			 "match_key": "location_id", "match_values": ["bank_outer_rally"],
			 "required": 1, "marker_loc": "bank_outer_rally",
			 "text": "跟随长官抵达城市银行"},
		],
		"on_enter": ["commander:escort", "marker:bank_outer_rally",
			"hint:跟着长官走，别把他甩开 90 米以上"],
		"on_complete": ["save:CP06", "grant_rpg", "marker:bank_vault_door",
			"call:m06_done", "hint:用火箭筒轰开金库门（站远一点再开火）"],
	},
	{
		"id": "M07", "title": "行动资金", "chapter": 2, "next": "M08",
		"objectives": [
			{"id": "breach", "kind": "event", "event": "bank_vault_breached",
			 "match_key": "vault_id", "match_values": ["bank_vault"], "required": 1,
			 "marker_loc": "bank_vault_door",
			 "text": "用火箭筒炸开银行金库门"},
			{"id": "funds", "kind": "event", "event": "bank_funds_collected",
			 "match_key": "vault_id", "match_values": ["bank_vault"], "required": 1,
			 "marker_loc": "bank_funds_pickup",
			 "text": "进入金库，按 E 取回行动资金"},
		],
		"on_enter": ["bank:arm", "marker:bank_vault_door",
			"hint:站到金库门正前方开火，炸开后进金库拿钱"],
		"on_complete": ["save:CP07", "bank:clear", "flag:bank_funds_collected",
			"marker:", "call:m07_done", "hint:"],
	},
	{
		"id": "M08", "title": "六星围剿", "chapter": 3, "next": "M09",
		"objectives": [
			{"id": "waves", "kind": "event", "event": "siege_wave_cleared", "required": 2,
			 "marker_loc": "siege_escape_zone",
			 "text": "击退两波围剿 · 清空空降兵或击落直升机"},
			{"id": "escape", "kind": "event", "event": "siege_escaped",
			 "match_key": "siege_id", "match_values": ["bank_siege"], "required": 1,
			 "marker_loc": "siege_escape_zone",
			 "text": "突围到滨河绿地的集结点"},
		],
		"on_enter": ["siege:start", "marker:siege_escape_zone", "call:m07_alarm",
			"hint:六星通缉：清空空降兵或击落直升机，再往南边滨河绿地突围"],
		"on_complete": ["save:CP08", "siege:stop", "marker:regional_hq_entry",
			"call:m08_done", "hint:去城南外环的地区指挥部，打断他们的指挥链"],
	},
	{
		"id": "M09", "title": "指挥链断裂", "chapter": 3, "next": "M10",
		"objectives": [
			{"id": "outer", "kind": "event", "event": "hq_outer_secured", "required": 1,
			 "marker_loc": "regional_hq_entry",
			 "text": "突破地区指挥部外围"},
			{"id": "control", "kind": "event", "event": "hq_control_room_open", "required": 1,
			 "marker_loc": "regional_hq_control",
			 "text": "在门口终端切断指挥链"},
			{"id": "interior", "kind": "event", "event": "hq_interior_cleared", "required": 1,
			 "marker_loc": "regional_hq_interior",
			 "text": "进入主楼，清掉楼内守军"},
			{"id": "boss", "kind": "event", "event": "regional_commander_defeated",
			 "match_key": "entity_id", "match_values": ["regional_commander"], "required": 1,
			 "marker_loc": "regional_boss_room",
			 "text": "上二楼击败地区司令"},
		],
		"on_enter": ["hq:start", "commander:hq", "marker:regional_hq_entry",
			"hint:地区指挥部：清外围 → 切终端 → 进楼清场 → 上二楼打掉地区司令"],
		"on_complete": ["save:CP09", "hq:stop", "call:m09_done",
			"hint:装甲单位出动 · 别硬拼，往南桥跑"],
	},
	{
		"id": "M10", "title": "铁甲追猎", "chapter": 3, "next": "M11",
		"objectives": [
			{"id": "escape", "kind": "event", "event": "tank_bridge_escape",
			 "match_key": "bridge_id", "match_values": ["south_bridge"], "required": 1,
			 "marker_loc": "tank_escape_bridge_entry",
			 "text": "逃过南桥，甩掉坦克"},
		],
		"on_enter": ["tank:start", "marker:tank_escape_bridge_entry",
			"hint:坦克打不穿：上车往南桥跑（橙色光柱），冲过桥面到蓝色安全区"],
		"on_complete": ["save:CP10", "tank:stop", "wanted_max:5",
			"call:m10_done", "hint:"],
	},
	{
		"id": "M11", "title": "悬赏处的线索", "chapter": 4, "next": "M12",
		"objectives": [
			{"id": "intel", "kind": "event", "event": "intel_contact_finished",
			 "match_key": "contact_id", "match_values": ["intel_01"], "required": 1,
			 "marker_loc": "intel_safehouse",
			 "text": "到情报站与情报员交谈"},
		],
		"on_enter": ["intel:start", "marker:intel_safehouse", "call:m10_done",
			"hint:去停车场东北角的情报站，问出敌方最高层的下落"],
		"on_complete": ["save:CP11", "intel:stop", "marker:dock_entry",
			"call:m11_done", "hint:去东侧河岸码头，夺取补给船"],
	},
	{
		"id": "M12", "title": "深夜登岛", "chapter": 4, "next": "M13",
		"objectives": [
			{"id": "dock", "kind": "event", "event": "dock_secured",
			 "match_key": "dock_id", "match_values": ["dock_01"], "required": 1,
			 "marker_loc": "dock_entry",
			 "text": "清除码头守军并解除封锁"},
			{"id": "board", "kind": "event", "event": "mission_boat_boarded",
			 "match_key": "boat_id", "match_values": ["mission_boat"], "required": 1,
			 "marker_loc": "dock_boat_boarding",
			 "text": "登船前往私人岛"},
			{"id": "landfall", "kind": "event", "event": "island_landfall",
			 "match_key": "zone_id", "match_values": ["island_shore"], "required": 1,
			 "marker_loc": "island_landing",
			 "text": "抵达岛屿海岸"},
		],
		"on_enter": ["dock:start", "marker:dock_entry", "call:m11_done",
			"hint:码头：清守军 → 终端解除封锁 → 登船"],
		"on_complete": ["save:CP12", "dock:stop", "marker:island_villa_gate",
			"call:m12_done", "hint:穿过巡逻区，到别墅大门"],
	},
	{
		"id": "M13", "title": "最后的命令", "chapter": 4, "next": "",
		"objectives": [
			{"id": "gate", "kind": "event", "event": "villa_gate_reached",
			 "match_key": "gate_id", "match_values": ["island_gate"], "required": 1,
			 "marker_loc": "island_villa_gate",
			 "text": "抵达别墅大门"},
			{"id": "leader", "kind": "event", "event": "final_leader_defeated",
			 "match_key": "entity_id", "match_values": ["final_leader"], "required": 1,
			 "marker_loc": "island_boss_room",
			 "text": "击败最高领导人"},
			{"id": "evidence", "kind": "event", "event": "final_evidence_collected",
			 "match_key": "item_id", "match_values": ["island_evidence"], "required": 1,
			 "marker_loc": "island_evidence",
			 "text": "取走指挥链证据"},
			{"id": "extract", "kind": "event", "event": "mission_extraction_reached",
			 "match_key": "zone_id", "match_values": ["island_extraction"], "required": 1,
			 "marker_loc": "island_extraction",
			 "text": "抵达直升机坪撤离"},
		],
		"on_enter": ["island:start", "marker:island_villa_gate", "call:m12_done",
			"hint:从海岸穿过巡逻区，进入别墅院墙"],
		"on_complete": ["campaign:complete", "save:CP13", "island:stop",
			"call:ending", "wanted_max:5", "hint:"],
	},
]

# ---------------------------------------------------------------- 生命周期
func setup(save_mgr: Node, registry: Node, boot: Node) -> void:
	save = save_mgr
	reg = registry
	bootstrap = boot
	_bind_events()

func defs() -> Array:
	return MISSIONS

func def(id: String) -> Dictionary:
	for d in MISSIONS:
		if str(d["id"]) == id:
			return d
	return {}

func is_wip(id: String) -> bool:
	return bool(def(id).get("wip", false))

## 启动（或恢复）一个任务。on_enter 里的动作带副作用（发券 / 生成占领目标 /
## 开围剿波次），同一局里只允许跑一次——否则重入会把目标和卫兵复制一份。
func start_mission(id: String, force_enter := false) -> void:
	var d := def(id)
	if d.is_empty():
		push_error("[Story] 未知任务: %s" % id)
		return
	current = id
	parked_at = ""
	if not progress.has(id):
		progress[id] = {}
	var first_enter := not started_once.has(id)
	started_once[id] = true
	mission_changed.emit(id)
	GameEventBus.mission_started.emit(id)
	if first_enter or force_enter:
		_run_enter_actions(d)

## 事件入口：GameEventBus 的信号都汇到这里
func _on_event(event_name: String, payload: Dictionary) -> void:
	if current == "":
		return
	var d := def(current)
	if d.is_empty():
		return
	for o in d.get("objectives", []):
		if str(o.get("kind", "event")) != "event":
			continue
		if str(o.get("event", "")) != event_name:
			continue
		if not _match_ok(o, payload):
			continue
		_add_objective(current, str(o["id"]), int(o.get("required", 1)))

func _match_ok(o: Dictionary, payload: Dictionary) -> bool:
	var key := str(o.get("match_key", ""))
	if key == "":
		return true
	var vals: Array = o.get("match_values", [])
	var v = payload.get(key)
	if v == null:
		return false
	return vals.has(str(v))

func _add_objective(mid: String, obj_id: String, required: int) -> void:
	if not progress.has(mid):
		progress[mid] = {}
	var cnt := int(progress[mid].get(obj_id, 0)) + 1
	progress[mid][obj_id] = cnt
	var d := def(mid)
	var total := 0
	var done := 0
	for o in d.get("objectives", []):
		total += 1
		if int(progress[mid].get(str(o["id"]), 0)) >= int(o.get("required", 1)):
			done += 1
	GameEventBus.mission_objective_updated.emit(mid, obj_id, cnt)
	objective_changed.emit(mid, obj_id, done, total)
	if done >= total:
		_complete_mission(mid)
	else:
		_follow_marker(d, mid)
	_check_wip_reached()

## 目标跟随：指向第一个未完成目标的语义位置
## marker_override 供剧情模块临时改指向（如 M10：玩家一上桥就把箭头指到安全区）
func _follow_marker(d: Dictionary, mid: String) -> void:
	if marker_override != "":
		marker_changed.emit(marker_override)
		return
	for o in d.get("objectives", []):
		if int(progress.get(mid, {}).get(str(o["id"]), 0)) >= int(o.get("required", 1)):
			continue
		var loc := str(o.get("marker_loc", ""))
		marker_changed.emit(loc)
		return
	marker_changed.emit("")

## 剧情模块临时改小地图指向（传空串取消）
func set_marker_override(loc_id: String) -> void:
	marker_override = loc_id
	marker_changed.emit(loc_id)

func _complete_mission(mid: String) -> void:
	if complete_once.has(mid):
		return
	complete_once[mid] = true
	var d := def(mid)
	GameEventBus.mission_completed.emit(mid)
	# 先把 current 推进到下一个任务，再跑 on_complete——
	# on_complete 里的 "save:CPxx" 检查点才会把 current_mission_id 记成新任务；
	# 否则存档停在"刚完成的旧任务（进度已满）"，读档后 complete_once 卡死推进
	var nxt := str(d.get("next", ""))
	var paused := false
	if nxt == "":
		current = ""
		parked_at = "END"
		mission_changed.emit("")
	elif is_wip(nxt):
		current = ""
		parked_at = nxt
		paused = true
	else:
		start_mission(nxt)
	for a in d.get("on_complete", []):
		_do_action(str(a))
	if paused:
		campaign_paused.emit("本章完成 · 后续章节（%s 起）尚未接入" % nxt)

## 跑任务的 on_enter 动作（读档恢复由 restore → start_mission 触发同一入口）
func _run_enter_actions(d: Dictionary) -> void:
	for a in d.get("on_enter", []):
		_do_action(str(a))

func _check_wip_reached() -> void:
	pass

# ---------------------------------------------------------------- 动作
func _do_action(action: String) -> void:
	if action.begins_with("save:"):
		_commit_checkpoint(action.substr(5))
	elif action.begins_with("call:"):
		pending_call = action.substr(5)
		if bootstrap != null and bootstrap.has_method("play_call"):
			bootstrap.call("play_call", pending_call)
	elif action.begins_with("marker:"):
		var ml := action.substr(7)
		if ml == "":
			marker_override = ""     # 清指向时也把剧情模块的临时覆盖撤掉
		marker_changed.emit(ml)
	elif action.begins_with("hint:"):
		hint_changed.emit(action.substr(5))
	elif action.begins_with("voucher:"):
		if bootstrap != null and bootstrap.has_method("set_voucher"):
			bootstrap.call("set_voucher", action.substr(8))
	elif action.begins_with("flag:"):
		save.set_flag(action.substr(5), true)
	elif action.begins_with("reward:"):
		# reward:金额:事务ID
		var parts := action.substr(7).split(":")
		if parts.size() == 2:
			_grant_funds(int(parts[0]), "REWARD_" + parts[1])
	elif action == "spawn_targets":
		if bootstrap != null and bootstrap.has_method("spawn_occupation_targets"):
			bootstrap.call("spawn_occupation_targets")
	elif action.begins_with("wanted_max:"):
		if bootstrap != null and bootstrap.has_method("set_wanted_max"):
			bootstrap.call("set_wanted_max", int(action.substr(11)))
	elif action == "clear_targets":
		if bootstrap != null and bootstrap.has_method("clear_targets"):
			bootstrap.call("clear_targets")
	elif action.begins_with("police_assault:"):
		_module_action("police_assault", action.substr(15))
	elif action.begins_with("commander:"):
		_module_action("commander", action.substr(10))
	elif action.begins_with("bank:"):
		_module_action("bank", action.substr(5))
	elif action.begins_with("siege:"):
		_module_action("siege", action.substr(6))
	elif action.begins_with("hq:"):
		_module_action("hq", action.substr(3))
	elif action.begins_with("tank:"):
		_module_action("tank", action.substr(5))
	elif action.begins_with("intel:"):
		_module_action("intel", action.substr(6))
	elif action.begins_with("dock:"):
		_module_action("dock", action.substr(5))
	elif action.begins_with("island:"):
		_module_action("island", action.substr(7))
	elif action == "grant_rpg":
		_grant_rpg()
	elif action == "campaign:complete":
		if save != null:
			save.set_flag("campaign_completed", true)
		GameEventBus.campaign_completed.emit("guicheng")
	else:
		push_warning("[Story] 未注册动作: %s" % action)

## 世界模块动作（M03 警局 / M05-06 长官 / M07 金库），由 StoryBootstrap 转给 StoryWorld
func _module_action(module: String, verb: String) -> void:
	if bootstrap == null or not bootstrap.has_method("module_action"):
		push_warning("[Story] 缺少 module_action 桥接: %s:%s" % [module, verb])
		return
	bootstrap.call("module_action", module, verb)

## 一次性发钱（剧情资金袋用）：事务 ID 保证读档 / 重放都不会重复发放
func grant_once(amount: int, txn: String) -> void:
	_grant_funds(amount, txn)

## 行动装备：火箭筒 + 备弹（长官在银行给的）
func _grant_rpg() -> void:
	if save == null or not save.claim_reward("M06_RPG"):
		return
	var p = bootstrap.get_player() if bootstrap != null else null
	if p == null:
		return
	p.give_weapon("rpg")
	p.add_ammo("rpg", 3)
	if p.has_method("show_toast"):
		p.show_toast("获得 RPG-7 火箭筒 · 备弹 3 发", Color(1.0, 0.82, 0.45))

## 一次性资金（事务 ID 记录进存档，重放 / 读档都不会重复发）
func _grant_funds(amount: int, txn: String) -> void:
	if save == null or not save.claim_reward(txn):
		return
	var p = bootstrap.get_player() if bootstrap != null else null
	if p == null:
		return
	p.add_money(amount)
	if p.has_method("show_toast"):
		p.show_toast("行动资金 +¥%d" % amount, Color(1.0, 0.9, 0.45))

# ---------------------------------------------------------------- 检查点
func _commit_checkpoint(cp: String) -> void:
	if bootstrap == null:
		return
	var snap: Dictionary = bootstrap.build_snapshot()
	snap["checkpoint_id"] = cp
	snap["current_mission_id"] = current if current != "" else parked_at
	snap["objective_progress"] = progress
	save.commit_snapshot(snap)
	GameEventBus.checkpoint_committed.emit(cp)
	if bootstrap.has_method("on_checkpoint"):
		bootstrap.call("on_checkpoint", cp)

## 死亡后重置当前任务进度（只给追猎类 M08/M10 用，避免已完成的终端/金库被重置）
func reset_progress(mid: String) -> void:
	if mid == "" or mid != current:
		return
	progress[mid] = {}
	complete_once.erase(mid)

## 玩家倒下：只记录失败事件并广播。
## 已完成子目标一律保留（避免"目标装置已炸毁但任务又要求再炸一次"的不一致）；
## 玩家会回到检查点锚点，从原地继续未完成的目标。
func on_player_knocked_out() -> void:
	if current == "":
		return
	GameEventBus.mission_failed.emit(current, "player_down")

# ---------------------------------------------------------------- 存档恢复
func restore(progress_data: Dictionary, mission_id: String) -> void:
	progress = progress_data.duplicate(true)
	complete_once.clear()
	for mid in progress.keys():
		var d := def(str(mid))
		if d.is_empty():
			continue
		var all_done := true
		for o in d.get("objectives", []):
			if int(progress[mid].get(str(o["id"]), 0)) < int(o.get("required", 1)):
				all_done = false
		if all_done:
			complete_once[mid] = true
	if mission_id != "":
		if mission_id == "END":
			current = ""
			parked_at = "END"
		elif is_wip(mission_id):
			# 停在章节尾（例如 CP10 → M11 尚未接入）：不要启动占位任务
			current = ""
			parked_at = mission_id
		else:
			start_mission(mission_id)
			# 旧版检查点可能记在"任务完成瞬间"：current 指向进度已满的任务。
			# 此时 complete_once 已把它标记结算，玩家永远推不动 → 立即补一次推进。
			if current != "" and complete_once.has(current):
				complete_once.erase(current)
				_complete_mission(current)

# ---------------------------------------------------------------- 事件绑定
func _bind_events() -> void:
	GameEventBus.call_finished.connect(func(id): _on_event("call_finished", {"call_id": id}))
	GameEventBus.weapon_acquired.connect(
		func(w, s): _on_event("weapon_acquired", {"weapon_id": w, "source": s}))
	GameEventBus.occupation_target_disabled.connect(
		func(id): _on_event("occupation_target_disabled", {"target_id": id}))
	GameEventBus.police_assault_started.connect(
		func(): _on_event("police_assault_started", {}))
	GameEventBus.police_console_disabled.connect(
		func(id): _on_event("police_console_disabled", {"console_id": id}))
	GameEventBus.police_roof_secured.connect(func(): _on_event("police_roof_secured", {}))
	GameEventBus.helicopter_extracted.connect(
		func(v): _on_event("helicopter_extracted", {"vehicle_id": v}))
	GameEventBus.commander_contact_verified.connect(
		func(n): _on_event("commander_contact_verified", {"npc_id": n}))
	GameEventBus.companion_reached.connect(
		func(l): _on_event("companion_reached", {"location_id": l}))
	GameEventBus.bank_vault_breached.connect(
		func(v): _on_event("bank_vault_breached", {"vault_id": v}))
	GameEventBus.bank_funds_collected.connect(
		func(v, p): _on_event("bank_funds_collected", {"vault_id": v, "pickup_id": p}))
	GameEventBus.siege_escaped.connect(func(s): _on_event("siege_escaped", {"siege_id": s}))
	GameEventBus.siege_wave_cleared.connect(
		func(w): _on_event("siege_wave_cleared", {"wave_id": w}))
	GameEventBus.hq_outer_secured.connect(func(): _on_event("hq_outer_secured", {}))
	GameEventBus.hq_control_room_open.connect(func(): _on_event("hq_control_room_open", {}))
	GameEventBus.hq_interior_cleared.connect(func(): _on_event("hq_interior_cleared", {}))
	GameEventBus.regional_commander_defeated.connect(
		func(e): _on_event("regional_commander_defeated", {"entity_id": e}))
	GameEventBus.tank_bridge_escape.connect(
		func(b): _on_event("tank_bridge_escape", {"bridge_id": b}))
	GameEventBus.intel_contact_finished.connect(
		func(c): _on_event("intel_contact_finished", {"contact_id": c}))
	GameEventBus.dock_secured.connect(
		func(d): _on_event("dock_secured", {"dock_id": d}))
	GameEventBus.mission_boat_boarded.connect(
		func(b): _on_event("mission_boat_boarded", {"boat_id": b}))
	GameEventBus.island_landfall.connect(
		func(z): _on_event("island_landfall", {"zone_id": z}))
	GameEventBus.villa_gate_reached.connect(
		func(g): _on_event("villa_gate_reached", {"gate_id": g}))
	GameEventBus.final_leader_defeated.connect(
		func(e): _on_event("final_leader_defeated", {"entity_id": e}))
	GameEventBus.final_evidence_collected.connect(
		func(i): _on_event("final_evidence_collected", {"item_id": i}))
	GameEventBus.mission_extraction_reached.connect(
		func(z): _on_event("mission_extraction_reached", {"zone_id": z}))
