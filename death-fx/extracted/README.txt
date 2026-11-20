FrameRonin / 烟团消散 / Godot 4 特效预设

1. 解压 ZIP，在 Godot 4 项目管理器中导入 project.godot，按 F5 预览。
2. 集成到已有项目：把 ronin-effect-03639946c3c8 整个文件夹复制到项目根目录，再把 effect.tscn 拖入场景。
3. AnimatedSprite2D 已设置好 24 帧、128×128 单帧尺寸、原 GIF 时长、循环播放和最近邻采样。
4. sequence.png 为纯黑底序列，按从左到右、从上到下排列，每行 6 帧，末行空位不播放。

混合方式：
默认 additive.tres 使用 Add（加法），黑色不遮挡场景，适合发光和火焰。
multiply.tres 使用 Mul（正片叠底），会保留黑色并使背景变暗；如需此效果，将其拖到 effect.tscn 的 Material。
两种方式都直接使用同一张黑底序列，没有抠图或修改特效颜色。
在 Godot 文件系统面板中移动文件夹可自动更新资源引用。

官方参考：https://docs.godotengine.org/en/stable/classes/class_canvasitemmaterial.html
