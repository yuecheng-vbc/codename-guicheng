extends Node
## 城市车辆交通：真实路网 + A* 规划 + 沿路行驶 + 司机式避障
##
## 设计要点（对应"车辆要像正常人一样绕路、避障，不能横移"）：
##   1. 车辆只在【路网节点】之间走，路径是"中心线 → 路口圆角 → 车道偏移"生成的平滑曲线，
##      车头永远朝行进方向，位置靠"前进 + 打方向"积分出来，没有任何横向平移。
##   2. 前方有车 → 收油跟车（间距越小越慢）；停住超过 1.5 秒才打灯变到内侧车道超车，
##      变道也是"朝内偏的斜线开过去"，不是瞬移。
##   3. 换道还过不去（前面是横在路上的车/残骸）→ 把当前路段临时标成"堵了"，
##      用 A* 重新规划一条绕路，从下一个路口拐走。封锁 20 秒后自动解除。
##   4. 红绿灯：只在有信号机的 4+4 个路口生效，红灯停在停止线前。
##   5. 桥：路网把四座桥接进图里，车会自己开上桥、过河、进外城。

const PITCH := 80.0            # 与内城/外城共用的 80m 路网模数
const IDX := 7                 # 网格 -7..7 → ±560m
const INNER_EDGE := 176.0      # 护城河内岸
const OUTER_EDGE := 320.0      # 外城环路（过河后的第一圈路）
const LANE_NEAR := 1.5         # 城区窄路：沥青只有 10m 宽，路缘还停着车，车道贴中线一点
const LANE_BRIDGE := 4.6       # 桥面 24m 宽，按真实车道走
const CELL := 26.0             # 空间哈希格边长
const BLOCK_TTL := 20.0        # 路段封锁时长
const SIREN_RADIUS := 95.0     # 警笛避让影响半径（米）
const SIREN_PULL := 2.4        # 让行时向右靠边的最大横移（米）
const KNOCK_DECEL := 9.8       # 被撞后轮胎摩擦（真实干沥青 μ≈1.0）

var main: Node
var river: Node
var cars: Array = []                  # 与 main.traffic 同一个数组
var pts: Dictionary = {}              # Vector2i 节点 -> Vector3 坐标
var adj: Dictionary = {}              # Vector2i -> Array[Vector2i]
var blocked: Dictionary = {}          # 边 key -> 解封时间
var lights: Array = []                # 有信号机的路口控制器

## ---------------- 警笛避让（VIS-C）：由玩家驾驶的警车播报，全城车辆让行
var siren_active := false
var siren_pos := Vector3.ZERO
var siren_src: Node3D = null


## 设置警笛状态（每帧由 Player 同步：on + 警车位置 + 警车节点）
func set_siren(on: bool, pos: Vector3, src: Node3D = null) -> void:
	siren_active = on
	siren_pos = pos
	siren_src = src
var clock := 0.0
var rng := RandomNumberGenerator.new()
var _cells: Dictionary = {}           # 每帧重建的车辆空间哈希
var _move_set: Dictionary = {}        # 本帧还在动的车（路缘停车不算，避免被停车带堵死）
var _ready_done := false
var building_boxes: Array = []        # 城内建筑 AABB（路径点防穿楼）

func setup(m: Node, count := 48) -> void:
	main = m
	river = m.get_node_or_null("River")
	cars = m.traffic
	rng.seed = 7712
	_collect_buildings()
	_build_graph()
	for nm in ["TrafficLights", "TrafficLightsOuter"]:
		var l: Node = m.get_node_or_null(nm)
		if l != null:
			lights.append(l)
	_spawn(count)
	_ready_done = true
	print("TRAFFIC nodes=%d edges=%d cars=%d boxes=%d" % [
		pts.size(), _edge_count(), cars.size(), building_boxes.size()])

## 缓存城内大建筑 AABB：路口切角/车道偏移压到楼角时，把路径点拉回路面
func _collect_buildings() -> void:
	building_boxes.clear()
	if main == null:
		return
	var st = main.get("statics")
	if st == null:
		return
	for cs in st.get_children():
		if cs is CollisionShape3D and cs.shape is BoxShape3D:
			var sh := (cs as CollisionShape3D).shape as BoxShape3D
			if sh.size.y < 4.0 or sh.size.x < 6.0 or sh.size.z < 6.0:
				continue
			var c: Vector3 = (cs as Node3D).global_position
			if absf(c.x) > 700.0 or absf(c.z) > 700.0:
				continue
			building_boxes.append({"c": c, "s": sh.size})

