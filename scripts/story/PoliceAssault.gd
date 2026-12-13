extends Node3D
## 警局攻坚（M03）与直升机撤离（M04）—— PoliceAssault
## ---------------------------------------------------------------------------
## 只在 M03 进入时准备场景，M04 只负责"飞离"判定，不改 PoliceStation 原有玩法：
## - 局前广场触发区：玩家进院 → 治安总署进入敌对（复用 station.on_attacked）
## - 一层指挥席终端（E）：关闭警报 → police_console_disabled
## - 楼顶守卫清空 + 站上停机坪 → police_roof_secured
## - 坐上任务直升机并离停机坪 >100m → helicopter_extracted
## 守卫走 StoryEncounter（和占领目标共用命中管线），不接管沙盒警力。

const StoryInteract = preload("res://scripts/story/StoryInteract.gd")
const StoryTrigger = preload("res://scripts/story/StoryTrigger.gd")

const HELI_EXIT_DIST := 100.0     # 水平离坪距离（米），配置化
const ROOF_TAG := "police_roof"
const FLOOR_TAG := "police_floor"

var main: Node
var player: Node
var world: Node                    # StoryWorld（提供 reg / enc）
var station: Node

var prepared := false
var console: Node3D = null
var assault_zone: Node = null
var roof_zone: Node = null

var heli_watch := false
var heli_entered := false

func setup(m: Node, p: Node, w: Node) -> void:
	main = m
	player = p
	world = w
	station = main.get("station") if main != null else null

func _enc() -> Node:
	return world.get("enc") if world != null else null

# ---------------------------------------------------------------- M03 准备
func prepare() -> void:
	if prepared:
		return
	if station == null or not is_instance_valid(station):
		push_error("[Story] 警局节点缺失，M03 无法准备")
		return
	prepared = true
	var base: Vector3 = (station as Node3D).global_position

	# 一层指挥席终端：正对大门、在接待台西侧的空地，玩家进门就能看到
	console = StoryInteract.new()
	console.name = "PoliceConsole"
	console.player = player
	add_child(console)
	console.global_position = base + Vector3(-10.4, 0.06, -3.2)
	console.setup("ps_alarm", "关闭警报终端", "console")
	console.used.connect(_on_console_used)
	console.block_text = ""

	# 室内守卫（2）：指挥席周围，玩家进门就交火
	var enc := _enc()
	if enc != null:
		enc.spawn_squad(base + Vector3(-7.0, 0.10, 2.0), 2, FLOOR_TAG)
		# 楼顶守卫（3）：停机坪东侧，必须清掉才能占楼顶
		enc.spawn_squad(base + Vector3(7.0, 10.50, 2.5), 3, ROOF_TAG)

	# 局前广场：进院即开战
	assault_zone = StoryTrigger.new()
	assault_zone.name = "PoliceAssaultZone"
	add_child(assault_zone)
	assault_zone.setup("police_assault", base + Vector3(0.0, 2.2, 16.0),
		Vector3(44.0, 6.0, 16.0), player)
	assault_zone.triggered.connect(_on_assault_entered)

	# 楼顶占领区：进入范围 + 守卫清空 才成立
	roof_zone = StoryTrigger.new()
	roof_zone.name = "PoliceRoofZone"
	add_child(roof_zone)
	roof_zone.setup("police_roof", base + Vector3(-2.0, 11.2, 0.0),
		Vector3(28.0, 4.4, 18.0), player)
	roof_zone.condition = _roof_ready
	roof_zone.triggered.connect(_on_roof_secured)

	print("[Story] M03 场景就绪 · 终端 %s · 局前触发区 %s" % [
		str(console.global_position), str(base + Vector3(0.0, 0.0, 16.0))])

func _roof_ready() -> bool:
	var enc := _enc()
	if enc == null:
		return true
	return int(enc.alive_count(ROOF_TAG)) <= 0

func _on_assault_entered(_id: String) -> void:
	if station != null and is_instance_valid(station) and station.has_method("on_attacked"):
		station.on_attacked()
	GameEventBus.police_assault_started.emit()
	if player.has_method("show_toast"):
		player.show_toast("治安总署 · 进入交战状态", Color(1.0, 0.55, 0.4))

func _on_console_used(_id: String) -> void:
	console.mark_done()
	GameEventBus.police_console_disabled.emit("ps_alarm")
	if player.has_method("show_toast"):
		player.show_toast("警报终端已关闭 · 前往楼顶停机坪", Color(0.7, 1.0, 0.8))

func _on_roof_secured(_id: String) -> void:
	GameEventBus.police_roof_secured.emit()
	if player.has_method("show_toast"):
		player.show_toast("楼顶已占领 · 停机坪直升机可用", Color(0.75, 1.0, 0.8))

# ---------------------------------------------------------------- M04 直升机
func heli() -> void:
	heli_watch = true
	heli_entered = false
	# 上一轮可能把直升机开走/打爆：任务开始时保证停机坪有一架可用的
	if station != null and is_instance_valid(station):
		# station.heli 可能是**已释放实例**（直升机坠毁后 queue_free 了，字段还指着它）。
		# 这里必须先用 Variant 接、校验有效后再赋给 Node，
		# 写成 var h: Node = station.get("heli") 会抛 "previously freed instance"
		var h_ref: Variant = station.get("heli")
		var h: Node = null
		if h_ref != null and is_instance_valid(h_ref):
			h = h_ref
		var broken: bool = h == null or bool(h.get("dead"))
		var flying: bool = h != null and bool(h.get("driving"))
		if broken and not flying and station.has_method("reset_heli"):
			station.reset_heli()

func _process(delta: float) -> void:
	if not heli_watch:
		return
	if station == null or not is_instance_valid(station):
		return
	var h_ref: Variant = station.get("heli")
	if h_ref == null or not is_instance_valid(h_ref):
		return
	var h: Node = h_ref
	if not bool(h.get("driving")):
		return
	if not heli_entered:
		heli_entered = true
		GameEventBus.helicopter_entered.emit("station_heli")
		if player.has_method("show_toast"):
			player.show_toast("已登上任务直升机 · W/S 前后 · A/D 横移 · Space/Ctrl 升降",
				Color(0.75, 0.9, 1.0))
	var pad: Vector3 = world.reg.pos("police_helicopter_pad")
	var hp: Vector3 = (h as Node3D).global_position
	var d := Vector2(hp.x - pad.x, hp.z - pad.z).length()
	if d >= HELI_EXIT_DIST:
		heli_watch = false
		GameEventBus.helicopter_extracted.emit("station_heli")
		if player.has_method("show_toast"):
			player.show_toast("已脱离治安总署警戒区", Color(0.75, 1.0, 0.8))

## 清掉触发区（避免后续任务误触）；终端与卫兵保留
func dismiss_zones() -> void:
	if assault_zone != null and is_instance_valid(assault_zone):
		assault_zone.queue_free()
	assault_zone = null
	if roof_zone != null and is_instance_valid(roof_zone):
		roof_zone.queue_free()
	roof_zone = null

func debug_state() -> String:
	return "prepared=%s console=%s roof_left=%d heli_watch=%s" % [
		str(prepared), str(console != null),
		int(_enc().alive_count(ROOF_TAG)) if _enc() != null else -1, str(heli_watch)]

## 调试用：强制触发攻坚（不等玩家走进院子）
func debug_force_assault() -> void:
	_on_assault_entered("debug")
