extends Node3D
## 玩家角色（第三人称）—— 对齐「和平精英 / PUBG」的持枪观感
##
## 模型：assets/models/Soldier.glb（Mixamo 骨架 49 骨骼 + Idle/Walk/Run），缩放 1.2 后 1.76m。
## 持枪：枪固定在胸前（角色根节点下），**双臂每帧用两骨 IK 抓上去**，
##       所以是双手端枪，不是单手拎枪；上身侧身，左肩前送，左手才够得到护木。
##
## 时序关键：AnimationPlayer 的 process_priority 设成 -100，先跑动画；
## 本节点 _process（priority 0）在动画之后覆盖手臂与侧身，两者不打架。

const Weapons = preload("res://scripts/Weapons.gd")
const BoneIK = preload("res://scripts/BoneIK.gd")
const SOLDIER := preload("res://assets/models/Soldier.glb")
const MODEL_SCALE := 1.20

## 枪在角色静止时的朝向：枪口朝正前方，略微下压、内收
const AIM_BASIS := Vector3(-0.14, 0.10, 0.0)
## 上身侧身角（弧度）：左肩往前送，左手才够得到护木
const BLADE_SPINE := -0.16
const BLADE_CHEST := -0.28
const NECK_BACK := 0.40

## 右手握把落点（角色根空间，绝对高度）
const GRIP_ANCHOR := {
	"pistol": Vector3(0.115, 1.295, -0.330),
	"rifle": Vector3(0.100, 1.275, -0.355),
	"smg": Vector3(0.100, 1.275, -0.350),
	"shotgun": Vector3(0.100, 1.275, -0.355),
	"sniper": Vector3(0.100, 1.280, -0.360),
	"minigun": Vector3(0.070, 1.230, -0.350),
	"rpg": Vector3(0.100, 1.345, -0.320),
	"grenade": Vector3(0.120, 1.290, -0.300),
}

## 左手托点（枪模型局部空间，比第一人称靠里一点）
const SUPPORT_TP := {
	"rifle": Vector3(0.0, 0.010, -0.165),
	"smg": Vector3(0.0, 0.006, -0.168),
	"shotgun": Vector3(0.0, 0.008, -0.172),
	"sniper": Vector3(0.0, 0.030, -0.196),
	"minigun": Vector3(-0.078, -0.030, 0.130),
	"rpg": Vector3(0.0, 0.005, -0.150),
}

var model: Node3D = null
var skel: Skeleton3D = null
var anim: AnimationPlayer = null

var weapon_socket: Node3D
var gun: Node3D = null
var flash: MeshInstance3D
var flash_light: OmniLight3D

var _armed := false
var _has_support := false
var _grip_local := Vector3.ZERO
var _support_local := Vector3.ZERO
var _muzzle_local := Vector3.ZERO
var _socket_base := Vector3.ZERO
var _clip := ""
var _kick := 0.0
var _air := 0.0
var _t := 0.0
var _arm_applied := false

# ---------------------------------------------------------------- 构建
func setup() -> void:
	model = SOLDIER.instantiate()
	model.scale = Vector3.ONE * MODEL_SCALE
	add_child(model)
	skel = model.find_children("*", "Skeleton3D", true, false)[0]
	anim = model.find_children("*", "AnimationPlayer", true, false)[0]
	for a in anim.get_animation_list():
		anim.get_animation(a).loop_mode = Animation.LOOP_LINEAR
	anim.play("Idle")
	anim.process_priority = -100     # 动画先跑，本节点再覆盖手臂
	_stretch_arms(1.15)
	_clip = "Idle"
	_build_socket()

## 上臂 / 前臂沿骨骼轴拉长 15%：第三人称看不太出来，但手臂够得着更靠前的枪，
## 免得枪贴在胸口、两只手挤成一团。
func _stretch_arms(k: float) -> void:
	for n in ["mixamorig_RightArm", "mixamorig_RightForeArm",
			"mixamorig_LeftArm", "mixamorig_LeftForeArm"]:
		var i := skel.find_bone(n)
		if i >= 0:
			skel.set_bone_pose_scale(i, Vector3(1.0, k, 1.0))
	skel.force_update_all_bone_transforms()

