@tool
extends VBoxContainer
## 关卡编辑器 dock 面板（场景/关卡分层 2026-11-15 重构）：
##   关卡页 = 单位（跨场景，scene 下标）+ 胜负条件 + AI 性格 + 场景引用列表（有序）；
##   场景页 = 地形笔刷 + 棋盘尺寸 + 美术底图/取景（assets/scenes/*.json）。
## 单位一律以角色档案（characters.json）为配置源：笔刷选角色 + 队伍/等级/体型覆盖，
## 关卡 JSON 写 {"character": id, ...}，同一 id 可重复放置生成多名同名单位；
## 旧内联 class 单位仍可打开/选中（显示「内联配置」），新放置不再产生。
## 保存一律产出分离格式：旧内联关卡保存时自动抽场景、伴随场景落盘 assets/scenes/。
## 本体不含编辑器 API，可被插件或 headless 测试直接实例化。

const LevelData = preload("res://addons/level_editor/level_data.gd")
const SceneData = preload("res://addons/level_editor/scene_data.gd")
const LevelCanvas = preload("res://addons/level_editor/level_canvas.gd")
const EventSection = preload("res://addons/level_editor/event_section.gd")
const DialogSection = preload("res://addons/level_editor/dialog_section.gd")
const SupplySection = preload("res://addons/level_editor/supply_section.gd")

# 文档类型：level = 关卡 JSON（levels/）；scene = 场景 JSON（assets/scenes/）
var doc_type := "level"
var data: RefCounted = null        # LevelData（关卡页）
var scene_data: RefCounted = null  # SceneData（场景页绑定）
var scene_shared := false          # 场景页绑定的是关卡的内嵌/伴随场景对象（编辑直达，不单独落盘）
var canvas: Control
var current_path := ""   # 当前页文档路径（未保存 = 空串）
var level_path := ""     # 关卡页文档路径（切场景页时暂存）
var dirty := false

# 模式：paint 地形笔刷 / place 单位放置 / select 选择迁移 / bg 背景取景
#（关卡页追加 camera 初始视角 / deploy 布阵配置，2026-11-15 视角/布阵批次）
var editor_mode := "paint"

# 地形笔刷（场景页）
var brush_type := "forest"  # plain / forest / obstacle（plain#1 = 擦除语义）
var brush_h := 1

# 单位笔刷（place 模式）
var u_team := "player"
var u_character := ""
var u_level := 1
var u_size := 1
var u_dir := "down"   # 单位出生朝向（up/down/left/right；与布阵槽位 dir 同值域，运行时缺省 down）
var _updating := false  # 程序化回填守卫（检查器/笔刷刷新时不触发写回）

# 布阵配置（deploy 模式）：子工具 slot 画槽位 / dir 定朝向 / bind 绑角色；
# deploy_dir/deploy_char 为 dir/bind 子工具的作用值（来自下拉）
var deploy_tool := "slot"
var deploy_dir := "up"
var deploy_char := ""   # "" = 自由槽（解绑）

# 目录（_ready 直读 data/*.json 真源）
var _characters: Array = []
var _char_index: Dictionary = {}  # 角色 id -> 档案
var _classes: Array = []
var _profiles: Array = []

# 控件
var _doc_opt: OptionButton         # 文档类型页签（关卡/场景）
var _name_row: HBoxContainer
var _name_edit: LineEdit
var _bg_row: HBoxContainer
var _bg_edit: LineEdit
# 目标字段编辑（批次④）：胜利/失败条件文本 + 回合上限（对应关卡 JSON objectives 段）
var _obj_row: HBoxContainer
var _obj_victory: LineEdit
var _obj_defeat: LineEdit
var _obj_limit: SpinBox
# 胜利类型行（objectives v2，2026-11-21）：机器判定 win.type + 参数控件（按类型显隐）
var _obj_win_row: HBoxContainer
var _obj_win_type: OptionButton
var _obj_win_refs: LineEdit       # kill_units：锚点 id，逗号分隔
var _obj_win_turns: SpinBox       # survive_turns：坚守回合数
var _obj_win_cells: LineEdit      # reach_cell：目标格 "x,y;x,y"
var _obj_win_all: OptionButton    # reach_cell：全部占据 / 任一抵达
# 战役行（2026-11-21 批次）：登记到 campaign.json（末章，幂等）+ 本关奖励角色编辑（直写 campaign.json）
var _campaign_row: HBoxContainer
var _campaign_register_btn: Button
var _campaign_unregister_btn: Button  # 取消登记：从 campaign.json 移除本关（幂等）
var _campaign_state: Label
var _auto_register_check: CheckButton  # 「保存时自动登记」开关：勾选后保存成功即登记（幂等），状态存 EditorSettings
var _reward_first: LineEdit       # 首通奖励：角色 id，逗号分隔
var _reward_repeat: LineEdit      # 重刷奖励：角色 id，逗号分隔
var _scene_row: HBoxContainer      # 场景引用列表条（关卡页）：页签 + 添加/移除
var _scene_opt: OptionButton
var _bg_dlg: FileDialog
var _mode_opt: OptionButton
var _profile_box: HBoxContainer
var _profile_opt: OptionButton
var _type_opt: OptionButton
var _h_opt: OptionButton
var _brush_row: HBoxContainer      # 地形笔刷行（场景页）
var _palette: VBoxContainer        # 单位笔刷面板（place 模式可见）
var _bg_tools: HBoxContainer       # 背景取景工具行（bg 模式可见，场景页）
var _char_opt: OptionButton        # 角色笔刷下拉
var _char_preview: Label
var _team_opt: OptionButton
var _level_spin: SpinBox
var _size_opt: OptionButton
var _inspector: VBoxContainer      # 属性检查器（select 模式有选中时可见）
var _ins_character: OptionButton
var _ins_team: OptionButton
var _ins_level: SpinBox
var _ins_size: OptionButton
var _ins_dir: OptionButton
var _ins_ref: LineEdit       # 关卡内唯一锚点 id（objectives v2 kill_units 定位用，空 = 省键）
# 单角色 AI 行（2026-11-26 AI 类型批次）：精确到单位的敌方 AI 配置，写入单位 "ai" 段
#（type/point/area/turns；全缺省 = 删键省存，与 dir/ref 同惯例。无 radius：警戒区恒 = 自身危险区）
var _ins_ai_row: HFlowContainer    # 单角色 AI 行（HFlow：整行 min 宽 = 最宽子控件，避免行宽撑爆 dock 列宽）
var _ins_ai_type: OptionButton
var _ins_ai_pt_box: HBoxContainer   # 目标点 x/y 组（坚守/前进可见；-1 = 未设置）
var _ins_ai_x: SpinBox
var _ins_ai_y: SpinBox
var _ins_ai_area_box: HBoxContainer  # 守卫区间两角点组（区间守卫可见；-1 = 未设置，退化炮台）
var _ins_ai_next: OptionButton      # 抵达后转 AI 下拉（区间守卫可见；空 = 常驻守卫，2026-11-29）
var _ins_ai_x1: SpinBox
var _ins_ai_y1: SpinBox
var _ins_ai_x2: SpinBox
var _ins_ai_y2: SpinBox
var _ins_ai_turns: SpinBox          # 生效回合数（全局回合计；0 = 永久，全类型可用）
# AI 总览（2026-11-27 批次）：当前场景敌方单位 AI 配置一览——非默认配置琥珀高亮、
# 缺目标点/目标点不可停留标红；点行跳「选择」模式并选中该单位（检查器直达改配置）
var _ai_sum_row: VBoxContainer
var _ai_sum_toggle: Button
var _ai_sum_list: ItemList
var _ai_sum_open := false
var _ins_x: SpinBox
var _ins_y: SpinBox
# 视角/布阵行（关卡页，camera/deploy 模式可见；2026-11-15 批次）
var _camera_row: HBoxContainer     # 视角行：当前中心坐标 + 清除
var _camera_label: Label
var _deploy_bar: VBoxContainer     # 布阵配置条：启用/上限/角色池/子工具
var _ev_scroll: ScrollContainer    # 事件编辑区滚动壳（2026-11-28 关卡事件二期收尾）
var _ev_section: VBoxContainer     # 事件编辑区本体（EventSection）
var _supply_scroll: ScrollContainer  # 辎重编辑区滚动壳（2026-11-29 辎重编辑区批次）
var _supply_section: VBoxContainer   # 辎重编辑区本体（SupplySection）
var _deploy_enable: CheckBox
var _deploy_cap: SpinBox
var _deploy_cap_warn: Label
var _roster_btn: Button
var _roster_dlg: PopupPanel
var _roster_list: ItemList
var _deploy_tool_opt: OptionButton
var _deploy_dir_opt: OptionButton
var _deploy_char_opt: OptionButton
var _deploy_hint: Label
var _msg: Label
var _size_row: HBoxContainer       # 尺寸行（场景页）
var _size_w: SpinBox
var _size_h: SpinBox
var _status: Label
var _open_dlg: FileDialog
var _save_dlg: FileDialog
var _scene_dlg: FileDialog         # 添加场景引用（打开场景 JSON）
var _new_dlg: ConfirmationDialog
var _new_name: LineEdit
var _new_w: SpinBox
var _new_h: SpinBox
var _resize_dlg: ConfirmationDialog
var _resize_label: Label
var _remove_scene_dlg: ConfirmationDialog
var _remove_scene_label: Label
var _unregister_dlg: ConfirmationDialog  # 取消登记确认（防误点把正式关移出战役）
var _unregister_label: Label
var _pending_scene_remove := -1
var _back_confirmed := false       # 场景页→关卡页切换的保存确认状态


func _ready() -> void:
	custom_minimum_size = Vector2(300, 460)
	_load_catalogs()
	_build_ui()
	if _characters.size() > 0:
		_char_opt.select(0)
		_on_palette_character(0)  # 默认选中第一个角色：预览属性 + 回填默认等级
	_new_level()  # 启动即给一块空白画布（分离格式关卡 + 未落盘伴随场景），打开/新建再换


# ---------------- 目录 ----------------

func _load_catalogs() -> void:
	_characters = []
	_char_index = {}
	var ch: Variant = LevelData.load_json("res://data/characters.json")
	if typeof(ch) == TYPE_DICTIONARY and typeof(ch.get("characters")) == TYPE_ARRAY:
		_characters = ch["characters"]
		for c: Variant in _characters:
			if typeof(c) == TYPE_DICTIONARY and c.has("id"):
				_char_index[str(c["id"])] = c
	var c: Variant = LevelData.load_json("res://data/classes.json")
	_classes = c if typeof(c) == TYPE_ARRAY else []
	var p: Variant = LevelData.load_json("res://data/ai_profiles.json")
	_profiles = []
	if typeof(p) == TYPE_DICTIONARY:
		for k: String in p:
			if not str(k).begins_with("_"):
				_profiles.append(str(k))


## 角色 id -> 档案；无则 {}
func _char_def(rid: String) -> Dictionary:
	return _char_index.get(rid, {})


## 角色所属兵种定义（数值预览用）；无则 {}
func _character_class_def(rid: String) -> Dictionary:
	var cid := str(_char_def(rid).get("class", ""))
	for c: Dictionary in _classes:
		if str(c.get("id", "")) == cid:
			return c
	return {}


## 角色所属兵种是否已屏蔽（classes.json editor_hidden，2026-11-19）：
## 屏蔽角色不进单位笔刷/角色池列表；关卡里已放置的旧单位不受影响。
func _char_class_hidden(rid: String) -> bool:
	return bool(_character_class_def(rid).get("editor_hidden", false))


## 角色 Lv1 属性一览（血/蓝/攻/防/技/移/射，tec/technique 通用）
func _character_stats_text(rid: String) -> String:
	return LevelData.class_stats_text(_character_class_def(rid))


func _fill_profiles(opt: OptionButton, current: String) -> void:
	opt.clear()
	opt.add_item("（无）")
	opt.set_item_metadata(0, "")
	var sel := 0
	for i: int in _profiles.size():
		opt.add_item(_profiles[i])
		opt.set_item_metadata(opt.item_count - 1, _profiles[i])
		if _profiles[i] == current:
			sel = opt.item_count - 1
	opt.select(sel)


# ---------------- UI 装配 ----------------

func _mk_label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	return l


func _mk_file_dlg(mode: FileDialog.FileMode, on_path: Callable) -> FileDialog:
	var d := FileDialog.new()
	d.file_mode = mode
	d.access = FileDialog.ACCESS_RESOURCES
	d.filters = PackedStringArray(["*.json ; JSON"])
	d.size = Vector2i(700, 500)
	d.file_selected.connect(on_path)
	add_child(d)
	return d


func _mk_team_opt() -> OptionButton:
	var opt := OptionButton.new()
	opt.add_item("玩家")
	opt.set_item_metadata(0, "player")
	opt.add_item("敌人")
	opt.set_item_metadata(1, "enemy")
	return opt


func _mk_character_opt() -> OptionButton:
	var opt := OptionButton.new()
	for c: Dictionary in _characters:
		var rid := str(c.get("id", "?"))
		if _char_class_hidden(rid):
			continue  # 旧兵种角色已屏蔽，不进笔刷
		opt.add_item("%s（%s）" % [c.get("name", "?"), rid])
		opt.set_item_metadata(opt.item_count - 1, rid)
	return opt


func _mk_size_opt() -> OptionButton:
	var opt := OptionButton.new()
	for s in range(1, 4):
		opt.add_item("%d×%d" % [s, s])
		opt.set_item_metadata(opt.item_count - 1, s)
	return opt


## 单位朝向下拉（与布阵槽位 dir 同一套四向值；缺省 down 面向玩家）
func _mk_dir_opt() -> OptionButton:
	var opt := OptionButton.new()
	for spec: Array in [["上", "up"], ["下", "down"], ["左", "left"], ["右", "right"]]:
		opt.add_item(spec[0])
		opt.set_item_metadata(opt.item_count - 1, spec[1])
	opt.select(1)  # 缺省 下
	return opt


## 当前页的活跃文档（duck type：LevelData 与 SceneData 的共同接口）
func _active_doc() -> RefCounted:
	return scene_data if doc_type == "scene" else data


