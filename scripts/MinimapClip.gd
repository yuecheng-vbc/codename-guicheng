extends Control
## 小地图的裁剪层：地图绘制全部裁进这个 Control 的矩形里，
## 放大后拖动/缩放也不会画到面板外

var host: Control

func _draw() -> void:
	if host != null and is_instance_valid(host):
		host.draw_map(self)
