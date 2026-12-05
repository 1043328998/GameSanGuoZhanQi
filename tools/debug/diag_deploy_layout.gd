extends SceneTree
## 一次性诊断脚本（不入库）：布阵底栏布局量测 + 截图。
## 用法：D:\Godot_v4.7.2-stable_win64_console.exe --path D:\game-01 -s res://tools/diag_deploy_layout.gd
## 出：stdout 布局数据 + D:/game-01/_diag_deploy_layout.png（需窗口模式渲染，非 --headless）。

const LEVEL := "res://data/levels/Battle0004.json"  # 在役唯一带布阵段关卡（2026-11-28 自 Map1001 改钉）
const SHOT := "D:/game-01/_diag_deploy_layout.png"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	Main.pending_level_path = LEVEL
	var m: Main = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	for i: int in range(6):
		await process_frame
	if m.deploy_panel == null:
		print("!! 该关卡未进入布阵相位（无自由槽？）")
		quit(1)
		return
	var dp: DeployPanel = m.deploy_panel
	# 选一个角色让详情卡有内容，并摆上第一个槽位（预览 + 详情两口径都有内容）
	if not dp._roster.is_empty():
		dp._selected = str(dp._roster[3]) if dp._roster.size() > 3 else str(dp._roster[0])
		dp._refresh_detail()
		if not dp._slots.is_empty():
			dp.drag_begin(dp._selected)
			dp.drag_end(Vector2i(int(dp._slots[0]["x"]), int(dp._slots[0]["y"])))
	await process_frame
	await process_frame
	var layer: CanvasLayer = dp.get_child(0)
	var bar: Control = layer.get_child(0)
	var row: Control = bar.get_child(0)
	var left: Control = row.get_child(0)
	var sep1: Control = row.get_child(1)
	var mid: Control = row.get_child(2)
	var sep2: Control = row.get_child(3)
	var right: Control = row.get_child(4)
	var vp: Vector2i = m.get_viewport().size
	print("=== 视口 %s ===" % str(vp))
	print("bar  宽=%.0f 高=%.0f (offset_top=%.0f)" % [bar.size.x, bar.size.y, bar.offset_top])
	print("left 宽=%.0f (min=%s)" % [left.size.x, str(left.get_combined_minimum_size())])
	print("mid  宽=%.0f (min=%s)" % [mid.size.x, str(mid.get_combined_minimum_size())])
	var scroll: ScrollContainer = mid.get_child(1)
	var grid: GridContainer = scroll.get_child(0)
	print("  scroll 宽=%.0f (min=%s) hscroll=%d" % [scroll.size.x,
		str(scroll.get_combined_minimum_size()), scroll.horizontal_scroll_mode])
	print("  grid   宽=%.0f (min=%s) 列数=%d 子项=%d" % [grid.size.x,
		str(grid.get_combined_minimum_size()), grid.columns, grid.get_child_count()])
	if grid.get_child_count() > 0:
		print("  chip0  min=%s" % str((grid.get_child(0) as Control).get_combined_minimum_size()))
	print("right宽=%.0f (min=%s)" % [right.size.x, str(right.get_combined_minimum_size())])
	var d_scroll: ScrollContainer = dp._d_scroll
	print("  详情scroll 宽=%.0f 高=%.0f (min=%s)" % [d_scroll.size.x, d_scroll.size.y,
		str(d_scroll.get_combined_minimum_size())])
	print("  详情list  内容高=%.0f" % dp._d_list.get_combined_minimum_size().y)
	print("  行合计 min=%.0f（左%.0f + 中min%.0f + 右%.0f + 分隔）" % [
		left.get_combined_minimum_size().x + mid.get_combined_minimum_size().x \
			+ right.get_combined_minimum_size().x + sep1.size.x + sep2.size.x,
		left.get_combined_minimum_size().x, mid.get_combined_minimum_size().x,
		right.get_combined_minimum_size().x])
	print("  溢出 = 行min合计 - bar宽 = %.0f" % [
		left.get_combined_minimum_size().x + mid.get_combined_minimum_size().x \
			+ right.get_combined_minimum_size().x + sep1.size.x + sep2.size.x - bar.size.x])
	var img: Image = m.get_viewport().get_texture().get_image()
	img.save_png(SHOT)
	print("截图 → " + SHOT)
	quit(0)
