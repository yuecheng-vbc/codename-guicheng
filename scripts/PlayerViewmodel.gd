extends Node3D
## 第一人称手臂
##
## 不再用程序化方块拼手——直接复用第三人称那个 Soldier 模型（同一套骨骼、同一张皮），
## 只把两只手臂摆成持枪姿势。身体其余部分整体落在相机后方，
## 被近裁剪面切掉，画面上只留两条手臂和枪，和第三人称是同一个人。
##
## 手臂姿势用「两骨 IK」在骨架空间解算一次（静态）：肩膀 → 手腕目标，
## 余弦定理求肘角、极向量定肘朝向，再把结果换算成骨骼局部旋转。
## 只在换枪时重算，运行时零开销。

const SOLDIER := preload("res://assets/models/Soldier.glb")
const MODEL_SCALE := 1.20
## 模型相对相机的位置：脚底在相机下方 2.08m（比眼高 1.94m 再高 14cm）。
## 抬高一点是为了让肩膀落到画面下缘之外、手臂从下方伸进来——
## 和真人眼高平齐时，上臂会横在画面里显得又粗又堵。
## （模型 1.47m × 1.2 缩放 = 1.76m 高，眼高约 1.94m）。
## 头会被下面的 _collapse_head() 缩成一个点，所以相机可以放在眼睛位置上，
## 视野里只剩肩膀以下的手臂和枪——这才是正常的第一人称。
const MODEL_OFFSET := Vector3(0.0, -2.08, 0.0)
## 肘部极向量（相机空间）：往外、往下压
const POLE_R := Vector3(0.62, -0.62, 0.12)
const POLE_L := Vector3(-0.62, -0.62, 0.12)

var model: Node3D = null
var skel: Skeleton3D = null
var ready_ := false

func setup() -> void:
	model = SOLDIER.instantiate()
	model.scale = Vector3.ONE * MODEL_SCALE
	model.position = MODEL_OFFSET
	add_child(model)
	skel = model.find_children("*", "Skeleton3D", true, false)[0]
	var ap: AnimationPlayer = model.find_children("*", "AnimationPlayer", true, false)[0]
	if ap != null:
		ap.stop()          # 第一人称只用绑定姿势 + 手算手臂，不跑动画
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_collapse_head()
	_stretch_arms(1.26)
	_curl_fingers()
	ready_ = true
	var ir := skel.find_bone("mixamorig_RightArm")
	var im := skel.find_bone("mixamorig_RightForeArm")
	var ie := skel.find_bone("mixamorig_RightHand")
	skel.force_update_all_bone_transforms()
	var sh: Vector3 = skel.get_bone_global_pose(ir).origin
	var el: Vector3 = skel.get_bone_global_pose(im).origin
	var wr: Vector3 = skel.get_bone_global_pose(ie).origin
	var s2: float = skel.global_transform.basis.get_scale().x
	print("ARM_LEN upper=", "%.3f" % ((el - sh).length() * s2), " fore=", "%.3f" % ((wr - el).length() * s2),
		" total=", "%.3f" % ((el - sh).length() * s2 + (wr - el).length() * s2))

## 把头骨缩成一个点：整颗头（含头盔 / 面罩）跟着骨骼一起塌掉，
## 相机就能放在眼睛高度而不被自己的脑袋糊住脸。这是蒙皮骨骼的标准做法。
func _collapse_head() -> void:
	for n in ["mixamorig_Head", "mixamorig_Neck"]:
		var i := skel.find_bone(n)
		if i >= 0:
			skel.set_bone_pose_scale(i, Vector3.ONE * 0.001)
	skel.force_update_all_bone_transforms()

## 把上臂 / 前臂沿骨骼轴（局部 +Y）拉长、横向（X/Z）收细。
## CF 这类第一人称的手臂离眼睛近，原尺寸会像两根树干；拉长 + 收细后透视自然得多。
## 第一人称的手臂离眼睛太近会显得又短又粗，真实 FPS 的「手模」普遍这么干；
## 拉长后枪可以放到 0.45~0.5m，透视自然得多，手臂也不会糊住半个屏幕。
func _stretch_arms(k: float) -> void:
	for n in ["mixamorig_RightArm", "mixamorig_RightForeArm",
			"mixamorig_LeftArm", "mixamorig_LeftForeArm"]:
		var i := skel.find_bone(n)
		if i >= 0:
			skel.set_bone_pose_scale(i, Vector3(0.70, k, 0.70))
	skel.force_update_all_bone_transforms()

