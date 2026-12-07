# 一次性：修复 run_game.py 第 10 条检查中被 heredoc 转义污染的正则行
path = r'D:\game-01\tools\run_game.py'
lines = open(path, encoding='utf-8').read().splitlines(keepends=True)
fixed = False
for i, l in enumerate(lines):
    if 're.escape(var)' in l:
        indent = ' ' * 16
        lines[i] = (
            indent + 'if re.search(r"\\bvar\\s+" + re.escape(var) + r"\\b", prev_code) and \\\n'
            + indent + '        any(t in prev_code for t in tex_lits):\n'
        )
        fixed = True
        break
assert fixed, '未找到目标行'
open(path, 'w', encoding='utf-8', newline='').write(''.join(lines))
print('fixed')
