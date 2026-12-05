# AGENTS.md — 《序幕之战》项目说明书

> 本文件是项目的单一真相源。所有编码 Agent（Kimi / Claude / 其他）开工前必读。
> 拍板记录见第 5 节；被推翻的规则用删除线标注并写作废日期，不直接删除。

## 1. 一句话游戏

《序幕之战》：一款中国古代题材的回合制战棋策略游戏（PC 平台，Godot 4.7）。

## 2. 目录地图

- `run-game.bat` — 统一自检入口（调 tools/run_game.py）：`--check` / `--simulate` / `--shot`
- `scenes/` — Godot 场景文件（开始界面、主战斗、选关等）
- `scripts/` — 全部 GDScript 源码；`battle/` 战斗规则、`ai/` AI 决策、`system/` 存档/配置/文本/事件等通用系统、`ui/` 界面逻辑、`tests/` 无头单元测试
- `data/` — 全部数值与配置 JSON（角色、兵种、技能特效、关卡、对话、文案 texts.json 等）
- `ability-db/` — 技能/增益/天赋数据 JSON（技能数据库）
- `assets/` — 运行时资源：立绘、头像、地图块、UI 图集、字体、特效序列帧等
- `addons/` — 编辑器插件（角色设计器、关卡编辑器、特效工具等），**不进发行版**
- `tools/` — 稳定流程脚本（数据迁移、数值模拟、统一自检 run_game.py、shot_runner.gd、序列帧烘焙等）；一次性诊断脚本归 `tools/debug/`；诊断/冒烟脚本不引用即归档，归档后全局搜引用
- `tools/debug/` — 已结案的一次性诊断脚本（diag_*/debug_*/probe_*/fix_*），不进发行版（export 排除 tools/*）
- `tools/verify_export_pck.gd` — 导出版完整性验证（挂载 pck 逐项验证资源可解析），用法见项目 skill `godot-pc-export`
- `tools_bin/` — 工具的二进制产物
- `docs/` — 设计真相与专题方案文档；`docs/concept.md` 是设计层面的单一真相源
- `.agents/skills/` — 项目级技能（如 `godot-pc-export` 导出验证流程）
- `_backup/`、`__pycache__/` — 临时产物，不进 Git（2026-12-05 已移出项目至 `D:/game-01-external/`）
- 导出产物一律生成到**项目目录外**（PC：`../Game-序幕之战-pc/`；Web：`../game-01-web-export/`），不手改

## 3. 硬约定

1. **改数值只改 `data/*.json` 和 `ability-db/*.json`，不改代码。** 代码里禁止硬编码数值、文案、资源路径。
2. **逻辑与画面分家**：纯规则（伤害公式、移动/攻击判定、AI 决策、经济）必须可在无渲染环境下运行；界面层只读取状态、派发输入。新代码自觉归层，存量违规逐步归拢（见拍板记录）。
3. **界面文案一律走 `data/texts.json`**（经 `scripts/system/text_db.gd`），代码中不写死字符串。
4. **通用系统（存档、配置、文本、事件）只在 `scripts/system/` 维护一份**，不复制；不引第三方平台 SDK，平台差异日后一律关进接口后面。
5. **测试模式默认行为**：无窗口、静音、隔离存档（`user://test_saves/`），绝不读写玩家真实存档；不依赖手动加参数维持。
6. **禁止截屏、点窗口、发按键的方式操作游戏**；要驱动游戏就补接口（见待决定第 1 条）。
7. **编辑器插件不进发行版**；发行构建剔除调试入口与诊断脚本。
8. **每踩一个坑：先把规则写进本文件，再补一条检查。修 bug = 修复 + 新增检查。**
9. **约定不能只写在注释里**：一条前提被破坏会静默出错时，必须有无窗口检查能抓到它；每条检查要反着验一次（故意改坏 → 看报错 → 改回 → 通过）；检查调用真实代码，不在检查里重推公式。
10. **Git 节奏**：每完成一个阶段提交一次，提交信息用中文、带类型前缀（feat/fix/docs/test/chore）。
11. **Godot `--headless` 下渲染被禁用**（视口纹理为 null），需要像素的检查（截图/视觉回归）必须用真实渲染进程 + 屏外窗口（`--position -2400,-2400`）+ 静音，不用 headless。
12. **GDScript lambda 按值捕获局部变量**：信号回调里的计数器/标志探针必须用引用类型（Dictionary/Array）累加，布尔探针会恒为 false 造成假阴性（2026-12-05 run-game 踩坑实录）。
13. **Godot 无 `b"..."` 字节字面量、PackedByteArray.find 只收单字节**；HTTP 等字节操作用 `"...".to_utf8_buffer()`，子串搜索转字符串做（ASCII 头部下索引等价）。
14. **协程里被点击的控件可能因场景跳转已释放**：异步测试/接口在按下前取死所需值（文字、rect），之后读 freed 实例会让协程返回空值——静默失败，极易误判。
15. **贴图存在性判定必须走 `AssetProbe.asset_exists`**：导出包内被导入资源（png/jpg/ttf…）只有 .import 重映射、不打包源文件，`FileAccess.file_exists` 对 `res://assets/*.png` 恒 false——裸探会把导版本全部贴图误判缺失（2026-12-05 导出版"按钮/角色丢失"根因）。编辑器内双探防缓存骗存在性、导出版单探重映射，分流封在 AssetProbe 一处；检查第 10 条守护。

## 4. 验证命令

```bash
# 统一自检入口（无窗口、静音、CI 友好；--shot 例外：headless 无渲染，用屏外窗口）
python tools/run_game.py --check                 # 数据引用/登记校验，出错退出码非 0
python tools/run_game.py --simulate              # 纯逻辑层战斗模拟（调 tools/battle_sim.py）
python tools/run_game.py --shot <场景.tscn> <输出.png>   # 截屏+真点按钮；优先复用运行中实例的调试接口，无实例则冷启动。
                                                        # 注意：复用模式会真实切换该实例的场景并点其按钮，勿对进行中的游戏会话使用
python tools/run_game.py --debug-api             # 调试接口端到端自检（真点真截图真关闭）
run-game.bat --check                             # Windows 等价入口

# 单测直跑（真跑代码，不推公式）
godot --headless --path . --script scripts/tests/test_<name>.gd
```

所有验证必须无窗口、静音运行；CI 友好（出错退出码非 0）。

## 5. 拍板记录

### 已确认

| 日期 | 决定 |
|---|---|
| 2026-12-05 | 游戏定位：中国古代题材回合制战棋策略游戏，代号/标题《序幕之战》 |
| 2026-12-05 | 引擎：Godot 4.7（Forward Plus，Jolt Physics），语言 GDScript |
| 2026-12-05 | 主目标平台：PC（Windows 优先） |
| 2026-12-05 | 语言：只做中文，界面与文案不出英文版 |
| 2026-12-05 | 沿用"七块砖"工程规范（见 docs/开发经验与方法论总结.md 与本文件硬约定） |
| 2026-12-05 | 统一自检入口 run-game 采用 Python 分发脚本（tools/run_game.py + run-game.bat），--shot 由 tools/shot_runner.gd 在 Godot 端执行 |
| 2026-12-05 | 调试接口形态落定：scripts/debug/debug_server.gd 经 Godot 内置 TCPServer 自建极简 HTTP（零依赖），autoload 挂载，仅 OS.is_debug_build() 启动（Release 导出模板自动剔除）；端口 17373 起占用 +1；请求/响应落盘 user://debug_server.log |
| 2026-12-05 | 发行版排除清单更新：export_presets.cfg 加入 addons/* 与 tools/*（编辑器插件与开发工具不进发行版）；23 个已结案诊断脚本归档 tools/debug/；检查第 9 条守护该清单 |
| 2026-12-05 | 导出版 UI 资源丢失二进宫：ui_theme.gd（chrome 图）与 level_select.gd（选关立绘）把贴图路径先拼进变量、下一行才裸探 `FileAccess.file_exists`，编辑器内正常、导出版恒 false 丢图；因路径与探测不同行绕过检查第 10 条同行匹配。修复两处改走 AssetProbe；第 10 条加固为"回溯前 4 行变量赋值来源同判，.json 豁免"，两处均反向验证（故意改坏→报错→改回→通过） |
| 2026-12-05 | PC 导出管线定型：AssetProbe 分流修复导出版丢图（硬约定 15 + 检查第 10 条）；Windows 预设排除清单补齐 + 导出路径外移 `D:/Game-序幕之战-pc/`；垃圾源（_backup/_vfx_check 等 530MB+）移出项目 + 导入缓存重建 140→44MB；发行包 247→143MB；挂载验证工具 tools/verify_export_pck.gd（933 项全过）；项目 skill `.agents/skills/godot-pc-export` 固化流程 |

### 建议（待试玩确认）

- i18n 规范先不定双列：`data/i18n/ui.csv` 抽取脚本规范可先行，存量文案不迁移，待需要出海时再启动。
- 逻辑/画面分家对存量代码做"先审计清单、再渐进归拢"，不一次性大搬迁。审计已产出：[docs/逻辑画面分家审计.md](docs/逻辑画面分家审计.md)（2026-12-05，14 合规 / 3 轻度 / 3 结构性违规，归拢分三批）。

### 待决定

1. ~~调试接口形态~~（2026-12-05 已定：TCPServer 自建极简 HTTP，见已确认栏）
2. ~~统一自检入口 run-game 的实现载体~~（2026-12-05 已定：Python 分发脚本，见已确认栏）
3. 平台抽象层是否需要：当前纯 PC，若未来上 Steam 再立项。

### 已作废

（暂无）

## 6. 玩法细节入口

说明书只放链接，专题方案见 `docs/`：

- 设计真相：[docs/concept.md](docs/concept.md)
- 逻辑画面分家审计：[docs/逻辑画面分家审计.md](docs/逻辑画面分家审计.md)
- 方法论沉淀：[docs/开发经验与方法论总结.md](docs/开发经验与方法论总结.md)
- 维护手册：[docs/开发维护手册.md](docs/开发维护手册.md)
- 其余专题（战役、悔棋、辎重、关卡事件等）见 `docs/` 目录内同名文件。
