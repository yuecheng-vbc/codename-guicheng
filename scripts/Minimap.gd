extends Control
## 左上角实时小地图 + 点击放大的全城地图
## ---------------------------------------------------------------------------
## 不额外渲染一套 3D 世界：直接用内城屋顶数据（Main.roof_info）和外城
## MultiMesh 建筑轮廓（OuterCity.map_buildings）在 2D 画布上画俯视图。
## 小地图跟随玩家；点击或按 M 打开全城地图；滚轮缩放；左键拖动平移。

const SMALL_SIZE := Vector2(236.0, 244.0)
const SMALL_POS := Vector2(18.0, 58.0)
const WORLD_LIMIT := 1020.0

const RIVER_IN := 176.0
const RIVER_OUT := 282.0
const OUTER_ASPHALT := 312.0
const OUTER_EDGE := 568.0

const C_LAND := Color(0.105, 0.135, 0.110)
const C_CITY := Color(0.175, 0.195, 0.215)
const C_BLOCK := Color(0.255, 0.280, 0.310)
const C_ROAD := Color(0.075, 0.085, 0.100)
const C_WATER := Color(0.090, 0.260, 0.335)
const C_GREEN := Color(0.175, 0.285, 0.170)
const C_PARK := Color(0.215, 0.365, 0.205)
const C_LOT := Color(0.205, 0.215, 0.235)
const C_BRIDGE := Color(0.330, 0.355, 0.390)
const C_BLD_LOW := Color(0.420, 0.455, 0.500)
const C_BLD_MID := Color(0.350, 0.390, 0.440)
const C_BLD_HIGH := Color(0.285, 0.325, 0.380)
const C_BLD_TOWER := Color(0.230, 0.270, 0.325)
const C_BG := Color(0.045, 0.060, 0.078, 0.94)
const C_BORDER := Color(0.46, 0.52, 0.60, 0.95)
const C_TEXT := Color(0.92, 0.95, 0.98)
const C_DIM := Color(0.62, 0.67, 0.72)
const C_ACCENT := Color(1.0, 0.82, 0.35)
const C_PLAYER := Color(1.0, 0.82, 0.24)
const C_GUN := Color(1.0, 0.34, 0.26)
const C_BANK := Color(1.0, 0.78, 0.24)
const C_POLICE := Color(0.36, 0.62, 1.0)
const C_HOSPITAL := Color(1.0, 0.30, 0.30)

var main_node: Node
var player_node: Node
var clip: Control

var buildings: Array = []
var story_markers: Array = []   # 剧情任务标记：{x, z, label}（StoryBootstrap 提供）
var island_mode := false        # 海岛场景：只画海水/沙岛/别墅，不画城市
var zones: Array = []
var landmarks: Array = []
var inner_blocks: Array = []
var outer_blocks: Array = []

var large := false
var zoom := 1.0
var small_zoom := 1.0
var center := Vector2.ZERO
var map_center := Vector2.ZERO
var map_scale := 0.55

var panel := Rect2()
var content := Rect2()
var close_rect := Rect2()
var font: Font

var _drag := false
var _drag_last := Vector2.ZERO
var _prev_mouse := Input.MOUSE_MODE_CAPTURED
var _redraw_t := 0.0
var _data_t := 0.0
var _draw_size := Vector2.ZERO

func setup(m: Node, p: Node) -> void:
	main_node = m
	player_node = p
	if main_node != null:
		if main_node.has_method("map_buildings"):
			buildings = main_node.map_buildings()
		if main_node.has_method("map_zones"):
			zones = main_node.map_zones()
		if main_node.has_method("map_landmarks"):
			landmarks = main_node.map_landmarks()
		if main_node.has_method("outer_block_centers"):
			outer_blocks = main_node.outer_block_centers()
		if main_node.has_method("block_at"):
			for i in 4:
				for j in 4:
					inner_blocks.append(Vector2(main_node.block_at(j), main_node.block_at(i)))

	font = SystemFont.new()
	font.font_names = PackedStringArray([
		"Microsoft YaHei", "PingFang SC", "Noto Sans CJK SC", "SimHei", "Arial",
	])

	clip = load("res://scripts/MinimapClip.gd").new()
	clip.name = "MapClip"
	clip.set("host", self)
	clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip.clip_contents = true
	add_child(clip)

	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	position = SMALL_POS
	size = SMALL_SIZE
	_layout()

