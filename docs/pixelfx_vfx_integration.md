# pixelfx 特效接入指南（2026-12-05 固化）

> 本文档是一份"交接说明"：新对话的 AI（或人）读完后即可继续按约定给游戏接特效，无需重新摸索。
> 上游项目：[winkidney/pixelfx-godot](https://github.com/winkidney/pixelfx-godot)（patch-gg/pixelfx 的 Godot 移植，244 个纯代码像素特效，已逐帧与 JS 原版对齐）。

## 一、现状

| 资产 | 位置 | 说明 |
|---|---|---|
| 特效浏览器（独立工程） | `D:\pixelfx-library` | Godot 4.7 工程，F5 浏览全部 244 个特效，可调色/换种子/翻转/演出模式，可复制调用代码 |
| 插件本体 | `D:\game-01\addons\pixelfx` | 从浏览器工程复制，已在 `project.godot` `[editor_plugins]` 启用 |
| 映射表 | `D:\game-01\data\skill_vfx.json` | 技能 → 特效的全部可调参数 |
| 接入层 | `D:\game-01\scripts\battle\skill_vfx.gd`（class `SkillVfx`） | 唯一播放口；插件被移除时全部静默跳过（`load()` 判空） |
| 目检工具 | `D:\game-01\tools\render_vfx_check.gd` | 无头渲染特效关键帧 + 参考框到 `_vfx_check/`，用于校准 |

**已接入的映射**（2026-12-05）：

- `attack_basic`：普攻剑光 `melee/sword-slash`（scale 0.8、lead 0.06、offset [-26,27]、z 2），**策士（class_id=`tactician`）不出**；
  接入点在 `combat_resolver.gd` 三处：普攻正手、护卫突进（`_guard_announce_and_dash`）、反击（`strike_at_impact` 内，该函数全部调用点都是普攻反击，技能走 `strike()` 不误伤）。

## 二、工作约定（用户与 AI 的协作格式）

用户按 **【技能名 类别-特效名】** 给映射（如"火计 fire-fireball"），AI 执行：

1. **选特效**：在 `D:\pixelfx-library` 浏览器里确认效果（或查 `addons/pixelfx/fx/registry.gd` 元数据：时长/尺寸/原点/是否有演出时序）；
2. **定时序**：演出类特效用 `PixelFxAct2D.timing(id)` 读 windup / hits(t, freeze) / recovery，触敌帧对齐游戏命中帧；
3. **校准位置**：改 `tools/render_vfx_check.gd` 或仿照它无头渲染关键帧（红框=32px 受击者站位于特效原点），
   `Godot_v4.7.2-stable_win64.exe --headless --path D:\game-01 --script res://tools/render_vfx_check.gd`，目检后把 offset 写进映射表；
4. **接入**：普攻类挂 `combat_resolver` 对应编排点；技能类挂 `skill_executor` 的伤害/释放时点（伤害走 `resolver.strike()`，演出先出手后结算走 `strike_at_impact`）；
5. **验证**：`--headless --import` 全量编译（项目把 INFERENCE_ON_VARIANT 等警告视为错误，**禁止 `var x := variant_value`**，用显式类型或 `var x: Variant =`）。

## 三、映射表字段（data/skill_vfx.json）

```json
"attack_basic": {
  "effect": "melee/sword-slash",   // pixelfx 特效 id（类别/名字）
  "scale": 0.8,                    // 整体缩放
  "lead": 0.06,                    // 特效时间轴上的触敌时刻(s)：出手时调度，命中帧-lead 启动
  "offset": [-26, 27],             // 画布像素偏移（×scale 换算），校准特效与受击者站位
  "z_index": 2,                    // 渲染层（血条组 z=1，特效盖其上）
  "exclude_classes": ["tactician"] // 不播该特效的职业 class_id 列表
}
```

可选还有 `speed_scale`（播放速度）、`palette_preset`（换色：fire/ice/poison/holy/arcane/shadow/gold/neon 等）。

## 四、时序对齐原理（为什么能对上）

游戏已有统一"命中帧"口径：`unit.action_impact_time("attack")` = 攻击动画时长 × 0.45（动画缺失回退程序化曲线）。
普攻编排是"先出手后结算"：`play_action("attack")` → 等命中帧 → `strike()` 统一结算（掉血/白闪/飘字/顿帧震屏）。
特效在 `play_action` 同刻按 `命中帧 − lead` 调度，触敌帧即 `strike()` 结算瞬间——天然与白闪/顿帧同拍，三条路径（正手/护卫/反击）一致。

## 五、导出注意事项

- `export_presets.cfg` 目前不存在；创建导出预设时，在 **Filters to exclude files/folders** 加 `addons/pixelfx/*`，插件不进包体；
- 备选方案：用编辑器菜单 Project > Tools > *pixelfx: Bake selected PixelFx2D to SpriteFrames* 把用到的特效烘焙成精灵表，只带 PNG。

## 六、新对话开场白（复制即可）

> 读 D:\game-01\docs\pixelfx_vfx_integration.md，继续按约定接特效。本次映射：【技能名 类别-特效名】……

Godot 可执行文件：`C:\Users\10433\Desktop\Godot_v4.7.2-stable_win64.exe`（不在 PATH）。
