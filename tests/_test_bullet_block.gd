extends SceneTree
## 回归测试：子弹不能穿过任何墙和玻璃
##
## 判据用真实命中判定 Main.trace_shot（和玩家开枪走的是同一条路径）：
## 对每个「墙 / 玻璃」面板，从面板外侧 1.5m 垂直打一条弹道，
## 命中点必须落在面板表面 ±0.6m 内，否则说明子弹能穿过去。
##
## 扫描范围：全场景所有可见的 BoxMesh 面板
##   · 玻璃（材质 transparency != DISABLED）——用户要求「子弹不许穿玻璃」
##   · 不透明墙面（薄轴水平、厚度 <=0.9m、高 >=1.2m、面宽 >=0.6m）
## 排除：飞行器（机翼 / 垂尾 / 座舱盖——那是载具不是建筑）
##
##   godot --headless --path . -s scripts/_test_bullet_block.gd

var city: Node
var fails := 0
var checked := 0
var skipped := 0

func ck(cond: bool, msg: String) -> void:
	if cond:
		print("  PASS  ", msg)
	else:
		fails += 1
		print("  FAIL  ", msg)

func _initialize() -> void:
	var packed: PackedScene = load("res://main.tscn")
	city = packed.instantiate()
	root.add_child(city)
	for i in 30:
		await process_frame
	paused = false
	var gate: Node = root.find_child("ModeGate", true, false)
	if gate != null:
		gate.queue_free()
	for i in 3:
		await process_frame

	print("[子弹穿墙 / 穿玻璃]")
	var leaks: Array = []
	_scan(city, leaks)
	print("  扫描墙/玻璃面板 %d 个（跳过飞行器 %d 个），穿透 %d 个" % [
		checked, skipped, leaks.size()])
	for l in leaks:
		print("     穿透：%s  %s  pos=(%.1f, %.1f, %.1f) size=%s" % [
			l["kind"], l["path"], l["pos"].x, l["pos"].y, l["pos"].z, str(l["size"])])
	ck(leaks.is_empty(), "所有墙和玻璃都挡住子弹（穿透 %d 处）" % leaks.size())

	print("[不透明建筑挡子弹]")
	var bld_leaks: Array = []
	_check_buildings(city, bld_leaks)
	print("  检查大型实体建筑 %d 栋，穿透 %d 栋" % [bld_count, bld_leaks.size()])
	for l in bld_leaks:
		print("     穿透：%s pos=(%.1f, %.1f, %.1f) size=%s" % [
			l["path"], l["pos"].x, l["pos"].y, l["pos"].z, str(l["size"])])
	ck(bld_leaks.is_empty(), "所有不透明建筑都挡住子弹（穿透 %d 栋）" % bld_leaks.size())

	print("[楼梯挡子弹]")
	_check_stairs()

	await _check_doors()

	print("BULLET_BLOCK_TEST fails=", fails)
	quit(1 if fails > 0 else 0)

var bld_count := 0

# ---------------------------------------------------------------- 墙 / 玻璃
func _scan(n: Node, leaks: Array) -> void:
	for ch in n.get_children():
		if ch is MeshInstance3D:
			_check_panel(ch as MeshInstance3D, leaks)
		_scan(ch, leaks)

