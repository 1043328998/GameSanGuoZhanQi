extends SceneTree
## 字体行高实测：项目自定义字体 vs 无头回退字体
## 运行：Godot_v4.7.2-stable_win64.exe --headless --path D:\game-01 -s res://tools/diag_font_height.gd


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var custom: FontFile = load("res://assets/fonts/NotoSansSC-Regular.ttf")
	if custom != null:
		print("NotoSansSC get_height(20) = %.2f, get_height(23) = %.2f" % [custom.get_height(20), custom.get_height(23)])
	else:
		print("NotoSansSC 加载失败")
	print("ThemeDB fallback get_height(20) = %.2f" % ThemeDB.fallback_font.get_height(20))
	var lbl := Label.new()
	lbl.add_theme_font_size_override("font_size", 20)
	root.add_child(lbl)
	print("场景 Label 实际字体 = %s，get_line_height() = %.2f" % [lbl.get_theme_font("font").resource_path, lbl.get_line_height()])
	quit(0)