func _inside_building(p: Vector3) -> bool:
	for b in building_boxes:
		var c: Vector3 = b["c"]
		var s: Vector3 = b["s"]
		# 留 0.6m 边距：外城有些路网节点紧贴楼角，避免把擦边误判成穿楼
		if absf(p.x - c.x) < s.x * 0.5 - 0.6 \
				and absf(p.z - c.z) < s.z * 0.5 - 0.6 \
				and p.y < c.y + s.y * 0.5 - 0.3:
			return true
	return false

func _edge_count() -> int:
	var n := 0
	for k in adj:
		n += (adj[k] as Array).size()
	return n / 2

# ---------------------------------------------------------------- 路网
## 节点有效：内城 5×5、外城环路及以外、以及两条主轴（含四座桥）
func _valid(i: int, j: int) -> bool:
	if absi(i) > IDX or absi(j) > IDX:
		return false
	if i == 0 or j == 0:
		return true                       # 东西 / 南北主轴 + 跨河大桥
	var m := maxi(absi(i), absi(j))
	return m <= 2 or m >= 4

func _build_graph() -> void:
	for j in range(-IDX, IDX + 1):
		for i in range(-IDX, IDX + 1):
			if not _valid(i, j):
				continue
			pts[Vector2i(i, j)] = Vector3(float(i) * PITCH, 0.0, float(j) * PITCH)
	for k in pts:
		var list: Array = []
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var nb: Vector2i = k + d
			if pts.has(nb):
				list.append(nb)
		adj[k] = list
	# 外城个别街角楼会压到最外圈路网节点：把被建筑覆盖的节点移出图，
	# A* 自动绕行，避免 AI 车从楼里穿过去
	var drop: Array = []
	for k in pts:
		if _inside_building(pts[k]):
			drop.append(k)
	for k in drop:
		pts.erase(k)
	for k in adj.keys():
		if not pts.has(k):
			adj.erase(k)
			continue
		var keep: Array = []
		for nb in adj[k]:
			if pts.has(nb):
				keep.append(nb)
		adj[k] = keep

func _nkey(v: Vector2i) -> int:
	return (v.x + 8) * 16 + (v.y + 8)

func _ekey(a: Vector2i, b: Vector2i) -> int:
	var ka := _nkey(a)
	var kb := _nkey(b)
	return mini(ka, kb) * 512 + maxi(ka, kb)

func _block_edge(a: Vector2i, b: Vector2i) -> void:
	blocked[_ekey(a, b)] = clock + BLOCK_TTL

func _edge_blocked(a: Vector2i, b: Vector2i) -> bool:
	var t: float = float(blocked.get(_ekey(a, b), -1.0))
	return t > clock

## 车道中心（相对道路中线）：城区窄路 1.5m，跨河主轴在桥头引道上线性加宽到 4.6m
## tan 是行驶方向，用来判断这条车道的走向——只有真正在 x≈0 / z≈0 主轴上的路才加宽
func _lane_for(p: Vector3, tan: Vector3) -> float:
	var a := 0.0
	if absf(tan.x) >= absf(tan.z):
		if absf(p.z) > 13.0:
			return LANE_NEAR
		a = absf(p.x)
	else:
		if absf(p.x) > 13.0:
			return LANE_NEAR
		a = absf(p.z)
	if a <= 150.0:
		return LANE_NEAR
	if a < 176.0:
		return lerpf(LANE_NEAR, LANE_BRIDGE, (a - 150.0) / 26.0)
	if a <= 290.0:
		return LANE_BRIDGE
	if a < 316.0:
		return lerpf(LANE_BRIDGE, LANE_NEAR, (a - 290.0) / 26.0)
	return LANE_NEAR

func _h(a: Vector2i, b: Vector2i) -> float:
	return absf(pts[a].x - pts[b].x) + absf(pts[a].z - pts[b].z)

func _edge_cost(a: Vector2i, b: Vector2i) -> float:
	return (pts[a] as Vector3).distance_to(pts[b]) * 1.0