func _process(delta: float) -> void:
	_layout()
	_redraw_t += delta
	if _redraw_t >= 0.045:
		_redraw_t = 0.0
		queue_redraw()
		if clip != null:
			clip.queue_redraw()
	# 警察局是在玩家之后生成的，地标晚半秒刷新一次即可补上
	_data_t += delta
	if _data_t >= 0.5:
		_data_t = 0.0
		if main_node != null and main_node.has_method("map_landmarks"):
			landmarks = main_node.map_landmarks()
	if large and player_node != null and is_instance_valid(player_node):
		if float(player_node.get("hp")) <= 0.0:
			close_large()

## 根据当前模式计算面板/地图内容矩形，子裁剪层必须在这里就位
func _layout() -> void:
	var vp := get_viewport_rect().size
	if vp.x < 20.0 or vp.y < 20.0:
		return
	if large:
		if size != vp or position != Vector2.ZERO:
			size = vp
			position = Vector2.ZERO
		var w := minf(vp.x * 0.84, 900.0)
		var side := minf(w, vp.y * 0.88)
		side = clampf(side, 320.0, 900.0)   # 窗口极小时也别让内容矩形变成负尺寸
		panel = Rect2((vp - Vector2(side, side)) * 0.5, Vector2(side, side))
		var head := 58.0
		var foot := 24.0
		content = Rect2(panel.position + Vector2(12.0, head),
			Vector2(panel.size.x - 24.0, panel.size.y - head - foot))
		var fit := minf(content.size.x / (WORLD_LIMIT * 2.0),
			content.size.y / (WORLD_LIMIT * 2.0)) * 0.96
		if island_mode:
			map_scale = minf(content.size.x, content.size.y) / 320.0
			map_center = Vector2(0.0, 1000.0)
		else:
			map_scale = fit * zoom
			map_center = center
	else:
		if size != SMALL_SIZE or position != SMALL_POS:
			size = SMALL_SIZE
			position = SMALL_POS
		panel = Rect2(Vector2.ZERO, SMALL_SIZE)
		var head2 := 30.0
		var foot2 := 16.0
		content = Rect2(Vector2(6.0, head2),
			Vector2(SMALL_SIZE.x - 12.0, SMALL_SIZE.y - head2 - foot2))
		if island_mode:
			map_scale = minf(content.size.x, content.size.y) / 320.0
			map_center = Vector2(0.0, 1000.0)
		else:
			map_scale = 0.55 * small_zoom
			var pose := _pose()
			map_center = pose.get("pos2", Vector2.ZERO)
	if clip != null:
		clip.position = content.position
		clip.size = content.size

# ---------------------------------------------------------------- 打开 / 关闭
func open_large() -> void:
	if large:
		return
	large = true
	zoom = 1.0
	center = Vector2.ZERO
	_drag = false
	_prev_mouse = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if player_node != null and is_instance_valid(player_node):
		player_node.set("map_open", true)
		player_node.set("velocity", Vector3.ZERO)
		player_node.set("aiming", false)
	mouse_default_cursor_shape = Control.CURSOR_ARROW
	_layout()
	queue_redraw()
	if clip != null:
		clip.queue_redraw()

func close_large() -> void:
	if not large:
		return
	large = false
	_drag = false
	if player_node != null and is_instance_valid(player_node):
		player_node.set("map_open", false)
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_layout()
	var locked := false
	if player_node != null and is_instance_valid(player_node):
		locked = bool(player_node.get("ui_lock"))
	if _prev_mouse == Input.MOUSE_MODE_CAPTURED and not locked:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	else:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	queue_redraw()
	if clip != null:
		clip.queue_redraw()

func toggle_large() -> void:
	if large:
		close_large()
	else:
		open_large()

## 给 Player / Car 的 _input 用：判断这个屏幕点是不是落在小地图上
func is_map_point(pos: Vector2) -> bool:
	return not large and get_global_rect().has_point(pos)

