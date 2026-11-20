# -*- coding: utf-8 -*-
"""
战术数值框架战斗模拟器 v1
规则实现（对齐 设计.xlsx 默认规则页）：
- 伤害 = Atk - Def；Def > Atk 时 0 伤害；Def 可为负（受到伤害增加）
- 反击：受到攻击或单体技能伤害后（范围技能除外），若存活且攻击者在自身攻击范围内，进行反击（不触发再反击）
- 行动：每回合攻击与技能互斥；移动可在攻击/技能前进行
- MP 回合开始恢复；状态（碎甲/虚弱）在该角色行动结束后清除
- 击退：撞单位/边界则停在最后合法格；重盾承伤：挡单体（攻击+单体技能）不挡范围，
  用重盾自身 Def 结算、可反击、不挡击退、每回合 1 次、仅在实际伤害 > 0 时触发（本模拟采用的裁定）
"""
import random
from collections import deque

# ---------------- 射程形状 ----------------
def md(a, b): return abs(a[0]-b[0]) + abs(a[1]-b[1])

def in_range(shape, src, tgt):
    d = md(src, tgt)
    if d == 0: return False
    dx, dy = abs(src[0]-tgt[0]), abs(src[1]-tgt[1])
    if shape == 'diamond1': return d == 1
    if shape == 'diamond2': return d <= 2
    if shape == 'diamond3': return d <= 3
    if shape == 'hollow2': return d == 2
    if shape == 'cross2':  return d <= 2 and (dx == 0 or dy == 0)
    raise ValueError(shape)

def cells_in_diamond(center, r):
    return [(center[0]+i, center[1]+j)
            for i in range(-r, r+1) for j in range(-r, r+1)
            if abs(i)+abs(j) <= r]

def cells_in_shape(shape, center, exclude_self=True):
    if shape == 'diamond1': cells = cells_in_diamond(center, 1)
    elif shape == 'diamond2': cells = cells_in_diamond(center, 2)
    elif shape == 'diamond3': cells = cells_in_diamond(center, 3)
    elif shape == 'hollow2': cells = [c for c in cells_in_diamond(center, 2) if md(c, center) == 2]
    elif shape == 'cross2':
        cells = [(center[0]+i, center[1]) for i in (-2,-1,1,2)] + \
                [(center[0], center[1]+j) for j in (-2,-1,1,2)]
    else: raise ValueError(shape)
    return [c for c in cells if not (exclude_self and c == center)]

# ---------------- 单位 ----------------
BASE = {
 '剑卫':   dict(hp=8,  mp=4, atk=4, df=1, move=3, regen=1, range='diamond1', skills=['emergency']),
 '重盾':   dict(hp=8,  mp=4, atk=3, df=2, move=3, regen=1, range='diamond1', skills=['emergency'], guard=True),
 '枪卫':   dict(hp=8,  mp=2, atk=4, df=1, move=3, regen=1, range='cross2',   skills=['emergency'], anticav=2),
 '策士':   dict(hp=6,  mp=6, atk=2, df=0, move=2, regen=2, range='diamond2', skills=['fire','supply','wave'], ignore_def=True),
 '弓手':   dict(hp=6,  mp=2, atk=4, df=0, move=3, regen=1, range='hollow2',  skills=['focus']),
 '轻骑':   dict(hp=8,  mp=0, atk=4, df=0, move=5, regen=0, range='diamond1', skills=[], cav='light'),
 '重骑':   dict(hp=10, mp=0, atk=5, df=1, move=4, regen=0, range='diamond1', skills=[], cav='heavy', knockback=True),
 '大内近卫': dict(hp=10, mp=4, atk=5, df=1, move=3, regen=1, range='diamond1', skills=['emergency','shift']),
 '白羽谋臣': dict(hp=6,  mp=8, atk=3, df=0, move=3, regen=2, range='diamond2', skills=['fire','supply','wave','scheme'], ignore_def=True),
 '神机大营': dict(hp=8,  mp=4, atk=5, df=1, move=3, regen=1, range='hollow2',  skills=['focus','rain']),
 '羽林重骑': dict(hp=10, mp=4, atk=5, df=2, move=4, regen=1, range='diamond1', skills=['breach'], cav='heavy', knockback=True),
}

