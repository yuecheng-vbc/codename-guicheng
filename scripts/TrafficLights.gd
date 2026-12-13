extends Node3D
## 外环路 4 个路口的信号灯：两组相位交替放行
## 同时给车流下发 hold 标记（红灯停在停止线前、前车太近也停）

var ring := 158.5   # 可以由外城信号灯覆盖成 320
const CYCLE := 22.0
const GREEN_A := 8.0
const YELLOW := 2.0
const GREEN_B := 8.0

var t := 0.0
var heads: Array = []
var corners: Array = []

func _ready() -> void:
	_build()

func _build() -> void:
	corners = [
		Vector3(ring, 0.0, -ring),
		Vector3(ring, 0.0, ring),
		Vector3(-ring, 0.0, ring),
		Vector3(-ring, 0.0, -ring),
	]
	var pole_mat := _mat(Color(0.24, 0.26, 0.29), 0.55, 0.6)
	var housing := _mat(Color(0.11, 0.12, 0.14), 0.5, 0.35)
	var lamp_colors := [Color(0.92, 0.12, 0.1), Color(0.96, 0.74, 0.12), Color(0.16, 0.86, 0.38)]

	for i in 4:
		var corner: Vector3 = corners[i]
		var prev: Vector3 = corners[(i + 3) % 4]
		var approach: Vector3 = corner - prev
		approach.y = 0.0
		approach = approach.normalized()
		var right := Vector3(-approach.z, 0.0, approach.x)

		# 立杆放在路口外侧的人行道角上，避开街角行道树
		var pole_pos: Vector3 = corner - approach * 7.0 + right * 8.5
		var arm_len := 7.5
		var head_xz: Vector3 = pole_pos - right * arm_len

		# 立杆
		var pole := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.1
		cm.bottom_radius = 0.15
		cm.height = 5.8
		cm.radial_segments = 8
		pole.mesh = cm
		pole.position = pole_pos + Vector3(0.0, 2.9, 0.0)
		pole.material_override = pole_mat
		add_child(pole)

		# 灯杆实体碰撞：车和人撞不过去
		var body := StaticBody3D.new()
		body.position = pole_pos + Vector3(0.0, 2.9, 0.0)
		var cs := CollisionShape3D.new()
		var cy := CylinderShape3D.new()
		cy.radius = 0.24
		cy.height = 5.8
		cs.shape = cy
		body.add_child(cs)
		add_child(body)

		# 横臂（悬在车道上方）
		var arm := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.17, 0.17, arm_len)
		arm.mesh = bm
		arm.basis = Basis.looking_at(-right, Vector3.UP)
		arm.position = Vector3((pole_pos.x + head_xz.x) * 0.5, 5.62, (pole_pos.z + head_xz.z) * 0.5)
		arm.material_override = pole_mat
		add_child(arm)

		# 灯箱朝向迎面来的车
		var head := Node3D.new()
		head.position = Vector3(head_xz.x, 5.0, head_xz.z)
		head.basis = Basis.looking_at(-approach, Vector3.UP)
		add_child(head)

		var box := MeshInstance3D.new()
		var hb := BoxMesh.new()
		hb.size = Vector3(0.52, 1.44, 0.34)
		box.mesh = hb
		box.material_override = housing
		head.add_child(box)

		var mats: Array = []
		for k in 3:
			var lamp := MeshInstance3D.new()
			var sm := SphereMesh.new()
			sm.radius = 0.155
			sm.height = 0.31
			sm.radial_segments = 10
			sm.rings = 6
			lamp.mesh = sm
			lamp.position = Vector3(0.0, 0.47 - float(k) * 0.47, -0.19)
			var lm := StandardMaterial3D.new()
			lm.albedo_color = lamp_colors[k] * 0.5
			lm.emission_enabled = true
			lm.emission = lamp_colors[k]
			lm.emission_energy_multiplier = 0.03
			lm.roughness = 0.35
			lamp.material_override = lm
			head.add_child(lamp)
			mats.append(lm)

		# 倒计时读秒牌（挂在灯箱下方，朝向与灯头一致）
		var plate := MeshInstance3D.new()
		var pbm := BoxMesh.new()
		pbm.size = Vector3(0.46, 0.62, 0.06)
		plate.mesh = pbm
		plate.position = Vector3(0.0, -1.02, -0.02)
		plate.material_override = _mat(Color(0.05, 0.055, 0.06), 0.65, 0.1)
		head.add_child(plate)

		var lbl := Label3D.new()
		lbl.text = "8"
		lbl.font_size = 90
		lbl.pixel_size = 0.0048
		lbl.position = Vector3(0.0, -1.02, -0.06)
		lbl.rotation.y = PI
		lbl.billboard = BaseMaterial3D.BILLBOARD_DISABLED
		lbl.shaded = false
		lbl.no_depth_test = false
		lbl.double_sided = true
		lbl.modulate = Color(1.0, 0.32, 0.26)
		lbl.outline_size = 0
		head.add_child(lbl)

		heads.append({"group": i % 2, "mats": mats, "label": lbl})

