# -*- coding: utf-8 -*-
"""
设计.xlsx 数值框架落地脚本（2026-11-19）
=========================================
把《设计.xlsx》v6 框架（7 基础兵种 + 4 玩家专属精英 + 9 技能 + 默认规则裁定）
写入项目数据层。换算规则：设计值 ×4 = 项目尺度（HP/MP/Atk/Def/公式常量），
格子数（射程/移动/阈值/持续/冷却）不缩放。幂等：重复执行结果一致。

数据源改动：
- data/classes.json      更新 7 基础兵种数值；新增 4 精英兵种
- data/characters.json   7 基础角色改绑框架技能/天赋；新增 4 精英玩家角色
- ability-db/skills.json 更新 火计/巨浪/箭雨；新增 紧急补给/补给/恶计/蓄力一击/移形换位/突破/MP回复被动×4
- ability-db/talents.json 新增 无视防御(ignore_def)；反骑兵/侧袭按框架调参
- ability-db/buffs.json  新增 碎甲(sunder_armor)；虚弱(wither)按框架调参
"""
import json, copy, sys

ROOT = '.'
NOW = '2026-11-19T00:00:00'

def load(p):
    with open(p, encoding='utf-8') as f:
        return json.load(f)

def save(p, d, indent, sort=False):
    with open(p, 'w', encoding='utf-8') as f:
        json.dump(d, f, ensure_ascii=False, indent=indent, sort_keys=sort)
        f.write('\n')

# ---------- 1. classes.json ----------
classes = load(f'{ROOT}/data/classes.json')
by_id = {c['id']: c for c in classes}

def set_base(cid, hp, mp, atk, df, move=None, rng=None, tec=None):
    c = by_id[cid]
    b = c['base']
    b['hp'], b['mp'], b['atk'], b['def'] = hp, mp, atk, df
    if move is not None: b['move'] = move
    if rng is not None: b['range'] = rng
    if tec is not None: b['technique'] = tec
    return c

# —— 7 基础兵种（设计值 ×4；move/range/tec 保持或按设计）——
set_base('sword_warden',   32, 16, 16, 4)                      # 剑卫 8/4/4/1
by_id['sword_warden']['effects'] = []                          # 框架：剑卫无兵种效果（移除追击）
set_base('heavy_guard',    32, 16, 12, 8)                      # 重盾 8/4/3/2（护卫 radius2 保留）
set_base('lancer',         32, 8, 16, 4)                       # 枪卫 8/2/4/1
set_base('tactician',      24, 24, 8, 0, move=2)               # 策士 6/6/2/0，Move 2
set_base('bow_soldier',    24, 8, 16, 0)                       # 弓手 6/2/4/0
set_base('light_cavalry',  32, 0, 16, 0)                       # 轻骑 8/0/4/0
set_base('heavy_cavalry',  40, 0, 20, 4)                       # 重骑 10/0/5/1
# 重骑击退保留（threshold 4 = 设计"移动≥4"）；MP 归零、无冲锋攻击加成（设计）

# —— 4 精英兵种（玩家专属）——
NEW_CLASSES = [
    dict(id='imperial_guard', name='大内近卫',
         base=dict(hp=40, mp=16, atk=20, df=4, move=3, range=1, technique=10),
         growth={}, range_pattern='diamond', effects=[]),                       # 10/4/5/1
    dict(id='white_strategist', name='白羽谋臣',
         base=dict(hp=24, mp=32, atk=12, df=0, move=3, range=2, technique=10),
         growth={}, range_pattern='diamond', effects=[]),                       # 6/8/3/0
    dict(id='shenji_camp', name='神机大营',
         base=dict(hp=32, mp=16, atk=20, df=4, move=3, range=2, technique=12),
         growth={}, range_pattern='hollow_diamond', effects=[]),               # 8/4/5/1
    dict(id='yulin_heavy_cavalry', name='羽林重骑',
         base=dict(hp=40, mp=16, atk=20, df=8, move=4, range=1, technique=9),
         growth={}, range_pattern='diamond',
         effects=[dict(func='knockback', distance=1.0, threshold=4.0)]),       # 10/4/5/2
]
for nc in NEW_CLASSES:
    if 'df' in nc['base']:
        nc['base']['def'] = nc['base'].pop('df')
    if nc['id'] in by_id:
        by_id[nc['id']].update(copy.deepcopy(nc))
    else:
        classes.append(copy.deepcopy(nc))