func _check_panel(mi: MeshInstance3D, leaks: Array) -> void:
	if not mi.visible:
		return
	var mesh := mi.mesh
	if mesh == null or not (mesh is BoxMesh):
		return
	var pth := str(mi.get_path()).replace("/root/Main", "")
	# 飞行器部件（机翼 / 垂尾 / 座舱盖）是载具，不是建筑外墙
	if pth.contains("/Jet_") or pth.contains("/StationHeli"):
		skipped += 1
		return
	var bm := mesh as BoxMesh
	var size := bm.size
	var trans := "opaque"
	var mat := mi.material_override
	if mat == null:
		mat = mi.get_surface_override_material(0)
	if mat is BaseMaterial3D:
		if (mat as BaseMaterial3D).transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			trans = "glass"

	# 候选法线轴：薄轴必须在 X / Z（水平），否则是屋顶 / 地面这类水平板
	var cand: Array = []
	for ax in [0, 2]:
		var t: float = size.x if ax == 0 else size.z
		if t > 0.9:
			continue
		if size.y < 1.2:
			continue
		var other: float = size.z if ax == 0 else size.x
		if other < 0.6:
			continue
		cand.append(ax)
	if cand.is_empty():
		return
	# 楼梯踏步是楔形（一级比一级高），"面板表面 ±0.6m" 这个判据套不上：
	# 挡住子弹的是相邻那级台阶，而不是踏步自己的表面。
	# 踏步由「子弹专用层」单独覆盖（见 _check_stairs），这里跳过并记账。
	if _is_stair_tread(mi, size, cand):
		skipped += 1
		return
	checked += 1

	var basis := mi.global_transform.basis
	var cols: Array[Vector3] = [basis.x, basis.y, basis.z]
	var center: Vector3 = mi.global_transform.origin
	var blocked := false
	for ax in cand:
		var nrm: Vector3 = cols[ax].normalized()
		var half := (size.x if ax == 0 else size.z) * 0.5 * cols[ax].length()
		for s in [1.0, -1.0]:
			var from: Vector3 = center + nrm * (s * (half + 1.5))
			var r: Dictionary = city.trace_shot(from, -nrm * s)
			if str(r["kind"]) != "static":
				continue
			var d := from.distance_to(r["pos"] as Vector3)
			if absf(d - 1.5) <= 0.6:
				blocked = true
				break
		if blocked:
			break
	if not blocked:
		leaks.append({"kind": trans, "path": pth, "pos": center, "size": size})

# ---------------------------------------------------------------- 楼梯判据
## 踏步特征：薄轴是 X（沿爬升方向）、落脚在地面上、Z 向进深很浅。
## 真正的墙在 X 方向薄的话，Z 向一定很长（警局侧墙 16m、银行幕墙 200m+）。
func _is_stair_tread(mi: MeshInstance3D, size: Vector3, cand: Array) -> bool:
	if not cand.has(0):
		return false
	if size.x > 1.0 or size.z > 2.5:
		return false
	# 落脚点必须贴着所属节点的地面（警局自己抬高了一点点，所以不能跟世界 0 比）
	var bottom: float = mi.global_position.y - size.y * 0.5
	var base: float = 0.0
	var p := mi.get_parent()
	if p is Node3D:
		base = (p as Node3D).global_position.y
	return absf(bottom - base) <= 0.05

# ---------------------------------------------------------------- 楼梯专用校验
## 楼梯不在面板判据里，单独确认「整段楼梯挡子弹」
func _check_stairs() -> void:
	var st: Node = city.get("station")
	if st == null or not is_instance_valid(st):
		ck(true, "警局不在场，跳过楼梯校验")
		return
	var root: Node3D = st as Node3D
	# 楼梯在警局本地 x -12..+12 / z=-8，顶面高度 = H+0.26 = 10.46
	var y := 2.0
	var z := root.global_position.z - 8.0
	var x0 := root.global_position.x - 16.0
	var from := Vector3(x0, y, z)
	var r: Dictionary = city.trace_shot(from, Vector3(1.0, 0.0, 0.0))
	ck(str(r["kind"]) == "static", "楼梯实体挡子弹（从西侧平射 → %s）" % str(r["kind"]))
	# 再从上面垂直打下来，必须被踏步 / 斜面挡住
	var r2: Dictionary = city.trace_shot(Vector3(root.global_position.x, 16.0, z),
		Vector3(0.0, -1.0, 0.0))
	ck(str(r2["kind"]) == "static", "楼梯顶面挡子弹（从上方垂直打 → %s）" % str(r2["kind"]))

