# HD2D M4 落档：氛围层（2026-12-08 完成）

> 阶段目标：实现 PC/Web 分级的氛围层（色调分级 + 暗角），零规则层改动，可开关回退。
> 依据：《HD2D实施路线图.md》M4。前置 Web 兼容性测试已通过。

## 前置：Web 兼容性实测

| 项 | 结果 |
|---|---|
| `project.godot` 后端 | `gl_compatibility`（Web 同款）；此前 M1-M3 实际用桌面 exe 默认 Forward+ 验证 |
| 双后端截图对比（`m4_backend_shot.py`） | Forward+ vs Compatibility 各区域平均差 <1.0（仅采样差异），无破图 |
| Compatibility 极端红光（`m4_compat_red.png`） | 底图/单位泛红、UI/HP 条不变 → **Web 后端完整承载光照 + mask 隔离** |

结论：光照可上 Web；后处理按用户裁定 Web 默认禁。

## 做了什么

| 文件 | 改动 |
|---|---|
| `scripts/hd2d/atmosphere.gdshader` | 氛围层 shader：暖褐罩色 + 径向暗角（标准 alpha 混合） |
| `scripts/hd2d/atmosphere_layer.gd` | `AtmosphereLayer`（CanvasLayer layer=0 + 全屏 ColorRect），配置驱动、可开关 |
| `scripts/hd2d/hd2d_service.gd` | `_setup_atmosphere()` 创建氛围层；`is_postprocess_active()` 查询口 |
| `scripts/system/hd2d_config.gd` | 后处理配置读取（安全回退）+ `postprocess_enabled()`（Web 默认禁） |
| `data/hd2d.json` | `postprocess` 分节（enabled=true / web_enabled=false / 色温/暗角参数） |
| `tools/m4_backend_shot.py` | 双后端对照截图器（forward/compat） |

## 设计裁定

- **层级**：氛围层 `CanvasLayer.layer=0`，HUD(1)/POPUP(2)/ACTION(3) 在更高层 → 只作用战场，UI 不受影响（强色测试 `m4_mul_strong.png` 铁证：战场染蓝紫、四角压暗，顶栏/HP条/按钮全保持原色）
- **Web 分级**：`postprocess_enabled()`：Web 需 `pp_web_enabled` 显式开启（默认禁）；实测 PC=true / Web=false / 显式开=true
- **克制参数**：中心 tint_amount=0.10、边缘暗角 0.35（渐进），最终图 `m4_alpha_on.png` 四角明显压暗但战场可读
- **辉光放弃**：多次实测在亮底图上极易过曝（`m4_pp_on_v3.png` 整屏烧白），占位阶段无价值，移除

## 踩坑（极重要，接手必读）

1. **Godot 4 的 `fragment()` 不能用 `return`**：`Using 'return' in the 'fragment' processor function is incorrect` → 改 if/else 赋值。
2. **`hint_bool` 不是合法 type hint**：`uniform bool x : hint_bool` 编译失败（headless 查不到，必须真实渲染才报）→ bool uniform 不要写 hint。
3. **`hint_screen_texture` 泛白死路**：采样到的是 HDR 线性值，直接写回 COLOR 会二次 tone map → 整屏泛白；即使纯直通（`COLOR=texture(screen_tex,SCREEN_UV)`）也泛白。**放弃屏幕采样方案**。
4. **`blend_mul` 行为不符合预期**：常量色 `(0.5,0.3,0.3)` 乘算后 R 通道不变，混合结果不可控 → 放弃。
5. **最终方案：标准 alpha 混合**：shader 输出「暖褐色 + 位置相关 alpha」，中心透明、边缘压暗。Godot 引擎自己做混合，行为确定、Web 兼容。
6. **验证陷阱**：debug 接口 `/shot`（`root.get_texture()`）**截不到 CanvasLayer 罩色层**，开/关两态 MD5 完全相同；验收必须用离屏 `--script` 截图（`root.get_texture()` 在脚本里能截到完整合成）。这个坑和 M1「离屏截不到光照」相反，方向不一定，必须以像素差实测为准。

## 验证结果

| 验证项 | 结果 |
|---|---|
| 双后端（Web 同款 GLES3）光照 | 极端红光铁证，UI 隔离有效 |
| 氛围层开关（离屏） | 中心 0.034 / 左上 0.395 / 右下 0.177 / 单位 0.107 → 暗角梯度正确、中心几乎不变 |
| HUD 隔离 | 强色测试：战场染色 + 四角压暗，顶栏/HP条/按钮零污染 |
| Web 分级 | PC 开 / Web 禁 / 可显式开 |
| headless | 退出码 0，无脚本/着色器错误 |
| run_game --check | 失败 0 警告 0 |
| test_rules / test_action_flow | 65 绿 / 91 绿 |
| 法线红线自检 | 8/8 契约一致，46 张配对完整 |

## 产物

- 图：`_poc_out/m4_compat_red.png`（Web 光照铁证）、`m4_alpha_on/off.png`（氛围层双态）、`m4_mul_strong.png`（UI 隔离铁证）、`m4_backend_shot.py`
- 代码：`scripts/hd2d/*`、`scripts/system/hd2d_config.gd`、`data/hd2d.json`

## 路线图状态

**M0~M4 全部完成。** 后续若继续：正式美术到位后重做高密度法线图（工具链已就绪）、视差/前景遮挡（依赖正式美术资源）、M4 辉光若重做需换 RenderTarget 方案。
