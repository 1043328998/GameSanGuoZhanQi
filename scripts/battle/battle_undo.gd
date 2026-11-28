class_name BattleUndo
extends Node
## 悔棋系统（2026-11-26，对标天地劫「逆时溯刻」+ 2024「分步悔棋」；
## 2026-11-27 三期：快照栈 → 时间线 + 游标，◀ 前一步 / ▶ 后一步 双向导航，官方"回到任意一次行动之前"）：
## 每次玩家行动提交前向时间线推入一帧全量战场快照，悔棋 = 把游标移回某拍并应用该拍快照。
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
## 成功 append 后刷新悔棋按钮（行动拍帧即"有可悔内容"——按钮使能不依赖后续 _set_state 路径）
func capture(label := "") -> void:
	if main == null or main.game_manager == null:
		return
	if main.game_manager.game_over or main.game_manager.current != GameManager.Turn.PLAYER:
		return
	if main.busy or main.dying_count() > 0 or main.deploy_panel != null:
		return
	if _pos != -1:
		_timeline.resize(_pos + 1)  # 分支：新行动覆盖其后的历史
		_pos = -1
		# 游标回实时态后 can_undo 可能由 false（最旧帧）转 true——同样要刷新按钮
		main._refresh_undo_button()
		return  # 当前状态 == 截断后的顶帧，拍取无新信息
	_timeline.append({"snap": SaveSystem.serialize_battle_state(main).duplicate(true), "label": label})  # 深拷贝隔离：后续行动对战场的一切修改不得污染快照
	main._refresh_undo_button()


## 实物化实时帧：首次离开实时态时把当前战场拍为顶帧"当前状态"，游标指向它——
## 之后 ▶ 可以走回实时，◀ 再退才进入真实历史。状态本身不变（序列化→入列→立即指向）
func materialize_live() -> void:
	if _pos != -1:
		return
	if main == null or main.game_manager == null:
		return
	_timeline.append({"snap": SaveSystem.serialize_battle_state(main).duplicate(true),
		"label": main.text_db.plain("ui.undo.live")})
	_pos = _timeline.size() - 1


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
