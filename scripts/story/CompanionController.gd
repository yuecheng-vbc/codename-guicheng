extends Node3D
## 长官剧情控制（CompanionController）—— M05 会面 / M06 带路
## ---------------------------------------------------------------------------
## - 会面：在军火店旁的会合点生成长官，E 触发身份验证对话
## - 带路：用 CityTraffic 的路网 A* 生成"沿马路"的步行折线，再向人行道侧偏移
## - 掉队：玩家离太远原地等，靠近后继续；不做可见瞬移
## - 到达银行：发 companion_reached，NPC 停在门外掩体位置
## 本模块不推进任务 ID，只发事件。

const CommanderNPC = preload("res://scripts/story/CommanderNPC.gd")

const ARRIVE_BANK := "bank_outer_rally"
const SIDE_OFFSET := 5.5          # 人行道侧偏移（米）
## 计划 M06 的完成条件是"长官与玩家均到达集结区"：长官先到就在门外等，
## 玩家进这个半径才结算，避免玩家还在半路就跳过护送段。
const ARRIVE_TOGETHER_DIST := 22.0

var main: Node
var player: Node
var world: Node
var reg: Node
var boot: Node

var npc: Node3D = null
var verified := false
var _arrive_pending := false     # 长官已到银行、还在等玩家跟上
var _context := "meet"           # meet / bank / hq —— 决定再次交谈时播哪段台词

func setup(m: Node, p: Node, w: Node, registry: Node, b: Node) -> void:
	main = m
	player = p
	world = w
	reg = registry
	boot = b

# ---------------------------------------------------------------- 生成
func _ensure_npc() -> void:
	if npc != null and is_instance_valid(npc):
		return
	npc = CommanderNPC.new()
	npc.name = "Commander"
	npc.player = player
	add_child(npc)
	npc.build()
	npc.talk_requested.connect(_on_talk)
	npc.arrived.connect(_on_arrived)

func spawn_at(pos: Vector3) -> void:
	_ensure_npc()
	_arrive_pending = false
	npc.global_position = Vector3(pos.x, 0.16, pos.z)
	npc.path = []
	npc.wp = 0
	npc.state = 0

## 剧情后段（情报站/码头/海岛）：把长官直接放到指定世界位置待命。
## 与 spawn_at 的区别：保留传入的 y（海岛岛面不是 0.16），并可控制是否可交谈。
func place_at(pos: Vector3, talk := false) -> void:
	_ensure_npc()
	_arrive_pending = false
	npc.global_position = pos
	npc.path = []
	npc.wp = 0
	npc.state = 0
	npc.set_talk_enabled(talk)
	npc.face_to((player as Node3D).global_position if player != null else pos + Vector3.FORWARD)

# ---------------------------------------------------------------- M05 会面
func meet() -> void:
	_ensure_npc()
	_arrive_pending = false
	_context = "meet"
	var p: Vector3 = reg.pos("commander_meet_point")
	npc.global_position = Vector3(p.x, 0.16, p.z)
	npc.path = []
	npc.wp = 0
	npc.state = 0                      # IDLE
	npc.set_talk_enabled(true)
	npc.face_to(player.global_position)
	if player.has_method("show_toast"):
		player.show_toast("长官在会合点等你 · 按 E 交谈", Color(0.72, 1.0, 0.72))

func _on_talk() -> void:
	if npc == null:
		return
	if verified:
		# 同一句台词放到不同场景会很怪：在指挥部说"银行那边时间不多了"就不对
		var dlg := "commander_wait"
		if _context == "hq":
			dlg = "commander_hq"
		boot.call("play_dialogue", dlg, Callable())
		return
	boot.call("play_dialogue", "commander_meet", Callable(self, "_on_meet_dialogue_done"))
	npc.set_talk_enabled(false)

func _on_meet_dialogue_done() -> void:
	verified = true
	if npc != null:
		npc.set_talk_enabled(true)
	GameEventBus.commander_contact_verified.emit("commander")
	if player.has_method("show_toast"):
		player.show_toast("身份确认 · 跟着长官前往城市银行", Color(0.75, 1.0, 0.8))

# ---------------------------------------------------------------- M06 带路
func escort() -> void:
	_ensure_npc()
	_arrive_pending = false
	var to: Vector3 = reg.pos(ARRIVE_BANK)
	var from: Vector3 = npc.global_position
	var pts := _route(from, to)
	npc.set_talk_enabled(false)
	npc.lead(pts, ARRIVE_BANK)
	# 只对"走到银行"负责：若路网不可用，给出明确错误而不是静默卡住
	if pts.is_empty():
		push_error("[Story] 长官带路失败：路网未生成可用路线 %s -> %s" % [str(from), str(to)])

func _route(from: Vector3, to: Vector3) -> Array:
	var traffic = main.get("city_traffic") if main != null else null
	if traffic != null and is_instance_valid(traffic) and traffic.has_method("walk_path"):
		var pts: Array = traffic.walk_path(from, to, SIDE_OFFSET)
		if not pts.is_empty():
			return pts
	# 兜底：直线插值（只可能出现在路网异常时，仍保证任务能完成）
	push_warning("[Story] walk_path 为空，改用直线兜底")
	var out: Array = []
	var steps := 12
	for i in range(1, steps + 1):
		var t := float(i) / float(steps)
		out.append(Vector3(lerpf(from.x, to.x, t), 0.02, lerpf(from.z, to.z, t)))
	return out