func _mat(c: Color, rough: float, metal: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

## 当前相位还剩几秒（给读秒牌用）
func _remain(group: int) -> float:
	var ph := fmod(t, CYCLE)
	var a_end := GREEN_A
	var b_start := GREEN_A + YELLOW + 2.0
	var b_end := b_start + GREEN_B
	var b_yellow_end := b_end + YELLOW
	if group == 0:
		if ph < a_end:
			return a_end - ph
		if ph < a_end + YELLOW:
			return a_end + YELLOW - ph
		return CYCLE - ph
	if ph < b_start:
		return b_start - ph
	if ph < b_end:
		return b_end - ph
	if ph < b_yellow_end:
		return b_yellow_end - ph
	return CYCLE - ph

## 0 红 / 1 黄 / 2 绿
func _state(group: int) -> int:
	var ph := fmod(t, CYCLE)
	if group == 0:
		if ph < GREEN_A:
			return 2
		if ph < GREEN_A + YELLOW:
			return 1
		return 0
	if ph < GREEN_A + YELLOW + 2.0:
		return 0
	if ph < GREEN_A + YELLOW + 2.0 + GREEN_B:
		return 2
	return 1

func is_go(corner: int) -> bool:
	return _state(corner % 2) == 2

## 车在这个位置、朝这个方向开，是否该停在停止线前（由 CityTraffic 每帧询问）
func must_stop(pos: Vector3, fwd: Vector3) -> bool:
	for i in 4:
		var c: Vector3 = corners[i]
		var to := c - pos
		to.y = 0.0
		var d := to.length()
		if d < 3.5 or d > 15.0:
			continue
		if to.normalized().dot(fwd) < 0.5:
			continue
		if not is_go(i):
			return true
	return false

func _apply(h: Dictionary, st: int) -> void:
	var mats: Array = h["mats"]
	for k in 3:
		var lm: StandardMaterial3D = mats[k]
		var lit := (k == 0 and st == 0) or (k == 1 and st == 1) or (k == 2 and st == 2)
		lm.emission_energy_multiplier = 1.9 if lit else 0.03

func _process(delta: float) -> void:
	t = fmod(t + delta, CYCLE)
	for h in heads:
		var g := int(h["group"])
		var st := _state(g)
		_apply(h, st)
		var lbl2 = h.get("label")
		if lbl2 != null:
			# 只在秒数变化时重绘文字，避免每帧重建字形网格
			var txt := str(int(ceil(_remain(g))))
			if lbl2.text != txt:
				lbl2.text = txt
			if st == 0:
				lbl2.modulate = Color(1.0, 0.32, 0.26)
			elif st == 1:
				lbl2.modulate = Color(1.0, 0.78, 0.22)
			else:
				lbl2.modulate = Color(0.34, 1.0, 0.5)