func _build_ui() -> void:
	# 工具栏
	var bar := HBoxContainer.new()
	for spec: Array in [["新建", _on_new], ["打开…", _on_open], ["保存", _on_save], ["另存为…", _on_save_as]]:
		var b := Button.new()
		b.text = spec[0]
		b.pressed.connect(spec[1])
		bar.add_child(b)
	# 对话表编辑页（2026-11-28 三期）：弹窗自治（自带保存/重载），不占文档流
	var dlg_btn := Button.new()
	dlg_btn.text = "对话表"
	dlg_btn.pressed.connect(_on_dialog_table_pressed)
	bar.add_child(dlg_btn)
	# 文档类型页签（关卡/场景）：分层后两类 JSON 各归其位，编辑器双页签编辑
	_doc_opt = OptionButton.new()
	for spec: Array in [["level", "关卡"], ["scene", "场景"]]:
		_doc_opt.add_item(spec[1])
		_doc_opt.set_item_metadata(_doc_opt.item_count - 1, spec[0])
	_doc_opt.item_selected.connect(_on_doc_type_selected)
	bar.add_child(_mk_label("  文档"))
	bar.add_child(_doc_opt)
	add_child(bar)
	# 名称行（关卡名 / 场景名共用）
	_name_row = HBoxContainer.new()
	_name_row.add_child(_mk_label("名称"))
	_name_edit = LineEdit.new()
	_name_edit.size_flags_horizontal = SIZE_EXPAND_FILL
	_name_edit.text_changed.connect(_on_name_changed)
	_name_row.add_child(_name_edit)
	add_child(_name_row)
	# 背景底图行（场景页）：res:// 图片（可空）。画布与运行时把它等比铺到格子层之下
	_bg_row = HBoxContainer.new()
	_bg_row.add_child(_mk_label("背景"))
	_bg_edit = LineEdit.new()
	_bg_edit.size_flags_horizontal = SIZE_EXPAND_FILL
	_bg_edit.placeholder_text = "（无底图）"
	_bg_edit.text_changed.connect(_on_background_changed)
	_bg_row.add_child(_bg_edit)
	var bg_pick := Button.new()
	bg_pick.text = "选择…"
	bg_pick.pressed.connect(func() -> void: _bg_dlg.popup_centered())
	_bg_row.add_child(bg_pick)
	var bg_clear := Button.new()
	bg_clear.text = "清除"
	bg_clear.pressed.connect(func() -> void:
		_bg_edit.text = ""
		_on_background_changed(""))
	_bg_row.add_child(bg_clear)
	add_child(_bg_row)
	# 目标字段行（批次④，关卡页）：objectives 段——胜利条件 / 失败条件 / 回合上限（0 = 不限）
	_obj_row = HBoxContainer.new()
	_obj_row.add_child(_mk_label("胜利"))
	_obj_victory = LineEdit.new()
	_obj_victory.size_flags_horizontal = SIZE_EXPAND_FILL
	_obj_victory.text_changed.connect(_on_obj_victory_changed)
	_obj_row.add_child(_obj_victory)
	_obj_row.add_child(_mk_label("失败"))
	_obj_defeat = LineEdit.new()
	_obj_defeat.size_flags_horizontal = SIZE_EXPAND_FILL
	_obj_defeat.text_changed.connect(_on_obj_defeat_changed)
	_obj_row.add_child(_obj_defeat)
	_obj_row.add_child(_mk_label("回合上限"))
	_obj_limit = SpinBox.new()
	_obj_limit.min_value = 0
	_obj_limit.max_value = 99
	_obj_limit.tooltip_text = "0 = 不限回合"
	_obj_limit.value_changed.connect(_on_obj_limit_changed)
	_obj_row.add_child(_obj_limit)
	# AI 性格（关卡页，阶段 6 字段）
	_profile_box = HBoxContainer.new()
	_profile_box.add_child(_mk_label("AI性格"))
	_profile_opt = OptionButton.new()
	_fill_profiles(_profile_opt, "")
	_profile_opt.item_selected.connect(_on_profile_selected)
	_profile_box.add_child(_profile_opt)
	_obj_row.add_child(_profile_box)
	add_child(_obj_row)
	# 胜利类型行（objectives v2，2026-11-21）：win.type 机器判定 + 按类型显隐的参数控件；
	# 展示层文案仍在上一行「胜利」文本框（victory 键），二者分离不互相覆盖
	_obj_win_row = HBoxContainer.new()
	_obj_win_row.add_child(_mk_label("胜利类型"))
	_obj_win_type = OptionButton.new()
	for spec: Array in [["eliminate_all", "歼灭所有敌人"], ["kill_units", "击杀指定单位"],
			["survive_turns", "坚守回合"], ["reach_cell", "抵达目标格"]]:
		_obj_win_type.add_item(spec[1])
		_obj_win_type.set_item_metadata(_obj_win_type.item_count - 1, spec[0])
	_obj_win_type.item_selected.connect(_on_obj_win_type_selected)
	_obj_win_row.add_child(_obj_win_type)
	_obj_win_refs = LineEdit.new()
	_obj_win_refs.custom_minimum_size.x = 90
	_obj_win_refs.placeholder_text = "锚点id,逗号分隔"
	_obj_win_refs.tooltip_text = "kill_units：要击杀的单位锚点（单位检查器 ref 字段），至少一个"
	_obj_win_refs.text_changed.connect(func(_t: String) -> void: _commit_win_from_fields())
	_obj_win_row.add_child(_obj_win_refs)
	_obj_win_turns = SpinBox.new()
	_obj_win_turns.min_value = 1
	_obj_win_turns.max_value = 99
	_obj_win_turns.prefix = "坚守 "
	_obj_win_turns.suffix = " 回合"
	_obj_win_turns.tooltip_text = "survive_turns：撑满 N 个完整敌我轮次即胜（进入第 N+1 回合判定）"
	_obj_win_turns.value_changed.connect(func(_v: float) -> void: _commit_win_from_fields())
	_obj_win_row.add_child(_obj_win_turns)
	_obj_win_cells = LineEdit.new()
	_obj_win_cells.custom_minimum_size.x = 80
	_obj_win_cells.placeholder_text = "x,y;x,y"
	_obj_win_cells.tooltip_text = "reach_cell：目标格列表，分号分隔"
	_obj_win_cells.text_changed.connect(func(_t: String) -> void: _commit_win_from_fields())
	_obj_win_row.add_child(_obj_win_cells)
	_obj_win_all = OptionButton.new()
	_obj_win_all.add_item("全占满")
	_obj_win_all.add_item("任一抵达")
	_obj_win_all.item_selected.connect(func(_i: int) -> void: _commit_win_from_fields())
	_obj_win_row.add_child(_obj_win_all)
	add_child(_obj_win_row)
	# 战役行（2026-11-21 批次）：登记 + 奖励角色编辑。奖励归 campaign.json 所有，
	# 编辑直写该文件（不经关卡 dirty 流）；item/currency 端口预留条目不在此呈现（手改 JSON）
	_campaign_row = HBoxContainer.new()
	_campaign_row.add_child(_mk_label("战役"))
	_campaign_register_btn = Button.new()
	_campaign_register_btn.text = "登记到战役"
	_campaign_register_btn.tooltip_text = "把关卡路径追加到 campaign.json 末章（幂等；v1 旧格式自动升级 v2）"
	_campaign_register_btn.pressed.connect(_on_campaign_register)
	_campaign_row.add_child(_campaign_register_btn)
	_campaign_unregister_btn = Button.new()
	_campaign_unregister_btn.text = "取消登记"
	_campaign_unregister_btn.tooltip_text = "从 campaign.json 移除本关（末章/extras 内的本关节点，弹确认框；测试关用完即删）。奖励随节点一并移除"
	_campaign_unregister_btn.pressed.connect(_on_campaign_unregister)
	_campaign_row.add_child(_campaign_unregister_btn)
	_campaign_state = Label.new()
	_campaign_row.add_child(_campaign_state)
	_auto_register_check = CheckButton.new()
	_auto_register_check.text = "保存时自动登记"
	_auto_register_check.tooltip_text = "勾选后：保存关卡成功即自动登记到 campaign.json 末章（幂等，已登记不重复写）；勾选状态记忆在编辑器设置里"
	# 编辑器设置只在编辑器进程内可用：headless 测试（-s SceneTree）实例化本面板时
	# EditorInterface.get_editor_settings 不存在，会让 _ready 中途抛错、整面板不可用
	# （campaign 行 2026-11-21 批次实报：facing/画布用例全部静默中断）。守卫后开关缺省关，
	# 编辑器内行为不变
	var ers: EditorSettings = EditorInterface.get_editor_settings() if Engine.is_editor_hint() else null
	if ers != null and ers.has_setting("level_editor/auto_register_on_save"):
		_auto_register_check.button_pressed = bool(ers.get_setting("level_editor/auto_register_on_save"))
	_auto_register_check.toggled.connect(func(on: bool) -> void:
		if Engine.is_editor_hint():
			EditorInterface.get_editor_settings().set_setting("level_editor/auto_register_on_save", on))
	_campaign_row.add_child(_auto_register_check)
	_campaign_row.add_child(_mk_label("首通奖励"))
	_reward_first = LineEdit.new()
	_reward_first.custom_minimum_size.x = 80
	_reward_first.placeholder_text = "角色id,逗号分隔"
	_reward_first.tooltip_text = "首通一次性奖励（character 类，直写 campaign.json；留空清空该档）"
	_reward_first.focus_exited.connect(func() -> void: _on_reward_commit())
	_reward_first.text_submitted.connect(func(_t: String) -> void: _on_reward_commit())
	_campaign_row.add_child(_reward_first)
	_campaign_row.add_child(_mk_label("重刷奖励"))
	_reward_repeat = LineEdit.new()
	_reward_repeat.custom_minimum_size.x = 80
	_reward_repeat.placeholder_text = "角色id,逗号分隔"
	_reward_repeat.tooltip_text = "每次通关奖励（character 类，直写 campaign.json；留空清空该档）"
	_reward_repeat.focus_exited.connect(func() -> void: _on_reward_commit())
	_reward_repeat.text_submitted.connect(func(_t: String) -> void: _on_reward_commit())
	_campaign_row.add_child(_reward_repeat)
	add_child(_campaign_row)
	_bg_dlg = FileDialog.new()
	_bg_dlg.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_bg_dlg.access = FileDialog.ACCESS_RESOURCES
	_bg_dlg.filters = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp ; 图片资源"])
	_bg_dlg.current_dir = "res://assets/maps"
	_bg_dlg.size = Vector2i(700, 500)
	_bg_dlg.file_selected.connect(func(p: String) -> void:
		_bg_edit.text = p
		_on_background_changed(p))
	add_child(_bg_dlg)
	# 场景引用列表条（关卡页）：有序列表 = 阶段顺序；当前战斗 = 第 0 场
	_scene_row = HBoxContainer.new()
	_scene_row.add_child(_mk_label("场景"))
	_scene_opt = OptionButton.new()
	_scene_opt.size_flags_horizontal = SIZE_EXPAND_FILL
	_scene_opt.item_selected.connect(_on_scene_tab_selected)
	_scene_row.add_child(_scene_opt)
	var scene_add := Button.new()
	scene_add.text = "添加…"
	scene_add.pressed.connect(func() -> void: _scene_dlg.popup_centered())
	_scene_row.add_child(scene_add)
	var scene_del := Button.new()
	scene_del.text = "移除"
	scene_del.pressed.connect(_on_scene_remove_clicked)
	_scene_row.add_child(scene_del)
	add_child(_scene_row)
	_scene_dlg = FileDialog.new()
	_scene_dlg.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_scene_dlg.access = FileDialog.ACCESS_RESOURCES
	_scene_dlg.filters = PackedStringArray(["*.json ; 场景 JSON"])
	_scene_dlg.current_dir = "res://assets/scenes"
	_scene_dlg.size = Vector2i(700, 500)
	_scene_dlg.file_selected.connect(_on_scene_add_path)
	add_child(_scene_dlg)
	# 模式行
	var mode_row := HBoxContainer.new()
	mode_row.add_child(_mk_label("模式"))
	_mode_opt = OptionButton.new()
	_mode_opt.item_selected.connect(_on_mode_selected)
	mode_row.add_child(_mode_opt)
	add_child(mode_row)
	# 地形笔刷行（场景页）
	_brush_row = HBoxContainer.new()
	_brush_row.name = "TerrainBrushRow"
	_brush_row.add_child(_mk_label("笔刷"))
	_type_opt = OptionButton.new()
	for spec: Array in [["forest", "森林"], ["obstacle", "障碍"], ["plain", "平地"]]:
		_type_opt.add_item(spec[1])
		_type_opt.set_item_metadata(_type_opt.item_count - 1, spec[0])
	_type_opt.selected = 0
	_type_opt.item_selected.connect(func(i: int) -> void:
		if _type_opt != null and i >= 0 and i < _type_opt.item_count:
			brush_type = str(_type_opt.get_item_metadata(i)))
	_brush_row.add_child(_type_opt)
	_brush_row.add_child(_mk_label("高度"))
	_h_opt = OptionButton.new()
	var roman := ["Ⅰ", "Ⅱ", "Ⅲ", "Ⅳ"]
	for h in range(1, 5):
		_h_opt.add_item(roman[h - 1])
		_h_opt.set_item_metadata(_h_opt.item_count - 1, h)
	_h_opt.selected = 0
	_h_opt.item_selected.connect(func(i: int) -> void:
		if _h_opt != null and i >= 0 and i < _h_opt.item_count:
			brush_h = int(_h_opt.get_item_metadata(i)))
	_brush_row.add_child(_h_opt)
	var hint := _mk_label("  左键画/右键擦")
	hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	_brush_row.add_child(hint)
	add_child(_brush_row)
	# 背景取景工具行（bg 模式可见，场景页）：取景框重置/比例适配 + 操作提示
	_bg_tools = HBoxContainer.new()
	_bg_tools.name = "BgToolsRow"
	_bg_tools.add_child(_mk_label("取景"))
	var bg_reset := Button.new()
	bg_reset.text = "重置整图"
	bg_reset.pressed.connect(func() -> void: canvas.reset_bg_region())
	_bg_tools.add_child(bg_reset)
	var bg_fit := Button.new()
	bg_fit.text = "适配棋盘比例"
	bg_fit.pressed.connect(func() -> void: canvas.fit_bg_region_to_grid())
	_bg_tools.add_child(bg_fit)
	var bg_hint := _mk_label("  拖动平移·滚轮缩放·Ctrl+滚轮画布缩放")
	bg_hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	_bg_tools.add_child(bg_hint)
	_bg_tools.visible = false
	add_child(_bg_tools)
	_build_palette()
	_build_inspector()
	_build_camera_row()
	_build_deploy_bar()
	_build_ai_summary()
	_build_event_section()
	_build_supply_section()
	# 画布
	canvas = LevelCanvas.new()
	canvas.size_flags_vertical = SIZE_EXPAND_FILL
	canvas.paint_requested.connect(_on_paint)
	canvas.erase_requested.connect(_on_erase)
	canvas.hover_changed.connect(_on_canvas_hover)
	canvas.selection_changed.connect(_on_selection_changed)
	canvas.unit_move_requested.connect(_on_unit_move)
	canvas.delete_selected_requested.connect(_on_delete_selected)
	canvas.bg_region_changed.connect(_on_bg_region_changed)
	canvas.camera_set_requested.connect(_on_camera_set)
	canvas.camera_clear_requested.connect(_on_camera_clear)
	canvas.deploy_click_requested.connect(_on_deploy_click)
	canvas.event_cell_clicked.connect(_on_event_cell_clicked)
	canvas.supply_cell_clicked.connect(_on_supply_cell_clicked)
	# 角色引用单位的显示名归面板解析（画布纯视图不持目录）
	canvas.unit_display = func(u: Dictionary) -> Dictionary:
		var rid := str(u.get("character", ""))
		if rid != "" and _char_index.has(rid):
			var prof: Dictionary = _char_index[rid]
			return {"name": str(prof.get("name", rid)),
				"team": str(u.get("team", prof.get("team_default", "player")))}
		return {"name": str(u.get("name", u.get("class", "?"))), "team": str(u.get("team", "player"))}
	add_child(canvas)
	# 检查器挂在 canvas 之后（VBox 底部侧）：显隐只改 canvas 底边余量，画布原点/棋盘格不动，
	# 根治"点选单位/空格（select 模式取消选中）时检查器显隐把画布顶得上下跳"（2026-11-27 实报）
	add_child(_inspector)
	# 尺寸行（场景页）
	_size_row = HBoxContainer.new()
	_size_row.add_child(_mk_label("尺寸"))
	_size_w = SpinBox.new()
	_size_w.min_value = 4
	_size_w.max_value = 40
	_size_w.value = 12
	_size_row.add_child(_size_w)
	_size_row.add_child(_mk_label("×"))
	_size_h = SpinBox.new()
	_size_h.min_value = 4
	_size_h.max_value = 40
	_size_h.value = 10
	_size_row.add_child(_size_h)
	var apply_size := Button.new()
	apply_size.text = "应用"
	apply_size.pressed.connect(_on_resize_apply)
	_size_row.add_child(apply_size)
	add_child(_size_row)
	# 消息 + 状态栏
	_msg = Label.new()
	_msg.add_theme_color_override("font_color", Color(1.0, 0.75, 0.4))
	add_child(_msg)
	_status = Label.new()
	_status.add_theme_color_override("font_color", Color(1, 1, 1, 0.55))
	add_child(_status)
	# 对话框
	_open_dlg = _mk_file_dlg(FileDialog.FILE_MODE_OPEN_FILE, _on_open_path)
	_save_dlg = _mk_file_dlg(FileDialog.FILE_MODE_SAVE_FILE, _on_save_path)
	_new_dlg = ConfirmationDialog.new()
	_new_dlg.title = "新建"
	var form := VBoxContainer.new()
	_new_name = LineEdit.new()
	_new_name.text = "新关卡"
	_new_name.placeholder_text = "名称"
	form.add_child(_new_name)
	_new_w = SpinBox.new()
	_new_w.min_value = 4
	_new_w.max_value = 40
	_new_w.value = 12
	_new_w.prefix = "宽 "
	form.add_child(_new_w)
	_new_h = SpinBox.new()
	_new_h.min_value = 4
	_new_h.max_value = 40
	_new_h.value = 10
	_new_h.prefix = "高 "
	form.add_child(_new_h)
	_new_dlg.add_child(form)
	_new_dlg.confirmed.connect(_on_new_confirmed)
	add_child(_new_dlg)
	_resize_dlg = ConfirmationDialog.new()
	_resize_dlg.title = "应用尺寸（有裁剪）"
	_resize_label = Label.new()
	_resize_dlg.add_child(_resize_label)
	_resize_dlg.confirmed.connect(_on_resize_confirmed)
	add_child(_resize_dlg)
	_remove_scene_dlg = ConfirmationDialog.new()
	_remove_scene_dlg.title = "移除场景"
	_remove_scene_label = Label.new()
	_remove_scene_dlg.add_child(_remove_scene_label)
	_remove_scene_dlg.confirmed.connect(_on_scene_remove_confirmed)
	add_child(_remove_scene_dlg)
	_unregister_dlg = ConfirmationDialog.new()
	_unregister_dlg.title = "取消登记"
	_unregister_label = Label.new()
	_unregister_dlg.add_child(_unregister_label)
	_unregister_dlg.confirmed.connect(_on_campaign_unregister_confirmed)
	add_child(_unregister_dlg)
	# 初始页签态
	_rebuild_mode_opt()
	_apply_doc_type_ui()


