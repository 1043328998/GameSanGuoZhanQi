# HD2D 底层设计（资产无关架构）

> 背景：美术资源仍是临时占位，正式图将分批替换。底层必须做到——**替换源图时，光照代码零改动**。
> 前置：POC 已验证可行，见《HD2D光照POC落档.md》。本文件定义正式接线的契约，不写实现代码。
> M1 已于 2026-12-07 实施完成（见《HD2D_M1落档.md》）；M2~M4 待续。
> 实现补充：`HD2DService` 用 `light_mask=2` 隔离光照作用范围（单位/UI 保持 mask=1 不受照），
> 这是设计中未预见但真实战场必需的机制。

---

## 一、设计目标与红线

| 目标 | 含义 |
|---|---|
| 资产无关 | 底层不认任何具体图片路径；靠命名约定配对源图与法线图 |
| 可降级 | 缺法线图 / 关光照 / Web 环境 → 静默回退原始贴图，永不破图 |
| 可替换 | 占位图→正式图只需覆盖文件 + 跑生成工具，不改 GDScript |
| 数据驱动 | 光向/强度/色温/开关全在 `data/hd2d.json`，符合硬约定 1 |
| 单一真相源 | 光照实现唯一在 `normal_lit.gdshader`，禁止第二处重造（框架库红线 2） |

**红线**：不得在 `unit.gd` / `grid_board.gd` 里写死任何法线图路径；不得出现第二份光照 shader。

## 二、法线图命名契约（资产无关的关键）

```
源图                                    法线图
assets/maps/Map0003.jpg              →  assets/normals/maps/Map0003_normal.png
assets/tiles/plain_2.png             →  assets/normals/tiles/plain_2_normal.png
assets/characters/sword_warden/      →  assets/normals/characters/sword_warden/
  idle_down.png                            idle_down_normal.png
```

规则：`assets/<类别>/<相对路径>/<文件名>.<ext>` → `assets/normals/<类别>/<相对路径>/<文件名>_normal.png`

- **镜像 1:1**，纯字符串变换，运行时无需查表、无需 manifest 参与
- 工具批量生成时按同一规则推导输出路径
- 校验层按同一规则反查配对
- 三处（注入/生成/校验）共用同一个纯函数：`NormalMap.path_for(src)`（见下），杜绝三套口径漂移

## 三、运行时装配层

### 3.1 配置文件 `data/hd2d.json`

```json
{
  "enabled": true,
  "light": {
    "direction_degrees": -35,
    "color": [1.0, 0.94, 0.84],
    "energy_pc": 1.4,
    "energy_web": 1.0
  },
  "strength": { "default": 0.5, "maps": 0.5, "characters": 0.35 },
  "layers": { "maps": true, "tiles": true, "characters": false },
  "web_fallback": "keep_light_no_shadow"
}
```

- `layers.characters=true`：单位法线已于 M3 用占位图跑通（静态+动画双路径），详见《HD2D_M3落档.md》
- `web_fallback`：Web 保留光照但禁阴影，后处理全关
- 配置由 `system/hd2d_config.gd` 读取，缺失/坏值回退安全默认，**游戏不因配置问题崩**（沿用 TextDB 回退哲学）

### 3.2 装配器 `scripts/hd2d/hd2d_service.gd`（新增，class_name HD2DService）

职责单一：**给一张 Sprite2D 挂光照**，不碰游戏规则。

```gdscript
class_name HD2DService
extends Node
## 由 main.gd 在 _ready() 实例化（与 icon_db/text_db 同位置），只读配置、只改 Sprite 材质。

func apply(sprite: Sprite2D, src_path: String, category: String) -> void:
    if not config.enabled or not config.layers.get(category, false):
        return                              # 关光照 → 原样返回，零侵入
    var normal_path := NormalMap.path_for(src_path)
    if not AssetProbe.asset_exists(normal_path):
        return                              # 缺法线图 → 静默回退，永不破图
    var mat := ShaderMaterial.new()
    mat.shader = preload("res://scripts/hd2d/normal_lit.gdshader")
    mat.set_shader_parameter("normal_map", load(normal_path))
    mat.set_shader_parameter("strength", config.strength_for(category))
    sprite.material = mat
```

关键约束：
- 贴图存在性判定**必须走 `AssetProbe.asset_exists`**（硬约定 15，导出版裸探恒 false 的坑）
- 用 `preload` 加载 shader，不用路径字符串拼
- 不新建 Light2D——光源由 service 在 `_ready()` 统一建一盏，供全场共享

### 3.3 接线点（每处只加一行）

| 文件 | 位置 | 改动 |
|---|---|---|
| `scripts/grid_board.gd` | `_setup_background()` 建完 `_bg_sprite` 后 | `hd2d.apply(_bg_sprite, path, "maps")` |
| `scripts/grid_board.gd` | tile 贴图加载处 | `hd2d.apply(...)`（M2 开） |
| `scripts/unit.gd` | `apply_texture` 后 | `hd2d.apply(_sprite, ..., "characters")`；**动画模式需按帧换法线图**（M3） |
| `scripts/main.gd` | `_ready()` | 实例化 service + 注入引用（与 icon_db 同套路） |

### 3.4 单位动画的法线难点（M3 专项）

单位走 `AnimatedSprite2D` + 运行时构建 `SpriteFrames`，**每帧一张贴图**。法线必须逐帧对应：

- 方案：扩展 `normal_lit.gdshader` 增加 `normal_frames` 数组 + 帧索引参数，由 `unit.gd` 播放时同步更新；或
- 更简：给每帧条带生成"整条法线条带"，shader 用同一 UV 采样（条带按帧横向排列，UV 天然对应）——**推荐这个，零逐帧同步**
- M3 已实证：AtlasTexture 切帧后 UV 是整条带坐标（非帧内），整条法线图天然逐帧对齐，零逐帧同步；多条带切换时重调幂等 `apply()` 换图（详见《HD2D_M3落档.md》）

## 四、光源设计

- 一盏 `DirectionalLight2D` 全场共享，由 service 持有
- 方向/颜色/能量读 `hd2d.json`
- 阴影：`shadow_enabled` 按平台分级（PC 开 / Web 关），M4 再接遮挡体
- **不接后处理**（辉光/景深）——那是 M4，且必须先测 Web 兼容性

## 五、与现有体系的兼容

- **z 分层**：光照不改 z_index，只改材质；现有 -2～3 层级原样
- **nearest 过滤**：shader 采样保持 nearest（`hint_normal, filter_nearest`），像素锐利不丢
- **回退链**：缺图/关光照 → 原 `Sprite2D` 材质，行为与今天完全一致
- **截图工具**：`--shot` 不受影响；POC 的 `hd2d_poc_shot.gd` 保留作视觉回归基准

## 六、验证契约

| 改动 | 必跑 |
|---|---|
| 改 shader / service | headless 启动 + `run_game.py --check` + 出对比图目检 |
| 接 grid_board | test_rules + 截图（开/关光照两态） |
| 接 unit | test_action_flow + test_rules + 逐动作目检 |
| 改配置 schema | 故意写坏配置 → 确认回退不崩 → 改回通过 |

## 七、明确不做

- 不改伤害/寻路/AI/存档任何规则代码
- 不在 M1~M3 接后处理、视差、前景遮挡
- 不生成正式美术资产（只管占位与正式图的对接契约）
