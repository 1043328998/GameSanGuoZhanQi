# 序幕之战

　　一句话：中国古代题材的回合制战棋策略游戏（PC 平台，Godot 4.7）。设计文档从 docs 读。
　　跟我说话一律用中文。

## 名称

- 标题/代号：《序幕之战》；工程目录 `D:\game-01`（Godot 4.7.2 · GDScript · 只做中文）
- 本文件定位：开工第一层索引，每次新会话先读；重约定、验证命令、拍板记录不在这里展开，全在 docs 引用里。

## 目录

- `run-game.bat` — 统一自检入口（调 tools/run_game.py）：`--check` / `--simulate` / `--shot` / `--debug-api`
- `scenes/` — Godot 场景；`scripts/` — 全部 GDScript 源码
- `data/` — 全部数值与配置 JSON（角色、兵种、技能特效、关卡、对话、文案 texts.json 等）
- `ability-db/` — 技能/增益/天赋数据 JSON；`assets/` — 运行时资源（立绘、头像、地图块、UI 图集、字体等）
- `addons/` — 编辑器插件，**不进发行版**；`tools/` — 稳定流程脚本（一次性诊断归 `tools/debug/`）
- `.agents/skills/` — 项目级技能（如 `godot-pc-export`）；`docs/` — 设计真相与专题方案
- 导出产物一律生成到**项目目录外**（PC：`../Game-序幕之战-pc/`），不手改

## 代码组织

- 改数值只改 `data/*.json` 与 `ability-db/*.json`，代码零硬编码；界面文案走 `data/texts.json`；通用系统只在 `scripts/system/` 一份
- 逻辑与画面分家：纯规则可无渲染运行，界面层只读状态、派发输入
- 自检：`python tools/run_game.py --check`；单测：`godot --headless --path . --script scripts/tests/test_<name>.gd`
- 硬约定 15 条全文 + 验证命令 + 拍板记录 → [工程硬约定](docs/工程硬约定.md)；方法论 → [开发经验与方法论总结](docs/开发经验与方法论总结.md)

## Git

- 每完成一个阶段提交一次；提交信息用中文、带类型前缀（feat/fix/docs/test/chore）
- 编辑器插件与开发工具不进发行版；诊断脚本不引用即归档 `tools/debug/`

## 模块阅读索引（写长了再加）

- 每次开工 → [会话启动指引](docs/会话启动指引.md)（当前状态快照 + 命令卡）
- 设计真相 → [concept](docs/concept.md)；做到哪了 → [项目进度](docs/项目进度.md)
- 当前数值规则唯一真相 → [战斗数值与规则重构方案](docs/战斗数值与规则重构方案.md)
- 当前操作链路 → [操作交互重构方案](docs/操作交互重构方案.md)
- 怎么改（系统结构/公式/验证循环/台账）→ [开发维护手册](docs/开发维护手册.md)
- 新项目复用的搭建标准（七块砖原文）→ [七块砖-新游戏搭建说明](docs/七块砖-新游戏搭建说明.md)
- 其余专题（悔棋/辎重/关卡事件/布阵等）见 docs/ 目录内同名方案文件

▍字体

- 正格点黑
- 秋叶圆体（yzdnn）
- 缝合像素字体（TakWolf）
- 现状核对：`assets/fonts/` 目前只入库 NotoSansSC（Regular/Bold + subset，OFL-Notice.txt）——上列三款为指定字体，实际用字以资源库为准
