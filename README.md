# 代号：归城

单机 3D 开放城市动作游戏，使用 Godot 4.7 与 GDScript 开发。城市布局、车辆与枪械模型、贴图均由代码在运行时生成，音效与剧情配音由脚本离线合成后随仓库提供，除一个角色模型外不依赖外部美术资源。

游戏有自由沙盒与 14 关主线两种模式。

## 故事

城市已被占领军接管，每一条主干道都在他们的监控之下。

一名特工降落在机场，接到加密频道的来电。对方自称「长官」，却先要确认电话这头是不是他要找的人，只交代三件事：去旧城区的军火商店取枪，打掉滨河绿带上的通信中继、补给点和检查站，然后拿下治安总署。楼顶停着一架直升机，那是撤离用的。

老城区军火商店的后巷，长官用一句话验证了身份：

> 归途未绝，城门终开。

下一站是银行金库。火箭筒炸开库门的同时也惊动了整座城，六星围剿随即压上来；突围到城南外环拔掉地区指挥部，他们的指挥链断了一半，装甲单位紧跟着出动。那台坦克打不穿，唯一的活路是往南桥跑，过了桥它就不敢再追。

整座城的追兵都被引了出来，线索也随之浮出水面：占领军最高层躲在私人岛上。夺下码头，沿航道出港，在别墅里拿到指挥链证据——归城行动，才算真正完成。

## 截图

| 城市俯瞰：内城 168m，外城延伸至 568m | 白天街景 |
|---|---|
| ![城市俯瞰](docs/screenshots/01_city_overview.jpg) | ![白天街景](docs/screenshots/02_street_day.jpg) |

| 黄昏：低角度暖光打在玻璃幕墙上 | 入夜：路灯与车灯统一点亮 |
|---|---|
| ![黄昏](docs/screenshots/03_dusk_city.jpg) | ![夜景](docs/screenshots/04_night.jpg) |

| 雨夜街道：降雨粒子与湿润路面 | 机场停机坪：四架可驾驶飞机 |
|---|---|
| ![雨夜](docs/screenshots/05_rain_night.jpg) | ![机场](docs/screenshots/06_airport_dusk.jpg) |

| 直升机：机炮与锁定 | 第三人称角色与骨骼挂枪 |
|---|---|
| ![直升机](docs/screenshots/07_helicopter.jpg) | ![角色](docs/screenshots/08_character_tps.jpg) |

| 城市银行：金库突袭 | 码头：登船前的加密来电 |
|---|---|
| ![银行](docs/screenshots/09_bank_raid.jpg) | ![码头](docs/screenshots/10_dock.jpg) |

| 护城河与跨河大桥 | 坦克追猎：桥梁撤离 |
|---|---|
| ![桥](docs/screenshots/11_river_bridge.jpg) | ![坦克](docs/screenshots/12_tank_chase.jpg) |

## 运行

需要 Godot 4.7 stable 标准版（不需要 .NET / C# 版本）。

1. 打开 Godot，在项目管理器中选择「导入」，指向本目录的 `project.godot`；
2. 编辑器内按 F5 运行。首次打开会生成 `.godot` 导入缓存，等待导入完成即可。

导出 Windows 可执行文件：`export_presets.cfg` 已包含 Windows Desktop 预设，产物写入 `build/`（不入库）。

## 操作

| 按键 | 作用 |
|---|---|
| W A S D / 鼠标 | 移动 / 视角 |
| Shift / 空格 | 疾跑 / 跳跃 |
| C | 第一、第三人称切换 |
| F | 上车、下车（车内 W / S 油门刹车，A / D 转向，H 喇叭） |
| V | 飞行模式（Space 上升，Ctrl 下降） |
| 鼠标左键 / 右键 / R | 射击 / 开镜 / 换弹 |
| 1–9 / X | 切换武器 / 收枪 |
| E | 商店购买、剧情交互 |
| M | 全城地图 |
| N / B | 切换时段 / 切换晴雨 |
| F1–F4 | 画质档位 |
| Esc | 释放鼠标、暂停 |

死亡、通缉与出警规则见 [docs/操作说明.md](docs/操作说明.md)。

## 项目结构

```
main.tscn              主场景，仅挂一个 Node3D 与 Main.gd
project.godot          工程配置（autoload: GameEventBus）
export_presets.cfg     Windows 导出预设
scripts/               游戏逻辑，66 个脚本，约 34,000 行
  Main.gd              城市生成、全局调度、通缉、载具派发
  Player.gd            玩家控制器：步行、驾驶、飞行、射击、HUD
  Car.gd               车辆物理（标量速度 + 世界矢量冲量）
  CityTraffic.gd       路网与 AI 车流
  Weapons.gd           武器数据表与枪模生成
  story/               主线剧情：任务、对话、演出、触发区（28 个脚本）
  visual/              材质库、屋顶细节、树木生成、植被 LOD
tests/                 无头回归测试，51 个脚本
tools/                 配音生成（voice）、城市布局指纹自检（godot）
assets/models/         角色模型 Soldier.glb
audio/                 合成音效与剧情配音
docs/                  操作说明、台词全文、剧情审计、截图、技术汇报
design_docs/           需求与策划文档
技术文档.md             架构、渲染、物理、AI、性能工程
```

## 文档

| 文件 | 内容 |
|---|---|
| [技术文档.md](技术文档.md) | 架构总览、渲染与画质、程序化生成、载具物理、AI、性能、技术债 |
| [docs/操作说明.md](docs/操作说明.md) | 完整按键、死亡与通缉规则 |
| [docs/持枪系统汇报.md](docs/持枪系统汇报.md) | 第一、第三人称持枪系统的改造记录 |
| [docs/story_audit.md](docs/story_audit.md) | 剧情系统接入点与可复用 API 清单 |
| [docs/voice_lines.json](docs/voice_lines.json) | 全部剧情台词 |
| [design_docs/](design_docs/) | 需求、主线剧情开发计划、画质升级计划 |

## 测试

51 个无头测试，覆盖车辆碰撞的动量守恒、载具引用生命周期、路网寻路、剧情全流程（CP00–CP13）、警力调度与命中判定。

```bash
godot --headless --path . --script res://tests/_test_car_momentum.gd
godot --headless --path . --script res://tests/_test_story_full.gd
```

整项目编译与启动自检：

```bash
godot --headless --path . --import          # 首次需要，生成导入缓存
godot --headless --path . --quit-after 200  # 输出中没有 SCRIPT ERROR / Parse Error 即为通过
```

## 已知限制

- 全城静态几何共用一个 `StaticBody3D`（约 1700 个碰撞形状），改动地形后需重建该物理体。
- 车流沿路网折线行驶，不含变道与超车，属于简化交通模型。
- 外城建筑为 MultiMesh 合批低模，近距离细节有限。

其余问题与设计取舍见 `技术文档.md` 第 12 节。

## 作者

yuecheng

## 许可

本仓库尚未指定开源许可证。公开分发前请补充 `LICENSE`（MIT 或 Apache-2.0），并确认 `assets/models/Soldier.glb` 的原始授权允许再分发。

© 2026 yuecheng