# ---------------------------------------------------------------- 自动门
## 玻璃自动门：关着时必须挡子弹，滑开后必须放行（否则玩家进不了银行 / 军火超市）
func _check_doors() -> void:
	print("[自动玻璃门]")
	var player: Node = city.get("player_node")
	if player == null or not is_instance_valid(player):
		ck(false, "找不到玩家")
		return
	var cases := [
		["城市银行", city.get("bank")],
		["军火超市", city.get("shop")],
	]
	for c in cases:
		var title: String = str(c[0])
		var b: Node = c[1]
		if b == null or not is_instance_valid(b):
			ck(true, "%s 不在场，跳过" % title)
			continue
		# 门扇节点（左扇）：打在玻璃中心，不要打两扇之间的缝
		var leaf: Node3D = b.get("door_l") as Node3D
		if leaf == null or not is_instance_valid(leaf):
			ck(false, "%s 找不到门扇节点" % title)
			continue
		var leaf_pos: Vector3 = leaf.global_transform.origin + Vector3(0.0, 1.5, 0.0)
		# ① 门关着（玩家站远点）→ 挡住子弹
		player.global_position = leaf_pos + Vector3(0.0, 0.0, 40.0)
		await process_frame
		await process_frame
		var dir := Vector3(0.0, 0.0, -1.0)
		var from_closed: Vector3 = leaf_pos + Vector3(0.0, 0.0, 3.0)
		var r_closed: Dictionary = city.trace_shot(from_closed, dir)
		var closed_d: float = from_closed.distance_to(r_closed["pos"] as Vector3)
		ck(closed_d <= 3.4, "%s 玻璃门关闭时挡子弹（命中距离 %.2fm）" % [title, closed_d])
		# ② 门滑开（玩家走到门口）→ 放行
		player.global_position = leaf_pos + Vector3(0.0, 0.0, 1.0)
		for i in 40:
			await process_frame
		var r_open: Dictionary = city.trace_shot(from_closed, dir)
		var open_d: float = from_closed.distance_to(r_open["pos"] as Vector3)
		ck(open_d > closed_d + 0.5, "%s 玻璃门滑开后放行（%.2fm → %.2fm）" % [
			title, closed_d, open_d])

# ---------------------------------------------------------------- 不透明建筑
## 「不透明的建筑」= 体量够大的实心盒体：子弹必须停在它的表面
func _check_buildings(n: Node, leaks: Array) -> void:
	for ch in n.get_children():
		if ch is MeshInstance3D:
			_check_building(ch as MeshInstance3D, leaks)
		_check_buildings(ch, leaks)

func _check_building(mi: MeshInstance3D, leaks: Array) -> void:
	if not mi.visible:
		return
	var mesh := mi.mesh
	if mesh == null or not (mesh is BoxMesh):
		return
	var pth := str(mi.get_path()).replace("/root/Main", "")
	if pth.contains("/Jet_") or pth.contains("/StationHeli"):
		return
	var bm := mesh as BoxMesh
	var size := bm.size
	# 三向都 >=4m 的才算「一栋楼」
	if size.x < 4.0 or size.y < 4.0 or size.z < 4.0:
		return
	var basis := mi.global_transform.basis
	var cols: Array[Vector3] = [basis.x, basis.y, basis.z]
	var center: Vector3 = mi.global_transform.origin
	bld_count += 1
	# 从四个水平方向各打一条：任一方向被表面挡住即算合格
	for ax in [0, 2]:
		for s in [1.0, -1.0]:
			var nrm: Vector3 = cols[ax].normalized()
			var half := (size.x if ax == 0 else size.z) * 0.5 * cols[ax].length()
			var from: Vector3 = center + nrm * (s * (half + 1.5))
			var r: Dictionary = city.trace_shot(from, -nrm * s)
			if str(r["kind"]) != "static":
				continue
			var d := from.distance_to(r["pos"] as Vector3)
			if absf(d - 1.5) <= 0.8:
				return
	leaks.append({"path": pth, "pos": center, "size": size})
