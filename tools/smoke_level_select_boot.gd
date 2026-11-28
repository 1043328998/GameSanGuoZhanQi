extends SceneTree
## 启动通路冒烟（2026-11-28 星级系统批次）：真实模拟游戏启动（project.godot 主场景 =
## level_select.tscn），本机 gm_debug.json 残留"默认启动关"时，旧行为会跳过选关直进战斗、
## 新行为必须停在选关界面。本冒烟用机器真实 gm_debug.json，不备份/还原（只读，零副作用）。

var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


func _run() -> void:
	print("== 启动通路冒烟（真实主场景 + 本机 gm_debug.json） ==")
	var gm := SaveSystem.new().read_gm_default_level()
	print("  本机 gm_debug default_level = '%s'（非空即旧行为会绕开选关）" % gm)
	change_scene_to_file("res://scenes/level_select.tscn")  # _run 本身已 call_deferred，装配期安全
	await process_frame
	await process_frame
	await process_frame
	var cur := current_scene
	_check(cur != null and cur.name == "LevelSelect", "boot: 启动后停在选关界面（未跳战斗）")
	if cur != null and cur is LevelSelect:
		var cards := cur.get_tree().get_nodes_in_group("level_entrances").size()
		_check(cards == 4, "boot: 选关界面四个地图据点俱在")
	print("结果: %d 项, %d 失败" % [checks, failures])
	quit(1 if failures > 0 else 0)
