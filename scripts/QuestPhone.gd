extends Control
## 任务指引 · 右下角手机屏
## ---------------------------------------------------------------------------
## 剧情线（背景：城市被敌人占领，长官通过电话派任务）：
##   弄枪 → 制造混乱 → 袭击警察局 → 夺取直升机 → 炸金库取钱 → 上桥撤离
## 每一步都是一个可观测条件，每 0.2 秒轮询一次；完成时屏幕中央弹出
## "任务完成"横幅 + 手机震动，全部完成再来一段金色庆祝。
## 所有绘制都在本地坐标里画，不额外吃场景资源。

const W := 336.0
const H := 424.0

# 来电铃声 / 接听滴声 / 目标完成提示音（计划 §5.4：呼入短铃声、接听滴声、任务完成提示）
const S_RING := preload("res://audio/phone_ring.wav")
const S_BEEP := preload("res://audio/phone_beep.wav")
const S_DONE := preload("res://audio/ui_done.wav")

const C_BODY := Color(0.055, 0.062, 0.075, 0.96)
const C_BEZEL := Color(0.13, 0.145, 0.17, 0.98)
const C_SCREEN := Color(0.075, 0.088, 0.105, 0.98)
const C_LINE := Color(0.30, 0.36, 0.44, 0.85)
const C_TEXT := Color(0.90, 0.94, 0.98)
const C_DIM := Color(0.58, 0.64, 0.72)
const C_ACCENT := Color(1.0, 0.80, 0.34)
const C_OK := Color(0.48, 0.92, 0.58)
const C_HOT := Color(1.0, 0.46, 0.34)
const C_GOLD := Color(1.0, 0.86, 0.40)

var player: Node
var main: Node
var font: Font

var steps: Array = []
var idx := 0
var flag: Array = []          # 每一步是否已完成
var all_done := false
var tick := 0.0
var _redraw_t := 0.0
var pulse := 0.0              # 新消息闪光
var slide := 0.0              # 入场滑入
var call_t := 0.0             # "通话中"三个点的相位
var shown_step := -1

# ---- 完成庆祝动画 ----
var celebrate_t := 0.0        # 步骤完成横幅剩余时间（秒）
var celebrate_text := ""      # 横幅副标题（刚完成的目标）
var cheer_t := 0.0            # 全部完成金色横幅剩余时间
var cheer_text := ""
var shake_t := 0.0            # 手机震动剩余时间

# ---- 通话视图（NarrativeDirector 驱动）----
var call_mode := 0             # 0 无 / 1 响铃 / 2 通话 / 3 记录回放
var call_caller := ""
var call_text := ""
var call_prompt := ""
var log_caller := ""
var log_lines: Array = []

# ---- 剧情模式（MissionManager 接管手机内容）----
var story_mode := false
var story_done := false
var story_title := ""
var story_tasks: Array = []
var hint_text := ""

var _ring_player: AudioStreamPlayer
var _ui_player: AudioStreamPlayer

func setup(p: Node, m: Node) -> void:
	player = p
	main = m
	font = SystemFont.new()
	font.font_names = PackedStringArray([
		"Microsoft YaHei", "PingFang SC", "Noto Sans CJK SC", "SimHei", "Arial",
	])
	set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	offset_left = -(W + 22.0)
	offset_top = -(H + 116.0)
	offset_right = -22.0
	offset_bottom = -116.0
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	_build_audio()
	slide = 1.0
	pulse = 1.0

## 两个播放器就够：铃声（循环重播）+ 一次性 UI 音（滴声 / 完成音）
func _build_audio() -> void:
	_ring_player = AudioStreamPlayer.new()
	_ring_player.stream = S_RING
	_ring_player.volume_db = -13.0
	add_child(_ring_player)
	_ui_player = AudioStreamPlayer.new()
	_ui_player.stream = S_BEEP
	_ui_player.volume_db = -9.0
	add_child(_ui_player)

