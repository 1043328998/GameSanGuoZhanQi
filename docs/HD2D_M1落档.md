# HD2D M1 落档（配置与装配器骨架）

> 完成日期：2026-12-07。状态：✅ 已落地并验证。
> 依据：《HD2D实施路线图.md》M1、《HD2D底层设计.md》。

## 一、落地产物

| 文件 | 职责 |
|---|---|
| `data/hd2d.json` | 配置单源：光向/色温/能量/强度/层开关/Web 策略/密度契约 |
| `scripts/system/hd2d_config.gd` | 配置读取 + 逐项安全回退（坏值/缺文件 → enabled=false，游戏不崩） |
| `scripts/hd2d/normal_map.gd` | `NormalMap.path_for()` 命名契约唯一实现（注入/生成/校验共用） |
| `scripts/hd2d/hd2d_service.gd` | 装配器：共享 DirectionalLight2D + `apply()` 挂法线材质 + light_mask 隔离 |
| `scripts/hd2d/normal_lit.gdshader` | 法线光照 shader（POC 版沿用，补注释） |
| `assets/normals/maps/Map0003_normal.png` | Battle0001 底图法线图（按契约路径从 POC 旧路径迁移） |
| `tools/hd2d_m1_shot.gd` | M1 离屏截图脚本（仅作备用，注意见 §四） |
| `tools/m1_shot_via_debug.py` | **推荐的验收截图**：走正式 debug 接口进战场截图 |

**接线改动**（每处仅 1~3 行，未碰规则层）：
- `main.gd`：声明 `hd2d`，`_ready()` 实例化（与 text_db/icon_db 同位置），`_build_world()` 里 `board.hd2d = hd2d`（在 `setup()` 前注入）
- `grid_board.gd`：声明 `hd2d` 引用，`_setup_background()` 建完 `_bg_sprite` 后 `hd2d.apply(_bg_sprite, path, "maps")`

## 二、三个拍板项的落地

1. **超采样 2×**：写入 `hd2d.json.density_contract`（logical 64px → source 128px），工具链据此校验
2. **Web 保留光照禁阴影禁后处理**：`web_fallback="keep_light_no_shadow"`；`HD2DConfig.energy()` 按平台取 `energy_web/energy_pc`；`shadow_enabled()` Web 恒 false，M4 才开 PC 阴影
3. **单位法线现在用占位图跑通**：M3 提前，不依赖正式角色图（见路线图更新）

## 三、关键设计：light_mask 隔离（M1 实测踩坑）

**问题**：POC 只有一张底图，没暴露光照作用范围问题。真实战场里 `DirectionalLight2D` 默认 `light_mask=1` 会照亮**所有** CanvasItem（单位、HP 条、UI），导致过曝。

**解法**：
- 光源 `light_mask = 2`（`HD2DService.LD_MASK`）
- `apply()` 时给目标 sprite 设 `light_mask = 2`
- 未挂 shader 的层保持默认 `light_mask=1`，不受方向光影响

**验证**：把光源临时改成能量 15 的纯红光截图 → **底图（岩石/头骨/草地）明显泛红，单位/HP条/UI/按钮完全保持原色**（`_poc_out/game_red.png`）。隔离确认有效。

## 四、验证契约与方法

### 截图必须用正式 debug 接口
`root.get_texture().get_image()` 在某些渲染路径下拿不到完整光照合成，**不能**用作 M1 验收。必须用 `tools/m1_shot_via_debug.py`：
```
python tools/m1_shot_via_debug.py <输出.png>
```
它启动游戏 → 走 `/action change_scene` 进 Battle0001 → `/shot` 截图，符合硬约定 6（驱动走接口）。

### 开/关两态
- 开：`data/hd2d.json` `enabled=true` → 底图挂 ShaderMaterial，受光
- 关：临时改 `enabled=false` → `HD2DService.is_active()=false`，底图 `material=null`，**与原画面逐像素一致**
- 注意：默认暖白光（energy 1.4 / strength 0.5）在亮底图上是**克制**的效果，像素平均差 <0.1 属正常，不要误判为"光照无效"；判断有效性用极端红光实验（§三）

### 本次验证结果
- headless 启动退出码 0，无脚本错误
- `run_game.py --check`：失败 0，警告 0
- 真实战场截图（debug 接口）：`_poc_out/m1_debug_on.png` / `m1_debug_off.png`
- 隔离证据：`_poc_out/game_red.png`

## 五、待续（M1 明确不做）
- tile / 单位层的光照（M2/M3）
- 阴影遮挡体（M4）、后处理（M4）
- 法线图批量生成与红线校验（M2）