## A*（网格小，直接线性挑最小 f 就够快）
func find_path(a: Vector2i, b: Vector2i) -> Array:
	if not pts.has(a) or not pts.has(b):
		return []
	var open: Array = [a]
	var came := {}
	var g := {a: 0.0}
	var f := {a: _h(a, b)}
	var closed := {}
	while not open.is_empty():
		var bi := 0
		var bf := float(f.get(open[0], 1e12))
		for k in range(1, open.size()):
			var v := float(f.get(open[k], 1e12))
			if v < bf:
				bf = v
				bi = k
		var cur: Vector2i = open[bi]
		if cur == b:
			var out: Array = [cur]
			while came.has(cur):
				cur = came[cur]
				out.push_front(cur)
			return out
		open.remove_at(bi)
		closed[cur] = true
		for nb in adj.get(cur, []):
			if closed.has(nb):
				continue
			if _edge_blocked(cur, nb):
				continue
			var ng: float = float(g[cur]) + _edge_cost(cur, nb)
			if ng < float(g.get(nb, 1e12)):
				came[nb] = cur
				g[nb] = ng
				f[nb] = ng + _h(nb, b)
				if not open.has(nb):
					open.append(nb)
	return []

## 路面高度：桥轴按桥的纵断面，其余 0.02（和内城/外城路基一致）
func _y(x: float, z: float) -> float:
	var ax := absf(x)
	var az := absf(z)
	if river != null and river.has_method("surface_y"):
		if az < 13.0 and ax > INNER_EDGE and ax < OUTER_EDGE + 6.0:
			return float(river.surface_y(ax))
		if ax < 13.0 and az > INNER_EDGE and az < OUTER_EDGE + 6.0:
			return float(river.surface_y(az))
	return 0.02

# ---------------------------------------------------------------- 路径生成
## 节点序列 → 平滑可行驶折线：先切圆角，再整体做车道偏移
## lane_mul = 0 时不做车道偏移（坦克走路中线：车道偏移会让它在路面上左右摆）
func build_path(from: Vector3, route: Array, lane_mul := 1.0) -> Array:
	if route.size() < 2:
		return []
	var raw: Array = [Vector3(from.x, 0.0, from.z)]
	for k in route:
		raw.append(Vector3(pts[k].x, 0.0, pts[k].z))

	# 1) 路口切角 + 二次贝塞尔，转弯是弧线不是折角
	var center: Array = [raw[0]]
	for i in range(1, raw.size() - 1):
		var p: Vector3 = raw[i]
		var a: Vector3 = raw[i - 1]
		var b: Vector3 = raw[i + 1]
		var din := (p - a)
		var dout := (b - p)
		if din.length() < 1.0 or dout.length() < 1.0:
			center.append(p)
			continue
		din = din.normalized()
		dout = dout.normalized()
		# 切角半径收紧到 4.6m：路口的人行道方块只有 10m 宽的沥青，切太大就压到人行道上了
		var cut := minf(4.6, 0.34 * minf(Vector2(p.x - a.x, p.z - a.z).length(),
			Vector2(b.x - p.x, b.z - p.z).length()))
		var s := p - din * cut
		var e := p + dout * cut
		center.append(s)
		for t in [0.34, 0.67]:
			var q: Vector3 = s.lerp(p, t).lerp(p.lerp(e, t), t)
			center.append(q)
		center.append(e)
	center.append(raw[raw.size() - 1])

	# 2) 去掉过密的点
	var dedup: Array = [center[0]]
	for i in range(1, center.size()):
		var q: Vector3 = center[i]
		var last: Vector3 = dedup[dedup.size() - 1]
		if Vector2(q.x - last.x, q.z - last.z).length() > 1.4:
			dedup.append(q)
	if dedup.size() < 2:
		return []

	# 3) 车道偏移（右侧通行），法线取前后段的平均，弯道不会豁口
	var out: Array = []
	for i in dedup.size():
		var p: Vector3 = dedup[i]
		var pa: Vector3 = dedup[maxi(i - 1, 0)]
		var pb: Vector3 = dedup[mini(i + 1, dedup.size() - 1)]
		var tan := Vector3(pb.x - pa.x, 0.0, pb.z - pa.z)
		if tan.length() < 0.001:
			tan = Vector3(0.0, 0.0, 1.0)
		tan = tan.normalized()
		var right := Vector3(-tan.z, 0.0, tan.x)    # 真·右侧（f × up）
		var q2: Vector3 = p + right * (_lane_for(p, tan) * lane_mul)
		q2.y = _y(q2.x, q2.z)
		# 切角 + 车道偏移压到建筑时：先退回道路中线，再沿法线找最近的安全点，
		# 避免 AI 车在路口直角处从楼角穿过去
		if _inside_building(q2):
			q2 = Vector3(p.x, _y(p.x, p.z), p.z)
			if _inside_building(q2):
				# 切角点本身压进楼角：直接退回最近的路口节点（一定在路面上）
				var safe := p
				var bd := 1.0e9
				for k in route:
					var n: Vector3 = pts[k]
					var d := Vector2(n.x - p.x, n.z - p.z).length()
					if d < bd:
						bd = d
						safe = n
				q2 = Vector3(safe.x, _y(safe.x, safe.z), safe.z)
		out.append(q2)
	return out

