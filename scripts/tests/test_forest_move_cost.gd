extends SceneTree
## 森林 move_cost=2 加权寻路黄金测试（2026-12-05 森林移动力 +1 规则）：
## 固化为断言的口径——消耗计在"进入"格上；可达集/实际路径/AI 引导场三处同一权值。
##
## 运行：
##   tools_bin/Godot_v4.7.2-stable_win64.exe --headless --path . -s res://scripts/tests/test_forest_move_cost.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

var checks := 0
var failures := 0

# 5×3 地图：y=1 中排 (1,1)(2,1)(3,1) 三片森林，其余平地（起点 (0,1)，终点 (4,1)，无单位占位）
var serial := {
	"1,1": "forest",
	"2,1": "forest",
	"3,1": "forest",
}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var board := GridBoard.new()
	board.load_data_only(5, 3, serial)

	# enter_cost：森林 2、平地 1（标准口径：进入格子收消耗）
	_check(board.enter_cost(Vector2i(1, 1)) == 2, "enter_cost 森林 = 2")
	_check(board.enter_cost(Vector2i(0, 0)) == 1, "enter_cost 平地 = 1")

	# 直线穿林 vs 绕林平路（终点 (4,1) 为平地）：
	#   穿林直路 (0,1)→…→(4,1)：2+2+2+1 = 7；绕上排平路：(0,0)…(4,0)→(4,1) = 6
	# move 6：终点绕林可达；move 5：最短消耗 6 > 5 不可达
	var reach6: Dictionary = board.get_reachable(Vector2i(0, 1), 6, 1, {}, {})
	_check(reach6.has(Vector2i(4, 1)), "move6：绕林 (4,1) 可达（消耗6）")
	_check(reach6.has(Vector2i(2, 1)), "move6：穿林 (2,1) 可达（消耗4）")
	var reach5: Dictionary = board.get_reachable(Vector2i(0, 1), 5, 1, {}, {})
	_check(not reach5.has(Vector2i(4, 1)), "move5：(4,1) 不可达（最短消耗6 > 5）")
	_check(reach5.has(Vector2i(2, 1)), "move5：穿林 (2,1) 可达（消耗4）")

	# 超预算不入集：move 1 时邻格森林 (1,1) 消耗 2，不可达（防"记录但不扩展"残留）
	var reach1: Dictionary = board.get_reachable(Vector2i(0, 1), 1, 1, {}, {})
	_check(not reach1.has(Vector2i(1, 1)), "move1：森林邻格 (1,1) 不可达（消耗2 > 1）")
	_check(reach1.has(Vector2i(0, 0)), "move1：平地邻格 (0,0) 可达")

	# find_path 与可达集同权值：到 (4,1) 应选绕林平路（6 格、总消耗 6），不选穿林（7）
	var path: Array[Vector2i] = board.find_path(Vector2i(0, 1), Vector2i(4, 1), 1, {})
	var total := 0
	for c: Vector2i in path:
		total += board.enter_cost(c)
	_check(path.size() == 6, "find_path (0,1)->(4,1) 路径长 6 格（绕林）")
	_check(total == 6, "find_path 路径总消耗 = 6（绕林优于穿林 7）")
	_check(not path.has(Vector2i(1, 1)) and not path.has(Vector2i(2, 1)) and not path.has(Vector2i(3, 1)), "find_path 不穿森林")

	# AI 引导场同权值：(0,1) 到场源 (4,1) 的最短消耗 = 6（走平地），不是穿林 7
	var field: Dictionary = board.bfs_distance_field([Vector2i(4, 1)], 1)
	_check(int(field.get(Vector2i(0, 1), -1)) == 6, "bfs_distance_field (4,1)->(0,1) = 6（加权）")

	print("forest_move_cost: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("PASS: " + label)
	else:
		failures += 1
		print("FAIL: " + label)