## 单位笔刷面板（place 模式可见，关卡页）
func _build_palette() -> void:
	_palette = VBoxContainer.new()
	_palette.name = "UnitPalette"
	var row1 := HBoxContainer.new()
	row1.add_child(_mk_label("队伍"))
	_team_opt = _mk_team_opt()
	_team_opt.item_selected.connect(func(i: int) -> void:
		if _team_opt != null and i >= 0 and i < _team_opt.item_count:
			u_team = str(_team_opt.get_item_metadata(i)))
	row1.add_child(_team_opt)
	row1.add_child(_mk_label("体型"))
	_size_opt = _mk_size_opt()
	_size_opt.item_selected.connect(func(i: int) -> void:
		if _size_opt != null and i >= 0 and i < _size_opt.item_count:
			u_size = int(_size_opt.get_item_metadata(i))
			canvas.place_size = u_size)
	row1.add_child(_size_opt)
	row1.add_child(_mk_label("等级"))
	_level_spin = SpinBox.new()
	_level_spin.min_value = 1
	_level_spin.max_value = 20
	_level_spin.value = 1
	_level_spin.value_changed.connect(func(v: float) -> void: u_level = int(v))
	row1.add_child(_level_spin)
	row1.add_child(_mk_label("朝向"))
	var dir_opt := _mk_dir_opt()
	dir_opt.item_selected.connect(func(i: int) -> void:
		if i >= 0 and i < dir_opt.item_count:
			u_dir = str(dir_opt.get_item_metadata(i)))
	row1.add_child(dir_opt)
	_palette.add_child(row1)
	var row2 := HBoxContainer.new()
	row2.add_child(_mk_label("角色"))
	_char_opt = _mk_character_opt()
	_char_opt.item_selected.connect(_on_palette_character)
	row2.add_child(_char_opt)
	_palette.add_child(row2)
	_char_preview = Label.new()
	_char_preview.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_char_preview.add_theme_color_override("font_color", Color(1, 1, 1, 0.6))
	_palette.add_child(_char_preview)
	var hint2 := _mk_label("左键放置（绿=合法 红=非法）· 右键移除光标下单位；同一角色可重复放置")
	hint2.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	hint2.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_palette.add_child(hint2)
	_palette.visible = false
	add_child(_palette)


## 属性检查器（select 模式有选中时可见，关卡页）
func _build_inspector() -> void:
	_inspector = VBoxContainer.new()
	_inspector.name = "UnitInspector"
	var row1 := HFlowContainer.new()   # 流式：行 min 宽 = 最宽单控件，不随整行累加撑开 dock 列宽
	row1.add_child(_mk_label("角色"))
	_ins_character = _mk_character_opt()
	_ins_character.item_selected.connect(_on_inspector_character)
	row1.add_child(_ins_character)
	row1.add_child(_mk_label("队伍"))
	_ins_team = _mk_team_opt()
	_ins_team.item_selected.connect(func(_i: int) -> void: _apply_inspector())
	row1.add_child(_ins_team)
	_inspector.add_child(row1)
	var row2 := HFlowContainer.new()   # 同上：等级/体型/朝向/锚点/删除 共 12 个子控件，横排累加 min 宽约 700px 会顶宽 dock
	row2.add_child(_mk_label("等级"))
	_ins_level = SpinBox.new()
	_ins_level.min_value = 1
	_ins_level.max_value = 20
	_ins_level.value_changed.connect(func(_v: float) -> void: _apply_inspector())
	_wire_spin_focus_commit(_ins_level)  # 同失焦提交口径（2026-11-27）
	row2.add_child(_ins_level)
	row2.add_child(_mk_label("体型"))
	_ins_size = _mk_size_opt()
	_ins_size.item_selected.connect(func(_i: int) -> void: _apply_inspector())
	row2.add_child(_ins_size)
	row2.add_child(_mk_label("朝向"))
	_ins_dir = _mk_dir_opt()
	_ins_dir.item_selected.connect(func(_i: int) -> void: _apply_inspector())
	row2.add_child(_ins_dir)
	row2.add_child(_mk_label("ref"))
	_ins_ref = LineEdit.new()
	_ins_ref.custom_minimum_size.x = 55
	_ins_ref.placeholder_text = "锚点"
	_ins_ref.tooltip_text = "关卡内唯一锚点 id（胜利类型=击杀指定单位 时的定位键），留空 = 普通单位"
	_ins_ref.text_changed.connect(func(_t: String) -> void: _apply_inspector())
	row2.add_child(_ins_ref)
	row2.add_child(_mk_label("锚点"))
	_ins_x = SpinBox.new()
	_ins_x.min_value = 0
	_ins_x.max_value = 99
	_ins_x.prefix = "x "
	_ins_x.value_changed.connect(func(_v: float) -> void: _apply_inspector())
	row2.add_child(_ins_x)
	_ins_y = SpinBox.new()
	_ins_y.min_value = 0
	_ins_y.max_value = 99
	_ins_y.prefix = "y "
	_ins_y.value_changed.connect(func(_v: float) -> void: _apply_inspector())
	row2.add_child(_ins_y)
	var del_btn := Button.new()
	del_btn.text = "删除单位"
	del_btn.tooltip_text = "或选中后按 Delete / Backspace"
	del_btn.pressed.connect(_on_delete_selected)
	row2.add_child(del_btn)
	_inspector.add_child(row2)
	# ---- 单角色 AI 行（2026-11-26 AI 类型批次）：整行仅敌方单位可见 ----
	_ins_ai_row = HFlowContainer.new()   # 同上：AI 行敌方/玩家切换显隐时不再顶宽 dock
	_ins_ai_row.add_child(_mk_label("AI"))
	_ins_ai_type = OptionButton.new()
	for spec: Array in [["default", "默认"], ["hold", "坚守原地"], ["advance", "向目标点移动"],
			["turret", "炮台"], ["alert", "警戒"], ["guard", "区间守卫"]]:
		_ins_ai_type.add_item(spec[1])
		_ins_ai_type.set_item_metadata(_ins_ai_type.item_count - 1, spec[0])
	_ins_ai_type.tooltip_text = "坚守/前进需配目标点（-1 = 未设置，退化为炮台/默认）；警戒触发区 = 自身危险区（与画面危险区显示一致）；区间守卫需配区间两角点（全程不出区间，无区间退化炮台）；回合 0 = 永久，到期自动转默认"
	# 换类型先写回（按旧类型口径收集字段）再刷显隐，避免残留 point 被下一类型误收
	_ins_ai_type.item_selected.connect(func(_i: int) -> void:
		_apply_inspector()
		_refresh_ai_row_ui())
	_ins_ai_row.add_child(_ins_ai_type)
	_ins_ai_pt_box = HBoxContainer.new()
	_ins_ai_pt_box.add_child(_mk_label("目标点"))
	_ins_ai_x = _mk_coord_spin("x ")
	_ins_ai_x.value_changed.connect(func(_v: float) -> void: _apply_inspector())
	_ins_ai_pt_box.add_child(_ins_ai_x)
	_ins_ai_y = _mk_coord_spin("y ")
	_ins_ai_y.value_changed.connect(func(_v: float) -> void: _apply_inspector())
	_ins_ai_pt_box.add_child(_ins_ai_y)
	_ins_ai_row.add_child(_ins_ai_pt_box)
	# 守卫区间两角点（区间守卫可见；与目标点同 -1 = 未设置语义）
	_ins_ai_area_box = HBoxContainer.new()
	_ins_ai_area_box.add_child(_mk_label("区间"))
	_ins_ai_x1 = _mk_coord_spin("x1 ")
	_ins_ai_x1.value_changed.connect(func(_v: float) -> void: _apply_inspector())
	_ins_ai_area_box.add_child(_ins_ai_x1)
	_ins_ai_y1 = _mk_coord_spin("y1 ")
	_ins_ai_y1.value_changed.connect(func(_v: float) -> void: _apply_inspector())
	_ins_ai_area_box.add_child(_ins_ai_y1)
	_ins_ai_x2 = _mk_coord_spin("x2 ")
	_ins_ai_x2.value_changed.connect(func(_v: float) -> void: _apply_inspector())
	_ins_ai_area_box.add_child(_ins_ai_x2)
	_ins_ai_y2 = _mk_coord_spin("y2 ")
	_ins_ai_y2.value_changed.connect(func(_v: float) -> void: _apply_inspector())
	_ins_ai_area_box.add_child(_ins_ai_y2)
	_ins_ai_row.add_child(_ins_ai_area_box)
	# 抵达后转（2026-11-29，仅区间守卫可见）：守卫巡逻抵达区间中心后一次性切换的 AI，无 = 常驻守卫
	_ins_ai_next = OptionButton.new()
	_ins_ai_next.add_item("无（常驻守卫）")
	_ins_ai_next.set_item_metadata(_ins_ai_next.item_count - 1, "")
	for spec: Array in [["default", "自由（评分追击）"], ["turret", "炮台"], ["hold", "坚守原地"],
			["advance", "向目标点移动"], ["alert", "警戒"]]:
		_ins_ai_next.add_item(spec[1])
		_ins_ai_next.set_item_metadata(_ins_ai_next.item_count - 1, spec[0])
	_ins_ai_next.tooltip_text = "守卫巡逻抵达区间中心后一次性转为所选 AI（新 AI 下一回合接管）；无 = 常驻守卫"
	_ins_ai_next.item_selected.connect(func(_i: int) -> void: _apply_inspector())
	_ins_ai_row.add_child(_ins_ai_next)
	_ins_ai_row.add_child(_mk_label("回合"))
	_ins_ai_turns = SpinBox.new()
	_ins_ai_turns.min_value = 0
	_ins_ai_turns.max_value = 99
	_ins_ai_turns.tooltip_text = "生效回合数（全局回合计），0 = 永久；到期自动转默认"
	_ins_ai_turns.value_changed.connect(func(_v: float) -> void: _apply_inspector())
	_ins_ai_row.add_child(_ins_ai_turns)
	# 失焦提交（2026-11-27 实报修复）：引擎 SpinBox 只认 Enter 提交，点击别处静默丢输入
	_wire_spin_focus_commit(_ins_ai_x)
	_wire_spin_focus_commit(_ins_ai_y)
	_wire_spin_focus_commit(_ins_ai_turns)
	_wire_spin_focus_commit(_ins_ai_x1)
	_wire_spin_focus_commit(_ins_ai_y1)
	_wire_spin_focus_commit(_ins_ai_x2)
	_wire_spin_focus_commit(_ins_ai_y2)
	_inspector.add_child(_ins_ai_row)
	_inspector.visible = false
	# 注意：此处不 add_child——挂到 VBox 的顺序在 _build_ui 里紧随 canvas 之后（见该处注释）


