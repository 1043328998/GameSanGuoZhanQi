---
name: ability
description: 角色能力管理：新建/修改/查看/删除/校验/导出天赋、技能、Buff 配置
---

用户请求（原样）：$ARGUMENTS

请按本插件 `skills/ability-manager/SKILL.md` 的流程处理上面的能力管理请求：

1. 确认数据仓库位置：当前目录（或用户项目根）下的 `./ability-db`，不在则 `init` 初始化。
2. 用 `python3 skills/ability-manager/scripts/ability_db.py` 执行相应操作，类型参数支持中英文（天赋/技能/buff）。
3. 增改之后跑 `validate`，有错误先修复；警告如实转告用户。
4. 删除条目前必须先向用户确认。
5. 结果用中文简要整理：改了什么、当前状态、有无警告。