func _build_socket() -> void:
	weapon_socket = Node3D.new()
	weapon_socket.name = "WeaponSocket"
	add_child(weapon_socket)

	var fm := StandardMaterial3D.new()
	fm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fm.albedo_color = Color(1.0, 0.92, 0.55)
	fm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	fm.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	flash = MeshInstance3D.new()
	var qm := QuadMesh.new()
	# 与 Player.gd 的第一人称火光一致：贴片缩到枪口口径级别
	qm.size = Vector2(0.022, 0.022)
	flash.mesh = qm
	flash.material_override = fm
	flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	flash.visible = false
	weapon_socket.add_child(flash)

	flash_light = OmniLight3D.new()
	flash_light.light_color = Color(1.0, 0.86, 0.55)
	flash_light.light_energy = 0.0
	flash_light.omni_range = 6.0
	weapon_socket.add_child(flash_light)

# ---------------------------------------------------------------- 武器
func set_weapon(kind: String) -> void:
	if gun != null and is_instance_valid(gun):
		gun.queue_free()
		gun = null
	_armed = kind != ""
	flash.visible = false
	flash_light.light_energy = 0.0
	if not _armed:
		_reset_arms()
		return
	var h: Dictionary = Weapons.hands(kind)
	_grip_local = h["grip"]
	_has_support = h.get("support") != null
	_support_local = SUPPORT_TP.get(kind, h["support"]) if _has_support else Vector3.ZERO
	_muzzle_local = Weapons.muzzle_local(kind)

	var anchor: Vector3 = GRIP_ANCHOR.get(kind, GRIP_ANCHOR["rifle"])
	var b := Basis.from_euler(AIM_BASIS)
	weapon_socket.transform = Transform3D(b, anchor - b * _grip_local)
	_socket_base = weapon_socket.position

	gun = Weapons.build_model(kind, 1.0)
	# 第三人称离得远，原厂深色金属在阴影里会糊成一块黑（每把枪材质都是独立实例）
	for mi in gun.find_children("*", "MeshInstance3D", true, false):
		var mesh := mi as MeshInstance3D
		if mesh.material_override is StandardMaterial3D:
			var sm := (mesh.material_override as StandardMaterial3D).duplicate() as StandardMaterial3D
			sm.albedo_color = sm.albedo_color.lightened(0.20)
			mesh.material_override = sm
	weapon_socket.add_child(gun)
	flash.position = _muzzle_local
	flash_light.position = _muzzle_local

func muzzle_global() -> Vector3:
	if not _armed or gun == null:
		return global_position + Vector3(0, 1.3, 0)
	return weapon_socket.global_transform * _muzzle_local

func kick() -> void:
	_kick = 1.0

func flash_on(t: float) -> void:
	if not _armed:
		return
	var k := clampf(t / 0.055, 0.0, 1.0)
	flash.visible = k > 0.0
	flash.rotation.z = randf() * TAU
	flash.scale = Vector3.ONE * (0.7 + k * 0.8)
	flash_light.light_energy = k * 3.0

func flash_off() -> void:
	flash.visible = false
	flash_light.light_energy = 0.0

# ---------------------------------------------------------------- 动作
## 动画选择：速度决定 Idle / Walk / Run，speed_scale 跟位移挂钩压滑步
func animate(delta: float, speed: float, on_floor: bool, vy: float, aiming: bool) -> void:
	_t += delta
	var spd := clampf(speed, 0.0, 14.0)
	_air = lerpf(_air, 0.0 if on_floor else 1.0, 1.0 - exp(-10.0 * delta))
	_kick = maxf(0.0, _kick - delta * 7.0)

	var want := "Idle"
	var rate := 1.0
	if not on_floor:
		want = "Idle"           # 这套动画没有跳跃段，腾空时收成站姿，靠整体前倾补
		rate = 0.55
	elif spd > 2.2:
		want = "Run"
		rate = clampf(spd / 6.2, 0.62, 1.60)
	elif spd > 0.4:
		want = "Walk"
		rate = clampf(spd / 1.5, 0.7, 1.6)

	if want != _clip:
		_clip = want
		anim.play(want, 0.18)
	anim.speed_scale = lerpf(anim.speed_scale, rate, 1.0 - exp(-9.0 * delta))

	# 腾空时整体前倾 / 后仰一点，补上没有跳跃动画的空白
	var tilt := -clampf(vy / 22.0, -0.18, 0.18) * _air
	model.rotation.x = lerpf(model.rotation.x, tilt, 1.0 - exp(-8.0 * delta))

	# 开火后坐：枪沿自身 +Z 后顿
	if gun != null and is_instance_valid(gun):
		weapon_socket.position = _socket_base + Vector3(0, 0, 0.045 * _kick)
		weapon_socket.rotation.x = AIM_BASIS.x + _kick * 0.16