## SpinBox 失焦提交：引擎行为 = 行内文本仅 Enter 提交，失焦静默丢弃（2026-11-27 实报：
## 输入回合数后点别处即复原，被迫每改一次按一次 Enter）——失焦时手动把文本写回 value，
## 值相同不触发 value_changed，天然无副作用
func _wire_spin_focus_commit(s: SpinBox) -> void:
	var le := s.get_line_edit()
	le.focus_exited.connect(func() -> void:
		s.value = le.text.to_float())


## AI 目标点坐标 SpinBox（-1 = 未设置语义）
func _mk_coord_spin(prefix: String) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = -1
	s.max_value = 99
	s.prefix = prefix
	s.tooltip_text = "-1 = 未设置"
	return s


## 视角行（camera 模式可见，关卡页）：当前中心格坐标 + 清除（右键同效）
func _build_camera_row() -> void:
	_camera_row = HBoxContainer.new()
	_camera_row.name = "CameraRow"
	_camera_row.add_child(_mk_label("视角中心"))
	_camera_label = Label.new()
	_camera_label.add_theme_color_override("font_color", Color(1.0, 0.85, 0.4))
	_camera_row.add_child(_camera_label)
	var clear_btn := Button.new()
	clear_btn.text = "清除"
	clear_btn.tooltip_text = "或视角模式下右键点击画布"
	clear_btn.pressed.connect(_on_camera_clear)
	_camera_row.add_child(clear_btn)
	var hint := _mk_label("  左键点击/拖动取景框中心 · 缩放随进关默认机位")
	hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	_camera_row.add_child(hint)
	_camera_row.visible = false
	add_child(_camera_row)


## 布阵配置条（deploy 模式可见，关卡页）：启用/上限/角色池 + 子工具（画槽位/定朝向/绑角色）
func _build_deploy_bar() -> void:
	_deploy_bar = VBoxContainer.new()
	_deploy_bar.name = "DeployBar"
	var row1 := HBoxContainer.new()
	_deploy_enable = CheckBox.new()
	_deploy_enable.text = "启用布阵"
	_deploy_enable.tooltip_text = "勾选 = 本关带布阵阶段（关卡 JSON 写入 deploy 段）；取消 = 整段删除"
	_deploy_enable.toggled.connect(_on_deploy_enabled_toggled)
	row1.add_child(_deploy_enable)
	row1.add_child(_mk_label("上限"))
	_deploy_cap = SpinBox.new()
	_deploy_cap.min_value = 0
	_deploy_cap.max_value = 99
	_deploy_cap.tooltip_text = "自由上阵上限（0 = 按自由槽位数）；强制上阵（绑定槽）不占上限"
	_deploy_cap.value_changed.connect(_on_deploy_cap_changed)
	row1.add_child(_deploy_cap)
	_deploy_cap_warn = Label.new()
	_deploy_cap_warn.add_theme_color_override("font_color", Color(1.0, 0.55, 0.35))
	row1.add_child(_deploy_cap_warn)
	_roster_btn = Button.new()
	_roster_btn.text = "角色池…"
	_roster_btn.tooltip_text = "自由可选角色池（暂定默认全部角色）"
	_roster_btn.pressed.connect(func() -> void: _sync_roster_list(); _roster_dlg.popup_centered())
	row1.add_child(_roster_btn)
	_deploy_bar.add_child(row1)
	var row2 := HBoxContainer.new()
	row2.add_child(_mk_label("子工具"))
	_deploy_tool_opt = OptionButton.new()
	for spec: Array in [["slot", "画槽位"], ["dir", "定朝向"], ["bind", "绑角色"]]:
		_deploy_tool_opt.add_item(spec[1])
		_deploy_tool_opt.set_item_metadata(_deploy_tool_opt.item_count - 1, spec[0])
	_deploy_tool_opt.item_selected.connect(_on_deploy_tool_selected)
	row2.add_child(_deploy_tool_opt)
	_deploy_dir_opt = OptionButton.new()
	for spec: Array in [["up", "↑ 上"], ["down", "↓ 下"], ["left", "← 左"], ["right", "→ 右"]]:
		_deploy_dir_opt.add_item(spec[1])
		_deploy_dir_opt.set_item_metadata(_deploy_dir_opt.item_count - 1, spec[0])
	_deploy_dir_opt.item_selected.connect(func(i: int) -> void:
		if _deploy_dir_opt != null and i >= 0 and i < _deploy_dir_opt.item_count:
			deploy_dir = str(_deploy_dir_opt.get_item_metadata(i)))
	row2.add_child(_deploy_dir_opt)
	_deploy_char_opt = OptionButton.new()
	_deploy_char_opt.add_item("（自由 / 解绑）")
	_deploy_char_opt.set_item_metadata(0, "")
	for c: Dictionary in _characters:
		var rid := str(c.get("id", "?"))
		_deploy_char_opt.add_item("%s（%s）" % [c.get("name", "?"), rid])
		_deploy_char_opt.set_item_metadata(_deploy_char_opt.item_count - 1, rid)
	_deploy_char_opt.item_selected.connect(func(i: int) -> void:
		if _deploy_char_opt != null and i >= 0 and i < _deploy_char_opt.item_count:
			deploy_char = str(_deploy_char_opt.get_item_metadata(i)))
	row2.add_child(_deploy_char_opt)
	_deploy_bar.add_child(row2)
	# 提示独占整行（不放 row2 的 HBox 里）：自动换行 Label 在 HBox 内会被挤到一字宽，
	# CJK 逐字折行把最小高度撑爆 → 整行被纵向拉满、两个下拉跟着拉伸变形，
	# 编辑器 dock 反复重排直接卡死界面（2026-11-18 实报修复）
	_deploy_hint = Label.new()
	_deploy_hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	_deploy_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_deploy_bar.add_child(_deploy_hint)
	# 角色池弹窗：多选列表 + 全选/清空
	_roster_dlg = PopupPanel.new()
	_roster_dlg.size = Vector2i(320, 420)
	var rv := VBoxContainer.new()
	rv.add_child(_mk_label("自由可选角色池（全选 = 全部角色，暂定口径）"))
	_roster_list = ItemList.new()
	_roster_list.size_flags_vertical = SIZE_EXPAND_FILL
	_roster_list.select_mode = ItemList.SELECT_MULTI
	for c: Dictionary in _characters:
		if _char_class_hidden(str(c.get("id", ""))):
			continue  # 旧兵种角色已屏蔽，不进角色池
		_roster_list.add_item("%s（%s）" % [c.get("name", "?"), c.get("id", "?")])
		_roster_list.set_item_metadata(_roster_list.item_count - 1, str(c.get("id", "")))
	rv.add_child(_roster_list)
	var rb := HBoxContainer.new()
	var all_btn := Button.new()
	all_btn.text = "全选"
	all_btn.pressed.connect(func() -> void:
		for i: int in _roster_list.item_count:
			_roster_list.select(i, false)
		_commit_roster())
	rb.add_child(all_btn)
	var none_btn := Button.new()
	none_btn.text = "清空"
	none_btn.pressed.connect(func() -> void:
		_roster_list.deselect_all()
		_commit_roster())
	rb.add_child(none_btn)
	var done_btn := Button.new()
	done_btn.text = "完成"
	done_btn.pressed.connect(func() -> void: _commit_roster(); _roster_dlg.hide())
	rb.add_child(done_btn)
	rv.add_child(rb)
	_roster_dlg.add_child(rv)
	add_child(_roster_dlg)  # PopupPanel 需进树
	_deploy_bar.visible = false
	add_child(_deploy_bar)
	_apply_deploy_tool_ui()


## AI 总览条（2026-11-27 批次，关卡页常驻）：折叠按钮 + 列表；构建后内容经 _refresh_ai_summary 填
## 事件编辑区（2026-11-28 关卡事件二期收尾，方案 §5）：events 段可视化编辑。
## 挂 ScrollContainer 滚动壳（条目深时可滚）；可见性同 camera/deploy 由模式流管理。
## 对话表编辑弹窗（2026-11-28 三期）：首次点击懒构建；Window 关闭 = 隐藏（编辑态保留，
## 未保存修改在窗内状态行提示，重载有丢弃确认）。与关卡文档流完全无关，不占 dirty。
var _dlg_window: Window = null
var _dlg_section: DialogSection = null


func _on_dialog_table_pressed() -> void:
	if _dlg_window == null:
		_dlg_window = Window.new()
		_dlg_window.title = "对话表编辑（data/dialogs.json）"
		_dlg_window.size = Vector2i(560, 540)
		_dlg_window.close_requested.connect(func() -> void: _dlg_window.hide())
		var sc := ScrollContainer.new()
		# Window 不做容器排布：锚点必须显式拉满，否则内容 0×0 = 弹窗空白
		sc.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_dlg_section = DialogSection.new()
		_dlg_section.size_flags_horizontal = SIZE_EXPAND_FILL
		# 落盘/重载即刷新事件编辑区下拉：事件界面的对话可选清单跟对话表实时一致
		_dlg_section.table_saved.connect(_on_dialog_table_saved)
		sc.add_child(_dlg_section)
		_dlg_window.add_child(sc)
		add_child(_dlg_window)
	_dlg_section.refresh()  # 未改动才从盘重载；有改动保留现场
	_dlg_window.popup_centered()


## 对话表保存/重载落盘后：事件编辑区的对话（与特效）下拉从盘重读重建，
## 新增/重命名/删除的对话即刻进入可选清单（editor_panel 是唯一宿主接线点）
func _on_dialog_table_saved() -> void:
	if _ev_section != null:
		_ev_section.refresh_dialog_catalogs()


func _build_event_section() -> void:
	_ev_scroll = ScrollContainer.new()
	_ev_scroll.name = "EventScroll"
	_ev_scroll.size_flags_vertical = SIZE_EXPAND_FILL
	_ev_section = EventSection.new()
	_ev_section.size_flags_horizontal = SIZE_EXPAND_FILL
	_ev_section.setup(
		func() -> Dictionary: return data.doc if data != null else {},
		func() -> void: _mark_dirty(),
		func(t: String) -> void: _set_msg(t),
		func() -> Array:
			var out: Array = []
			for c: Variant in _characters:
				if typeof(c) == TYPE_DICTIONARY and str((c as Dictionary).get("id", "")) != "":
					out.append(str((c as Dictionary)["id"]))
			return out,
		func() -> Array:
			var out: Array = []
			for c: Variant in _classes:
				if typeof(c) == TYPE_DICTIONARY and str((c as Dictionary).get("id", "")) != "":
					out.append(str((c as Dictionary)["id"]))
			return out)
	_ev_scroll.add_child(_ev_section)
	_ev_scroll.visible = false
	add_child(_ev_scroll)

## 辎重编辑区（2026-11-29 批次）：supply 段可视化编辑（启用/经济/限制/复阵/支援点/占领点/全局技能）。
## 挂 ScrollContainer 滚动壳；可见性同 events 由模式流管理（supply 模式）；坐标表单口径，无画布拾格。
func _build_supply_section() -> void:
	_supply_scroll = ScrollContainer.new()
	_supply_scroll.name = "SupplyScroll"
	_supply_scroll.size_flags_vertical = SIZE_EXPAND_FILL
	_supply_section = SupplySection.new()
	_supply_section.size_flags_horizontal = SIZE_EXPAND_FILL
	_supply_section.setup(
		func() -> Dictionary: return data.doc if data != null else {},
		func() -> RefCounted: return data,
		func() -> void: _mark_dirty(),
		func(t: String) -> void: _set_msg(t))
	_supply_scroll.add_child(_supply_section)
	_supply_scroll.visible = false
	add_child(_supply_scroll)


func _build_ai_summary() -> void:
	_ai_sum_row = VBoxContainer.new()
	_ai_sum_row.name = "AiSummaryRow"
	_ai_sum_toggle = Button.new()
	_ai_sum_toggle.text = "AI 总览"
	_ai_sum_toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_ai_sum_toggle.tooltip_text = "当前场景敌方单位 AI 配置一览；红 = 配置有误（缺目标点/目标点不可停留）；点行选中该单位"
	_ai_sum_toggle.pressed.connect(func() -> void:
		_ai_sum_open = not _ai_sum_open
		_refresh_ai_summary())
	_ai_sum_row.add_child(_ai_sum_toggle)
	_ai_sum_list = ItemList.new()
	_ai_sum_list.custom_minimum_size = Vector2(0, 140)
	_ai_sum_list.size_flags_vertical = SIZE_EXPAND_FILL
	_ai_sum_list.allow_reselect = true
	_ai_sum_list.item_selected.connect(_on_ai_sum_selected)
	_ai_sum_list.visible = false
	_ai_sum_row.add_child(_ai_sum_list)
	add_child(_ai_sum_row)


