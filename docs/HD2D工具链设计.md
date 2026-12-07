# HD2D 工具链设计（占位资产换代管线）

> 目标：美术仍是临时占位。工具链要保证——**任何一张源图被正式图替换后，法线图、校验、截图基准全部自动跟上，人工只做"覆盖文件 + 跑一条命令"**。
> 前置：《HD2D底层设计.md》定义了命名契约；本文件定义的工具全部遵守该契约。
> M1 已于 2026-12-07 完成（配置/契约/装配器已落地）；M2 已于 2026-12-07 完成（见《HD2D_M2落档.md》）。
> 密度契约已于 2026-12-07 拍板 **2×（128px/格）**，见 §六。
> 实施补充：跨语言契约用 `--emit-contract` 测试向量自检（GDScript 真源 / Python 镜像），
> 而非文档设想的各处独立实现——避免口径漂移。PIL 缺失环境下 `--normals` 用标准库手写 PNG。

---

## 一、工具全景

| 工具 | 职责 | 形态 | 现状 |
|---|---|---|---|
| `gen_normal_maps.gd` | 单图/批量生成法线图 | SceneTree 脚本 | ✅ 已有单图版 |
| `gen_normals_batch.py` | 批量调度 + 增量判断 | Python 分发 | 🆕 待建 |
| `hd2d_config.gd` | 配置读取 + 回退 | GDScript | 🆕 待建 |
| `sync_catalogs.py` | 法线图配对红线校验 | 扩展现有 | 🆕 待加检查项 |
| `hd2d_poc_shot.gd` | 视觉回归截图基准 | SceneTree 脚本 | ✅ 已有 |
| `make_placeholder_art.py` | 占位图生成时同步产法线图 | 扩展现有 | 🆕 待加 |

## 二、`gen_normal_maps.gd` 批量化改造

现有单图版够用，但缺三样东西，改造如下：

1. **批量模式**：`--dir <类别目录> --recursive` 扫描所有 png/jpg，按命名契约输出到 `assets/normals/` 对应位置
2. **增量判断**：比较源图与法线图 mtime，源图更新才重算（正式图换代后只重生成改动的那张）
3. **强度分档**：按类别读配置 `hd2d.json` 的 `strength`（maps 0.5 / characters 0.35），不写死

```
# 换代标准操作
python tools/gen_normals_batch.py              # 全量：扫描 + 增量生成
python tools/gen_normals_batch.py --check      # 只报哪些源图缺法线图
python tools/gen_normals_batch.py --force      # 强制全量重算（换光向口径时）
```

注意：大图 Sobel 降采样到 1024 宽（POC 已验证够用），1024 参数走配置，不写死在代码里。

## 三、`sync_catalogs.py` 新增红线检查（第 N 条）

沿用项目"每踩一个坑写规则 + 补检查"的纪律：

```python
# 检查项：法线图配对完整性
# 对所有 assets/maps/*.jpg、assets/tiles/*.png、assets/characters/**/*.png：
#   按 NormalMap.path_for 推导法线图路径，断言存在
#   缺失 → err("源图 X 缺法线图 Y，跑 tools/gen_normals_batch.py")
```

- 只在 `hd2d.json.enabled=true` 且对应 `layers.<category>=true` 时检查该类别
- 故意删一张法线图 → `--check` 必须报错 → 补回 → 通过（反向验证，硬约定 9）
- 与现有文本 key / 场景引用红线同级，纳入 `--check` 默认全跑

## 四、`make_placeholder_art.py` 扩展

占位图生成时同步生成"平法线图"（全蓝 `(128,128,255)`，即无起伏），让占位期也能跑通完整光照管线：

- 新增 `--normals` 参数：生成占位图后调 `gen_normal_maps.gd`（或内联平法线生成）
- 目的：占位期验证管线、截图基准从第一天就存在，正式图到位后只换源图

## 五、换代工作流（人只做两件事）

```
正式美术到位
  ↓
① 覆盖源图文件（assets/maps/ 等，就地替换）
  ↓
② python tools/gen_normals_batch.py        # 增量生成法线图
  ↓
③ python tools/run_game.py --check         # 红线校验（含法线图配对）
  ↓
④ python tools/run_game.py --shot ...      # 视觉回归截图，与基准对比
  ↓
完成 —— 上述全程 GDScript 零改动
```

## 六、占位期与正式期的差异处理

| 维度 | 占位期 | 正式期 |
|---|---|---|
| 源图尺寸 | 32×32 tile / 54px 角色 | 64px 逻辑格 × 2~3 超采样 |
| 法线图 | 平法线（无起伏） | Sobel 生成（有起伏） |
| 密度契约 | 不强制 | 按《底层设计》命名契约 + 2×/3× 出图 |
| 校验 | 只查配对存在 | 查配对 + 尺寸档位提示 |

**密度契约已拍板**（2026-12-07）：正式图统一 **2×（128px/格）**——超采样够用，包体压力比 3× 小。已写入 `hd2d.json.density_contract`，工具校验据此执行。

## 七、产物清单

- `tools/gen_normals_batch.py`（+ 配套 gds 调用）
- `tools/sync_catalogs.py` 新增检查项
- `tools/make_placeholder_art.py --normals`
- `docs/HD2D底层设计.md` §二命名契约（工具与运行时共用）

## 八、明确不做

- 不写资产导入器（Tiled 等）——分层场景 JSON 管线是单真相源，不动
- 不做法线图的美术精修——工具只做亮度梯度自动生成，正式质感靠美术出带法线的图（工具检测到已有 `_normal.png` 时不覆盖）