save(f'{ROOT}/data/classes.json', classes, indent=1)

# ---------- 2. characters.json ----------
chars_doc = load(f'{ROOT}/data/characters.json')
chars = chars_doc['characters']
cby = {c['id']: c for c in chars}

def set_char(cid, skills=None, talents=None, name=None, notes=None, keep_growth=True):
    c = cby[cid]
    if skills is not None: c['skills'] = skills
    if talents is not None: c['talents'] = talents
    if name is not None: c['name'] = name
    if notes is not None: c['notes'] = notes
    return c

# MP 回复公式 = max(1, ceil(max_mp×10%)) + mp_regen被动；按设计"1或2/回合"(×4) 反推被动值
# 剑卫MP16→2+2=4 | 重盾MP16→2+2 | 枪MP8→1+3 | 策MP24→3+5=8 | 弓MP8→1+3 | 近卫16→+2 | 谋MP32→4+4=8 | 神机16→+2 | 羽林16→+2
set_char('chr_sword_warden', skills=['emergency_supply', 'mp_regen_2'], talents={},
         notes='框架兵种（设计.xlsx v6）：剑卫，无兵种效果，携带紧急补给')
set_char('chr_heavy_guard', skills=['emergency_supply', 'mp_regen_2'], talents={'guard': 1.0},
         notes='框架兵种（设计.xlsx v6）：重盾，菱形2格内承伤（每回合1次，默认规则页裁定）')
set_char('chr_lancer', skills=['emergency_supply', 'mp_regen_3'], talents={'cavalry_hunter': 1.0},
         notes='框架兵种（设计.xlsx v6）：枪卫，十字2格（含相邻），攻击骑兵 Atk+8')
set_char('chr_tactician_fire', skills=['fire_plan', 'supply_pack', 'huge_wave', 'mp_regen_5'],
         talents={'arcane_insight': 1.0}, name='策士',
         notes='框架兵种（设计.xlsx v6）：策士，攻击与技能无视防御；火计/补给/巨浪')
set_char('chr_bow_soldier', skills=['charged_shot', 'mp_regen_3'], talents={},
         notes='框架兵种（设计.xlsx v6）：弓手，镂空菱形2格，蓄力一击')
set_char('chr_light_cavalry', skills=[], talents={'light_charge': 1.0},
         notes='框架兵种（设计.xlsx v6）：轻骑，移动≥4 攻击+4（侧袭调参），无技能')
set_char('chr_heavy_cavalry', skills=[], talents={},
         notes='框架兵种（设计.xlsx v6）：重骑，移动≥4 击退1格，无攻击加成、无技能')

NEW_CHARS = [
    dict(id='chr_imperial_guard', name='大内近卫', class_='imperial_guard',
         skills=['emergency_supply', 'displacement', 'mp_regen_2'], talents={},
         portrait='Character_07',
         notes='玩家专属精英（设计.xlsx v6）：大内近卫，移形换位+紧急补给'),
    dict(id='chr_white_strategist', name='白羽谋臣', class_='white_strategist',
         skills=['fire_plan', 'supply_pack', 'huge_wave', 'sinister_scheme', 'mp_regen_4'],
         talents={'arcane_insight': 1.0}, portrait='Character_39',
         notes='玩家专属精英（设计.xlsx v6）：白羽谋臣，四术+恶计，无视防御'),
    dict(id='chr_shenji_camp', name='神机大营', class_='shenji_camp',
         skills=['charged_shot', 'arrow_rain', 'mp_regen_2'], talents={},
         portrait='Character_40',
         notes='玩家专属精英（设计.xlsx v6）：神机大营，蓄力一击+箭雨(碎甲)'),
    dict(id='chr_yulin_heavy_cavalry', name='羽林重骑', class_='yulin_heavy_cavalry',
         skills=['breakthrough_dash', 'mp_regen_2'], talents={},
         portrait='Character_44',
         notes='玩家专属精英（设计.xlsx v6）：羽林重骑，突破(贯穿突刺)+击退'),
]
for nc in NEW_CHARS:
    entry = dict(id=nc['id'], name=nc['name'], **{'class': nc['class_']}, level=1.0,
                 team_default='player', portrait=nc['portrait'], sprite='',
                 growth=dict(active='', lines=[]), talents=nc['talents'],
                 skills=nc['skills'], notes=nc['notes'])
    if nc['id'] in cby:
        cby[nc['id']].update(entry)
    else:
        chars.append(entry)
