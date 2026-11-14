extends SceneTree
## UITheme 接图冒烟：确认 chrome 贴图真实命中（而非静默回退 StyleBoxFlat）。
## 运行：godot --headless --path . --script res://tools/smoke_ui_theme.gd

func _initialize() -> void:
	var fail := 0
	for name in ["tooltip_panel", "sub_panel_frame", "bar_hp", "minimap_frame"]:
		var ok := UITheme.chrome_texture(name) != null
		print("chrome_texture(%s) = %s" % [name, "OK" if ok else "MISS"])
		fail += 0 if ok else 1
	var btn: Dictionary = UITheme.primary_button_styles()
	for state in ["normal", "hover", "pressed", "disabled"]:
		var ok := btn[state] is StyleBoxTexture
		print("primary_button[%s] texture = %s" % [state, "OK" if ok else "FALLBACK"])
		fail += 0 if ok else 1
	var sub: Dictionary = UITheme.secondary_button_styles()
	var ok2 := sub["normal"] is StyleBoxTexture
	print("secondary_button[normal] texture = %s" % ("OK" if ok2 else "FALLBACK"))
	fail += 0 if ok2 else 1
	var panel := UITheme.panel_style()
	var menu := UITheme.menu_panel_style()
	var bar := UITheme.bar_style("bar_mp")
	print("panel_style is texture = %s" % ("OK" if panel is StyleBoxTexture else "FALLBACK"))
	print("menu_panel_style is texture = %s" % ("OK" if menu is StyleBoxTexture else "FALLBACK"))
	print("bar_style(bar_mp) is texture = %s" % ("OK" if bar is StyleBoxTexture else "FALLBACK"))
	fail += 0 if (panel is StyleBoxTexture and menu is StyleBoxTexture and bar is StyleBoxTexture) else 1
	print("SMOKE %s" % ("PASS" if fail == 0 else "FAIL(%d)" % fail))
	quit(0 if fail == 0 else 1)