func _on_arrived(location_id: String) -> void:
	if location_id != ARRIVE_BANK:
		return
	if npc != null and is_instance_valid(npc):
		npc.set_talk_enabled(false)
	_arrive_pending = true
	if player.has_method("show_toast"):
		player.show_toast("长官已到银行门外 · 跟上去和他会合", Color(1.0, 0.86, 0.52))
	_try_emit_reached()

## 每帧检查"玩家是否也到了"：只有两人都在集结区才算 M06 完成
func _process(_delta: float) -> void:
	if _arrive_pending:
		_try_emit_reached()

func _try_emit_reached() -> void:
	if not _arrive_pending:
		return
	if npc == null or not is_instance_valid(npc):
		return
	if player == null or not is_instance_valid(player):
		return
	if player.global_position.distance_to(npc.global_position) > ARRIVE_TOGETHER_DIST:
		return
	_arrive_pending = false
	_context = "bank"
	GameEventBus.companion_reached.emit(ARRIVE_BANK)
	if player.has_method("show_toast"):
		player.show_toast("银行集结完成 · 长官在门外掩体待命", Color(0.75, 1.0, 0.8))

## 到银行后的掩体站位（长官不进金库，避免挡门 / 被爆炸卷进去）
func bank_cover() -> void:
	_ensure_npc()
	_arrive_pending = false
	_context = "bank"
	var bank = main.get("bank") if main != null else null
	var p: Vector3 = reg.pos(ARRIVE_BANK)
	if bank != null and is_instance_valid(bank):
		p = (bank as Node3D).global_position + Vector3(-13.0, 0.0, 17.0)
	npc.cover_at(p)
	npc.set_talk_enabled(false)

## M09：长官先行到地区指挥部外围（计划 M09 "与长官前往敌方据点"）。
## 银行到南桥外环有 600m 以上，让他全程步行会既慢又容易被车流卡住；
## 这里让他在玩家赶到前"先到外围占位"，玩家到的时候他在门口掩体后等。
func hq() -> void:
	_ensure_npc()
	_arrive_pending = false
	verified = true
	_context = "hq"
	var p: Vector3 = reg.pos("regional_hq_entry") if reg.has("regional_hq_entry") \
		else Vector3.ZERO
	npc.global_position = Vector3(p.x - 6.0, 0.16, p.z + 7.0)
	npc.path = []
	npc.wp = 0
	npc.state = 0                       # IDLE：站着等，不自己往楼里冲
	npc.set_talk_enabled(true)
	if player != null and is_instance_valid(player):
		npc.face_to((player as Node3D).global_position)
	if player.has_method("show_toast"):
		player.show_toast("长官已在指挥部外围占好位置 · 按 E 交谈", Color(0.75, 1.0, 0.8))

# ---------------------------------------------------------------- 存档
func snapshot() -> Dictionary:
	if npc == null or not is_instance_valid(npc):
		return {}
	return {
		"state": npc.state_name(),
		"pos": [npc.global_position.x, npc.global_position.y, npc.global_position.z],
	}

func apply_save(mission_id: String, data: Dictionary) -> void:
	# 第四章（情报站/码头/海岛）由各模块 place_at 决定长官站位，
	# 这里不能再走 bank_cover()，否则读档会把长官拉回银行。
	if mission_id in ["M11", "M12", "M13", "END"]:
		return
	_ensure_npc()
	verified = _mission_index(mission_id) > _mission_index("M05")
	var saved: Array = data.get("pos", [])
	if saved.size() == 3:
		npc.global_position = Vector3(float(saved[0]), 0.16, float(saved[2]))
	elif mission_id == "M05":
		npc.global_position = reg.pos("commander_meet_point")
	else:
		npc.global_position = reg.pos(ARRIVE_BANK)

	if mission_id == "M05":
		npc.set_talk_enabled(true)
		npc.state = 0
	elif mission_id == "M09" or mission_id == "M10":
		# 指挥部阶段：长官在楼外掩体等着，不要被读档拉回银行
		hq()
	elif mission_id == "M06" or str(data.get("state", "")) == "LEAD":
		escort()
	else:
		bank_cover()

func _mission_index(mid: String) -> int:
	# 必须覆盖到 M13：原来只排到 M08，读档回到 M09/M10 时 find() 返回 -1，
	# verified 会被算成 false，长官会重新演一遍"验明身份"的对白。
	var order := ["", "M00", "M01", "M02", "M03", "M04", "M05", "M06",
		"M07", "M08", "M09", "M10", "M11", "M12", "M13", "END"]
	return order.find(mid)

func debug_state() -> String:
	if npc == null:
		return "npc=none"
	return "state=%s pos=%s verified=%s" % [npc.state_name(), str(npc.global_position), str(verified)]
