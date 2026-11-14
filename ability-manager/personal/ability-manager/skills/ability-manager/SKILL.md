---
name: ability-manager
description: 管理游戏角色的天赋、技能、Buff 配置（JSON 数据仓库、图标资源、参数、校验、统计、导出）。当用户要新建/修改/查看/校验/导出天赋、技能、增益或减益效果配置时使用。
---

# 角色能力管理器

用统一的 JSON 数据仓库管理游戏里的**天赋（talent）、技能（skill）、Buff（buff，含增益/减益）**配置，覆盖：条目增删改查、参数管理、图标资源、合法性校验、分类统计、批量导入导出。

## 何时使用

- 用户要新建、修改、删除、查看某个天赋 / 技能 / Buff
- 用户要给能力配图标（本地图片、URL 或 emoji）
- 用户要检查配置有没有问题（缺字段、id 重复、图标丢失等）
- 用户要统计能力数量、分类分布，或导出成报告 / 表格 / JSON

## 数据仓库

仓库默认在**当前工作区的 `./ability-db/`**（用户项目内），可用 `--db <目录>` 或环境变量 `ABILITY_DB` 指定别的位置。一个项目一个仓库，不要乱放：

```
ability-db/
  talents.json    # 天赋数组
  skills.json     # 技能数组
  buffs.json      # Buff 数组
  icons/          # 本地图标统一放这里
```

**每次操作前先确认仓库位置**：用户在某个游戏项目里工作时，仓库应建在那个项目目录下。找不到就问用户，不要猜。

## Godot 项目对接

工作区根目录存在 `project.godot` 时，按 Godot 项目处理：

- 仓库就建在 Godot 项目根（`./ability-db`），这样配置能随项目走版本管理，也能被游戏运行时直接读取。
- 给游戏侧交付配置时优先 `export --format json`，产出单个 `ability-db-export.json`，放项目里任意位置（建议 `res://data/`）。
- 用户在 Godot 里读取的 GDScript 参考实现（存疑时给出即可）：

```gdscript
func load_abilities() -> Dictionary:
    var f := FileAccess.open("res://data/ability-db-export.json", FileAccess.READ)
    if f == null:
        return {}
    var data: Variant = JSON.parse_string(f.get_as_text())
    return data if data is Dictionary else {}
```

- Godot 编辑器内插件（EditorPlugin / 工具脚本）属于游戏工程代码，不在本 skill 范围；用户提出要时另行开发。

## 命令速查

脚本：`scripts/ability_db.py`（与本 SKILL.md 同目录），一律用 `python3` 调用，`--db` 是全局参数放在子命令前。

| 操作 | 命令 |
|---|---|
| 初始化仓库 | `python3 scripts/ability_db.py --db <目录> init` |
| 列出 | `... list <talent\|skill\|buff> [--category X] [--status X] [--json]` |
| 查看单条 | `... get <类型> <id> [--json]` |
| 新建 | `... add <类型> --id <id> --name <名称> [--description ..] [--category ..] [--rarity ..] [--icon ..] [--status ..] [--param k=v ...] [--tag ..]` |
| 修改 | `... update <类型> <id> [--name ..] [--param k=v] [--remove-param k] [--tag ..] [--remove-tag ..] ...` |
| 删除 | `... remove <类型> <id>` |
| 设置图标 | `... set-icon <类型> <id> <本地文件\|URL\|emoji>` |
| 校验 | `... validate`（退出码非 0 即存在错误） |
| 统计 | `... stats [--json]` |
| 导出 | `... export [--format md\|json\|csv] [--out <路径>]` |
| 导入 | `... import <file.json> [--overwrite]` |

类型参数接受中英文：`talent`/`天赋`、`skill`/`技能`、`buff`/`增益`/`减益`。

## 条目字段规范

```json
{
  "id": "fireball",
  "name": "火球术",
  "description": "发射一颗火球",
  "category": "攻击",
  "rarity": "稀有",
  "icon": "icons/fireball.png",
  "params": { "damage": 55, "cooldown": 3, "mpCost": 20 },
  "tags": ["法术", "远程"],
  "status": "enabled",
  "createdAt": "...", "updatedAt": "..."
}
```

规则：

- **id**：必填，小写字母/数字/短横线（如 `fireball`、`warrior-talent-1`），同类内唯一；新增时若用户没给 id，按名称转 kebab-case 生成并告知用户。
- **status**：`draft`（草稿，新建默认）/ `enabled`（启用）/ `disabled`（禁用）。
- **params**：自由键值（数字/字符串/布尔），是游戏数值参数（伤害、冷却、耗蓝、持续时长等）的存放处；建议值保持标量，不要嵌套对象。
- **icon**：本地相对路径（推荐放 `icons/` 下）、http(s) URL，或单个 emoji（如 `🔥`）。

## 图标资源

- 用户给本地图片 → 用 `set-icon`：脚本会把图片复制进 `<仓库>/icons/` 并自动写好相对路径。
- 用户给 URL 或想要 emoji → `set-icon` 直接记录；`add`/`update` 的 `--icon` 也可以直接写。
- 需要 AI 生成图标时：用图像生成能力出图存到工作区，再 `set-icon` 收录进仓库。
- 校验会把「图标路径指向不存在的文件」列为警告；`stats` 会统计缺图标的条目数。

## 工作流

1. **首次使用**：确认/询问仓库位置 → `init` → 告知用户仓库结构。可参考本 skill 的 `examples/sample-db/` 示例数据（`import` 或直接复制可快速上手）。
2. **改配置前**：先 `list` / `get` 看现状；**删除条目必须先向用户确认**；批量改动前建议先把仓库目录复制一份备份。
3. **每次增改后**跑 `validate`，有错误先修再交付；警告（缺图标等）如实转告用户。
4. **交付结果用中文整理**：改了什么、当前状态、有无警告。
5. **导出交付物放当前工作区**：`export --format md` 出报告，`csv` 出三表（可用 Excel 打开），`json` 可用于程序或再导入。

## 注意

- `import` 只迁移 JSON 数据，**不搬图标文件**；跨目录迁移仓库时请连同 `icons/` 目录一起复制。
- `--param` 的值按 JSON 解析（`50`→数字、`true`→布尔、`"文本"`→字符串）。
- 所有写操作都会刷新条目的 `updatedAt`。
- 脚本只依赖 Python 标准库，直接可用。
