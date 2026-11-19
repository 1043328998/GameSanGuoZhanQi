# -*- coding: utf-8 -*-
"""资产清单生成器（P1：战场UI评审与优化方案 §3.3 的 manifest 看板）。

扫描 data/*.json 的需求 id 与 assets/ 下的实际文件，输出 assets/manifest.json：
每个资产标记三态之一——
    formal   正式图就位（文件存在；占位生成图与正式图同路径，美术替换后仍标 formal，
             本工具不区分二者，交接以美术口头/工单为准）
    derived  程序派生空白资源（portraits 类目：正式图缺失时运行时从角色 down 帧派生）
    missing  完全缺失（程序兜底：哈希色块 / 首字）

用法（项目根或任意目录运行均可）：
    python tools/update_asset_manifest.py
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DATA = ROOT / "data"
# 2026-11 起 skills/buffs/talents 表迁至 ability-db/；两类目录按名回退
DATA_DIRS = [DATA, ROOT / "ability-db"]
ASSETS = ROOT / "assets"
MANIFEST = ASSETS / "manifest.json"


def load_json(path: Path) -> dict:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:  # noqa: BLE001 - 清单工具：坏文件标错误而不是中断全盘
        print(f"  ! 读取失败 {path.name}: {exc}")
        return {}


def load_table(name: str) -> dict:
    """按 DATA_DIRS 顺序找 <name>.json，找到即止；都不存在返回 {}。"""
    for d in DATA_DIRS:
        p = d / name
        if p.exists():
            return load_json(p)
    print(f"  ! 未找到 {name}（已查 {[str(d) for d in DATA_DIRS]}）")
    return {}


def item_state(category_dir: Path, asset_id: str, derived_ok: bool = False) -> str:
    """单资产三态判定：文件存在 = formal；可派生 = derived；否则 missing。"""
    if (category_dir / f"{asset_id}.png").exists():
        return "formal"
    return "derived" if derived_ok else "missing"


def scan() -> dict:
    skills = load_table("skills.json")
    buffs = load_table("buffs.json")
    classes = load_table("classes.json")
    talents = load_table("talents.json")

    def ids_of(table) -> list:
        # data 表两种形态兼容：{"id": {...}} 目录 或 [...] 数组
        if isinstance(table, dict):
            return sorted(k for k in table.keys() if not k.startswith("_"))
        return sorted(str(e.get("id", "")) for e in table if isinstance(e, dict))

    def by_id(table) -> dict:
        # 数组形态转 {id: 条目}，便于按 id 取字段；目录形态原样返回
        if isinstance(table, dict):
            return table
        return {e.get("id", ""): e for e in table if isinstance(e, dict)}

    def icon_state(icon: str) -> str:
        # icon 三种写法：res:// 全路径 / _pool/<名> 相对名 / emoji 等占位符
        v = (icon or "").strip()
        if v.startswith("res://"):
            return "formal" if (ROOT / v[len("res://"):]).exists() else "missing"
        if "/" in v or not v:
            return item_state(ASSETS / "icons" / "talents", v)
        return item_state(ASSETS / "icons" / "talents", v)

    talents_by_id = by_id(talents)

    skill_ids = ids_of(skills)
    buff_ids = ids_of(buffs)
    class_ids = ids_of(classes)
    talent_ids = ids_of(talents)
    stats_dir = ASSETS / "icons" / "stats"

    categories = {
        "icons/talents": {
            "dir": "assets/icons/talents",
            "note": "按天赋 id（talents.json）；\"icon\" 字段可指向 _pool/<名> 备用图；_pool/ 其余图不在本清单",
            "items": [
                {
                    "id": i,
                    "icon": str(talents_by_id.get(i, {}).get("icon", i)),
                    "state": icon_state(str(talents_by_id.get(i, {}).get("icon", i))),
                }
                for i in talent_ids
            ],
        },
        "icons/skills": {
            "dir": "assets/icons/skills",
            "note": "技能/被动共用，按技能 id；占位生成图与正式图同路径，替换即升级",
            "items": [{"id": i, "state": item_state(ASSETS / "icons" / "skills", i)} for i in skill_ids],
        },
        "icons/buffs": {
            "dir": "assets/icons/buffs",
            "note": "按 buff id；增益绿框/减益红框语义由 buffs.json debuff 字段定",
            "items": [{"id": i, "state": item_state(ASSETS / "icons" / "buffs", i)} for i in buff_ids],
        },
        "icons/stats": {
            "dir": "assets/icons/stats",
            "note": "固定五枚；缺一枚即为 missing（无派生链）",
            "items": [
                {"id": i, "state": item_state(stats_dir, i)}
                for i in ["atk", "def", "technique", "move", "range"]
            ],
        },
        "portraits": {
            "dir": "assets/portraits",
            "note": "单位头像 96×96；正式图缺失时运行时从 characters/<id>_down.png 派生（压暗+暗边）",
            "items": [
                {"id": i, "state": item_state(ASSETS / "portraits", i, derived_ok=True)}
                for i in class_ids
            ],
        },
        "characters": {
            "dir": "assets/characters",
            "note": "四向像素图 <id>_<dir>.png；占位生成图与正式图同路径",
            "items": [
                {
                    "id": i,
                    "state": "formal"
                    if (ASSETS / "characters" / f"{i}_down.png").exists()
                    else "missing",
                }
                for i in class_ids
            ],
        },
        "ui/chrome": {
            "dir": "assets/ui/chrome",
            "note": "面板底板/边框/槽条/资源条框 9-patch；边距见 data/ui_atlas.json nine_patch 字段；未到位前程序 StyleBoxFlat 绘制",
            "items": [
                {"id": p.stem, "state": "formal"}
                for p in sorted((ASSETS / "ui" / "chrome").glob("*.png"))
            ],
        },
        "ui/buttons": {
            "dir": "assets/ui/buttons",
            "note": "按钮四态 <name>_{normal,hover,pressed,disabled}.png；边距见 data/ui_atlas.json",
            "items": [
                {"id": p.stem, "state": "formal"}
                for p in sorted((ASSETS / "ui" / "buttons").glob("*.png"))
            ],
        },
        # P2：内嵌字体（assets/fonts/）；OFL 授权说明见 OFL-Notice.txt
        "fonts": {
            "dir": "assets/fonts",
            "note": "项目默认字体经 project.godot gui/theme/custom_font 挂载；许可文件同目录",
            "items": [
                {"id": p.name, "state": "formal"}
                for p in sorted((ASSETS / "fonts").glob("*.ttf"))
            ]
            + [
                {"id": p.name, "state": "formal"}
                for p in sorted((ASSETS / "fonts").glob("*.otf"))
            ],
        },
    }
    return {
        "generated_by": "tools/update_asset_manifest.py",
        "categories": categories,
    }


def main() -> int:
    manifest = scan()
    counts = {}
    for cat, body in manifest["categories"].items():
        for it in body["items"]:
            key = f"{cat}:{it['state']}"
            counts[key] = counts.get(key, 0) + 1
    MANIFEST.parent.mkdir(parents=True, exist_ok=True)
    MANIFEST.write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"已生成 {MANIFEST.relative_to(ROOT)}")
    for key in sorted(counts):
        print(f"  {key} × {counts[key]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
