extends Node3D
## 悬赏处的线索（M11）—— IntelContact
## ---------------------------------------------------------------------------
## 计划 STORY-12 前半：利用现有底商/停车场角落改造成情报站。
## - 情报员复用剧情 NPC 的人形与 E 交互（只换呼号/光色/台词）。
## - 对话结束发 intel_contact_finished("intel_01")；对话可重复播放。
## - 不推进任务 ID，不做码头/船的逻辑（那是 DockMission）。

const CommanderNPC = preload("res://scripts/story/CommanderNPC.gd")

const CONTACT_ID := "intel_01"

var main: Node
var player: Node
var world: Node
var reg: Node
var boot: Node

var started := false
var done := false
var npc: Node3D = null
var built := false

func setup(m: Node, p: Node, w: Node, registry: Node, b: Node) -> void:
	main = m
	player = p
	world = w
	reg = registry
	boot = b

func start() -> void:
	if started:
		return
	started = true
	if not reg.has("intel_safehouse"):
		push_error("[Story] 情报站位置未注册")
		return
	_build_props()
	_ensure_npc()
	var comp = world.get("companion") if world != null else null
	if comp != null and comp.has_method("place_at"):
		comp.call("place_at", reg.pos("intel_safehouse") + Vector3(-4.0, 0.2, 3.0), false)
	var ms = boot.get("missions") if boot != null else null
	if ms != null:
		done = int(ms.progress.get("M11", {}).get("intel", 0)) >= 1
	npc.call("set_talk_enabled", true)
	_toast("情报站在停车场东北角 · 找情报员问码头的事", Color(0.82, 0.72, 1.0))

func stop() -> void:
	if npc != null and is_instance_valid(npc):
		npc.call("set_talk_enabled", false)

# ---------------------------------------------------------------- 生成
func _ensure_npc() -> void:
	if npc != null and is_instance_valid(npc):
		return
	npc = CommanderNPC.new()
	npc.name = "IntelContact"
	npc.player = player
	npc.set("title", "情报员")
	npc.set("prompt_text", "按 E · 与情报员交谈")
	npc.set("beacon_color", Color(0.72, 0.52, 1.0))
	add_child(npc)
	npc.call("build")
	(npc as Node3D).global_position = Vector3(reg.pos("intel_safehouse").x - 2.0, 0.2,
		reg.pos("intel_safehouse").z + 2.0)
	npc.talk_requested.connect(_on_talk)

func _build_props() -> void:
	if built:
		return
	built = true
	var p: Vector3 = reg.pos("intel_safehouse")
	var dark := _mat(Color(0.13, 0.12, 0.16), 0.85)
	var purple := _mat(Color(0.38, 0.24, 0.55), 0.55, 0.2)
	var crate := _mat(Color(0.30, 0.24, 0.16), 0.95)
	# 安全屋：一个不显眼的铁皮棚 + 侧门
	_box(p + Vector3(2.6, 1.4, 1.0), Vector3(5.0, 2.8, 4.2), dark)
	_col(p + Vector3(2.6, 1.4, 1.0), Vector3(5.0, 2.8, 4.2))
	_box(p + Vector3(2.6, 2.9, 1.0), Vector3(5.4, 0.2, 4.6), purple)
	# 门口情报板
	var sign := Label3D.new()
	sign.text = "情报站\nINTEL"
	sign.font_size = 38
	sign.pixel_size = 0.006
	sign.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sign.modulate = Color(0.86, 0.70, 1.0)
	sign.outline_size = 8
	sign.outline_modulate = Color(0.05, 0.02, 0.08, 0.95)
	sign.position = p + Vector3(0.0, 3.2, 1.0)
	add_child(sign)
	# 木箱 + 紫色情报灯
	for i in 3:
		_box(p + Vector3(-1.6 + float(i) * 1.1, 0.45, 4.0), Vector3(0.9, 0.9, 0.9), crate)
		var l := OmniLight3D.new()
		l.position = p + Vector3(-1.6 + float(i) * 1.1, 1.1, 4.0)
		l.light_color = Color(0.66, 0.42, 1.0)
		l.light_energy = 0.5
		l.omni_range = 5.0
		add_child(l)
	var wash := OmniLight3D.new()
	wash.position = p + Vector3(0.0, 4.2, 3.0)
	wash.light_color = Color(0.72, 0.52, 1.0)
	wash.light_energy = 1.0
	wash.omni_range = 12.0
	add_child(wash)

# ---------------------------------------------------------------- 对话
func _on_talk() -> void:
	if npc == null or not is_instance_valid(npc):
		return
	npc.call("set_talk_enabled", false)
	boot.call("play_dialogue", "intel_meet", Callable(self, "_on_dialogue_done"))

func _on_dialogue_done() -> void:
	if npc != null and is_instance_valid(npc):
		npc.call("set_talk_enabled", true)
	if not done:
		done = true
		GameEventBus.intel_contact_finished.emit(CONTACT_ID)
		_toast("情报员：码头有一条补给船 · 目标已标记", Color(0.86, 0.74, 1.0))
	else:
		_toast("情报员：码头还等着你，别磨蹭", Color(0.82, 0.72, 1.0))

func debug_finish() -> void:
	if done:
		return
	done = true
	GameEventBus.intel_contact_finished.emit(CONTACT_ID)
	_toast("情报员：码头有一条补给船 · 目标已标记", Color(0.86, 0.74, 1.0))

# ---------------------------------------------------------------- 工具
func _toast(text: String, col := Color(1.0, 0.8, 0.45)) -> void:
	if player != null and is_instance_valid(player) and player.has_method("show_toast"):
		player.show_toast(text, col)

func _mat(c: Color, rough := 0.85, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

func _box(pos: Vector3, size: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	add_child(mi)

func _col(pos: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	body.add_child(cs)
	add_child(body)
