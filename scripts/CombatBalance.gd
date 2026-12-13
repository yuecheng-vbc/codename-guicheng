extends RefCounted
## 全局战斗平衡系数
## ---------------------------------------------------------------------------
## 2026-12-05 调整：
## - 银行报警后警力大规模、持续增援（警车不断从远处鸣笛开来）
## - 所有警察血量降到原来的 1/3（分散写在各自脚本里，方便看到原始数值）
## - 因为警力变多，敌人对玩家造成的伤害统一减半，避免玩家被自己招来的警察打死
##
## 玩家武器伤害不受影响（本次只调敌人输出）。

## 所有敌人对玩家造成的伤害倍率（0.5 = 减半）
const ENEMY_DMG_SCALE := 0.5

# ---------------- 车辆撞击人形单位 ----------------
## 低于这个速度只把人推开，不掉血
const CAR_RAM_MIN_SPEED := 6.0
## 伤害 = 0.5 × v² × K - OFF（与撞行人的动能口径一致）
const CAR_RAM_DMG_K := 1.6
const CAR_RAM_DMG_OFF := 40.0

## 车速 → 撞击伤害
static func car_ram_damage(speed: float) -> float:
	if speed < CAR_RAM_MIN_SPEED:
		return 0.0
	return maxf(0.0, 0.5 * speed * speed * CAR_RAM_DMG_K - CAR_RAM_DMG_OFF)

## 车头盒命中判定：车头前方一条带（沿 forward 方向），和撞行人同一套手感
static func car_box_hit(target: Vector3, car_pos: Vector3, forward: Vector3,
		half_w: float, nose: float) -> bool:
	var to := target - car_pos
	to.y = 0.0
	var along := to.dot(forward)
	if along < -nose or along > nose + 2.4:
		return false
	var right := Vector3(forward.z, 0.0, -forward.x)
	if absf(to.dot(right)) > half_w + 0.35:
		return false
	# 高度差太大（车在高架上、人在桥下）不算撞到
	return absf(target.y - car_pos.y) <= 2.2
