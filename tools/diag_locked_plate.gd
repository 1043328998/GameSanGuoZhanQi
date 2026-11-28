extends SceneTree
## 诊断（2026-11-28）：锁定关卡据点名条内容盘点——打印每个据点的
## 立像/色块、名条 Label 文本、星行有无、modulate 灰度，核对"锁定也应显示名/星"现状。

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	change_scene_to_file("res://scenes/level_select.tscn")
	await process_frame
	await process_frame
	await process_frame
	var cur := current_scene
	if cur == null or not (cur is LevelSelect):
		print("!! 选关界面未就绪: ", cur)
		quit(1)
		return
	print("== 据点名条诊断 ==")
	for e: Node in get_nodes_in_group("level_entrances"):
		var texts: Array[String] = []
		_collect_labels(e, texts)
		print("据点 modulate=%s labels=[%s]" % [str((e as CanvasItem).modulate), ", ".join(texts)])
	quit(0)


func _collect_labels(n: Node, out: Array[String]) -> void:
	if n is Label:
		out.append("'" + (n as Label).text + "'")
	for c: Node in n.get_children():
		_collect_labels(c, out)