SKILLS = {
 'emergency': dict(mp='all', kind='heal_self'),
 'fire':   dict(mp=4, kind='single', shape='diamond2', target='enemy'),
 'supply': dict(mp=4, kind='heal_other', shape='diamond1', target='ally'),
 'wave':   dict(mp=4, kind='aoe_wave'),
 'shift':  dict(mp=4, kind='shift', shape='diamond2', target='any'),
 'rain':   dict(mp=4, kind='aoe_rain'),
 'scheme': dict(mp=4, kind='single_nodmg', shape='diamond3', target='enemy', status='weak'),
 'breach': dict(mp=4, kind='breach'),
 'focus':  dict(mp=2, kind='single', shape='hollow2', target='enemy', fixed=6),
}

class Unit:
    _uid = 0
    def __init__(self, name, team, pos):
        s = BASE[name]
        self.uid = Unit._uid; Unit._uid += 1
        self.name, self.team, self.pos = name, team, pos
        self.hp, self.max_hp = s['hp'], s['hp']
        self.mp, self.max_mp = s['mp'], s['mp']
        self.atk, self.df = s['atk'], s['df']
        self.move, self.regen = s['move'], s['regen']
        self.range = s['range']
        self.skills = s['skills']
        self.guard = s.get('guard', False)
        self.anticav = s.get('anticav', 0)
        self.ignore_def = s.get('ignore_def', False)
        self.cav = s.get('cav')
        self.knockback = s.get('knockback', False)
        self.shred = 0   # 碎甲
        self.weak = 0    # 虚弱
        self.moved = 0
        self.guard_used = False
        self.alive = True
        self.dmg_dealt = 0

    def atk_eff(self): return max(0, self.atk - self.weak)
    def def_eff(self): return self.df - self.shred

# ---------------- 棋盘 ----------------
class Board:
    def __init__(self, w=14, h=14):
        self.w, self.h = w, h
        self.units = []
    def add(self, name, team, pos):
        u = Unit(name, team, pos); self.units.append(u); return u
    def at(self, pos):
        for u in self.units:
            if u.alive and u.pos == pos: return u
        return None
    def alive(self, team=None):
        return [u for u in self.units if u.alive and (team is None or u.team == team)]
    def inside(self, p): return 0 <= p[0] < self.w and 0 <= p[1] < self.h
    def free(self, p): return self.inside(p) and self.at(p) is None
    def reachable(self, u):
        """BFS 可达格子（含原地），返回 {pos: 步数}"""
        seen = {u.pos: 0}
        q = deque([u.pos])
        while q:
            p = q.popleft()
            if seen[p] >= u.move: continue
            for dx, dy in ((1,0),(-1,0),(0,1),(0,-1)):
                np_ = (p[0]+dx, p[1]+dy)
                if np_ not in seen and self.free(np_) :
                    seen[np_] = seen[p] + 1
                    q.append(np_)
        return seen

# ---------------- 伤害结算 ----------------
def compute_damage(board, atk_u, tgt_u, base_atk=None, ignore=None, fixed=None):
    a = atk_u.atk_eff() if base_atk is None else base_atk
    if atk_u.team == tgt_u.team:  # 友伤也按攻击力算
        pass
    # 枪卫反骑 / 骑兵冲锋
    if atk_u.anticav and tgt_u.cav:
        a += atk_u.anticav
    if atk_u.cav and atk_u.moved >= 4:
        a += 1 if atk_u.cav == 'light' else 0
    if fixed is not None:
        d = fixed - (0 if (ignore if ignore is not None else atk_u.ignore_def) else tgt_u.def_eff())
    elif ignore if ignore is not None else atk_u.ignore_def:
        d = a
    else:
        d = a - tgt_u.def_eff()
    return max(0, d)

def try_intercept(board, victim, src_u, dmg_calc):
    """重盾承伤：victim 将受来自 src_u 的单体伤害。返回实际承伤者。"""
    if dmg_calc <= 0: return victim, dmg_calc
    for g in board.alive(victim.team):
        if g.guard and not g.guard_used and g is not victim and md(g.pos, victim.pos) <= 2:
            d = compute_damage(board, src_u, g)
            g.guard_used = True
            return g, d
    return victim, dmg_calc

def hurt(board, u, dmg, log, tag):
    u.hp -= dmg
    log.append(f"    {tag} → {u.name}#{u.uid} 受到 {dmg} 伤害，剩 {max(0,u.hp)} HP")
    if u.hp <= 0:
        u.alive = False
        log.append(f"    ☠ {u.name}#{u.uid} 阵亡")

