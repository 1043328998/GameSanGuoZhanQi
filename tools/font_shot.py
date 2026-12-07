# -*- coding: utf-8 -*-
"""字体实装验收：用项目正式 debug 接口启动到 start_screen 并截图。

用法：python tools/font_shot.py [输出路径]
默认输出：docs/screenshots/font_check.png
"""
import json
import subprocess
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GODOT = Path(r"D:/Godot_v4.7.2-stable_win64.exe")
BASE = "http://127.0.0.1:17373"


def req(method: str, path: str, body=None, timeout: float = 8.0):
    data = json.dumps(body).encode("utf-8") if body is not None else None
    r = urllib.request.Request(BASE + path, data=data, method=method,
                               headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(r, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def main() -> int:
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "docs/screenshots/font_check.png"
    if not out.is_absolute():
        out = ROOT / out

    # 若已有实例，直接复用；否则冷启动
    try:
        ping = req("GET", "/ping", timeout=1.0)
        proc = None
        print(f"[FONT] 复用实例 pid={ping.get('pid')}")
    except Exception:
        proc = subprocess.Popen(
            [str(GODOT), "--path", str(ROOT), "--position", "-2400,-2400"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        ping = None
        for _ in range(60):
            time.sleep(0.25)
            try:
                ping = req("GET", "/ping", timeout=2.0)
                break
            except Exception:
                pass
        if ping is None:
            print("[FAIL] debug 接口未就绪")
            return 1
        print(f"[FONT] 冷启动 pid={ping.get('pid')}")

    # 确保在主菜单（start_screen）
    st = req("GET", "/state", timeout=5.0)
    if "start_screen" not in st.get("scene", ""):
        act = req("POST", "/action",
                  {"action": "change_scene", "path": "res://scenes/start_screen.tscn"})
        print("[FONT] change_scene:", act)
        for _ in range(60):
            time.sleep(0.25)
            st = req("GET", "/state", timeout=2.0)
            if "start_screen" in st.get("scene", ""):
                break
    time.sleep(1.0)
    print("[FONT] scene:", req("GET", "/state", timeout=5.0).get("scene"))

    q = urllib.parse.quote(str(out))
    shot = req("GET", f"/shot?path={q}", timeout=15.0)
    print("[FONT] shot:", shot)
    if proc is not None:
        # 冷启动的实例留着供后续截图复用，不主动杀
        pass
    return 0 if out.exists() else 1


if __name__ == "__main__":
    sys.exit(main())
