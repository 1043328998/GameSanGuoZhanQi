extends SceneTree
## 关卡事件系统测试（2026-11-28 一期，方案 = docs/关卡事件系统方案.md）：
## 锁逻辑不变量（headless 不见演出）：
##   场景① 静态层：norm_events 缺省/清洗、match_trigger 五种触发器、validate_events 错误集、
##          norm_dialog_lines（side/show_portrait 归一）
##   场景② 运行时集成（Battle0001 真实开局）：move/face/fx/retreat 动作执行 + busy 自管；
##          once 落账；unit_died 入队→drain 播出；dialog auto 模式不挂起
##   场景③ 存档/悔棋（拍板 ⑤）：events_fired 进序列化出口；apply 旧快照后 fired 回滚、事件可重触发
##   场景④ 二期：summon（合法出生/占用跳过/出生烟团）/ replace（落点朝向继承/hp_ratio/
##          action_marks/数组保序/inherit []）/ unit_reached_cell（不入格拒绝/落格入队播出）
##   场景⑦ 多单位并行 move（2026-11-29）：units[] 全体同帧起步（3 帧内双单位均离起点 =
##          并行铁证，串行实现第二名须等第一名播完）/ wait=true 等最慢一条收口
##   场景⑨ 复数条件（2026-11-29）：unit_died/unit_reached_cell 的 refs[]（任一命中）+
##          team 过滤 + count 数量阈值（累计 N 个不同个体；once=false 每 N 个再触发）；
##          阈值进度随 serialize/restore 快照往返
##   场景⑩ 互斥组（2026-11-29）：同组事件互斥——声明顺序第一个触发者胜出封组，其余永久不再
##          评估（不消耗 once）；声明顺序决胜（双向对称）；restore_fired 反推重建组状态（读档口径）；
##          拆分法：A 已触发时 B 只播前半（同组后半被封）
##   场景⑪ 行动轮次动作（2026-11-29）：end_action 强制置灰 / reactivate 重新激活——
##          ref/refs × team 选择器（AND）；end_action 收 canto/减伤窗口；reactivate 清移动段计数；
##          不越阵营；无命中零副作用
##   场景⑫ 更改 AI（2026-11-29）：set_ai 动作——ref/refs × team 选择器（AND）；ai 子段改写
##          ai_type/point/area/turns；turns>0 时 start_turn 按当前回合落账；纯状态翻转零结算；
##          AI 字段随单位序列化出口走（存档/悔棋快照天然回滚）
##   场景⑬ 伤害触发（2026-11-29）：unit_damaged（实际掉血——护盾全额吸收/免死拦截不触发；
##          count=累计受击次数，occ 口径）+ unit_hp_below（percent 跌破边沿：掉血前 ≥ 阈值且
##          掉血后 < 阈值；已低于期间重复受击不重复触发；回阈上再跌破可再触发）
##
## 运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_event_runner.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

var m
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
	_test_static_layer()
	await _test_runtime_actions()
	await _test_save_undo_semantics()
	await _test_summon_replace_reach()
	await _test_camera_action()
	await _test_game_over_timing()
	await _test_move_multi()
	await _test_face_multi()
	await _test_plural_triggers()
	await _test_mutex_groups()
	await _test_action_turn_actions()
	await _test_set_ai_action()
	await _test_damage_triggers()
	print("关卡事件测试：%s，%d 项通过" % ["全绿" if failures == 0 else "有失败", checks - failures])
	quit(1 if failures > 0 else 0)


# ============================================================================
# 场景① 静态层
# ============================================================================

