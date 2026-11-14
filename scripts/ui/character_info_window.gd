class_name CharacterInfoWindow
extends Node
## 角色信息抽屉（2026-11-02 定版：character_info_drawer.png 整幅底板横条抽屉）：
## 逻辑上是一个界面——选中/点击单位整体升起，点空地/取消选中整体收起，绑定唯一 info_unit，
## 白框归属统一在本类管理。底板 = 用户整合图（5504×3072，有效画面 5412×1556，比例 3.48:1），
## 窗口尺寸按图等比定 DRAWER_W × DRAWER_H，不再二次缩放/拉伸；三区与槽位一律按图实测百分比锚定：
##   左区 0.0000~0.3291 │ 中区 0.3433~0.6157 │ 右区 0.6384~1.0000（相对窗口宽，整高）
## 槽位分配（用户口径）：
##   左区 = InfoDrawer          （头像/名称/职业/等级/装备×3 预留）
##   中区 = CharacterStatusPanel （五维+移动力 6 槽/天赋圆环+描述/Buff 信息栏底槽）
##   右区 = SkillPanel          （主动技能/被动的 minimap_frame 图标阵）
## 构建：win = CharacterInfoWindow.new(); win.main = main; win.icon_db = icon_db
##       win.build(popup_layer)；win.open(u) / close_window() / refresh(u)

const DRAWER_W := 1800.0       # 抽屉总宽（1080p 屏幕像素）
const DRAWER_H := 519.4        # 抽屉总高 = DRAWER_W × 1564/5420，与整合图（裁边后）等比
const BOTTOM_MARGIN := 13.0    # 底边距（与原底部抽屉同口径）
# 三区横向范围（相对窗口宽的锚定比例，读自整合图立柱位置）
const REGION_BASE := Vector2(0.0000, 0.3295)    # 左区
const REGION_ATTR := Vector2(0.3435, 0.6155)    # 中区
const REGION_SKILL := Vector2(0.6380, 1.0000)   # 右区
# 底板内容边距（木框实测 ≈30px 显示，防内容压框）
const PAD_DRAWER := Vector4(34, 26, 34, 34)


var main: Main
var icon_db: IconDB

var window: Panel                     # 根：抽屉横条，整幅底板 stylebox（Panel 不做子控件布局，锚点由子控件自理）
var drawer: InfoDrawer                # 左区内容
var char_panel: CharacterStatusPanel  # 中区内容
var skill_panel: SkillPanel           # 右区内容
var info_unit: Unit = null


func build(parent: CanvasLayer) -> void:
	window = Panel.new()
	window.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	window.custom_minimum_size = Vector2(DRAWER_W, DRAWER_H)
	window.offset_left = -DRAWER_W / 2.0
	window.offset_right = DRAWER_W / 2.0
	window.offset_top = -DRAWER_H - BOTTOM_MARGIN
	window.offset_bottom = -BOTTOM_MARGIN
	# 整幅底板：整合图按文件存在性直取，不裁切不 9-patch（内容边距手工给定）
	window.add_theme_stylebox_override("panel",
		UITheme.chrome_panel_style("character_info_drawer", PAD_DRAWER))
	UITheme.apply_chrome(window)
	window.visible = false
	window.mouse_filter = Control.MOUSE_FILTER_STOP   # 抽屉区域点击不透给棋盘（点空地收起走 main 出口）
	parent.add_child(window)

	# 三区：按整合图立柱位置锚定的透明容器（不再均分拉伸比）
	var base_region := _make_region(REGION_BASE)
	drawer = InfoDrawer.new()
	drawer.main = main
	drawer.icon_db = icon_db
	drawer.build(base_region)

	var attr_region := _make_region(REGION_ATTR)
	char_panel = CharacterStatusPanel.new()
	char_panel.main = main
	char_panel.tr = main.text_db
	char_panel.icon_db = icon_db
	char_panel.build(attr_region)

	var skill_region := _make_region(REGION_SKILL)
	skill_panel = SkillPanel.new()
	skill_panel.main = main
	skill_panel.icon_db = icon_db
	skill_panel.build(skill_region)


# ---------------- 门面：抽屉整体开关 / 刷新（HUD 与 main 的全部出口） ----------------

## 升起抽屉并绑定单位（查看/选中/外部调用点共用）：清白框转移 + 三区内容填充 + 点亮当前单位
func open(u: Unit) -> void:
	if u == null or not is_instance_valid(u):
		return
	if info_unit != null and is_instance_valid(info_unit) and info_unit != u:
		info_unit.set_info_highlighted(false)
	info_unit = u
	window.visible = true
	drawer.update_info_panel(u)
	char_panel.open_unit(u)
	skill_panel.open_unit(u)
	u.set_info_highlighted(true)


## 收起抽屉：清白框 + 隐藏（点空地/取消选中时 main 各出口调用）
func close_window() -> void:
	if info_unit != null and is_instance_valid(info_unit):
		info_unit.set_info_highlighted(false)
	info_unit = null
	char_panel.close_panel()
	skill_panel.close_panel()
	window.visible = false


## 抽屉升起中且正显示该单位 → 三区同刷（HP 变化/行动完毕/面板出口统一走这里）
func refresh(u: Unit) -> void:
	if u == null or not is_instance_valid(u):
		return
	if info_unit != u or not window.visible:
		return
	drawer.update_info_panel(u)
	char_panel.open_unit(u)
	skill_panel.open_unit(u)


# ---------------- 内部 ----------------

## 三区容器：透明 Control，锚定到窗口的指定横向范围（整高），底板归窗口根
func _make_region(xrange: Vector2) -> Control:
	var region := Control.new()
	region.set_anchors_preset(Control.PRESET_FULL_RECT)
	region.anchor_left = xrange.x
	region.anchor_right = xrange.y
	region.mouse_filter = Control.MOUSE_FILTER_IGNORE
	window.add_child(region)
	return region