func is_large() -> bool:
	return large

# ---------------------------------------------------------------- 输入
func _unhandled_key_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	if k.keycode == KEY_M:
		if player_node != null and is_instance_valid(player_node):
			if bool(player_node.get("ui_lock")):
				return
		toggle_large()
		get_viewport().set_input_as_handled()
	elif k.keycode == KEY_ESCAPE and large:
		close_large()
		get_viewport().set_input_as_handled()

func _gui_input(event: InputEvent) -> void:
	# 商店 / 死亡界面打开时，小地图不接受点击；放大的地图仍允许关闭
	if not large and player_node != null and is_instance_valid(player_node):
		if bool(player_node.get("ui_lock")):
			return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			if large:
				if panel.has_point(mb.position):
					_zoom_at(mb.position, 1.18)
			else:
				small_zoom = clampf(small_zoom * 1.18, 0.55, 2.8)
			accept_event()
			return
		if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			if large:
				if panel.has_point(mb.position):
					_zoom_at(mb.position, 1.0 / 1.18)
			else:
				small_zoom = clampf(small_zoom / 1.18, 0.55, 2.8)
			accept_event()
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if not mb.pressed:
				_drag = false
				return
			if large:
				if close_rect.has_point(mb.position) or not panel.has_point(mb.position):
					close_large()
				elif content.has_point(mb.position):
					_drag = true
					_drag_last = mb.position
			else:
				open_large()
			accept_event()
			return
		if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed and large:
			close_large()
			accept_event()
			return
	elif event is InputEventMouseMotion and large and _drag:
		var mm := event as InputEventMouseMotion
		center -= mm.relative / maxf(0.001, map_scale)
		var lim := 900.0
		center.x = clampf(center.x, -lim, lim)
		center.y = clampf(center.y, -lim, lim)
		accept_event()

func _zoom_at(pos: Vector2, factor: float) -> void:
	var fit := minf(content.size.x / (WORLD_LIMIT * 2.0),
		content.size.y / (WORLD_LIMIT * 2.0)) * 0.96
	var old_scale := fit * zoom
	if old_scale <= 0.0001:
		return
	var pivot := content.get_center()
	var before := (pos - pivot) / old_scale + center
	zoom = clampf(zoom * factor, 0.45, 4.5)
	var new_scale := fit * zoom
	center = before - (pos - pivot) / new_scale
	var lim := 900.0
	center.x = clampf(center.x, -lim, lim)
	center.y = clampf(center.y, -lim, lim)

# ---------------------------------------------------------------- 面板
func _draw() -> void:
	if font == null:
		return
	if large:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.0, 0.0, 0.0, 0.55))
	draw_rect(panel, C_BG)
	draw_rect(panel, C_BORDER, false, 1.0)

	var head := _head_h()
	var foot := _foot_h()
	draw_line(Vector2(panel.position.x, panel.position.y + head),
		Vector2(panel.end.x, panel.position.y + head), C_BORDER, 1.0)
	draw_line(Vector2(panel.position.x, panel.end.y - foot),
		Vector2(panel.end.x, panel.end.y - foot), C_BORDER, 1.0)

	var pose := _pose()
	var pos2: Vector2 = pose.get("pos2", Vector2.ZERO)
	var mdist := maxf(absf(pos2.x), absf(pos2.y))
	var district := "内城"
	if mdist > RIVER_OUT:
		district = "外城"
	elif mdist > 168.0:
		district = "护城河"

	if large:
		draw_string(font, panel.position + Vector2(16.0, 38.0), "城市地图 · 全城",
			HORIZONTAL_ALIGNMENT_LEFT, -1.0, 22, C_TEXT)
		draw_string(font, panel.position + Vector2(16.0, 52.0), "护城河内城 · 外城三圈 · 四座跨河大桥",
			HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, C_DIM)
		close_rect = Rect2(panel.end.x - 46.0, panel.position.y + 13.0, 32.0, 32.0)
		draw_rect(close_rect, Color(0.28, 0.10, 0.10, 0.95))
		draw_rect(close_rect, Color(0.72, 0.30, 0.28, 0.9), false, 1.0)
		draw_string(font, close_rect.position + Vector2(10.0, 23.0), "×",
			HORIZONTAL_ALIGNMENT_LEFT, -1.0, 22, Color(1.0, 0.82, 0.78))
		draw_string(font, Vector2(panel.position.x + 16.0, panel.end.y - 8.0),
			"滚轮缩放 · 左键拖动平移 · M / Esc 关闭", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, C_DIM)
		_draw_scale_bar()
	else:
		draw_string(font, panel.position + Vector2(9.0, 20.0), "城市地图 · %s" % district,
			HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13, C_TEXT)
		draw_string(font, panel.position + Vector2(panel.size.x - 52.0, 20.0), "M 全图",
			HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10, C_ACCENT)
		draw_string(font, Vector2(panel.position.x + 9.0, panel.end.y - 5.0),
			"点击放大 · 滚轮缩放", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 9, C_DIM)

