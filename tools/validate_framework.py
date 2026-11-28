# -*- coding: utf-8 -*-
"""框架落地校验：枚举合法性、引用完整性、数值口径抽查（能力配置规范 §6 的 Python 复刻）"""
import json, re, sys

errs = []
ABILITY_TYPES = {"no_move_atk","charge","charge_per_step","anti_cavalry","re_action","bonus_move",
 "full_hp_skill_dmg","debuff_bonus","end_action_heal","evil_genius","exotic_arrow","post_skill_heal",
 "kill_re_action","swap_position","ignore_def",
 # 2026-11-20/21 批次与 v7（2026-11-28）新增
 "counter_up","charge_heal","ally_defense","counter_strike","summon_full_mp"}
TRIGGER_FUNCS = {"guard","followup_damage","splash_damage","knockback","followup_lowest"}
SKILL_FUNCS = {"damage","aoe_damage","heal","aoe_heal","apply_buff","shield","knockback","breakthrough","swap","dash_strike",
 "def_plus_strike"}
PASSIVE_KINDS = {"stat_boost","mp_regen"}
TARGETS = {"unit_enemy","unit_ally","unit_any","cell_ground","unit_enemy_cell","self","cell_empty"}
AREAS = {"cross","ring","diamond","line","line_wide"}
STACK_MODES = {"replace","refresh","stack"}
MOD_STATS = {"atk","def","technique","move"}
MOD_OPS = {"add","mul"}
BUFF_TO = {"self","target","aoe_victims"}

def load(p):
    with open(p, encoding='utf-8') as f: return json.load(f)

talents = load('ability-db/talents.json')
skills = load('ability-db/skills.json')
buffs = load('ability-db/buffs.json')
classes = load('data/classes.json')
chars = load('data/characters.json')['characters']
tal_ids = {t['id'] for t in talents}
sk_ids = {s['id'] for s in skills}
bf_ids = {b['id'] for b in buffs}
cl_ids = {c['id'] for c in classes}

# ---- 通用结构 ----
for kind, table in (('talent', talents), ('skill', skills), ('buff', buffs)):
    seen = set()
    for e in table:
        label = f"{kind}[{e.get('id','?')}]"
        if not re.match(r'^[a-z0-9][a-z0-9_-]*$', str(e.get('id',''))): errs.append(label+' id 非法')
        if e['id'] in seen: errs.append(label+' id 重复')
        seen.add(e['id'])
        if not e.get('name'): errs.append(label+' 缺 name')
        if e.get('status') not in ('draft','enabled','disabled'): errs.append(label+' status 非法')
        if not isinstance(e.get('params', {}), dict): errs.append(label+' params 非对象')
        if not isinstance(e.get('gameplay', {}), dict): errs.append(label+' gameplay 非对象')

# ---- 天赋枚举 ----
for t in talents:
    gp = t.get('gameplay', {})
    ty = str(gp.get('type',''))
    if ty and ty not in ABILITY_TYPES: errs.append(f"talent[{t['id']}] 未知 type '{ty}'")
    for eff in gp.get('effects', []):
        if isinstance(eff, dict) and str(eff.get('func','')) not in TRIGGER_FUNCS:
            errs.append(f"talent[{t['id']}] 未知触发 func '{eff.get('func')}'")
    for cid in gp.get('cavalry_ids', []):
        if cid not in cl_ids: errs.append(f"talent[{t['id']}] cavalry_ids 引用未知兵种 '{cid}'")

