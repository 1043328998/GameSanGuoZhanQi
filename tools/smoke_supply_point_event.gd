extends SceneTree
## 冒烟：事件 supply_point 动作运行时端到端（2026-11-29）。
## 真实启动 Battle0004（在役带辎重段，支援点 3 个）→ 验证 main.add_support_point 出口：
##  ① 追加落脚点：deploy_points / point_used 平行增长 + 棋盘角标层同步（3 → 4）
##  ② 幂等：重复格拒绝、数量不增
##  ③ 界外拒绝
##  ④ EventRunner._act_supply_point 动作分发同口（事件侧入口）
## 运行：godot --headless --path D:\game-01 -s res://tools/smoke_supply_point_event.gd

var checks := 0
var failures := 0
var m: Main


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
	Main.pending_level_path = "res://data/levels/Battle0004.json"
	# 纪律 #29：清空本关布阵记忆再进关（共享进度回写会致二次运行读回漂移）
	SaveSystem.new().write_formation_memory(Main.pending_level_path, [], {})
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	if m.supply == null:
		_check(false, "Battle0004 带辎重段（supply != null）")
		quit(1)
		return
	var s: SupplySystem = m.supply
	var base := s.deploy_points.size()
	_check(base == 3, "开局支援点 3 个（实际 %d）" % base)

	# ① 追加落脚点（Battle0004 城池 30×21，(0,18) 界内空格）
	_check(m.add_support_point(Vector2i(0, 18)), "① add_support_point (0,18) 接受")
	_check(s.deploy_points.size() == base + 1 and s.point_used.size() == base + 1,
		"① deploy_points/point_used 平行 +1")
	var marks: Array = m.board._support_node.entries
	_check(marks.size() == base + 1, "① 棋盘角标层同步（%d 条）" % marks.size())
	_check(s.can_deploy_at(Vector2i(0, 18)), "① 新点本回合可部署")

	# ② 幂等
	_check(not m.add_support_point(Vector2i(0, 18)), "② 重复格拒绝")
	_check(s.deploy_points.size() == base + 1, "② 幂等不叠加")

	# ③ 界外拒绝
	_check(not m.add_support_point(Vector2i(999, 0)), "③ 界外拒绝")

	# ④ 事件动作分发同口
	m.event_runner._act_supply_point({"type": "supply_point", "cell": [1, 18]})
	_check(s.deploy_points.size() == base + 2
		and s.deploy_points.has(Vector2i(1, 18)), "④ 事件动作分发追加 (1,18)")
	m.event_runner._act_supply_point({"type": "supply_point"})  # 缺 cell：告警跳过不中断
	_check(s.deploy_points.size() == base + 2, "④ 缺 cell 跳过不中断")

	print("")
	if failures == 0:
		print("事件 supply_point 冒烟：全绿，%d 项通过" % checks)
	else:
		print("事件 supply_point 冒烟：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