func _draw_scale_bar() -> void:
	var meters := 200.0
	var px := meters * map_scale
	if px < 34.0 or px > 220.0:
		return
	var y := panel.end.y - 12.0
	var x2 := panel.end.x - 18.0
	var x1 := x2 - px
	draw_line(Vector2(x1, y), Vector2(x2, y), C_TEXT, 2.0)
	draw_line(Vector2(x1, y - 4.0), Vector2(x1, y + 4.0), C_TEXT, 1.5)
	draw_line(Vector2(x2, y - 4.0), Vector2(x2, y + 4.0), C_TEXT, 1.5)
	draw_string(font, Vector2(x1, y - 7.0), "200m",
		HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10, C_DIM)

## 剧情任务标记（StoryBootstrap 在任务/目标变化时调用）
## 切到岛屿地图（M12 登岛 / M13 终局）；回到城市时关闭
func set_island_mode(on: bool) -> void:
	if island_mode == on:
		return
	island_mode = on
	queue_redraw()
	if clip != null:
		clip.queue_redraw()

func set_story_markers(arr: Array) -> void:
	if story_markers == arr:
		return
	story_markers = arr
	queue_redraw()
	if clip != null:
		clip.queue_redraw()

func _head_h() -> float:
	return 30.0 if not large else 58.0

func _foot_h() -> float:
	return 16.0 if not large else 24.0

