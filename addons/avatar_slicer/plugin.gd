@tool
extends EditorPlugin

const AvatarSlicerDock := preload("avatar_slicer_dock.gd")

var _scroll: ScrollContainer
var _dock: Control


func _enter_tree() -> void:
	# 用 ScrollContainer 包裹面板：停靠栏高度不够时可上下滚动
	_scroll = ScrollContainer.new()
	_scroll.name = "AvatarSlicer"
	_dock = AvatarSlicerDock.new()
	_dock.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_dock)
	add_control_to_dock(DOCK_SLOT_RIGHT_BL, _scroll)


func _exit_tree() -> void:
	remove_control_from_docks(_scroll)
	_scroll.queue_free()
	_scroll = null
	_dock = null