func _test_static_layer() -> void:
	# norm_events：缺省补全 / 非字典跳过 / once 缺省 true / 未知字段保留
	var events: Array = EventRunner.norm_events([
		{"trigger": {"type": "level_start"}, "actions": [{"type": "face", "ref": "a", "dir": "left"}]},
		"bad-item",
		{"id": "evt_x", "once": false, "trigger": {"type": "turn_start", "team": "enemy", "turn": 3},
			"actions": [], "future_field": 1},
	])
	_check(events.size() == 2, "① 非字典项跳过，剩 2 条")
	_check(str(events[0]["id"]) == "evt_001", "① 缺省 id 自动编号 evt_001")
	_check(bool(events[0]["once"]) == true, "① once 缺省 true")
	_check(str(events[1]["id"]) == "evt_x" and bool(events[1]["once"]) == false, "① 显式 id/once 保留")
	_check(int(events[1]["future_field"]) == 1, "① 未知字段保留（前向兼容）")
	_check(EventRunner.norm_events("not-array").is_empty(), "① 非数组输入 = 空")

	# match_trigger：五种触发器
	var ev_turn := {"trigger": {"type": "turn_start", "team": "enemy", "turn": 2}}
	_check(EventRunner.match_trigger(ev_turn, "turn_start", {"team": "enemy", "turn": 2}), "① turn_start 匹配同队同回合")
	_check(not EventRunner.match_trigger(ev_turn, "turn_start", {"team": "player", "turn": 2}), "① turn_start 队伍不符拒绝")
	_check(not EventRunner.match_trigger(ev_turn, "turn_start", {"team": "enemy", "turn": 3}), "① turn_start 回合不符拒绝")
	_check(not EventRunner.match_trigger(ev_turn, "turn_end", {"team": "enemy", "turn": 2}), "① 触发器类型不符拒绝")
	var ev_turn_any := {"trigger": {"type": "turn_end"}}
	_check(EventRunner.match_trigger(ev_turn_any, "turn_end", {"team": "player", "turn": 9}), "① turn 缺省 = 每次")
	_check(EventRunner.match_trigger({"trigger": {"type": "level_start"}}, "level_start", {}), "① level_start 恒匹配")
	_check(EventRunner.match_trigger({"trigger": {"type": "unit_died", "ref": "boss"}},
		"unit_died", {"ref": "boss"}), "① unit_died ref 匹配")
	_check(not EventRunner.match_trigger({"trigger": {"type": "unit_died", "ref": "boss"}},
		"unit_died", {"ref": "other"}), "① unit_died ref 不符拒绝")

	# match_trigger：unit_reached_cell（footprint 任一格命中 / team 过滤 / ref 过滤）
	var fake: Unit = Unit.new()
	fake.cell_size = 64
	fake.position = Vector2(3 * 64 + 32, 4 * 64 + 32)  # 锚点格 (3,4)
	var ev_reach := {"trigger": {"type": "unit_reached_cell", "cells": [[3, 4], [9, 9]]}}
	_check(EventRunner.match_trigger(ev_reach, "unit_reached_cell", {"unit": fake}), "① reached_cell 命中")
	_check(not EventRunner.match_trigger(ev_reach, "unit_reached_cell", {"unit": null}), "① reached_cell 无单位拒绝")
	var ev_reach_team := {"trigger": {"type": "unit_reached_cell", "cells": [[3, 4]], "team": "enemy"}}
	fake.team = "player"
	_check(not EventRunner.match_trigger(ev_reach_team, "unit_reached_cell", {"unit": fake}), "① reached_cell team 过滤")
	fake.queue_free()

	# match_trigger：复数条件（2026-11-29）——refs 任一命中 / team 叠加过滤 / count 不影响单次命中
	var ev_died_plural := {"trigger": {"type": "unit_died", "refs": ["a", "b"], "count": 2}}
	_check(EventRunner.match_trigger(ev_died_plural, "unit_died", {"ref": "b", "team": "enemy"}), "① died refs 任一命中")
	_check(not EventRunner.match_trigger(ev_died_plural, "unit_died", {"ref": "c", "team": "enemy"}), "① died refs 全不命中拒绝")
	var ev_died_team := {"trigger": {"type": "unit_died", "team": "player"}}
	_check(EventRunner.match_trigger(ev_died_team, "unit_died", {"ref": "", "team": "player"}), "① died team 过滤（无名单位也计数）")
	_check(not EventRunner.match_trigger(ev_died_team, "unit_died", {"ref": "x", "team": "enemy"}), "① died team 不符拒绝")
	fake = Unit.new()
	fake.cell_size = 64
	fake.position = Vector2(3 * 64 + 32, 4 * 64 + 32)  # 锚点格 (3,4)
	fake.ref_id = "a"
	var ev_reach_refs := {"trigger": {"type": "unit_reached_cell", "cells": [[3, 4]], "refs": ["a", "b"]}}
	_check(EventRunner.match_trigger(ev_reach_refs, "unit_reached_cell", {"unit": fake}), "① reached refs 任一命中")
	var ev_reach_refs2 := {"trigger": {"type": "unit_reached_cell", "cells": [[3, 4]], "refs": ["x"]}}
	_check(not EventRunner.match_trigger(ev_reach_refs2, "unit_reached_cell", {"unit": fake}), "① reached refs 全不命中拒绝")
	fake.queue_free()

	# validate_events：结构错误集
	var errs: Array[String] = EventRunner.validate_events([
		{"id": "a", "trigger": {"type": "nope"}, "actions": [{"type": "move", "ref": "u1", "to": [1, 1]}]},
		{"id": "b", "trigger": {"type": "turn_start"}, "actions": [{"type": "move", "ref": "u1"}]},
		{"id": "c", "trigger": {"type": "unit_died", "refs": ["u1", "ghost"]}, "actions": [{"type": "face", "ref": "u1"}]},
		{"id": "d", "trigger": {"type": "level_start"}, "actions": [{"type": "dialog", "dialog": "missing_dlg"}]},
		{"id": "e", "trigger": {"type": "level_start"}, "actions": [{"type": "retreat", "ref": "ghost"}]},
		{"id": "f", "trigger": {"type": "level_start"}, "actions": []},
	], ["u1"], ["dlg_ok"])
	_check(errs.size() == 7, "① 校验命中 7 处错误（实际 %d）" % errs.size())
	var joined := "; ".join(errs)
	_check(joined.contains("未知触发器"), "① 错误含未知触发器")
	_check(joined.contains("move 需要 to"), "① 错误含 move 缺 to")
	_check(joined.contains("face 需要 dir 或 toward"), "① 错误含 face 缺方向")
	_check(joined.contains("触发器 ref 'ghost' 未在关卡单位中定义"), "① 错误含 died refs 引用未知")
	_check(joined.contains("对话表无此 id"), "① 错误含对话 id 未知")
	_check(joined.contains("未在关卡单位中定义"), "① 错误含 ref 未知（撤退）")
	# validate_events（2026-11-29）：face 多单位并行结构校验
	var errs_f: Array[String] = EventRunner.validate_events([
		{"id": "f1", "trigger": {"type": "level_start"},
			"actions": [{"type": "face", "units": []}]},
		{"id": "f2", "trigger": {"type": "level_start"},
			"actions": [{"type": "face", "units": [{"ref": "u1"}]}]},
		{"id": "f3", "trigger": {"type": "level_start"},
			"actions": [{"type": "face", "units": [{"ref": "ghost", "dir": "up"}]}]},
		{"id": "f4", "trigger": {"type": "level_start"},
			"actions": [{"type": "face", "units": [{"ref": "u1", "dir": "nope"}]}]},
	], ["u1"])
	_check(errs_f.size() == 4, "① face 多单位校验命中 4 处（实际 %d）" % errs_f.size())
	var joined_f := "; ".join(errs_f)
	_check(joined_f.contains("face units 必须是非空数组"), "① 错误含 face units 空")
	_check(joined_f.contains("face units[0] 需要 dir 或 toward"), "① 错误含 face 条目缺方向")
	_check(joined_f.contains("face units[0] ref 'ghost' 未在关卡单位中定义"), "① 错误含 face 条目 ref 未知")
	_check(joined_f.contains("face units[0] dir 未知"), "① 错误含 face 条目 dir 未知")
	_check(EventRunner.validate_events([
		{"id": "okf", "trigger": {"type": "level_start"},
			"actions": [{"type": "face", "units": [
				{"ref": "u1", "dir": "left"}, {"ref": "u1", "toward": [2, 2]}]}]},
	], ["u1"]).is_empty(), "① face 多单位合法配置零错误")
	_check(EventRunner.validate_events([
		{"id": "ok", "trigger": {"type": "turn_start", "team": "player", "turn": 1},
			"actions": [{"type": "dialog", "dialog": "dlg_ok"}, {"type": "retreat", "ref": "u1"}]},
	], ["u1"], ["dlg_ok"]).is_empty(), "① 合法配置零错误")

	# validate_events（二期）：summon / replace 结构校验 + fx 引用图谱
	var errs2: Array[String] = EventRunner.validate_events([
		{"id": "s1", "trigger": {"type": "level_start"}, "actions": [{"type": "summon"}]},
		{"id": "s2", "trigger": {"type": "level_start"},
			"actions": [{"type": "summon", "units": [{"class": "x"}]}]},
		{"id": "s3", "trigger": {"type": "level_start"},
			"actions": [{"type": "summon", "units": [{"x": 1, "y": 2}]}]},
		{"id": "s4", "trigger": {"type": "level_start"},
			"actions": [{"type": "summon", "units": [
				{"x": 1, "y": 2, "class": "a", "ref": "dup"},
				{"x": 3, "y": 4, "class": "b", "ref": "dup"}]}]},
		{"id": "s5", "trigger": {"type": "level_start"},
			"actions": [{"type": "summon", "units": [{"x": 1, "y": 2, "class": "a", "ref": "sumx"}],
				"fx": "no_such_fx"}]},
		{"id": "s6", "trigger": {"type": "level_start"},
			"actions": [{"type": "summon", "units": [{"x": 1, "y": 2, "class": "a", "ref": "u1"}]}]},
		{"id": "r1", "trigger": {"type": "level_start"},
			"actions": [{"type": "replace", "with": {"class": "a"}}]},
		{"id": "r2", "trigger": {"type": "level_start"},
			"actions": [{"type": "replace", "ref": "ghost", "with": {"class": "a"}}]},
		{"id": "r3", "trigger": {"type": "level_start"},
			"actions": [{"type": "replace", "ref": "u1"}]},
		{"id": "r4", "trigger": {"type": "level_start"},
			"actions": [{"type": "replace", "ref": "u1", "with": {"level": 3}}]},
		{"id": "r5", "trigger": {"type": "level_start"},
			"actions": [{"type": "replace", "ref": "u1", "with": {"class": "a"},
				"inherit": ["hp_ratio", "nope"]}]},
	], ["u1"], [], ["smoke_ok"])
	_check(errs2.size() == 11, "① summon/replace 校验命中 11 处（实际 %d）" % errs2.size())
	var joined2 := "; ".join(errs2)
	_check(joined2.contains("summon 需要非空 units"), "① 校验含 summon 空列表")
	_check(joined2.contains("缺合法 x/y"), "① 校验含 summon 条目缺坐标")
	_check(joined2.contains("需要 character 或 class"), "① 校验含 summon/replace 条目缺单位来源")
	_check(joined2.contains("与同动作内 ref 'dup' 重名"), "① 校验含 summon 动作内重名")
	_check(joined2.contains("特效表无此 id 'no_such_fx'"), "① 校验含 summon fx 未知")
	_check(joined2.contains("与关卡单位重名"), "① 校验含 summon ref 撞关卡单位")
	_check(joined2.contains("replace 需要 ref"), "① 校验含 replace 缺 ref")
	_check(joined2.contains("替换 ref 'ghost' 未在关卡单位中定义"), "① 校验含 replace ref 未知")
	_check(joined2.contains("replace 需要非空 with"), "① 校验含 replace 缺 with")
	_check(joined2.contains("inherit 未知键 'nope'"), "① 校验含 inherit 未知键")
	_check(EventRunner.validate_events([
		{"id": "ok2", "trigger": {"type": "unit_reached_cell", "cells": [[1, 2]]},
			"actions": [
				{"type": "summon", "units": [{"x": 1, "y": 2, "class": "a", "ref": "newbie"}]},
				{"type": "replace", "ref": "u1", "with": {"class": "b"}},
			]},
	], ["u1"], [], ["death_smoke"]).is_empty(), "① summon/replace 合法配置零错误")

	# validate_events（2026-11-29）：supply_point 支援点动作（事件运行时向辎重系统追加落脚点）
	_check(EventRunner.ACTION_TYPES.has("supply_point"), "① supply_point 已注册动作类型")
	var errs3: Array[String] = EventRunner.validate_events([
		{"id": "p1", "trigger": {"type": "level_start"}, "actions": [{"type": "supply_point"}]},
		{"id": "p2", "trigger": {"type": "level_start"}, "actions": [{"type": "supply_point", "cell": [3, 4]}]},
	])
	_check(errs3.size() == 1, "① supply_point 校验命中 1 处（实际 %d）" % errs3.size())
	_check("; ".join(errs3).contains("supply_point 需要 cell"), "① 校验含 supply_point 缺 cell")
	_check(EventRunner.validate_events([
		{"id": "ok3", "trigger": {"type": "unit_reached_cell", "cells": [[5, 5]]},
			"actions": [{"type": "supply_point", "cell": [5, 5]}]},
	], [], [], []).is_empty(), "① supply_point 合法配置零错误")

	# validate_events（2026-11-29）：行动轮次动作 end_action/reactivate（ref/refs × team 选择器）
	_check(EventRunner.ACTION_TYPES.has("end_action") and EventRunner.ACTION_TYPES.has("reactivate"),
		"① end_action/reactivate 已注册动作类型")
	var errs6: Array[String] = EventRunner.validate_events([
		{"id": "e1", "trigger": {"type": "level_start"}, "actions": [{"type": "end_action"}]},
		{"id": "e2", "trigger": {"type": "level_start"}, "actions": [{"type": "end_action", "ref": "ghost"}]},
		{"id": "e3", "trigger": {"type": "level_start"}, "actions": [{"type": "reactivate", "team": "nope"}]},
	], ["u1"])
	_check(errs6.size() == 3, "① 行动轮次校验命中 3 处（实际 %d）" % errs6.size())
	var joined6 := "; ".join(errs6)
	_check(joined6.contains("需要 ref/refs 或 team 至少一项过滤"), "① 校验含无过滤报错")
	_check(joined6.contains("ref 'ghost' 未在关卡单位中定义"), "① 校验含 ref 未知")
	_check(joined6.contains("team 未知"), "① 校验含 team 非法")
	_check(EventRunner.validate_events([
		{"id": "ok8", "trigger": {"type": "turn_start"},
			"actions": [{"type": "end_action", "team": "enemy"},
				{"type": "reactivate", "refs": ["u1", "u2"]}]},
	], ["u1", "u2"]).is_empty(), "① 行动轮次合法配置零错误")

	# validate_events（2026-11-29）：move 多单位并行扩展（units:[{ref,to},...]，与单单位口径互斥优先）
	var errs4: Array[String] = EventRunner.validate_events([
		{"id": "m1", "trigger": {"type": "level_start"}, "actions": [{"type": "move", "units": []}]},
		{"id": "m2", "trigger": {"type": "level_start"}, "actions": [{"type": "move", "units": "nope"}]},
		{"id": "m3", "trigger": {"type": "level_start"}, "actions": [{"type": "move", "units": [{"ref": "", "to": [1, 1]}]}]},
		{"id": "m4", "trigger": {"type": "level_start"}, "actions": [{"type": "move", "units": [{"ref": "ghost", "to": [1, 1]}]}]},
		{"id": "m5", "trigger": {"type": "level_start"}, "actions": [{"type": "move", "units": [{"ref": "u1"}]}]},
		{"id": "m6", "trigger": {"type": "level_start"},
			"actions": [{"type": "move", "units": [{"ref": "u1", "to": [2, 2]}, "bad"]}]},
	], ["u1"])
	_check(errs4.size() == 6, "① move 多单位校验命中 6 处（实际 %d）" % errs4.size())
	var joined4 := "; ".join(errs4)
	_check(joined4.contains("move units 必须是非空数组"), "① 校验含 move units 空/非数组")
	_check(joined4.contains("move units[0] 缺 ref"), "① 校验含 move 条目缺 ref")
	_check(joined4.contains("move units[0] ref 'ghost' 未在关卡单位中定义"), "① 校验含 move 条目 ref 未知")
	_check(joined4.contains("move units[0] 需要 to=[x,y]"), "① 校验含 move 条目缺 to")
	_check(joined4.contains("move units[1] 非字典"), "① 校验含 move 条目非字典")
	_check(EventRunner.validate_events([
		{"id": "ok4", "trigger": {"type": "turn_start"},
			"actions": [{"type": "move", "units": [{"ref": "u1", "to": [1, 1]}, {"ref": "u2", "to": [2, 2]}]}]},
	], ["u1", "u2"]).is_empty(), "① move 多单位合法配置零错误")

	# validate_events（2026-11-29）：复数条件校验（refs 引用图谱 / team 取值 / count 非负）
	var errs5: Array[String] = EventRunner.validate_events([
		{"id": "n1", "trigger": {"type": "unit_died", "refs": ["ghost"]},
			"actions": [{"type": "face", "ref": "u1", "dir": "up"}]},
		{"id": "n2", "trigger": {"type": "unit_died", "count": -1},
			"actions": [{"type": "face", "ref": "u1", "dir": "up"}]},
		{"id": "n3", "trigger": {"type": "unit_reached_cell", "cells": [[1, 1]], "team": "both"},
			"actions": [{"type": "face", "ref": "u1", "dir": "up"}]},
	], ["u1"])
	_check(errs5.size() == 3, "① 复数条件校验命中 3 处（实际 %d）" % errs5.size())
	var joined5 := "; ".join(errs5)
	_check(joined5.contains("触发器 ref 'ghost' 未在关卡单位中定义"), "① 校验含 died refs 引用未知")
	_check(joined5.contains("数量阈值 count 不能为负"), "① 校验含 count 负数")
	_check(joined5.contains("触发器 team 未知"), "① 校验含 team 非法")
	_check(EventRunner.validate_events([
		{"id": "ok5", "trigger": {"type": "unit_died", "team": "enemy", "count": 3},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
		{"id": "ok6", "trigger": {"type": "unit_died", "refs": ["u1", "u2"], "count": 2},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
		{"id": "ok7", "trigger": {"type": "unit_reached_cell", "cells": [[1, 1]], "refs": ["u1"], "count": 2},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [1, 1]}]},
	], ["u1", "u2"], [], ["death_smoke"]).is_empty(), "① 复数条件合法配置零错误")

	# norm_dialog_lines：side 清洗 / show_portrait 缺省
	var lines: Array = EventRunner.norm_dialog_lines([
		{"side": "left", "speaker": "甲", "text": "x"},
		{"side": "middle", "speaker": "乙", "text": "y"},
		{"speaker": "旁白", "text": "z"},
	])
	_check(str(lines[0]["side"]) == "left" and bool(lines[0]["show_portrait"]) == true, "① 行 side 合法保留")
	_check(str(lines[1]["side"]) == "", "① 行 side 非法清空")
	_check(str(lines[2]["side"]) == "", "① 无 side = 旁白行")

	# norm_dialog_cast：cast 归一（2026-12-01 二期：对话级左/右角色配置）
	var cast: Dictionary = EventRunner.norm_dialog_cast({
		"left": {"speaker": "甲", "portrait": "a"},
		"right": {"portrait": "b"},
	})
	_check(str(cast["left"]["speaker"]) == "甲" and str(cast["left"]["portrait"]) == "a"
		and str(cast["right"]["portrait"]) == "b" and not (cast["right"] as Dictionary).has("speaker"),
		"① cast 双侧归一/空键剔除")
	_check(EventRunner.norm_dialog_cast(null).is_empty()
		and EventRunner.norm_dialog_cast({"left": "bad", "right": {}}).is_empty()
		and EventRunner.norm_dialog_cast({"left": {"speaker": ""}}).is_empty(),
		"① cast 非法/全空回退为空（旧行为）")


