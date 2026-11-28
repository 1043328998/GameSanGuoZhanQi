class_name SlotsPanel
extends Node
## 存档槽面板（2026-11-01 存读档列表化）：⚙ 系统菜单「保存 / 读取」打开，同一面板两种模式。
## 数据层全在 system/save_system.gd（list_slots 元数据 / save_game 覆盖保存 / delete_slot 删除 /
## load_battle_from_save + Main.pending_load_path 读档），本文件只管行渲染与确认弹窗。
## 行 = 槽位主按钮（点=保存到/读取该槽）+ 删除按钮；覆盖/读取/删除均过 ConfirmationDialog。
## 使能规则与旧单存档一致：保存 = 玩家回合且非 busy 且非终局；读取 = 非 busy（终局后允许读档重开）。

var main: Main
var mode := "save"   # save / load（open_save / open_load 决定标题与行按钮语义）

var popup: PopupPanel
var title_label: Label
var rows_box: VBoxContainer
var hint_label: Label
var _confirm: ConfirmationDialog
var _pending := {}   # 确认弹窗待执行动作 {kind: overwrite/save/load/delete, slot: n, meta: str}


func build() -> void:
	popup = PopupPanel.new()
	popup.add_theme_stylebox_override("panel", UITheme.panel_style())
	UITheme.apply_chrome(popup)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	vbox.custom_minimum_size = Vector2(UITheme.SPX(620), 0)
	popup.add_child(vbox)

	title_label = Label.new()
	title_label.add_theme_font_size_override("font_size", UITheme.SPX(18))
	title_label.add_theme_color_override("font_color", UITheme.COLOR_TEXT)
	vbox.add_child(title_label)

	rows_box = VBoxContainer.new()
	rows_box.add_theme_constant_override("separation", 5)
	vbox.add_child(rows_box)

	hint_label = Label.new()
	hint_label.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	hint_label.add_theme_color_override("font_color", UITheme.COLOR_TEXT_DIM)
	hint_label.text = ""
	vbox.add_child(hint_label)

	var footer := HBoxContainer.new()
	footer.alignment = BoxContainer.ALIGNMENT_END
	var close_button := Button.new()
	close_button.text = main.text_db.plain("ui.slots.action.close")
	close_button.pressed.connect(close)
	footer.add_child(close_button)
	vbox.add_child(footer)
	main.add_child(popup)  # PopupPanel 默认隐藏，open_save/open_load 时 popup_centered()

	# 确认弹窗（覆盖/读取/删除共用一个，待执行动作存 _pending，confirmed 后分派）
	_confirm = ConfirmationDialog.new()
	_confirm.ok_button_text = main.text_db.plain("ui.slots.confirm.ok")
	_confirm.cancel_button_text = main.text_db.plain("ui.slots.confirm.cancel")
	_confirm.confirmed.connect(_on_confirmed)
	main.add_child(_confirm)


func open_save() -> void:
	mode = "save"
	title_label.text = main.text_db.plain("ui.slots.title.save")
	_refresh()
	popup.popup_centered()


func open_load() -> void:
	mode = "load"
	title_label.text = main.text_db.plain("ui.slots.title.load")
	_refresh()
	popup.popup_centered()


func close() -> void:
	if popup != null:
		popup.hide()
	_pending = {}


func is_open() -> bool:
	return popup != null and popup.visible


## Esc 关闭（_input 先于 main 的 _unhandled_input 触发，set_input_as_handled 防右键分派误触发）
func _input(event: InputEvent) -> void:
	if not is_open():
		return
	if event is InputEventKey and event.keycode == KEY_ESCAPE and event.pressed and not event.echo:
		close()
		get_viewport().set_input_as_handled()


# ---------------- 行渲染 ----------------

## 全量重建槽位行（每次打开/操作后调用；元数据经 saver.list_slots 现读，含旧档自动迁移）
func _refresh() -> void:
	for child: Node in rows_box.get_children():
		child.queue_free()
	hint_label.text = ""
	var tr := main.text_db
	for info: Dictionary in main.saver.list_slots():
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 5)

		var main_button := Button.new()
		main_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		main_button.text = _row_text(info)
		main_button.pressed.connect(_on_row_pressed.bind(int(info["slot"])))
		# 使能：保存需可操作；读取需槽位有效。损坏槽在保存模式可点（=覆盖写新档）
		if mode == "save":
			main_button.disabled = not _save_allowed()
		else:
			main_button.disabled = main.busy or not bool(info["valid"])
		row.add_child(main_button)

		var del_button := Button.new()
		del_button.text = "×"
		del_button.tooltip_text = tr.plain("ui.slots.action.delete.tooltip")
		del_button.disabled = not bool(info["exists"])
		del_button.pressed.connect(_on_delete_pressed.bind(int(info["slot"])))
		row.add_child(del_button)

		rows_box.add_child(row)


