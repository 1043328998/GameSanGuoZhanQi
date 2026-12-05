# -*- coding: utf-8 -*-
"""
run-game：项目统一自检入口（无窗口、静音、CI 友好）

用法：
  python tools/run_game.py --check                 校验数据引用与 key 登记，出错退出码非 0
  python tools/run_game.py --simulate              纯逻辑层战斗模拟，输出数值报告
  python tools/run_game.py --shot <场景.tscn> <输出.png>   离屏渲染场景存图；含按钮的场景用模拟输入真点一次，点不动输出 FAIL

规则（AGENTS.md 硬约定 9）：
- 检查调用真实代码/真实数据，不重推公式；
- 每条检查要反着验一次：故意改坏 → 看报错 → 改回 → 通过。
"""
import argparse
import re
import json
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

GODOT_CANDIDATES = [
    ROOT / "tools_bin" / "Godot_v4.7.2-stable_win64.exe",
    Path(r"D:/Godot_v4.7.2-stable_win64_console.exe"),
]

errors: list[str] = []
warns: list[str] = []


def err(msg: str) -> None:
    errors.append(msg)
    print(f"[FAIL] {msg}")


def load_json(path: Path):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except Exception as e:
        err(f"JSON 解析失败 {path.relative_to(ROOT)}: {e}")
        return None


def res_to_path(res: str) -> Path | None:
    """res://x → 项目内真实路径；其他返回 None。"""
    if res.startswith("res://"):
        return ROOT / res[len("res://"):]
    return None


# ---------------- --check ----------------

def check_ids(name: str, items) -> None:
    seen: dict[str, int] = {}
    for i, it in enumerate(items or []):
        iid = it.get("id") if isinstance(it, dict) else None
        if not iid:
            err(f"{name}: 第 {i + 1} 项缺少 id")
            continue
        seen[iid] = seen.get(iid, 0) + 1
    for iid, n in seen.items():
        if n > 1:
            err(f"{name}: id 重复 '{iid}' x{n}")