## 把手指弯起来握拳。绑定姿势是张开的手掌，不弯的话贴脸看就是两片"刀片"。
## 每节指骨绕自身 X 轴转 0.55rad（约 31°），三节叠起来约 90°，正好扣住握把。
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
	skel.force_update_all_bone_transforms()

## 把两只手摆到枪的握把 / 护木上（gun 是 vm_root 下的枪模型节点）
func hold(gun: Node3D, grip_local: Vector3, support_local) -> void:
	if not ready_ or gun == null:
		return
	var grip_w: Vector3 = gun.global_transform * grip_local
	_solve_arm("mixamorig_RightArm", "mixamorig_RightForeArm", "mixamorig_RightHand",
		skel.to_local(grip_w), skel.to_local(to_global(POLE_R)))
	if support_local != null:
		var sup_w: Vector3 = gun.global_transform * support_local
		_solve_arm("mixamorig_LeftArm", "mixamorig_LeftForeArm", "mixamorig_LeftHand",
			skel.to_local(sup_w), skel.to_local(to_global(POLE_L)))
	else:
		_reset_arm("mixamorig_LeftArm", "mixamorig_LeftForeArm", "mixamorig_LeftHand")

func _reset_arm(a: String, b: String, c: String) -> void:
	for n in [a, b, c]:
		var i := skel.find_bone(n)
		if i >= 0:
			skel.set_bone_pose_rotation(i, Quaternion.IDENTITY)
	skel.force_update_all_bone_transforms()

## 两骨 IK：肩 → 腕，余弦定理定肘角，极向量定肘朝向
func _solve_arm(root_name: String, mid_name: String, end_name: String,
		target: Vector3, pole: Vector3) -> void:
	var ir := skel.find_bone(root_name)
	var im := skel.find_bone(mid_name)
	var ie := skel.find_bone(end_name)
	if ir < 0 or im < 0 or ie < 0:
		return
	# 先复位这条手臂，量出真实的骨长
	skel.set_bone_pose_rotation(ir, Quaternion.IDENTITY)
	skel.set_bone_pose_rotation(im, Quaternion.IDENTITY)
	skel.set_bone_pose_rotation(ie, Quaternion.IDENTITY)
	skel.force_update_all_bone_transforms()
	var sh: Vector3 = skel.get_bone_global_pose(ir).origin
	var el0: Vector3 = skel.get_bone_global_pose(im).origin
	var wr0: Vector3 = skel.get_bone_global_pose(ie).origin
	var a := (el0 - sh).length()
	var b := (wr0 - el0).length()
	if a < 0.001 or b < 0.001:
		return
	var to := target - sh
	var d := to.length()
	if d < 0.001:
		return
	var dir := to / d
	var dd := clampf(d, absf(a - b) + 0.02, a + b - 0.01)
	var ang := acos(clampf((a * a + dd * dd - b * b) / (2.0 * a * dd), -1.0, 1.0))
	var pdir := (pole - sh).normalized()
	var axis := dir.cross(pdir)
	if axis.length() < 0.0001:
		axis = dir.cross(Vector3.UP)
	axis = axis.normalized()
	var upper := dir.rotated(axis, ang)
	var elbow := sh + upper * a
	var fore := (target - elbow).normalized()
	_set_bone_dir(ir, upper)
	skel.force_update_all_bone_transforms()
	_set_bone_dir(im, fore)
	skel.force_update_all_bone_transforms()
	_set_bone_dir(ie, fore)

## 让某根骨骼的 +Y（骨骼朝向）指向 dir
func _set_bone_dir(idx: int, dir: Vector3) -> void:
	var p := skel.get_bone_parent(idx)
	var ppose: Transform3D = skel.get_bone_global_pose(p) if p >= 0 else Transform3D.IDENTITY
	var base: Transform3D = ppose * skel.get_bone_rest(idx)
	var y := dir.normalized()
	var ref := Vector3.UP
	if absf(y.dot(ref)) > 0.95:
		ref = Vector3.BACK
	var z := (ref - y * ref.dot(y)).normalized()
	var x := y.cross(z).normalized()
	var want := Basis(x, y, z)
	var pose := base.basis.orthonormalized().inverse() * want
	skel.set_bone_pose_rotation(idx, pose.get_rotation_quaternion())