# ---- 技能枚举与量化 ----
for s in skills:
    gp, p = s.get('gameplay', {}), s.get('params', {})
    stype = str(gp.get('type','active'))
    if stype == 'active':
        if str(p.get('target','')) not in TARGETS: errs.append(f"skill[{s['id']}] 未知 target '{p.get('target')}'")
        for eff in gp.get('effects', []):
            if not isinstance(eff, dict): continue
            fid = str(eff.get('func',''))
            if fid not in SKILL_FUNCS: errs.append(f"skill[{s['id']}] 未注册 func '{fid}'"); continue
            if fid in ('damage','aoe_damage','heal','aoe_heal'):
                if not eff.get('power') and not eff.get('atk_scale') and not str(eff.get('flat_from_caster','')):
                    errs.append(f"skill[{s['id']}] {fid} 缺量化")
                if str(eff.get('area','')) and str(eff.get('area')) not in AREAS:
                    errs.append(f"skill[{s['id']}] 未知 area '{eff.get('area')}'")
            if fid == 'apply_buff':
                if eff.get('buff') not in bf_ids: errs.append(f"skill[{s['id']}] apply_buff 未知 buff '{eff.get('buff')}'")
                if str(eff.get('to','')) not in BUFF_TO: errs.append(f"skill[{s['id']}] apply_buff 未知 to '{eff.get('to')}'")
    else:
        for eff in gp.get('effects', []):
            if isinstance(eff, dict) and str(eff.get('kind','')) not in PASSIVE_KINDS:
                errs.append(f"skill[{s['id']}] 未知被动 kind '{eff.get('kind')}'")

# ---- buff ----
for b in buffs:
    p = b.get('params', {})
    if int(p.get('duration',0)) < 1: errs.append(f"buff[{b['id']}] duration < 1")
    if str(p.get('stack','replace')) not in STACK_MODES: errs.append(f"buff[{b['id']}] 未知 stack")
    for m in b.get('gameplay',{}).get('modifiers', []):
        if str(m.get('stat','')) not in MOD_STATS: errs.append(f"buff[{b['id']}] 未知 stat '{m.get('stat')}'")
        if str(m.get('op','add')) not in MOD_OPS: errs.append(f"buff[{b['id']}] 未知 op")

# ---- 角色/兵种交叉引用 ----
for c in chars:
    if c.get('class') not in cl_ids: errs.append(f"char[{c['id']}] 未知兵种 '{c.get('class')}'")
    for sid in c.get('skills', []):
        if sid not in sk_ids: errs.append(f"char[{c['id']}] 未知技能 '{sid}'")
    for tid in c.get('talents', {}):
        if tid not in tal_ids: errs.append(f"char[{c['id']}] 未知天赋 '{tid}'")
for c in classes:
    for eff in c.get('effects', []):
        if isinstance(eff, dict) and str(eff.get('func','')) not in TRIGGER_FUNCS:
            errs.append(f"class[{c['id']}] 未知效果 func '{eff.get('func')}'")

# ---- 框架口径抽查（设计.xlsx v7，2026-11-28：策士 MP 6→4、羽林重骑 HP 10→12/Def 2→1、枪兵 MP 2→4）----
exp = {  # class_id: (hp, mp, atk, def)
 'sword_warden': (8,4,4,1), 'heavy_guard': (8,4,3,2), 'lancer': (8,4,4,1),
 'tactician': (6,4,2,0), 'bow_soldier': (6,2,4,0), 'light_cavalry': (8,0,4,0),
 'heavy_cavalry': (10,0,5,1), 'imperial_guard': (10,4,5,1), 'white_strategist': (6,8,3,0),
 'shenji_camp': (8,4,5,1), 'yulin_heavy_cavalry': (12,4,5,1), 'zhangqi': (20,4,4,2)}
for cid, want in exp.items():
    c = next(x for x in classes if x['id']==cid)
    b = c['base']
    got = (b['hp'], b['mp'], b['atk'], b['def'])
    if got != want: errs.append(f"class[{cid}] 数值 {got} != 期望 {want}")

# 技能存在性
need_skills = {'emergency_supply','supply_pack','sinister_scheme','charged_shot','displacement',
 'breakthrough_dash','fire_plan','huge_wave','arrow_rain'}
for sid in need_skills:
    if sid not in sk_ids: errs.append(f"缺技能 {sid}")
for bid in ('sunder_armor','wither'):
    if bid not in bf_ids: errs.append(f"缺 buff {bid}")
for tid in ('arcane_insight',):
    if tid not in tal_ids: errs.append(f"缺天赋 {tid}")

if errs:
    print('FAIL %d:' % len(errs))
    [print(' -', e) for e in errs]
    sys.exit(1)
print(f'PASS: talents={len(talents)} skills={len(skills)} buffs={len(buffs)} classes={len(classes)} chars={len(chars)}')