def cmd_check() -> int:
    data_dir = ROOT / "data"
    ability_dir = ROOT / "ability-db"

    # 1. 全部 JSON 可解析
    all_files = list(data_dir.rglob("*.json")) + list(ability_dir.rglob("*.json"))
    parsed: dict[Path, object] = {}
    for f in all_files:
        obj = load_json(f)
        if obj is not None:
            parsed[f] = obj
    print(f"[INFO] 解析 JSON {len(parsed)}/{len(all_files)} 个")

    # 2. 主数据表 + id 唯一性
    characters = (parsed.get(data_dir / "characters.json") or {}).get("characters", [])
    classes = parsed.get(data_dir / "classes.json") or []
    skills = parsed.get(ability_dir / "skills.json") or []
    buffs = parsed.get(ability_dir / "buffs.json") or []
    talents = parsed.get(ability_dir / "talents.json") or []
    fx = parsed.get(data_dir / "fx.json") or {}
    skill_vfx = parsed.get(data_dir / "skill_vfx.json") or {}
    for name, items in [("characters", characters), ("classes", classes),
                        ("skills", skills), ("buffs", buffs), ("talents", talents)]:
        check_ids(name, items)
    class_ids = {c["id"] for c in classes if isinstance(c, dict) and "id" in c}
    skill_ids = {s["id"] for s in skills if isinstance(s, dict) and "id" in s}
    buff_ids = {b["id"] for b in buffs if isinstance(b, dict) and "id" in b}
    talent_ids = {t["id"] for t in talents if isinstance(t, dict) and "id" in t}
    char_ids = {c["id"] for c in characters if isinstance(c, dict) and "id" in c}

    # 3. 角色引用链：class / skills / talents / portrait
    for c in characters:
        cid = c.get("id", "?")
        if c.get("class") not in class_ids:
            err(f"角色 {cid}: 兵种 '{c.get('class')}' 不在 classes.json")
        for s in c.get("skills", []):
            if s not in skill_ids:
                err(f"角色 {cid}: 技能 '{s}' 不在 skills.json")
        for t in (c.get("talents") or {}):
            if t not in talent_ids:
                err(f"角色 {cid}: 天赋 '{t}' 不在 talents.json")
        portrait = c.get("portrait") or ""
        if portrait and not (ROOT / "assets" / "portraits" / f"{portrait}.png").exists():
            err(f"角色 {cid}: 立绘 assets/portraits/{portrait}.png 不存在")

    # 4. 技能效果链：buff 引用
    for s in skills:
        sid = s.get("id", "?")
        for eff in (s.get("gameplay") or {}).get("effects", []):
            if not isinstance(eff, dict):
                continue
            if "buff" in eff and eff["buff"] not in buff_ids:
                err(f"技能 {sid}: 引用 buff '{eff['buff']}' 不在 buffs.json")

    # 5. 天赋引用：反骑兵的 cavalry_ids
    for t in talents:
        tid = t.get("id", "?")
        cids = ((t.get("gameplay") or {}).get("cavalry_ids")) or []
        for cid_ in cids:
            if cid_ not in class_ids:
                err(f"天赋 {tid}: cavalry_id '{cid_}' 不在 classes.json")

    # 6. skill_vfx：exclude_classes 引用 + 登记的 key 有资源
    for key, cfg in skill_vfx.items():
        if not isinstance(cfg, dict):
            continue
        for cls in cfg.get("exclude_classes", []):
            if cls not in class_ids:
                err(f"skill_vfx[{key}]: exclude_class '{cls}' 不在 classes.json")
        if key.startswith("_") or cfg.get("custom"):
            continue  # custom = 代码自绘特效（如 PixelDamageNumber），无需资源文件
        # key 与 assets/vfx/<key>.png 或同名子目录对应（资源集中登记的约定）
        if not ((ROOT / "assets" / "vfx" / f"{key}.png").exists()
                or (ROOT / "assets" / "vfx" / key).is_dir()):
            err(f"skill_vfx[{key}]: assets/vfx/ 下无对应资源（{key}.png 或 {key}/）")

    # 7. fx.json：登记的 key 有定义且场景文件存在
    for key, cfg in fx.items():
        scene = (cfg or {}).get("scene", "")
        p = res_to_path(scene)
        if not p or not p.exists():
            err(f"fx[{key}]: 场景 '{scene}' 不存在")

    # 8. 关卡：单位引用角色、scenes 引用场景配置存在
    for lv in sorted((data_dir / "levels").glob("*.json")):
        obj = parsed.get(lv)
        if obj is None:
            continue
        lname = lv.stem
        if lname.startswith("_"):  # 临时文件不参与校验
            continue
        for u in obj.get("units", []):
            ch = u.get("character", "")
            if ch and ch not in char_ids:
                err(f"关卡 {lname}: 单位引用角色 '{ch}' 不在 characters.json")
        for sc in obj.get("scenes", []):
            p = res_to_path(sc)
            if not p or not p.exists():
                err(f"关卡 {lname}: 场景配置 '{sc}' 不存在")

    # 9. 发行版排除清单：编辑器插件与开发工具不进发行版（硬约定 7）
    presets = (ROOT / "export_presets.cfg").read_text(encoding="utf-8")
    for need in ("addons/*", "tools/*"):
        if need not in presets:
            err(f"export_presets.cfg 排除清单缺少 {need}（编辑器插件/开发工具会进发行版）")

    # 10. 贴图存在性判定禁裸用 FileAccess.file_exists（硬约定 15）：
    # 导出包内导入资源无源文件、FileAccess 恒 false，须经 AssetProbe 分流（2026-12-05 导出版丢图根因）。
    # 判定：FileAccess.file_exists 与贴图扩展名/贴图目录常量同现即违规（AssetProbe 本体与注释豁免）。
    # 2026-12-05 二进宫加固：路径先拼进变量、下一行才探测的"跨行写法"曾漏掉 ui_theme/level_select
    # 两处（编辑器内正常、导出版 UI 丢图），现回溯变量赋值来源行（前 4 行内）同判。
    tex_lits = ('.png"', ".png'", '.jpg"', ".jpg'", '.webp"', '.svg"',
                "CHAR_DIR", "PORTRAITS_ROOT", "CHARACTERS_ROOT", "ICONS_ROOT",
                "BAKED_DIR", "MAP_PATH", "BG_PATH", "PORTRAIT_DIR",
                "CHROME_ROOT", "BUTTONS_ROOT")
    for gd in sorted((ROOT / "scripts").rglob("*.gd")):
        rel = gd.relative_to(ROOT)
        lines_gd = gd.read_text(encoding="utf-8").splitlines()
        for ln, line in enumerate(lines_gd, 1):
            stripped = line.strip()
            if stripped.startswith("#"):
                continue
            code = line.split("#", 1)[0]  # 去行尾注释（本工程字符串内无 # 号）
            if "FileAccess.file_exists" not in code:
                continue
            if any(t in code for t in tex_lits):
                err(f"{rel}:{ln} 贴图路径裸用 FileAccess.file_exists（须经 AssetProbe.asset_exists）")
                continue
            # 跨行模式：file_exists(var)，回溯 var 的赋值行是否带贴图字面量/常量
            m = re.search(r"FileAccess\.file_exists\(\s*([A-Za-z_]\w*)\s*\)", code)
            if not m:
                continue
            var = m.group(1)
            for prev in lines_gd[max(0, ln - 5):ln - 1]:
                prev_code = prev.split("#", 1)[0]
                if '.json' in prev_code:
                    continue  # JSON 原样入包，FileAccess 直探合法（skill_vfx 烘焙元数据模式）
                if re.search(r"\bvar\s+" + re.escape(var) + r"\b", prev_code) and \
                        any(t in prev_code for t in tex_lits):
                    err(f"{rel}:{ln} 贴图路径裸用 FileAccess.file_exists"
                        f"（{var} 在前一行拼贴图路径，须经 AssetProbe.asset_exists）")
                    break

    print(f"\n[CHECK] 失败 {len(errors)} 条，警告 {len(warns)} 条")
    return 1 if errors else 0