# ============================================================================
# 场景② 运行时集成（真实 Main + Battle0001）
# ============================================================================

func _by_ref(ref: String) -> Unit:
	for u: Unit in m.units:
		if is_instance_valid(u) and u.ref_id == ref:
			return u
	return null


## 指定格上的存活烟团特效计数（死亡单位自带烟团会混入统计，
## 场景②③还有跨段迟到的 queue_free——按格子定位事件 fx 才是精确断言）
func _count_fx_at(cell: Vector2i) -> int:
	var n := 0
	var pos: Vector2 = m.board.grid_to_world(cell)
	for c: Node in m.get_children():
		if c is DeathFx and (c as DeathFx).global_position == pos:
			n += 1
	return n


func _free_reach(u: Unit) -> Vector2i:
	var from: Vector2i = m.board.world_to_grid(u.position)
	var reach: Dictionary = m.board.get_reachable(from, u.eff_move(), u.size,
		Rules.path_blocked(u, m.units), Rules.land_blocked(u, m.units))
	for c: Vector2i in reach:
		if c != from:
			return c
	return from


func _test_runtime_actions() -> void:
	Main.pending_level_path = "res://data/levels/Battle0001.json"
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	if m.deploy_panel != null:
		m.deploy_panel.quick_deploy()
		m.deploy_panel._confirm.pressed.emit()
		await process_frame
	_check(m.event_runner != null and m.dialog_box != null, "② runner/对话框已随局创建")
	# 锚定两个 ActorID：敌方演员（移动/转向/死亡）与我方演员（撤退）
	var actor_b: Unit = null
	var actor_c: Unit = null
	for u: Unit in m.units:
		if u.team == "enemy" and actor_b == null:
			actor_b = u
		elif u.team == "player" and actor_c == null:
			actor_c = u
	_check(actor_b != null and actor_c != null, "② 演员单位就位")
	if actor_b == null or actor_c == null:
		return
	actor_b.ref_id = "actor_b"
	actor_c.ref_id = "actor_c"
	var actor_b_home: Vector2i = m.board.world_to_grid(actor_b.position)
	var dest := _free_reach(actor_b)
	_check(dest != actor_b_home, "② 移动目标格可达 %s" % dest)
	var kids_before: int = _count_fx_at(dest)

	# 注入事件集（move+face / fx / retreat / dialog auto）
	m.event_runner.setup_events([
		{"id": "evt_move", "trigger": {"type": "turn_start", "team": "player", "turn": 1},
			"actions": [{"type": "move", "ref": "actor_b", "to": [dest.x, dest.y]},
						{"type": "face", "ref": "actor_b", "dir": "left"}]},
		{"id": "evt_fx", "trigger": {"type": "turn_end", "team": "player"},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [dest.x, dest.y]}]},
		{"id": "evt_retreat", "trigger": {"type": "unit_died", "ref": "actor_b"},
			"actions": [{"type": "retreat", "ref": "actor_c"}]},
		{"id": "evt_dialog", "trigger": {"type": "level_start"},
			"actions": [{"type": "dialog", "auto": 0.02, "lines": [
				{"side": "left", "speaker": "测试甲", "text": "第一句"},
				{"speaker": "", "text": "旁白"},
				{"side": "right", "speaker": "测试乙", "show_portrait": false, "text": "第三句"}]}]},
	])
	m.event_runner.restore_fired([])

	# dialog（auto 放映）：notify 只入队 → drain 播完 → 不挂起、busy 还原
	m.event_runner.notify_level_start()
	_check(not m.event_runner.is_idle(), "② dialog 事件已入队")
	_check(not m.dialog_box.visible, "② 未 drain 对话框不弹出")
	await m.event_runner.drain()
	_check(m.event_runner.is_idle(), "② dialog drain 完毕")
	_check(not m.dialog_box.visible, "② dialog 播完自动隐藏")
	_check(not m.busy, "② drain 后 busy 还原 false")
	_check(m.event_runner.fired_list().has("evt_dialog"), "② once 落账 evt_dialog")
	# once：再次 notify 不入队
	m.event_runner.notify_level_start()
	_check(m.event_runner.is_idle(), "② once 事件不重复入队")

	# move + face（turn_start player turn 1，当前 turn_no=1）
	m.event_runner.notify_turn("player", "start")
	await m.event_runner.drain()
	_check(m.board.world_to_grid(actor_b.position) == dest, "② 事件移动到位 %s" % dest)
	_check(actor_b.facing == Unit.Facing.LEFT, "② face dir=left 生效")

	# fx（turn_end player）：death_smoke 场景实例挂到 main
	m.event_runner.notify_turn("player", "end")
	await m.event_runner.drain()
	_check(_count_fx_at(dest) == kids_before + 1, "② fx 场景实例已生成")
	_check(m.event_runner.fired_list().has("evt_fx"), "② once 落账 evt_fx")

	# unit_died → retreat：actor_b 死亡入队，drain 播出后 actor_c 撤退出列
	var unit_count_before: int = m.units.size()
	actor_b.hp = 0  # 直接进收敛函数的测试口径（生产路径由结算置 0）
	m._remove_dead([actor_b])
	_check(not m.event_runner.is_idle(), "② unit_died 已入队（收敛点 notify）")
	await m.event_runner.drain()
	_check(m.units.size() == unit_count_before - 1, "② retreat：actor_c 已出列")
	_check(_by_ref("actor_c") == null, "② retreat：ActorID 映射随单位失效")
	_check(m.event_runner.fired_list().has("evt_retreat"), "② once 落账 evt_retreat")
	_check(not m.busy, "② 全链 drain 后 busy 还原 false")


# ============================================================================
# 场景③ 存档/悔棋语义（拍板 ⑤）
# ============================================================================

