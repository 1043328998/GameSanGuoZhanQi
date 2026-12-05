extends Node
## 调试接口（砖 6）：只监听 127.0.0.1 的极简 HTTP，提供 截图 / 读状态 / 执行动作 / 关闭游戏。
## - 仅调试构建启用（OS.is_debug_build()）：编辑器与 Debug 导出模板自动开，Release 导出模板自动剔除；
## - 端口 17373 起，被占用自动 +1（最多试 20 个），支持编辑器与游戏实例并存；
## - 重启游戏后先 GET /ping 核对 pid，确认连上的是新进程；
## - 纪律（AGENTS.md 硬约定 6）：禁止截屏、点窗口、发按键操作游戏，一切驱动走本接口。
##
## 端点：
##   GET  /ping              → {"ok":true,"pid":N,"scene":"res://..."}
##   GET  /state             → 当前场景 / 节点数 / FPS / GameManager 回合状态（战斗中才有）
##   GET  /shot?path=<绝对路径>  → 截屏保存 PNG（渲染不可用时报 ok:false）
##   POST /action            JSON {"action":"press_button"[,"text":子串|"index":N]}
##                           或 {"action":"change_scene","path":"res://..."}
##   POST /quit              → 响应后退出游戏

const BASE_PORT := 17373
const MAX_PORT_TRY := 20

var port := 0  # 实际监听端口（0 = 未启动）

var _server: TCPServer
var _clients: Array[Dictionary] = []  # [{"peer": StreamPeerTCP, "buf": PackedByteArray}]


func _ready() -> void:
	if not OS.is_debug_build():
		queue_free()  # 发行构建剔除：接口不启动
		return
	for p in range(BASE_PORT, BASE_PORT + MAX_PORT_TRY):
		var s := TCPServer.new()
		if s.listen(p, "127.0.0.1") == OK:
			_server = s
			port = p
			break
	if _server == null:
		push_warning("DebugServer: 无可用端口，调试接口未启动")
		return
	set_process(true)
	print("[DebugServer] 调试接口监听 127.0.0.1:", port, "（pid ", OS.get_process_id(), "）")


func _process(_delta: float) -> void:
	if _server == null:
		return
	while _server.is_connection_available():
		var peer := _server.take_connection()
		peer.set_no_delay(true)
		_clients.append({"peer": peer, "buf": PackedByteArray()})
	for i in range(_clients.size() - 1, -1, -1):
		var cl: Dictionary = _clients[i]
		var peer: StreamPeerTCP = cl["peer"]
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			_clients.remove_at(i)
			continue
		var avail := peer.get_available_bytes()
		if avail <= 0:
			continue
		cl["buf"] = cl["buf"] + peer.get_partial_data(avail)[1]
		if _request_complete(cl):
			_handle(cl)  # 一次性连接：处理完即关闭（异步动作在协程内收尾）


## 请求收齐判定：返回 true 时 cl["req"] 已备好
func _request_complete(cl: Dictionary) -> bool:
	var buf: PackedByteArray = cl["buf"]
	# 头部必为 ASCII（方法/路径均 ASCII，中文一律 URL 编码走 query/body），
	# 故字符串索引 == 字节偏移；PackedByteArray.find 只接受单字节，不能直接搜子串。
	var text := buf.get_string_from_utf8()
	var idx := text.find("\r\n\r\n")
	if idx < 0:
		return false
	var head := text.substr(0, idx)
	var lines := head.split("\r\n")
	var parts := lines[0].split(" ")
	if parts.size() < 2:
		return true  # 畸形请求：直接当已收齐，交由响应错误处理
	var headers := {}
	for line in lines.slice(1):
		var kv := line.split(":", true, 1)
		if kv.size() == 2:
			headers[kv[0].strip_edges().to_lower()] = kv[1].strip_edges()
	var clen := int(headers.get("content-length", "0"))
	if buf.size() < idx + 4 + clen:
		return false
	cl["req"] = {
		"method": parts[0].to_upper(),
		"target": parts[1],
		"body": buf.slice(idx + 4, idx + 4 + clen),
	}
	return true


func _handle(cl: Dictionary) -> void:
	var req: Dictionary = cl["req"]
	var target: String = req["target"]
	var path := target
	var query := {}
	if "?" in target:
		var pq := target.split("?", true, 1)
		path = pq[0]
		for kv in pq[1].split("&"):
			var kv2 := kv.split("=", true, 1)
			if kv2.size() == 2:
				query[kv2[0]] = kv2[1].uri_decode()
	match [req["method"], path]:
		["GET", "/ping"]:
			_respond(cl, {"ok": true, "pid": OS.get_process_id(),
				"scene": _current_scene_path()})
		["GET", "/state"]:
			_respond(cl, _state())
		["GET", "/shot"]:
			_respond(cl, _shot(query.get("path", "")))
		["POST", "/action"]:
			var body := {}
			if not req["body"].is_empty():
				var parsed: Variant = JSON.parse_string(req["body"].get_string_from_utf8())
				if parsed is Dictionary:
					body = parsed
			# 动作可能需等待帧推进（模拟输入），走协程，响应在协程内发送
			_handle_action_async(cl, body)
			return
		["POST", "/quit"]:
			_respond(cl, {"ok": true})
			get_tree().quit.call_deferred()
		_:
			_respond(cl, {"ok": false, "error": "unknown endpoint"}, 404)


