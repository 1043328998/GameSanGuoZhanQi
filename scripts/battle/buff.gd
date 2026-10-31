class_name BattleBuff
extends RefCounted
## 运行时 buff 实例（阶段 B）：id + 来源 + 剩余回合 + 定义引用。
## def 持有 buffs.json 条目的共享引用——同 id 新施加的实例永远读目录现值；
## 进行中的实例保持自己的剩余回合。叠加规则（replace/refresh/stack）在 unit.add_buff。
## 存档只序列化 id/remaining/source（save_system），读档后由 unit_factory 经 buff_defs 重建。

var id := ""
var source := ""     # 施加者单位名（溯源/调试用）
var remaining := 0   # 剩余回合数；到单位所属队伍回合边界统一 -1，归零移除（main 回合循环，与冷却同边界）
var def: Dictionary = {}


## 由目录定义创建实例（duration 缺省 1）
static func create(p_def: Dictionary, p_source: String) -> BattleBuff:
	var b := BattleBuff.new()
	b.id = str(p_def.get("id", ""))
	b.def = p_def
	b.source = p_source
	b.remaining = int(p_def.get("duration", 1))
	return b
