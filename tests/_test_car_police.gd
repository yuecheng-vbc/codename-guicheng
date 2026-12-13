extends SceneTree
## 撞警察 + 警力平衡 的数值自检（headless）
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/_test_car_police.gd
## 覆盖：撞击伤害曲线 / 车头盒判定 / 血量与伤害倍率 / 持续增援开关

const CombatBalance = preload("res://scripts/CombatBalance.gd")
const Police = preload("res://scripts/Police.gd")
const PoliceHQ = preload("res://scripts/PoliceHQ.gd")
const Heavy = preload("res://scripts/Heavy.gd")
const Helicopter = preload("res://scripts/Helicopter.gd")

var fails := 0
var checks := 0

func _check(name: String, ok: bool, extra := "") -> void:
	checks += 1
	if not ok:
		fails += 1
	print(("  [FAIL] " if not ok else "  [ok]   ") + name + ("" if extra == "" else "  -> " + extra))

func _init() -> void:
	print("=== 撞警察 / 警力平衡 自检 ===")

	# ---- 1. 撞击伤害曲线 ----
	print("-- 撞击伤害 --")
	_check("6 m/s 以下不掉血", CombatBalance.car_ram_damage(5.0) == 0.0)
	_check("10 m/s 有伤害", CombatBalance.car_ram_damage(10.0) > 0.0,
			"%.1f" % CombatBalance.car_ram_damage(10.0))

	# 撞死一名警察（43.3 血）需要的最低车速
	var cop_hp: float = Police.COP_HP
	var kill_speed := 0.0
	for i in range(60, 500):
		var v := float(i) * 0.1
		if CombatBalance.car_ram_damage(v) >= cop_hp:
			kill_speed = v
			break
	print("  撞死一名警察（%.1f 血）最低车速: %.1f m/s（%.0f km/h）"
			% [cop_hp, kill_speed, kill_speed * 3.6])
	_check("存在能撞死警察的车速", kill_speed > 0.0)

	# ---- 2. 车头盒判定 ----
	# Godot 的 Vector3.FORWARD = (0,0,-1)，车头朝 -Z：
	# 所以"车正前方"的点在 -Z 侧，+Z 侧是车尾。
	print("-- 车头盒判定 --")
	var car_pos := Vector3.ZERO
	var fwd := Vector3.FORWARD
	_check("正前方 2m 命中", CombatBalance.car_box_hit(
			Vector3(0.0, 0.0, -2.0), car_pos, fwd, 0.93, 2.2))
	_check("正前方 4m 命中", CombatBalance.car_box_hit(
			Vector3(0.0, 0.0, -4.0), car_pos, fwd, 0.93, 2.2))
	_check("车后方 3m 不命中", not CombatBalance.car_box_hit(
			Vector3(0.0, 0.0, 3.0), car_pos, fwd, 0.93, 2.2))
	_check("车尾 1.5m 命中（倒车也能撞到人）", CombatBalance.car_box_hit(
			Vector3(0.0, 0.0, 1.5), car_pos, fwd, 0.93, 2.2))
	_check("侧面 3m 不命中", not CombatBalance.car_box_hit(
			Vector3(3.0, 0.0, -1.0), car_pos, fwd, 0.93, 2.2))
	_check("高架上的人不命中", not CombatBalance.car_box_hit(
			Vector3(0.0, 6.0, -2.0), car_pos, fwd, 0.93, 2.2))

	# ---- 3. 血量 / 伤害倍率 ----
	print("-- 血量与伤害 --")
	_check("警察血量 = 130 的 1/3", is_equal_approx(Police.COP_HP, 130.0 / 3.0),
			"%.1f" % Police.COP_HP)
	_check("警车耐久 = 780 的 1/3", is_equal_approx(Police.CAR_HP, 780.0 / 3.0),
			"%.1f" % Police.CAR_HP)
	_check("重装兵血量 = 620 的 1/3", is_equal_approx(Heavy.HP, 620.0 / 3.0),
			"%.1f" % Heavy.HP)
	_check("直升机血量 = 320 的 1/3", is_equal_approx(Helicopter.HP, 320.0 / 3.0),
			"%.1f" % Helicopter.HP)
	_check("敌人伤害倍率 = 0.5", is_equal_approx(CombatBalance.ENEMY_DMG_SCALE, 0.5))

	# ---- 4. 持续增援开关 ----
	print("-- 持续增援 --")
	var hq := PoliceHQ.new()
	hq.set_sustain(true)
	_check("set_sustain(true) 生效", hq.sustain == true)
	hq.free()

	print("=== 完成：%d 项，失败 %d 项 ===" % [checks, fails])
	quit(1 if fails > 0 else 0)
