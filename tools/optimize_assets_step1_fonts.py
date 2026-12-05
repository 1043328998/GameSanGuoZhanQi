# -*- coding: utf-8 -*-
"""字体子集化：扫描项目内所有游戏文本，收集字符清单，用 fonttools 裁剪两个 NotoSansSC 字体。
原字体已备份到 _backup/，本脚本直接改写 assets/fonts/*.ttf。"""
import json, os, re, sys
from fontTools import subset

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# 1. 收集字符
chars = set()
def feed(text):
    for ch in str(text):
        if ord(ch) >= 32:  # 跳过控制字符
            chars.add(ch)

def walk_json(obj):
    if isinstance(obj, dict):
        for v in obj.values(): walk_json(v)
    elif isinstance(obj, list):
        for v in obj: walk_json(v)
    else:
        feed(obj)

# data/ ability-db/ 全部 JSON（游戏文本主要来源）
for d in ("data", "ability-db"):
    for root, _, files in os.walk(os.path.join(ROOT, d)):
        for f in files:
            if f.lower().endswith(".json"):
                try:
                    walk_json(json.load(open(os.path.join(root, f), encoding="utf-8")))
                except Exception as e:
                    print("跳过无法解析的 JSON:", f, e)

# 脚本与场景里的中文字面量（UI 硬编码文案）
cn_re = re.compile(r'[\u4e00-\u9fff\u3000-\u303f\uff00-\uffef]')
for d in ("scripts", "scenes"):
    for root, _, files in os.walk(os.path.join(ROOT, d)):
        for f in files:
            if f.endswith((".gd", ".tscn", ".cfg")):
                try:
                    text = open(os.path.join(root, f), encoding="utf-8", errors="ignore").read()
                    for m in cn_re.findall(text):
                        chars.add(m)
                except Exception:
                    pass

# 必补集合：全角/半角标点、数字、常用符号、ASCII 可打印区
extra = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
extra += "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~ "
extra += "　，。、；：？！“”‘’（）《》〈〉【】〔〕—…·～￥％※→←↑↓★☆"
extra += "壹贰叁肆伍陆柒捌玖拾佰仟万亿零〇"
for ch in extra:
    chars.add(ch)

text = "".join(sorted(chars))
print(f"字符清单: {len(chars)} 个字符")

FONT_DIR = os.path.join(ROOT, "assets", "fonts")

# 2. 子集化（原文件被 Godot 编辑器占用无法改写，输出到 subset/ 子目录，稍后更新引用）
for name in ("NotoSansSC-Regular.ttf", "NotoSansSC-Bold.ttf"):
    src = os.path.join(FONT_DIR, name)
    out_dir = os.path.join(FONT_DIR, "subset")
    os.makedirs(out_dir, exist_ok=True)
    out = os.path.join(out_dir, name)
    before = os.path.getsize(src)
    opts = subset.Options()
    opts.name_IDs = ["*"]          # 保留字体名（版权/族名），避免 Godot 识别问题
    opts.name_legacy = True
    opts.name_languages = ["*"]
    opts.layout_features = ["*"]   # 保留全部 OpenType 特性（kerning 等）
    opts.notdef_outline = True
    opts.recalc_bounds = True
    opts.drop_tables += ["FFTM"]   # 去掉编辑器时间戳表
    font = subset.load_font(src, opts)
    ss = subset.Subsetter(opts)
    ss.populate(text=text)
    ss.subset(font)
    tmp = out + ".tmp"
    subset.save_font(font, tmp, opts)
    if os.path.exists(out):
        os.chmod(out, 0o666)
        os.remove(out)
    os.replace(tmp, out)
    after = os.path.getsize(out)
    print(f"{name}: {before/1048576:.1f} MB -> {after/1024:.0f} KB  ({after/before*100:.1f}%)")