save(f'{ROOT}/data/characters.json', chars_doc, indent=1)

# ---------- 3. skills.json ----------
skills = load(f'{ROOT}/ability-db/skills.json')
sby = {s['id']: s for s in skills}

def touch(s):
    s['updatedAt'] = NOW
    return s

# —— 更新既有三技（火计/巨浪/箭雨 同名同 id，按框架重定义）——
fire = touch(sby['fire_plan'])
fire['params'].update(dict(mp_cost=16.0, cooldown=0.0, range=2.0))      # 设计耗4 ×4
fire['description'] = '对目标造成【攻击+12】点伤害（策士系无视防御；单体技能触发反击）'
fire['gameplay']['effects'] = [dict(func='damage', atk_scale=1.0, power=12.0)]

wave = touch(sby['huge_wave'])
wave['params'].update(dict(mp_cost=16.0, cooldown=0.0))
wave['description'] = '对面向3×3范围所有单位造成【攻击-4】点伤害并击退1格（不分敌我）'
wave['gameplay']['effects'] = [
    dict(func='aoe_damage', area='line_wide', area_size=3.0, atk_scale=1.0, power=-4.0, friendly_fire=True),
    dict(func='knockback', distance=1.0),
]

rain = touch(sby['arrow_rain'])
rain['params'].update(dict(mp_cost=16.0, cooldown=0.0, target='cell_empty'))  # 空格释放
rain['description'] = '选择射程内空格，对菱形1格内所有单位造成【攻击-8】点伤害并施加【碎甲】1回合（不分敌我）'
rain['gameplay']['effects'] = [
    dict(func='aoe_damage', area='diamond', area_size=1.0, atk_scale=1.0, power=-8.0, friendly_fire=True),
    dict(func='apply_buff', buff='sunder_armor', to='aoe_victims'),
]

# —— 新增六技 + 四被动 ——
NEW_SKILLS = [
    dict(id='emergency_supply', name='紧急补给', category='辅助', rarity='普通', status='enabled', icon='🧪',
         description='消耗自身全部 MP，恢复等量 HP',
         params=dict(target='self', range=1.0, cooldown=0.0, mp_cost=0.0, consume_all_mp=True),
         gameplay=dict(type='active', effects=[dict(func='heal', flat_from_caster='mp_spent')])),
    dict(id='supply_pack', name='补给', category='支援', rarity='普通', status='enabled', icon='💚',
         description='恢复友方【攻击+8】点生命',
         params=dict(target='unit_ally', range=1.0, cooldown=0.0, mp_cost=16.0),
         gameplay=dict(type='active', effects=[dict(func='heal', atk_scale=1.0, power=8.0)])),
    dict(id='sinister_scheme', name='恶计', category='法术', rarity='稀有', status='enabled', icon='🕸️',
         description='目标获得【虚弱】1回合（攻击-4）',
         params=dict(target='unit_enemy', range=3.0, cooldown=0.0, mp_cost=16.0),
         gameplay=dict(type='active', effects=[dict(func='apply_buff', buff='wither', to='target')])),
    dict(id='charged_shot', name='蓄力一击', category='攻击', rarity='普通', status='enabled', icon='🏹',
         description='对射程内敌方造成【24-防御】点伤害（镂空射程；单体技能触发反击）',
         params=dict(target='unit_enemy', range=2.0, cooldown=0.0, mp_cost=8.0),
         gameplay=dict(type='active', effects=[dict(func='damage', atk_scale=0.0, power=24.0)])),
    dict(id='displacement', name='移形换位', category='辅助', rarity='稀有', status='enabled', icon='🔀',
         description='与菱形2格内任一单位（不分敌我）交换位置，自身恢复8点HP',
         params=dict(target='unit_any', range=2.0, cooldown=0.0, mp_cost=16.0),
         gameplay=dict(type='active', effects=[dict(func='swap', power=8.0)])),
    dict(id='breakthrough_dash', name='突破', category='攻击', rarity='稀有', status='enabled', icon='⚔️',
         description='沿面向突刺5格：穿越的所有单位受到【攻击-4】点伤害（不分敌我），停在最后空格',
         params=dict(target='self', range=1.0, cooldown=0.0, mp_cost=16.0),
         gameplay=dict(type='active', effects=[dict(func='dash_strike', reach=5.0, atk_scale=1.0, power=-4.0)])),
]
for ns in NEW_SKILLS:
    ns['tags'] = []
    ns['createdAt'] = NOW
    ns['updatedAt'] = NOW
    if ns['id'] in sby:
        sby[ns['id']].update(copy.deepcopy(ns))
    else:
        skills.append(ns)