func _handle_action_async(cl: Dictionary, body: Dictionary) -> void:
	var action: String = body.get("action", "")
	print("[DebugServer] action=", action, " body=", body)
	var result := {"ok": false, "error": "unknown action"}
	match action:
		"press_button":
			result = await _press_button(body)
		"change_scene":
			var p: String = body.get("path", "")
			if p.begins_with("res://"):
				get_tree().change_scene_to_file.call_deferred(p)
				result = {"ok": true, "scene": p}
	print("[DebugServer] result=", result)
	_respond(cl, result)


## 模拟输入真点按钮（与 shot_runner 同口径：先 motion 刷新悬停，补 button_mask）
func _press_button(params: Dictionary) -> Dictionary:
	var buttons: Array[Button] = []
	_collect_buttons(get_tree().root, buttons)
	if buttons.is_empty():
		return {"ok": false, "error": "no visible button"}
	var target: Button = null
	var text_want: String = params.get("text", "")
	if text_want != "":
		for b in buttons:
			if b.text.contains(text_want):
				target = b
				break
	else:
		target = buttons[int(params.get("index", 0)) % buttons.size()]
	if target == null:
		return {"ok": false, "error": "button not found",
			"buttons": buttons.map(func(b): return b.text)}
	var fired := {"v": false}  # 引用类型累加（GDScript lambda 按值捕获，见 AGENTS.md 硬约定 12）
	target.pressed.connect(func(): fired.v = true, CONNECT_ONE_SHOT)
	var btn_text := target.text  # 按前取死：点击可能触发场景跳转，控件随即释放，之后读它会拿空返回值
	var center := target.get_global_rect().get_center()
	var root := get_tree().root
	var motion := InputEventMouseMotion.new()
	motion.position = center
	motion.global_position = center
	root.push_input(motion)
	await get_tree().process_frame
	for pressed in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.position = center
		ev.pressed = pressed
		ev.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		root.push_input(ev)
		await get_tree().process_frame
	return {"ok": fired.v, "button": btn_text}


func _shot(path_param: String) -> Dictionary:
	var img: Image = get_tree().root.get_texture().get_image()
	if img == null or img.is_empty():
		return {"ok": false, "error": "no render output (headless?)"}
	var out := path_param
	if out == "":
		out = ProjectSettings.globalize_path("user://debug_shot.png")
	var save_err := img.save_png(out)
	if save_err != OK:
		return {"ok": false, "error": "save_png failed: %d" % save_err}
	return {"ok": true, "path": out}


func _state() -> Dictionary:
	var s := {
		"ok": true,
		"pid": OS.get_process_id(),
		"scene": _current_scene_path(),
		"nodes": _count_nodes(get_tree().root),
		"fps": Engine.get_frames_per_second(),
	}
	var gm := _find_game_manager(get_tree().root)
	if gm != null:
		s["battle"] = {
			"turn_no": gm.turn_no,
			"game_over": gm.game_over,
			"winner": gm.winner,
			"turn": ("enemy" if gm.current == GameManager.Turn.ENEMY else "player"),
		}
	return s


func _respond(cl: Dictionary, payload: Dictionary, code := 200) -> void:
	# 请求/响应落盘日志：管道捕获 stdout 会因缓冲丢失，文件日志可靠排障
	var log_path := "user://debug_server.log"
	var log_f: FileAccess = FileAccess.open(log_path, FileAccess.READ_WRITE) \
		if FileAccess.file_exists(log_path) else FileAccess.open(log_path, FileAccess.WRITE)
	if log_f != null:
		log_f.seek_end()
		log_f.store_line(JSON.stringify({"cl": str(cl.get("req", {})), "resp": payload}))
		log_f.close()
	var body := JSON.stringify(payload).to_utf8_buffer()
	var head := ("HTTP/1.1 %d %s\r\nContent-Type: application/json; charset=utf-8\r\n"
		+ "Content-Length: %d\r\nConnection: close\r\n\r\n") % [
		code, "OK" if code == 200 else "ERR", body.size()]
	var peer: StreamPeerTCP = cl["peer"]
	peer.put_data(head.to_utf8_buffer() + body)
	peer.disconnect_from_host()
	_clients.erase(cl)


func _current_scene_path() -> String:
	var cs := get_tree().current_scene
	return cs.scene_file_path if cs != null else ""


func _count_nodes(n: Node) -> int:
	var c := 1
	for ch in n.get_children():
		c += _count_nodes(ch)
	return c


func _find_game_manager(n: Node) -> GameManager:
	if n is GameManager:
		return n
	for ch in n.get_children():
		var r := _find_game_manager(ch)
		if r != null:
			return r
	return null


func _collect_buttons(n: Node, out: Array[Button]) -> void:
	if n is Button and (n as Button).is_visible_in_tree():
		out.append(n)
	for c in n.get_children():
		_collect_buttons(c, out)
