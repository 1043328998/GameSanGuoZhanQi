class_name BattleUndo
extends Node
## 悔棋系统（2026-11-26，对标天地劫「逆时溯刻」+ 2024「分步悔棋」；
## 2026-11-27 三期：快照栈 → 时间线 + 游标，◀ 前一步 / ▶ 后一步 双向导航，官方"回到任意一次行动之前"）：
## 每次玩家行动提交前向时间线推入一帧全量战场快照，悔棋 = 把游标移回某拍并应用该拍快照。
## 行动段合并（2026-11-29 实报修复）：移动+攻击/技能/待机/换位 = 一个行动段——本段已移动过的
## 后续行动不再单独拍帧（移动帧即"该行动之前"），杜绝"移动后、行动前"中间帧重建出可再移动的
## 单位（移动力全额复活）。拍帧粒度：行动段（非单操作）。
##
## 时间线模型（替代旧弹出式栈）：
## - _timeline 旧→新，每项 = {"snap": 全量快照, "label": 拍取点标签}；帧 = "该行动之前"的状态；
## - _pos = 当前应用的帧下标；-1 = 实时状态（时间线之外，比最新帧更新一格）；
## - 首次后退（或面板打开）时 materialize_live() 把实时状态实物化为顶帧"当前状态"，
##   之后 ◀ ▶ 在帧间移动，战场实时重建预览；再后退会离开"当前状态"帧进入真实历史；
## - 在历史态（_pos != -1）发起新行动 = 时间线分支：截断被覆盖的未来（resize），
##   该行动前的状态即当前所在帧，不重复入列（偶发相邻等值帧，无害 no-op）。
##
## 两条铁律：
## ① 序列化与存档同一出口（SaveSystem.serialize_battle_state，三同原则）——能进存档的状态
##    必能被悔棋恢复，无双份口径；
## ② 应用 = 全量重建单位（读档直建分支 from_save=true，save_roundtrip 生产验证路径）——
##    单位字段面大（buffs/冷却/天赋支撑/AI/修正层），逐字段回滚必出双口径；重建天然支持复活。
##
## 边界：仅玩家回合可悔（敌人回合/演出 busy/终局/布阵相位/阵亡演出中 守卫拒绝，AI 行动不拍）；
## 时间线只进不退、跨回合保留（可退到本局任意历史行动前；天地劫「分步悔棋」同款定位）。

var main: Main

var _timeline: Array[Dictionary] = []  # 每项 = {"snap": 全量快照, "label": 拍取点标签}（旧→新）
var _pos := -1  # 当前应用的下标；-1 = 实时状态（时间线顶帧之"后"）
var _live_frame: Variant = null  # 实物化「当前状态」帧引用：悔棋面板退出时游标停在它上面则回收出列
# （见 dematerialize_if_live）——否则打开面板取消一次，该帧就永久烙进时间线，列表多一个常驻状态
## 悔棋次数限制预留（天地劫「轮时台」economy）：-1 = 不限；接入时改正数并在 UI 显示剩余
var uses_left := -1


## 当前可否后退（◀ 使能 + step_back 守卫共用）：
## 实时态 = 时间线非空（首退先实物化实时帧，必有一步可退）；
## 历史态 = 还能退到更旧的帧（_pos > 0；_pos == 0 已到最旧）
func can_undo() -> bool:
	if uses_left == 0:
		return false
	if _pos == -1:
		return not _timeline.is_empty()
	return _pos > 0


## 当前可否前进（▶ 使能 + step_forward 守卫共用）：仅历史态可前进，且前面还有帧
func can_redo() -> bool:
	return _pos >= 0 and _pos < _timeline.size() - 1


## 时间线长度（测试断言用；含实物化的"当前状态"帧）
func history_size() -> int:
	return _timeline.size()


## 当前游标：-1 = 实时状态；否则 = 当前应用的历史帧下标（面板高亮/位置标签用）
func current_pos() -> int:
	return _pos


## 历史列表（回溯面板数据源，旧→新）：label = 拍取点标签（行动类型/回合基准），
## turn = 该拍所在回合数（快照 battle 段 turn_no）。
## 注意：_pos == -1（实时态）时列表不含实时帧——面板的"当前状态"行由面板合成
func history() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Dictionary in _timeline:
		var s: Dictionary = e.get("snap", {})
		out.append({"label": str(e.get("label", "")), "turn": int(s.get("turn_no", 1))})
	return out


## 推入当前战场快照。守卫：非玩家回合可操作窗口（busy/终局/布阵/尸体演出）直接跳过——
## 这些窗口内不存在"可悔的玩家行动"，AI 行动经 main 同一入口但回合归属被此处拦截。
## 分支语义：历史态（_pos != -1）发起行动 = 覆盖未来——截断到当前帧、游标回实时态，
## 当前状态即所在帧，不重复入列；实时态（_pos == -1）行动正常 append。
## 成功 append 后刷新悔棋按钮（行动拍帧即"有可悔内容"——按钮使能不依赖后续 _set_state 路径）。
## 返回拍入的帧本体（未入列/被守卫跳过返回 null）——调用方持引用，右键撤销移动时 discard_if_top 出列用
func capture(label := "") -> Variant:
	return _capture_impl(label, false)