# ---------------------------------------------------------------- 地图绘制（由裁剪层调用）
func draw_map(target: Control) -> void:
	if font == null:
		return
	_draw_size = target.size
	if map_scale <= 0.0001:
		return
	if island_mode:
		_draw_island(target)
		return
	var rect := Rect2(Vector2.ZERO, _draw_size)
	target.draw_rect(rect, C_LAND)

	# 外城铺装环 / 滨河绿带 / 护城河 / 内城
	_fill(target, OUTER_ASPHALT, -OUTER_EDGE, OUTER_EDGE, -OUTER_ASPHALT, C_CITY)
	_fill(target, OUTER_ASPHALT, OUTER_ASPHALT, OUTER_EDGE, OUTER_EDGE, C_CITY)
	_fill(target, OUTER_ASPHALT, -OUTER_ASPHALT, OUTER_EDGE, OUTER_ASPHALT, C_CITY)
	_fill(target, -OUTER_EDGE, -OUTER_ASPHALT, -OUTER_ASPHALT, OUTER_ASPHALT, C_CITY)

	_fill(target, -312.0, -312.0, 312.0, -RIVER_OUT, C_GREEN)
	_fill(target, -312.0, RIVER_OUT, 312.0, 312.0, C_GREEN)
	_fill(target, RIVER_OUT, -RIVER_OUT, 312.0, RIVER_OUT, C_GREEN)
	_fill(target, -312.0, -RIVER_OUT, -RIVER_OUT, RIVER_OUT, C_GREEN)

	_fill(target, -RIVER_OUT, -RIVER_OUT, RIVER_OUT, -RIVER_IN, C_WATER)
	_fill(target, -RIVER_OUT, RIVER_IN, RIVER_OUT, RIVER_OUT, C_WATER)
	_fill(target, RIVER_IN, -RIVER_IN, RIVER_OUT, RIVER_IN, C_WATER)
	_fill(target, -RIVER_OUT, -RIVER_IN, -RIVER_IN, RIVER_IN, C_WATER)

	_fill(target, -168.0, -168.0, 168.0, 168.0, C_CITY)

	# 街区
	for b in inner_blocks:
		_fill(target, b.x - 32.0, b.y - 32.0, b.x + 32.0, b.y + 32.0, C_BLOCK)
	for b in outer_blocks:
		_fill(target, b.x - 32.0, b.y - 32.0, b.x + 32.0, b.y + 32.0, C_BLOCK)

	# 公园 / 停车场
	for z in zones:
		var kind := str(z.get("kind", ""))
		var col := C_PARK if kind == "park" else C_LOT
		var w: float = float(z.get("w", 64.0))
		var d: float = float(z.get("d", 64.0))
		var x: float = float(z.get("x", 0.0))
		var zz: float = float(z.get("z", 0.0))
		_fill(target, x - w * 0.5, zz - d * 0.5, x + w * 0.5, zz + d * 0.5, col)

	# 城北国际机场（连接大道 / 围场 / 跑道 / 滑行道 / 停机坪 / 航站楼）
	_road(target, 0.0, -OUTER_EDGE, 0.0, -700.0)
	_fill(target, -690.0, -920.0, 690.0, -700.0, Color(0.20, 0.23, 0.20))
	_fill(target, -850.0, -896.0, 850.0, -836.0, Color(0.10, 0.105, 0.115))
	_fill(target, -810.0, -816.0, 810.0, -796.0, Color(0.13, 0.135, 0.145))
	_fill(target, -450.0, -802.0, 450.0, -742.0, Color(0.13, 0.135, 0.145))
	_fill(target, -100.0, -742.0, 100.0, -716.0, C_BLOCK)

	# 内城路网
	for v in [-160.0, -80.0, 0.0, 80.0, 160.0]:
		_road(target, v, -168.0, v, 168.0)
		_road(target, -168.0, v, 168.0, v)
	# 外城环路（320 / 400 / 480 / 560）
	for v in [-560.0, -480.0, -400.0, -320.0, 320.0, 400.0, 480.0, 560.0]:
		_road(target, v, -OUTER_EDGE, v, OUTER_EDGE)
		_road(target, -OUTER_EDGE, v, OUTER_EDGE, v)
	# 桥头主轴（x=0 / z=0）贯通全城
	_road(target, 0.0, -OUTER_EDGE, 0.0, OUTER_EDGE)
	_road(target, -OUTER_EDGE, 0.0, OUTER_EDGE, 0.0)
	# 次级街道 160 / 240（只在护城河外的外城区带）
	for v in [-240.0, -160.0, 160.0, 240.0]:
		_road(target, v, -OUTER_EDGE, v, -OUTER_ASPHALT)
		_road(target, v, OUTER_ASPHALT, v, OUTER_EDGE)
		_road(target, -OUTER_EDGE, v, -OUTER_ASPHALT, v)
		_road(target, OUTER_ASPHALT, v, OUTER_EDGE, v)

	# 四座桥
	_fill(target, 176.0, -12.0, 282.0, 12.0, C_BRIDGE)
	_fill(target, -282.0, -12.0, -176.0, 12.0, C_BRIDGE)
	_fill(target, -12.0, 176.0, 12.0, 282.0, C_BRIDGE)
	_fill(target, -12.0, -282.0, 12.0, -176.0, C_BRIDGE)

	# 建筑
	var half := Vector2(_draw_size.x, _draw_size.y) * 0.5 / map_scale
	var view_rect := Rect2(map_center - half, half * 2.0)
	for b in buildings:
		var w: float = float(b.get("w", 10.0))
		var d: float = float(b.get("d", 10.0))
		var x: float = float(b.get("x", 0.0))
		var z: float = float(b.get("z", 0.0))
		var h: float = float(b.get("h", 10.0))
		var wr := Rect2(x - w * 0.5, z - d * 0.5, w, d)
		if not view_rect.intersects(wr):
			continue
		var col := C_BLD_LOW
		if h >= 70.0:
			col = C_BLD_TOWER
		elif h >= 36.0:
			col = C_BLD_HIGH
		elif h >= 16.0:
			col = C_BLD_MID
		var sr := _wr(x - w * 0.5, z - d * 0.5, x + w * 0.5, z + d * 0.5)
		if sr.size.x < 0.6 or sr.size.y < 0.6:
			continue
		target.draw_rect(sr, col)
		if h >= 36.0 and sr.size.x > 4.0 and sr.size.y > 4.0:
			target.draw_rect(sr, Color(0.0, 0.0, 0.0, 0.26), false, 1.0)

	# 公园池塘
	target.draw_circle(_w2s(-26.0, -26.0), maxf(2.0, 10.3 * map_scale), C_WATER)

	# 地标：重要建筑名常驻显示；跑到视野外就贴边给方向
	var pose := _pose()
	var ppos: Vector2 = pose.get("pos2", Vector2.ZERO)
	var fs := 11 if large else 10
	for lm in landmarks:
		var kind := str(lm.get("kind", ""))
		var col := C_GUN
		if kind == "bank":
			col = C_BANK
		elif kind == "police":
			col = C_POLICE
		elif kind == "hospital":
			col = C_HOSPITAL
		elif kind == "park":
			col = Color(0.58, 0.94, 0.54)
		var label := str(lm.get("label", ""))
		var lp := _w2s(float(lm.get("x", 0.0)), float(lm.get("z", 0.0)))
		# 公园/绿地：先铺一块半透明区域，让"滨河绿地"在地图上有范围感
		if kind == "park":
			var rw := float(lm.get("w", 0.0)) * map_scale
			var rd := float(lm.get("d", 0.0)) * map_scale
			if rw > 2.0 and rd > 2.0:
				var gr := Rect2(lp - Vector2(rw, rd) * 0.5, Vector2(rw, rd))
				target.draw_rect(gr, Color(0.24, 0.52, 0.24, 0.20))
				target.draw_rect(gr, Color(0.50, 0.86, 0.46, 0.55), false, 1.2)
		var inside := rect.grow(-3.0).has_point(lp)
		if not inside:
			# 贴边指示：从地图中心往地标方向取一个边缘点
			var c := rect.get_center()
			var d := lp - c
			if d.length() < 0.01:
				continue
			var sx := (rect.size.x * 0.5 - 10.0) / maxf(0.001, absf(d.x))
			var sy := (rect.size.y * 0.5 - 10.0) / maxf(0.001, absf(d.y))
			var ep := c + d * minf(sx, sy)
			var dirv := d.normalized()
			var perp := Vector2(-dirv.y, dirv.x)
			var tri := PackedVector2Array([ep + dirv * 6.0, ep - dirv * 3.0 + perp * 4.5,
				ep - dirv * 3.0 - perp * 4.5])
			target.draw_colored_polygon(tri, col)
			var dist := Vector2(float(lm.get("x", 0.0)) - ppos.x,
				float(lm.get("z", 0.0)) - ppos.y).length()
			_name(target, "%s %dm" % [label, int(dist)],
				ep - dirv * 8.0 + Vector2(-6.0, 3.0), fs - 1, col)
			continue
		target.draw_circle(lp, 4.2, Color(0.03, 0.04, 0.05, 0.85))
		target.draw_circle(lp, 3.1, col)
		var tw := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var tp := lp + Vector2(7.0, -5.0)
		if tp.x + tw > rect.end.x - 3.0:
			tp.x = lp.x - 7.0 - tw
		_name(target, label, tp, fs, col)

	# 剧情任务标记（橙色菱形 + 名字；带 area 的画成绿地范围）
	for mk in story_markers:
		var lp := _w2s(float(mk.get("x", 0.0)), float(mk.get("z", 0.0)))
		var area := float(mk.get("area", 0.0))
		if area > 0.0:
			# 区域型目标（滨河绿地突围区）：只画范围 + 中心小旗标。
			# 名字交给常驻地标"滨河绿地"，避免两段文字叠在一起。
			var ar := area * map_scale
			target.draw_circle(lp, ar, Color(0.22, 0.50, 0.22, 0.22))
			target.draw_arc(lp, ar, 0.0, TAU, 48, Color(0.55, 0.92, 0.50, 0.80), 1.6)
			var fh: float = maxf(5.0, ar * 0.55)
			target.draw_line(lp + Vector2(0.0, fh), lp + Vector2(0.0, -fh * 0.25),
				Color(0.10, 0.08, 0.02, 0.9), 1.6)
			var flag := PackedVector2Array([
				lp + Vector2(0.0, -fh * 0.25),
				lp + Vector2(fh * 0.85, -fh * 0.02),
				lp + Vector2(0.0, fh * 0.30),
			])
			target.draw_colored_polygon(flag, Color(1.0, 0.86, 0.35))
			continue
		var inside := rect.grow(-8.0).has_point(lp)
		if not inside:
			var c := rect.get_center()
			var d := lp - c
			if d.length() < 0.01:
				continue
			var sx := (rect.size.x * 0.5 - 12.0) / maxf(0.001, absf(d.x))
			var sy := (rect.size.y * 0.5 - 12.0) / maxf(0.001, absf(d.y))
			lp = c + d * minf(sx, sy)
		var r := 7.0
		var dia := PackedVector2Array([lp + Vector2(0, -r), lp + Vector2(r, 0),
			lp + Vector2(0, r), lp + Vector2(-r, 0)])
		target.draw_colored_polygon(dia, Color(0.16, 0.10, 0.02, 0.9))
		target.draw_polyline(PackedVector2Array([dia[0], dia[1], dia[2], dia[3], dia[0]]),
			Color(1.0, 0.82, 0.35), 1.6)
		target.draw_circle(lp, 2.2, Color(1.0, 0.9, 0.6))
		_name(target, str(mk.get("label", "目标")), lp + Vector2(9.0, 4.0), fs,
			Color(1.0, 0.86, 0.45))

	# 玩家（箭头 + 视野扇形）
	var pp := _w2s(ppos.x, ppos.y)
	var dir: Vector2 = pose.get("dir", Vector2(0.0, -1.0))
	if dir.length() < 0.01:
		dir = Vector2(0.0, -1.0)
	dir = dir.normalized()
	var perp := Vector2(-dir.y, dir.x)
	var cone := PackedVector2Array([pp, pp + dir * 34.0 + perp * 15.0, pp + dir * 34.0 - perp * 15.0])
	target.draw_colored_polygon(cone, Color(1.0, 0.85, 0.30, 0.10))
	var arrow := PackedVector2Array([pp + dir * 9.0, pp - dir * 5.0 + perp * 5.0, pp - dir * 5.0 - perp * 5.0])
	target.draw_colored_polygon(arrow, C_PLAYER)
	var outline := PackedVector2Array([arrow[0], arrow[1], arrow[2], arrow[0]])
	target.draw_polyline(outline, Color(0.10, 0.08, 0.02, 0.9), 1.2)

	# 指北
	var np := Vector2(_draw_size.x - 16.0, 16.0)
	target.draw_circle(np, 10.0, Color(0.03, 0.05, 0.07, 0.80))
	target.draw_string(font, np + Vector2(-4.0, 4.0), "N",
		HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, C_TEXT)

	target.draw_rect(rect, C_BORDER, false, 1.0)

