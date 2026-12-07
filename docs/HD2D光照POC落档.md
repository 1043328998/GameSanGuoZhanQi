# HD2D 光照 POC 落档（2026-12-07）

> 性质：独立验证，不触碰 main.gd / 战斗规则层。
> 结论：**可行**。现有底图 + 自动法线图 + 一盏 DirectionalLight2D 就有明显 HD2D 立体感，零美术重画。
> 对比图：`_poc_out/poc_light_off.png`（原图）/ `poc_light_on.png`（strength=1.0）/ `poc_light_on_s05.png`（strength=0.5，推荐）。

## 一、实测结论

1. **效果**：岩石堆、巨兽头骨的明暗起伏被法线光照放大，方向光（左上斜射 -35°）清晰可见；原图平涂的草地获得体积感。推荐 `strength=0.5`——1.0 会让草叶边缘过曝出白点，0.5 立体感保留且更自然。
2. **成本**：一张 2752×1536 底图法线生成约数秒，全程无第三方依赖（Godot 自带 Image API）。
3. **零回归**：headless 启动退出码 0；`run_game.py --check` 失败 0；test_rules 65 项全绿；test_action_flow 91 项全绿。

## 二、技术要点（踩坑记录）

- **Godot 4.7 的 `CanvasItemMaterial` 没有 `normal_texture`**（那是 Godot 3 的做法）。4.x 的 2D 法线必须走 `canvas_item` shader：采样法线图 → 覆盖 `NORMAL` → 由 `Light2D` 照亮。见 `scripts/hd2d/normal_lit.gdshader`。
- **Image API 方法名**：Godot 4.7 是 `get_data()` / `set_data(w,h,mipmaps,format,data)` / `Image.new().load(path)`；不是 `get_pixels()` / `set_pixels()` / 静态 `Image.load()`。
- **光源颜色属性**：`Light2D.color`，不是 `light_color`。
- **大图逐像素超时**：GDScript 对 400 万像素做 Sobel 会超时；法线图按 UV 归一化采样，降采样到 1024 宽精度足够（工具第 4 参数 `max_dim`）。
- **新 PNG 必须补 .import**：`--headless --script` 不扫描新资源，先跑一次 `--editor --headless --quit` 生成 `.import`，否则 `load()` 报 "No loader found"。

## 三、产物

| 文件 | 作用 |
|---|---|
| `tools/gen_normal_maps.gd` | 法线图批量生成（Sobel，纯 Godot API） |
| `scripts/hd2d/normal_lit.gdshader` | 2D 法线光照 shader |
| `tools/hd2d_poc_shot.gd` | 离屏渲染对比图（--mode off/on --strength N --out 路径） |
| `assets/normals/Map0003_normal.png` | Battle0001 底图法线图 |
| `_poc_out/*.png` | 对比截图 |

## 四、下一步（未做）

- 把法线层接进 `grid_board.gd` 的 `_bg_sprite`（`setup()` 挂载，可开关，不碰规则层）。
- 单位序列帧的法线贴图（按动作/方向批量生成，工作量大，需单独评估）。
- PC / Web 分级：当前 `rendering_method=gl_compatibility`，2D 光照可用；后处理（景深/辉光）需另测 Web 兼容性。
- `_poc_out/` 为临时产物目录，确认效果后可清理或移入 docs/screenshots。
