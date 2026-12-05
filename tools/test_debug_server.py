# -*- coding: utf-8 -*-
"""
调试接口端到端自检（砖 6 的检查条款：接口代替鼠标，真点真截图）

流程：屏外窗口启动游戏（start_screen）→ 轮询 /ping 核对 pid →
/state 读状态 → /action 真点「开始」按钮 → 核对场景跳转 → /shot 真截图 → /quit 关闭。
全部失败退出码非 0。由 run-game --debug-api 调用，也可直接运行。
"""
import json
import subprocess
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GODOT = ROOT / "tools_bin" / "Godot_v4.7.2-stable_win64.exe"
BASE = "http://127.0.0.1:17373"

failures: list[str] = []


def check(name: str, cond: bool, detail: str = "") -> None:
    mark = "ok " if cond else "FAIL"
    print(f"[{mark}] {name}" + (f" — {detail}" if detail else ""))
    if not cond:
        failures.append(name)


def req(method: str, path: str, payload: dict | None = None, timeout: float = 10.0) -> dict:
    data = json.dumps(payload).encode() if payload is not None else None
    r = urllib.request.Request(BASE + path, data=data, method=method)
    if data:
        r.add_header("Content-Type", "application/json")
    with urllib.request.urlopen(r, timeout=timeout) as resp:
        return json.loads(resp.read().decode())


def main() -> int:
    if not GODOT.exists():
        print("[FAIL] 找不到 Godot 可执行文件")
        return 1
    proc = subprocess.Popen(
        [str(GODOT), "--position", "-2400,-2400", "res://scenes/start_screen.tscn"],
        cwd=ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        # 1. 等待接口起来 + 核对 pid（重启后先确认连上的是新进程）
        ping = None
        for _ in range(60):
            try:
                ping = req("GET", "/ping", timeout=1.0)
                break
            except Exception:
                time.sleep(0.5)
        check("ping 通", ping is not None)
        if ping is None:
            return 1
        check("pid 核对", ping["pid"] == proc.pid, f'api_pid={ping["pid"]} proc_pid={proc.pid}')
        check("初始场景是开始界面", "start_screen" in ping.get("scene", ""), ping.get("scene", ""))

        # 2. 读状态
        state = req("GET", "/state")
        check("state 场景", "start_screen" in state.get("scene", ""))
        check("state 节点数", state.get("nodes", 0) > 0, f'nodes={state.get("nodes")}')

        # 3. 真点「开始」按钮 → 应跳选关界面
        act = req("POST", "/action", {"action": "press_button", "text": "开始"})
        check("press_button 返回 ok", act.get("ok") is True, json.dumps(act, ensure_ascii=False))
        time.sleep(1.5)
        state2 = req("GET", "/state")
        check("点击后跳转选关界面", "level_select" in state2.get("scene", ""), state2.get("scene", ""))

        # 4. 真截图
        out = ROOT / "_vfx_check" / "debug_api_shot.png"
        shot = req("GET", f"/shot?path={urllib.parse.quote(str(out))}")
        check("shot 返回 ok", shot.get("ok") is True, json.dumps(shot, ensure_ascii=False))
        check("截图文件存在且非空", out.exists() and out.stat().st_size > 10_000,
              f"{out.stat().st_size if out.exists() else 0} bytes")

        # 5. 关闭游戏
        req("POST", "/quit")
        time.sleep(1.5)
        check("quit 后进程退出", proc.poll() is not None, f"rc={proc.poll()}")
    finally:
        if proc.poll() is None:
            proc.kill()
    print(f"\n[DEBUG-API] 失败 {len(failures)} 条")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