# ---------------- 文档绑定（关卡页 / 场景页） ----------------

func _bind_level(d: RefCounted, path: String) -> void:
	data = d
	level_path = path
	current_path = path
	dirty = false
	canvas.bind(data)
	_name_edit.text = data.get_level_name()
	_fill_profiles(_profile_opt, str(data.doc.get("ai_profile", "")))
	# 目标字段回填（批次④）：objectives 段必已补齐，逐字段灌入编辑控件
	var obj: Dictionary = data.doc.get("objectives", LevelData.default_objectives())
	_obj_victory.text = str(obj.get("victory", ""))
	_obj_defeat.text = str(obj.get("defeat", ""))
	_obj_limit.value = int(obj.get("turn_limit", 0))
	_refresh_win_ui()
	_refresh_campaign_ui()
	_refresh_scene_tabs()
	_refresh_camera_label()
	_refresh_deploy_ui()
	_on_selection_changed(-1)
	if data.scene == null:
		_set_msg("⚠ 场景文件缺失：%s\n无法放置单位，请先「添加…」或修复路径" % data.scene_path)
	else:
		_set_msg("")
	_update_status()


## 场景页绑定：关卡场景已落盘 → 从文件载入独立文档（可 dirty、单独保存）；
## 未落盘伴随场景 → 共享关卡里的场景对象（编辑直达，保存随关卡走）
func _bind_scene(s: RefCounted, path: String) -> void:
	if s == null:
		_set_msg("⚠ 无可用场景（场景文件缺失或尚未创建）")
		return
	scene_data = s
	scene_shared = path == ""
	current_path = path
	dirty = false
	canvas.bind(scene_data)
	_name_edit.text = scene_data.get_scene_name()
	_bg_edit.text = scene_data.get_background()
	_size_w.value = scene_data.get_grid_width()
	_size_h.value = scene_data.get_grid_height()
	_on_selection_changed(-1)
	_set_msg("")
	_update_status()


func _new_level() -> void:
	_bind_level(LevelData.create_split("新关卡", LevelData.DEFAULT_WIDTH, LevelData.DEFAULT_HEIGHT), "")


func _new_scene() -> void:
	_bind_scene(SceneData.create("新场景", SceneData.DEFAULT_WIDTH, SceneData.DEFAULT_HEIGHT), "")


## 场景引用页签刷新（关卡页）
func _refresh_scene_tabs() -> void:
	if _scene_opt == null or data == null:
		return
	_scene_opt.clear()
	var paths: Array = data.get_scene_paths()
	for i: int in paths.size():
		_scene_opt.add_item("场景 %d：%s" % [i + 1, str(paths[i]).get_file()])
		_scene_opt.set_item_metadata(_scene_opt.item_count - 1, i)
	if paths.is_empty():
		_scene_opt.add_item("（未关联场景）")
		_scene_opt.set_item_metadata(0, -1)
		_scene_opt.select(0)
	else:
		_scene_opt.select(clampi(data.scene_index, 0, paths.size() - 1))


# ---------------- 页签切换与可见性 ----------------

## 弹窗被「返回关卡页」与「移除场景」复用：弹出前清空旧连接。
## ONE_SHOT 连接只有信号真正触发才断开（如按取消后 confirmed 仍残留），
## 不清空会导致再次 connect 时报 "Signal is already connected"。
func _reset_remove_scene_dlg_connections() -> void:
	for cb: Dictionary in _remove_scene_dlg.confirmed.get_connections():
		_remove_scene_dlg.confirmed.disconnect(cb.callable)
	for cb: Dictionary in _remove_scene_dlg.canceled.get_connections():
		_remove_scene_dlg.canceled.disconnect(cb.callable)


func _on_doc_type_selected(i: int) -> void:
	if _doc_opt == null or i < 0 or i >= _doc_opt.item_count:
		return
	var t := str(_doc_opt.get_item_metadata(i))
	if t == doc_type:
		return
	# 离开场景页：文件型场景有未保存修改 → 确认保存（确定=保存并返回，取消=留在场景页）
	if doc_type == "scene" and scene_data != null and dirty and not scene_shared:
		_back_confirmed = false
		_remove_scene_label.text = "场景有未保存修改。\n确定 = 保存并返回关卡页；取消 = 留在场景页。"
		# 复用确认弹窗：文案按本次语义替换
		_remove_scene_dlg.title = "返回关卡页"
		_reset_remove_scene_dlg_connections()
		_remove_scene_dlg.confirmed.connect(_on_leave_scene_save_confirmed, CONNECT_ONE_SHOT)
		_remove_scene_dlg.canceled.connect(_on_leave_scene_save_canceled, CONNECT_ONE_SHOT)
		_remove_scene_dlg.popup_centered()
		# 延迟切换：确认/取消回调里再继续
		_pending_doc_type = t
		return
	_switch_doc_type(t)


var _pending_doc_type := ""


func _on_leave_scene_save_confirmed() -> void:
	if scene_data != null and current_path != "":
		if scene_data.save_to_file(current_path):
			dirty = false
			# 关卡若引用此场景文件：重绑读回最新底图
			if data != null and data.scene_path == current_path:
				data.set_scene_index(data.scene_index)
	_switch_doc_type(_pending_doc_type)


func _on_leave_scene_save_canceled() -> void:
	# 留在场景页：复位页签下拉显示
	if _doc_opt != null:
		_doc_opt.select(0)


func _switch_doc_type(t: String) -> void:
	if t == "scene":
		level_path = current_path
		doc_type = "scene"
		if data == null:
			_new_scene()
		elif data.scene == null:
			# 场景文件缺失且无伴随场景：没有可编辑的场景对象，留在关卡页
			doc_type = "level"
			_set_msg("⚠ 场景文件缺失：%s\n请先「添加…」场景或修复路径" % data.scene_path)
			_doc_opt.select(0)
			return
		elif data.scene_path != "" and FileAccess.file_exists(data.scene_path):
			var s: RefCounted = SceneData.load_from_file(data.scene_path)
			if s != null:
				_bind_scene(s, data.scene_path)
			else:
				_set_msg("⚠ 场景 JSON 解析失败：%s" % data.scene_path)
				doc_type = "level"
				return
		else:
			# 未落盘伴随场景（或场景缺失）：共享关卡内的场景对象直接编辑
			_bind_scene(data.scene, "")
	elif t == "level":
		doc_type = "level"
		if data != null:
			_bind_level(data, level_path)
	_rebuild_mode_opt()
	_apply_doc_type_ui()
	_update_status()


## 模式选项按页签重建：关卡页 paint/bg 不可用（地形/底图归场景文件管），追加 camera/deploy
func _rebuild_mode_opt() -> void:
	_mode_opt.clear()
	var specs: Array = [["place", "单位放置"], ["select", "选择/迁移"],
		["camera", "视角"], ["deploy", "布阵"], ["supply", "辎重"], ["events", "事件"]] if doc_type == "level" \
		else [["paint", "地形笔刷"], ["bg", "背景取景"]]
	for spec: Array in specs:
		_mode_opt.add_item(spec[1])
		_mode_opt.set_item_metadata(_mode_opt.item_count - 1, spec[0])
	_mode_opt.selected = 0
	_on_mode_selected(0)


## 页签可见性：场景页 = 名称/背景/笔刷/尺寸；关卡页 = 名称/目标/AI/场景列表
func _apply_doc_type_ui() -> void:
	var is_scene := doc_type == "scene"
	_bg_row.visible = is_scene
	_brush_row.visible = is_scene
	_size_row.visible = is_scene
	_obj_row.visible = not is_scene
	_obj_win_row.visible = not is_scene
	_campaign_row.visible = not is_scene
	_profile_box.visible = not is_scene
	_scene_row.visible = not is_scene
	_ai_sum_row.visible = not is_scene
	# 单位面板/检查器/视角行/布阵条由模式流管理；切页签先收起
	if _palette != null:
		_palette.visible = false
	if _inspector != null:
		_inspector.visible = false
	if _bg_tools != null:
		_bg_tools.visible = false
	if _camera_row != null:
		_camera_row.visible = false
	if _deploy_bar != null:
		_deploy_bar.visible = false
	if _ev_scroll != null:
		_ev_scroll.visible = false
	if _supply_scroll != null:
		_supply_scroll.visible = false
	if _ev_section != null:
		_ev_section.cancel_pick()
	if _supply_section != null:
		_supply_section.cancel_pick()  # 切页签/换文档取消辎重拾格态（同 events 口径）
	_refresh_ai_summary()  # 切页签即时收展总览（2026-11-27 批次）


func _mark_dirty() -> void:
	dirty = true
	_update_status()


func _set_msg(text: String) -> void:
	_msg.text = text


func _update_status() -> void:
	var active := _active_doc()
	if active == null:
		_status.text = "（无文档）"
		return
	var extra := ""
	if doc_type == "level" and data != null:
		extra = "  ·  单位 %d  ·  场景 %d/%d" % [data.get_units().size(),
			data.scene_index + 1 if not data.get_scene_paths().is_empty() else 0,
			data.get_scene_paths().size()]
		if data.scene == null:
			extra += "（缺失！）"
	_status.text = "[%s] %s%s  ·  %d×%d" % [
		"场景" if doc_type == "scene" else "关卡",
		current_path if current_path != "" else "（未保存%s）" % ("·随关卡保存" if scene_shared else ""),
		" ●" if dirty else "",
		active.get_grid_width(), active.get_grid_height()] + extra
	_refresh_ai_summary()  # AI 总览随状态栏同一出口刷新（2026-11-27 批次）


# ---------------- 模式与笔刷 ----------------

func _on_mode_selected(i: int) -> void:
	if _mode_opt == null or i < 0 or i >= _mode_opt.item_count:
		return
	editor_mode = str(_mode_opt.get_item_metadata(i))
	canvas.editor_mode = editor_mode
	canvas.place_size = 1 if editor_mode == "deploy" else u_size
	# 判空：@tool 热重载会把成员重置为 null，而旧控件残留的信号仍可触发本函数
	if _palette != null:
		_palette.visible = editor_mode == "place" and doc_type == "level"
	if _bg_tools != null:
		_bg_tools.visible = editor_mode == "bg" and doc_type == "scene"
	if _camera_row != null:
		_camera_row.visible = editor_mode == "camera" and doc_type == "level"
	_deploy_bar.visible = editor_mode == "deploy" and doc_type == "level"
	# 判空：@tool 热重载会把成员重置为 null，而旧控件残留的信号仍可触发本函数
	if _ev_scroll != null:
		_ev_scroll.visible = editor_mode == "events" and doc_type == "level"
	if _supply_scroll != null:
		_supply_scroll.visible = editor_mode == "supply" and doc_type == "level"
	if editor_mode == "supply" and _supply_section != null:
		_supply_section.refresh()
		_set_msg("辎重编辑：勾选「启用」写入 supply 段；点行内 📍 移动点 / 「＋添加」后点画布放置")
	if editor_mode == "events":
		_ev_section.refresh()
		_set_msg("事件编辑：坐标旁📍可在画布拾格；⚠ 行为配置问题清单")
	if editor_mode == "bg":
		if _active_doc() != null and _active_doc().get_background().is_empty():
			_set_msg("⚠ 先在「背景」行选择图片，再取景")
		else:
			_set_msg("")
	if editor_mode == "camera":
		_refresh_camera_label()
		_set_msg("")
	if editor_mode == "deploy":
		_refresh_deploy_ui()
		_set_msg("" if data != null and data.deploy_enabled() else "勾选「启用布阵」后开始配置")
	if editor_mode != "select":
		_on_selection_changed(-1)
	elif _inspector != null and canvas != null:
		_inspector.visible = canvas.selected_unit >= 0
	if editor_mode != "events" and _ev_section != null:
		_ev_section.cancel_pick()  # 离开事件模式取消未完成的📍拾格，防残留提示
	if editor_mode != "supply" and _supply_section != null:
		_supply_section.cancel_pick()  # 离开辎重模式同理（2026-11-29 辎重画布批次）


func _on_palette_character(i: int) -> void:
	# 判空 + 越界保护：@tool 脚本热重载会把成员变量重置为 null，
	# 但旧 OptionButton 节点的信号连接仍在，点击下拉会带着空 _char_opt 进入此处
	if _char_opt == null or i < 0 or i >= _char_opt.item_count:
		return
	u_character = str(_char_opt.get_item_metadata(i))
	var prof := _char_def(u_character)
	# 默认等级跟随档案（与档案相同则不写入关卡 JSON，改档案即全关生效）
	_updating = true
	_level_spin.set_value_no_signal(int(prof.get("level", 1)))
	_updating = false
	u_level = int(prof.get("level", 1))
	var cls := _character_class_def(u_character)
	var cname := str(prof.get("name", u_character))
	_char_preview.text = "%s　%s" % [cname, LevelData.class_stats_text(cls)] if not cls.is_empty() \
		else "%s　（兵种 %s 缺失！）" % [cname, str(prof.get("class", ""))]


func _on_profile_selected(i: int) -> void:
	if doc_type != "level" or data == null or _profile_opt == null or i < 0 or i >= _profile_opt.item_count:
		return
	var pid := str(_profile_opt.get_item_metadata(i))
	if pid.is_empty():
		data.doc.erase("ai_profile")
	else:
		data.doc["ai_profile"] = pid
	_mark_dirty()


# ---------------- 视角（camera 模式） ----------------

func _on_camera_set(cell: Vector2i) -> void:
	if doc_type != "level" or data == null:
		return
	data.set_camera_cell(cell)
	_refresh_camera_label()
	_set_msg("")
	_mark_dirty()


func _on_camera_clear() -> void:
	if doc_type != "level" or data == null:
		return
	data.clear_camera()
	_refresh_camera_label()
	_set_msg("已清除视角配置（进关默认居中）")
	_mark_dirty()


func _refresh_camera_label() -> void:
	if _camera_label == null or data == null:
		return
	var c: Vector2i = data.get_camera_cell()
	_camera_label.text = "(%d, %d)" % [c.x, c.y] if c.x >= 0 else "（未设置 = 默认居中）"


# ---------------- 布阵配置（deploy 模式） ----------------