func _build() -> void:
	steps = [
		{
			"title": "第一步 · 武装自己",
			"task": "去军火超市弄一把枪。",
			"hint": "进门按 E 打开柜台，最便宜的 P92 就够用。",
			"poi": "gun",
		},
		{
			"title": "第二步 · 搅乱秩序",
			"task": "在城里制造混乱，击倒 3 名目标。",
			"hint": "动静越大，敌人越乱——但通缉星级也会涨。",
			"poi": "",
		},
		{
			"title": "第三步 · 打疼他们",
			"task": "袭击警察局，击倒 3 名警力，让整条街都知道我们来了。",
			"hint": "门口站岗的 5 名警察和重装兵都算数，击倒 3 个即算得手。",
			"poi": "police",
		},
		{
			"title": "第四步 · 上天",
			"task": "冲上警局楼顶，把警用直升机开走。",
			"hint": "楼梯在楼体侧面，直升机在楼顶停机坪。",
			"poi": "police",
		},
		{
			"title": "第五步 · 干票大的",
			"task": "用火箭筒炸开银行金库，取走 ¥10,000。",
			"hint": "金库门在营业厅最里面，炸开后走进去。",
			"poi": "bank",
		},
		{
			"title": "第六步 · 撤离",
			"task": "开车上跨河大桥，甩掉追兵。",
			"hint": "四座桥任选一座，上桥面就算脱离包围。",
			"poi": "",
		},
	]
	for i in steps.size():
		flag.append(false)

# ---------------------------------------------------------------- 庆祝接口
## 单个目标完成：屏幕中央弹绿色横幅 + 手机震动（自由模式内部调用，
## 剧情模式由 StoryBootstrap 在目标完成时调用）
func celebrate_step(title: String) -> void:
	if cheer_t > 0.0:
		return
	celebrate_text = title
	celebrate_t = 2.0
	shake_t = 0.45
	_play_ui(S_DONE, 1.0)
	queue_redraw()

## 本章全部完成：金色大横幅，停留更久
func celebrate_all(title: String) -> void:
	cheer_text = title
	cheer_t = 3.4
	shake_t = 0.55
	_play_ui(S_DONE, 1.18)
	queue_redraw()

func _play_ui(stream: AudioStream, pitch := 1.0) -> void:
	if _ui_player == null:
		return
	_ui_player.stream = stream
	_ui_player.pitch_scale = pitch
	_ui_player.play()

# ---------------------------------------------------------------- 轮询
func _process(delta: float) -> void:
	# 铃声：响铃状态一直循环（音频本身只有两遍，播完立刻重播，接听/结束就停）
	if _ring_player != null:
		_ring_player.stream_paused = get_tree().paused
		if call_mode == 1:
			if not _ring_player.playing:
				_ring_player.play()
		elif _ring_player.playing:
			_ring_player.stop()
	if _ui_player != null:
		_ui_player.stream_paused = get_tree().paused
	slide = maxf(0.0, slide - delta * 1.6)
	pulse = maxf(0.0, pulse - delta * 1.5)
	call_t += delta
	_redraw_t += delta
	if celebrate_t > 0.0:
		celebrate_t = maxf(0.0, celebrate_t - delta)
		queue_redraw()
	if cheer_t > 0.0:
		cheer_t = maxf(0.0, cheer_t - delta)
		queue_redraw()
	if shake_t > 0.0:
		shake_t = maxf(0.0, shake_t - delta)
		queue_redraw()
	if _redraw_t >= 0.12:
		_redraw_t = 0.0
		queue_redraw()
	tick -= delta
	if tick > 0.0:
		return
	tick = 0.2
	if story_mode:
		return
	if all_done:
		return
	if shown_step != idx:
		shown_step = idx
		pulse = 1.0
		if idx > 0 and player != null and player.has_method("show_toast"):
			player.show_toast("新任务 · " + str(steps[idx].get("title", "")),
				Color(0.72, 0.9, 1.0))
	var ok := _check(idx)
	if not ok:
		return
	flag[idx] = true
	celebrate_step(str(steps[idx].get("title", "")))
	if player != null and player.has_method("show_toast"):
		player.show_toast("任务完成 · " + str(steps[idx].get("title", "")),
			Color(0.62, 1.0, 0.6))
	if idx + 1 >= steps.size():
		all_done = true
		if player != null and player.has_method("add_money"):
			player.call("add_money", 20000)
		if player != null and player.has_method("show_toast"):
			player.show_toast("本章任务全部完成 · 奖励 ¥ 20,000", Color(1.0, 0.9, 0.42))
		celebrate_all("奖励 ¥ 20,000")
	else:
		idx += 1
		pulse = 1.0
	queue_redraw()

