# -*- coding: utf-8 -*-
"""一次性迁移（2026-11-08 成长线改造）：
  1. classes.json 兵种上的 level_kit 档位 -> data/growth.json 成长曲线（line_<兵种id>）
  2. classes.json 兵种上的 default_skills / talents（天生天赋引用）-> data/characters.json
     每职业一条角色档案（id = chr_<兵种id>），张绣档案升级到 schema v2（growth 字段）
  3. class_grades.json 剥除 level_kit（兵种不再携带任何技能/天赋配置）
运行: python tools/migrate_growth.py   （须在 gen_classes.py 重新生成 classes.json 之前执行）
"""
import json, os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CLASSES_PATH = os.path.join(ROOT, 'data', 'classes.json')
GRADES_PATH = os.path.join(ROOT, 'data', 'class_grades.json')
CHARACTERS_PATH = os.path.join(ROOT, 'data', 'characters.json')
GROWTH_PATH = os.path.join(ROOT, 'data', 'growth.json')


def norm_talent_refs(refs):
    """兵种天生天赋引用 [{id, rank?} | "id"] -> 角色档案 {id: rank} 字典"""
    out = {}
    for r in refs or []:
        if isinstance(r, dict):
            tid = str(r.get('id', ''))
            if tid:
                out[tid] = max(1, int(r.get('rank', 1)))
        else:
            tid = str(r)
            if tid:
                out.setdefault(tid, 1)
    return out


def main():
    classes = json.load(open(CLASSES_PATH, encoding='utf-8'))
    grades = json.load(open(GRADES_PATH, encoding='utf-8'))
    chars_doc = json.load(open(CHARACTERS_PATH, encoding='utf-8'))

    # 1) level_kit -> growth.json 曲线
    curves = []
    class_growth = {}  # class_id -> line_id
    for c in classes:
        kit = c.get('level_kit')
        if not kit:
            continue
        line_id = 'line_%s' % c['id']
        class_growth[c['id']] = line_id
        curves.append({'id': line_id, 'tiers': kit})
    growth_doc = {
        'schema_version': 1,
        'comment': '成长曲线：tier.level ≤ 角色等级时授予 skills/talents（跨档 rank 取高）；'
                   '角色表 characters.json 经 growth.lines 引用、growth.active 指定生效线（单线生效，转职 = 换线）。',
        'curves': curves,
    }
    with open(GROWTH_PATH, 'w', encoding='utf-8') as f:
        json.dump(growth_doc, f, ensure_ascii=False, indent=2)
    print('growth.json: %d 条曲线 (%s)' % (len(curves), ', '.join(c['id'] for c in curves) or '无'))

    # 2) 每职业一条角色档案（default_skills -> skills；天生 talents 引用 -> {id: rank}）
    existing = {str(c.get('id', '')) for c in chars_doc.get('characters', [])}
    added = 0
    for c in classes:
        cid = c['id']
        rid = 'chr_%s' % cid
        if rid in existing:
            print('跳过已存在角色 %s' % rid)
            continue
        growth = {'lines': [], 'active': ''}
        if cid in class_growth:
            growth = {'lines': [class_growth[cid]], 'active': class_growth[cid]}
        chars_doc['characters'].append({
            'id': rid,
            'name': str(c.get('name', cid)),
            'portrait': '',
            'team_default': 'enemy',
            'class': cid,
            'level': 1,
            'growth': growth,
            'skills': [str(s) for s in c.get('default_skills', [])],
            'talents': norm_talent_refs(c.get('talents', [])),
            'sprite': '',
            'notes': '按兵种自动生成的通用角色（无名杂兵配置；关卡可同 id 重复引用生成多名）',
        })
        added += 1
    # 旧档案补 growth 字段（schema v2）
    for c in chars_doc['characters']:
        c.setdefault('growth', {'lines': [], 'active': ''})
    chars_doc['schema_version'] = 2
    chars_doc['comment'] = ('角色档案：角色编辑器（addons/character_designer）唯一数据源，schema v2。'
                            '关卡单位以 "character": "<id>" 引用档案，同名字段覆盖（team/x/y/level/growth_active 等），'
                            '同一 id 可重复引用生成多名同名单位。growth = {lines: [成长曲线id...], active: 生效线}，'
                            '空 lines = 无成长；技能/天赋来源 = 角色固有 ∪ 生效成长线档位（rank 取高）。'
                            'portrait = assets/portraits/<名>.png 基名（空 = 回退兵种贴图）；'
                            'sprite = assets/characters 贴图基名覆盖（空 = 兵种 id）。')
    with open(CHARACTERS_PATH, 'w', encoding='utf-8') as f:
        json.dump(chars_doc, f, ensure_ascii=False, indent=2)
    print('characters.json: 新增 %d 条角色档案，共 %d 条' % (added, len(chars_doc['characters'])))

    # 3) class_grades.json 剥除 level_kit
    stripped = 0
    for g in grades['classes']:
        if 'level_kit' in g:
            del g['level_kit']
            stripped += 1
    with open(GRADES_PATH, 'w', encoding='utf-8') as f:
        json.dump(grades, f, ensure_ascii=False, indent=2)
    print('class_grades.json: 剥除 %d 个兵种的 level_kit' % stripped)


if __name__ == '__main__':
    sys.exit(main())