# ---------------- --simulate ----------------

def cmd_simulate() -> int:
    sim = ROOT / "tools" / "battle_sim.py"
    if not sim.exists():
        print("[FAIL] tools/battle_sim.py 不存在")
        return 1
    print("[SIMULATE] 调用 tools/battle_sim.py（纯逻辑层，无窗口）\n")
    r = subprocess.run([sys.executable, str(sim)], cwd=ROOT)
    return r.returncode


# ---------------- --shot ----------------

API_BASE = "http://127.0.0.1:17373"  # DebugServer 起始端口（被占用时实例自动 +1，见 ping 探测口径）


def api_ping(timeout: float = 0.6) -> dict | None:
    """探测运行中的 DebugServer；返回 {"pid":...,"scene":...} 或 None。"""
    import urllib.request
    try:
        with urllib.request.urlopen(API_BASE + "/ping", timeout=timeout) as r:
            return json.loads(r.read().decode())
    except Exception:
        return None


def api_req(method: str, path: str, payload: dict | None = None, timeout: float = 15.0) -> dict:
    import urllib.request
    data = json.dumps(payload).encode() if payload is not None else None
    req = urllib.request.Request(API_BASE + path, data=data, method=method)
    if data:
        req.add_header("Content-Type", "application/json")
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read().decode())


def find_godot() -> Path | None:
    for c in GODOT_CANDIDATES:
        if c.exists() and c.stat().st_size > 10_000_000:  # 排除占位/快捷方式
            return c
    return None


def cmd_shot(scene: str, out: str) -> int:
    out_p = Path(out)
    if not out_p.is_absolute():
        out_p = ROOT / out_p
    ping = api_ping()
    if ping is not None:
        return cmd_shot_via_api(scene, out_p, ping)
    return cmd_shot_cold(scene, out_p)