def maybe_counter(board, victim, src_u, log):
    if not victim.alive or src_u is None: return
    if victim.team == src_u.team: return
    if not src_u.alive: return
    if in_range(victim.range, victim.pos, src_u.pos):
        d = compute_damage(board, victim, src_u)
        log.append(f"    ↩ {victim.name}#{victim.uid} 反击 {src_u.name}#{src_u.uid}")
        hurt(board, src_u, d, log, "反击")

def push_away(board, u, frm, log):
    dx = (u.pos[0] > frm[0]) - (u.pos[0] < frm[0])
    dy = (u.pos[1] > frm[1]) - (u.pos[1] < frm[1])
    if dx == 0 and dy == 0: return
    if abs(u.pos[0]-frm[0]) >= abs(u.pos[1]-frm[1]): step = (dx, 0)
    else: step = (0, dy)
    np_ = (u.pos[0]+step[0], u.pos[1]+step[1])
    if board.free(np_):
        u.pos = np_
        log.append(f"    → {u.name}#{u.uid} 被击退至 {np_}")
    else:
        log.append(f"    → {u.name}#{u.uid} 击退被阻挡，停在原地")

def do_attack(board, atk_u, tgt_u, log):
    d = compute_damage(board, atk_u, tgt_u)
    victim, d2 = try_intercept(board, tgt_u, atk_u, d)
    log.append(f"  {atk_u.name}#{atk_u.uid} 攻击 {tgt_u.name}#{tgt_u.uid}"
               + (f"（被 {victim.name} 承伤）" if victim is not tgt_u else ""))
    atk_u.dmg_dealt += d2
    kb = atk_u.knockback and atk_u.moved >= 4 and victim is tgt_u
    hurt(board, victim, d2, log, "攻击")
    if kb and tgt_u.alive: push_away(board, tgt_u, atk_u.pos, log)
    maybe_counter(board, victim, atk_u, log)

def do_skill(board, u, skill, tgt, log):
    S = SKILLS[skill]
    u.mp = 0 if S['mp'] == 'all' else u.mp - S['mp']
    log.append(f"  {u.name}#{u.uid} 使用【{skill}】")
    kind = S['kind']
    if kind == 'heal_other':
        h = u.atk_eff() + 2
        tgt.hp = min(tgt.max_hp, tgt.hp + h)
        log.append(f"    {tgt.name}#{tgt.uid} 恢复 {h} HP → {tgt.hp}")
    if kind == 'single':
        fixed = S.get('fixed')
        base = u.atk_eff() + 3 if skill == 'fire' else None
        d = compute_damage(board, u, tgt, base_atk=base, fixed=fixed)
        victim, d2 = try_intercept(board, tgt, u, d)
        u.dmg_dealt += d2
        log.append(f"    命中 {tgt.name}#{tgt.uid}" + (f"（被 {victim.name} 承伤）" if victim is not tgt else ""))
        hurt(board, victim, d2, log, "技能")
        maybe_counter(board, victim, u, log)
    if kind == 'single_nodmg':
        tgt.weak = 1
        log.append(f"    {tgt.name}#{tgt.uid} 获得【虚弱】")
    if kind == 'shift':
        u.pos, tgt.pos = tgt.pos, u.pos
        u.hp = min(u.max_hp, u.hp + 2)
        log.append(f"    与 {tgt.name}#{tgt.uid} 换位，自身恢复 2 HP")
    if kind == 'aoe_wave':
        base = u.atk_eff() - 1
        dx = (tgt[0] > u.pos[0]) - (tgt[0] < u.pos[0])
        dy = (tgt[1] > u.pos[1]) - (tgt[1] < u.pos[1])
        area = set()
        for k in (1,2,3):
            cx, cy = u.pos[0]+dx*k, u.pos[1]+dy*k
            if not board.inside((cx,cy)): break
            for j in (-1,0,1):
                cell = (cx, cy + j) if dx != 0 else (cx + j, cy)
                if board.inside(cell): area.add(cell)
        for t in list(board.alive()):
            if t.pos in area:
                d = compute_damage(board, u, t, base_atk=base)
                u.dmg_dealt += d
                log.append(f"    巨浪命中 {t.name}#{t.uid}")
                hurt(board, t, d, log, "巨浪")
                if t.alive: push_away(board, t, u.pos, log)
    if kind == 'aoe_rain':
        center = tgt
        base = u.atk_eff() - 2
        for c in cells_in_diamond(center, 1):
            t = board.at(c)
            if t is not None:
                d = compute_damage(board, u, t, base_atk=base)
                u.dmg_dealt += d
                t.shred = 1
                log.append(f"    箭雨命中 {t.name}#{t.uid}，施加【碎甲】")
                hurt(board, t, d, log, "箭雨")
    if kind == 'breach':
        dx = (tgt[0] > u.pos[0]) - (tgt[0] < u.pos[0])
        dy = (tgt[1] > u.pos[1]) - (tgt[1] < u.pos[1])
        base = u.atk_eff() - 1
        path = []
        cur = u.pos
        for _ in range(5):
            nxt = (cur[0]+dx, cur[1]+dy)
            if not board.inside(nxt) or not board.free(nxt): break
            path.append(nxt); cur = nxt
        for p in path:
            t = board.at(p)
            if t is not None:
                d = compute_damage(board, u, t, base_atk=base)
                u.dmg_dealt += d
                log.append(f"    突破命中 {t.name}#{t.uid}")
                hurt(board, t, d, log, "突破")
        if path: u.pos = path[-1]
        log.append(f"    {u.name}#{u.uid} 突进至 {u.pos}")

