extends Node
## 世界语义位置注册表（WorldLocationRegistry）
## ---------------------------------------------------------------------------
## 任务系统只认语义 ID，不写死世界坐标。世界生成完成后由 StoryWorld 调用
## register() 注册；任务要用的位置若未注册，MissionManager 会报错并暂停推进，
## 绝不引导玩家跑到 (0,0,0)。

var _pos: Dictionary = {}       # id -> Vector3
var _meta: Dictionary = {}      # id -> Dictionary（场景 id、说明等）

func register(id: String, pos: Vector3, meta: Dictionary = {}) -> void:
	_pos[id] = pos
	if not meta.is_empty():
		_meta[id] = meta

func has(id: String) -> bool:
	return _pos.has(id)

func pos(id: String) -> Vector3:
	if _pos.has(id):
		return _pos[id]
	push_warning("[Story] 位置未注册: %s" % id)
	return Vector3(1e9, 0.0, 1e9)   # 明显非法值，调用方必须检查

func missing(ids: Array) -> Array:
	var out: Array = []
	for id in ids:
		if not _pos.has(id):
			out.append(id)
	return out

func clear_scene(scene_id: String) -> void:
	# 切场景（城市 -> 海岛）时清掉该场景注册的位置，防止读到过期坐标
	for id in _pos.keys().duplicate():
		if str(_meta.get(id, {}).get("scene", "city")) == scene_id:
			_pos.erase(id)
			_meta.erase(id)
