# HD2D M2 落档（工具链与校验）

> 完成日期：2026-12-07。状态：✅ 已落地并验证。
> 依据：《HD2D工具链设计.md》M2、《HD2D实施路线图.md》。

## 一、落地产物

| 文件 | 职责 |
|---|---|
| `tools/gen_normal_maps.gd` | 改造：单图（保留）+ `--batch <类别\|all>` 批量 + mtime 增量 + `--force` + 按类别读 strength + `--emit-contract` |
| `tools/hd2d_contract.py` | 命名契约的 Python 镜像唯一实现 + Godot 契约自检 + hd2d.json 读取（共享模块） |
| `tools/gen_normals_batch.py` | 批量分发：`--check` / `--force` / `--category` / `--max-dim` |
| `tools/flat_normal.py` | 平法线图（128,128,255）零依赖生成（标准库 zlib+struct 手写 PNG） |
| `tools/make_placeholder_art.py` | 加 `--normals`：占位图补平法线，不覆盖已有 Sobel 法线；PIL 缺失时该模式仍可用 |
| `tools/sync_catalogs.py` | 加法线图配对红线（启用类别才查，走共享契约模块） |
| `assets/normals/{maps,tiles,characters}/` | 46 张法线图 + 46 个 .import（5 地图 / 13 tile / 28 角色） |

## 二、跨语言契约：单一真相源方案

**问题**：命名契约（源图→法线图）在 GDScript 运行时注入、Godot 生成器、Python 校验三处都要用，
各写一份必然漂移（框架库红线 2）。

**解法**：
- 唯一真相源 = GDScript `NormalMap.path_for()`（`scripts/hd2d/normal_map.gd`）
- 生成器 `gen_normal_maps.gd --batch` 直接调它推导输出路径
- Python 侧唯一镜像 = `hd2d_contract.normal_path_for()`，被分发器和红线共用
- **契约自检**：`gen_normal_maps.gd --emit-contract` 导出 8 条测试向量，Python 逐条比对自己的实现；
  漂移即报错退出，禁止静默分叉。每次 `--check` / 生成都先跑自检。

## 三、换代工作流（人只做两件事）
```
正式图到位 → 覆盖 assets/<类别>/ 源图
  → python tools/gen_normals_batch.py        （增量：只重算改动的图）
  → python tools/run_game.py --check          （数据校验）
  → python tools/gen_normals_batch.py --check （法线配对红线）
  → python tools/run_game.py --shot ...       （视觉回归）
全程 GDScript 零改动。
```
换光向/强度口径时：`python tools/gen_normals_batch.py --force` 全量重算。

## 四、验证结果

- **全量生成**：扫描 46（5 地图 + 13 tile + 28 角色），首次生成 45（Map0003 已有跳过 1）
- **增量**：第二次全跳过（46/46），`--force` 强制全部重算
- **契约自检**：8 条测试向量 GDScript/Python 口径一致
- **红线反向验证**（硬约定 9）：删 City0001 法线图 → 报告 1 条明确错误 → 补回 → 0 报告
- **`--normals`**：删 plain 法线 → 生成 32×32 平法线（首像素 RGB 128,128,255）→ `--force` 恢复 Sobel
- **零回归**：headless 0；`run_game.py --check` 0 失败 0 警告；test_rules 65 绿；test_action_flow 91 绿；
  M2 前后真实战场截图逐像素一致（平均差 0.0000）

## 五、已知事项（与 M2 无关，不改）
- `sync_catalogs.py --check` 整体退出码 1：50 处历史遗留 `scene=0.0` float 越界误报
  （《会话启动指引.md》记为已知 WIP）。法线配对红线本身工作正常，
  独立干净的入口是 `python tools/gen_normals_batch.py --check`。
- PIL 在本环境缺失：`make_placeholder_art.py` 的绘图模式需 Pillow，但 `--normals` 模式零依赖可用。
- 法线图 mtime 更新后 `.import` 由编辑器自动重导入；路径与 UID 不变，运行时加载不受影响。

## 六、待续
- M3：单位法线（占位图跑通，整条法线条带 + 同一 UV 采样方案）
- M4：视差 / 前景 / 后处理 + Web 兼容性