## 剧情 NPC 步行路线：路网 A* → 平滑折线 → 再向人行道侧偏移（side 米）
## 与 build_path 的区别：build_path 的偏移是给车走的车道，这里再往外挪到人行道边缘。
## 路网不可用时返回空数组，调用方必须自己兜底（不要让 NPC 静默卡住）。
func walk_path(from: Vector3, to: Vector3, side := 5.5) -> Array:
	var a := _nearest_node(from)
	var b := _nearest_node(to)
	var route := find_path(a, b)
	if route.is_empty():
		return []
	var line := build_path(from, route)
	if line.is_empty():
		return []
	var out: Array = []
	for i in line.size():
		var p: Vector3 = line[i]
		var pa: Vector3 = line[maxi(i - 1, 0)]
		var pb: Vector3 = line[mini(i + 1, line.size() - 1)]
		var tan := Vector3(pb.x - pa.x, 0.0, pb.z - pa.z)
		if tan.length() < 0.001:
			tan = Vector3(0.0, 0.0, 1.0)
		tan = tan.normalized()
		var right := Vector3(-tan.z, 0.0, tan.x)
		var q: Vector3 = p + right * side
		q.y = _y(q.x, q.z)
		out.append(q)
	out.append(Vector3(to.x, _y(to.x, to.z), to.z))
	return out

# ---------------------------------------------------------------- 车辆生成
func _spawn(count: int) -> void:
	var colors := [Color(0.72, 0.2, 0.16), Color(0.15, 0.4, 0.6),
		Color(0.82, 0.83, 0.84), Color(0.12, 0.13, 0.15),
		Color(0.55, 0.45, 0.2), Color(0.2, 0.5, 0.35)]
	var keys: Array = pts.keys()
	keys.sort_custom(func(a, b): return _nkey(a) < _nkey(b))
	var used := {}
	# 先把四座桥面各摆两台，过河车流立刻就有
	var bridge_seeds := [
		[Vector2i(0, -3), Vector2i(0, -4)], [Vector2i(0, 3), Vector2i(0, 4)],
		[Vector2i(-3, 0), Vector2i(-4, 0)], [Vector2i(3, 0), Vector2i(4, 0)],
	]
	var idx := 0
	for sd in bridge_seeds:
		var a0: Vector2i = sd[0]
		var b0: Vector2i = sd[1]
		# 一台往桥外、一台往桥内：方向相反车道也不同，绝不会在同一个点上叠着生
		for pair in [[a0, b0], [b0, a0]]:
			var a: Vector2i = pair[0]
			var b: Vector2i = pair[1]
			if pts.has(a) and pts.has(b):
				_make_traffic_car(a, b, colors[idx % colors.size()], idx)
				used[a] = true
				idx += 1
	while idx < count:
		var k: Vector2i = keys[rng.randi_range(0, keys.size() - 1)]
		if used.has(k):
			var guard := 0
			while used.has(k) and guard < 40:
				k = keys[rng.randi_range(0, keys.size() - 1)]
				guard += 1
			if used.has(k):
				break
		used[k] = true
		var nbs: Array = adj.get(k, [])
		if nbs.is_empty():
			continue
		_make_traffic_car(k, nbs[rng.randi_range(0, nbs.size() - 1)],
			colors[idx % colors.size()], idx)
		idx += 1

func _make_traffic_car(a: Vector2i, b: Vector2i, col: Color, serial: int) -> void:
	var kind := "sedan"
	if serial % 11 == 5:
		kind = "sports"
	elif serial % 7 == 3:
		kind = "jeep"
	var car: Node3D = main._make_car(col, kind)
	var dir: Vector3 = (pts[b] - pts[a])
	dir.y = 0.0
	dir = dir.normalized()
	var right := Vector3(-dir.z, 0.0, dir.x)
	var p: Vector3 = pts[a] + right * _lane_for(pts[a], dir)
	p.y = _y(p.x, p.z)
	car.position = p
	var yaw := atan2(dir.x, dir.z)
	car.rotation.y = yaw
	main.add_child(car)
	# AI 交通车关闭阴影：每台车是 8 个 surface 的合并网格，阴影 pass 会把
	# 绘制量翻倍——车数上来后帧时间直接崩（C02b 实测 72 辆时 40→14 FPS）。
	# 玩家自己开的车（Car.gd）仍有完整阴影。
	for mi in car.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var c := {
		"node": car, "path": [], "wp": 1, "cur": 0.0,
		"speed": 8.6 + float(serial % 5) * 0.7,
		"dst": Vector2i(999, 999), "yaw": yaw,
		"lane": 0.0, "lane_t": 0.0, "slow_t": 0.0, "stuck_t": 0.0,
		"red": false, "dead": false, "ring": 0.0,
	}
	cars.append(c)
	var vv = main._vehicle_of(car)
	if vv != null:
		vv.traffic = c
	main.register_parked_car(car, col, false, c, kind)
	_plan(c)
	c["cur"] = float(c["speed"]) * 0.5