def do_emergency(board, u, log):
    cost = u.mp
    u.mp = 0
    u.hp = min(u.max_hp, u.hp + cost)
    log.append(f"  {u.name}#{u.uid} 使用【紧急补给】恢复 {cost} HP → {u.hp}")

# ---------------- AI ----------------
def enemies_of(board, u): return board.alive(1-u.team)
def allies_of(board, u): return [x for x in board.alive(u.team) if x is not u]

def best_attack_from(board, u, pos):
    """从 pos 攻击敌人的最优 (目标, 伤害, 是否击杀)"""
    best = None
    saved = u.pos; u.pos = pos
    for e in enemies_of(board, u):
        if in_range(u.range, pos, e.pos):
            d = compute_damage(board, u, e)
            kill = d >= e.hp
            score = (10000 if kill else 0) + d*10 - e.hp*0.1
            if best is None or score > best[0]:
                best = (score, e, d)
    u.pos = saved
    return best

def threat_at(board, u, pos):
    """下个敌方回合能打到 pos 的敌人数量（粗算 move+reach）"""
    reach = {'diamond1':1,'cross2':2,'diamond2':2,'hollow2':2,'diamond3':3}
    n = 0
    for e in enemies_of(board, u):
        r = reach[e.range]
        if md(e.pos, pos) <= e.move + r: n += 1
    return n