for val in (2, 3, 4, 5):
    sid = f'mp_regen_{val}'
    if sid not in sby:
        skills.append(dict(id=sid, name=f'法力恢复+{val}', category='辅助', rarity='', status='enabled', icon='🔷',
                           description=f'每回合 MP 回复 +{val}（被动）',
                           params={}, tags=['被动'],
                           gameplay=dict(type='passive', effects=[dict(kind='mp_regen', value=float(val))]),
                           createdAt=NOW, updatedAt=NOW))
save(f'{ROOT}/ability-db/skills.json', skills, indent=2, sort=True)

# ---------- 4. talents.json ----------
talents = load(f'{ROOT}/ability-db/talents.json')
tby = {t['id']: t for t in talents}
if 'arcane_insight' not in tby:
    talents.append(dict(id='arcane_insight', name='无视防御', category='攻击', rarity='稀有', status='enabled',
                        icon='👁️', description='攻击或使用技能时无视目标防御（地貌防御照算）',
                        params={}, tags=['被动'], gameplay=dict(type='ignore_def'),
                        createdAt=NOW, updatedAt=NOW))
ch = tby['cavalry_hunter']
ch['params'].update(dict(bonus=0.0, cavalry_bonus=8.0))     # 设计：攻击骑兵 Atk+2 → ×4=8；无反击加成
ids = ch['gameplay'].setdefault('cavalry_ids', [])
if 'yulin_heavy_cavalry' not in ids:
    ids.append('yulin_heavy_cavalry')
ch['updatedAt'] = NOW
lc = tby['light_charge']
lc['params'].update(dict(threshold=4.0, bonus=4.0))        # 设计：移动≥4 攻击+1 → ×4=4
lc['updatedAt'] = NOW
save(f'{ROOT}/ability-db/talents.json', talents, indent=2, sort=True)

# ---------- 5. buffs.json ----------
buffs = load(f'{ROOT}/ability-db/buffs.json')
bby = {b['id']: b for b in buffs}
if 'sunder_armor' not in bby:
    buffs.append(dict(id='sunder_armor', name='碎甲', category='减益', rarity='', status='enabled', icon='🔻',
                      description='防御-4（Def 允许为负，受到伤害增加）',
                      params=dict(duration=1.0, stack='replace', debuff=True), tags=[],
                      gameplay=dict(modifiers=[dict(stat='def', op='add', value=-4.0)]),
                      createdAt=NOW, updatedAt=NOW))
w = bby['wither']
w['params'].update(dict(duration=1.0))                     # 设计：虚弱1回合
w['gameplay']['modifiers'] = [dict(stat='atk', op='add', value=-4.0)]  # 设计 Atk-1 → ×4
w['updatedAt'] = NOW
save(f'{ROOT}/ability-db/buffs.json', buffs, indent=2, sort=True)

print('OK: classes=%d characters=%d skills=%d talents=%d buffs=%d' %
      (len(classes), len(chars), len(skills), len(talents), len(buffs)))