# ---------------------------------------------------------------- 规划
func _nearest_node(pos: Vector3) -> Vector2i:
	var best := Vector2i(999, 999)
	var bd := 1e12
	for k in pts:
		var d: Vector3 = pts[k] - pos
		var v := d.x * d.x + d.z * d.z
		if v < bd:
			bd = v
			best = k
	return best

func _pick_dest(from: Vector2i) -> Vector2i:
	var keys: Array = pts.keys()
	var inner := maxi(absi(from.x), absi(from.y)) <= 2
	for attempt in 40:
		var k: Vector2i = keys[rng.randi_range(0, keys.size() - 1)]
		if k == from:
			continue
		var v: Vector3 = pts[k]
		var d := absf(v.x - pts[from].x) + absf(v.z - pts[from].z)
		if d < 240.0 or d > 1100.0:
			continue
		# 45% 的车故意挑"河对岸"的目标，保证内外城之间一直有车往来
		var k_inner := maxi(absi(k.x), absi(k.y)) <= 2
		if k_inner == inner and rng.randf() < 0.55:
			continue
		return k
	# 兜底：随便找一个够远的
	for k in keys:
		if k == from:
			continue
		if (pts[k] as Vector3).distance_to(pts[from]) > 240.0:
			return k
	return from

func _plan(c: Dictionary) -> void:
	var car: Node3D = c["node"]
	var start := _nearest_node(car.global_position)
	if start.x == 999:
		return
	var yaw := float(c.get("yaw", car.rotation.y))
	var head := Vector3(sin(yaw), 0.0, cos(yaw))
	var dst := start
	var route: Array = []
	# 先挑一条起手方向顺着车头的路线，避免刚生成就原地掉头
	for attempt in 4:
		dst = _pick_dest(start)
		route = find_path(start, dst)
		if route.size() < 2:
			continue
		var d0: Vector3 = (pts[route[1]] - pts[route[0]])
		if d0.dot(head) > -0.2 or attempt == 3:
			break
	if route.size() < 2:
		return
	c["dst"] = dst
	c["nodes"] = route
	var path := build_path(car.global_position, route)
	if path.size() < 2:
		return
	c["path"] = path
	c["wp"] = 1
	c["lane"] = 0.0
	c["lane_t"] = 0.0
	c["stuck_t"] = 0.0

## 前方堵死：把当前所在路段标成拥堵，重新规划一条绕路
func _reroute(c: Dictionary) -> void:
	var car: Node3D = c["node"]
	var pos := car.global_position
	var yaw := float(c.get("yaw", 0.0))
	var fwd := Vector3(sin(yaw), 0.0, cos(yaw))
	var ahead := Vector2i(999, 999)
	var back := Vector2i(999, 999)
	var ad := 1e12
	var bd := 1e12
	for k in pts:
		var d: Vector3 = pts[k] - pos
		var dist := sqrt(d.x * d.x + d.z * d.z)
		if dist > 260.0:
			continue
		if d.dot(fwd) > -2.0:
			if dist < ad:
				ad = dist
				ahead = k
		elif dist < bd:
			bd = dist
			back = k
	if ahead.x == 999:
		return
	if back.x != 999:
		_block_edge(back, ahead)
	var dst: Vector2i = c.get("dst", Vector2i(999, 999))
	# 前面这段堵死了：从身后那个路口重新规划（车会掉头走别的路），
	# 只有身后没有路口时才硬着头皮往前
	var start: Vector2i = back if back.x != 999 else ahead
	var route := find_path(start, dst)
	if route.size() < 2:
		# 目标这条路也断了：换个方向重新挑一个
		dst = _pick_dest(start)
		route = find_path(start, dst)
	if route.size() < 2:
		return
	var path := build_path(pos, route)
	if path.size() < 2:
		return
	c["dst"] = dst
	c["nodes"] = route
	c["path"] = path
	c["wp"] = 1
	c["lane"] = 0.0
	c["lane_t"] = 0.0
	c["slow_t"] = 0.0
	c["stuck_t"] = 0.0

