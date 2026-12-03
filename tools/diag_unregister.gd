extends SceneTree
## 一次性诊断（不入库）：用真实 campaign.json 的副本验证取消登记，
## 并模拟选关界面口径（CatalogDB.load_campaign_model）确认移除后不再出现。

const LevelData = preload("res://addons/level_editor/level_data.gd")
const CatalogDB = preload("res://scripts/system/catalog_db.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var fx := "user://diag_unregister/campaign.json"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://diag_unregister"))
	var src := FileAccess.get_file_as_string("res://data/campaign.json")
	var f := FileAccess.open(fx, FileAccess.WRITE)
	f.store_string(src)
	f.close()
	var target := "res://data/levels/EventDemo001.json"
	print("取消前 registered_in = ", LevelData._campaign_registered_in(LevelData.campaign_read_raw(fx), target))
	var err := LevelData.campaign_unregister_level(target, fx)
	print("unregister err = '", err, "'")
	var raw := LevelData.campaign_read_raw(fx)
	print("取消后 registered_in = ", LevelData._campaign_registered_in(raw, target))
	print("ch1 levels = ", JSON.stringify((raw["chapters"] as Array)[0]["levels"]))
	var cat := CatalogDB.new()
	var model := cat.load_campaign_model(fx)
	var shown: Array = []
	for ch: Dictionary in model.get("chapters", []):
		for n: Dictionary in ch.get("nodes", []):
			shown.append(str(n.get("path", "")))
	print("选关口径主线 = ", JSON.stringify(shown))
	print("选关口径仍显示该关: " if shown.has(target) else "副本口径已移除")
	quit(0)
