# HD2D M3 落档：单位法线（2026-12-07 完成）

> 阶段目标：用占位图跑通单位法线整条管线（静态 + 动画两条路径），正式美术到位后只换源图。
> 依据：《HD2D实施路线图.md》M3、《HD2D底层设计.md》§3.4。

## 做了什么

### 1. 接线（零规则层改动）

| 文件 | 改动 |
|---|---|
| `scripts/unit.gd` | 加 `hd2d: HD2DService` 字段；新增 `_apply_hd2d()` 统一出口；三处挂钩：静态贴图刷新末尾、`_build_visuals()` 末尾、动画换向 `_refresh_anim_direction()` 末尾 |
| `scripts/main.gd` | `_spawn_unit` 在 `icon_db` 旁注入 `u.hd2d = hd2d`（`add_child` 前） |
| `scripts/hd2d/hd2d_service.gd` | `apply()` 参数 `Sprite2D` → `CanvasItem`（Godot 4 里 `AnimatedSprite2D` 与 `Sprite2D` 是兄弟类，同为 `CanvasItem`）；改幂等：已是本 shader 则只换 normal_map 参数 |
| `data/hd2d.json` | `layers.characters` → `true` |

### 2. 关键技术裁定

- **UV 实测**（`_uv_probe`）：AtlasTexture 切帧后 shader 的 `UV` 是**整条带坐标**（4 帧中心 0.129/0.380/0.627/0.878），非帧内局部坐标 → 整条法线图谱天然逐帧对齐，**零逐帧同步**。设计文档 §3.4 推荐方案成立。
- **多条带换图**：动画有 idle/move/attack/cast/hit/death × 4 方向，各是独立条带 → 切动画时由 `_refresh_anim_direction()` 末尾的 `_apply_hd2d()` 重调幂等 `apply()` 换 normal_map（零材质分配）。
- **源图路径反推**：静态层取 `_sprite.texture.resource_path`；动画层取当前帧 `AtlasTexture.atlas.resource_path`（`AnimatedSprite2D` 帧是运行时 AtlasTexture，`resource_path` 为空，必须取 atlas）。**零重复回退链**。
- **注入时序**：工厂 `restore_facing` 抢在 `add_child` 前建 sprite，那时 hd2d 未注入 → `_build_visuals()` 末尾补挂一次覆盖此缺口。

## 验证结果

| 验证项 | 结果 |
|---|---|
| 极端红光实验（m3_red.png） | 单位泛红、HP 条/职业图标/UI 保持原色 → mask 隔离有效 |
| 单位材质挂载统计 | 5/5 单位挂上 `light_mask=2` 材质 |
| **A/B 差异热力图**（冻结单位 + 摘除材质） | 发亮区域精确落在 5 个人形轮廓，背景/格线/UI/HP 条/底图全黑 → 单位层独立受光，零污染 |
| 动画条带换图（合成 idle/attack 条带实测） | idle→idle 法线图、attack→attack 法线图，切条带自动换图，mask=2 |
| 法线管线覆盖新条带 | 批量扫描识别 `_hd2d_probe`，自动生成 2 张条带法线图（测试后已清理） |
| 关光照回退 | `layers.characters=false` → UI/HP 条区域逐像素零差异；坏配置启动不崩 |
| headless | 退出码 0，无脚本错误 |
| 规则/交互测试 | test_rules 65 绿 / test_action_flow 91 绿 |
| 法线红线自检 | 口径 8/8 一致，46 张配对完整 |

## 踩坑

1. **`AnimatedSprite2D` 不是 `Sprite2D` 子类**：Godot 4 里二者是兄弟类（同继承 `Node2D`），`apply()` 签名必须放宽到 `CanvasItem`。
2. **`quit()` 后脚本继续**：临时验证脚本里 `quit()` 不立即返回（M2 已记录）。
3. **UV 直觉陷阱**：AtlasTexture 切帧后 UV 是整图坐标不是帧内坐标——实测才敢定方案，凭直觉写 region 偏移会全错。
4. **字体 FAIL 与本项目无关**：验收期间 `run_game --check` 出现 `FusionPixel-12.ttf` 缺失，是并行工作区的字体切换（`data/fonts.json` 仍引用旧字体、subset 目录正在被替换、新增 OFL 许可文件），非 M3 引入，未擅自修改。

## 产物清单

- 对比图：`_poc_out/m3_unit_on.png`、`m3_unit_off.png`、`m3_red.png`、`m3_ab_A.png`、`m3_ab_B.png`、`m3_ab_diff.png`（差异热力图铁证）
- 代码：`scripts/unit.gd`、`scripts/main.gd`、`scripts/hd2d/hd2d_service.gd`、`data/hd2d.json`
- 临时验证资产与脚本全部已清理。

## 下一步

M4（氛围层：视差/前景遮挡/后处理，PC/Web 分级）——前置是先测 Web 兼容性。
