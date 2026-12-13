extends Node3D
## 银行金库任务（M07）—— BankHeist
## ---------------------------------------------------------------------------
## - 只有 M07 激活时，Bank 才允许"剧情金库门"被火箭筒炸开（Bank.story_gate）
## - 炸开后金库里的资金袋才是可交互的：按 E 取走 → +¥5,000,000（事务 ID 幂等）
## - 剧情模式下 Bank 不再自动送钱（story_funds_owned），避免两处加钱
## 本模块只发事件 + 调一次奖励事务，任务推进由 MissionManager 判定。

const StoryInteract = preload("res://scripts/story/StoryInteract.gd")

const FUNDS_AMOUNT := 5000000
const FUNDS_TXN := "M07_FUNDS_5000000"
const VAULT_ID := "bank_vault"
const PICKUP_ID := "cash_01"

var main: Node
var player: Node
var world: Node
var reg: Node
var boot: Node
var bank: Node

var bag: Node3D = null
var picked := false
var armed := false

func setup(m: Node, p: Node, w: Node, registry: Node, b: Node) -> void:
	main = m
	player = p
	world = w
	reg = registry
	boot = b
	bank = main.get("bank") if main != null else null

# ---------------------------------------------------------------- M07 进任务
func arm() -> void:
	armed = true
	if bank == null or not is_instance_valid(bank):
		push_error("[Story] 银行节点缺失，M07 无法激活金库门")
		return
	bank.call("set_story_gate", "armed")
	_spawn_bag()

func _spawn_bag() -> void:
	if bag != null and is_instance_valid(bag):
		return
	if bank == null or not is_instance_valid(bank):
		return
	bag = StoryInteract.new()
	bag.name = "BankFundsBag"
	bag.player = player
	add_child(bag)
	bag.global_position = (bank as Node3D).global_position + Vector3(0.0, 0.10, -10.2)
	bag.setup(PICKUP_ID, "取回行动资金", "cash")
	bag.used.connect(_on_bag_used)

func _on_bag_used(_id: String) -> void:
	if picked:
		return
	picked = true
	bag.mark_done()
	# 奖励先记账再发事件：读档 / 重放都不会重复加钱
	if boot != null and boot.has_method("grant_once"):
		boot.call("grant_once", FUNDS_AMOUNT, FUNDS_TXN)
	GameEventBus.bank_funds_collected.emit(VAULT_ID, PICKUP_ID)
	if player.has_method("show_toast"):
		player.show_toast("夺回行动资金 +¥%s" % _money_text(FUNDS_AMOUNT), Color(1.0, 0.92, 0.45))

func _money_text(n: int) -> String:
	var t := str(n)
	var out := ""
	var c := 0
	for i in range(t.length() - 1, -1, -1):
		out = t[i] + out
		c += 1
		if c % 3 == 0 and i > 0:
			out = "," + out
	return out

func clear() -> void:
	armed = false
	if bank != null and is_instance_valid(bank):
		bank.call("set_story_gate", "cleared")

# ---------------------------------------------------------------- 读档恢复
func apply_save(state: Dictionary) -> void:
	var vault_open := bool(state.get("vault_open", false))
	var funds_taken := bool(state.get("funds_taken", false))
	picked = funds_taken
	if bank == null or not is_instance_valid(bank):
		return
	if vault_open:
		bank.call("set_story_robbed")      # 门开着、警报响着，但不重复给钱
		if not funds_taken:
			bank.call("set_story_gate", "armed")
			armed = true
			_spawn_bag()
	else:
		bank.call("set_story_gate", "armed" if armed else "locked")

func snapshot() -> Dictionary:
	var vault_open := false
	if bank != null and is_instance_valid(bank):
		vault_open = bool(bank.get("vault_open"))
	return {"vault_open": vault_open, "funds_taken": picked}

func debug_state() -> String:
	return "armed=%s picked=%s bag=%s" % [str(armed), str(picked), str(bag != null)]
