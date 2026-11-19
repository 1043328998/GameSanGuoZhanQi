# 04 技能效果与 Buff 系统

> 两个阶段都是重构出来的（从硬编码 if-else 到 effects 列表 + 注册表）。本篇是终态规格，新实现直接从终态起步。

---

## 一、技能系统：effects 有序效果列表 + 函数注册表

### 1. 数据 schema（skills.json）

```json
{ "id": "fireball", "name": "火球术", "type": "active",
  "target": "unit_enemy", "range": 2, "cooldown": 2, "mp_cost": 3,
  "effects": [ { "func": "damage", "power": 7 } ],
  "desc": "射程2的单体法术，造成 atk+7-防御 的伤害" }
```

- `target`（合法值由 executor.VALID_TARGETS 定义）：`unit_enemy` 敌方单体 / `unit_ally` 友方单体 / `self` 自身中心 / `unit_enemy_cell` 以敌单位为面积中心（逐格判定）/ `cell_ground` 空地落点 / `cell_empty`
- `effects`：**有序 = 时点语义**——首条释放前执行，主效果之后 = 释放后执行。例：先 `apply_buff`（蓄力）再 `damage`，或先伤害再挂战后 debuff
- `type`: active=主动（走注册表）/ passive=被动（不走注册表，在 unit._apply_passives）

### 2. 效果函数注册表（skill_executor）

已注册 func（扩展 = `_init` 注册 Callable + 实现 `fx(ctx, params)` + validate_skill 补参数校验）：

> **新效果接入检查清单（2026-11-19 dash_strike 事故补）**——只注册结算 = 半成品，以下管线**逐项同改**，缺一不可：
> 1. **面积出口**：`targeting.area_cells_of` 能算出本效果的面积集（新形状 = 注册面积函数 + 注册表一行；路径类效果如 dash_strike 映射到等价 line/reach）
> 2. **伤害预览**：`executor.preview_aoe_damage` / `preview_damage` 的 func 白名单含本效果（量化参数同构才准并）
> 3. **命中队伍口径**：`main._aoe_bar_preview` 的命中集过滤含本效果的敌/我/全量语义（如 friendly_fire / dash_strike 不分敌我 = 面积集内全部单位）
> 4. **方向技识别**：方向性自身技同步 `targeting.is_directional_skill`
>
> 事故实录：dash_strike 只做了注册表 + 方向识别，预览三件套全漏 → 玩家侧无范围预告、无伤害预告；
> 且 `Rules.unit_at` 形参 `Array[Unit]` 遇无类型实数组运行时直接中断调用方（Rules 单位数组形参已全部放宽为 `Array`，只读遍历不设类型门槛）。

| func | 参数 | 语义 |
|---|---|---|
| damage | power, counter(缺省 true) | 单体伤害 + 照常反击链 |
| aoe_damage | power, area(缺省 cross) | 面积伤害，不反击不伤友军 |
| heal | power | 治疗友方（含自己） |
| apply_buff | buff(buffs.json id), to(self/target/aoe_victims) | 施加 buff |

### 3. 三同原则（本系统的设计红线）
**结算、预估面板、AI 评估同走 skill_executor 一处**。AI 的伤害预估调 `executor.preview_damage`，预估面板同函数——新技能写一次，三处自动一致。
`skill_executor` 同时是启动时 schema 校验器：未知 target/func、缺 power/buff/to 即 push_error——**配错的表不会静默进运行时**。

### 4. 被动技能
```json
{ "id": "meditation", "name": "冥想", "type": "passive",
  "effects": [{ "kind": "mp_regen", "value": 2 }] }
```
`kind`: `stat_boost`（需配 stat: atk/def/technique）/ `mp_regen`；扩展新 kind 在 `unit._apply_passives` 的 match 加分支。
被动生效位置 = 属性加载优先级链的最后（见 07 单位生成）。

---

## 二、Buff 系统：修正层模式

### 1. 数据 schema（buffs.json）

```json
{ "id": "armor_break", "name": "破甲", "duration": 1, "debuff": true,
  "stack": "replace", "modifiers": [ { "stat": "def", "op": "add", "value": -2 } ],
  "desc": "防御-2" }
```
- `duration ≥ 1`；`stack` 三规则：`replace` 同 id 覆盖 / `refresh` 保留首次实例、重置剩余回合 / `stack` 并存至 `max_stack`
- `modifier = {stat, op(add/mul), value}`；启动时 `executor.validate_buff` 全表校验

### 2. 修正层（核心红线）

```
eff_atk() = (基础值 + Σ add 修正) × Π mul 修正
```
- **buff 从不改写基础值**——到期无需回减，无"漏回减"类 bug 的生存空间
- 战斗公式 / AI 评估 / 面板展示一律经 eff_* 读取（配 grep 级检查：旧引用归零）
- add 先加、mul 后乘的顺序写死在 eff_* 里，数据层不可配（可配 = 可读性灾难）

### 3. 施加与叠加（unit.add_buff）

| 规则 | 行为 | 备注 |
|---|---|---|
| replace | 同 id 旧实例被新实例覆盖 | 来源随之更新 |
| refresh | 保留首次实例，剩余回合重置 | **来源保持首次施加者** |
| stack | 并存实例至 max_stack 上限 | 达到上限后按实现定义（建议丢弃新实例+重置最早者回合） |

### 4. 衰减边界

`tick_buffs()` 与技能冷却 −1 **同一处、同一边界**调用：敌方回合开始衰减敌方 buff，玩家回合开始衰减玩家 buff，归零移除。
两个计时器分开管理 = 边界 bug 温床（"buff 比冷却早一回合掉"这类）。

### 5. 存档

只序列化 `{id, remaining, source}`——修正数值读档时经 buff_defs 现查重建；**未知 id 跳过不阻断读档**（数据表后续删条目不杀死旧存档）。

---

## 三、新技能/Buff 落地五步走

1. `data/skills.json`（或 buffs.json）加条目
2. 跑 `tools/sync_catalogs.py` 同步编辑器目录（勿手改生成区）
3. 关卡 JSON 给单位配 skills
4. headless 验证（启动 schema 校验会拦配错的表）；改判定语义跑 test_rules，改 effects 跑 test_buffs
5. F5 试玩确认手感；新效果类型补 test_buffs 断言

## 四、已知增量（二期清单，设计已定）

- 单位头顶常驻 buff 指示行 + 施加/到期飘字（vfx 层纯视觉）
- 预估面板卡片 buff 行
- dispel 净化类效果（executor 加一个 func）
- 属性修正范围扩展（speed 系曾存在后随命中博弈移除——教训：**给未来留的可扩展性要么马上接，要么删掉**，半成品字段会被误用）
