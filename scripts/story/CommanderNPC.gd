extends Node3D
## 剧情长官 NPC（CommanderNPC）
## ---------------------------------------------------------------------------
## 无物理碰撞体的人形 NPC：车流撞不到、流弹打不到（剧情必需角色不参与伤害结算）。
## 状态机与服务对象：
##   IDLE  原地待命（玩家靠近时可交谈）
##   LEAD  沿预设路点带路（路点由 CompanionController 用路网 A* 生成）
##   WAIT  玩家掉队太远 → 原地等
##   COVER 到达银行掩体，停止带路
## 只负责"走/停/转身/被交互"，不推进任务 ID。

signal talk_requested()
signal arrived(location_id: String)

enum S { IDLE, LEAD, WAIT, COVER }

const WALK_SPEED := 4.6
const CATCHUP_MAX := 95.0        # 玩家离得太远就停（不让 NPC 独自跑完全程）
const RESUME_DIST := 32.0

var player: Node = null
var state: int = S.IDLE
var path: Array = []
var wp := 0
var arrive_id := ""
var talk_enabled := false
var talk_radius := 4.6
# 剧情 NPC 可定制（情报员复用同一套人形与交互）
var title := "长官"
var prompt_text := "按 E · 与长官交谈"
var beacon_color := Color(0.45, 1.0, 0.55)

var vis: Node3D
var leg_l: Node3D
var leg_r: Node3D
var arm_l: Node3D
var arm_r: Node3D
var prompt: Label3D
var beacon: OmniLight3D

var _walk_t := 0.0
var _moving := false
var _face := 0.0

func build() -> void:
	vis = Node3D.new()
	vis.name = "Vis"
	add_child(vis)

	var coat := _mat(Color(0.17, 0.20, 0.24), 0.9)
	var coat2 := _mat(Color(0.12, 0.14, 0.17), 0.9)
	var skin := _mat(Color(0.78, 0.63, 0.52), 0.95)
	var hair := _mat(Color(0.58, 0.58, 0.60), 0.95)
	var boot := _mat(Color(0.10, 0.10, 0.11), 0.85)
	var accent := _mat(Color(0.55, 0.42, 0.18), 0.6, 0.3)

	# 躯干（长风衣）
	_box(vis, Vector3(0.0, 1.16, 0.0), Vector3(0.52, 0.78, 0.32), coat)
	_box(vis, Vector3(0.0, 0.72, 0.0), Vector3(0.54, 0.22, 0.34), coat2)
	# 领口与腰带
	_box(vis, Vector3(0.0, 1.48, 0.02), Vector3(0.30, 0.10, 0.30), coat2)
	_box(vis, Vector3(0.0, 0.92, 0.0), Vector3(0.56, 0.07, 0.36), accent)
	# 头 / 头发 / 耳
	_box(vis, Vector3(0.0, 1.66, 0.0), Vector3(0.24, 0.26, 0.24), skin)
	_box(vis, Vector3(0.0, 1.80, 0.01), Vector3(0.26, 0.08, 0.26), hair)
	_box(vis, Vector3(0.0, 1.72, 0.13), Vector3(0.22, 0.05, 0.03), hair)

	# 手臂（肩关节枢轴，走路时前后摆）
	arm_l = _pivot(vis, Vector3(-0.34, 1.46, 0.0))
	_box(arm_l, Vector3(0.0, -0.30, 0.0), Vector3(0.15, 0.60, 0.16), coat)
	_box(arm_l, Vector3(0.0, -0.62, 0.0), Vector3(0.12, 0.12, 0.12), skin)
	arm_r = _pivot(vis, Vector3(0.34, 1.46, 0.0))
	_box(arm_r, Vector3(0.0, -0.30, 0.0), Vector3(0.15, 0.60, 0.16), coat)
	_box(arm_r, Vector3(0.0, -0.62, 0.0), Vector3(0.12, 0.12, 0.12), skin)

	# 腿（髋关节枢轴）
	leg_l = _pivot(vis, Vector3(-0.14, 0.86, 0.0))
	_box(leg_l, Vector3(0.0, -0.40, 0.0), Vector3(0.19, 0.82, 0.21), coat2)
	_box(leg_l, Vector3(0.0, -0.82, 0.03), Vector3(0.20, 0.12, 0.27), boot)
	leg_r = _pivot(vis, Vector3(0.14, 0.86, 0.0))
	_box(leg_r, Vector3(0.0, -0.40, 0.0), Vector3(0.19, 0.82, 0.21), coat2)
	_box(leg_r, Vector3(0.0, -0.82, 0.03), Vector3(0.20, 0.12, 0.27), boot)

	# 头顶呼号 + 脚下绿光（小地图之外的第二重辨识）
	var tag := Label3D.new()
	tag.text = title
	tag.font_size = 34
	tag.pixel_size = 0.0055
	tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	tag.modulate = Color(0.72, 1.0, 0.72)
	tag.outline_size = 7
	tag.outline_modulate = Color(0.0, 0.0, 0.0, 0.85)
	tag.position = Vector3(0.0, 2.10, 0.0)
	add_child(tag)

	prompt = Label3D.new()
	prompt.text = prompt_text
	prompt.font_size = 36
	prompt.pixel_size = 0.0058
	prompt.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	prompt.modulate = Color(1.0, 0.92, 0.6)
	prompt.outline_size = 7
	prompt.outline_modulate = Color(0.0, 0.0, 0.0, 0.85)
	prompt.position = Vector3(0.0, 1.95, 0.0)
	prompt.visible = false
	add_child(prompt)

	beacon = OmniLight3D.new()
	beacon.light_color = beacon_color
	beacon.light_energy = 0.5
	beacon.omni_range = 4.0
	beacon.position = Vector3(0.0, 0.4, 0.0)
	add_child(beacon)