## 岛屿地图：海水 + 沙岛 + 别墅 + 任务标记 + 玩家箭头
func _draw_island(target: Control) -> void:
	var rect := Rect2(Vector2.ZERO, _draw_size)
	target.draw_rect(rect, Color(0.035, 0.13, 0.20))
	var c := _w2s(0.0, 1000.0)
	var r := 120.0 * map_scale
	target.draw_circle(c, r, Color(0.72, 0.66, 0.48))
	target.draw_circle(c, r * 0.93, Color(0.50, 0.55, 0.34))
	# 石板路 + 别墅
	target.draw_line(_w2s(0.0, 896.0), _w2s(0.0, 1044.0),
		Color(0.60, 0.58, 0.53), maxf(2.0, 8.0 * map_scale))
	var vp := _w2s(0.0, 1058.0)
	var vs := Vector2(28.0, 20.0) * map_scale
	target.draw_rect(Rect2(vp - vs * 0.5, vs), Color(0.78, 0.76, 0.70))
	# 直升机坪
	target.draw_circle(_w2s(-30.0, 1062.0), maxf(3.0, 9.0 * map_scale),
		Color(0.18, 0.18, 0.18))
	target.draw_string(font, _w2s(-30.0, 1062.0) + Vector2(-3.0, 3.0), "H",
		HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10, Color(0.85, 0.85, 0.8))
	# 任务标记
	for mk in story_markers:
		var lp := _w2s(float(mk.get("x", 0.0)), float(mk.get("z", 0.0)))
		var rr := 6.0
		var dia := PackedVector2Array([lp + Vector2(0, -rr), lp + Vector2(rr, 0),
			lp + Vector2(0, rr), lp + Vector2(-rr, 0)])
		target.draw_colored_polygon(dia, Color(0.16, 0.10, 0.02, 0.9))
		target.draw_polyline(PackedVector2Array([dia[0], dia[1], dia[2], dia[3], dia[0]]),
			Color(1.0, 0.82, 0.35), 1.5)
		_name(target, str(mk.get("label", "目标")), lp + Vector2(8.0, 4.0), 10,
			Color(1.0, 0.86, 0.45))
	# 玩家
	var pose := _pose()
	var ppos: Vector2 = pose.get("pos2", Vector2.ZERO)
	var pp := _w2s(ppos.x, ppos.y)
	var dir: Vector2 = pose.get("dir", Vector2(0.0, -1.0))
	if dir.length() < 0.01:
		dir = Vector2(0.0, -1.0)
	dir = dir.normalized()
	var perp := Vector2(-dir.y, dir.x)
	var arrow := PackedVector2Array([pp + dir * 8.0, pp - dir * 4.0 + perp * 4.5,
		pp - dir * 4.0 - perp * 4.5])
	target.draw_colored_polygon(arrow, C_PLAYER)
	target.draw_polyline(PackedVector2Array([arrow[0], arrow[1], arrow[2], arrow[0]]),
		Color(0.10, 0.08, 0.02, 0.9), 1.0)
	var np := Vector2(_draw_size.x - 16.0, 16.0)
	target.draw_circle(np, 10.0, Color(0.03, 0.05, 0.07, 0.80))
	target.draw_string(font, np + Vector2(-4.0, 4.0), "N",
		HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, C_TEXT)
	target.draw_rect(rect, C_BORDER, false, 1.0)

