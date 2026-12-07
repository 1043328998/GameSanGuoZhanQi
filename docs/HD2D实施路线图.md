# HD2D 实施路线图

> 前提：POC 已验证可行，底层与工具链设计已出（《HD2D底层设计.md》《HD2D工具链设计.md》）。
> 原则：每个阶段单独可验证、可回退，跑完不破坏现有 24 套件基线。
> 当前美术全是临时占位，因此**前四阶段完全不需要等正式美术**。

---

## M0 · POC（✅ 已完成 2026-12-07）

- 法线图生成器 + shader + 对比截图，验证底图光照可行
- 产出：`tools/gen_normal_maps.gd`、`scripts/hd2d/normal_lit.gdshader`、`_poc_out/*.png`
- 验证：headless 0 / --check 0 / test_rules 65 绿 / test_action_flow 91 绿

## M1 · 配置与装配器骨架（✅ 已完成 2026-12-07）

**做什么**（按《HD2D底层设计.md》）：
1. 新建 `data/hd2d.json`（光向/强度/色温/各层开关）
2. 新建 `scripts/system/hd2d_config.gd`（配置读取 + 安全回退）
3. 新建 `scripts/hd2d/hd2d_service.gd`（统一装配器：一张光源 + `apply()` 挂材质）
4. 新建 `scripts/hd2d/normal_map.gd`（`path_for()` 命名契约唯一实现，注入/生成/校验共用）
5. 只接 `grid_board.gd._bg_sprite` 一处（底图开光照）

**验收**（实际结果见《HD2D_M1落档.md》）：
- 开关光照 → 战场底图受光（克制效果，极端红光实验确认可见）
- `layers.maps=false` 时画面与今天逐像素一致
- headless 0 / --check 0 / 对比图目检 / 相关测试全绿
- **踩坑**：DirectionalLight2D 默认照亮全场，已用 `light_mask=2` 隔离单位/UI；截图必须走正式 debug 接口

## M2 · 工具链与校验（✅ 已完成 2026-12-07）

**做什么**（按《HD2D工具链设计.md》）：
1. `gen_normal_maps.gd` 加批量 + 增量模式
2. `tools/gen_normals_batch.py` 分发脚本
3. `sync_catalogs.py` 加法线图配对红线（反向验证过）
4. `make_placeholder_art.py --normals` 占位图产平法线

**验收**（实际结果见《HD2D_M2落档.md》）：
- 全量生成覆盖 5 张地图 + 13 张 tile（+28 角色）
- 故意删一张法线图 → `--check` 报错 → 补回 → 通过
- 跑占位图生成 → 法线图同步产出（`--normals` 平法线）
- headless 0 / --check 0 / 测试全绿 / M2 前后截图逐像素一致
- **跨语言契约**：Godot `--emit-contract` 导出测试向量，Python 镜像逐条自检，杜绝口径漂移

## M3 · 单位法线（✅ 已完成 2026-12-07，占位图跑通）

**做什么**：单位序列帧逐帧法线（推荐整条法线条带 + 同一 UV 采样方案，零逐帧同步）
**决策变更**（2026-12-07）：原定"等正式角色图"，现拍板**现在用占位图跑通管线**——占位图也能生成平法线，先把装配/回退/校验链路打通，正式图到位后只换源图
**验收**（实际结果见《HD2D_M3落档.md》）：
- 静态 + 动画两条路径都接线；UV 实测确认整条带坐标（零逐帧同步）
- 极端红光 + A/B 差异热力图：5/5 单位受光、UI/HP 条/底图零污染
- 合成条带验证切动作自动换法线图；关光照逐像素一致；测试全绿
- **踩坑**：`AnimatedSprite2D` 非 `Sprite2D` 子类（同为 CanvasItem）；apply 改幂等换图

## M4 · 氛围层（✅ 已完成 2026-12-08）

**做什么**：三层视差、前景遮挡、辉光/景深/色调分级，PC/Web 分级
**前置**：必须先测 Web 兼容性（当前 `gl_compatibility` 后端），确认后处理上限再动手
**验收**（实际结果见《HD2D_M4落档.md》）：
- Web 兼容性实测：GLES3 后端光照 + mask 隔离完整可用（极端红光铁证）
- 落地色调分级 + 暗角（标准 alpha 混合，CanvasLayer layer=0，UI 零污染）
- Web 默认禁后处理、PC 开；可开关回退，中心区几乎不变
- PC/Web 双端截图 + 测试全绿
- **踩坑**：`hint_screen_texture` HDR 泛白、`blend_mul` 行为异常、fragment 禁用 return、debug 截图截不到 CanvasLayer 罩色层
- **未做**：视差/前景遮挡（依赖正式美术）；辉光（亮底图易过曝，放弃，若重做需 RenderTarget）

---

## 建议的执行顺序

```
M1（✅完成） ─┬─→ M3（✅完成，单位法线占位图跑通）
              └─→ M2（✅完成）
                    ↓
                  M4（✅完成，氛围层+Web分级）
```

**M0/M1/M2/M3/M4 全部完成。** 后续视差/前景遮挡依赖正式美术；辉光若重做需换 RenderTarget 方案。

## 每阶段共同纪律

- 动什么跑什么：改判定→test_rules；改交互→test_action_flow；改光照装配→对比图目检
- 全量基线 24 套件 FAIL=0
- 按主题分批 git 提交（中文 conventional 前缀）
- 完成阶段后更新《项目进度.md》与本路线图状态

## 待拍板项（2026-12-07 已全部拍板）
1. ~~正式图超采样倍率~~ → **2×（128px/格）**，已写入 `hd2d.json.density_contract`
2. ~~Web 后处理策略~~ → **保留光照、禁阴影、禁后处理**，已落 `web_fallback` + `HD2DConfig`
3. ~~单位法线时机~~ → **现在用占位图跑通，M3 提前**（不等正式角色图）

