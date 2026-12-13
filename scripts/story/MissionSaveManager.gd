extends Node
## 剧情存档 / 检查点（MissionSaveManager）
## ---------------------------------------------------------------------------
## JSON + FileAccess；先写临时文件再原子替换，保留上一份 .bak。
## 奖励以事务 ID 记录在 committed_rewards，读档 / 重放事件都不会重复发放。

const SAVE_PATH := "user://story_slot0.json"
const BAK_PATH := "user://story_slot0.bak"
const TMP_PATH := "user://story_slot0.tmp"
const SCHEMA := 1

## 测试可改成独立文件名，避免把真实剧情存档写成测试进度
var save_path := SAVE_PATH
var bak_path := BAK_PATH
var tmp_path := TMP_PATH

var data: Dictionary = {}

func _ready() -> void:
	data = {
		"save_schema_version": SCHEMA,
		"game_mode": "",
		"current_mission_id": "",
		"checkpoint_id": "",
		"chapter": 0,
		"story_flags": {},
		"committed_rewards": {},
		"played_calls": [],
		"objective_progress": {},
		"player": {},
		"wanted": {},
		"world": {},
	}

func has_save() -> bool:
	# 必须查 save_path（实例字段），不能用 SAVE_PATH 常量——截图 / 基准脚本会把
	# save_path 指到独立文件做隔离，查常量会让它们误判"有存档"并去读真实档。
	return FileAccess.file_exists(save_path)

## 读档（坏档自动回退 .bak；都坏则返回 false，调用方走"重新开始"）
func load_save() -> bool:
	var raw := _read_file(save_path)
	if raw.is_empty():
		raw = _read_file(bak_path)
		if raw.is_empty():
			return false
	var parsed = JSON.parse_string(raw)
	if parsed == null or not (parsed is Dictionary):
		return false
	var d: Dictionary = parsed
	if int(d.get("save_schema_version", 0)) != SCHEMA:
		return false
	for k in data.keys():
		if not d.has(k):
			d[k] = data[k]
	data = d
	return true

## 收集当前状态并写入磁盘（在检查点 / 关键奖励提交后调用）
func commit_snapshot(payload: Dictionary) -> bool:
	for k in payload:
		data[k] = payload[k]
	data["save_schema_version"] = SCHEMA
	data["saved_at"] = Time.get_datetime_string_from_system()
	return _write_file(save_path, JSON.stringify(data, "  "))

func backup_current() -> void:
	if FileAccess.file_exists(save_path):
		var txt := _read_file(save_path)
		if not txt.is_empty():
			_write_raw(bak_path, txt)

func wipe() -> void:
	data = {
		"save_schema_version": SCHEMA, "game_mode": "", "current_mission_id": "",
		"checkpoint_id": "", "chapter": 0, "story_flags": {}, "committed_rewards": {},
		"played_calls": [], "objective_progress": {}, "player": {}, "wanted": {}, "world": {},
	}
	for p in [save_path, bak_path, tmp_path]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)

## 事务奖励：true = 本次真的发放；false = 已经发过（幂等）
func claim_reward(txn_id: String) -> bool:
	if data["committed_rewards"].has(txn_id):
		return false
	data["committed_rewards"][txn_id] = true
	return true

func set_flag(key: String, v) -> void:
	data["story_flags"][key] = v

func flag(key: String, def = false):
	return data["story_flags"].get(key, def)

func remember_call(call_id: String) -> bool:
	var list: Array = data["played_calls"]
	if list.has(call_id):
		return false
	list.append(call_id)
	if list.size() > 40:
		list.remove_at(0)
	return true

# ---------------------------------------------------------------- 文件 IO
func _read_file(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	return f.get_as_text()

## 主存档：写临时文件 → 备份旧档 → 原子替换
func _write_file(path: String, txt: String) -> bool:
	if not _write_raw(tmp_path, txt):
		return false
	backup_current()
	return DirAccess.rename_absolute(tmp_path, path) == OK

## 纯写入（备份也走这里，避免 backup -> _write_file -> backup 互相递归）
func _write_raw(path: String, txt: String) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(txt)
	f.flush()
	f.close()
	return true