## 建筑名：先描黑边再写字，压在深色地图上也读得清
func _name(target: Control, text: String, pos: Vector2, size: int, col: Color) -> void:
	var p := pos
	target.draw_string_outline(font, p, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size, 3,
		Color(0.02, 0.03, 0.05, 0.92))
	target.draw_string(font, p, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size, col.lightened(0.32))

# ---------------------------------------------------------------- 坐标换算
func _w2s(x: float, z: float) -> Vector2:
	return _draw_size * 0.5 + (Vector2(x, z) - map_center) * map_scale

func _wr(x0: float, z0: float, x1: float, z1: float) -> Rect2:
	var p0 := _w2s(x0, z0)
	var p1 := _w2s(x1, z1)
	return Rect2(Vector2(minf(p0.x, p1.x), minf(p0.y, p1.y)),
		Vector2(absf(p1.x - p0.x), absf(p1.y - p0.y)))

func _fill(target: Control, x0: float, z0: float, x1: float, z1: float, col: Color) -> void:
	target.draw_rect(_wr(x0, z0, x1, z1), col)

func _road(target: Control, x0: float, z0: float, x1: float, z1: float) -> void:
	target.draw_line(_w2s(x0, z0), _w2s(x1, z1), C_ROAD, maxf(1.0, 16.0 * map_scale))

func _pose() -> Dictionary:
	if player_node != null and is_instance_valid(player_node) and player_node.has_method("map_pose"):
		return player_node.map_pose()
	return {"pos2": Vector2.ZERO, "dir": Vector2(0.0, -1.0), "in_car": false}