func _on_deploy_enabled_toggled(on: bool) -> void:
	if _updating or doc_type != "level" or data == null:
		return
	data.set_deploy_enabled(on)
	_refresh_deploy_ui()
	_set_msg("" if on else "布阵已停用（deploy 段不写入关卡 JSON）")
	_mark_dirty()


func _on_deploy_cap_changed(v: float) -> void:
	if _updating or doc_type != "level" or data == null or not data.deploy_enabled():
		return
	data.set_deploy_cap(int(v))
	_refresh_deploy_cap_warn()
	_mark_dirty()


func _on_deploy_tool_selected(i: int) -> void:
	if _deploy_tool_opt == null or i < 0 or i >= _deploy_tool_opt.item_count:
		return
	deploy_tool = str(_deploy_tool_opt.get_item_metadata(i))
	_apply_deploy_tool_ui()


## 子工具可见性：定朝向显方向下拉、绑角色显角色下拉；提示语随子工具切换
func _apply_deploy_tool_ui() -> void:
	if _deploy_tool_opt == null:
		return
	_select_metadata(_deploy_tool_opt, deploy_tool)
	_select_metadata(_deploy_dir_opt, deploy_dir)
	_select_metadata(_deploy_char_opt, deploy_char)
	_deploy_dir_opt.visible = deploy_tool == "dir"
	_deploy_char_opt.visible = deploy_tool == "bind"
	if _deploy_hint != null:
		match deploy_tool:
			"slot":
				_deploy_hint.text = "左键点格 = 添/删上阵槽位"
			"dir":
				_deploy_hint.text = "选好方向后点已有槽位 = 改该槽朝向"
			"bind":
				_deploy_hint.text = "选好角色后点已有槽位 = 绑定强制上阵（选「自由」= 解绑）"


## deploy 模式画布点击：按子工具路由到 LevelData API
## 画布 events 模式左键：路由给事件编辑区的待回填坐标字段（📍 拾格）；
## 无拾格目标时提示操作方式（不静默吞掉）
func _on_event_cell_clicked(cell: Vector2i) -> void:
	if _ev_section == null:
		return
	if not _ev_section.apply_cell_pick(cell):
		_set_msg("事件编辑：先点坐标旁的 📍 再拾格")


## 画布 supply 模式左键：路由到辎重编辑区拾格（📍 移动 / ＋添加放置）；
## 无拾格目标时提示操作方式（不静默吞掉）
func _on_supply_cell_clicked(cell: Vector2i) -> void:
	if _supply_section == null:
		return
	if not _supply_section.apply_cell_pick(cell):
		_set_msg("辎重编辑：点行内 📍 后点画布 = 移动该点；点「＋添加」后点画布 = 放置")


func _on_deploy_click(cell: Vector2i) -> void:
	if doc_type != "level" or data == null:
		return
	if not data.deploy_enabled():
		_set_msg("⚠ 先勾选「启用布阵」")
		return
	match deploy_tool:
		"slot":
			if not data.toggle_deploy_slot(cell):
				_set_msg("⚠ 落槽非法（越界/地形不可停留/与单位或槽位重叠）")
			else:
				_set_msg("")
			_refresh_deploy_cap_warn()
		"dir":
			var idx: int = data.slot_index_at(cell)
			if idx < 0:
				_set_msg("⚠ 该格没有槽位：先切「画槽位」添加")
			elif data.set_slot_dir(idx, deploy_dir):
				_set_msg("")
		"bind":
			var bidx: int = data.slot_index_at(cell)
			if bidx < 0:
				_set_msg("⚠ 该格没有槽位：先切「画槽位」添加")
			elif data.set_slot_character(bidx, deploy_char):
				_set_msg("已绑定强制上阵" if deploy_char != "" else "已解绑为自由槽")
				_refresh_deploy_cap_warn()
	_mark_dirty()


## 绑定时回填：启用/上限/角色池按钮摘要/上限警告
func _refresh_deploy_ui() -> void:
	if _deploy_enable == null or data == null:
		return
	_updating = true
	_deploy_enable.button_pressed = data.deploy_enabled()
	_deploy_cap.set_value_no_signal(data.get_deploy_cap()) if data.deploy_enabled() \
		else _deploy_cap.set_value_no_signal(0)
	_updating = false
	_refresh_roster_btn()
	_refresh_deploy_cap_warn()


func _refresh_deploy_cap_warn() -> void:
	if _deploy_cap_warn == null or data == null:
		return
	if not data.deploy_enabled():
		_deploy_cap_warn.text = ""
		return
	var free: int = data.get_free_slot_count()
	var cap: int = data.get_deploy_cap()
	if cap > free:
		_deploy_cap_warn.text = "⚠ 上限 %d 超过自由槽位 %d（生效按槽位）" % [cap, free]
	else:
		_deploy_cap_warn.text = "自由槽位 %d" % free


func _refresh_roster_btn() -> void:
	if _roster_btn == null or data == null:
		return
	if not data.deploy_enabled():
		_roster_btn.text = "角色池…"
		return
	var roster: Array = data.get_roster()
	_roster_btn.text = "角色池（全部 %d）…" % _characters.size() if roster.is_empty() \
		else "角色池（%d/%d）…" % [roster.size(), _characters.size()]


## 角色池弹窗回填：空 roster（= 全部）映射为全选
func _sync_roster_list() -> void:
	if _roster_list == null or data == null:
		return
	_roster_list.deselect_all()
	if not data.deploy_enabled():
		return
	var roster: Array = data.get_roster()
	if roster.is_empty():
		for i: int in _roster_list.item_count:
			_roster_list.select(i, false)
		return
	for i: int in _roster_list.item_count:
		if roster.has(str(_roster_list.get_item_metadata(i))):
			_roster_list.select(i, false)


## 角色池提交：全选 = 空数组（全部角色，暂定口径），否则写入选中 id 列表
func _commit_roster() -> void:
	if _roster_list == null or data == null or not data.deploy_enabled():
		return
	var ids: Array = []
	for i: int in _roster_list.get_selected_items():
		ids.append(str(_roster_list.get_item_metadata(i)))
	data.set_roster([] if ids.size() == _roster_list.item_count else ids)
	_refresh_roster_btn()
	_mark_dirty()


# ---------------- 画布回调 ----------------

func _on_paint(x: int, y: int) -> void:
	var active := _active_doc()
	if active == null:
		return
	if editor_mode == "place":
		if doc_type == "level":
			_try_place_unit(Vector2i(x, y))
	elif active.set_terrain(x, y, brush_type, brush_h):
		_mark_dirty()


func _on_erase(x: int, y: int) -> void:
	var active := _active_doc()
	if active == null:
		return
	if editor_mode == "paint":
		if active.erase_terrain(x, y):
			_mark_dirty()
	elif editor_mode == "place":
		# 右键移除光标下单位（footprint 任一格可中，与点选口径一致）；空格无操作
		_remove_unit_at(Vector2i(x, y))


## 移除指定格上的单位（place 右键 / 检查器「删除单位」按钮共用出口；
## select 模式 Delete/Backspace 经 _on_delete_selected 转到此处）
func _remove_unit_at(cell: Vector2i) -> void:
	if doc_type != "level" or data == null:
		return
	var idx: int = data.unit_index_at(cell)
	if idx < 0:
		return
	if data.remove_unit(idx):
		canvas.selected_unit = -1
		canvas.drag_target = Vector2i(-1, -1)
		_on_selection_changed(-1)
		_mark_dirty()
		_update_status()


func _on_canvas_hover(cell: Vector2i) -> void:
	if data == null or cell.x < 0 or doc_type != "level":
		return
	if editor_mode == "deploy":
		canvas.place_size = 1
		canvas.place_valid = data.slot_valid(cell) if data.deploy_enabled() else false
		return
	canvas.place_size = u_size
	canvas.place_valid = data.placement_valid(cell, u_size)


func _on_selection_changed(index: int) -> void:
	if _inspector == null:  # @tool 热重载后旧画布信号仍可能触发，控件已重置为 null
		return
	_inspector.visible = index >= 0 and doc_type == "level"
	if doc_type != "level" or index < 0 or data == null or index >= data.get_units().size():
		return
	var u: Dictionary = data.get_units()[index]
	_updating = true
	var rid := str(u.get("character", ""))
	if rid != "" and _char_index.has(rid):
		_select_metadata(_ins_character, rid)
	else:
		_ins_character.select(-1)
	_ins_team.select(0 if str(u.get("team", "player")) == "player" else 1)
	var prof := _char_def(rid)
	_ins_level.value = int(u.get("level", prof.get("level", 1)))
	_select_metadata(_ins_size, clampi(int(u.get("size", 1)), 1, 3))
	_select_metadata(_ins_dir, str(u.get("dir", "down")))
	_ins_ref.text = str(u.get("ref", ""))
	_ins_x.value = int(u.get("x", 0))
	_ins_y.value = int(u.get("y", 0))
	var ai_ok := _backfill_ai(u)
	_updating = false
	# 半死实例（热重载前创建、缺当批控件）：不静默沿用上一单位显示，藏 AI 行 + 提示重建
	if ai_ok:
		_set_msg("")
	else:
		_set_msg("⚠ 检查器为热重载前实例（缺当批 AI 控件），已隐藏 AI 行；开关一次 level_editor 插件重建面板")


func _select_metadata(opt: OptionButton, meta: Variant) -> void:
	for i: int in opt.item_count:
		if opt.get_item_metadata(i) == meta:
			opt.select(i)
			return


## 选中单位时回填 AI 行（_updating 已由调用方置 true，纯 set_value_no_signal/select 不触发写回）。
## 返回 false = 半死实例整组跳过（AI 行已藏，调用方提示重建面板），此时不得沿用旧显示
func _backfill_ai(u: Dictionary) -> bool:
	# 整组判空：@tool 热重载后旧成员保留引用、当批新增成员为 null——单点守卫 _ins_ai_type
	# 拦不住（2026-11-29 实报：1687 _ins_ai_x1.set_value_no_signal 炸 null），
	# 而本组控件在 _build_inspector 里原子创建，故按组放行：任一为 null 即整组跳过
	if _ins_ai_row == null or _ins_ai_type == null or _ins_ai_pt_box == null \
			or _ins_ai_x == null or _ins_ai_y == null or _ins_ai_area_box == null \
			or _ins_ai_x1 == null or _ins_ai_y1 == null or _ins_ai_x2 == null \
			or _ins_ai_y2 == null or _ins_ai_next == null or _ins_ai_turns == null:
		if _ins_ai_row != null:
			_ins_ai_row.visible = false  # 不静默显示上一单位配置（2026-11-29 实报）
		return false
	var ai: Variant = u.get("ai", {})
	if typeof(ai) != TYPE_DICTIONARY:
		ai = {}
	_select_metadata(_ins_ai_type, str(ai.get("type", "default")))
	var pt: Variant = ai.get("point", null)
	if typeof(pt) == TYPE_ARRAY and (pt as Array).size() >= 2:
		_ins_ai_x.set_value_no_signal(int(pt[0]))
		_ins_ai_y.set_value_no_signal(int(pt[1]))
	elif typeof(pt) == TYPE_DICTIONARY:
		_ins_ai_x.set_value_no_signal(int(pt.get("x", -1)))
		_ins_ai_y.set_value_no_signal(int(pt.get("y", -1)))
	else:
		_ins_ai_x.set_value_no_signal(-1)
		_ins_ai_y.set_value_no_signal(-1)
	# 守卫区间两角点：存档/关卡平铺 [x1,y1,x2,y2] 或 [[x1,y1],[x2,y2]] 两种载体（与 unit_factory 同口径）
	var area: Variant = ai.get("area", null)
	var area_vals := [-1, -1, -1, -1]
	if typeof(area) == TYPE_ARRAY and (area as Array).size() >= 4 \
			and typeof((area as Array)[0]) in [TYPE_INT, TYPE_FLOAT]:
		area_vals = [int(area[0]), int(area[1]), int(area[2]), int(area[3])]
	elif typeof(area) == TYPE_ARRAY and (area as Array).size() >= 2 \
			and typeof((area as Array)[0]) == TYPE_ARRAY:
		var a1: Array = (area as Array)[0]
		var a2: Array = (area as Array)[1]
		if a1.size() >= 2 and a2.size() >= 2:
			area_vals = [int(a1[0]), int(a1[1]), int(a2[0]), int(a2[1])]
	elif typeof(area) == TYPE_DICTIONARY:
		area_vals = [int((area as Dictionary).get("x1", -1)), int((area as Dictionary).get("y1", -1)),
			int((area as Dictionary).get("x2", -1)), int((area as Dictionary).get("y2", -1))]
	_ins_ai_x1.set_value_no_signal(area_vals[0])
	_ins_ai_y1.set_value_no_signal(area_vals[1])
	_ins_ai_x2.set_value_no_signal(area_vals[2])
	_ins_ai_y2.set_value_no_signal(area_vals[3])
	_ins_ai_turns.set_value_no_signal(int(ai.get("turns", 0)))
	# 抵达后转：仅 guard 消费；缺省/空 = 常驻守卫（下拉里 "" 项）
	var nxt := str(ai.get("next", ""))
	for i: int in _ins_ai_next.item_count:
		if str(_ins_ai_next.get_item_metadata(i)) == nxt:
			_ins_ai_next.select(i)
			break
	_refresh_ai_row_ui()
	return true


## AI 行显隐：整行仅敌方单位（玩家单位无 AI 概念）；目标点输入仅坚守/前进；
## 区间输入仅区间守卫；回合数全类型可见。团队/类型下拉变化时经 _apply_inspector → 此处联动
func _refresh_ai_row_ui() -> void:
	if _ins_ai_row == null or _ins_ai_type == null:
		return
	# 热重载后半组新增成员为 null：显隐联动整组跳过（2026-11-29 实报同口径）
	if _ins_ai_pt_box == null or _ins_ai_area_box == null or _ins_ai_next == null:
		return
	var is_enemy := _ins_team != null and _ins_team.selected >= 0 \
		and str(_ins_team.get_item_metadata(_ins_team.selected)) == "enemy"
	_ins_ai_row.visible = is_enemy
	var t := str(_ins_ai_type.get_item_metadata(_ins_ai_type.selected)) \
		if _ins_ai_type.selected >= 0 else "default"
	_ins_ai_pt_box.visible = t == "hold" or t == "advance"
	_ins_ai_area_box.visible = t == "guard"
	_ins_ai_next.visible = t == "guard"


