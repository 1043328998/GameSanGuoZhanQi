# -*- coding: utf-8 -*-
"""gen_normals_batch.py — HD2D 法线图批量生成 / 增量 / 缺失检查分发器。

底层生成器是 tools/gen_normal_maps.gd（Godot Image API，无第三方依赖）；
本脚本只做参数分发 + 契约口径自检，不重写 Sobel。
契约镜像与自检统一在 tools/hd2d_contract.py（唯一 Python 镜像，Godot 侧为真源）。

用法：
  python tools/gen_normals_batch.py              # 全量扫描 + 增量生成（默认 all）
  python tools/gen_normals_batch.py --category maps   # 只处理一类（maps/tiles/characters）
  python tools/gen_normals_batch.py --check       # 只报哪些源图缺法线图（不生成）
  python tools/gen_normals_batch.py --force       # 强制全量重算（换光向/强度口径时）
  python tools/gen_normals_batch.py --max-dim 512 # 指定大图降采样上限（默认 1024）
"""
import argparse
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from hd2d_contract import (normal_path_for, verify_contract, find_godot,
                           res_to_path, ROOT)

GEN_GD = ROOT / "tools" / "gen_normal_maps.gd"
CATEGORIES = ("maps", "tiles", "characters")
IMG_EXTS = (".png", ".jpg", ".jpeg")
ASSETS = ROOT / "assets"


def run_godscript(godot: Path, script: Path, user_args: list) -> subprocess.CompletedProcess:
    cmd = [str(godot), "--headless", "--path", str(ROOT), "--script", str(script)]
    if user_args:
        cmd += ["--"] + user_args
    return subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True,
                          encoding="utf-8", errors="replace", timeout=600)


def source_images(category: str) -> list:
    """扫描 assets/<category>/ 下所有 png/jpg，返回 res:// 路径列表。"""
    base = ASSETS / category
    if not base.is_dir():
        return []
    out = []
    for p in base.rglob("*"):
        if p.is_file() and p.suffix.lower() in IMG_EXTS and ".import" not in p.name:
            out.append("res://" + p.relative_to(ROOT).as_posix())
    return sorted(out)


def check_missing(categories: list) -> int:
    """只报缺失：每张源图必须有法线图。"""
    missing = []
    total = 0
    for cat in categories:
        for src in source_images(cat):
            total += 1
            normal = normal_path_for(src)
            if not normal or not res_to_path(normal).is_file():
                missing.append((cat, src, normal))
    if missing:
        print("[CHECK] 法线图缺失 %d/%d:" % (len(missing), total))
        for cat, src, normal in missing:
            print("  [%s] %s → %s（跑 python tools/gen_normals_batch.py）" % (cat, src, normal))
        return 1
    print("[CHECK] 法线图配对完整 %d 张（类别 %s）" % (total, ",".join(categories)))
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description="HD2D 法线图批量生成 / 缺失检查")
    ap.add_argument("--category", choices=CATEGORIES + ("all",), default="all")
    ap.add_argument("--check", action="store_true", help="只报缺失，不生成")
    ap.add_argument("--force", action="store_true", help="强制全量重算")
    ap.add_argument("--max-dim", type=int, default=1024)
    args = ap.parse_args()

    godot = find_godot()
    # 契约口径自检：所有模式都跑（漂移即停，杜绝两套规则分叉）
    ok, msg = verify_contract(godot)
    print("[CONTRACT] " + msg if ok else "[FAIL] " + msg)
    if not ok:
        return 1

    cats = list(CATEGORIES) if args.category == "all" else [args.category]
    if args.check:
        return check_missing(cats)

    user_args = ["--batch", args.category, "--max-dim", str(args.max_dim)]
    if args.force:
        user_args.append("--force")
    p = run_godscript(godot, GEN_GD, user_args)
    for ln in p.stdout.splitlines():
        print(ln)
    # Godot stderr 含无害 RID 泄漏提示，只把 FAIL / SCRIPT ERROR 视为错误
    fatal = [ln for ln in (p.stdout + p.stderr).splitlines()
             if "FAIL" in ln or "SCRIPT ERROR" in ln]
    if fatal:
        for ln in fatal:
            print(ln)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