def choose_skill(board, u, log):
    if not u.skills or u.mp <= 0: return False
    name = u.name
    can = lambda s: s in u.skills and (SKILLS[s]['mp'] == 'all' or u.mp >= SKILLS[s]['mp'])

    # 策士/谋臣
    if can('fire'):
        best = None
        for e in enemies_of(board, u):
            if in_range('diamond2', u.pos, e.pos):
                d = compute_damage(board, u, e, base_atk=u.atk_eff()+3)
                score = (10000 if d >= e.hp else 0) + d*10
                if best is None or score > best[0]: best = (score, e)
        if best and best[0] >= 40:
            do_skill(board, u, 'fire', best[1], log); return True
    if can('wave'):
        for e in enemies_of(board, u):
            if md(e.pos, u.pos) <= 3:
                hits = sum(1 for t in board.alive() if t is not u and md(t.pos, u.pos) <= 3 and
                           (t.pos[0]-u.pos[0]) * (e.pos[0]-u.pos[0]) >= 0 and
                           (t.pos[1]-u.pos[1]) * (e.pos[1]-u.pos[1]) >= 0)
                if hits >= 2:
                    do_skill(board, u, 'wave', e.pos, log); return True
    if can('scheme'):
        for e in enemies_of(board, u):
            if e.atk >= 5 and in_range('diamond3', u.pos, e.pos):
                do_skill(board, u, 'scheme', e, log); return True
    if can('supply'):
        hurt_allies = [a for a in board.alive(u.team)
                       if in_range('diamond1', u.pos, a.pos) and a.max_hp - a.hp >= 5]
        no_atk = best_attack_from(board, u, u.pos) is None
        if hurt_allies and no_atk:
            do_skill(board, u, 'supply', max(hurt_allies, key=lambda a: a.max_hp-a.hp), log); return True
    # 弓手/神机大营
    if can('focus'):
        best = None
        for e in enemies_of(board, u):
            if in_range('hollow2', u.pos, e.pos):
                d = 6 - (0 if u.ignore_def else e.def_eff())
                d = max(0, d)
                score = (10000 if d >= e.hp else 0) + d*10
                if best is None or score > best[0]: best = (score, e)
        if best and (best[0] >= 10000 or best[0] >= 60):
            do_skill(board, u, 'focus', best[1], log); return True
    if can('rain'):
        bestcell, bestscore = None, 0
        for c in cells_in_shape('diamond2', u.pos):
            if not board.free(c): continue
            eh = ah = 0
            for cc in cells_in_diamond(c, 1):
                t = board.at(cc)
                if t is None: continue
                if t.team != u.team: eh += 1
                else: ah += 1
            sc = eh*2 - ah*3 + (1 if eh >= 2 else 0)
            if sc > bestscore: bestscore, bestcell = sc, c
        if bestcell and bestscore >= 2:
            do_skill(board, u, 'rain', bestcell, log); return True
    if can('breach'):
        bestdir, bestn = None, 0
        for dx, dy in ((1,0),(-1,0),(0,1),(0,-1)):
            n, cur = 0, u.pos
            for _ in range(5):
                nxt = (cur[0]+dx, cur[1]+dy)
                if not board.inside(nxt) or not board.free(nxt): break
                if board.at(nxt) is not None and board.at(nxt).team != u.team: n += 1
                cur = nxt
            if n > bestn: bestn, bestdir = n, (u.pos[0]+dx*3, u.pos[1]+dy*3)
        if bestn >= 2:
            do_skill(board, u, 'breach', bestdir, log); return True
    # 紧急补给（有击杀机会时绝不奶）
    if can('emergency') and u.hp <= max(2, u.max_hp * 0.35):
        ba = best_attack_from(board, u, u.pos)
        if ba is None or ba[0] < 10000:
            do_emergency(board, u, log); return True
    return False

def unit_turn(board, u, rng, log):
    if not u.alive: return
    u.mp = min(u.max_mp, u.mp + u.regen)
    u.moved = 0
    u.guard_used = False
    # 1. 技能
    if choose_skill(board, u, log):
        u.shred = 0; u.weak = 0
        return
    # 2. 移动 + 攻击
    reach = board.reachable(u)
    kite = u.range in ('hollow2', 'diamond2')  # 远程倾向拉开
    best = None
    for pos, steps in reach.items():
        ba = best_attack_from(board, u, pos)
        atk_score = ba[0] if ba else -50
        thr = threat_at(board, u, pos)
        score = atk_score - (2.0 if kite else 0.4) * thr * 10 - steps * 0.5
        if best is None or score > best[0]:
            best = (score, pos, ba, steps)
    if best and best[2] is not None:
        _, pos, ba, steps = best
        if pos != u.pos and board.free(pos):
            u.pos = pos; u.moved = steps
        elif pos == u.pos:
            u.moved = 0
        do_attack(board, u, ba[1], log)
    else:
        # 靠近最近敌人
        target = min(enemies_of(board, u), key=lambda e: md(e.pos, u.pos), default=None)
        if target:
            bestp, bestd = u.pos, md(u.pos, target.pos)
            for pos, steps in reach.items():
                d = min(md(pos, e.pos) for e in enemies_of(board, u))
                if d < bestd or (d == bestd and rng.random() < 0.3):
                    bestd, bestp = d, pos
            if bestp != u.pos and board.free(bestp):
                u.moved = reach[bestp]; u.pos = bestp
    u.shred = 0; u.weak = 0

