@tool
extends EditorPlugin
## 关卡配置工具插件入口（3A-1）：把 dock 面板挂进编辑器。
## 启用方式：项目 → 插件 → Level Editor → 启用（启用动作由编辑器写 project.godot，
## 属用户界面操作，与"不直接改 project.godot"约束不冲突）。

const EditorPanel = preload("res://addons/level_editor/editor_panel.gd")

var _panel: Control = null


func _enter_tree() -> void:
	_panel = EditorPanel.new()
	add_control_to_dock(DOCK_SLOT_RIGHT_BL, _panel)


func _exit_tree() -> void:
	if _panel != null:
		remove_control_from_docks(_panel)
		_panel.queue_free()
		_panel = null
