extends Area3D
## 通用剧情触发区（StoryTrigger）
## ---------------------------------------------------------------------------
## - 用局部盒子判定"玩家是否在里面"，不依赖碰撞层/刚体回调，切场景或瞬移都不会漏触发。
## - condition 为空时一进区就触发；给了 condition（Callable）则每 0.2s 询问一次，
##   返回 true 才触发 —— 用于"楼顶守卫清完再占领"这类复合条件。
## - 触发只发一次（armed=false 后可 reset() 复用）。

signal triggered(zone_id: String)

var zone_id := ""
var once := true
var armed := true
var fired := false
var player: Node = null
var condition: Callable = Callable()

var half := Vector3.ONE * 5.0
var _t := 0.0
var _inside := false

## center/size 用世界坐标；本节点被挂在 StoryWorld 下（同样是世界原点），
## 所以直接把自己的 global_position 设成 center。
func setup(id: String, center: Vector3, size: Vector3, p: Node) -> void:
	zone_id = id
	player = p
	half = size * 0.5
	global_position = center
	collision_layer = 0
	collision_mask = 1
	monitoring = true
	if get_child_count() == 0:
		var cs := CollisionShape3D.new()
		var sh := BoxShape3D.new()
		sh.size = size
		cs.shape = sh
		add_child(cs)

func reset() -> void:
	fired = false
	armed = true

func set_armed(on: bool) -> void:
	armed = on

func player_inside() -> bool:
	return _inside

## 判定用的"人"在哪：玩家上车/上直升机后，人的节点留在上车的地方不动，
## 真正的位置在载具上。用载具位置判定，"开车过大桥"这类目标才触发得了。
func _tracked_pos() -> Vector3:
	if player == null or not is_instance_valid(player):
		return Vector3.ZERO
	var car = player.get("current_car")
	if car != null and is_instance_valid(car) and car is Node3D:
		return (car as Node3D).global_position
	var heli = player.get("current_heli")
	if heli != null and is_instance_valid(heli) and heli is Node3D:
		return (heli as Node3D).global_position
	return (player as Node3D).global_position

func _process(delta: float) -> void:
	if not armed or fired:
		return
	if player == null or not is_instance_valid(player):
		return
	_t -= delta
	if _t > 0.0:
		return
	_t = 0.2
	var lp := to_local(_tracked_pos())
	_inside = absf(lp.x) <= half.x and absf(lp.y) <= half.y and absf(lp.z) <= half.z
	if not _inside:
		return
	if condition.is_valid() and not bool(condition.call()):
		return
	fired = true
	if once:
		armed = false
	triggered.emit(zone_id)