def cmd_shot_via_api(scene: str, out_p: Path, ping: dict) -> int:
    """走运行中实例的调试接口：切换场景 → 等就绪 → 真点按钮 → 截图。
    注意：会真实改变该实例的场景与 UI 状态（拍的就是它的当前画面）。"""
    import urllib.parse
    print(f"[SHOT] 复用运行中的调试接口实例 pid={ping.get('pid')}（当前 {ping.get('scene', '?')}）")
    act = api_req("POST", "/action", {"action": "change_scene", "path": scene})
    if not act.get("ok"):
        print(f"[FAIL] change_scene 被拒: {act}")
        return 1
    loaded = None
    for _ in range(20):  # 轮询 /state 等场景就绪（最多 ~6s）
        time.sleep(0.3)
        st = api_req("GET", "/state", timeout=3.0)
        if st.get("scene") == scene:
            loaded = st
            break
    if loaded is None:
        print(f"[FAIL] 场景未就绪: {scene}")
        return 1
    press = api_req("POST", "/action", {"action": "press_button", "index": 0})
    if press.get("ok"):
        print(f"[SHOT] 模拟点击成功: {press.get('button')}")
    elif press.get("error") == "no visible button":
        print("[SHOT] 场景无可见按钮：非交互画面，仅截图")
    else:
        print(f"[FAIL] 按钮点不动: {press}")
        return 1
    time.sleep(0.5)  # 等点击后的 UI/场景响应
    shot = api_req("GET", f"/shot?path={urllib.parse.quote(str(out_p))}")
    if not shot.get("ok"):
        print(f"[FAIL] 截图失败: {shot}")
        return 1
    if not out_p.exists() or out_p.stat().st_size <= 0:
        print(f"[FAIL] 截图文件缺失或为空: {out_p}")
        return 1
    print(f"[OK] 截图已保存 {out_p}")
    return 0


def cmd_shot_cold(scene: str, out_p: Path) -> int:
    godot = find_godot()
    if not godot:
        print("[FAIL] 找不到 Godot 可执行文件（期望 tools_bin/ 或 D:/ 下的 4.7.x win64）")
        return 1
    runner = ROOT / "tools" / "shot_runner.gd"
    # 注意：--headless 下渲染被禁用（视口纹理为 null），
    # 故 --shot 用"屏外窗口"方案：真实渲染、窗口置于屏幕外、静音、不抢焦点。
    cmd = [str(godot), "--path", str(ROOT), "--position", "-2400,-2400",
           "--script", str(runner), "--", "--scene", scene, "--out", str(out_p)]
    print(f"[SHOT] {' '.join(cmd[:6])} ...")
    r = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, encoding="utf-8", errors="replace")
    sys.stdout.write(r.stdout)
    sys.stderr.write(r.stderr)
    if r.returncode != 0:
        print(f"[FAIL] shot_runner 退出码 {r.returncode}")
        return r.returncode
    if not out_p.exists():
        print(f"[FAIL] 未生成截图 {out_p}")
        return 1
    print(f"[OK] 截图已保存 {out_p}")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(prog="run-game", description="项目统一自检入口")
    g = ap.add_mutually_exclusive_group(required=True)
    g.add_argument("--check", action="store_true", help="校验数据引用与 key 登记")
    g.add_argument("--simulate", action="store_true", help="纯逻辑层战斗模拟")
    g.add_argument("--shot", nargs=2, metavar=("场景.tscn", "输出.png"), help="离屏渲染场景存图")
    g.add_argument("--debug-api", action="store_true", help="调试接口端到端自检（真点真截图）")
    args = ap.parse_args()
    if args.check:
        return cmd_check()
    if args.simulate:
        return cmd_simulate()
    if args.debug_api:
        t = ROOT / "tools" / "test_debug_server.py"
        print("[DEBUG-API] 调用 tools/test_debug_server.py（启动游戏实例走 127.0.0.1 接口）")
        return subprocess.run([sys.executable, str(t)], cwd=ROOT).returncode
    return cmd_shot(*args.shot)


if __name__ == "__main__":
    sys.exit(main())
