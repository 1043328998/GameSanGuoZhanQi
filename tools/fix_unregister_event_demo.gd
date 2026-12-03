extends SceneTree
## 一次性修复：把测试关 EventDemo001 从真实 campaign.json 取消登记
##（走与编辑器按钮相同的 LevelData.campaign_unregister_level 代码路径）。

const LevelData = preload("res://addons/level_editor/level_data.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var target := "res://data/levels/EventDemo001.json"
	var before := LevelData._campaign_registered_in(LevelData.campaign_read_raw(), target)
	var err := LevelData.campaign_unregister_level(target)
	var after := LevelData._campaign_registered_in(LevelData.campaign_read_raw(), target)
	print("修复: before=", before, " err='", err, "' after=", after)
	quit(0 if err == "" and before and not after else 1)
