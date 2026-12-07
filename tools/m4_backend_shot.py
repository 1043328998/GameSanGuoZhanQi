# -*- coding: utf-8 -*-
"""M4 Web 兼容性实测：同一场景分别用 Forward+ / Compatibility 后端截图。
沿用项目正式 debug 接口（硬约定 6：驱动走 /action 不靠按键）。
用法: python tools/m4_backend_shot.py <out.png> [forward|compat]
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


def main(out_path, mode):
    args = [str(GODOT), "--path", str(ROOT), "--position", "-2400,-2400"]
    if mode == "compat":
        args.append("--rendering-method")
        args.append("gl_compatibility")
    proc = subprocess.Popen(args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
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
            print("[M4] FAIL debug 接口未就绪 mode=", mode)
            return 1
        for _ in range(40):
            time.sleep(0.25)
            if "main" in req("GET", "/state", timeout=2.0).get("scene", ""):
                break
        req("POST", "/action", {"action": "change_scene", "path": "res://scenes/main.tscn"}, timeout=5.0)
        loaded = None
        for _ in range(60):
            time.sleep(0.25)
            st = req("GET", "/state", timeout=2.0)
            if "main.tscn" in st.get("scene", ""):
                loaded = st
                break
        time.sleep(1.2)
        q = urllib.parse.quote(str(out_path))
        shot = req("GET", f"/shot?path={q}", timeout=15.0)
        if not shot.get("ok"):
            print("[M4] FAIL 截图 mode=", mode, shot)
            return 1
        print(f"[M4] OK mode={mode} nodes={loaded.get('nodes') if loaded else '?'} -> {out_path}")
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
    out = sys.argv[1] if len(sys.argv) > 1 else str(ROOT / "_poc_out" / "m4.png")
    mode = sys.argv[2] if len(sys.argv) > 2 else "forward"
    sys.exit(main(out, mode))
