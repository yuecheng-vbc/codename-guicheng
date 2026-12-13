extends RefCounted
## ---------------------------------------------------------------------------
## VIS-05 植被 LOD 配置（计划 B4）
## ---------------------------------------------------------------------------
## 当前方案：ArrayMesh.generate_lod() —— 渲染器按屏幕覆盖尺寸逐实例自动选择
## 网格细节级，配合 MultiMesh 整城分发，不增加任何节点数（VIS-05 决策记录）。
##
## 计划 B4 的显式 0-25m / 25-80m / >80m 距离分级需要"每树 3 节点"或"空间分块
## MultiMesh"（后者即 F2/VIS-08 的分块工单）。届时：
##   1. 按本文件配置的距离阈值分块构建 3 套 MultiMesh；
##   2. 每块 MultiMeshInstance3D 设 visibility_range_begin/end（含滞回）；
##   3. 本文件的常量即迁移基准，避免参数散落。

const LOD_NEAR_M := 25.0    # 近景：全细节（枝干+叶簇）
const LOD_MID_M := 80.0     # 中景：generate_lod 中级
const LOD_FADE_HYST := 8.0  # 滞回余量：高速移动（直升机）减少 popping（计划 F2）

## 风摆（B4：低幅度、非同步）：留待独立 shader 工单。
## 设计要点（避免踩坑后重推）：
##   - 叶面用 ShaderMaterial 替换 StandardMaterial3D 会失去档位化 PBR 联动
##     （SDFGI/SSR 与自定义 shader 的 GI 采样需手写），需独立 benchmark；
##   - 非同步相位 = 顶点色 alpha 或实例 ID 作相位种子；
##   - 幅度 ≤ 0.06m，频率 0.8~1.4Hz，仅冠层顶点（按顶点色权重）。

static func apply_lod_config(mesh: ArrayMesh) -> void:
	if mesh == null:
		return
	if mesh.has_method("generate_lod"):
		mesh.generate_lod(0.0)   # 由渲染器按屏幕尺寸自动分级