func _check(i: int) -> bool:
	if player == null or not is_instance_valid(player):
		return false
	match i:
		0:
			var inv = player.get("inventory")
			return inv != null and inv.size() > 0
		1:
			var k := int(player.get("kills"))
			var tk := 0
			if main != null:
				tk = int(main.get("total_kills"))
			return maxi(k, tk) >= 3
		2:
			if main == null:
				return false
			var st = main.get("station")
			if st == null or not is_instance_valid(st) or not bool(st.get("hostile")):
				return false
			# 明确的完成标志：实际击倒 3 名警察局警力（站岗警察 / 重装兵）。
			# 只把警局打成敌对但一个都没击倒（哪怕随后倒下）不算完成
			return int(st.get("cops_down")) >= 3
		3:
			var heli = player.get("current_heli")
			return heli != null and is_instance_valid(heli)
		4:
			if main == null:
				return false
			var bk = main.get("bank")
			return bk != null and is_instance_valid(bk) and bool(bk.get("robbery_done"))
		5:
			return player.has_method("_in_bridge_area") and bool(player.call("_in_bridge_area"))
	return false

# ---------------------------------------------------------------- 绘制
func _draw() -> void:
	if font == null:
		return
	# 入场滑入 + 完成时的震动
	var x := slide * 18.0
	if shake_t > 0.0:
		x += sin(shake_t * 62.0) * 4.2 * (shake_t / 0.45)
	draw_set_transform(Vector2(x, 0.0), 0.0, Vector2.ONE)

	# 机身 + 屏幕
	_round(Rect2(0, 0, W, H), 28.0, C_BODY)
	_round(Rect2(2.5, 2.5, W - 5.0, H - 5.0), 26.0, C_BEZEL)
	_round(Rect2(8.0, 8.0, W - 16.0, H - 16.0), 20.0, C_SCREEN)
	# 刘海
	_round(Rect2(W * 0.5 - 36.0, 12.0, 72.0, 10.0), 5.0, Color(0.03, 0.035, 0.045, 1.0))

	# 状态栏
	draw_string(font, Vector2(20.0, 37.0), "6:32", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, C_DIM)
	draw_string(font, Vector2(W - 88.0, 37.0), "5G  ▮▮▮", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11,
		C_DIM)
	draw_rect(Rect2(W - 50.0, 28.0, 26.0, 10.0), Color(0.4, 0.85, 0.55, 0.9), false, 1.0)
	draw_rect(Rect2(W - 48.2, 29.8, 18.0, 6.4), Color(0.4, 0.85, 0.55, 0.9))

	# 通话头
	draw_circle(Vector2(34.0, 66.0), 14.0, Color(0.24, 0.42, 0.62, 0.95))
	draw_string(font, Vector2(26.0, 71.0), "官", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14,
		Color(0.95, 0.97, 1.0))
	draw_string(font, Vector2(56.0, 62.0), "长官 · 指挥部", HORIZONTAL_ALIGNMENT_LEFT, -1.0,
		15, C_TEXT)
	var dots := ""
	var n := int(call_t * 2.0) % 4
	for i in 3:
		dots += "●" if i < n else "○"
	draw_string(font, Vector2(56.0, 79.0), "通话中 " + dots, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
		10, Color(0.45, 0.85, 0.60))
	if pulse > 0.0:
		_round(Rect2(8.0, 8.0, W - 16.0, H - 16.0), 20.0,
			Color(1.0, 0.84, 0.42, 0.16 * pulse))
	draw_line(Vector2(16.0, 90.0), Vector2(W - 16.0, 90.0), C_LINE, 1.0)

	if call_mode != 0:
		_draw_call()
		_draw_banner()
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		return

	# 内容
	var y := 106.0
	if story_mode:
		_draw_story(y)
	elif all_done:
		draw_string(font, Vector2(18.0, y + 6.0), "✔ 本章任务完成", HORIZONTAL_ALIGNMENT_LEFT,
			-1.0, 20, C_OK)
		y += 36.0
		_draw_wrapped(18.0, y, "钱和直升机都到手了。\n等下一通电话，我们还有笔账要算。",
			14, C_DIM, W - 36.0, 19.0, 4)
	else:
		var st: Dictionary = steps[idx]
		# 已完成的步骤（最多显示 3 条，更早的折叠成一行）
		var done_shown := mini(idx, 3)
		for k in done_shown:
			var i2 := idx - done_shown + k
			draw_string(font, Vector2(18.0, y), "✔", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13, C_OK)
			draw_string(font, Vector2(37.0, y),
				_fit(str(steps[i2].get("title", "")), W - 55.0, 13),
				HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13, Color(0.52, 0.68, 0.55))
			y += 18.0
		if idx > 3:
			draw_string(font, Vector2(37.0, y), "… 更早 %d 步" % (idx - 3),
				HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, Color(0.40, 0.48, 0.46))
			y += 15.0
		if y > 106.0:
			y += 4.0
		# 当前任务气泡：高度按换行后的行数自适应，任务/提示都换行下排
		var task_segs := _wrap(str(st.get("task", "")), W - 58.0, 15)
		var hint_segs := _wrap(str(st.get("hint", "")), W - 58.0, 12)
		var task_n := mini(task_segs.size(), 3)
		var hint_n := mini(hint_segs.size(), 2)
		var hint_y0 := 30.0 + float(task_n) * 21.0 + 4.0
		var bh := maxf(116.0, hint_y0 + float(hint_n) * 17.0 + 14.0)
		_round(Rect2(14.0, y - 14.0, W - 28.0, bh), 13.0, Color(0.16, 0.21, 0.27, 0.95))
		draw_rect(Rect2(14.0, y - 14.0, 3.5, bh), C_ACCENT)
		draw_string(font, Vector2(26.0, y + 4.0),
			_fit(str(st.get("title", "")), W - 52.0, 15),
			HORIZONTAL_ALIGNMENT_LEFT, -1.0, 15, C_ACCENT)
		for i in task_n:
			var tt: String = task_segs[i]
			if i == task_n - 1 and task_segs.size() > task_n:
				tt = _fit(tt + "…", W - 58.0, 15)
			draw_string(font, Vector2(26.0, y + 30.0 + float(i) * 21.0), tt,
				HORIZONTAL_ALIGNMENT_LEFT, -1.0, 15, C_TEXT)
		for i in hint_n:
			var ht: String = hint_segs[i]
			if i == hint_n - 1 and hint_segs.size() > hint_n:
				ht = _fit(ht + "…", W - 58.0, 12)
			draw_string(font, Vector2(26.0, y + hint_y0 + float(i) * 17.0), ht,
				HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, C_DIM)
		y += bh + 6.0
		# 距离目标
		var dl := _poi_distance(str(st.get("poi", "")))
		if dl >= 0.0:
			draw_string(font, Vector2(18.0, y + 10.0), "目标距离 %d m" % int(dl),
				HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13, Color(0.72, 0.86, 1.0))
			y += 24.0
		# 还没做的步骤（灰色待办）
		for i in range(idx + 1, steps.size()):
			if y + 15.0 > H - 62.0:
				break
			draw_string(font, Vector2(18.0, y), "□", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13,
				Color(0.42, 0.48, 0.56))
			draw_string(font, Vector2(37.0, y),
				_fit(str(steps[i].get("title", "")), W - 55.0, 13),
				HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13, Color(0.46, 0.52, 0.61))
			y += 18.0

	# 进度
	var py := H - 50.0
	var total := float(steps.size())
	var done_n := total if all_done else float(idx)
	if story_mode:
		total = float(maxi(1, story_tasks.size()))
		var dn := 0
		for t in story_tasks:
			if bool(t.get("done", false)):
				dn += 1
		done_n = float(dn)
	for i in steps.size():
		var bw := (W - 44.0 - float(steps.size() - 1) * 5.0) / total
		var bx := 22.0 + float(i) * (bw + 5.0)
		var on := float(i) < done_n
		draw_rect(Rect2(bx, py, bw, 5.0), C_ACCENT if on else Color(0.26, 0.30, 0.36))
	var label := "全部完成" if all_done else "第 %d / %d 步" % [idx + 1, steps.size()]
	if story_mode:
		label = "主线任务 · %s" % (story_title.split(" · ")[0] if story_title.contains(" · ") else story_title)
	draw_string(font, Vector2(22.0, py + 25.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, C_DIM)
	draw_string(font, Vector2(W - 106.0, py + 25.0), "指挥官频道", HORIZONTAL_ALIGNMENT_LEFT,
		-1.0, 10, Color(0.40, 0.48, 0.58))

	# 完成横幅盖在最上层
	_draw_banner()
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

# ---------------------------------------------------------------- 完成横幅
func _draw_banner() -> void:
	if celebrate_t <= 0.0 and cheer_t <= 0.0:
		return
	var is_all := cheer_t > 0.0
	var t := cheer_t if is_all else celebrate_t
	var dur := 3.4 if is_all else 2.0
	var life := dur - t                      # 已播放时间
	var p := clampf(life / dur, 0.0, 1.0)
	# 弹入：0~0.12s 放大到 1.08 再回落到 1.0；尾部 0.25 淡出
	var sc := 1.0
	if life < 0.12:
		sc = lerpf(0.72, 1.08, life / 0.12)
	elif life < 0.22:
		sc = lerpf(1.08, 1.0, (life - 0.12) / 0.10)
	var alpha := 1.0
	if p > 0.8:
		alpha = (1.0 - p) / 0.2
	var bw := (W - 48.0) * sc
	var bh := (96.0 if is_all else 84.0) * sc
	var bx := (W - bw) * 0.5
	var by := 236.0 - bh * 0.5
	var bg := Color(0.09, 0.27, 0.15, 0.97 * alpha) if not is_all \
		else Color(0.30, 0.22, 0.05, 0.97 * alpha)
	var edge := C_OK if not is_all else C_GOLD
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(int(14.0 * sc))
	sb.border_color = Color(edge.r, edge.g, edge.b, alpha)
	sb.set_border_width_all(2)
	draw_style_box(sb, Rect2(bx, by, bw, bh))
	# 顶部亮条
	draw_rect(Rect2(bx + 14.0 * sc, by + 5.0 * sc, bw - 28.0 * sc, 2.0),
		Color(edge.r, edge.g, edge.b, 0.55 * alpha))
	var title := "✔ 本章任务全部完成" if is_all else "✔ 任务完成"
	draw_string(font, Vector2(bx, by + bh * 0.5 - 2.0 * sc), title,
		HORIZONTAL_ALIGNMENT_CENTER, bw, int(20 * sc),
		Color(edge.r, edge.g, edge.b, alpha))
	var sub := cheer_text if is_all else celebrate_text
	if sub != "":
		draw_string(font, Vector2(bx, by + bh * 0.5 + 22.0 * sc), _fit(sub, bw - 16.0, 13),
			HORIZONTAL_ALIGNMENT_CENTER, bw, int(13 * sc),
			Color(0.92, 0.96, 0.98, alpha))

# ---------------------------------------------------------------- 通话视图
func call_ring(caller: String) -> void:
	call_mode = 1
	call_caller = caller
	call_text = ""
	call_prompt = "按 T 接听 · 5 秒后自动接通"
	queue_redraw()

func call_talk(caller: String, text: String) -> void:
	if call_mode != 2:
		_play_ui(S_BEEP)        # 接听滴声：只在"响铃 → 通话"这一刻响
	call_mode = 2
	call_caller = caller
	call_text = text
	call_prompt = "T / 回车 下一句 · Esc 结束"
	queue_redraw()

func call_end() -> void:
	call_mode = 0
	call_text = ""
	queue_redraw()

func call_log(caller: String, lines: Array) -> void:
	call_mode = 3
	log_caller = caller
	log_lines = lines
	call_prompt = "按 T 关闭"
	queue_redraw()

func _draw_call() -> void:
	var y := 106.0
	var who := call_caller if log_caller == "" else log_caller
	if call_mode == 3:
		who = log_caller
	draw_string(font, Vector2(18.0, y), _fit(who, W - 36.0, 15),
		HORIZONTAL_ALIGNMENT_LEFT, -1.0, 15, C_TEXT)
	y += 12.0
	draw_line(Vector2(16.0, y), Vector2(W - 16.0, y), C_LINE, 1.0)
	y += 22.0
	if call_mode == 1:
		draw_string(font, Vector2(18.0, y + 16.0), "◌ 加密来电", HORIZONTAL_ALIGNMENT_LEFT,
			-1.0, 17, C_ACCENT)
	elif call_mode == 3:
		# 通话记录：逐行换行下排，超出屏幕下沿就截断（内容底部不越过提示行）
		for l in log_lines:
			if y > H - 80.0:
				break
			var segs := _wrap(l, W - 40.0, 13)
			for seg in segs:
				if y > H - 80.0:
					draw_string(font, Vector2(18.0, y), "…",
						HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13, C_DIM)
					break
				draw_string(font, Vector2(18.0, y), seg, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13,
					C_TEXT)
				y += 19.0
			y += 6.0
	else:
		# 通话正文：手动换行下排，绝不横向越过手机边界；
		# 行数超出屏幕可视区时末行补省略号
		var segs := _wrap(call_text, W - 40.0, 14)
		var max_l := 10
		for i in mini(segs.size(), max_l):
			var t: String = segs[i]
			if i == max_l - 1 and segs.size() > max_l:
				t = _fit(t + "…", W - 40.0, 14)
			draw_string(font, Vector2(18.0, y + 16.0 + float(i) * 20.0), t,
				HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14, C_TEXT)
	draw_string(font, Vector2(18.0, H - 52.0), _fit(call_prompt, W - 36.0, 11),
		HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, C_DIM)

## 按像素宽度把文本折行（逐字符累积，超宽前断行；\n 视为强制换行）。
## 所有手机内文本统一走这里，保证任何内容都不会横向越过屏幕边界。
func _wrap(text: String, width: float, size: int = 13) -> Array:
	var out: Array = []
	var cur := ""
	for ch in text:
		if ch == "\n":
			out.append(cur)
			cur = ""
			continue
		if cur != "" and font.get_string_size(cur + ch,
				HORIZONTAL_ALIGNMENT_LEFT, -1.0, size).x > width:
			out.append(cur)
			cur = str(ch)
		else:
			cur += ch
	if cur != "":
		out.append(cur)
	return out

## 单行超宽时截断并补省略号（用于标题、来电人名等不换行的短文本）
func _fit(text: String, max_w: float, size: int) -> String:
	if text == "" or font.get_string_size(text,
			HORIZONTAL_ALIGNMENT_LEFT, -1.0, size).x <= max_w:
		return text
	var t := text
	while t.length() > 1 and font.get_string_size(t + "…",
			HORIZONTAL_ALIGNMENT_LEFT, -1.0, size).x > max_w:
		t = t.left(t.length() - 1)
	return t + "…"

## 多行下排绘制：从 (x, y) 基线起按 line_h 行距向下画，最多 max_lines 行；
## 放不下时末行截断加 …。返回绘制后的 y（下一行基线位置）。
func _draw_wrapped(x: float, y: float, text: String, size: int, col: Color,
		max_w: float, line_h: float, max_lines: int) -> float:
	var lines := _wrap(text, max_w, size)
	var n := mini(lines.size(), max_lines)
	for i in n:
		var t: String = lines[i]
		if i == n - 1 and lines.size() > n:
			t = _fit(t + "…", max_w, size)
		draw_string(font, Vector2(x, y + float(i) * line_h), t,
			HORIZONTAL_ALIGNMENT_LEFT, -1.0, size, col)
	return y + float(n) * line_h

func _poi_distance(kind: String) -> float:
	if kind == "" or main == null or player == null:
		return -1.0
	if not main.has_method("map_landmarks"):
		return -1.0
	var pos3: Vector3 = (player as Node3D).global_position
	var arr: Array = main.call("map_landmarks")
	for lm in arr:
		if str(lm.get("kind", "")) != kind:
			continue
		var d := Vector2(float(lm.get("x", 0.0)) - pos3.x, float(lm.get("z", 0.0)) - pos3.z)
		return d.length()
	return -1.0

# ---------------------------------------------------------------- 剧情模式
## 剧情模式：显示主线任务（标题 / 目标 / 提示 / 进度）
## 所有文本换行下排，内容区底部以进度条上沿（H - 58）为界
func _draw_story(y: float) -> void:
	draw_string(font, Vector2(18.0, y), _fit(story_title, W - 36.0, 15),
		HORIZONTAL_ALIGNMENT_LEFT, -1.0, 15, C_ACCENT)
	y += 26.0
	if story_done:
		draw_string(font, Vector2(18.0, y + 8.0), "✔ 本章任务全部完成",
			HORIZONTAL_ALIGNMENT_LEFT, -1.0, 20, C_GOLD)
		y += 38.0
		_draw_wrapped(18.0, y, "等下一通电话。", 14, C_DIM, W - 36.0, 19.0, 3)
	else:
		for t in story_tasks:
			if y > H - 92.0:
				break   # 任务太多放不下：宁可少画一条，也不越过进度条
			var ok := bool(t.get("done", false))
			var mark := "✔" if ok else "□"
			var col := C_OK if ok else C_TEXT
			draw_string(font, Vector2(18.0, y), mark, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14, col)
			var cnt := str(t.get("count", ""))
			if cnt != "":
				draw_string(font, Vector2(W - 56.0, y), _fit(cnt, 44.0, 11),
					HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, C_DIM)
			# 目标文本悬挂缩进换行（右侧给计数留 56px）
			var segs := _wrap(str(t.get("text", "")), W - 38.0 - 56.0, 14)
			for si in segs.size():
				draw_string(font, Vector2(38.0, y + float(si) * 18.0), segs[si],
					HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14, col)
			y += float(segs.size()) * 18.0 + 4.0
	if hint_text != "" and y + 8.0 <= H - 62.0:
		# 提示按剩余高度决定最多几行（11 号字行距 15）
		var room := int(float(H - 62.0 - y - 8.0) / 15.0)
		_draw_wrapped(18.0, y + 8.0, hint_text, 11, C_DIM, W - 36.0, 15.0,
			clampi(room, 1, 4))

func _round(r: Rect2, radius: float, col: Color) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = col
	sb.set_corner_radius_all(int(radius))
	draw_style_box(sb, r)
