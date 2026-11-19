# -*- coding: utf-8 -*-
"""M3 迁移脚本（一次性）：levels/*.json 旧内联关卡 → 分层格式。

- 场景层抽出到 assets/scenes/<name>_scene.json（grid/cell_size/background/terrains）
- 关卡层改写为 data/levels/<name>.json（name/scenes/units/objectives，其余顶层字段保留）
"""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCENE_KEYS = ["grid_width", "grid_height", "cell_size", "background", "terrains"]

for src in sorted((ROOT / "levels").glob("*.json")):
    if src.name.startswith("_"):
        continue
    doc = json.loads(src.read_text(encoding="utf-8"))
    name = doc.get("name", src.stem)
    # 场景层
    scene = {k: doc[k] for k in SCENE_KEYS if k in doc}
    scene.setdefault("terrains", {})
    scene_path = ROOT / "assets" / "scenes" / f"{name}_scene.json"
    scene_path.parent.mkdir(parents=True, exist_ok=True)
    scene_path.write_text(json.dumps(scene, ensure_ascii=False, indent=1, sort_keys=True), encoding="utf-8")
    # 关卡层
    level = {k: v for k, v in doc.items() if k not in SCENE_KEYS}
    level["scenes"] = [f"res://assets/scenes/{name}_scene.json"]
    level_dir = ROOT / "data" / "levels"
    level_dir.mkdir(parents=True, exist_ok=True)
    (level_dir / f"{name}.json").write_text(
        json.dumps(level, ensure_ascii=False, indent=1, sort_keys=True), encoding="utf-8")
    print(f"{src.name}: 场景 {len(scene.get('terrains', {}))} 地形格 → {scene_path.relative_to(ROOT)}；"
          f"关卡 {len(level.get('units', []))} 单位 → data/levels/{name}.json")
