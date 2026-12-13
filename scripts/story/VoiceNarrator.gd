extends Node
## ---------------------------------------------------------------------------
## 剧情配音（长官）+ 逐字显示时间码
## ---------------------------------------------------------------------------
## 播放 res://audio/voice/<key>.mp3（edge-tts 的 zh-CN-YunjianNeural 云健，
## 厚重中年男声；生成脚本 tools/voice/make_voice.py）。
##
## 文字不是"按固定速度打字"，而是问配音"这一句念到第几个字了"：
## 时间码来自 TTS 的 WordBoundary 事件（词级起止时间），
## 所以句读停顿、语速快慢、重音拉伸都与声音一致——
## 线性 progress*字数 的做法在中文里会在逗号句号处跑字，这里不会。
##
## 约定：key 形如 call_<call_id>_<两位行号> / dlg_<dialogue_id>_<两位行号>。
## 没有时间码的台词（其它角色）返回 -1，由调用方退回打字机速度。

const DIR := "res://audio/voice/"
const TIMING_PATH := "res://audio/voice/timing.json"

## 文字比声音略早一点点（秒）。太靠后读者会觉得"追不上"，
## 太靠前又会剧透后半句；0.1s 是听读都顺的甜点。
const LEAD := 0.10
const VOLUME_DB := -2.0
const CFG_PATH := "user://story_voice.cfg"

var _player: AudioStreamPlayer = null
var _cache: Dictionary = {}          # key -> AudioStream
var _timing: Dictionary = {}         # key -> {dur, n, hash, t, c}
var _key := ""
var _dur := 0.0
var _n := 0
var _ts := PackedFloat32Array()
var _cs := PackedInt32Array()
var _was_playing := false
var _ended := false
var _muted := false
var _prefetch: Array = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_player = AudioStreamPlayer.new()
	_player.bus = "Master"
	_player.volume_db = VOLUME_DB
	_player.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_player)
	_load_timing()
	_load_cfg()


func _load_timing() -> void:
	_timing.clear()
	if not FileAccess.file_exists(TIMING_PATH):
		push_warning("[Voice] 缺少时间码 %s（先跑 tools/voice/make_voice.py）" % TIMING_PATH)
		return
	var raw := FileAccess.get_file_as_string(TIMING_PATH)
	var data = JSON.parse_string(raw)
	if typeof(data) != TYPE_DICTIONARY:
		push_warning("[Voice] 时间码解析失败: %s" % TIMING_PATH)
		return
	var lines: Dictionary = data.get("lines", {})
	for k in lines:
		var e: Dictionary = lines[k]
		var ts := PackedFloat32Array()
		var cs := PackedInt32Array()
		for v in e.get("t", []):
			ts.append(float(v))
		for v in e.get("c", []):
			cs.append(int(v))
		if ts.size() < 2 or ts.size() != cs.size():
			continue
		_timing[k] = {"dur": float(e.get("dur", 0.0)), "n": int(e.get("n", 0)),
			"hash": int(e.get("hash", 0)), "t": ts, "c": cs}
		_prefetch.append(k)
	# 从原顺序的头部开始预热（开场那几句最可能先用上）
	_prefetch.reverse()
	print("[Voice] 时间码 %d 行，引擎 %s / %s" %
		[_timing.size(), str(data.get("engine", "?")), str(data.get("voice", "?"))])


func _load_cfg() -> void:
	_muted = false
	var cf := ConfigFile.new()
	if cf.load(CFG_PATH) == OK:
		_muted = bool(cf.get_value("voice", "muted", false))


func _save_cfg() -> void:
	var cf := ConfigFile.new()
	cf.set_value("voice", "muted", _muted)
	cf.save(CFG_PATH)


## 每帧预热一个音频文件，避免第一次通话时卡一下（共约 1.5MB）
func _process(_delta: float) -> void:
	# 树暂停时把音频一起停住，否则声音继续、文字停住会错位
	if _player != null:
		_player.stream_paused = get_tree().paused
	if _player != null and _player.playing:
		_was_playing = true
	elif _key != "" and _was_playing:
		_ended = true
	if not _prefetch.is_empty():
		var k: String = _prefetch.pop_back()
		if not _cache.has(k):
			var p := DIR + k + ".mp3"
			if ResourceLoader.exists(p):
				var s: AudioStream = load(p)
				if s != null:
					_cache[k] = s


