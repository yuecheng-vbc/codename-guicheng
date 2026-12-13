# 《归城行动》工程审计与接入点清单（STORY-00）

> 审计时间：2026-11-12 · 引擎 Godot 4.7 Forward+ · 本清单全部经过当天实机/无头验证，
> 不是文档推断。下一阶段（STORY-06 起）直接按这里的真实 API 接入。

## 1. 启动与模式
- `main.tscn` → `Main.gd _ready()` 顺序：贴图→材质→环境→地面→内城→屋顶→行人→街具→树
  →标线→外城→公交→环城河→信号灯→车流(CityTraffic)→玩家→警局→样车→`_setup_story()`。
- `Main._setup_story()` 创建 `StoryBootstrap`（CanvasLayer, layer=20, PROCESS_MODE_ALWAYS），
  弹模式选择并把整棵树 `paused=true`；选择后恢复。
- 模式差异：自由=原行为（¥1,000,000、出生 (-80,-95)、5 星）；剧情=机场出生、¥2,000、6 星上限、
  `player.story_mode=true`（死亡不扣医疗费，改回检查点锚点）。

## 2. 可复用 API（已验证签名）
| 系统 | 入口 |
|---|---|
| 经济 | `Player.money`、`spend(n)`、`add_money(n)` |
| 武器 | `Player.inventory: Dictionary{id:{mag,ammo}}`、`give_weapon(id)`、`has_weapon(id)`、`add_ammo(id,n)`、`Weapons.get_def/all()` |
| 商店 | `WeaponShop.story_voucher`（剧情领取券，只免一次指定武器）、`_on_buy(id)`、`refresh()` |
| 通缉 | `Player.wanted/wanted_max(默认5,剧情可6)`、`add_wanted(n)`、`_update_wanted_hud()`（星数随上限绘制） |
| 死亡 | `take_damage → _knock_out → _respawn_after_ko`：重生点 `Player.story_spawn`（剧情=检查点锚点） |
| 警局 | `PoliceStation.hostile / on_attacked() / on_heli_taken() / heli / heavy / squads / idle_cops / _launch_squads(msg, hide_idle)` |
| 警察总局 | `PoliceHQ.gd` 三波次（1 车 1 警 → 3 车 12 警 → 武装直升机），与警局互斥 |
| 直升机 | `PlayerHeli.gd`（可驾驶）、`Helicopter.gd`（敌方）；警局楼顶停机坪 `PoliceStation._helipad()` |
| 银行 | `Bank.state / start_robbery() / open_vault() / raise_alarm() / collect_cash(n) / lock_down(bool) / vault_door_pos() / robbery_done`；爆炸入口 `Main.blast_at → Bank.on_blast(pos,radius)`；走进金库自动收 ¥10,000（`_try_collect`） |
| 射击管线 | `Main.trace_shot(origin,dir,exclude)` 遍历 `[police, station, story_enc]` 的 `scan_hit/cop_rids`；命中结算 `Main.shot_cop(dmg,unit,idx)` → `unit.hit_cop(idx,dmg)`。剧情卫兵走同一套 |
| 爆炸 | `Main.blast_at(pos,radius,dmg,car_dmg)`（对行人/载具/警力/story_enc/bank 都生效） |
| 载具 | `Main.drivable_cars / parked_cars / register_parked_car(node,color,police,entry,kind) / nearest_enterable_car(pos,radius)` |
| 交通 | `CityTraffic.gd`：205 节点路网 + A*；`Main.traffic` 条目被炸→dead |
| 小地图 | `Minimap.gd`：`set_story_markers([{x,z,label}])`；`Main.map_landmarks()` 返回枪店/银行/警局 |
| 电话 | `QuestPhone.gd`：`call_ring/call_talk/call_end/call_log`；`NarrativeDirector` 驱动（T 接听/下一句，Esc 结束，5s 自动接听，空闲 T 回放记录） |
| 死亡事件 | `GameEventBus.player_knocked_out` → `MissionManager.on_player_knocked_out`（只记录失败，子目标保留） |