## 每帧在动画之后覆盖：侧身 + 双臂 IK 抓枪
func _process(_delta: float) -> void:
	if not _armed or gun == null or skel == null:
		if _arm_applied:
			_reset_arms()
		return
	_apply_stance()
	_curl_fingers()
	var gt := weapon_socket.global_transform
	var back: Vector3 = gt.basis.z
	var up: Vector3 = gt.basis.y
	# 目标是手腕（骨骼原点在腕关节），从握点沿枪身往后挪 6cm
	var grip_w: Vector3 = gt * _grip_local + back * 0.06 + up * 0.02
	var pole_r: Vector3 = to_global(Vector3(0.75, 0.85, 0.35))
	BoneIK.solve_arm(skel, "mixamorig_RightArm", "mixamorig_RightForeArm",
		"mixamorig_RightHand", skel.to_local(grip_w), skel.to_local(pole_r))
	if _has_support:
		var sup_w: Vector3 = gt * _support_local + back * 0.06
		var pole_l: Vector3 = to_global(Vector3(-0.75, 0.85, 0.30))
		BoneIK.solve_arm(skel, "mixamorig_LeftArm", "mixamorig_LeftForeArm",
			"mixamorig_LeftHand", skel.to_local(sup_w), skel.to_local(pole_l))
	_arm_applied = true

## 上身侧身：脊柱 / 胸腔各扭一点，脖子反向转回来，眼睛仍朝正前方
func _apply_stance() -> void:
	_twist("mixamorig_Spine", BLADE_SPINE)
	_twist("mixamorig_Spine1", BLADE_SPINE * 0.5)
	_twist("mixamorig_Spine2", BLADE_CHEST)
	_twist("mixamorig_Neck", NECK_BACK * 0.5)
	_twist("mixamorig_Head", NECK_BACK * 0.5)
	skel.force_update_all_bone_transforms()

## 握拳：绑定姿势是张开的手掌，不弯指骨的话双手像两只张开的爪子
func _curl_fingers() -> void:
	for side in ["Right", "Left"]:
		for f in ["Index", "Middle", "Ring", "Pinky"]:
			for seg in [1, 2, 3]:
				var i := skel.find_bone("mixamorig_%sHand%s%d" % [side, f, seg])
				if i >= 0:
					skel.set_bone_pose_rotation(i, Quaternion(Vector3.FORWARD, 0.50))
		for seg in [1, 2, 3]:
			var t := skel.find_bone("mixamorig_%sHandThumb%d" % [side, seg])
			if t >= 0:
				skel.set_bone_pose_rotation(t, Quaternion(Vector3.FORWARD, 0.30))

func _twist(bone_name: String, angle: float) -> void:
	var i := skel.find_bone(bone_name)
	if i < 0:
		return
	var q := skel.get_bone_pose_rotation(i)
	skel.set_bone_pose_rotation(i, q * Quaternion(Vector3.UP, angle))

func _reset_arms() -> void:
	BoneIK.reset_arm(skel, ["mixamorig_RightArm", "mixamorig_RightForeArm", "mixamorig_RightHand",
		"mixamorig_LeftArm", "mixamorig_LeftForeArm", "mixamorig_LeftHand"])
	skel.force_update_all_bone_transforms()
	_arm_applied = false