## 检查器 AI 行 → 单位 "ai" 段（省键：全缺省 = null 删键；point 仅坚守/前进收、
## area 仅区间守卫收（平铺 [x1,y1,x2,y2]，两角点任 -1 = 不收，退化为炮台）。
## 无 radius：警戒触发区恒 = 自身危险区（与画面危险区显示同口径，2026-11-26 设计裁定））
func _collect_ai_field() -> Variant:
	var t := "default"
	if _ins_ai_type != null and _ins_ai_type.selected >= 0:
		t = str(_ins_ai_type.get_item_metadata(_ins_ai_type.selected))
	var ai := {}
	if t != "default":
		ai["type"] = t
	if (t == "hold" or t == "advance") and int(_ins_ai_x.value) >= 0 and int(_ins_ai_y.value) >= 0:
		ai["point"] = [int(_ins_ai_x.value), int(_ins_ai_y.value)]
	if t == "guard" and int(_ins_ai_x1.value) >= 0 and int(_ins_ai_y1.value) >= 0 \
			and int(_ins_ai_x2.value) >= 0 and int(_ins_ai_y2.value) >= 0:
		ai["area"] = [int(_ins_ai_x1.value), int(_ins_ai_y1.value), int(_ins_ai_x2.value), int(_ins_ai_y2.value)]
	# 回合数仅非默认类型收集：default 到期降级是 no-op，写进 JSON 只是噪音
	if t != "default" and int(_ins_ai_turns.value) > 0:
		ai["turns"] = int(_ins_ai_turns.value)
	# 抵达后转仅区间守卫收集：空 = 常驻守卫不写键
	if t == "guard" and _ins_ai_next.selected >= 0 \
			and str(_ins_ai_next.get_item_metadata(_ins_ai_next.selected)) != "":
		ai["next"] = str(_ins_ai_next.get_item_metadata(_ins_ai_next.selected))
	return ai if not ai.is_empty() else null


## AI 总览刷新（挂 _update_status 单一出口：放置/删除/迁移/检查器提交/换场景全经此刷新）。
## 口径：当前场景（= 本场战斗）敌方单位全列——default 灰显、已配置琥珀、错误标红
func _refresh_ai_summary() -> void:
	if _ai_sum_toggle == null or _ai_sum_list == null:
		return
	var show := _ai_sum_open and doc_type == "level"
	_ai_sum_toggle.visible = doc_type == "level"
	_ai_sum_list.visible = show
	if not show or data == null or canvas == null:
		return
	var type_names := {"hold": "坚守原地", "advance": "向目标点移动", "turret": "炮台", "alert": "警戒", "guard": "区间守卫"}
	var rows := []          # [text, color, 子列表下标]
	var configured := 0
	var warn := 0
	for i: int in data.get_units().size():
		var u: Dictionary = data.get_units()[i]
		if str(u.get("team", "player")) != "enemy":
			continue
		var ai: Dictionary = u.get("ai", {}) if typeof(u.get("ai", {})) == TYPE_DICTIONARY else {}
		var t := str(ai.get("type", "default"))
		var disp: Dictionary = canvas.unit_display.call(u)
		var text := "%s (%d,%d)" % [str(disp.get("name", "?")), int(u.get("x", 0)), int(u.get("y", 0))]
		var color := Color(1, 1, 1, 0.45)
		if t != "default":
			configured += 1
			color = Color(1.0, 0.75, 0.4)
			var detail: String = type_names.get(t, t)
			var pt: Variant = ai.get("point", null)
			if t == "hold" or t == "advance":
				if pt == null or (typeof(pt) == TYPE_ARRAY and (pt as Array).size() < 2):
					detail += " · ⚠缺目标点"
					color = Color(1.0, 0.45, 0.4)
					warn += 1
				else:
					var p := Vector2i(int((pt as Array)[0]), int((pt as Array)[1]))
					detail += " → (%d,%d)" % [p.x, p.y]
					if data.scene == null or not data.scene.terrain_placement_valid(p, 1):
						detail += " · ⚠不可停留"
						color = Color(1.0, 0.45, 0.4)
						warn += 1
			elif t == "guard":
				# 区间守卫：区间两角点展示与校验（缺任一角 = 退化为炮台；角点越界标红）
				var area: Variant = ai.get("area", null)
				var av: Array = area if typeof(area) == TYPE_ARRAY and (area as Array).size() >= 4 else []
				if av.is_empty() or int(av[0]) < 0 or int(av[1]) < 0 or int(av[2]) < 0 or int(av[3]) < 0:
					detail += " · ⚠缺区间"
					color = Color(1.0, 0.45, 0.4)
					warn += 1
				else:
					detail += " · 区间(%d,%d)~(%d,%d)" % [int(av[0]), int(av[1]), int(av[2]), int(av[3])]
					if not data.in_bounds(int(av[0]), int(av[1])) or not data.in_bounds(int(av[2]), int(av[3])):
						detail += " · ⚠角点越界"
						color = Color(1.0, 0.45, 0.4)
						warn += 1
				var nxt := str(ai.get("next", ""))
				if nxt != "":
					detail += " · 抵达后转%s" % type_names.get(nxt, nxt)
			var turns := int(ai.get("turns", 0))
			if turns > 0:
				detail += " · %d回合" % turns
			text += "　" + detail
		rows.append([text, color, i])
	_ai_sum_toggle.text = "AI 总览（敌方 %d · 已配 %d%s）" % [rows.size(), configured,
		" · ⚠%d" % warn if warn > 0 else ""]
	_ai_sum_list.clear()
	for r: Array in rows:
		_ai_sum_list.add_item(str(r[0]))
		_ai_sum_list.set_item_custom_fg_color(_ai_sum_list.item_count - 1, r[1])
		_ai_sum_list.set_item_metadata(_ai_sum_list.item_count - 1, int(r[2]))


## 点总览行 → 切「选择」模式并选中该单位（检查器直达，等同画布点选）
func _on_ai_sum_selected(idx: int) -> void:
	if _ai_sum_list == null or idx < 0 or data == null:
		return
	var uidx := int(_ai_sum_list.get_item_metadata(idx))
	_ai_sum_list.deselect_all()
	if _mode_opt != null:
		for i: int in _mode_opt.item_count:
			if str(_mode_opt.get_item_metadata(i)) == "select":
				_mode_opt.select(i)
				_on_mode_selected(i)
				break
	if uidx >= 0 and uidx < data.get_units().size():
		canvas.selected_unit = uidx
		canvas.queue_redraw()
		_on_selection_changed(uidx)


## 属性检查器提交：锚点/体型变更先过出生校验，非法则回退并提示
func _apply_inspector() -> void:
	if _updating:
		return
	# 控件空值守卫：@tool 热重载后旧检查器信号仍可触发；旧成员保留引用、
	# 当批新增成员为 null（2026-11-29 实报），AI 组按原子创建组整组判空
	if _ins_x == null or _ins_y == null or _ins_size == null \
			or _ins_team == null or _ins_character == null or _ins_level == null \
			or _ins_dir == null or _ins_ref == null \
			or _ins_ai_x == null or _ins_ai_y == null or _ins_ai_x1 == null \
			or _ins_ai_y1 == null or _ins_ai_x2 == null or _ins_ai_y2 == null \
			or _ins_ai_next == null or _ins_ai_turns == null or _ins_ai_type == null:
		return
	var idx: int = canvas.selected_unit
	if doc_type != "level" or data == null or idx < 0 or idx >= data.get_units().size():
		return
	var anchor := Vector2i(int(_ins_x.value), int(_ins_y.value))
	var sz := clampi(int(_ins_size.get_item_metadata(_ins_size.selected)), 1, 3)
	if not data.placement_valid(anchor, sz, idx):
		_set_msg("⚠ 该锚点/体型非法（越界/地形/重叠），已回退")
		_on_selection_changed(idx)  # 从数据回刷控件
		return
	var rid := ""
	if _ins_character.selected >= 0:
		rid = str(_ins_character.get_item_metadata(_ins_character.selected))
	var fields := {
		"team": _ins_team.get_item_metadata(_ins_team.selected),
		"level": int(_ins_level.value),
		"size": sz,
		"x": anchor.x,
		"y": anchor.y,
		# 朝向重置回缺省（down）时删键省存，与关卡 JSON 省键惯例一致；ref 同理（空 = 删键）
		"dir": null if str(_ins_dir.get_item_metadata(_ins_dir.selected)) == "down" \
			else str(_ins_dir.get_item_metadata(_ins_dir.selected)),
		"ref": null if _ins_ref.text.strip_edges().is_empty() else _ins_ref.text.strip_edges(),
		# 单角色 AI 段（2026-11-26）：全缺省 = null 删键；玩家单位同样省键（AI 是敌方概念）
		"ai": _collect_ai_field(),
	}
	if rid != "":
		fields["character"] = rid
	data.update_unit(idx, fields)
	_refresh_ai_row_ui()  # 团队下拉切换时联动 AI 行整行显隐
	_mark_dirty()
	_update_status()


## 检查器换角色：写回引用并把等级重置为新档案默认（旧内联字段保留无害，运行时引用优先）
func _on_inspector_character(_i: int) -> void:
	_apply_inspector()


func _on_delete_selected() -> void:
	# 检查器「删除单位」按钮与 select 模式 Delete/Backspace 快捷键同一出口
	if doc_type != "level" or data == null or canvas.selected_unit < 0 \
			or canvas.selected_unit >= data.get_units().size():
		return
	var u: Dictionary = data.get_units()[canvas.selected_unit]
	_remove_unit_at(Vector2i(int(u.get("x", 0)), int(u.get("y", 0))))


func _try_place_unit(cell: Vector2i) -> void:
	if data == null:
		return
	if data.scene == null:
		_set_msg("⚠ 场景文件缺失，无法放置单位")
		return
	if u_character.is_empty():
		_set_msg("⚠ 先选角色")
		return
	if not data.placement_valid(cell, u_size):
		_set_msg("⚠ 落点非法（越界/地形不可通过/与已有单位重叠）")
		return
	var prof := _char_def(u_character)
	var spec := {
		"character": u_character,
		"team": u_team,
		"x": cell.x,
		"y": cell.y,
		"size": u_size,
	}
	# 等级与档案默认不同才写入覆盖（同省键，改档案即全关生效）；朝向缺省 down 同样省键
	if u_level != int(prof.get("level", 1)):
		spec["level"] = u_level
	if u_dir != "down":
		spec["dir"] = u_dir
	data.add_unit(spec)
	_set_msg("")
	_mark_dirty()
	_update_status()


func _on_unit_move(index: int, to_cell: Vector2i) -> void:
	if doc_type != "level" or data == null or index < 0 or index >= data.get_units().size():
		return
	var u: Dictionary = data.get_units()[index]
	var sz := clampi(int(u.get("size", 1)), 1, 3)
	if not data.placement_valid(to_cell, sz, index):
		_set_msg("⚠ 迁移目标非法，已回退")
		return
	data.move_unit(index, to_cell)
	_set_msg("")
	_mark_dirty()


# ---------------- 场景引用列表（关卡页） ----------------

func _on_scene_tab_selected(i: int) -> void:
	if data == null or _scene_opt == null or i < 0 or i >= _scene_opt.item_count:
		return
	var idx := int(_scene_opt.get_item_metadata(i))
	if idx < 0:
		return
	data.set_scene_index(idx)
	canvas.selected_unit = -1
	_on_selection_changed(-1)
	_update_status()
	_refresh_deploy_cap_warn()  # 自由槽位按场景统计：切场景同步上限警告
	if data.scene == null:
		_set_msg("⚠ 场景文件缺失：%s" % data.scene_path)
	else:
		_set_msg("")


func _on_scene_add_path(path: String) -> void:
	if data == null:
		return
	if not data.is_split():
		# 旧内联关卡的场景数据在 level doc 里：先抽成分离格式再挂引用（保存时伴随落盘）
		data.convert_to_split()
	data.add_scene(path)
	data.set_scene_index((data.get_scene_paths() as Array).size() - 1)
	_refresh_scene_tabs()
	_mark_dirty()
	_update_status()


func _on_scene_remove_clicked() -> void:
	if data == null:
		return
	var paths: Array = data.get_scene_paths()
	if paths.is_empty():
		return
	var i: int = clampi(data.scene_index, 0, paths.size() - 1)
	var n := 0
	for u: Variant in data.doc.get("units", []):
		if typeof(u) == TYPE_DICTIONARY and int(u.get("scene", 0)) == i:
			n += 1
	_pending_scene_remove = i
	_remove_scene_label.text = "移除场景 %d（%s）？\n其上 %d 个单位将一并删除，更高场景的下标顺移。" % [
		i + 1, str(paths[i]).get_file(), n]
	_remove_scene_dlg.title = "移除场景"
	# 防止与"返回关卡页"复用的 ONE_SHOT 连接叠加：先断开再弹
	_reset_remove_scene_dlg_connections()
	_remove_scene_dlg.confirmed.connect(_on_scene_remove_confirmed, CONNECT_ONE_SHOT)
	_remove_scene_dlg.popup_centered()


func _on_scene_remove_confirmed() -> void:
	if data == null or _pending_scene_remove < 0:
		return
	if data.remove_scene_at(_pending_scene_remove):
		canvas.selected_unit = -1
		_on_selection_changed(-1)
		_refresh_scene_tabs()
		_mark_dirty()
		_update_status()
	_pending_scene_remove = -1


# ---------------- 尺寸调整（场景页） ----------------

## 预演裁剪：返回将要清除的越界地形数与删除的单位数（不改动数据）
func _dry_run_trim(w: int, h: int) -> Dictionary:
	var t := 0
	for key: String in _active_doc().get_terrains_dict():
		var parts := key.split(",")
		if parts.size() < 2 or int(parts[0]) < 0 or int(parts[1]) < 0 \
				or int(parts[0]) >= w or int(parts[1]) >= h:
			t += 1
	var u := 0
	for ud: Dictionary in _active_doc().get_units():
		var usz := clampi(int(ud.get("size", 1)), 1, 3)
		if int(ud.get("x", -1)) < 0 or int(ud.get("y", -1)) < 0 \
				or int(ud.get("x", -1)) + usz > w or int(ud.get("y", -1)) + usz > h:
			u += 1
	return {"terrains": t, "units": u}