# ---------------------------------------------------------------- 每帧
func update(delta: float) -> void:
	if not _ready_done:
		return
	clock += delta
	_build_cells()
	for c in cars:
		_step(c, delta)

func _build_cells() -> void:
	_cells.clear()
	_move_set.clear()
	for c in cars:
		var cn = c.get("node")
		if cn != null and is_instance_valid(cn) and not bool(c.get("dead", false)):
			_move_set[cn] = true
	for v in main.vehicles:
		# v.node 可能已被释放（ wreck/queue_free 后记录残留），直接取会报错
		var raw = v.node
		if raw == null or not is_instance_valid(raw):
			continue
		var n: Node3D = raw
		var p := n.global_position
		var k := Vector2i(int(floor(p.x / CELL)), int(floor(p.z / CELL)))
		if not _cells.has(k):
			_cells[k] = []
		(_cells[k] as Array).append(n)
	# 玩家本人（步行）也算障碍：车会减速/停下，而不是直接把人顶走
	var pl: Node3D = main.player_node
	if pl != null and is_instance_valid(pl):
		var pp := pl.global_position
		var pk := Vector2i(int(floor(pp.x / CELL)), int(floor(pp.z / CELL)))
		if not _cells.has(pk):
			_cells[pk] = []
		(_cells[pk] as Array).append(pl)
		_move_set[pl] = true

func _look_point(path: Array, wp: int, from: Vector3, dist: float) -> Vector3:
	var acc := 0.0
	var prev := from
	var i := wp
	while i < path.size():
		var p: Vector3 = path[i]
		var d := Vector2(p.x - prev.x, p.z - prev.z).length()
		if acc + d >= dist:
			var t := (dist - acc) / maxf(d, 0.001)
			return prev.lerp(p, t)
		acc += d
		prev = p
		i += 1
	return path[path.size() - 1]

## 前方 20m 内的转角总量（用来减速过弯）
func _turn_ahead(path: Array, wp: int, pos: Vector3, reach: float) -> float:
	var total := 0.0
	var prev_dir := Vector3.ZERO
	var acc := 0.0
	var prev := pos
	var i := wp
	while i < path.size() and acc < reach:
		var p: Vector3 = path[i]
		var d := Vector3(p.x - prev.x, 0.0, p.z - prev.z)
		var l := d.length()
		if l > 0.4:
			var dir := d / l
			if prev_dir != Vector3.ZERO:
				total += absf(wrapf(atan2(dir.x, dir.z) - atan2(prev_dir.x, prev_dir.z),
					-PI, PI))
			prev_dir = dir
			acc += l
		prev = p
		i += 1
	return total

## 前方锥形探测：返回安全车速（不横移，只收油/跟车）
func _scan(car: Node3D, fwd: Vector3, right: Vector3, half := 1.6) -> Dictionary:
	var best := 999.0
	var side := 0.0
	var cx := int(floor(car.global_position.x / CELL))
	var cz := int(floor(car.global_position.z / CELL))
	for ox in range(-1, 2):
		for oz in range(-1, 2):
			var arr: Array = _cells.get(Vector2i(cx + ox, cz + oz), [])
			for n in arr:
				if n == car or not is_instance_valid(n):
					continue
				var rel: Vector3 = (n as Node3D).global_position - car.global_position
				rel.y = 0.0
				var along := rel.dot(fwd)
				if along < 0.8 or along > 26.0:
					continue
				var lat := rel.dot(right)
				# 停着不动的车（路缘停车、残骸）按更窄的横向范围判定，
				# 否则车流稍微偏一点就会被路边停车"吸住"，永远起步不了
				var h := half if _move_set.has(n) else half * 0.7
				if absf(lat) > h:
					continue
				if along < best:
					best = along
					side = lat
	var sp := 999.0
	if best < 26.0:
		sp = clampf((best - 6.0) * 0.9, 0.0, 60.0)
	return {"speed": sp, "gap": best, "side": side}