func _row_text(info: Dictionary) -> String:
	var tr := main.text_db
	var label := tr.plain("ui.slots.slot.name", {"n": int(info["slot"])})
	if not bool(info["exists"]):
		return label + " — " + tr.plain("ui.slots.slot.empty")
	if not bool(info["valid"]):
		return label + " — " + tr.plain("ui.slots.slot.corrupt")
	var time := str(info["saved_at"])
	if time.length() >= 19:
		time = time.substr(5, 14)  # "MM-DD HH:MM:SS"（年份对槽位列表是噪音）
	return label + " · " + tr.plain("ui.slots.slot.meta", {
		"level": str(info["level_name"]),
		"turn": int(info["turn_no"]),
		"time": time,
	})


## 行主按钮：保存模式 = 写档（占用槽先确认覆盖）；读取模式 = 读档（先确认，当前战局被替换）
func _on_row_pressed(slot: int) -> void:
	var tr := main.text_db
	if mode == "save":
		if not _save_allowed():
			hint_label.text = tr.plain("ui.slots.hint.cant_save")
			return
		var info := _slot_info(slot)
		if bool(info["exists"]) and bool(info["valid"]):
			_ask("overwrite", slot, tr.plain("ui.slots.confirm.overwrite",
				{"n": slot, "meta": _meta_brief(info)}))
		else:
			_do_save(slot)
	else:
		if main.busy:
			hint_label.text = tr.plain("ui.slots.hint.cant_load")
			return
		var info := _slot_info(slot)
		if not bool(info["valid"]):
			hint_label.text = tr.plain("ui.slots.hint.no_save")
			return
		_ask("load", slot, tr.plain("ui.slots.confirm.load",
			{"n": slot, "meta": _meta_brief(info)}))


func _on_delete_pressed(slot: int) -> void:
	_ask("delete", slot, main.text_db.plain("ui.slots.confirm.delete", {"n": slot}))


# ---------------- 动作与确认 ----------------

func _save_allowed() -> bool:
	return main.board != null and not main.busy \
		and main.game_manager != null and not main.game_manager.game_over \
		and main.game_manager.current == GameManager.Turn.PLAYER


func _slot_info(slot: int) -> Dictionary:
	for info: Dictionary in main.saver.list_slots():
		if int(info["slot"]) == slot:
			return info
	return {}


## 元数据一行摘要（确认弹窗用）：关卡 · 第N回合 · 时间
func _meta_brief(info: Dictionary) -> String:
	return main.text_db.plain("ui.slots.slot.meta", {
		"level": str(info["level_name"]),
		"turn": int(info["turn_no"]),
		"time": str(info["saved_at"]).substr(5, 14),
	})


func _ask(kind: String, slot: int, text: String) -> void:
	_pending = {"kind": kind, "slot": slot}
	_confirm.dialog_text = text
	_confirm.popup_centered()


func _on_confirmed() -> void:
	var kind := str(_pending.get("kind", ""))
	var slot := int(_pending.get("slot", 0))
	_pending = {}
	match kind:
		"overwrite", "save":
			_do_save(slot)
		"load":
			_do_load(slot)
		"delete":
			main.saver.delete_slot(slot)
			_refresh()


func _do_save(slot: int) -> void:
	main.saver.save_game(slot)
	hint_label.text = main.text_db.plain("ui.slots.hint.saved", {"n": slot})
	_refresh()


## 读档 = 复用生产读档路径：槽位路径进 static 变量 → 置 pending_load → 场景重载，
## 新实例 _ready 检测标志后经 load_battle_from_save(pending_load_path) 重建全场
func _do_load(slot: int) -> void:
	Main.pending_load = true
	Main.pending_load_path = SaveSystem.slot_path(slot)
	# 延迟一帧再重载：当前点击事件仍在分派中，立即重载会把整棵树连同视口一起拆掉，
	# 事件尾段进入 _unhandled_input 阶段时视口已不在树内，引擎报
	# "Condition '!is_inside_tree()' is true"（viewport.cpp _push_unhandled_input_internal）
	main.get_tree().reload_current_scene.call_deferred()