func _test_save_undo_semantics() -> void:
	# 换用新鲜演员 actor_d（actor_b 在场景②已阵亡演出中，dying 守卫会跳过重杀）：
	# unit_died → fx（可重复观测：main 子节点 +1）
	var actor_d: Unit = null
	for u: Unit in m.units:
		if is_instance_valid(u) and u.team == "enemy" and u.hp > 0 and not u.dying:
			actor_d = u
			break
	_check(actor_d != null, "③ 新鲜敌方演员就位")
	if actor_d == null:
		return
	actor_d.ref_id = "actor_d"
	m.event_runner.setup_events([
		{"id": "evt_re", "trigger": {"type": "unit_died", "ref": "actor_d"},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
	])
	m.event_runner.restore_fired([])
	# 拍事件前快照（口径 = 悔棋/存档同一序列化出口）
	var pre: Dictionary = SaveSystem.serialize_battle_state(m).duplicate(true)
	_check((pre.get("events_fired", []) as Array).is_empty(), "③ 事件前快照 fired 为空")

	# 触发并播出 → fired 落账 + 进序列化
	var kids: int = _count_fx_at(Vector2i(0, 0))
	actor_d.hp = 0  # 直接进收敛函数的测试口径（生产路径由结算置 0）
	m._remove_dead([actor_d])
	await m.event_runner.drain()
	_check(m.event_runner.fired_list().has("evt_re"), "③ 触发后 fired 含 evt_re")
	var post: Dictionary = SaveSystem.serialize_battle_state(m)
	_check((post.get("events_fired", []) as Array).has("evt_re"), "③ events_fired 进序列化出口")
	_check(_count_fx_at(Vector2i(0, 0)) == kids + 1, "③ evt_re 的 fx 已播出（目标格 +1 烟团）")

	# 悔棋 apply 事件前快照 → fired 回滚 → 事件可重新触发（拍板 ⑤ 核心断言）
	m.battle_undo.apply(pre)
	await process_frame
	_check(not m.event_runner.fired_list().has("evt_re"), "③ 应用旧快照后 fired 回滚（evt_re 消失）")
	var actor_d2 := _by_ref("actor_d")
	_check(actor_d2 != null, "③ 快照重建：actor_d 复活且 ActorID 随档保留")
	if actor_d2 == null:
		return
	var kids2: int = _count_fx_at(Vector2i(0, 0))
	actor_d2.hp = 0
	m._remove_dead([actor_d2])
	_check(not m.event_runner.is_idle(), "③ 回滚后事件重新入队")
	await m.event_runner.drain()
	_check(_count_fx_at(Vector2i(0, 0)) == kids2 + 1, "③ 重触发后 fx 再次播出（目标格 +1 烟团）")
	_check(m.event_runner.fired_list().has("evt_re"), "③ 重触发 once 再落账")

	# restore_fired 直读档口径
	m.event_runner.restore_fired(["evt_a", "evt_b"])
	_check(m.event_runner.fired_list().size() == 2, "③ restore_fired 读档还原")
	m.event_runner.restore_fired([])
	_check(m.event_runner.fired_list().is_empty(), "③ restore_fired 清空")


# ============================================================================
# 场景④ 二期：summon / replace / unit_reached_cell（2026-11-28）
# ============================================================================

func _find_free_cell() -> Vector2i:
	for y in range(m.board.grid_height):
		for x in range(m.board.grid_width):
			var c := Vector2i(x, y)
			if Rules.birth_valid(c, 1, m.board, m.units):
				return c
	return Vector2i(-1, -1)


func _test_summon_replace_reach() -> void:
	var cell := _find_free_cell()
	_check(cell.x >= 0, "④ 召唤目标空格存在 %s" % cell)
	var actor: Unit = null
	for u: Unit in m.units:
		if is_instance_valid(u) and u.team == "enemy" and u.hp > 0 and not u.dying:
			actor = u
			break
	_check(actor != null, "④ 敌方演员就位")
	if cell.x < 0 or actor == null:
		return
	actor.ref_id = "actor_s"
	var occupied: Vector2i = actor.anchor_cell()
	var kids: int = _count_fx_at(cell)
	var n_units: int = m.units.size()

	# unit_reached_cell：不在格不入队；落格（位移口径）后入队 → drain 播出
	m.event_runner.setup_events([
		{"id": "evt_reach", "trigger": {"type": "unit_reached_cell", "cells": [[cell.x, cell.y]]},
			"actions": [{"type": "face", "ref": "actor_s", "dir": "up"}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_unit_settled(actor)
	_check(m.event_runner.is_idle(), "④ 未入格不触发")
	actor.position = m.board.grid_to_world(cell)
	m.event_runner.notify_unit_settled(actor)
	_check(not m.event_runner.is_idle(), "④ 到格入队")
	await m.event_runner.drain()
	_check(actor.facing == Unit.Facing.UP, "④ reached_cell 触发 face 动作")
	_check(m.event_runner.fired_list().has("evt_reach"), "④ once 落账 evt_reach")
	actor.position = m.board.grid_to_world(occupied)  # 挪回，腾出召唤格

	# summon：合法条目出生（ActorID 命名 + 出生烟团），占用落点条目跳过不中断队列
	# （setup_events 整表替换，分阶段注入——同触发器的多个事件一次 notify 会全部入队）
	m.event_runner.setup_events([
		{"id": "evt_sum", "trigger": {"type": "turn_end", "team": "player"},
			"actions": [{"type": "summon", "units": [
				{"class": "sword_warden", "team": "enemy", "x": cell.x, "y": cell.y, "ref": "sum_a"},
				{"class": "sword_warden", "team": "enemy", "x": occupied.x, "y": occupied.y, "ref": "sum_b"}]}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_turn("player", "end")
	await m.event_runner.drain()
	_check(m.units.size() == n_units + 1, "④ summon 只入列合法条目（+1）")
	var sum_a := _by_ref("sum_a")
	_check(sum_a != null, "④ sum_a 出生且 ref 命名")
	_check(_by_ref("sum_b") == null, "④ sum_b 占用落点跳过")
	_check(_count_fx_at(cell) == kids + 1, "④ 出生烟团（fx 缺省 death_smoke）")

	# replace 缺省全继承：落点/朝向继承原位 + hp 比例 + action_marks + 数组原位保序
	sum_a.hp = maxi(1, sum_a.max_hp * 3 / 10)
	sum_a.moved = true
	var idx_a: int = m.units.find(sum_a)
	var ratio := float(sum_a.hp) / float(sum_a.max_hp)
	m.event_runner.setup_events([
		{"id": "evt_rep", "trigger": {"type": "turn_end", "team": "player"},
			"actions": [{"type": "replace", "ref": "sum_a",
				"with": {"class": "sword_warden", "ref": "rep_a"}}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_turn("player", "end")
	await m.event_runner.drain()
	var rep_a := _by_ref("rep_a")
	_check(rep_a != null and _by_ref("sum_a") == null, "④ replace：新 ref 生效旧 ref 失效")
	_check(m.board.world_to_grid(rep_a.position) == cell, "④ replace：落点继承原位")
	_check(m.units.find(rep_a) == idx_a, "④ replace：units 数组原位保序")
	_check(absf(float(rep_a.hp) / float(rep_a.max_hp) - ratio) < 0.05, "④ replace：hp_ratio 比例继承")
	_check(rep_a.moved, "④ replace：action_marks 继承 moved")

	# replace inherit [] = 全新状态（同链二次替换：rep_a → rep_b）
	m.event_runner.setup_events([
		{"id": "evt_rep2", "trigger": {"type": "turn_end", "team": "player"},
			"actions": [{"type": "replace", "ref": "rep_a",
				"with": {"class": "sword_warden", "ref": "rep_b"}, "inherit": []}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_turn("player", "end")
	await m.event_runner.drain()
	var rep_b := _by_ref("rep_b")
	_check(rep_b != null and _by_ref("rep_a") == null, "④ inherit []：二次替换生效")
	_check(rep_b.hp == rep_b.max_hp and not rep_b.moved,
		"④ replace inherit [] = 全新状态")
	_check(not m.busy, "④ 全链 drain 后 busy 还原 false")


# ============================================================================
# 场景⑤ 镜头动作 camera（2026-11-28 对话演出：cell 居中 + zoom + restore 回位）
# 基线口径 = 每事件首次镜头动作前采集（_execute 开头清空），restore 只还原本事件内的镜头移动
# 轮4/5（2026-12-06）：远机位自动拉近——zoom 省略且当前缩放 < home×0.8 时目标缩放提到 home
#          （俯瞰/深缩下零位移失效的兜底），restore 还原远机位基线；显式 zoom 恒优先不被改写
# ============================================================================

func _test_camera_action() -> void:
	# 静态校验：camera 分支（cell 必填/zoom 非负/duration 非负，restore 免 cell）
	var verrs: Array = EventRunner.validate_events(
		[{"id": "e1", "trigger": {"type": "level_start"},
			"actions": [{"type": "camera"}]}])
	_check(verrs.size() == 1 and str(verrs[0]).contains("cell"), "⑤ 校验：camera 缺 cell 报错")
	verrs = EventRunner.validate_events(
		[{"id": "e2", "trigger": {"type": "level_start"},
			"actions": [{"type": "camera", "cell": [1, 1], "zoom": -1.0}]}])
	_check(verrs.size() == 1 and str(verrs[0]).contains("zoom"), "⑤ 校验：zoom 负数报错")
	verrs = EventRunner.validate_events(
		[{"id": "e3", "trigger": {"type": "level_start"},
			"actions": [{"type": "camera", "cell": [1, 1], "duration": -0.5}]}])
	_check(verrs.size() == 1 and str(verrs[0]).contains("duration"), "⑤ 校验：duration 负数报错")
	verrs = EventRunner.validate_events(
		[{"id": "e4", "trigger": {"type": "level_start"},
			"actions": [{"type": "camera", "restore": true}]}])
	_check(verrs.is_empty(), "⑤ 校验：restore 免 cell 通过")
	if m == null or not is_instance_valid(m) or m.camera == null:
		_check(false, "⑤ 复用主场景存在")
		return
	# 地图上一左一右两格（headless 视口 1920×1920 下横向中段两格会被硬边距钳到同一点，
	# 选 2,1 / 13,8 拉开距离；zoom 2.2 高于动态下限 floor≈1.87，不会被 _process 每帧抬回）
	var c1 := Vector2i(2, 1)
	var c2 := Vector2i(13, 8)
	var base_pos: Vector2 = m.camera.position
	var vp: Vector2 = m.get_viewport_rect().size
	# 轮1：单事件推近 c1（zoom 2.2，wait 等补间播完）
	m.event_runner.setup_events([
		{"id": "evt_cam1", "trigger": {"type": "level_start"},
			"actions": [{"type": "camera", "cell": [c1.x, c1.y], "zoom": 2.2, "duration": 0.02}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_level_start()
	await m.event_runner.drain()
	_check(is_equal_approx(m.camera.zoom.x, 2.2), "⑤ camera zoom=2.2 生效")
	# 期望落点 = 目标格居中 + 硬边距钳制（与执行器同一套公式，含 x 轴坍缩锁中的口径）
	var world1: Vector2 = m.board.grid_to_world(c1)
	var zt := Vector2(2.2, 2.2)
	var exp_pos: Vector2 = world1 - vp / 2.0 / zt
	var hard: Array = m._camera_edge_limits(
		Vector2(Main.CAMERA_EDGE_HARD_PX, Main.CAMERA_EDGE_HARD_PX) / zt, zt)
	exp_pos = exp_pos.clamp(hard[0], hard[1])
	_check(m.camera.position.distance_to(exp_pos) < 1.0, "⑤ camera c1 落点 = 居中+钳制口径")
	_check(m.camera.position.distance_to(base_pos) > 1.0, "⑤ camera 机位已离开原位置")
	_check(m.event_runner.fired_list().has("evt_cam1"), "⑤ once 落账 evt_cam1")
	var pos1: Vector2 = m.camera.position
	# 轮2：平移 c2（zoom 省略 = 保持缩放）——回归 2026-11-29 锚定零位移 bug：居中口径下镜头必须真的离开原机位
	m.event_runner.setup_events([
		{"id": "evt_cam2", "trigger": {"type": "level_start"},
			"actions": [{"type": "camera", "cell": [c2.x, c2.y], "duration": 0.02}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_level_start()
	await m.event_runner.drain()
	var world2: Vector2 = m.board.grid_to_world(c2)
	var exp2: Vector2 = world2 - vp / 2.0 / zt
	var hard2: Array = m._camera_edge_limits(
		Vector2(Main.CAMERA_EDGE_HARD_PX, Main.CAMERA_EDGE_HARD_PX) / zt, zt)
	exp2 = exp2.clamp(hard2[0], hard2[1])
	_check(m.camera.position.distance_to(exp2) < 1.0, "⑤ camera 平移落点 = 居中+钳制口径")
	_check(m.camera.position.distance_to(pos1) > 1.0, "⑤ camera 平移（zoom 省略）真的离开原机位")
	_check(is_equal_approx(m.camera.zoom.x, 2.2), "⑤ 平移不动缩放（zoom 省略 = 保持）")
	var pos2: Vector2 = m.camera.position
	# 轮3：同事件内 推近 c1（zoom 省略）→ restore 回位（基线 = 本事件 evt_cam3 首个动作前 = pos2，非跨事件基线）
	m.event_runner.setup_events([
		{"id": "evt_cam3", "trigger": {"type": "level_start"},
			"actions": [{"type": "camera", "cell": [c1.x, c1.y], "duration": 0.02},
						{"type": "camera", "restore": true, "duration": 0.02}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_level_start()
	await m.event_runner.drain()
	_check(m.camera.position.distance_to(pos2) < 1.0,
		"⑤ restore 回位 = 本事件首次镜头前机位（非跨事件基线）")
	_check(m.camera.position.distance_to(pos1) > 1.0, "⑤ restore 回位点 ≠ 更早事件的机位")
	_check(is_equal_approx(m.camera.zoom.x, 2.2), "⑤ restore 不动缩放（基线 zoom 沿用轮1 后值）")
	_check(not m.busy, "⑤ 镜头链 drain 后 busy 还原 false")
	# 轮4：远机位自动拉近（2026-12-06 实报修复：俯瞰/深缩下 zoom 省略的 camera 动作——目标格本就大致
	# 在画面中央，居中补间退化为零位移、聚焦演出不可感知；当前缩放 < home × CAMERA_AUTO_ZOOM_TOLERANCE
	# 时目标缩放自动提到 home，与平移同补间）。1.5 远低于阈值（home=2.5 → 阈值 2.0）；
	# _process 每帧兜底可先抬到动态下限 ≈1.87，断言统一走阈值/公式口径（落点公式与执行器同一套）
	var home_z: float = maxf(m._battle_home_zoom.x, m._zoom_floor(false))
	var zf := Vector2(clampf(home_z, Main.ZOOM_MIN, Main.ZOOM_MAX),
		clampf(home_z, Main.ZOOM_MIN, Main.ZOOM_MAX))
	m.camera.zoom = Vector2(1.5, 1.5)
	m.event_runner.setup_events([
		{"id": "evt_cam4", "trigger": {"type": "level_start"},
			"actions": [{"type": "camera", "cell": [c1.x, c1.y], "duration": 0.02}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_level_start()
	await m.event_runner.drain()
	_check(is_equal_approx(m.camera.zoom.x, zf.x), "⑤ 远机位 zoom 省略自动拉近到 home")
	var expf: Vector2 = m.board.grid_to_world(c1) - vp / 2.0 / zf
	var hardf: Array = m._camera_edge_limits(
		Vector2(Main.CAMERA_EDGE_HARD_PX, Main.CAMERA_EDGE_HARD_PX) / zf, zf)
	expf = expf.clamp(hardf[0], hardf[1])
	_check(m.camera.position.distance_to(expf) < 1.0, "⑤ 远机位拉近落点 = 居中+钳制口径")
	# 轮4b：同事件内 restore——自动拉近播完回位到远机位基线，不污染玩家机位
	m.camera.zoom = Vector2(1.5, 1.5)
	m.event_runner.setup_events([
		{"id": "evt_cam4b", "trigger": {"type": "level_start"},
			"actions": [{"type": "camera", "cell": [c2.x, c2.y], "duration": 0.02},
						{"type": "camera", "restore": true, "duration": 0.02}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_level_start()
	await m.event_runner.drain()
	_check(m.camera.zoom.x < home_z * EventRunner.CAMERA_AUTO_ZOOM_TOLERANCE,
		"⑤ restore 还原远机位基线（不污染玩家机位）")
	# 轮5：显式 zoom 恒优先——远机位下显式写 1.9（高于动态下限 1.87、低于阈值 2.0）不被兜底改写
	m.event_runner.setup_events([
		{"id": "evt_cam5", "trigger": {"type": "level_start"},
			"actions": [{"type": "camera", "cell": [c2.x, c2.y], "zoom": 1.9, "duration": 0.02}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_level_start()
	await m.event_runner.drain()
	_check(is_equal_approx(m.camera.zoom.x, 1.9), "⑤ 显式 zoom 优先（远机位下不被自动拉近改写）")
	_check(not m.busy, "⑤ 远机位镜头链 drain 后 busy 还原 false")


# ============================================================================
# 场景⑥ 终局时序（2026-11-29）：事件完整播完才弹终局弹窗 + 弹窗期不触发新事件
# 开局剧本"全员撤退（→ judge 判敌胜）+ 尾部长对话"：撤退落账后对话仍在播——
# 此时终局不得判定（draining 期 _check_victory 空转）；drain 末尾统一 flush 才 game_over
# ============================================================================

func _test_game_over_timing() -> void:
	Main.pending_level_path = "res://data/levels/Battle0001.json"
	var m2 = load("res://scenes/main.tscn").instantiate()
	root.add_child(m2)
	await process_frame
	await process_frame
	if m2.deploy_panel != null:
		m2.deploy_panel.quick_deploy()
		m2.deploy_panel._confirm.pressed.emit()
		await process_frame
	# 收集全体我方单位 ref，构造"全员撤退 + 尾部长对话（auto 1s 保底拖过轮询）"开局剧本
	var refs: Array = []
	for u: Unit in m2.units:
		if is_instance_valid(u) and u.team == "player":
			if u.ref_id == "":
				u.ref_id = "p_%d" % refs.size()
			refs.append(u.ref_id)
	_check(not refs.is_empty(), "⑥ 我方演员就位 %d 名" % refs.size())
	var acts: Array = []
	for r: String in refs:
		acts.append({"type": "retreat", "ref": r})
	acts.append({"type": "dialog", "auto": 1.0, "lines": [{"speaker": "旁白", "text": "尾声"}]})
	m2.event_runner.setup_events([
		{"id": "evt_all_retreat", "trigger": {"type": "level_start"}, "actions": acts},
	])
	m2.event_runner.restore_fired([])
	m2.event_runner.notify_level_start()
	m2.event_runner.drain()  # 后台协程播出（fire-and-forget；完成态以 draining 标志轮询为准）
	# 轮询等待我方单位出列完毕（带帧数兜底防死循环）；此时尾部对话未播完 = 事件仍在播出
	var alive_players := func() -> int:
		var n := 0
		for u: Unit in m2.units:
			if is_instance_valid(u) and u.team == "player":
				n += 1
		return n
	var guard := 0
	while alive_players.call() > 0 and guard < 600:
		guard += 1
		await process_frame
	_check(alive_players.call() == 0, "⑥ 全员撤退出列完毕（%d 帧）" % guard)
	_check(m2.event_runner.draining, "⑥ 撤退完成时事件仍在播出（draining=true）")
	m2._check_victory()  # draining 期直调判定 = 空转
	_check(not m2.game_manager.game_over, "⑥ 事件未播完不弹终局（draining 期判定推迟）")
	guard = 0
	while m2.event_runner.draining and guard < 1200:  # 等同一 drain 协程跑完（尾部对话 auto 1s）
		guard += 1
		await process_frame
	_check(not m2.event_runner.draining, "⑥ drain 结束 draining 复位")
	_check(m2.game_manager.game_over, "⑥ 事件播完才判终局（game_over=true）")
	_check(m2.game_manager.winner == "enemy", "⑥ 我方全员撤退 → 敌胜")
	# 终局弹窗展示期触发入口关闭：notify 一律不入队
	m2.event_runner.notify_level_start()
	m2.event_runner.notify_turn("player", "start")
	_check(m2.event_runner.is_idle(), "⑥ 终局后不再触发新事件")
	# _finish_game 幂等：drain 末尾 flush + 挂接点二次判定不重复终局、不报错
	m2._check_victory()
	_check(m2.game_manager.game_over and m2.game_manager.winner == "enemy",
		"⑥ 重复判定幂等（仍同一次终局）")
	m2.queue_free()
	await process_frame


# ============================================================================
# 场景⑦ 多单位并行 move（2026-11-29）：units:[{ref,to},...] 一条动作全体同帧起步
# ============================================================================

func _test_move_multi() -> void:
	if m == null or not is_instance_valid(m):
		_check(false, "⑦ 主场景存在")
		return
	# 双演员：敌方 rep_b（场景④替换产物）+ 一名存活我方单位
	var actor1: Unit = _by_ref("rep_b")
	var actor2: Unit = null
	for u: Unit in m.units:
		if is_instance_valid(u) and u.team == "player" and u.hp > 0 and not u.dying:
			actor2 = u
			break
	_check(actor1 != null and actor2 != null, "⑦ 双演员就位")
	if actor1 == null or actor2 == null:
		return
	actor2.ref_id = "actor_m2"
	var dest1 := _free_reach(actor1)
	var dest2 := _free_reach(actor2)
	var home1: Vector2 = actor1.position
	var home2: Vector2 = actor2.position
	m.event_runner.setup_events([
		{"id": "evt_move_multi", "trigger": {"type": "turn_start", "team": "player"},
			"actions": [{"type": "move",
				"units": [{"ref": "rep_b", "to": [dest1.x, dest1.y]},
						  {"ref": "actor_m2", "to": [dest2.x, dest2.y]}]}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_turn("player", "start")
	m.event_runner.drain()  # 后台播出（fire-and-forget；与场景⑥同口径）
	# 并行铁证：3 帧内双单位均已离起点。若实现是串行（等前一单位播完再动第二名），
	# 单位1 起步即 0.12s+/格 ≈ 8 帧，3 帧时单位2 必仍在起点
	for i in 3:
		await process_frame
	_check(actor1.position.distance_to(home1) > 0.5, "⑦ 多单位并行：单位1 已起步")
	_check(actor2.position.distance_to(home2) > 0.5, "⑦ 多单位并行：单位2 已起步（非串行）")
	# wait=true 收口：等最慢一条播完 drain 才结束，双单位均到位
	var guard := 0
	while m.event_runner.draining and guard < 1200:
		guard += 1
		await process_frame
	_check(not m.event_runner.draining, "⑦ 多单位 drain 结束（wait 等最慢一条）")
	_check(m.board.world_to_grid(actor1.position) == dest1, "⑦ 单位1 到位 %s" % dest1)
	_check(m.board.world_to_grid(actor2.position) == dest2, "⑦ 单位2 到位 %s" % dest2)
	_check(m.event_runner.fired_list().has("evt_move_multi"), "⑦ once 落账 evt_move_multi")
	_check(not m.busy, "⑦ drain 后 busy 还原 false")


# ============================================================================
# 场景⑧ 多单位并行 face（2026-11-29）：units:[{ref,dir|toward},...] 逐条目生效
# ============================================================================

func _test_face_multi() -> void:
	if m == null or not is_instance_valid(m):
		_check(false, "⑧ 主场景存在")
		return
	# 双演员：一名敌方 + 一名我方存活单位
	var actor1: Unit = null
	var actor2: Unit = null
	for u: Unit in m.units:
		if not is_instance_valid(u) or u.hp <= 0 or u.dying:
			continue
		if u.team == "enemy" and actor1 == null:
			actor1 = u
		elif u.team == "player" and actor2 == null:
			actor2 = u
	_check(actor1 != null and actor2 != null, "⑧ 双演员就位")
	if actor1 == null or actor2 == null:
		return
	actor1.ref_id = "face_a1"
	actor2.ref_id = "face_a2"
	# toward 目标格：actor2 锚点格正下方一格（face_toward 以 actor2 自身锚点求朝向，
	# 同列 +1 ⇒ 必然朝下）
	var below: Vector2i = m.board.world_to_grid(actor2.position) + Vector2i(0, 1)
	m.event_runner.setup_events([
		{"id": "evt_face_multi", "trigger": {"type": "turn_start", "team": "player"},
			"actions": [{"type": "face", "units": [
				{"ref": "face_a1", "dir": "right"},
				{"ref": "face_a2", "toward": [below.x, below.y]}]}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_turn("player", "start")
	await m.event_runner.drain()
	_check(actor1.facing == Unit.Facing.RIGHT, "⑧ face 多单位：dir=right 生效")
	_check(actor2.facing == Unit.Facing.DOWN, "⑧ face 多单位：toward 下方格 → 朝下")
	_check(m.event_runner.fired_list().has("evt_face_multi"), "⑧ once 落账 evt_face_multi")
	_check(not m.busy, "⑧ drain 后 busy 还原 false")


# ============================================================================
# 场景⑨ 复数条件（2026-11-29）：refs[]（任一命中）+ team 过滤 + count 数量阈值
# ============================================================================

func _test_plural_triggers() -> void:
	if m == null or not is_instance_valid(m):
		_check(false, "⑨ 复用主场景存在")
		return
	# 现召 2 我方 + 4 敌方演员（不依赖前序场景存活状态；敌方多留一个不杀防"全灭"类目标误判）
	var spawned: Dictionary = {}
	for spec: Array in [["plu_a", "player"], ["plu_b", "player"],
			["plu_e1", "enemy"], ["plu_e2", "enemy"], ["plu_e3", "enemy"], ["plu_e4", "enemy"]]:
		var c: Vector2i = _find_free_cell()
		_check(c.x >= 0, "⑨ 出生空格存在 %s" % spec[0])
		if c.x < 0:
			return
		var u: Unit = m._spawn_unit({"class": "sword_warden", "team": spec[1],
			"x": c.x, "y": c.y, "ref": spec[0]}, false)
		_check(u != null, "⑨ %s 出生" % spec[0])
		if u == null:
			return
		spawned[spec[0]] = u
	var kids0: int = _count_fx_at(Vector2i(0, 0))

	m.event_runner.setup_events([
		{"id": "evt_any", "trigger": {"type": "unit_died", "refs": ["plu_e1", "plu_e2"]},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
		{"id": "evt_c2", "once": false,
			"trigger": {"type": "unit_died",
				"refs": ["plu_e1", "plu_e2", "plu_e3", "plu_e4"], "count": 2},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
		{"id": "evt_team", "trigger": {"type": "unit_died", "team": "enemy", "count": 2},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.restore_progress({})
	var fire_counts := {"evt_c2": 0}
	m.event_runner.event_finished.connect(func(id: String) -> void:
		if fire_counts.has(id):
			fire_counts[id] = int(fire_counts[id]) + 1)
	var c2_fires := func() -> int:
		return int(fire_counts["evt_c2"])

	# 第一次死亡：refs 任一命中 → evt_any 触发；count=2 两个阈值事件都只累计不触发
	(spawned["plu_e1"] as Unit).hp = 0
	m._remove_dead([spawned["plu_e1"]])
	_check(m.event_runner.fired_list().has("evt_any"), "⑨ died refs 任一命中即触发（plu_e1）")
	_check(not m.event_runner.fired_list().has("evt_c2") and not m.event_runner.fired_list().has("evt_team"),
		"⑨ 首次死亡：阈值事件未触发（1/2）")
	await m.event_runner.drain()

	# 阈值进度已随序列化出口落账：快照里能看到 evt_c2/evt_team 的进度键
	var snap: Dictionary = SaveSystem.serialize_battle_state(m)
	var prog: Dictionary = snap.get("events_progress", {}) as Dictionary
	var pevents: Dictionary = prog.get("events", {}) as Dictionary
	_check((pevents.get("evt_c2", {}) as Dictionary).get("keys", []) == ["plu_e1"],
		"⑨ events_progress 快照含 evt_c2 进度键 [plu_e1]")
	_check(not (pevents.get("evt_team", {}) as Dictionary).get("keys", []).is_empty(),
		"⑨ events_progress 快照含 evt_team 进度（occ 键）")

	# 快照还原后再死一个：两个阈值同时达标（evt_c2 个体去重口径 / evt_team 死亡次数口径）
	m.event_runner.restore_fired(snap.get("events_fired", []))
	m.event_runner.restore_progress(snap.get("events_progress", {}))
	(spawned["plu_e2"] as Unit).hp = 0
	m._remove_dead([spawned["plu_e2"]])
	_check(m.event_runner.fired_list().has("evt_c2") and m.event_runner.fired_list().has("evt_team"),
		"⑨ 第二次死亡：阈值双双达标（2/2）")
	await m.event_runner.drain()
	_check(c2_fires.call() == 1, "⑨ evt_c2 第一次播出（实际 %d 次）" % c2_fires.call())

	# once=false 达标清零重计：再死两个 → 第二轮触发（once=true 的 evt_any/evt_team 不再触发）
	(spawned["plu_e3"] as Unit).hp = 0
	m._remove_dead([spawned["plu_e3"]])
	_check(c2_fires.call() == 1, "⑨ once=false 重计期：第 1 个不触发")
	(spawned["plu_e4"] as Unit).hp = 0
	m._remove_dead([spawned["plu_e4"]])
	await m.event_runner.drain()
	_check(c2_fires.call() == 2, "⑨ once=false 第二轮达标再触发（实际 %d 次）" % c2_fires.call())
	_check(_count_fx_at(Vector2i(0, 0)) >= kids0 + 3, "⑨ 三次播出的 fx 已生成")

	# unit_reached_cell 复数：refs 两个单位 + count 2 → 两人各抵达一格才触发；
	# 非名单单位（敌方残留）先到不算
	var cell_a: Vector2i = _find_free_cell()
	var cell_b: Vector2i = _find_free_cell()
	_check(cell_a.x >= 0 and cell_b.x >= 0, "⑨ 抵达目标两格可用")
	if cell_a.x < 0 or cell_b.x < 0:
		return
	m.event_runner.setup_events([
		{"id": "evt_reach2", "trigger": {"type": "unit_reached_cell",
				"cells": [[cell_a.x, cell_a.y], [cell_b.x, cell_b.y]],
				"refs": ["plu_a", "plu_b"], "count": 2},
			"actions": [{"type": "face", "ref": "plu_a", "dir": "up"}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.restore_progress({})
	var stranger: Unit = null
	for u2: Unit in m.units:
		if is_instance_valid(u2) and u2.team == "enemy" and u2.hp > 0 and not u2.dying:
			stranger = u2
			break
	if stranger != null:
		stranger.position = m.board.grid_to_world(cell_a)
		m.event_runner.notify_unit_settled(stranger)
		_check(m.event_runner.is_idle(), "⑨ 非名单单位抵达不计数")
		var away: Vector2i = _find_free_cell()
		if away.x >= 0:
			stranger.position = m.board.grid_to_world(away)  # 挪开，别挡名单单位落格
	(spawned["plu_a"] as Unit).position = m.board.grid_to_world(cell_a)
	m.event_runner.notify_unit_settled(spawned["plu_a"])
	_check(m.event_runner.is_idle(), "⑨ 名单首个抵达不触发（1/2）")
	(spawned["plu_b"] as Unit).position = m.board.grid_to_world(cell_b)
	m.event_runner.notify_unit_settled(spawned["plu_b"])
	_check(not m.event_runner.is_idle(), "⑨ 名单第二人抵达触发（2/2）")
	await m.event_runner.drain()
	_check(m.event_runner.fired_list().has("evt_reach2"), "⑨ once 落账 evt_reach2")
	_check(not m.busy, "⑨ 全链 drain 后 busy 还原 false")


# ============================================================================
# 场景⑩ 互斥组（2026-11-29）：同组事件互斥——声明顺序第一个触发者胜出封组，其余永久不再评估
# ============================================================================

func _test_mutex_groups() -> void:
	if m == null or not is_instance_valid(m):
		_check(false, "⑩ 复用主场景存在")
		return
	# 播出计数（event_finished 信号口径——fired 落账在入队时，不证明播完）
	var played := {}
	m.event_runner.event_finished.connect(func(id: String) -> void:
		played[id] = int(played.get(id, 0)) + 1)

	# 静态校验：group 类型 + 单事件组（互斥写错：漏写另一分支）
	var gerrs: Array[String] = EventRunner.validate_events([
		{"id": "x1", "group": 123, "trigger": {"type": "level_start"},
			"actions": [{"type": "face", "ref": "u1", "dir": "up"}]},
		{"id": "x2", "group": "solo", "trigger": {"type": "level_start"},
			"actions": [{"type": "face", "ref": "u1", "dir": "up"}]},
		{"id": "x3", "group": "duo", "trigger": {"type": "level_start"},
			"actions": [{"type": "face", "ref": "u1", "dir": "up"}]},
		{"id": "x4", "group": "duo", "trigger": {"type": "turn_start"},
			"actions": [{"type": "face", "ref": "u1", "dir": "down"}]},
	], ["u1"])
	_check(gerrs.size() == 2, "⑩ 互斥组校验命中 2 处（实际 %d）" % gerrs.size())
	var gjoined := "; ".join(gerrs)
	_check(gjoined.contains("group 必须是字符串"), "⑩ 校验含 group 非字符串")
	_check(gjoined.contains("'solo' 只有 1 个事件"), "⑩ 校验含单事件组")
	_check(EventRunner.validate_events([
		{"id": "ok_g1", "group": "br", "trigger": {"type": "level_start"},
			"actions": [{"type": "face", "ref": "u1", "dir": "up"}]},
		{"id": "ok_g2", "group": "br", "trigger": {"type": "turn_start"},
			"actions": [{"type": "face", "ref": "u1", "dir": "down"}]},
	], ["u1"]).is_empty(), "⑩ 合法互斥组零错误")

	# 轮1：A 先声明 → A 胜出，B 被组拦截（once 未消耗），别的组不受影响
	m.event_runner.setup_events([
		{"id": "gA", "group": "br", "trigger": {"type": "level_start"},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
		{"id": "gB", "group": "br", "trigger": {"type": "level_start"},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
		{"id": "gC", "group": "br2", "trigger": {"type": "level_start"},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
		{"id": "gC2", "group": "br2", "trigger": {"type": "turn_start", "turn": 99},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_level_start()
	_check(not m.event_runner.is_idle(), "⑩ 开局通知入队")
	await m.event_runner.drain()
	_check(m.event_runner.fired_list().has("gA"), "⑩ A 胜出落账")
	_check(not m.event_runner.fired_list().has("gB"), "⑩ B 被组拦截（once 未消耗）")
	_check(m.event_runner.fired_list().has("gC"), "⑩ 别的组不受影响")
	_check(int(played.get("gA", 0)) == 1 and int(played.get("gC", 0)) == 1 and not played.has("gB"),
		"⑩ 播出计数：A/C 各 1 次，B 为 0")
	_check(not m.event_runner.fired_list().has("gC2"), "⑩ 同组另一成员触发条件未到（保持挂起，不被误封）")
	# 再次通知：B 永久不再评估
	m.event_runner.notify_level_start()
	_check(m.event_runner.is_idle(), "⑩ 封组后 B 不再入队")

	# 轮2：声明顺序决胜——B2 在前则 B2 胜出（双向互斥对称性）
	played.clear()
	m.event_runner.setup_events([
		{"id": "gB2", "group": "br", "trigger": {"type": "level_start"},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
		{"id": "gA2", "group": "br", "trigger": {"type": "level_start"},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_level_start()
	await m.event_runner.drain()
	_check(m.event_runner.fired_list().has("gB2") and not m.event_runner.fired_list().has("gA2"),
		"⑩ 声明顺序靠前者胜出（B2 先）")
	_check(int(played.get("gB2", 0)) == 1 and not played.has("gA2"), "⑩ 播出计数：B2 播 1 次，A2 为 0")

	# 轮3：读档口径——restore_fired 携带已落账集合 → 组状态反推重建 → B 仍被封
	m.event_runner.setup_events([
		{"id": "gA", "group": "br", "trigger": {"type": "level_start"},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
		{"id": "gB", "group": "br", "trigger": {"type": "level_start"},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
	])
	m.event_runner.restore_fired(["gA"])  # 模拟读档：gA 已触发过
	m.event_runner.notify_level_start()
	_check(m.event_runner.is_idle(), "⑩ 读档重建组状态：B 仍被封组")
	_check(not m.event_runner.fired_list().has("gB"), "⑩ 读档后 B once 未消耗")

	# 轮4：拆分法——A 已触发时 B 只播前半（ungrouped front 照常，同组 back 被封）
	played.clear()
	m.event_runner.setup_events([
		{"id": "gA", "group": "br", "trigger": {"type": "level_start"},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
		{"id": "gFront", "trigger": {"type": "level_start"},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
		{"id": "gBack", "group": "br", "trigger": {"type": "level_start"},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
	])
	m.event_runner.restore_fired(["gA"])  # gA 在事件表内 → 组 "br" 反推为已消耗
	m.event_runner.notify_level_start()
	await m.event_runner.drain()
	_check(not played.has("gA"), "⑩ 拆分法：gA 已落账不重播")
	_check(int(played.get("gFront", 0)) == 1, "⑩ 拆分法：B 前半照常播出")
	_check(not m.event_runner.fired_list().has("gBack") and not played.has("gBack"),
		"⑩ 拆分法：B 后半被封组跳过")


# ============================================================================
# 场景⑪ 行动轮次动作（2026-11-29）：end_action 强制置灰 / reactivate 重新激活
# 选择器口径：ref/refs 名单（任一）× team 过滤（AND）；纯状态翻转零结算
# ============================================================================

func _test_action_turn_actions() -> void:
	if m == null or not is_instance_valid(m):
		_check(false, "⑪ 复用主场景存在")
		return
	# 现召 2 我方 + 2 敌方演员（不依赖前序场景存活状态）
	var cast := {}
	for spec: Array in [["act_p1", "player"], ["act_p2", "player"],
			["act_e1", "enemy"], ["act_e2", "enemy"]]:
		var c: Vector2i = _find_free_cell()
		_check(c.x >= 0, "⑪ 出生空格存在 %s" % spec[0])
		if c.x < 0:
			return
		var u: Unit = m._spawn_unit({"class": "sword_warden", "team": spec[1],
			"x": c.x, "y": c.y, "ref": spec[0]}, false)
		_check(u != null, "⑪ %s 出生" % spec[0])
		if u == null:
			return
		cast[spec[0]] = u
	# 预置状态：p2 已行动（含 canto 突击移动态 + 再行动减伤窗口）；e1/e2 已行动；p1 带移动段计数
	(cast["act_p2"] as Unit).moved = true
	(cast["act_p2"] as Unit).canto = true
	(cast["act_p2"] as Unit).re_action_pending = true
	(cast["act_e1"] as Unit).moved = true
	(cast["act_e2"] as Unit).moved = true
	(cast["act_p1"] as Unit).moved_cells = 5

	# 轮1：end_action team=player 全体——p1 置灰、p2 保持置灰且 canto/减伤窗口收掉；敌方不动
	m.event_runner.setup_events([
		{"id": "evt_end", "trigger": {"type": "turn_start", "team": "player"},
			"actions": [{"type": "end_action", "team": "player"}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_turn("player", "start")
	await m.event_runner.drain()
	_check((cast["act_p1"] as Unit).moved, "⑪ end_action 我方全体：p1 置灰")
	_check((cast["act_p2"] as Unit).moved, "⑪ end_action 我方全体：p2 保持置灰")
	_check(not (cast["act_p2"] as Unit).canto, "⑪ end_action 收掉 canto 突击移动态")
	_check(not (cast["act_p2"] as Unit).re_action_pending, "⑪ end_action 收掉再行动减伤窗口")
	_check((cast["act_e1"] as Unit).moved and (cast["act_e2"] as Unit).moved,
		"⑪ end_action 不越阵营（敌方维持预置置灰）")

	# 轮2：reactivate refs=[p1] 点名——只恢复 p1（moved_cells 清零开新移动段），p2 仍置灰
	m.event_runner.setup_events([
		{"id": "evt_react1", "trigger": {"type": "turn_start", "team": "player"},
			"actions": [{"type": "reactivate", "refs": ["act_p1"]}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_turn("player", "start")
	await m.event_runner.drain()
	_check(not (cast["act_p1"] as Unit).moved, "⑪ reactivate 点名：p1 恢复可行动")
	_check((cast["act_p1"] as Unit).moved_cells == 0, "⑪ reactivate 点名：移动段计数清零")
	_check((cast["act_p2"] as Unit).moved, "⑪ reactivate 点名：p2 不在名单仍置灰")

	# 轮3：reactivate team=enemy 全体——e1/e2 双双恢复；AND 口径直调：team=player × refs=[e1] 无命中零副作用
	m.event_runner.setup_events([
		{"id": "evt_react2", "trigger": {"type": "turn_start", "team": "player"},
			"actions": [{"type": "reactivate", "team": "enemy"}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_turn("player", "start")
	await m.event_runner.drain()
	_check(not (cast["act_e1"] as Unit).moved and not (cast["act_e2"] as Unit).moved,
		"⑪ reactivate 敌方全体：e1/e2 恢复可行动")
	m.event_runner._act_end_action({"type": "end_action", "team": "player", "refs": ["act_e1"]})
	_check(not (cast["act_e1"] as Unit).moved, "⑪ AND 口径：team×refs 无命中 → 零副作用")
	m.event_runner._act_reactivate({"type": "reactivate", "team": "player"})
	_check(not (cast["act_p1"] as Unit).moved and not (cast["act_p2"] as Unit).moved,
		"⑪ 直调 reactivate 我方全体：p1/p2 恢复")
	_check(not m.busy, "⑪ 全链 drain 后 busy 还原 false")
	_check(not m.busy, "⑩ drain 后 busy 还原 false")


# ============================================================================
# 场景⑫ 更改 AI（2026-11-29）：set_ai 动作——选择器（AND）+ ai 子段改写 + 回合落账
# ============================================================================

func _test_set_ai_action() -> void:
	# 静态校验：动作注册 + 错误集（无过滤 / ref 未知 / team 非法 / ai 非对象 / 类型未知 /
	# turns 负数 / point 非法 / area 非法）+ 合法零错误
	_check(EventRunner.ACTION_TYPES.has("set_ai"), "⑫ set_ai 已注册动作类型")
	var verrs: Array[String] = EventRunner.validate_events([
		{"id": "s1", "trigger": {"type": "level_start"}, "actions": [{"type": "set_ai"}]},
		{"id": "s2", "trigger": {"type": "level_start"},
			"actions": [{"type": "set_ai", "ref": "ghost", "ai": {"type": "alert"}}]},
		{"id": "s3", "trigger": {"type": "level_start"},
			"actions": [{"type": "set_ai", "team": "nope", "ai": {"type": "alert"}}]},
		{"id": "s4", "trigger": {"type": "level_start"},
			"actions": [{"type": "set_ai", "team": "enemy", "ai": "nope"}]},
		{"id": "s5", "trigger": {"type": "level_start"},
			"actions": [{"type": "set_ai", "team": "enemy", "ai": {"type": "nope"}}]},
		{"id": "s6", "trigger": {"type": "level_start"},
			"actions": [{"type": "set_ai", "team": "enemy", "ai": {"type": "hold", "turns": -1}}]},
		{"id": "s7", "trigger": {"type": "level_start"},
			"actions": [{"type": "set_ai", "team": "enemy", "ai": {"type": "hold", "point": "x"}}]},
		{"id": "s8", "trigger": {"type": "level_start"},
			"actions": [{"type": "set_ai", "team": "enemy", "ai": {"type": "guard", "area": [1, 2]}}]},
	], ["u1"])
	_check(verrs.size() == 8, "⑫ set_ai 校验命中 8 处（实际 %d）" % verrs.size())
	var vjoined := "; ".join(verrs)
	_check(vjoined.contains("需要 ref/refs 或 team 至少一项过滤"), "⑫ 校验含无过滤报错")
	_check(vjoined.contains("ref 'ghost' 未在关卡单位中定义"), "⑫ 校验含 ref 未知")
	_check(vjoined.contains("team 未知"), "⑫ 校验含 team 非法")
	_check(vjoined.contains("ai 必须是对象"), "⑫ 校验含 ai 非对象")
	_check(vjoined.contains("AI 类型未知"), "⑫ 校验含 AI 类型未知")
	_check(vjoined.contains("turns 不能为负"), "⑫ 校验含 turns 负数")
	_check(vjoined.contains("ai.point 需要 [x,y]"), "⑫ 校验含 point 非法")
	_check(vjoined.contains("ai.area 需要"), "⑫ 校验含 area 非法")
	_check(EventRunner.validate_events([
		{"id": "ok1", "trigger": {"type": "level_start"},
			"actions": [{"type": "set_ai", "team": "enemy", "ai": {"type": "alert"}}]},
		{"id": "ok2", "trigger": {"type": "level_start"},
			"actions": [{"type": "set_ai", "refs": ["u1"],
				"ai": {"type": "hold", "point": [3, 4], "turns": 2}}]},
		{"id": "ok3", "trigger": {"type": "level_start"},
			"actions": [{"type": "set_ai", "team": "enemy",
				"ai": {"type": "guard", "area": [[0, 0], [6, 4]]}}]},
	], ["u1"]).is_empty(), "⑫ set_ai 合法配置零错误")

	if m == null or not is_instance_valid(m):
		_check(false, "⑫ 复用主场景存在")
		return
	# 现召 2 敌方演员（不依赖前序场景存活状态）
	var cast := {}
	for spec: Array in [["ai_e1", "enemy"], ["ai_e2", "enemy"]]:
		var c: Vector2i = _find_free_cell()
		_check(c.x >= 0, "⑫ 出生空格存在 %s" % spec[0])
		if c.x < 0:
			return
		var u: Unit = m._spawn_unit({"class": "sword_warden", "team": spec[1],
			"x": c.x, "y": c.y, "ref": spec[0]}, false)
		_check(u != null, "⑫ %s 出生" % spec[0])
		if u == null:
			return
		cast[spec[0]] = u
	var cur_turn: int = m.game_manager.turn_no

	# 轮1：team=enemy 全体 → alert（设伏），turns 缺省 = 永久（start_turn 清零）
	m.event_runner.setup_events([
		{"id": "evt_ai1", "trigger": {"type": "turn_start", "team": "player"},
			"actions": [{"type": "set_ai", "team": "enemy", "ai": {"type": "alert"}}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_turn("player", "start")
	await m.event_runner.drain()
	_check((cast["ai_e1"] as Unit).ai_type == "alert" and (cast["ai_e2"] as Unit).ai_type == "alert",
		"⑫ set_ai 敌方全体 → alert")
	_check((cast["ai_e1"] as Unit).ai_turns == 0 and (cast["ai_e1"] as Unit).ai_start_turn == 0,
		"⑫ turns 缺省 = 永久（start_turn 清零）")

	# 轮2：refs 点名 + hold + point + turns——只改 e1，e2 保持 alert
	m.event_runner.setup_events([
		{"id": "evt_ai2", "trigger": {"type": "turn_start", "team": "player"},
			"actions": [{"type": "set_ai", "refs": ["ai_e1"],
				"ai": {"type": "hold", "point": [3, 4], "turns": 3}}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_turn("player", "start")
	await m.event_runner.drain()
	_check((cast["ai_e1"] as Unit).ai_type == "hold", "⑫ 点名：e1 → hold")
	_check((cast["ai_e1"] as Unit).ai_point == Vector2i(3, 4), "⑫ point 写入锚点格")
	_check((cast["ai_e1"] as Unit).ai_turns == 3 and (cast["ai_e1"] as Unit).ai_start_turn == cur_turn,
		"⑫ turns=3：start_turn 按当前回合落账")
	_check((cast["ai_e2"] as Unit).ai_type == "alert", "⑫ 名单外 e2 保持 alert")

	# 轮3：guard + area（turns=0 清掉旧倒计时）+ 序列化出口含 AI 段
	m.event_runner.setup_events([
		{"id": "evt_ai3", "trigger": {"type": "turn_start", "team": "player"},
			"actions": [{"type": "set_ai", "refs": ["ai_e1"],
				"ai": {"type": "guard", "area": [[0, 0], [6, 4]]}}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_turn("player", "start")
	await m.event_runner.drain()
	_check((cast["ai_e1"] as Unit).ai_type == "guard", "⑫ e1 → guard")
	_check((cast["ai_e1"] as Unit).ai_area_a == Vector2i(0, 0)
		and (cast["ai_e1"] as Unit).ai_area_b == Vector2i(6, 4), "⑫ area 两角点写入")
	_check((cast["ai_e1"] as Unit).ai_turns == 0 and (cast["ai_e1"] as Unit).ai_start_turn == 0,
		"⑫ turns=0：旧倒计时清除（永久口径）")
	var snap: Dictionary = SaveSystem.serialize_battle_state(m)
	for udata: Variant in snap.get("units", []):
		if typeof(udata) == TYPE_DICTIONARY and str((udata as Dictionary).get("ref", "")) == "ai_e1":
			var aiseg: Variant = (udata as Dictionary).get("ai", {})
			_check(typeof(aiseg) == TYPE_DICTIONARY and str((aiseg as Dictionary).get("type", "")) == "guard",
				"⑫ AI 段进序列化出口（存档/悔棋随快照回滚）")
			break

	# 轮4：AND 口径无命中 → 零副作用
	var before_type := (cast["ai_e1"] as Unit).ai_type
	m.event_runner._act_set_ai({"type": "set_ai", "team": "player", "refs": ["ai_e1"],
		"ai": {"type": "default"}})
	_check((cast["ai_e1"] as Unit).ai_type == before_type, "⑫ AND 口径：team×refs 无命中 → 零副作用")
	_check(not m.busy, "⑫ 全链 drain 后 busy 还原 false")


# ============================================================================
# 场景⑬ 伤害触发（2026-11-29）：unit_damaged（实际掉血，count=累计受击次数）
#          + unit_hp_below（percent 跌破边沿——掉血前 ≥ 阈值且掉血后 < 阈值；
#          持续低于期间重复受击不重复触发，回到阈值上再跌破可再触发）
# ============================================================================

func _test_damage_triggers() -> void:
	# ---- 静态层：触发器注册 + match_trigger ----
	_check(EventRunner.TRIGGER_TYPES.has("unit_damaged") and EventRunner.TRIGGER_TYPES.has("unit_hp_below"),
		"⑬ 两个伤害触发器已注册")
	var ev_dm := {"trigger": {"type": "unit_damaged", "refs": ["a", "b"]}}
	_check(EventRunner.match_trigger(ev_dm, "unit_damaged", {"ref": "b", "team": "enemy"}),
		"⑬ damaged refs 任一命中")
	_check(not EventRunner.match_trigger(ev_dm, "unit_damaged", {"ref": "c", "team": "enemy"}),
		"⑬ damaged refs 全不命中拒绝")
	var ev_dm_team := {"trigger": {"type": "unit_damaged", "team": "player"}}
	_check(EventRunner.match_trigger(ev_dm_team, "unit_damaged", {"ref": "x", "team": "player"}),
		"⑬ damaged team 过滤命中")
	_check(not EventRunner.match_trigger(ev_dm_team, "unit_damaged", {"ref": "x", "team": "enemy"}),
		"⑬ damaged team 不符拒绝")
	# unit_hp_below 边沿：fake max_hp=100
	var fake2: Unit = Unit.new()
	fake2.max_hp = 100
	fake2.hp = 100
	fake2.ref_id = "boss"
	fake2.team = "enemy"
	var ev_hp := {"trigger": {"type": "unit_hp_below", "refs": ["boss"], "percent": 50}}
	fake2.hp = 40
	_check(EventRunner.match_trigger(ev_hp, "unit_hp_below", {"unit": fake2, "ref": "boss",
		"team": "enemy", "prev_hp": 60}), "⑬ hp_below 跌破边沿命中（60→40）")
	fake2.hp = 30
	_check(not EventRunner.match_trigger(ev_hp, "unit_hp_below", {"unit": fake2, "ref": "boss",
		"team": "enemy", "prev_hp": 40}), "⑬ hp_below 已低于期间再受击不触发（40→30）")
	fake2.hp = 55
	_check(not EventRunner.match_trigger(ev_hp, "unit_hp_below", {"unit": fake2, "ref": "boss",
		"team": "enemy", "prev_hp": 60}), "⑬ hp_below 未跌破不触发（60→55）")
	fake2.hp = 49
	_check(EventRunner.match_trigger(ev_hp, "unit_hp_below", {"unit": fake2, "ref": "boss",
		"team": "enemy", "prev_hp": 50}), "⑬ hp_below 恰好阈值口径：掉血前 =50 算 ≥（50→49 命中）")
	fake2.hp = 40
	_check(not EventRunner.match_trigger({"trigger": {"type": "unit_hp_below", "refs": ["other"],
			"percent": 50}}, "unit_hp_below", {"unit": fake2, "ref": "boss", "team": "enemy",
		"prev_hp": 60}), "⑬ hp_below refs 不符拒绝")
	_check(not EventRunner.match_trigger({"trigger": {"type": "unit_hp_below", "refs": ["boss"],
			"team": "player", "percent": 50}}, "unit_hp_below", {"unit": fake2, "ref": "boss",
		"team": "enemy", "prev_hp": 60}), "⑬ hp_below team 不符拒绝")
	_check(not EventRunner.match_trigger({"trigger": {"type": "unit_hp_below", "refs": ["boss"]}},
		"unit_hp_below", {"unit": fake2, "ref": "boss", "team": "enemy", "prev_hp": 60}),
		"⑬ hp_below 缺 percent 拒绝")
	fake2.queue_free()

	# ---- 静态层：校验 ----
	var dverrs: Array[String] = EventRunner.validate_events([
		{"id": "h1", "trigger": {"type": "unit_hp_below", "refs": ["u1"]},
			"actions": [{"type": "face", "ref": "u1", "dir": "up"}]},
		{"id": "h2", "trigger": {"type": "unit_hp_below", "refs": ["u1"], "percent": 0},
			"actions": [{"type": "face", "ref": "u1", "dir": "up"}]},
		{"id": "h3", "trigger": {"type": "unit_hp_below", "refs": ["u1"], "percent": 101},
			"actions": [{"type": "face", "ref": "u1", "dir": "up"}]},
		{"id": "h4", "trigger": {"type": "unit_hp_below", "refs": ["u1"], "percent": 50, "count": 2},
			"actions": [{"type": "face", "ref": "u1", "dir": "up"}]},
		{"id": "h5", "trigger": {"type": "unit_damaged", "refs": ["ghost"]},
			"actions": [{"type": "face", "ref": "u1", "dir": "up"}]},
		{"id": "h6", "trigger": {"type": "unit_damaged", "team": "both"},
			"actions": [{"type": "face", "ref": "u1", "dir": "up"}]},
		{"id": "h7", "trigger": {"type": "unit_damaged", "refs": ["u1"], "count": -1},
			"actions": [{"type": "face", "ref": "u1", "dir": "up"}]},
	], ["u1"])
	_check(dverrs.size() == 7, "⑬ 校验命中 7 处（实际 %d）" % dverrs.size())
	var djoined := "; ".join(dverrs)
	_check(djoined.contains("需要 percent"), "⑬ 校验含缺 percent")
	_check(djoined.contains("不支持 count"), "⑬ 校验含 hp_below 不支持 count")
	_check(djoined.contains("ref 'ghost' 未在关卡单位中定义"), "⑬ 校验含 damaged ref 未知")
	_check(djoined.contains("team 未知"), "⑬ 校验含 team 非法")
	_check(djoined.contains("count 不能为负"), "⑬ 校验含 count 负数")
	_check(EventRunner.validate_events([
		{"id": "ok1", "trigger": {"type": "unit_hp_below", "refs": ["u1"], "percent": 30},
			"actions": [{"type": "face", "ref": "u1", "dir": "up"}]},
		{"id": "ok2", "trigger": {"type": "unit_damaged", "refs": ["u1"], "count": 3},
			"actions": [{"type": "face", "ref": "u1", "dir": "up"}]},
	], ["u1"]).is_empty(), "⑬ 合法配置零错误")

	# ---- 运行时：take_damage 唯一出口驱动入队 → drain 播出 ----
	if m == null or not is_instance_valid(m):
		_check(false, "⑬ 复用主场景存在")
		return
	var c: Vector2i = _find_free_cell()
	_check(c.x >= 0, "⑬ 出生空格存在")
	if c.x < 0:
		return
	var u: Unit = m._spawn_unit({"class": "sword_warden", "team": "enemy",
		"x": c.x, "y": c.y, "ref": "dmg_a"}, false)
	_check(u != null, "⑬ dmg_a 出生")
	if u == null:
		return
	var hmax: int = u.max_hp
	var q1 := maxi(1, hmax / 4)      # 75%
	var q2 := maxi(1, hmax / 2)      # 50%
	var kids0: int = _count_fx_at(Vector2i(0, 0))
	m.event_runner.setup_events([
		{"id": "evt_hit", "trigger": {"type": "unit_damaged", "refs": ["dmg_a"]},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
		{"id": "evt_below", "trigger": {"type": "unit_hp_below", "refs": ["dmg_a"], "percent": 50},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
		{"id": "evt_hit3", "once": false,
			"trigger": {"type": "unit_damaged", "refs": ["dmg_a"], "count": 3},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
		{"id": "evt_below2", "once": false,
			"trigger": {"type": "unit_hp_below", "team": "enemy", "percent": 50},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.restore_progress({})
	var fires := {"evt_hit3": 0, "evt_below2": 0}
	m.event_runner.event_finished.connect(func(id: String) -> void:
		if fires.has(id):
			fires[id] = int(fires[id]) + 1)

	# 第 1 击（75%）：damaged 触发；跌破未发生；3 次阈值累计 1/3
	u.take_damage(q1)
	_check(m.event_runner.fired_list().has("evt_hit"), "⑬ 第 1 击：damaged 触发")
	_check(not m.event_runner.fired_list().has("evt_below"), "⑬ 第 1 击：未跌破不触发")
	_check(int(fires["evt_hit3"]) == 0, "⑬ 第 1 击：3 次阈值累计中（1/3）")
	await m.event_runner.drain()

	# 第 2 击（75%→25%）：跌破边沿双双触发（below once / below2 once=false）
	u.take_damage(q2 + 1)
	_check(m.event_runner.fired_list().has("evt_below"), "⑬ 第 2 击：跌破 50% 触发（once）")
	await m.event_runner.drain()
	_check(int(fires["evt_below2"]) == 1, "⑬ below2 第一次播出（实际 %d 次）" % int(fires["evt_below2"]))

	# 第 3 击（25% 已低于期间再受击）：边沿不重复触发；3 次阈值达标播一次
	u.take_damage(1)
	_check(not m.event_runner.is_idle() or int(fires["evt_hit3"]) == 1,
		"⑬ 第 3 击：已低于期间 below2 不重复（hit3 达标 3/3）")
	await m.event_runner.drain()
	_check(int(fires["evt_hit3"]) == 1, "⑬ hit3 第一次播出（实际 %d 次）" % int(fires["evt_hit3"]))

	# 护盾全额吸收：不掉血 = 不触发（队列保持空闲，below2 播出计数不变）
	u.heal(hmax)
	u.shield = hmax
	var fires_before := int(fires["evt_below2"])
	u.take_damage(q1)
	_check(m.event_runner.is_idle() and int(fires["evt_below2"]) == fires_before,
		"⑬ 护盾全额吸收不触发 damaged")
	u.shield = 0

	# 回到满血再跌破（100%→25%）：once=false 的 below2 再触发（re-cross 口径）
	u.heal(hmax)
	u.take_damage(q2 + q1)  # 75%→25% 跌破
	await m.event_runner.drain()
	_check(int(fires["evt_below2"]) == 2, "⑬ 回阈上再跌破：below2 第二次播出（实际 %d 次）" % int(fires["evt_below2"]))
	# once=false 的 hit3：第 4-6 击凑齐第二轮（drain 中被打断的事件由同帧在途循环带出）
	u.heal(hmax)
	u.take_damage(1)
	u.take_damage(1)
	u.take_damage(1)
	await m.event_runner.drain()
	_check(int(fires["evt_hit3"]) == 2, "⑬ hit3 第二轮达标再触发（实际 %d 次）" % int(fires["evt_hit3"]))
	_check(_count_fx_at(Vector2i(0, 0)) >= kids0 + 5, "⑬ 多次播出的 fx 已生成")
	_check(not m.busy, "⑬ 全链 drain 后 busy 还原 false")