# ---------------- 对局 ----------------
def battle(teamA, teamB, rng, max_rounds=60, log=None):
    """teamX: 单位名列表；返回 (胜方team或-1平局, 回合数)"""
    Unit._uid = 0
    b = Board()
    n = max(len(teamA), len(teamB))
    ysA = [2 + i*(10//max(1,len(teamA)-1)) if len(teamA)>1 else 6 for i in range(len(teamA))]
    ysB = [2 + i*(10//max(1,len(teamB)-1)) if len(teamB)>1 else 6 for i in range(len(teamB))]
    for nm, y in zip(teamA, ysA): b.add(nm, 0, (2, y))
    for nm, y in zip(teamB, ysB): b.add(nm, 1, (11, y))
    if log is not None: log.append(f"开局: A={teamA} vs B={teamB}")
    for r in range(1, max_rounds+1):
        for team in (0, 1):
            units = [u for u in b.units if u.alive and u.team == team]
            rng.shuffle(units)
            for u in units:
                if not u.alive: continue
                if log is not None: log.append(f"[回合{r} team{team}] {u.name}#{u.uid} HP{u.hp} MP{u.mp} @{u.pos}")
                unit_turn(b, u, rng, log if log is not None else [])
                a, e = b.alive(0), b.alive(1)
                if not a or not e:
                    winner = 0 if a else (1 if e else -1)
                    if log is not None:
                        log.append(f"== 战斗结束：Team{winner} 胜，共 {r} 回合；"
                                   f"A存活{len(a)} B存活{len(e)} ==")
                    return winner, r
    return -1, max_rounds

# ---------------- 场景 ----------------
def duel(name_a, name_b, games=40):
    wins = {0:0, 1:0, -1:0}
    rounds, hp_left = [], []
    for g in range(games):
        rng = random.Random(1000+g)
        w, r = battle([name_a],[name_b], rng)
        wins[w] += 1; rounds.append(r)
    wr = {0:0, 1:0, -1:0}
    rl = []
    for g in range(games):
        rng = random.Random(2000+g)
        w, r = battle([name_b],[name_a], rng)  # 换边：name_a 后手
        wr[0 if w==1 else (1 if w==0 else -1)] += 1; rl.append(r)
    import statistics as st
    return dict(a_first=(wins, st.mean(rounds)), a_second=(wr, st.mean(rl)))

def squad(ma, mb, games=100):
    from collections import Counter
    res, rnd = Counter(), []
    for g in range(games):
        rng = random.Random(3000+g)
        w, r = battle(ma, mb, rng)
        res[w] += 1; rnd.append(r)
    import statistics as st
    return res, st.mean(rnd)

if __name__ == '__main__':
    print("========== 场景 1：单挑（先手 vs 后手） ==========")
    pairs = [('剑卫','剑卫'), ('枪卫','轻骑'), ('枪卫','重骑'), ('轻骑','弓手'),
             ('重骑','策士'), ('大内近卫','剑卫'), ('羽林重骑','重骑'), ('弓手','策士')]
    print(f"{'对局':<12} {'先手胜率':<10} {'先手均回合':<10} {'后手胜率':<10} {'后手均回合'}")
    for a, b_ in pairs:
        r = duel(a, b_)
        f, s = r['a_first'], r['a_second']
        print(f"{a} vs {b_:<6} A先手 {f[0][0]/40:4.0%}  {f[1]:5.1f}     A后手 {s[0][0]/40:4.0%}  {s[1]:5.1f}")

    print("\n========== 场景 2：精英小队 vs 基础兵种 ==========")
    elites = ['大内近卫','白羽谋臣','神机大营','羽林重骑']
    squads_enemy = [
        ['剑卫','重盾','枪卫','弓手'],
        ['剑卫','重盾','枪卫','策士','弓手'],
        ['轻骑','重骑','剑卫','弓手'],
        ['剑卫','剑卫','重盾','枪卫','弓手'],
    ]
    for eb in squads_enemy:
        res, mr = squad(elites, eb, 100)
        print(f"精英4人 vs {eb}: 精英胜 {res[0]:3d}  敌方胜 {res[1]:3d}  平 {res[-1]:3d}  平均 {mr:.1f} 回合")

    print("\n========== 场景 3：镜像对局（平衡性基准） ==========")
    res, mr = squad(['剑卫','重盾','枪卫','弓手'], ['剑卫','重盾','枪卫','弓手'], 100)
    print(f"镜像 4v4: A胜 {res[0]} B胜 {res[1]} 平 {res[-1]} 平均 {mr:.1f} 回合")

    print("\n========== 样本战报（精英 vs 标准队） ==========")
    log = []
    rng = random.Random(42)
    battle(elites, ['剑卫','重盾','枪卫','策士','弓手'], rng, log=log)
    with open('sample_battle_log.txt', 'w', encoding='utf-8') as f:
        f.write('\n'.join(log))
    print(f"已写入 sample_battle_log.txt（{len(log)} 行）")
