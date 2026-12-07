# -*- coding: utf-8 -*-
"""hd2d_contract.py — HD2D 命名契约的 Python 镜像 + 口径自检。

唯一真相源是 GDScript 的 NormalMap.path_for()（scripts/hd2d/normal_map.gd）。
Python 侧（批量分发 / 红线校验）需要同一规则做存在性判断，故有此镜像；
每次校验前跑 Godot --emit-contract 导出测试向量逐条比对，漂移即报错，
杜绝两套口径静默分叉（框架库红线 2：单一真相源）。

被 tools/gen_normals_batch.py / tools/sync_catalogs.py 共用。
"""
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GEN_GD = ROOT / "tools" / "gen_normal_maps.gd"
GODOT_CANDIDATES = [
    ROOT / "tools_bin" / "Godot_v4.7.2-stable_win64.exe",
    Path(r"D:/Godot_v4.7.2-stable_win64.exe"),
    Path(r"D:/Godot_v4.7.2-stable_win64_console.exe"),
]


def find_godot() -> Path:
    for c in GODOT_CANDIDATES:
        if c.exists():
            return c
    raise RuntimeError("找不到 Godot 可执行文件")


def normal_path_for(src_res: str) -> str:
    """res:// 源图路径 → res:// 法线图路径；已是法线图则原样返回。"""
    prefix = "res://assets/"
    if not src_res.startswith(prefix):
        return ""
    rel = src_res[len(prefix):]
    if rel.startswith("normals/"):
        return src_res
    stem = rel.rsplit(".", 1)[0] if "." in rel else rel
    return "res://assets/normals/" + stem + "_normal.png"


def verify_contract(godot: Path | None = None) -> tuple:
    """跑 Godot --emit-contract 逐条比对镜像实现。
    返回 (ok: bool, message: str)。调用方决定是否致命。"""
    try:
        g = godot or find_godot()
        p = subprocess.run(
            [str(g), "--headless", "--path", str(ROOT), "--script", str(GEN_GD), "--", "--emit-contract"],
            cwd=ROOT, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=90,
        )
    except Exception as e:
        return False, "契约自检启动失败: %s" % e
    line = next((ln for ln in p.stdout.splitlines() if ln.startswith("[CONTRACT] ")), None)
    if line is None:
        return False, "契约导出失败（Godot 未输出 [CONTRACT]）: %s" % p.stderr[-200:]
    try:
        vectors = json.loads(line[len("[CONTRACT] "):])
    except Exception as e:
        return False, "契约向量解析失败: %s" % e
    bad = []
    for v in vectors:
        got = normal_path_for(v["src"])
        if got != v["normal"]:
            bad.append("%s → Godot:%s / Python:%s" % (v["src"], v["normal"], got))
    if bad:
        return False, "命名契约口径漂移:\n  " + "\n  ".join(bad)
    return True, "口径一致 %d 条测试向量全通过" % len(vectors)


def load_hd2d_config():
    """读 hd2d.json 的 enabled / layers / strength；坏值回退安全默认（关闭全部层）。"""
    p = ROOT / "data" / "hd2d.json"
    if not p.is_file():
        return {"enabled": False, "layers": {}, "strength": {}}
    try:
        d = json.loads(p.read_text(encoding="utf-8"))
    except Exception:
        return {"enabled": False, "layers": {}, "strength": {}}
    return {
        "enabled": d.get("enabled") is True,
        "layers": d.get("layers", {}) if isinstance(d.get("layers"), dict) else {},
        "strength": d.get("strength", {}) if isinstance(d.get("strength"), dict) else {},
    }


def res_to_path(res: str) -> Path:
    return ROOT / res[len("res://"):]


if __name__ == "__main__":
    ok, msg = verify_contract()
    print(("OK " if ok else "FAIL ") + msg)
    sys.exit(0 if ok else 1)
