extends RefCounted
## 子弹专用碰撞层（BulletBlock）
##
## 问题背景：某些东西「应该挡子弹，但不该挡人 / 挡车」——
##   · 楼梯踏步（实心台阶会把玩家一级级顶回去，所以玩家走的是斜面碰撞体）
##   · 招牌板、指示牌这类悬空装饰（挡住人会让人莫名其妙卡住）
## 这些东西如果用常规碰撞层（layer 1），会改变行人和车的走位；
## 如果干脆不给碰撞体，子弹就会从它们身上穿过去。
##
## 解法：单独开一层 LAYER，只被子弹射线命中。
## Main.trace_shot 用的是全掩码（0xFFFFFFFF），所以子弹照样被挡住；
## 而角色 / 车辆的 collision_mask 不含这一层，照常穿过。

## 子弹专用层（第 16 位）。常规世界碰撞在 layer 1，两者互不干扰。
const LAYER := 1 << 15

## 在 parent 下建一个「子弹专用层」的 StaticBody3D，返回它
static func make_host(parent: Node3D, host_name := "BulletBlockers") -> StaticBody3D:
	var host := StaticBody3D.new()
	host.name = host_name
	host.collision_layer = LAYER
	host.collision_mask = 0
	parent.add_child(host)
	return host

## 往子弹专用层塞一个盒子（pos 是 host 的局部坐标，size 是盒子尺寸）
static func add(host: StaticBody3D, pos: Vector3, size: Vector3) -> void:
	if host == null or not is_instance_valid(host):
		return
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	cs.position = pos
	host.add_child(cs)
