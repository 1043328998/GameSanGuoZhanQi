class_name BattleVFX
extends Node2D
## 战斗演出层（架构重构 Step 2.3 从 main.gd 原样迁出，行为零变化）：
## 受击白闪 + 伤害/未命中/无效目标/治疗飘字。单向调用（发出去不管），不持有战斗状态。
## 节点本体在原点，飘字用世界坐标定位，与迁出前作为 main 直接子节点时几何完全一致。
## 台账 #3 的纪律：所有时序动画走 Tween/Timer，不在演出函数里阻塞战斗协程。

var board: GridBoard


## 受击反馈：单位本体白色快闪（约 0.15s 往返）
## 注意闪的是 Unit 节点的 modulate，置灰 tint 在子节点 _body 上，两者互不冲突
func flash_hit(u: Unit) -> void:
	if not is_instance_valid(u):
		return
	var tw := create_tween()
	tw.tween_property(u, "modulate", Color(4.0, 4.0, 4.0), 0.06)
	tw.tween_property(u, "modulate", Color.WHITE, 0.12)


## 伤害飘字：向上飘出并淡出；is_counter=反击（橙色带前缀），offset_right=头顶略偏右
## is_crit=暴击：橙色大号"暴击 -X！"（字号比正常大 4），优先级高于反击措辞
## 正手偏左 / 反击偏右，避免相邻单位的两串数字叠在一起
func spawn_damage_text(world_pos: Vector2, dmg: int, is_counter := false, offset_right := false, is_crit := false) -> void:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE  # 飘字不拦截点击
	if is_crit:
		l.text = "暴击 -%d！" % dmg
		l.add_theme_font_size_override("font_size", 26)
		l.modulate = Color(1.0, 0.62, 0.15)
	elif is_counter:
		l.text = "反击 -%d" % dmg
		l.add_theme_font_size_override("font_size", 22)
		l.modulate = Color(1.0, 0.75, 0.2)
	else:
		l.text = "-%d" % dmg
		l.add_theme_font_size_override("font_size", 22)
		l.modulate = Color(1.0, 0.3, 0.2)
	var x_off := 18.0 if offset_right else -26.0
	l.position = world_pos + Vector2(x_off, -cell_size_half())
	add_child(l)
	var tw := create_tween()
	tw.tween_property(l, "position", l.position + Vector2(0, -44), 0.8)
	tw.parallel().tween_property(l, "modulate:a", 0.0, 0.8)
	tw.tween_callback(l.queue_free)


## 未命中飘字：灰色"未命中！"，样式与伤害飘字一致（偏左、上飘淡出）
func spawn_miss_text(world_pos: Vector2) -> void:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.text = "未命中！"
	l.add_theme_font_size_override("font_size", 20)
	l.modulate = Color(0.6, 0.6, 0.6)
	l.position = world_pos + Vector2(-30, -cell_size_half())
	add_child(l)
	var tw := create_tween()
	tw.tween_property(l, "position", l.position + Vector2(0, -40), 0.8)
	tw.parallel().tween_property(l, "modulate:a", 0.0, 0.8)
	tw.tween_callback(l.queue_free)


## 无效目标反馈：点击格子处弹灰色小飘字"无效目标"，1.2s 上飘淡出，不切换状态
## 触发：attack / skill_dmg / skill_heal 三种模式下，点在射程内非合法目标或射程外的格子
func spawn_invalid_text(world_pos: Vector2) -> void:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE  # 飘字不拦截点击
	l.text = "无效目标"
	l.add_theme_font_size_override("font_size", 14)
	l.modulate = Color(0.6, 0.6, 0.6)
	l.position = world_pos + Vector2(-20, -cell_size_half())
	add_child(l)
	var tw := create_tween()
	tw.tween_property(l, "position", l.position + Vector2(0, -30), 1.2)
	tw.parallel().tween_property(l, "modulate:a", 0.0, 1.2)
	tw.tween_callback(l.queue_free)


## 治疗飘字：绿色 +X，样式与伤害飘字一致（偏左、上飘淡出）
func spawn_heal_text(world_pos: Vector2, amount: int) -> void:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.text = "+%d" % amount
	l.add_theme_font_size_override("font_size", 22)
	l.modulate = Color(0.35, 0.95, 0.45)
	l.position = world_pos + Vector2(-26.0, -cell_size_half())
	add_child(l)
	var tw := create_tween()
	tw.tween_property(l, "position", l.position + Vector2(0, -44), 0.8)
	tw.parallel().tween_property(l, "modulate:a", 0.0, 0.8)
	tw.tween_callback(l.queue_free)


func cell_size_half() -> float:
	return board.cell_size / 2.0 if board != null else 32.0


## buff 施加飘字：增益绿色 / 减益紫色的"buff 名"飘字（偏右略低，与伤害飘字错开不叠字）
func spawn_buff_text(world_pos: Vector2, buff_name: String, is_debuff := false) -> void:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.text = buff_name
	l.add_theme_font_size_override("font_size", 18)
	l.modulate = Color(0.72, 0.45, 0.95) if is_debuff else Color(0.45, 0.9, 0.55)
	l.position = world_pos + Vector2(20, -cell_size_half() + 10)
	add_child(l)
	var tw := create_tween()
	tw.tween_property(l, "position", l.position + Vector2(0, -36), 0.9)
	tw.parallel().tween_property(l, "modulate:a", 0.0, 0.9)
	tw.tween_callback(l.queue_free)


