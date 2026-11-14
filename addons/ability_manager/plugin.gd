@tool
extends EditorPlugin
## 能力管理器：把 ability_panel 挂到编辑器右侧 dock。

var _panel: Control


func _enter_tree() -> void:
	_panel = preload("res://addons/ability_manager/ability_panel.gd").new()
	add_control_to_dock(EditorPlugin.DOCK_SLOT_RIGHT_BL, _panel)


func _exit_tree() -> void:
	if is_instance_valid(_panel):
		remove_control_from_docks(_panel)
		_panel.queue_free()
		_panel = null