## 3. 剧情模块（本次已落地的文件）
`scripts/story/`：`GameEventBus.gd`(autoload) · `WorldLocationRegistry.gd` · `MissionSaveManager.gd`
· `MissionManager.gd`(任务定义+状态机+动作分发) · `NarrativeDirector.gd` · `StoryBootstrap.gd`
(模式选择/启动/读档/存档快照/调试键) · `StoryWorld.gd`(机场+语义位置+占领目标) ·
`StoryEncounter.gd` · `StoryGuard.gd` · `OccupationTarget.gd`

## 4. 已验证的垂直切片（Alpha 1）
模式选择 → 机场出生 → M00 电话(T 接听/自动) → M01 领取券拿枪 →
M02 三处占领目标（中继/补给/检查站，各 2-3 卫兵）→ CP02 检查点写盘 →
读档恢复（任务/目标/资金/通缉/位置）→ 幂等奖励 → 死亡回锚点不重置子目标。
无头回归脚本 `scripts/_test_story.gd`（已清理，需要时可按 memory 里记录重写）。

## 5. 与计划的偏差
1. 机场做在主场景西侧 (-760,0,0)（计划建议独立场景）——避免切场景管线，性能影响可忽略；
   后续若做海岛再统一处理转场。
2. `ObjectiveTracker` 并入 `MissionManager`（目标计数很简单，单独成文件反而增加跳转）。
3. `PhoneOverlay` 复用右下角 `QuestPhone`（上一轮已做的任务手机）扩展通话视图，未新建 tscn——
   工程全部用代码生成 UI，无 .tscn 资源，保持一致。
4. 任务定义写在 `MissionManager.MISSIONS` 常量里（计划允许 Resource/JSON 二选一）；
   后续任务多了再外置 JSON。

## 6. 下阶段接入点（STORY-06 起按此接）
> **2026-11-13 更新**：STORY-06/07/08（M03–M07）已完成并通过回归，
> 详见 `docs/story_phase_c.md`。下面第 6 节保留为下一批（M08+）的接入点。
- ~~M03 警局攻坚~~ ✅ 已完成：复用 `PoliceStation.on_attacked()`，新增 `PoliceAssault.gd`
  （终端 / 楼顶守卫 / 楼顶占领判定），事件 `police_assault_started` / `police_console_disabled` / `police_roof_secured`
- ~~M04 直升机撤离~~ ✅ 已完成：`PlayerHeli.driving` + 水平离坪 ≥100m，阈值常量在 `PoliceAssault.HELI_EXIT_DIST`
- ~~M05 长官 NPC~~ ✅ 已完成：`CommanderNPC.gd` + `CompanionController.gd` + `NarrativeDirector` 对话面板
- ~~M07 金库~~ ✅ 已完成：`Bank.story_gate` 剧情门闩 + `BankHeist.gd` 资金袋（事务 ID 幂等）
- ~~M08 六星~~ ✅ 已完成：`SiegeAssault.gd`（1–2 架敌机 / 空降缓降 / 两波预算 / 突围区），详见 `docs/story_phase_d.md`
- ~~M09 地区司令~~ ✅ 已完成：`RegionalHQ.gd` + `RegionalCommander.gd` + `RegionalHQBuilding.gd`（外围→终端→楼内清场→二楼唯一 Boss），详见 `docs/story_phase_d.md`
- ~~M10 坦克~~ ✅ 已完成：`PursuitTank.gd` + `TankChase.gd`（路网追击 / 2 秒红圈 / 桥区三段），详见 `docs/story_phase_d.md`
- ~~M11 情报员~~ ✅ 已完成：`IntelContact.gd`（停车场情报站 + 可重放对话），详见 `docs/story_phase_e.md`
- ~~M12 码头/船~~ ✅ 已完成：`DockMission.gd`（复用 River 码头/游艇 + 黑幕短转场 + 岛屿地图模式），详见 `docs/story_phase_e.md`
- ~~M13 岛屿终局~~ ✅ 已完成：`IslandMission.gd` + `FinalLeader.gd`（大门→Boss→证据→撤离→回城），详见 `docs/story_phase_e.md`

> **2026-11-21 状态**：M00–M13 主线全部实现；STORY-14 代码项完成：
> M00 开场演出、模式选择鼠标/键盘、目标实时距离、结局统计面板、解放旗帜、
> 测试存档隔离与性能采样（`docs/story_bench.json`、`docs/story_story14_report.md`）。
> 剩余仅为人工三遍完整通关/录屏确认。