## buff 施加染色：单位本体紫闪（减益）/ 绿闪（增益），与受击白闪互不冲突（走同一 modulate，时序错开即可）
func flash_status(u: Unit, is_debuff := false) -> void:
	if not is_instance_valid(u):
		return
	var tint := Color(1.7, 0.65, 2.2) if is_debuff else Color(0.65, 1.9, 0.85)
	var tw := create_tween()
	tw.tween_property(u, "modulate", tint, 0.08)
	tw.tween_property(u, "modulate", Color.WHITE, 0.16)


## 护卫代伤飘字：蓝白「护卫 -X」（暴击时大号「护卫 暴击 -X！」）——区别于普通红字/反击橙字，
## 明确"这一击是替队友吃的"；位置偏左，与反击飘字错开不叠字
func spawn_guard_damage_text(world_pos: Vector2, dmg: int, is_crit := false) -> void:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if is_crit:
		l.text = "护卫 暴击 -%d！" % dmg
		l.add_theme_font_size_override("font_size", 26)
	else:
		l.text = "护卫 -%d" % dmg
		l.add_theme_font_size_override("font_size", 22)
	l.modulate = Color(0.55, 0.75, 1.0)
	l.position = world_pos + Vector2(-26.0, -cell_size_half())
	add_child(l)
	var tw := create_tween()
	tw.tween_property(l, "position", l.position + Vector2(0, -44), 0.8)
	tw.parallel().tween_property(l, "modulate:a", 0.0, 0.8)
	tw.tween_callback(l.queue_free)


## 护卫挡刀受击闪：盾蓝色快闪（区别于普通受击白闪）——承受伤害瞬间的"盾接下"反馈
func flash_guard_block(u: Unit) -> void:
	if not is_instance_valid(u):
		return
	var tw := create_tween()
	tw.tween_property(u, "modulate", Color(1.0, 1.8, 3.0), 0.06)
	tw.tween_property(u, "modulate", Color.WHITE, 0.14)


## 护卫宣告描边闪：蓝白亮闪（区别于受击白闪/buff 绿闪），宣告"我来挡"的存在感
func flash_guard_rim(u: Unit) -> void:
	if not is_instance_valid(u):
		return
	var tw := create_tween()
	tw.tween_property(u, "modulate", Color(1.2, 1.6, 2.6), 0.08)
	tw.tween_property(u, "modulate", Color.WHITE, 0.28)


## 护卫突进/归位补间：纯表现位移（单向发出不管）——调用方用同长定时器等待，
## 到点后自行硬同步 position（补间被杀不挂死、不漂移，同 main 移动补间的处理哲学）
func guard_dash(u: Unit, to_pos: Vector2, duration: float) -> void:
	if not is_instance_valid(u):
		return
	var tw := create_tween()
	tw.tween_property(u, "position", to_pos, duration)


## 护卫冲刺残影：起终两点 1/3、2/3 路径处各放一个半透明色块残影，0.35s 淡出——
## 色块美学下的低成本速度感；静态贴图/动画单位同样生效（残影走色块语言，不破任何回退链）
func guard_afterimage(u: Unit, from_pos: Vector2, to_pos: Vector2) -> void:
	if not is_instance_valid(u) or board == null:
		return
	var s := float(board.cell_size * u.size - 12)
	var vo := Vector2((u.size - 1) * board.cell_size / 2.0, (u.size - 1) * board.cell_size / 2.0)
	var col := Unit.COLOR_PLAYER if u.team == "player" else Unit.COLOR_ENEMY
	for t: float in [0.33, 0.66]:
		var ghost := ColorRect.new()
		ghost.size = Vector2(s, s)
		ghost.position = from_pos.lerp(to_pos, t) - Vector2(s, s) / 2.0 + vo
		ghost.color = Color(col, 0.30)
		ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(ghost)
		var tw := create_tween()
		tw.tween_property(ghost, "modulate:a", 0.0, 0.35)
		tw.tween_callback(ghost.queue_free)


## 护卫落点警示圈：突进目的地外扩方框（四边细条拼成），蓝白 0.55s 淡出——
## 宣告→冲刺期间的"将在此挡刀"地面预告；单向发出不管，fire-and-forget
func spawn_guard_ring(world_pos: Vector2, unit_size: int) -> void:
	if board == null:
		return
	var side := float(board.cell_size * unit_size)
	var o := side / 2.0 + 3.0
	var w := side + 6.0
	var col := Color(0.60, 0.80, 1.0, 0.85)
	var segs := [
		[Vector2(-o, -o), Vector2(w, 2)],
		[Vector2(-o, o - 2), Vector2(w, 2)],
		[Vector2(-o, -o), Vector2(2, w)],
		[Vector2(o - 2, -o), Vector2(2, w)],
	]
	for seg: Array in segs:
		var r := ColorRect.new()
		r.size = seg[1]
		r.position = world_pos + seg[0]
		r.color = col
		r.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(r)
		var tw := create_tween()
		tw.tween_property(r, "modulate:a", 0.0, 0.55)
		tw.tween_callback(r.queue_free)


## 技能宣告横幅（批次③）：施法者头顶金色技能名大飘字——天地劫式"宣告"演出，与伤害飘字错开
func spawn_skill_banner(world_pos: Vector2, skill_name: String) -> void:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.text = "✦ " + skill_name + " ✦"
	l.add_theme_font_size_override("font_size", 28)
	l.add_theme_color_override("font_color", Color(1.0, 0.85, 0.35))
	l.position = world_pos + Vector2(-40, -cell_size_half() - 14)
	add_child(l)
	var tw := create_tween()
	tw.tween_property(l, "position", l.position + Vector2(0, -44), 1.1)
	tw.parallel().tween_property(l, "modulate:a", 0.0, 1.1)
	tw.tween_callback(l.queue_free)