## 当前朝向下一个要经过的路口中心（没有就返回 ZERO）
func _next_junction(c: Dictionary, pos: Vector3, fwd: Vector3) -> Vector3:
	var nodes: Array = c.get("nodes", [])
	for k in nodes:
		if not pts.has(k):
			continue
		var p: Vector3 = pts[k]
		if (p - pos).dot(fwd) > 1.5:
			return p
	return Vector3.ZERO

## 路口里已经有横向车在过路口 → 让行（只让"已经在路口里"的，避免互相死等）
func _junction_busy(car: Node3D, jn: Vector3, fwd: Vector3) -> bool:
	var cx := int(floor(jn.x / CELL))
	var cz := int(floor(jn.z / CELL))
	for ox in range(-1, 2):
		for oz in range(-1, 2):
			var arr: Array = _cells.get(Vector2i(cx + ox, cz + oz), [])
			for n in arr:
				if n == car or not is_instance_valid(n):
					continue
				var rel: Vector3 = (n as Node3D).global_position - jn
				rel.y = 0.0
				if rel.length() > 9.5:
					continue
				var oy := (n as Node3D).rotation.y
				if absf(Vector3(sin(oy), 0.0, cos(oy)).dot(fwd)) < 0.72:
					return true
	return false

func _red_light(pos: Vector3, fwd: Vector3) -> bool:
	for l in lights:
		if l.has_method("must_stop") and bool(l.must_stop(pos, fwd)):
			return true
	return false

