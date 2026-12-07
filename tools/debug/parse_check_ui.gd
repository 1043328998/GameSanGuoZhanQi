# 一次性诊断：验证改动后的 UI 脚本可编译加载（GDScript 惰性编译，须显式 load）
extends SceneTree

func _initialize() -> void:
	var bad := 0
	for p in ["res://scripts/ui/ui_theme.gd", "res://scripts/ui/level_select.gd"]:
		var s: Variant = load(p)
		if s == null:
			printerr("[FAIL] 编译失败: ", p)
			bad += 1
		else:
			print("[OK] ", p)
	quit(1 if bad > 0 else 0)