var _pending_resize := Vector2i.ZERO


func _on_resize_apply() -> void:
	var active := _active_doc()
	if active == null:
		return
	var w := int(_size_w.value)
	var h := int(_size_h.value)
	if w == active.get_grid_width() and h == active.get_grid_height():
		return
	# 批次⑤：超大型档（30×22）软警告——不阻断，仅提醒对标规格
	if w > SceneData.SIZE_LARGE_MAX.x or h > SceneData.SIZE_LARGE_MAX.y:
		push_warning("地图尺寸 %d×%d 超过大型档上限 %d×%d，请确认是否有意为之" % [
			w, h, SceneData.SIZE_LARGE_MAX.x, SceneData.SIZE_LARGE_MAX.y])
	var trim := _dry_run_trim(w, h)
	if trim["terrains"] > 0 or trim["units"] > 0:
		_pending_resize = Vector2i(w, h)
		_resize_label.text = "将清除 %d 个越界地形格、删除 %d 个越界/伸出边界的单位，确定？" % [
			trim["terrains"], trim["units"]]
		_resize_dlg.popup_centered()
	else:
		_do_resize(w, h)


func _on_resize_confirmed() -> void:
	_do_resize(_pending_resize.x, _pending_resize.y)


func _do_resize(w: int, h: int) -> void:
	var trim: Dictionary = _active_doc().resize(w, h)
	canvas.selected_unit = -1
	_on_selection_changed(-1)
	_mark_dirty()
	_update_status()
	if int(trim.get("units", 0)) > 0 or int(trim.get("slots", 0)) > 0:
		_set_msg("已裁剪：%d 地形格、%d 单位、%d 布阵槽位" % [
			int(trim.get("terrains", 0)), int(trim.get("units", 0)), int(trim.get("slots", 0))])


# ---------------- 文件回调 ----------------

func _on_new() -> void:
	_new_dlg.title = "新建场景" if doc_type == "scene" else "新建关卡"
	_new_dlg.popup_centered()


func _on_new_confirmed() -> void:
	if doc_type == "scene":
		_bind_scene(SceneData.create(_new_name.text, int(_new_w.value), int(_new_h.value)), "")
	else:
		_bind_level(LevelData.create_split(_new_name.text, int(_new_w.value), int(_new_h.value)), "")


func _on_open() -> void:
	_open_dlg.current_dir = "res://assets/scenes" if doc_type == "scene" else "res://data/levels"
	_open_dlg.popup_centered()


func _on_open_path(path: String) -> void:
	if doc_type == "scene":
		var s: RefCounted = SceneData.load_from_file(path)
		if s != null:
			_bind_scene(s, path)
		else:
			_set_msg("⚠ 场景打开失败：%s" % path)
	else:
		var d: RefCounted = LevelData.load_from_file(path)
		if d != null:
			_bind_level(d, path)
			if d.scene == null:
				_set_msg("⚠ 场景文件缺失：%s\n无法放置单位，请先「添加…」或修复路径" % d.scene_path)
		else:
			_set_msg("⚠ 关卡打开失败：%s" % path)


func _on_save() -> void:
	if current_path == "":
		_on_save_as()
	else:
		_do_save(current_path)


func _on_save_as() -> void:
	_save_dlg.current_dir = "res://assets/scenes" if doc_type == "scene" else "res://data/levels"
	_save_dlg.popup_centered()


func _on_save_path(path: String) -> void:
	_do_save(path)


## 文件名安全化（关卡名 → 伴随场景文件名主干）
func _file_stem(raw: String) -> String:
	var s := raw.strip_edges()
	for c: String in [":", "/", "\\", "?", "*", "<", ">", "|", "\"", " "]:
		s = s.replace(c, "_")
	return s if not s.is_empty() else "level"


func _do_save(path: String) -> void:
	if doc_type == "scene":
		if scene_data != null and scene_data.save_to_file(path):
			current_path = path
			dirty = false
			# 关卡引用此场景文件时：刷新关卡侧绑定，画布底图/地貌读回最新
			if data != null and data.scene_path == path:
				data.set_scene_index(data.scene_index)
			_update_status()
		return
	if data == null:
		return
	# 保存一律产出分离格式：旧内联关卡先抽场景
	if not data.is_split():
		data.convert_to_split()
	# 伴随场景（未落盘）自动落盘 assets/scenes/<关卡名>_scene.json（重名自动加序号）
	if data.scene_path == "":
		var base := _file_stem(data.get_level_name())
		var sp := "res://assets/scenes/%s_scene.json" % base
		var n := 2
		while FileAccess.file_exists(sp):
			sp = "res://assets/scenes/%s_scene_%d.json" % [base, n]
			n += 1
		if not data.save_scene_to(sp):
			_set_msg("⚠ 伴随场景保存失败，关卡未保存")
			return
		_refresh_scene_tabs()
	if data.save_to_file(path):
		current_path = path
		level_path = path
		dirty = false
		_update_status()
		_refresh_campaign_ui()  # 保存后路径确定，刷新登记/奖励行可编辑态
		# 保存时自动登记（可选开关）：已登记则跳过（幂等）；消息与刷新复用手动登记入口
		if _auto_register_check != null and _auto_register_check.button_pressed \
				and not LevelData._campaign_registered_in(LevelData.campaign_read_raw(), level_path):
			_on_campaign_register()


func _on_name_changed(text: String) -> void:
	if doc_type == "scene":
		if scene_data != null:
			scene_data.set_scene_name(text)
			_mark_dirty()
	elif data != null:
		data.set_level_name(text)
		_mark_dirty()


## 背景底图路径变更（手输或文件对话框）：空串 = 清除；画布经 changed 信号自动重绘
func _on_background_changed(text: String) -> void:
	var active := _active_doc()
	if active != null:
		active.set_background(text.strip_edges())
		_mark_dirty()


## 取景框变更（bg 模式拖动/滚轮/工具按钮，画布信号）：写回数据并提示比例失配
func _on_bg_region_changed(region: Rect2i) -> void:
	var active := _active_doc()
	if active == null:
		return
	active.set_background(active.get_background(), region)
	_mark_dirty()
	_update_status()
	if active.get_grid_height() <= 0:
		return
	var grid_ar: float = active.get_grid_width() / float(active.get_grid_height())
	var reg_ar := region.size.x / float(region.size.y)
	if absf(reg_ar - grid_ar) / grid_ar > 0.02:
		_set_msg("⚠ 取景 %.0f×%.0f 比例 %0.2f ≠ 棋盘 %0.2f，铺满会拉伸（可点「适配棋盘比例」）" % [
			region.size.x, region.size.y, reg_ar, grid_ar])
	else:
		_set_msg("")


# ---------------- 目标字段（批次④）：objectives 段编辑回调（关卡页） ----------------

func _objectives() -> Dictionary:
	# data.doc["objectives"] 在 load_from_file/create 必已补齐（level_data 缺省出口）
	if typeof(data.doc.get("objectives")) != TYPE_DICTIONARY:
		data.doc["objectives"] = LevelData.default_objectives()
	return data.doc["objectives"]


func _on_obj_victory_changed(text: String) -> void:
	if doc_type == "level" and data != null:
		_objectives()["victory"] = text
		_mark_dirty()


func _on_obj_defeat_changed(text: String) -> void:
	if doc_type == "level" and data != null:
		_objectives()["defeat"] = text
		_mark_dirty()


func _on_obj_limit_changed(v: float) -> void:
	if doc_type == "level" and data != null:
		_objectives()["turn_limit"] = int(v)
		_mark_dirty()


# ---------------- 胜利类型（objectives v2，2026-11-21）：win.type 编辑回调 ----------------

## 当前选中的 win.type（OptionButton metadata；未选中回退 eliminate_all）
func _current_win_type() -> String:
	if _obj_win_type == null or _obj_win_type.selected < 0:
		return "eliminate_all"
	return str(_obj_win_type.get_item_metadata(_obj_win_type.selected))


## 按类型显隐参数控件
func _win_params_apply(t: String) -> void:
	_obj_win_refs.visible = t == "kill_units"
	_obj_win_turns.visible = t == "survive_turns"
	_obj_win_cells.visible = t == "reach_cell"
	_obj_win_all.visible = t == "reach_cell"


func _on_obj_win_type_selected(_i: int) -> void:
	_win_params_apply(_current_win_type())
	_commit_win_from_fields()


## 参数控件统一提交：按类型组装 win 字典写回 objectives；
# eliminate_all = 删 win 键省存（缺省即歼灭，与省键惯例一致）；
# reach_cell 的 all 缺省 true（省键），选「任一抵达」才写 "all": false
func _commit_win_from_fields() -> void:
	if _updating or doc_type != "level" or data == null or _obj_win_type == null:
		return
	var t := _current_win_type()
	match t:
		"kill_units":
			_write_win({"type": "kill_units", "unit_refs": _parse_id_list(_obj_win_refs.text)})
		"survive_turns":
			_write_win({"type": "survive_turns", "turns": maxi(1, int(_obj_win_turns.value))})
		"reach_cell":
			var win := {"type": "reach_cell", "cells": _parse_cells(_obj_win_cells.text)}
			if _obj_win_all.selected != 0:
				win["all"] = false
			_write_win(win)
		_:
			_write_win({"type": "eliminate_all"})


## win 字典写入：eliminate_all 删键（省存），其余整体替换
func _write_win(win: Dictionary) -> void:
	var obj := _objectives()
	if str(win.get("type", "eliminate_all")) == "eliminate_all":
		obj.erase("win")
	else:
		obj["win"] = win
	_mark_dirty()


## 绑定/切关时从 objectives.win 回填类型与参数控件（_updating 守卫防回写）
func _refresh_win_ui() -> void:
	if _obj_win_type == null:
		return
	_updating = true
	var win: Variant = (data.doc.get("objectives", {}) as Dictionary).get("win", {})
	var t := "eliminate_all"
	if typeof(win) == TYPE_DICTIONARY:
		t = str((win as Dictionary).get("type", "eliminate_all"))
	_select_metadata(_obj_win_type, t)
	_win_params_apply(t)
	if t == "kill_units" and typeof(win) == TYPE_DICTIONARY:
		var refs: Array = []
		for r: Variant in (win as Dictionary).get("unit_refs", []):
			var s := str(r)
			if s != "" and not refs.has(s):
				refs.append(s)
		_obj_win_refs.text = ", ".join(PackedStringArray(refs))
	if t == "survive_turns" and typeof(win) == TYPE_DICTIONARY:
		_obj_win_turns.value = int((win as Dictionary).get("turns", 5))
	if t == "reach_cell" and typeof(win) == TYPE_DICTIONARY:
		_obj_win_cells.text = _format_cells((win as Dictionary).get("cells", []))
		_obj_win_all.select(0 if bool((win as Dictionary).get("all", true)) else 1)
	_updating = false


## 逗号分隔 id 清洗：去空白、去空、去重（保序）
func _parse_id_list(text: String) -> Array:
	var out: Array = []
	for part: String in text.split(",", false):
		var s := part.strip_edges()
		if s != "" and not out.has(s):
			out.append(s)
	return out


## "x,y;x,y" → [[x,y], ...]（非法段跳过）
func _parse_cells(text: String) -> Array:
	var out: Array = []
	for seg: String in text.split(";", false):
		var xy := seg.split(",", false)
		if xy.size() < 2:
			continue
		out.append([int(xy[0].strip_edges()), int(xy[1].strip_edges())])
	return out


## [[x,y], ...] → "x,y;x,y"（回填展示）
func _format_cells(cells: Array) -> String:
	var parts: Array[String] = []
	for c: Variant in cells:
		if typeof(c) == TYPE_ARRAY and (c as Array).size() >= 2:
			parts.append("%d,%d" % [int(c[0]), int(c[1])])
	return ";".join(parts)


# ---------------- 战役登记与奖励（2026-11-21 批次）：直写 campaign.json ----------------

## 刷新战役行：登记态 + 奖励角色编辑框（未登记/未保存时禁用编辑）
func _refresh_campaign_ui() -> void:
	if _campaign_state == null:
		return
	if doc_type != "level" or data == null:
		_campaign_row.visible = false
		return
	_campaign_row.visible = true
	if level_path == "":
		_campaign_state.text = "未保存"
		_campaign_register_btn.disabled = true
		_campaign_unregister_btn.disabled = true
		_reward_first.editable = false
		_reward_repeat.editable = false
		return
	var registered: bool = LevelData._campaign_registered_in(LevelData.campaign_read_raw(), level_path)
	_campaign_register_btn.disabled = registered
	_campaign_unregister_btn.disabled = not registered
	_campaign_state.text = "已登记✓" if registered else "未登记"
	var rw := LevelData.campaign_node_rewards(level_path)
	_updating = true
	_reward_first.text = ", ".join(PackedStringArray(rw.get("first_clear", [])))
	_reward_repeat.text = ", ".join(PackedStringArray(rw.get("repeat", [])))
	_updating = false
	_reward_first.editable = registered
	_reward_repeat.editable = registered


func _on_campaign_register() -> void:
	if level_path == "":
		return
	var err := LevelData.campaign_register_level(level_path)
	_set_msg("⚠ " + err if err != "" else "已登记到战役末章（campaign.json）")
	_refresh_campaign_ui()


func _on_campaign_unregister() -> void:
	if level_path == "":
		return
	_unregister_label.text = "确定从 campaign.json 移除本关？\n" + level_path \
		+ "\n\n节点上的奖励配置将随节点一并移除（幂等，可重新登记）。"
	_unregister_dlg.popup_centered()


func _on_campaign_unregister_confirmed() -> void:
	if level_path == "":
		return
	var err := LevelData.campaign_unregister_level(level_path)
	_set_msg("⚠ " + err if err != "" else "已从 campaign.json 取消登记")
	_refresh_campaign_ui()


## 奖励编辑提交（focus 离开或回车）：两个框一起写（函数按档合并，未改档原值回写无损）
func _on_reward_commit() -> void:
	if _updating or level_path == "":
		return
	var err := LevelData.campaign_set_rewards(level_path,
		_parse_id_list(_reward_first.text), _parse_id_list(_reward_repeat.text))
	if err != "":
		_set_msg("⚠ " + err)
	else:
		_set_msg("奖励已写入 campaign.json")
	_refresh_campaign_ui()