func _step(c: Dictionary, delta: float) -> void:
	var raw = c.get("node")
	if raw == null or not is_instance_valid(raw):
		return
	if bool(c.get("dead", false)):
		return
	var car: Node3D = raw
	var path: Array = c.get("path", [])
	if path.size() < 2:
		c["stuck_t"] = float(c.get("stuck_t", 0.0)) + delta
		if float(c["stuck_t"]) > 1.0:
			c["stuck_t"] = 0.0
			_plan(c)
		return

	var pos := car.global_position
	var yaw := float(c.get("yaw", car.rotation.y))
	var wp := int(c.get("wp", 1))

	# 路点推进：只跳过"已经开过去"的点 —— 光看 to.dot(fwd) < -1.5 不够。
	# 车头朝东、路径第一段先往西时（刚生成还没掉头），前 8 个点全被判成"在身后"，
	# 车会直接瞄上 70m 外的第 9 号点，斜着穿过整个街区（"车辆乱走 / 开到人行道和水边"）。
	# 判据补一条：这一段路的方向必须和车头大致同向（dot > 0.35）才算"已经开过"。
	while wp < path.size() - 1:
		var p: Vector3 = path[wp]
		var a: Vector3 = path[wp - 1]
		var to := Vector2(p.x - pos.x, p.z - pos.z)
		var f2 := Vector2(sin(yaw), cos(yaw))
		var seg := Vector2(p.x - a.x, p.z - a.z)
		var same_way := seg.length() < 0.01 or seg.normalized().dot(f2) > 0.35
		if to.length() < 4.5 or (to.dot(f2) < -1.5 and same_way):
			wp += 1
		else:
			break
	if wp >= path.size() - 1:
		# 到终点了，挑下一个目的地
		_plan(c)
		return
	c["wp"] = wp

	var fwd := Vector3(sin(yaw), 0.0, cos(yaw))
	var right := Vector3(-fwd.z, 0.0, fwd.x)     # 车辆右侧
	var cur := float(c.get("cur", 0.0))

	# ---------------- 转向：目标点 + 车道偏移，限速打方向
	var look := _look_point(path, wp, pos, 7.0 + cur * 0.55)
	var lane := float(c.get("lane", 0.0))
	# ---------------- 警笛避让：让行车靠右并减速（平移量平滑进出）
	var pull := float(c.get("pull", 0.0))
	if siren_active and car != siren_src:
		var ds := Vector2(pos.x - siren_pos.x, pos.z - siren_pos.z).length()
		if ds < SIREN_RADIUS:
			pull = maxf(pull, clampf((SIREN_RADIUS - ds) / SIREN_RADIUS, 0.0, 1.0) * SIREN_PULL)
	else:
		pull = move_toward(pull, 0.0, delta * 1.6)
	c["pull"] = pull
	look += right * (lane + pull)
	var to_look := Vector3(look.x - pos.x, 0.0, look.z - pos.z)
	if to_look.length() < 0.05:
		to_look = fwd
	to_look = to_look.normalized()
	var want_yaw := atan2(to_look.x, to_look.z)
	var err := wrapf(want_yaw - yaw, -PI, PI)
	var max_turn := clampf(2.2 - cur * 0.035, 0.9, 2.2)
	yaw = wrapf(yaw + clampf(err * 2.8, -max_turn, max_turn) * delta, -PI, PI)

	# ---------------- 目标速度
	var want := float(c.get("speed", 9.0))
	var turn := _turn_ahead(path, wp, pos, 20.0)
	want *= lerpf(1.0, 0.40, clampf(turn / 1.5, 0.0, 1.0))
	if _y(pos.x, pos.z) > 1.0:
		want *= 0.82                        # 上桥爬坡慢一点
	var red := _red_light(pos, fwd)
	c["red"] = red
	if red:
		want = 0.0
	if not red:
		var jn := _next_junction(c, pos, fwd)
		if jn != Vector3.ZERO and Vector2(pos.x - jn.x, pos.z - jn.z).length() < 17.0 \
				and float(c.get("slow_t", 0.0)) < 3.0 and float(c.get("cur", 0.0)) < 9.0:
			if _junction_busy(car, jn, fwd):
				want = 0.0
	var lane_now := _lane_for(pos, fwd)
	var hit := _scan(car, fwd, right, 2.8 if lane_now > 3.0 else 1.6)
	if not red:
		want = minf(want, float(hit["speed"]))

	# 已经停住但前方还有余量：允许 2.4m/s 蠕行，一边打方向一边绕出去
	if not red and float(c.get("slow_t", 0.0)) > 1.2 and float(hit["gap"]) > 4.2 \
			and float(hit["gap"]) < 26.0:
		want = maxf(want, 2.4)
	var rate := 9.5 if want < cur else 4.0
	# 让行中的车再压一档速度（警笛经过时先减速再靠边）
	if pull > 0.05:
		want = minf(want, lerpf(9.0, 2.6, clampf(pull / SIREN_PULL, 0.0, 1.0)))
	cur = move_toward(cur, want, rate * delta)
	c["cur"] = cur

	# ---------------- 位移：只有"前进"，没有任何横向平移
	var nx := pos.x + fwd.x * cur * delta
	var nz := pos.z + fwd.z * cur * delta
	var ny := _y(nx, nz)
	# 被撞后的滑行：knock 是【速度】（由冲量算出的初速），按轮胎摩擦衰减；
	# knock_off 是积分出来的位移偏移。这才是 d = v²/(2a) 的真实物理。
	var knock: Vector3 = c.get("knock", Vector3.ZERO)
	var knock_off: Vector3 = c.get("knock_off", Vector3.ZERO)
	if knock.length_squared() > 0.0004:
		knock_off += knock * delta
		knock = knock.move_toward(Vector3.ZERO, KNOCK_DECEL * delta)
	else:
		knock = Vector3.ZERO
		# 滑停后 AI 缓慢回归车道（交通行为，不是物理）
		knock_off = knock_off.move_toward(Vector3.ZERO, 0.8 * delta)
	c["knock"] = knock
	c["knock_off"] = knock_off
	car.global_position = Vector3(nx + knock_off.x, ny, nz + knock_off.z)
	car.rotation.y = yaw
	c["yaw"] = yaw
	# 上下桥时车身跟着坡度俯仰
	var ay := _y(nx + fwd.x * 7.0, nz + fwd.z * 7.0)
	car.rotation.x = clampf(-atan2(ay - ny, 7.0), -0.45, 0.45)

	# ---------------- 堵车处理：先跟车 → 再变道 → 最后绕路
	if cur < 0.9 and not red:
		c["slow_t"] = float(c.get("slow_t", 0.0)) + delta
	else:
		c["slow_t"] = maxf(0.0, float(c.get("slow_t", 0.0)) - delta * 2.0)
	var slow_t := float(c.get("slow_t", 0.0))
	if slow_t > 1.2 and slow_t < 3.6 and float(hit["gap"]) < 26.0:
		# 前方停着东西：打灯往空的一侧让（桥面往内侧让，窄路只能往路缘侧让）
		if absf(float(c.get("lane", 0.0))) < 0.2:
			c["lane_t"] = -1.8 if lane_now > 3.0 else 1.9
	elif slow_t < 0.4 and absf(float(c.get("lane_t", 0.0))) > 0.05:
		c["lane_t"] = 0.0
	if slow_t > 3.6:
		c["lane_t"] = 0.0
		_reroute(c)
		return

	var lt := float(c.get("lane_t", 0.0))
	lane = move_toward(float(c.get("lane", 0.0)), lt, 1.7 * delta)
	lane = clampf(lane, -1.9, 1.2)
	c["lane"] = lane
