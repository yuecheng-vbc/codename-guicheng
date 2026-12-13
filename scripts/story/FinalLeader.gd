extends "res://scripts/story/RegionalCommander.gd"
## 最终领导人（M13 唯一 Boss）
## 复用地区司令的全部战斗逻辑，只换身份、血量与死亡事件：
## - entity_id = "final_leader"（任务系统只认这个）
## - 死亡发 final_leader_defeated，而不是 regional_commander_defeated
## - 体型略大、胸口金色识别灯，和地区司令区分

func build() -> void:
	entity_id = "final_leader"
	boss_kind = "final"
	display_title = "最高领导人"
	super.build()
	hp = 2400.0
	if vis_root != null:
		vis_root.scale = Vector3(1.34, 1.34, 1.34)
		var gold := _mat(Color(0.78, 0.62, 0.22), 0.4, 0.7)
		_box(vis_root, Vector3(0.0, 1.22, 0.16), Vector3(0.26, 0.26, 0.10), gold)
		var l := OmniLight3D.new()
		l.light_color = Color(1.0, 0.78, 0.32)
		l.light_energy = 0.8
		l.omni_range = 5.0
		l.position = Vector3(0.0, 1.4, 0.4)
		add_child(l)
