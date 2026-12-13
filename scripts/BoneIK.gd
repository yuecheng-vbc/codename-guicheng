extends RefCounted
## 骨架两骨 IK（一次性静态解算 / 每帧解算都能用）
##
## 为什么自己写：Godot 4.7 的 `TwoBoneIK3D`（SkeletonModifier3D）对**运行时**
## 挂到骨架下的修饰器完全不参与求值（参数全部解析正确、骨骼纹丝不动），
## `SkeletonIK3D` 也报 `root_bone == -1`。所以这里直接算：
##   余弦定理求肘角 → 极向量定肘朝向 → 换算成骨骼局部旋转。
##
## 所有传入的 target / pole 都是**骨架空间**坐标（调用方用 skel.to_local() 转）。

## 解一条手臂：root=上臂、mid=前臂、end=手
static func solve_arm(skel: Skeleton3D, root_name: String, mid_name: String,
		end_name: String, target: Vector3, pole: Vector3) -> void:
	if skel == null:
		return
	var ir := skel.find_bone(root_name)
	var im := skel.find_bone(mid_name)
	var ie := skel.find_bone(end_name)
	if ir < 0 or im < 0 or ie < 0:
		return
	# 复位这条手臂再量骨长（姿势可能被上一帧改过）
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
	set_bone_dir(skel, ir, upper)
	skel.force_update_all_bone_transforms()
	set_bone_dir(skel, im, fore)
	skel.force_update_all_bone_transforms()
	set_bone_dir(skel, ie, fore)

## 让某根骨骼的 +Y（骨骼朝向）指向 dir
static func set_bone_dir(skel: Skeleton3D, idx: int, dir: Vector3) -> void:
	if idx < 0:
		return
	var p := skel.get_bone_parent(idx)
	var ppose: Transform3D = skel.get_bone_global_pose(p) if p >= 0 else Transform3D.IDENTITY
	var base: Transform3D = ppose * skel.get_bone_rest(idx)
	var y := dir.normalized()
	var ref := Vector3.UP
	if absf(y.dot(ref)) > 0.95:
		ref = Vector3.BACK
	var z := (ref - y * ref.dot(y)).normalized()
	var x := y.cross(z).normalized()
	var pose := base.basis.orthonormalized().inverse() * Basis(x, y, z)
	skel.set_bone_pose_rotation(idx, pose.get_rotation_quaternion())

## 整条手臂恢复成动画姿态
static func reset_arm(skel: Skeleton3D, names: Array) -> void:
	if skel == null:
		return
	for n in names:
		var i := skel.find_bone(str(n))
		if i >= 0:
			skel.set_bone_pose_rotation(i, Quaternion.IDENTITY)