func _mat(c: Color, rough := 0.9, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

func _box(parent: Node3D, pos: Vector3, size: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)

func _pivot(parent: Node3D, pos: Vector3) -> Node3D:
	var n := Node3D.new()
	n.position = pos
	parent.add_child(n)
	return n

# ---------------------------------------------------------------- 行为
func lead(points: Array, location_id := "") -> void:
	path = points.duplicate()
	wp = 0
	arrive_id = location_id
	state = S.LEAD if not path.is_empty() else S.COVER

func cover_at(pos: Vector3) -> void:
	path = []
	wp = 0
	state = S.COVER
	global_position = Vector3(pos.x, 0.16, pos.z)

func set_talk_enabled(on: bool) -> void:
	talk_enabled = on
	if prompt != null and not on:
		prompt.visible = false

func face_to(pos: Vector3) -> void:
	var d := pos - global_position
	d.y = 0.0
	if d.length() > 0.05:
		_face = atan2(d.x, d.z)

func _process(delta: float) -> void:
	var ppos := Vector3.ZERO
	var have_p := player != null and is_instance_valid(player)
	if have_p:
		ppos = (player as Node3D).global_position
	var dist := 9999.0
	if have_p:
		dist = Vector2(ppos.x - global_position.x, ppos.z - global_position.z).length()

	match state:
		S.LEAD:
			if dist > CATCHUP_MAX:
				state = S.WAIT
			else:
				_advance(delta)
		S.WAIT:
			_moving = false
			if dist < RESUME_DIST:
				state = S.LEAD
			elif have_p:
				face_to(ppos)
		S.IDLE, S.COVER:
			_moving = false
			if have_p and dist < 14.0:
				face_to(ppos)

	_animate(delta)
	_update_prompt(dist)

func _advance(delta: float) -> void:
	if wp >= path.size():
		_moving = false
		state = S.COVER
		return
	var target: Vector3 = path[wp]
	var to := target - global_position
	to.y = 0.0
	var d := to.length()
	if d < 1.1:
		wp += 1
		if wp >= path.size():
			_moving = false
			state = S.COVER
			arrived.emit(arrive_id)
		return
	var dir := to / d
	var step: float = minf(WALK_SPEED * delta, d)
	global_position += dir * step
	global_position.y = 0.16
	_face = atan2(dir.x, dir.z)
	_moving = step > 0.0005

func _animate(delta: float) -> void:
	if vis != null:
		# 模型朝向：+Z 为正面（与警察局模型一致）
		vis.rotation.y = lerp_angle(vis.rotation.y, _face, 1.0 - exp(-8.0 * delta))
	if _moving:
		_walk_t += delta * 7.2
		var sw := sin(_walk_t)
		if leg_l != null:
			leg_l.rotation.x = sw * 0.62
			leg_r.rotation.x = -sw * 0.62
			arm_l.rotation.x = -sw * 0.48
			arm_r.rotation.x = sw * 0.48
	else:
		_walk_t = lerpf(_walk_t, 0.0, 1.0 - exp(-6.0 * delta))
		var k := 1.0 - exp(-8.0 * delta)
		if leg_l != null:
			leg_l.rotation.x = lerpf(leg_l.rotation.x, 0.0, k)
			leg_r.rotation.x = lerpf(leg_r.rotation.x, 0.0, k)
			arm_l.rotation.x = lerpf(arm_l.rotation.x, 0.0, k)
			arm_r.rotation.x = lerpf(arm_r.rotation.x, 0.0, k)
	if beacon != null:
		beacon.light_energy = 0.35 + 0.25 * sin(Time.get_ticks_msec() * 0.003)

func _update_prompt(dist: float) -> void:
	if prompt == null:
		return
	prompt.visible = talk_enabled and dist < talk_radius

func _unhandled_key_input(event: InputEvent) -> void:
	if not talk_enabled:
		return
	if not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo or k.keycode != KEY_E:
		return
	if player == null or not is_instance_valid(player):
		return
	if bool(player.get("ui_lock")):
		return
	if (player as Node3D).global_position.distance_to(global_position) > talk_radius:
		return
	talk_requested.emit()
	get_viewport().set_input_as_handled()

func state_name() -> String:
	return ["IDLE", "LEAD", "WAIT", "COVER"][state] if state >= 0 and state < 4 else "?"
