# -*- coding: utf-8 -*-
"""M1 验收：用项目正式 debug 接口驱动游戏进 Battle0001 并截图。
遵循硬约定 6：一切驱动走 /action，不靠按键/截窗口。
"""
import json, subprocess, sys, time, urllib.request, urllib.parse
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GODOT = Path(r"C:/Users/10433/Desktop/Godot_v4.7.2-stable_win64.exe")
PORT = 17373
BASE = f"http://127.0.0.1:{PORT}"


def req(method, path, body=None, timeout=5.0):
    data = json.dumps(body).encode("utf-8") if body is not None else None
    r = urllib.request.Request(BASE + path, data=data, method=method,
                               headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(r, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def main(out_path):
    proc = subprocess.Popen(
        [str(GODOT), "--path", str(ROOT), "--position", "-2400,-2400"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    try:
        ping = None
        for _ in range(40):
            time.sleep(0.25)
            try:
                ping = req("GET", "/ping", timeout=2.0)
                break
            except Exception:
                pass
        if ping is None:
            print("[FAIL] debug 接口未就绪")
            return 1
        print(f"[M1] pid={ping['pid']} scene={ping['scene']}")
        # 等游戏主场景就绪
        for _ in range(40):
            time.sleep(0.25)
            st = req("GET", "/state", timeout=2.0)
            if "main" in st.get("scene", ""):
                break
        # 切到战场主场景（campaign 第一关即 Battle0001）
        act = req("POST", "/action", {"action": "change_scene", "path": "res://scenes/main.tscn"}, timeout=5.0)
        print("[M1] change_scene:", act)
        loaded = None
        for _ in range(60):
            time.sleep(0.25)
            st = req("GET", "/state", timeout=2.0)
            if "main.tscn" in st.get("scene", ""):
                loaded = st
                break
        print("[M1] state:", loaded or req("GET", "/state", timeout=2.0))
        time.sleep(1.0)  # 等渲染稳定
        # 截图当前画面
        q = urllib.parse.quote(str(out_path))
        shot = req("GET", f"/shot?path={q}", timeout=10.0)
        if not shot.get("ok"):
            print("[FAIL] 截图失败:", shot)
            return 1
        print(f"[M1] 截图已保存 {out_path}")
        return 0
    finally:
        try:
            req("POST", "/quit", timeout=2.0)
        except Exception:
            pass
        time.sleep(0.5)
        if proc.poll() is None:
            proc.terminate()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else str(ROOT / "_poc_out" / "m1_debug.png")))