## 行动段合并拍帧（2026-11-29 修"悔棋刷移动力"实报）：移动+攻击/技能/待机/换位 = 一个行动段只拍
## 一帧（移动帧即"该行动之前"）。本段已移动过（seg_moved_cells > 0，回合开始/再行动清零，见
## unit.moved_cells）时行动拍帧不入列——否则"移动后、行动前"的中间帧重建出 moved=false 的自由态
## 单位，选中即显示满移动力范围，移动后可再行动，一回合内白嫖整套行动。守卫/分支截断语义与
## capture 完全一致（历史态下本段已移动过仍可截断回实时态，只是不入列）
func capture_merged(label := "", seg_moved_cells := 0) -> Variant:
	return _capture_impl(label, seg_moved_cells > 0)


func _capture_impl(label: String, skip_append: bool) -> Variant:
	if main == null or main.game_manager == null:
		return null
	if main.game_manager.game_over or main.game_manager.current != GameManager.Turn.PLAYER:
		return null
	if main.busy or main.dying_count() > 0 or main.deploy_panel != null:
		return null
	if _pos != -1:
		_timeline.resize(_pos + 1)  # 分支：新行动覆盖其后的历史
		_pos = -1
		_live_frame = null  # 截断区间覆盖实物化帧（其必在游标之后），引用同步清防 stale
		# 游标回实时态后 can_undo 可能由 false（最旧帧）转 true——同样要刷新按钮
		main._refresh_undo_button()
		return null  # 当前状态 == 截断后的顶帧，拍取无新信息
	if skip_append:
		return null  # 同行动段已拍移动帧：移动帧即"该行动之前"，行动不再单独拍帧（防中间帧重建刷移动力）
	var frame := {"snap": SaveSystem.serialize_battle_state(main).duplicate(true), "label": label}  # 深拷贝隔离：后续行动对战场的一切修改不得污染快照
	_timeline.append(frame)
	main._refresh_undo_button()
	return frame


## 丢弃指定帧（仅当它仍是时间线顶帧且处于实时态）：右键撤销移动（main._undo_move）把单位原位
## 回退后，该"行动前"帧不再对应任何行动——不出列则反复"移动-右键取消"会把等值帧刷进时间线
## （2026-12-02 实报修复）。帧由拍取时返回的引用比对：顶帧已被实物化「当前状态」帧等覆盖时
## 拒删（返回 false），绝不误删别的帧；删除后刷新悔棋按钮（can_undo 可能随帧数归零关闭）
func discard_if_top(frame: Variant) -> bool:
	if frame == null or typeof(frame) != TYPE_DICTIONARY or _pos != -1:
		return false
	if _timeline.is_empty() or _timeline[-1] != frame:
		return false
	_timeline.pop_back()
	main._refresh_undo_button()
	return true


## 实物化实时帧：首次离开实时态时把当前战场拍为顶帧"当前状态"，游标指向它——
## 之后 ▶ 可以走回实时，◀ 再退才进入真实历史。状态本身不变（序列化→入列→立即指向）
func materialize_live() -> void:
	if _pos != -1:
		return
	if main == null or main.game_manager == null:
		return
	var frame := {"snap": SaveSystem.serialize_battle_state(main).duplicate(true),
		"label": main.text_db.plain("ui.undo.live")}
	_timeline.append(frame)
	_pos = _timeline.size() - 1
	_live_frame = frame


## 退出悔棋面板时回收实物化帧：游标正停在「当前状态」帧上（进入帧即它、或 ◀ ▶ 后又走回它）
## 且实时状态与其内容完全等价——出列该帧回实时态（pos=-1）。不出列则"打开面板取消一次"就把它
## 永久烙进时间线：列表多一个常驻「当前状态」状态，且 pos 卡住 ≠ -1 导致其后首次行动拍帧走分支
## 被跳过（该行动失去悔棋保护）——2026-12-02 实报修复。游标停在真实历史帧时无操作（实物化帧
## 在其后保留 = 可 ▶ 走回实时的"未来"，设计语义不变）；游标停在其上时它必为顶帧（面板内无拍帧/
## 截断入口），pop_back 安全
func dematerialize_if_live() -> bool:
	if _live_frame == null or typeof(_live_frame) != TYPE_DICTIONARY:
		return false
	if _pos < 0 or _pos >= _timeline.size() or _timeline[_pos] != _live_frame:
		return false
	_timeline.pop_back()
	_live_frame = null
	_pos = -1
	main._refresh_undo_button()
	return true


## 守卫（restore/step 共用）：玩家回合可操作窗口（can_undo/can_redo 由调用方先行判定）
func _guards_ok() -> bool:
	if main == null or main.game_manager == null:
		return false
	if main.busy or main.game_manager.game_over:
		return false
	if main.game_manager.current != GameManager.Turn.PLAYER:
		return false
	if main.dying_count() > 0 or main.deploy_panel != null:
		return false
	return true


