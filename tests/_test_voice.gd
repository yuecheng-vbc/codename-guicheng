extends SceneTree
## 剧情配音 / 逐字时间码验证
## 用法：godot --headless --path . -s scripts/_test_voice.gd
##
## 覆盖：
##   1) timing.json 与台词表一一对应（台词改了忘重配音 → hash 不符，立刻报）
##   2) 每条配音音频存在、时长与时间码一致
##   3) 不该配音的行确实没配音（玩家台词 / 情报员 / 情报站对话）
##   4) 逐字曲线单调、t=0 为 0、末尾为全长、最后一个字在音频结束前出现

const VN := preload("res://scripts/story/VoiceNarrator.gd")

var passes := 0
var fails := 0

func ck(cond: bool, msg: String) -> void:
	if cond:
		passes += 1
	else:
		fails += 1
		print("FAIL  ", msg)


func _initialize() -> void:
	var sb: Node = (load("res://scripts/story/StoryBootstrap.gd") as GDScript).new()
	var calls: Dictionary = sb.call("_call_defs")
	var dlg: Dictionary = sb.call("_dialogue_defs")

	var vn: Node = VN.new()
	root.add_child(vn)
	vn.call("_load_timing")          # -s 脚本里 _ready 会延后到首帧，这里手动加载
	# 测试不看用户静音设置
	vn.set("_muted", false)

	var timing: Dictionary = vn.get("_timing")
	print("VOICE 时间码 %d 行" % timing.size())

	# ---- 期望的配音 key → 台词 ----
	var want := {}
	for cid in calls:
		if str(cid) == "m11_done":       # 情报员，换人，不配长官音
			continue
		var lines: Array = calls[cid].get("lines", [])
		for i in lines.size():
			var t := str(lines[i])
			if t.begins_with("特工：") or t.begins_with("特工:"):
				continue                  # 玩家台词
			want["call_%s_%02d" % [cid, i]] = t
	var dlg_want := {"commander_meet": [0, 2, 4], "commander_wait": [0]}
	for did in dlg_want:
		var lines2: Array = dlg.get(did, {}).get("lines", [])
		for i in dlg_want[did]:
			if i < lines2.size():
				want["dlg_%s_%02d" % [did, i]] = str(lines2[i].get("text", ""))

	# ---- 1) timing 里的每一条都能对上现有台词 ----
	ck(timing.size() == want.size(),
		"时间码行数 %d ≠ 应配音行数 %d" % [timing.size(), want.size()])
	for k in timing:
		ck(want.has(k), "时间码里有未知 key: %s（台词已删？）" % k)
		if want.has(k):
			var e: Dictionary = timing[k]
			ck(int(e["hash"]) == VN.text_hash(str(want[k])),
				"台词已改但配音没重生成: %s（跑 tools/voice/make_voice.py）" % k)
			ck(int(e["n"]) == str(want[k]).length(),
				"长度不符: %s (%d ≠ %d)" % [k, int(e["n"]), str(want[k]).length()])

	# ---- 2) 每条配音：音频存在 + 时长一致 ----
	var total_audio := 0.0
	for k in want:
		ck(vn.call("has_voice", k), "缺配音: %s" % k)
		var path := "res://audio/voice/%s.mp3" % k
		ck(ResourceLoader.exists(path), "缺音频文件: %s" % path)
		if not ResourceLoader.exists(path):
			continue
		var s: AudioStream = load(path)
		ck(s != null, "音频加载失败: %s" % path)
		if s == null:
			continue
		var ln := s.get_length()
		ck(ln > 0.4, "音频过短(%.2fs): %s" % [ln, k])
		total_audio += ln
		if timing.has(k):
			var d := float(timing[k]["dur"])
			ck(absf(ln - d) < 0.3, "音频时长与时间码不符: %s (%.2f vs %.2f)" % [k, ln, d])

	# ---- 3) 不该配音的行确实没有 ----
	for cid in calls:
		ck(not vn.call("has_voice", "call_%s_00" % cid) or str(cid) != "m11_done",
			"情报员通话不该有长官配音: %s" % cid)
	var end_lines: Array = calls.get("ending", {}).get("lines", [])
	if end_lines.size() > 1:
		ck(not vn.call("has_voice", "call_ending_01"), "玩家台词不该用长官嗓子: ending_01")
	for i in [1, 3]:
		ck(not vn.call("has_voice", "dlg_intel_meet_%02d" % i),
			"情报站里玩家的台词不该配音: intel_meet_%02d" % i)
	ck(not vn.call("has_voice", "dlg_commander_meet_01"),
		"玩家台词不该配音: commander_meet_01")

	# ---- 4) 逐字曲线 ----
	var min_margin := 99.0
	var sum_margin := 0.0
	var n_lines := 0
	var fastest := 0.0
	for k in want:
		if not timing.has(k):
			continue
		if not bool(vn.call("bind_line", k, str(want[k]))):
			fails += 1
			print("FAIL  bind 失败: %s" % k)
			continue
		var e2: Dictionary = timing[k]
		var dur := float(e2["dur"])
		var n := int(e2["n"])
		var prev := -1
		var t := 0.0
		while t <= dur + 0.001:
			var c: int = int(vn.call("chars_at", t))
			ck(c >= prev, "字数回退: %s @%.2fs (%d < %d)" % [k, t, c, prev])
			ck(c >= 0 and c <= n, "字数越界: %s @%.2fs = %d / %d" % [k, t, c, n])
			prev = c
			t += 0.05
		ck(int(vn.call("chars_at", 0.0)) == 0, "t=0 不是 0 字: %s" % k)
		ck(int(vn.call("chars_at", dur)) == n, "结尾未显示完整: %s (%d/%d)" %
			[k, int(vn.call("chars_at", dur)), n])
		# 最后一个字出现的时刻 vs 音频结束：应当早一点（LEAD=0.1s），但不应早太多
		var ft := dur
		var tt := 0.0
		while tt <= dur:
			if int(vn.call("chars_at", tt + 0.1)) >= n:
				ft = tt
				break
			tt += 0.02
		var margin := dur - ft
		min_margin = minf(min_margin, margin)
		sum_margin += margin
		n_lines += 1
		# 语速：字/秒（用于判断"读得过来"）
		var cps := float(n) / maxf(dur, 0.01)
		fastest = maxf(fastest, cps)

	print("VOICE 配音 %d 行 / 音频 %.1fs / 文字比声音早完 %.2fs(均值) %.2fs(最小)" %
		[n_lines, total_audio, sum_margin / maxf(float(n_lines), 1.0), min_margin])
	print("VOICE 最快语速 %.1f 字/秒（中文舒适区间约 3~6）" % fastest)
	print("VOICE_RESULT %d PASS / %d FAIL" % [passes, fails])
	vn.queue_free()
	quit(0 if fails == 0 else 1)
