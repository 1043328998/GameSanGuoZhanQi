extends SceneTree
## 真实场景死亡重影实证 v2：GM 通路生成白羽谋臣（绕过布阵面板），
## 走真实死亡路径后全树扫描：①谁在渲染白羽谋臣贴图 ②全图 Unit 清单（查同格堆叠）。
## 运行：Godot --path . -s res://tools/debug_death_real.gd（不可开 --headless）

var _tex_hits: Array[String] = []
var _unit_hits: Array[String] = []


func _scan(node: Node) -> void:
	if (node is Sprite2D or node is TextureRect) and node.visible:
		var t: Texture2D = node.texture
		if t != null and "white_strategist" in str(t.resource_path):
			var pos := "-"
			if node is Node2D:
				pos = str((node as Node2D).global_position)
			_tex_hits.append("%s (%s) path=%s gpos=%s" % [node.name, node.get_class(), node.get_path(), pos])
	if node is Unit and node.visible:
		_unit_hits.append("%s sprite=%s cell=%s hp=%d visible=%s" % [
			node.unit_name, node.sprite_id, node.anchor_cell(), node.hp, node._sprite.visible])
	for ch in node.get_children():
		_scan(ch)


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await create_timer(1.5).timeout
	# 找空格 GM 生成
	var free := Vector2i(-1, -1)
	for y in range(main.board.grid_height):
		for x in range(main.board.grid_width):
			var c := Vector2i(x, y)
			if main.board.can_pass(c, 1) and Rules.unit_at(c, main.units) == null:
				free = c
				break
		if free.x >= 0:
			break
	print("空格: ", free)
	var target: Unit = main.gm_spawn_unit({"character": "chr_white_strategist", "team": "player",
		"x": free.x, "y": free.y, "size": 1, "dir": "down"})
	if target == null:
		printerr("生成失败")
		quit(1)
		return
	print("目标 cell=", target.anchor_cell(), " sprite_id=", target.sprite_id)
	# 真实死亡路径：先 hit（战斗链口径）再 dead_cleanup
	target.take_damage(9999)
	target.play_action("hit", Vector2(64, 0))
	await create_timer(0.3).timeout
	main.resolver.dead_cleanup.emit([target])
	await create_timer(0.45).timeout
	_tex_hits.clear()
	_unit_hits.clear()
	_scan(root)
	print("=== 中帧(t=0.75)：渲染白羽谋臣贴图的节点 ", _tex_hits.size(), " 个 ===")
	for h in _tex_hits:
		print("  ", h)
	print("=== 中帧全图 Unit ", _unit_hits.size(), " 个 ===")
	for h in _unit_hits:
		print("  ", h)
	root.get_texture().get_image().save_png("res://tools/death_real_mid.png")
	await create_timer(0.6).timeout
	_tex_hits.clear()
	_unit_hits.clear()
	_scan(root)
	print("=== 结束后(t=1.35)：渲染节点 ", _tex_hits.size(), " 个 ===")
	for h in _tex_hits:
		print("  ", h)
	print("done")
	quit()
