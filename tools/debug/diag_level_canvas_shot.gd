extends SceneTree
## 一次性诊断脚本（不入库）：独立渲染 level_editor 插件的 LevelCanvas，截取当前编辑画面。
## 用法：D:\game-01\tools_bin\Godot_v4.7.2-stable_win64.exe --path D:\game-01 -s res://tools/diag_level_canvas_shot.gd
## 出：D:/game-01/_diag_level_canvas.png（需窗口模式渲染，非 --headless）。

const LevelData = preload("res://addons/level_editor/level_data.gd")
const LevelCanvas = preload("res://addons/level_editor/level_canvas.gd")
const LEVEL := "res://data/levels/Battle0004.json"
const SHOT := "D:/game-01/_diag_level_canvas.png"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var data: RefCounted = LevelData.load_from_file(LEVEL)
	if data == null:
		print("!! 关卡加载失败: " + LEVEL)
		quit(1)
		return
	var cv: Control = LevelCanvas.new()
	cv.size = Vector2(760, 560)
	cv.pan = Vector2(40, 40)
	cv.zoom = 0.55   # 30×21 大局缩到可视范围内（cs≈22，标尺每格一档）
	root.add_child(cv)
	cv.bind(data)
	cv.hover_cell = Vector2i(7, 4)   # 模拟悬停：演示行列高亮 + 坐标板
	await process_frame
	await process_frame
	var img: Image = root.get_texture().get_image()
	img.save_png(SHOT)
	print("截图 → " + SHOT + "（grid=%dx%d units=%d supply=%s）" % [
		data.get_grid_width(), data.get_grid_height(),
		data.get_units().size(), str(data.supply_enabled())])
	quit(0)
