extends "res://scripts/story/StoryGuard.gd"
## 地区司令（M09 唯一 Boss）
## ---------------------------------------------------------------------------
## 复用剧情卫兵的移动/射击/受击逻辑，只做三件事：
## 1) 加厚血量与体型，让玩家一眼看出不是普通兵；
## 2) 头顶挂"地区司令"标识；
## 3) 死亡时发 regional_commander_defeated(entity_id)，任务系统只认这个唯一 ID。
## 不接管普通警力，也不会因为"最后一名小兵死亡"被误判成 Boss 死亡。

const ENTITY_ID := "regional_commander"

var entity_id := ENTITY_ID
var boss_kind := "regional"        # regional / final
var display_title := "地区司令"

func build() -> void:
	super.build()
	hp = 1500.0
	if vis_root != null:
		vis_root.scale = Vector3(1.22, 1.22, 1.22)
		# 红色肩章 + 头盔识别带：远看也能和普通卫兵区分
		var red := _mat(Color(0.66, 0.12, 0.10), 0.5, 0.25)
		_box(vis_root, Vector3(-0.30, 1.14, 0.02), Vector3(0.13, 0.13, 0.15), red)
		_box(vis_root, Vector3(0.0, 1.80, 0.02), Vector3(0.34, 0.07, 0.34), red)
	var lb := Label3D.new()
	lb.text = display_title
	lb.font_size = 54
	lb.pixel_size = 0.0085
	lb.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lb.modulate = Color(1.0, 0.52, 0.45)
	lb.outline_size = 8
	lb.outline_modulate = Color(0.0, 0.0, 0.0, 0.9)
	lb.position = Vector3(0.0, 2.40, 0.0)
	add_child(lb)

## 只有血量真正归零才发事件；重复受击 / 已死亡不会再发第二次
func take_hit(dmg: float) -> bool:
	var died: bool = super.take_hit(dmg)
	if died:
		if boss_kind == "final":
			GameEventBus.final_leader_defeated.emit(entity_id)
		else:
			GameEventBus.regional_commander_defeated.emit(entity_id)
	return died
