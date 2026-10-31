# -*- coding: utf-8 -*-
"""兵种字母档 -> 数值换算 + 节奏模拟验证
设计目标:
  1. 纯减法伤害: dmg = max(0, atk - def - 地形加成), 无保底
  2. 唯一打不动组合: 攻击F vs 防御S+++
  3. 同级(B攻 vs B防) 2-3 刀死; 坦克多扛 1-2 刀
"""
import csv, json, os

# ---- 字母档 -> 点数 (B=0, 整档1点, 带+的0.5点) ----
PTS = {'F':-4,'E':-3,'E+':-2.5,'D':-2,'D+':-1.5,'C':-1,'C+':-0.5,'B':0,
       'B+':0.5,'A':1,'A+':1.5,'S':2,'S+':2.5,'S++':3,'S+++':3.5}

# ---- 换算表 (翻倍取整, 方便程序用整数) ----
# 攻击: B=19, 整档±2 (+档±1);  F=11, S+++=26
# 防御: B=4,  整档±2, 下限0;    F=0,  S+++=11
# 生命: B=38, 整档±4 (+档±2);   F=22, S+++=52
# MP:   B=8,  整档±2 (+档±1)
# 技巧: B=7,  整档±1 (+档±0.5) —— 沿用现有暴击公式 5+(技巧差)*2
# 技巧: B=14, 整档±2 (+档±1), 全整数; 对应现有暴击公式建议 CRIT_PER_DIFF 由2改1
CONV = {
    'hp':  lambda g: 38 + 4 * PTS[g],
    'mp':  lambda g: 8  + 2 * PTS[g],
    'atk': lambda g: 19 + 2 * PTS[g],
    'def': lambda g: max(0, 4 + 2 * PTS[g]),
    'tec': lambda g: 14 + 2 * PTS[g],
}

# ---- 16 兵种 (来自 兵种职业设定.xlsx; HP/MP/攻击/防御/技巧) ----
CLASSES = [
    ('轻步兵',   'B','B','B','B','B'),   ('重盾兵', 'S','C','B','S','C'),
    ('剑卫',     'A','B','A','B','B'),   ('武术家', 'C+','A','A','D+','A'),
    ('枪兵',     'A+','C+','B+','B+','B'),
    ('弓兵',     'D','B','S','D','S'),   ('长弓兵', 'B','B+','A','B','B+'),
    ('弓骑兵',   'B+','B','B+','B','B+'),('投石机', 'C+','C+','S','C','A+'),
    ('谋士',     'C','S','A','C','C'),   ('策士',   'C+','S+','A+','C','C+'),
    ('咒师',     'B','S++','B','B','D'), ('医师',   'B','S','A','B','C'),
    ('轻骑兵',   'B','C','A','C','B'),   ('掠袭骑兵','B','C','A+','C','B+'),
    ('重骑兵',   'S','E+','A+','A','C'),
]

def build():
    out = {}
    for name, hp, mp, atk, dfn, tec in CLASSES:
        out[name] = {k: CONV[k](g) for k, g in
                     zip(['hp','mp','atk','def','tec'], [hp, mp, atk, dfn, tec])}
    return out

def hits_to_kill(a, d):
    """a 打 d: 无暴击/能力/地形, 纯减法(四舍五入)"""
    dmg = max(0, round(a['atk'] - d['def']))
    return (999 if dmg == 0 else -(-d['hp'] // dmg)), dmg   # ceil

def crit_pct(a, d):
    return max(0, min(50, 5 + (a['tec'] - d['tec']) * 2))

def main():
    C = build()
    print('=== 换算后数值表 ===')
    hdr = f"{'兵种':<6}{'HP':>4}{'MP':>4}{'攻击':>5}{'防御':>5}{'技巧':>6}"
    print(hdr)
    for n, s in C.items():
        print(f"{n:<6}{s['hp']:>4.0f}{s['mp']:>4.0f}{s['atk']:>5.0f}{s['def']:>5.0f}{s['tec']:>6.1f}")

    names = list(C)
    mat, zero_pairs = [], []
    for an in names:
        row = []
        for dn in names:
            h, dmg = hits_to_kill(C[an], C[dn])
            row.append(h)
            if dmg == 0:
                zero_pairs.append((an, dn))
        mat.append(row)
    print('\n=== 击杀刀数矩阵 (行=攻方, 列=守方, 999=打不动) ===')
    print(f"{'':<5}" + ''.join(f'{n[:2]:>4}' for n in names))
    for i, n in enumerate(names):
        print(f"{n:<5}" + ''.join(f'{v:>4}' for v in mat[i]))

    print('\n=== 打不动组合(现有16兵种内) ===', zero_pairs if zero_pairs else '无')

    print('\n=== 关键目标校验 ===')
    checks = []
    base, _ = hits_to_kill(C['轻步兵'], C['轻步兵'])
    checks.append(('基准 B攻vsB防 2-3刀', base, 2 <= base <= 3))
    for tank, ref in [('重盾兵','轻步兵'), ('重骑兵','轻骑兵')]:
        h, _ = hits_to_kill(C[ref], C[tank])
        checks.append((f'{tank} 被同级基准打(应多扛1-2刀)', h, 3 <= h <= 5))
    for squish in ['武术家','弓兵','投石机']:
        h, _ = hits_to_kill(C['轻步兵'], C[squish])
        checks.append((f'{squish} 被B攻打(脆皮1-3刀)', h, 1 <= h <= 3))
    h, _ = hits_to_kill(C['弓兵'], C['重盾兵'])
    checks.append(('弓兵(S攻)打重盾兵(反制验证)', h, 2 <= h <= 4))
    h, dmg = hits_to_kill(C['掠袭骑兵'], C['轻步兵'])  # 未含机动增伤
    checks.append(('掠袭骑兵冲锋+3打轻步兵(不应一刀秒)', h, h >= 2))
    for label, v, ok in checks:
        print(f"{'✓' if ok else '✗'} {label}: {v}")

    print('\n=== 暴击率抽查(现有公式) ===')
    for a, d in [('弓兵','重盾兵'), ('武术家','重盾兵'), ('咒师','剑卫')]:
        print(f'{a} 打 {d}: 暴击率 {crit_pct(C[a], C[d])}%')

    print('\n=== 回合数估算 ===')
    print('镜像对砍(互有反击): 死一个约需', base, '回合(双方各掉1刀/回合)')
    print('远程无伤白嫖(无反击): 死一个约需', base, '回合')
    print('集火2打1: 约', -(-base // 2), '回合')
    print('假设8v8、每回合前线4组交火 -> 每回合约 4/%.1f ≈ %.1f 个阵亡' % (base, 4/base))
    print('全灭8人约需 %.1f 回合(不含技能/暴击/治疗, 实际更快)' % (8 * base / 4))

    os.makedirs(r'D:\game-01\docs\兵种数值模拟', exist_ok=True)
    with open(r'D:\game-01\docs\兵种数值模拟\hits_to_kill.csv', 'w', newline='', encoding='utf-8-sig') as f:
        w = csv.writer(f); w.writerow(['攻\\守'] + names)
        for i, n in enumerate(names):
            w.writerow([n] + mat[i])
    with open(r'D:\game-01\docs\兵种数值模拟\classes_converted.json', 'w', encoding='utf-8') as f:
        json.dump(C, f, ensure_ascii=False, indent=1)
    print('\n输出: docs/兵种数值模拟/hits_to_kill.csv, classes_converted.json')

if __name__ == '__main__':
    main()
