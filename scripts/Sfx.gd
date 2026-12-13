extends Node
## 撞击音效池：3D 定位、一次性播放，用固定数量的播放器避免频繁 new

const METAL := preload("res://audio/crash_metal.wav")
const PLASTIC := preload("res://audio/crash_plastic.wav")
const HEAVY := preload("res://audio/crash_heavy.wav")
const SPLASH := preload("res://audio/splash.wav")
const LAUNCH := preload("res://audio/rocket_launch.wav")
const EXPLOSION := preload("res://audio/explosion.wav")

const POOL_SIZE := 10
const MIN_GAP_MS := 70

var players: Array[AudioStreamPlayer3D] = []
var next_i := 0
var last_ms := -1000
var booms: Array[AudioStreamPlayer3D] = []
var boom_i := 0

func _ready() -> void:
	for i in POOL_SIZE:
		var p := AudioStreamPlayer3D.new()
		p.max_distance = 90.0
		p.unit_size = 12.0
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p.bus = "Master"
		add_child(p)
		players.append(p)
	# 爆炸单独一组播放器：不受撞击音效的节流影响，连爆也能一声声炸开
	for i in 3:
		var b := AudioStreamPlayer3D.new()
		b.stream = EXPLOSION
		b.max_distance = 320.0
		b.unit_size = 42.0
		b.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		b.bus = "Master"
		add_child(b)
		booms.append(b)

## 爆炸：低频冲击，远距离也能听到
func boom(pos: Vector3, volume_db := 2.0, pitch := 1.0) -> void:
	if booms.is_empty():
		return
	var p := booms[boom_i % booms.size()]
	boom_i += 1
	p.global_position = pos
	p.volume_db = volume_db
	p.pitch_scale = pitch
	p.play()

## kind: metal / plastic / heavy / splash / launch
func play(kind: String, pos: Vector3, volume_db := -6.0, pitch := 1.0) -> void:
	if players.is_empty():
		return
	var now := Time.get_ticks_msec()
	if now - last_ms < MIN_GAP_MS:
		return
	last_ms = now
	var p := players[next_i]
	next_i = (next_i + 1) % players.size()
	match kind:
		"metal":
			p.stream = METAL
		"heavy":
			p.stream = HEAVY
		"splash":
			p.stream = SPLASH
		"launch":
			p.stream = LAUNCH
		_:
			p.stream = PLASTIC
	p.global_position = pos
	p.volume_db = volume_db
	p.pitch_scale = pitch
	p.play()
