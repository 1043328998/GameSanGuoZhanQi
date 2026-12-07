class_name PixelDamageNumber
extends Node2D
## 像素伤害数字（2026-12-05 自绘版，替代 pixelfx ui/damage-number 实现运行时解耦）：
## 沿用原特效的动画手感（ported 物理：上抛 → 落地压扁弹跳 2 次 → 渐隐升起），
## 仅绘制数字本体（命中点火花由全局受击 hit-spark 特效承担，不重复）。
## 字形：3×5 像素字体（0-9 / - / +），放大 3× 绘制；闪光白 → 红字深描边。

const GLYPHS := {
	"0": "###|#.#|#.#|#.#|###",
	"1": ".#.|##.|.#.|.#.|###",
	"2": "##.|..#|.#.|#..|###",
	"3": "##.|..#|.#.|..#|##.",
	"4": "#.#|#.#|###|..#|..#",
	"5": "###|#..|##.|..#|##.",
	"6": ".##|#..|###|#.#|###",
	"7": "###|..#|.#.|.#.|.#.",
	"8": "###|#.#|###|#.#|###",
	"9": "###|#.#|###|..#|##.",
	"-": "...|...|###|...|...",
	"+": "...|.#.|###|.#.|...",
}

const DIGIT_SCALE := 3
const LAND := -8.0
const FADE := 0.84
const DURATION := 1.05
const BODY := Color("#d42a2e")
const EDGE := Color("#8c1420")
const FLASH := Color.WHITE

var text := "-27"
var t := 0.0
var n := {"x": 0.0, "y": LAND, "vx": 34.0, "vy": -175.0, "sq": 0.0, "hops": 0}


func setup(value: String) -> void:
	text = value


func _process(delta: float) -> void:
	t += delta
	if n.hops < 2:
		n.vy += 900.0 * delta
		n.vx -= n.vx * 2.0 * delta
		n.x += n.vx * delta
		n.y += n.vy * delta
		if n.y >= LAND and n.vy > 0.0:
			n.y = LAND
			n.sq = 1.0
			n.hops += 1
			n.vy = -n.vy * 0.36 if n.hops < 2 else 0.0
	n.sq = maxf(0.0, n.sq - delta / 0.09)
	if t >= DURATION:
		queue_free()
		return
	queue_redraw()


func _draw() -> void:
	var out := maxf(0.0, (t - FADE) / (DURATION - FADE))
	var alpha := 1.0 - out
	var sx := DIGIT_SCALE * 1.0
	var sy := DIGIT_SCALE * 1.0
	if n.sq > 0.0:  # 落地压扁
		sx *= 1.0 + 0.18 * n.sq
		sy *= 1.0 - 0.2 * n.sq
	elif n.hops < 2 and absf(n.vy) > 120.0:  # 高速拉伸
		sx *= 0.92
		sy *= 1.1
	# 整体弹出：前 0.1s 从 1.6× 回弹到 1×
	var punch := 1.0 + 0.6 * exp(-t * 18.0)
	sx *= punch
	sy *= punch
	var w := _word_width() * sx
	var x0: float = n.x - w / 2.0
	var y0: float = n.y - 5.0 * sy - 6.0 * out * out  # 渐隐时升起
	var flash := t < 0.045
	var cx := x0
	for ch in text:
		var g: Variant = GLYPHS.get(ch)
		if g != null:
			_draw_glyph(String(g), cx, y0, sx, sy, flash, alpha)
			cx += (3 + 1) * sx
		else:
			cx += 2.0 * sx


func _word_width() -> float:
	var w := 0.0
	for ch in text:
		w += (3 + 1) * DIGIT_SCALE if GLYPHS.has(ch) else 2.0 * DIGIT_SCALE
	return maxf(0.0, w - 1.0 * DIGIT_SCALE)


func _draw_glyph(g: String, x0: float, y0: float, sx: float, sy: float, flash: bool, alpha: float) -> void:
	var rows := g.split("|")
	for j in rows.size():
		var row := rows[j]
		for i in row.length():
			if row[i] != "#":
				continue
			var c := FLASH if flash else BODY
			_draw_px(x0 + i * sx, y0 + j * sy, sx, sy, c, alpha)
	# 深色下描边（数字底部一行，非闪光时）：只在字形底行有笔画的列上画——
	# 否则 "-" / "+" 底部空行会多出一条悬空横线（"-1" 看似 "=1" 的元凶）
	if not flash:
		for i in 3:
			if rows[4][i] == "#":
				_draw_px(x0 + i * sx, y0 + 4 * sy + sy * 0.4, sx, sy * 0.6, EDGE, alpha * 0.9)


func _draw_px(x: float, y: float, w: float, h: float, c: Color, alpha: float) -> void:
	var col := c
	col.a = alpha
	draw_rect(Rect2(x, y, w + 0.5, h + 0.5), col)
