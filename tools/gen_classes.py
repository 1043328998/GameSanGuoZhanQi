# -*- coding: utf-8 -*-
"""class_grades.json(字母档) + grade_table.json(常数) -> data/classes.json(运行时数值)

设计师只维护 data/class_grades.json；本脚本负责:
  1. 按 grade_table.json 把 生命/MP/攻击/防御/技巧 评级换算成数值
  2. 合并进 data/classes.json: 新体系兵种在前, 旧档案(hero/敌方怪等)原样保留
  3. 首次运行时把原始 classes.json 备份为 data/classes_legacy.json

2026-11-08 成长线改造：兵种表为纯底层规则（数值/移动/射程/effects 触发规则），
  不再生成 default_skills/talents/level_kit——技能/天赋配置全部归角色表 characters.json，
  等级成长归 growth.json（角色经 growth 字段引用曲线）。旧档案保留条目也剥除这三键。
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
        # tec 是设计师侧键名，运行时 Unit.setup 只认 technique——此处统一换算，生成即为运行时口径
        base = {'technique' if k == 'tec' else k: convert(g[k], stats[k])
                for k in ('hp', 'mp', 'atk', 'def', 'tec')}
        base['move'] = g['move']
        base['range'] = g['range']['dist']          # 运行时距离; 形状见 range_pattern（Rules.pattern_cover_cells 已实现）
        entry = {
            'id': g['id'], 'name': g['name'], 'base': base,
            'growth': {},                            # 晋升体系未定, 升级不加成
            'range_pattern': g['range']['pattern'],  # diamond/ring/cross/hollow_diamond（运行时已实现，勿改表意）
        }
        if 'effects' in g:                           # 触发类职业规则挂载点（表驱动, 见 ability_resolver；不属于技能/天赋配置）
            entry['effects'] = g['effects']
        out.append(entry)

    # 旧档案剥除已迁移字段（技能/天赋归角色表 characters.json、成长归 growth.json；运行时不再读）
    for c in keep:
        for k in ('default_skills', 'talents', 'level_kit'):
            c.pop(k, None)

    out.extend(keep)
    with open(CLASSES_PATH, 'w', encoding='utf-8') as f:
        json.dump(out, f, ensure_ascii=False, indent=1)
    print(f'写出 {len(out)} 个兵种 -> {os.path.relpath(CLASSES_PATH, ROOT)}')
    for c in out[:len(grades_doc['classes'])]:
        b = c['base']
        print(f"  {c['name']:<5} HP{b['hp']:>3} MP{b['mp']:>3} 攻{b['atk']:>3} 防{b['def']:>2} 技{b['technique']:>3} 移{b['move']} 程{b['range']}({c['range_pattern']})")

if __name__ == '__main__':
    sys.exit(main())
