# -*- coding: utf-8 -*-
"""对照实验：镜像 4v4 后手优势来源分析"""
import random
from collections import Counter
import battle_sim as bs

def battle_variant(teamA, teamB, rng, mode='normal', max_rounds=60):
    """mode: normal(整队回合) / interleave(全单位混洗) / nocounter / swapspawn"""
    bs.Unit._uid = 0
    b = bs.Board()
    xa, xb = (2, 11)
    if mode == 'swapspawn': xa, xb = 11, 2
    ysA = [2 + i*3 for i in range(len(teamA))]
    ysB = [2 + i*3 for i in range(len(teamB))]
    for nm, y in zip(teamA, ysA): b.add(nm, 0, (xa, y))
    for nm, y in zip(teamB, ysB): b.add(nm, 1, (xb, y))
    orig_mc = bs.maybe_counter
    if mode == 'nocounter':
        bs.maybe_counter = lambda *a, **k: None
    try:
        for r in range(1, max_rounds+1):
            if mode == 'interleave':
                units = [u for u in b.units if u.alive]
                rng.shuffle(units)
            else:
                units = [u for u in b.units if u.alive and u.team == 0] + \
                        [u for u in b.units if u.alive and u.team == 1]
            for u in units:
                if not u.alive: continue
                bs.unit_turn(b, u, rng, [])
                a, e = b.alive(0), b.alive(1)
                if not a or not e:
                    return (0 if a else 1), r
        return -1, max_rounds
    finally:
        bs.maybe_counter = orig_mc

def run(mode, games=100):
    res = Counter()
    for g in range(games):
        rng = random.Random(777+g)
        w, r = battle_variant(['剑卫','重盾','枪卫','弓手'],
                              ['剑卫','重盾','枪卫','弓手'], rng, mode)
        res[w] += 1
    print(f"{mode:<14} team0胜 {res[0]:3d}  team1胜 {res[1]:3d}  平 {res[-1]}")

print("镜像 4v4 对照（team0 每回合先动）：")
run('normal')       # 基准：整队回合制
run('swapspawn')    # 出生点互换：排除地图不对称
run('nocounter')    # 关闭反击：检验反击的放大作用
run('interleave')   # 全单位混洗激活：检验行动顺序解药