# ---------------------------------------------------------------- 可用性
## 该台词是否配了音（有时间码 + 音频文件在）
func has_voice(key: String) -> bool:
	if key == "" or _muted:
		return false
	if not _timing.has(key):
		return false
	var p := DIR + key + ".mp3"
	if not ResourceLoader.exists(p):
		return false
	return true


## 该台词的时间码总字数（=台词长度）
func line_chars(key: String) -> int:
	if not _timing.has(key):
		return 0
	return int(_timing[key]["n"])


## 与 Python 侧同一套 FNV-1a：台词改了但配音没重生成时能发现，宁可不播也不跑字
static func text_hash(s: String) -> int:
	var h := 2166136261
	for i in s.length():
		h = ((h ^ s.unicode_at(i)) * 16777619) & 0xFFFFFFFF
	return h


# ---------------------------------------------------------------- 播放
## 只绑定时间码不发声（测试/预演用）；text 用于校验时间码是否对得上
func bind_line(key: String, text: String) -> bool:
	stop()
	if not _timing.has(key):
		return false
	var e: Dictionary = _timing[key]
	if int(e["hash"]) != text_hash(text):
		push_warning("[Voice] 台词与配音不一致，已跳过配音: %s" % key)
		return false
	if int(e["n"]) != text.length():
		push_warning("[Voice] 台词长度不符，已跳过配音: %s" % key)
		return false
	_key = key
	_dur = float(e["dur"])
	_n = int(e["n"])
	_ts = e["t"]
	_cs = e["c"]
	return true


## 开始播某条配音；text 用于校验时间码是否对得上
## 返回 false 表示这条走打字机（无配音 / 文本已改 / 被静音）
func speak(key: String, text: String) -> bool:
	if not has_voice(key):
		stop()
		return false
	if not bind_line(key, text):
		return false
	var s: AudioStream = _cache.get(key, null)
	if s == null:
		var p := DIR + key + ".mp3"
		s = load(p)
		if s == null:
			return false
		_cache[key] = s
	_was_playing = false
	_ended = false
	_player.stream = s
	_player.play()
	return true


func stop() -> void:
	if _player != null:
		_player.stop()
	_key = ""
	_dur = 0.0
	_n = 0
	_ts = PackedFloat32Array()
	_cs = PackedInt32Array()
	_was_playing = false
	_ended = false


func is_playing() -> bool:
	return _player != null and _player.playing


## 已播秒数；没有在播的配音返回 -1
func elapsed() -> float:
	if _key == "":
		return -1.0
	if _player == null:
		return -1.0
	if _player.playing:
		return _player.get_playback_position()
	if _ended:
		return _dur
	return -1.0


## 当前应该显示到第几个字（含 LEAD 提前量）；无配音返回 -1
## 词内按字数线性推进，词间停顿文字停住等声音
func visible_chars() -> int:
	var t := elapsed()
	if t < 0.0:
		return -1
	return chars_at(t + LEAD)


## 纯函数：音频第 t 秒时应显示的字数（测试与外部复用）
func chars_at(t: float) -> int:
	if t <= 0.0:
		return 0
	if _ts.size() < 2:
		return _n
	if t >= _ts[_ts.size() - 1]:
		return _n
	var lo := 0
	var hi := _ts.size() - 1
	while hi - lo > 1:
		var mid := (lo + hi) >> 1
		if _ts[mid] <= t:
			lo = mid
		else:
			hi = mid
	var t0 := _ts[lo]
	var t1 := _ts[hi]
	if t1 - t0 <= 0.0001:
		return _cs[hi]
	var f := (t - t0) / (t1 - t0)
	var c := float(_cs[lo]) + (float(_cs[hi]) - float(_cs[lo])) * f
	return int(floor(c))


## 本句配音是否已经播完（文字应已显示完整句）
func finished() -> bool:
	if _key == "":
		return true
	return _ended


# ---------------------------------------------------------------- 静音
func is_muted() -> bool:
	return _muted


func set_muted(b: bool) -> void:
	_muted = b
	if b:
		stop()
	_save_cfg()


func toggle_mute() -> bool:
	set_muted(not _muted)
	return _muted
