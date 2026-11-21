class_name BattleBuff
extends RefCounted
## 运行时 buff 实例（阶段 B）：id + 来源 + 剩余回合 + 定义引用。
## def 持有 buffs.json 条目的共享引用——同 id 新施加的实例永远读目录现值；
## 进行中的实例保持自己的剩余回合。叠加规则（replace/refresh/stack）在 unit.add_buff。
## 存档只序列化 id/remaining/source（save_system），读档后由 unit_factory 经 buff_defs 重建。

var id := ""
var source := ""     # 施加者单位名（溯源/调试用）
var remaining := 0   # 剩余"行动拍"数；携带者每次行动结束 -1（main.action_end_upkeep 的 tick_buffs），归零移除
var power := 0       # 快照型效果值（DoT：施加瞬间施加者攻击 × dot.scale，之后不受属性变化影响）
var def: Dictionary = {}
var newborn := true      # 施加后尚未经历过携带者行动收尾：首个 tick 只登记不清零（见 self_applied）
var self_applied := false  # 施加者 == 携带者（自施 buff）：首个 tick_buffs 跳过衰减——
                           # 保证 1 回合自施增益至少存活到下一个敌方阶段（根治：列阵当行动收尾即消失）


## 由目录定义创建实例（duration 在 params，缺省 1）
static func create(p_def: Dictionary, p_source: String) -> BattleBuff:
	var b := BattleBuff.new()
	b.id = str(p_def.get("id", ""))
	b.def = p_def
	b.source = p_source
	b.remaining = int(p_def.get("params", {}).get("duration", 1))
	return b