## ◀ 前一步（悔棋）：实物化实时帧（如需）→ 游标 -1 → 应用。
## 返回 false = 无处可退（已在最旧帧/守卫不过），时间线不动
func step_back() -> bool:
	if not can_undo() or not _guards_ok():
		return false
	materialize_live()
	_pos -= 1
	_apply_at(_pos)
	if uses_left > 0:
		uses_left -= 1
	return true


## ▶ 后一步（重做预览）：游标 +1 → 应用；走到顶帧（"当前状态"）后再前进由 can_redo 拒绝。
## 不消耗悔棋次数（后退已付过）
func step_forward() -> bool:
	if not can_redo() or not _guards_ok():
		return false
	_pos += 1
	_apply_at(_pos)
	return true


## 悔棋单步别名（restore_previous 语义不变，测试与 main._undo_one_step 在用）
func restore_previous() -> bool:
	return step_back()


## 分步回溯：一次回退 steps 步 = 实物化（如需）后游标 -steps，应用目标拍（该行动之前）。
## 守卫与步数不足（退不过最旧帧）拒绝且不动游标
func restore_steps(steps: int) -> bool:
	if steps <= 0:
		return false
	if _pos == -1:
		if _timeline.size() < steps:
			return false
	elif _pos < steps:
		return false
	if not _guards_ok():
		return false
	materialize_live()
	_pos -= steps
	_apply_at(_pos)
	if uses_left > 0:
		uses_left -= 1
	return true


## 回到时间线第 index 拍（面板「回到此处」）：实物化（如需）后整跳。
## index 越界（含指向实时帧的"无操作"跳法）返回 false，由面板特殊处理
func restore_to(index: int) -> bool:
	if index < 0:
		return false
	if _pos == -1 and index >= _timeline.size():
		return false
	if not _guards_ok():
		return false
	materialize_live()
	if index >= _timeline.size():
		return false
	_pos = index
	_apply_at(_pos)
	if uses_left > 0:
		uses_left -= 1
	return true


## 应用 _timeline[index] 的快照本体（apply 的帧定位版）：清交互 → 全量释放并重建单位 →
## 回合状态还原 → UI 出口刷新。快照均为玩家回合进行态（拍取点全部在玩家回合可操作窗口），
## over 恒 false；单位经 main._spawn_unit 统一入口重建：出生校验/字段覆盖/天赋支撑/信号挂线/
## 俯瞰渲染自动重挂；相机不动（用户正盯着事发区域，不被拽走）
func _apply_at(index: int) -> void:
	apply(_timeline[index]["snap"])


## 应用快照（apply 公开版，测试直调在用）
func apply(snap: Dictionary) -> void:
	var m := main
	m.busy = true
	m._reset_interaction()
	for u: Unit in m.units:
		if is_instance_valid(u):
			u.queue_free()
	m.units.clear()
	m._dying_count = 0
	m.game_manager.restore(str(snap.get("current_turn", "player")),
		int(snap.get("turn_no", 1)), str(snap.get("winner", "")), false)
	for ud: Variant in snap.get("units", []):
		if typeof(ud) == TYPE_DICTIONARY:
			m._spawn_unit(ud, true)
	# 星级挑战未复活阵亡计数随快照还原（2026-11-27）：悔棋复活/回退死亡一并 rewind，口径与单位重建一致
	var fallen: Variant = snap.get("player_fallen", {})
	m.player_fallen = (fallen as Dictionary).duplicate() if typeof(fallen) == TYPE_DICTIONARY else {}
	# 关卡事件已触发集合随快照还原（2026-11-28，方案拍板 ⑤）：悔棋回滚到事件触发点之前，
	# 该事件的 once 落账一并回滚——回到战场后可正常重新触发
	if m.event_runner != null:
		m.event_runner.restore_fired(snap.get("events_fired", []))
		m.event_runner.restore_progress(snap.get("events_progress", {}))  # 复数条件阈值进度随快照回滚（2026-11-29，语义同拍板 ⑤）
	# 辎重运行态随快照还原（2026-11-29 实报修复）：单位死亡进复阵队列后再悔棋，单位虽随快照
	# 重建复活，但 respawn_queue/辎重值不还原——复阵界面仍挂"已复活"单位、悬赏/消费不回滚。
	# supply 段与单位/events 同一序列化出口（serialize_battle_state，三同原则）；support/capture
	# 角标、顶栏读数、辎重抽屉随应用即时回流（帧间支援点表可能因转化/摘除而不同）
	if m.supply != null:
		m.supply.restore(snap.get("supply", {}))
		m._refresh_supply_readout()
		m._refresh_support_point_marks()
		if m.supply_panel != null:
			m.supply_panel.refresh()
	if m.threat_zone_on:
		m._update_threat_cells()
	if m.board != null:
		m.board.clear_highlights()
		m._paint_threat_zone()
	m.hud.refresh_turn_label()
	m.hud.end_turn_button.disabled = false
	m.hud.set_save_enabled(true)
	m.hud.set_load_enabled(true)
	m.busy = false
	m._refresh_threat_button()
	m._refresh_undo_button()
	m._refresh_capture_point_marks()  # 辎重表现批次：单位整跳重建后占位格局变 → 占领三态角标同步
