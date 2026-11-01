# -*- coding: utf-8 -*-
"""class_grades.json(字母档) + grade_table.json(常数) -> data/classes.json(运行时数值)

设计师只维护 data/class_grades.json；本脚本负责:
  1. 按 grade_table.json 把 生命/MP/攻击/防御/技巧 评级换算成数值
  2. 合并进 data/classes.json: 新体系兵种在前, 旧档案(hero/敌方怪等)原样保留
  3. 首次运行时把原始 classes.json 备份为 data/classes_legacy.json
用法: python tools/gen_classes.py
"""
import json, os, shutil, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GRADES_PATH = os.path.join(ROOT, 'data', 'class_grades.json')
TABLE_PATH = os.path.join(ROOT, 'data', 'grade_table.json')
CLASSES_PATH = os.path.join(ROOT, 'data', 'classes.json')
LEGACY_PATH = os.path.join(ROOT, 'data', 'classes_legacy.json')

def convert(grade, stat_cfg):
    p = PTS[grade]
    v = stat_cfg['base'] + stat_cfg['per_point'] * p
    return max(stat_cfg.get('min', 0), int(round(v)))

def main():
    grades_doc = json.load(open(GRADES_PATH, encoding='utf-8'))
    table = json.load(open(TABLE_PATH, encoding='utf-8'))
    global PTS
    PTS = table['grade_points']
    stats = table['stats']

    legacy = []
    if os.path.exists(CLASSES_PATH):
        legacy = json.load(open(CLASSES_PATH, encoding='utf-8'))
        if not os.path.exists(LEGACY_PATH):
            shutil.copy2(CLASSES_PATH, LEGACY_PATH)
            print(f'已备份原始档案 -> {os.path.relpath(LEGACY_PATH, ROOT)}')

    keep = [c for c in legacy if c.get('id') not in {g['id'] for g in grades_doc['classes']}]
    if keep:
        print(f'保留旧档案 {len(keep)} 个: {", ".join(c["name"] for c in keep)}')

    out = []
    for g in grades_doc['classes']:
        base = {k: convert(g[k], stats[k]) for k in ('hp', 'mp', 'atk', 'def', 'tec')}
        base['move'] = g['move']
        base['range'] = g['range']['dist']          # 运行时先用曼哈顿距离, 模式见 range_pattern
        entry = {
            'id': g['id'], 'name': g['name'], 'base': base,
            'growth': {},                            # 晋升体系未定, 升级不加成
            'default_skills': [],
            'range_pattern': g['range']['pattern'],  # diamond/ring/cross/hollow_diamond(预留)
        }
        if 'effects' in g:                           # 触发类专属能力挂载点（表驱动, 见 ability_resolver）
            entry['effects'] = g['effects']
        if 'level_kit' in g:                         # 等级成长档位（unit_factory 按等级收集技能/天赋）
            entry['level_kit'] = g['level_kit']
        out.append(entry)

    out.extend(keep)
    with open(CLASSES_PATH, 'w', encoding='utf-8') as f:
        json.dump(out, f, ensure_ascii=False, indent=1)
    print(f'写出 {len(out)} 个兵种 -> {os.path.relpath(CLASSES_PATH, ROOT)}')
    for c in out[:len(grades_doc['classes'])]:
        b = c['base']
        print(f"  {c['name']:<5} HP{b['hp']:>3} MP{b['mp']:>3} 攻{b['atk']:>3} 防{b['def']:>2} 技{b['tec']:>3} 移{b['move']} 程{b['range']}({c['range_pattern']})")

if __name__ == '__main__':
    sys.exit(main())
