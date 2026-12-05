## 临时探针（2026-12-05）：测量 15 个接入特效 BAKED 全帧烘焙的 CPU 耗时，定位卡顿来源。
## 用法: godot --headless --path D:\game-01 --script res://tools/probe_bake_cost.gd
extends SceneTree


func _initialize() -> void:
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/skill_vfx.json"))
	var node_script: Script = load("res://addons/pixelfx/nodes/pixel_fx_2d.gd")
	var total := 0.0
	for key: String in cfg:
		var e: Dictionary = cfg[key]
		if String(e.get("mode", "")) == "live":
			print("SKIP(live) ", key)
			continue
		var flips: Array = [false, true] if String(e.get("flip", "")) != "" else [false]
		for f: bool in flips:
			var opts: Dictionary = {}
			var extra: Variant = e.get("options", {})
			if extra is Dictionary:
				opts = (extra as Dictionary).duplicate()
			if bool(e.get("hide_actor", false)):
				opts["actor"] = SkillVfx.EMPTY_ACTOR
			if f:
				opts["flip"] = true
			var t0 := Time.get_ticks_msec()
			node_script.prebake(String(e.get("effect", "")), opts)
			var ms := Time.get_ticks_msec() - t0
			total += ms
			print("BAKE %s%s -> %d ms" % [key, " (flip)" if f else "", ms])
	print("TOTAL ", total, " ms")
	quit(0)
