class_name AssetProbe
extends RefCounted
## 贴图存在性判定唯一出口（2026-12-05）：编辑器与导出版语义分流。
##
## 背景（导出版踩坑实录）：导出包内被导入资源（png/jpg/ttf…）只带 .import 重映射、
## 不打包源文件，FileAccess.file_exists 对 res://assets/*.png 恒 false；
## "FileAccess + ResourceLoader 双探"在导出版会把全部贴图误判缺失（按钮/角色丢失根因）。
##
## 判定口径：
## - 编辑器内：FileAccess 真实探盘 AND ResourceLoader 可加载（台账 #14：ResourceLoader
##   内存缓存对已删文件仍报存在，必须双探才可靠）；
## - 导出版：ResourceLoader 单探（重映射即存在性，且运行时文件不会变动）。
##
## 新增贴图/资源存在性判定一律经本类，禁止散装 FileAccess.file_exists 裸探贴图路径
## （run-game --check 第 10 条守护；JSON/存档等非导入资源不受此限，仍可 FileAccess 直探）。
static func asset_exists(path: String) -> bool:
	if OS.has_feature("editor"):
		return FileAccess.file_exists(path) and ResourceLoader.exists(path)
	return ResourceLoader.exists(path)
