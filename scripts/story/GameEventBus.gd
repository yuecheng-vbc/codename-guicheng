extends Node
## 剧情事件总线（autoload：GameEventBus）
## ---------------------------------------------------------------------------
## 全部主线事件从这里走一遍：任务系统只认事件 + payload 校验，不做纯延时推进。
## 每条事件必须带 id（任务 ID / 实体 ID），重复或越序事件必须无害。

signal mode_started(mode_id: String)
signal world_ready()

signal mission_started(mission_id: String)
signal mission_objective_updated(mission_id: String, objective_id: String, count: int)
signal mission_completed(mission_id: String)
signal mission_failed(mission_id: String, reason: String)
signal checkpoint_committed(checkpoint_id: String)

# ---- 世界 / 玩家事件（由现有系统经适配转发） ----
signal weapon_acquired(weapon_id: String, source_id: String)
signal player_knocked_out()
signal player_respawned()
signal player_died()

# ---- 占领目标 / 警局 / 直升机 ----
signal occupation_target_disabled(target_id: String)
signal police_assault_started()
signal police_console_disabled(console_id: String)
signal police_roof_secured()
signal helicopter_entered(vehicle_id: String)
signal helicopter_extracted(vehicle_id: String)

# ---- 长官 / 银行 / 围剿 / 坦克 / 情报 / 码头 / 海岛 ----
signal commander_contact_verified(npc_id: String)
signal companion_reached(location_id: String)
signal bank_vault_breached(vault_id: String)
signal bank_funds_collected(vault_id: String, pickup_id: String)
signal story_siege_started(siege_id: String)
signal airdrop_unit_landed(unit_id: String)
signal siege_wave_cleared(wave_id: String)
signal siege_escaped(siege_id: String)
signal hq_outer_secured()
signal hq_control_room_open()
signal hq_interior_cleared()
signal regional_commander_defeated(entity_id: String)
signal tank_chase_started(tank_id: String)
signal tank_bridge_escape(bridge_id: String)
signal intel_contact_finished(contact_id: String)
signal dock_secured(dock_id: String)
signal mission_boat_boarded(boat_id: String)
signal island_landfall(zone_id: String)
signal villa_gate_reached(gate_id: String)
signal final_leader_defeated(entity_id: String)
signal final_evidence_collected(item_id: String)
signal mission_extraction_reached(zone_id: String)
signal campaign_completed(campaign_id: String)

# ---- 电话 / 对话 ----
signal call_incoming(call_id: String, caller: String)
signal call_finished(call_id: String)

## 便捷发射：payload 里至少带一个 id 字段，便于日志排查
func emit_event(sig: String, payload: Dictionary) -> void:
	if not has_signal(sig):
		push_warning("[Story] 未知事件信号: %s" % sig)
		return
	var args: Array = payload.get("_args", [])
	match args.size():
		0:
			emit_signal(sig)
		1:
			emit_signal(sig, args[0])
		2:
			emit_signal(sig, args[0], args[1])
		3:
			emit_signal(sig, args[0], args[1], args[2])
		_:
			emit_signal(sig, args[0], args[1], args[2], args[3])
