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
import json
import subprocess
import sys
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

def find_godot() -> Path | None:
    for c in GODOT_CANDIDATES:
        if c.exists() and c.stat().st_size > 10_000_000:  # 排除占位/快捷方式
            return c
    return None


def cmd_shot(scene: str, out: str) -> int:
    godot = find_godot()
    if not godot:
        print("[FAIL] 找不到 Godot 可执行文件（期望 tools_bin/ 或 D:/ 下的 4.7.x win64）")
        return 1
    out_p = Path(out)
    if not out_p.is_absolute():
        out_p = ROOT / out_p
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
