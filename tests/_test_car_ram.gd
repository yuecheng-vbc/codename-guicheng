extends SceneTree
## 撞警察 —— 真实世界集成测试（headless）
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/_test_car_ram.gd
##
## 验证整条链路真的通（不是只验数学）：
##   Main.car_hit_cops → PoliceHQ → Police.gd 小队 / PoliceStation.gd 站岗警察
##   → 扣血 → 掀翻 / 撞死
## 以及银行报警 → 持续增援（PoliceHQ.set_sustain）。

var city: Node
var main: Node
var boot: Node
var player: Node
var fails := 0
var passes := 0

func ck(cond: bool, msg: String) -> void:
	if cond:
		passes += 1
	else:
		fails += 1
		print("FAIL  ", msg)


func _initialize() -> void:
	root.size = Vector2i(960, 540)
	city = (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(city)
	for i in 40:
		await process_frame
	main = city
	player = city.get("player_node")
	for n in city.find_children("*", "Node", true, false):
		var sc: Script = n.get_script()
		if sc != null and sc.resource_path.contains("StoryBootstrap"):
			boot = n
			break
	var sv = boot.get("save")
	if sv != null:
		sv.set("save_path", "user://carram_test.json")
		sv.set("bak_path", "user://carram_test.bak")
		sv.set("tmp_path", "user://carram_test.tmp")
		sv.call("wipe")
	boot.call("_pick", "story_new")
	paused = false
	for i in 30:
		await process_frame

	await _test_bank_alarm_sustain()
	await _test_squad_cop()
	await _test_station_cop()

	print("CARRAM_RESULT %d PASS / %d FAIL" % [passes, fails])
	quit(0 if fails == 0 else 1)


# ---------------------------------------------------------------- 银行报警 → 持续增援
func _test_bank_alarm_sustain() -> void:
	main.call("on_bank_alarm", null)
	await process_frame
	await process_frame
	var hq = main.get("police")
	ck(hq != null and is_instance_valid(hq), "银行报警后没有起 PoliceHQ")
	if hq == null or not is_instance_valid(hq):
		return
	ck(hq.get("sustain") == true, "银行报警后没进入持续增援模式")
	ck(int(hq.get("wave")) == 1, "持续增援的第一波没启动")
	# 起步就是多车多人的规模（不是原来 1 车 1 人）
	var q: Array = hq.get("squad_q")
	ck(q.size() >= 2, "持续增援起步只有 %d 辆车（应 ≥2）" % q.size())
	ck(int(hq.get("sustain_round")) == 0, "刚起步就消耗了增援轮次")

	# 再报一次警：不该起第二套警力
	main.call("on_bank_alarm", null)
	await process_frame
	ck(main.get("police") == hq, "重复报警起了第二套 PoliceHQ")
	ck(hq.get("sustain") == true, "重复报警把持续增援关掉了")


# ---------------------------------------------------------------- 小队警察被撞
func _test_squad_cop() -> void:
	var hq = main.get("police")
	if hq == null or not is_instance_valid(hq):
		return
	# 在玩家附近建小队（刷太远的话警察会自己回车上去），
	# 再登记进 PoliceHQ.units —— Main.car_hit_cops 是通过它转到小队的
	var Squad = load("res://scripts/Police.gd")
	var u = Squad.new()
	u.name = "CarRamSquad"
	main.add_child(u)
	var pp: Vector3 = player.global_position
	u.setup(main, pp + Vector3(13.0, 0.6, 13.0), 2, null)
	var units: Array = hq.get("units")
	units.append(u)
	await process_frame
	u.set("phase", 1)          # Phase.FOOT
	u.call("_exit_car")
	# 不 await：警察下车后会自己往车那边走，同帧测最稳

	var cops: Array = u.get("cops")
	var cop = null
	for c in cops:
		if c.alive and c.body.visible:
			cop = c
			break
	ck(cop != null, "小队里没找到落地的警察")
	if cop == null:
		return

	var hp0: float = cop.hp
	var cop_pos: Vector3 = cop.body.global_position
	# 车停在警察正前方 3m，正对警察方向冲过去（车头朝 -Z）
	var car_pos := cop_pos + Vector3(0.0, 0.0, 3.0)
	var hit: bool = main.car_hit_cops(car_pos, Vector3(0.0, 0.0, -1.0), 20.0, 0.93, 2.2)
	ck(hit, "Main.car_hit_cops 没命中落地的警察")
	ck(cop.hp < hp0, "落地警察没掉血")
	ck(not cop.alive, "20 m/s 应直接撞死警察（43.3 血 / 伤害 280）")

	# 死掉的警察不该被重复结算伤害
	var hp1: float = cop.hp
	main.car_hit_cops(car_pos, Vector3(0.0, 0.0, -1.0), 20.0, 0.93, 2.2)
	ck(is_equal_approx(cop.hp, hp1), "死掉的警察被重复结算了伤害")


# ---------------------------------------------------------------- 站岗警察被撞
func _test_station_cop() -> void:
	var st = main.get("station")
	ck(st != null and is_instance_valid(st), "Main 上没有警局节点")
	if st == null or not is_instance_valid(st):
		return
	var idle: Array = st.get("idle_cops")
	var cop = null
	for c in idle:
		if c != null and c.alive and c.node != null and is_instance_valid(c.node):
			cop = c
			break
	ck(cop != null, "警局没有站岗警察")
	if cop == null:
		return

	var hp0: float = cop.hp
	var cop_pos: Vector3 = cop.node.global_position
	var car_pos := cop_pos + Vector3(0.0, 0.0, 3.0)
	# 8 m/s：伤害 = 0.5×64×1.6 − 40 = 11.2，打不掉 36.7 的血
	var hit: bool = main.car_hit_cops(car_pos, Vector3(0.0, 0.0, -1.0), 8.0, 0.93, 2.2)
	ck(hit, "Main.car_hit_cops 没命中站岗警察")
	ck(cop.hp < hp0, "站岗警察没掉血")
	ck(cop.alive, "8 m/s 不该撞死站岗警察")

	# 再来一次高速：应该被撞死
	main.car_hit_cops(car_pos, Vector3(0.0, 0.0, -1.0), 22.0, 0.93, 2.2)
	ck(not cop.alive, "22 m/s 应撞死站岗警察")
