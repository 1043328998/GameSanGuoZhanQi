# -*- coding: utf-8 -*-
"""逻辑画面分家审计（只读扫描，产出报告，不改代码）"""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "scripts"

VIEW_BASE = {"Node2D", "Control", "CanvasLayer", "Area2D", "TextureRect",
             "Sprite2D", "Panel", "Button", "Label", "VBoxContainer", "HBoxContainer"}
PATTERNS = {
    "输入": [r"func _input\b", r"func _unhandled_input", r"func _unhandled_key_input",
             r"func _gui_input", r"Input\.is_action", r"InputEvent", r"Input\.parse"],
    "绘制/渲染": [r"func _draw\b", r"queue_redraw", r"\bdraw_(circle|line|rect|string|texture|mesh|polygon)",
                  r"Sprite2D", r"TextureRect", r"AnimatedSprite", r"AnimationPlayer",
                  r"create_tween|create_timer", r"\bmodulate\b", r"z_index", r"Particles", r"shader"],
    "场景/节点操作": [r"change_scene", r"PackedScene", r"\.instantiate\(", r"add_child", r"find_child"],
    "音频": [r"AudioServer", r"AudioStream", r"sfx_", r"play_sfx"],
    "相机/视口": [r"Camera2D", r"get_viewport\(\)", r"get_camera"],
}


def scan(path: Path):
    text = path.read_text(encoding="utf-8", errors="replace")
    base = ""
    m = re.search(r"^extends\s+(\w+)", text, re.M)
    if m:
        base = m.group(1)
    hits = {}
    for cat, pats in PATTERNS.items():
        n = 0
        for p in pats:
            n += len(re.findall(p, text))
        if n:
            hits[cat] = n
    return base, len(text.splitlines()), hits


print(f"{'文件':<46} {'基类':<12} {'行数':>6}  视图耦合")
for f in sorted(SCRIPT.rglob("*.gd")):
    if f.parent.name in ("tests", "ui"):
        continue
    base, lines, hits = scan(f)
    tag = " ".join(f"{k}:{v}" for k, v in hits.items()) or "-"
    view_base = "★" if base in VIEW_BASE else " "
    print(f"{view_base}{str(f.relative_to(SCRIPT)):<45} {base:<12} {lines:>6}  {tag}")
