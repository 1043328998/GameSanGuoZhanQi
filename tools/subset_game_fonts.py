# -*- coding: utf-8 -*-
"""三款像素字体子集化：扫描项目实际用字，裁到 assets/fonts/subset/。

用法：python tools/subset_game_fonts.py
输入：assets/fonts/{ZhengGeDianHei-16,QiuYeYuanTi-16,FusionPixel-12}.ttf
输出：assets/fonts/subset/ 同名文件（覆盖写）。

字符清单口径与 tools/optimize_assets_step1_fonts.py 保持一致：
data/ + ability-db/ 全部 JSON，scripts/ + scenes/ 的 gd/tscn/cfg 中文字面量，
再加标点/数字/ASCII/大写数字必补集。
"""
import json
import os
import re
import sys

from fontTools import subset

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FONT_DIR = os.path.join(ROOT, "assets", "fonts")
OUT_DIR = os.path.join(FONT_DIR, "subset")

SOURCES = {
    "ZhengGeDianHei-16.ttf": "正格点黑 16",
    "QiuYeYuanTi-16.ttf": "秋叶圆体 16",
    "FusionPixel-12.ttf": "缝合像素字体 12",
}


def collect_chars() -> str:
    chars: set[str] = set()

    def feed(text: str) -> None:
        for ch in str(text):
            if ord(ch) >= 32:
                chars.add(ch)

    def walk(obj) -> None:
        if isinstance(obj, dict):
            for v in obj.values():
                walk(v)
        elif isinstance(obj, list):
            for v in obj:
                walk(v)
        else:
            feed(obj)

    for d in ("data", "ability-db"):
        for root, _, files in os.walk(os.path.join(ROOT, d)):
            for f in files:
                if f.lower().endswith(".json"):
                    try:
                        with open(os.path.join(root, f), encoding="utf-8") as fh:
                            walk(json.load(fh))
                    except Exception as e:
                        print("跳过无法解析的 JSON:", f, e)

    cn_re = re.compile(r"[\u4e00-\u9fff\u3000-\u303f\uff00-\uffef]")
    for d in ("scripts", "scenes"):
        for root, _, files in os.walk(os.path.join(ROOT, d)):
            for f in files:
                if f.endswith((".gd", ".tscn", ".cfg")):
                    try:
                        with open(os.path.join(root, f), encoding="utf-8", errors="ignore") as fh:
                            for m in cn_re.findall(fh.read()):
                                chars.add(m)
                    except Exception:
                        pass

    extra = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
    extra += "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~ "
    extra += "　，。、；：？！“”‘’（）《》〈〉【】〔〕—…·～￥％※→←↑↓★☆"
    extra += "壹贰叁肆伍陆柒捌玖拾佰仟万亿零〇"
    for ch in extra:
        chars.add(ch)

    return "".join(sorted(chars))


def main() -> int:
    text = collect_chars()
    print(f"字符清单: {len(text)} 个字符")
    os.makedirs(OUT_DIR, exist_ok=True)

    opts = subset.Options()
    opts.name_IDs = ["*"]
    opts.name_legacy = True
    opts.name_languages = ["*"]
    opts.layout_features = ["*"]
    opts.notdef_outline = True
    opts.recalc_bounds = True
    opts.drop_tables += ["FFTM"]

    failed = 0
    for name, label in SOURCES.items():
        src = os.path.join(FONT_DIR, name)
        if not os.path.isfile(src):
            print(f"[SKIP] {label}: 源文件不存在 {src}")
            failed += 1
            continue
        out = os.path.join(OUT_DIR, name)
        before = os.path.getsize(src)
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
        print(f"{label}: {before/1048576:.2f} MB -> {after/1024:.0f} KB ({after/before*100:.1f}%)")

    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
