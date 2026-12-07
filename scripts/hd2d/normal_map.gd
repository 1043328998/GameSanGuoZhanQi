class_name NormalMap
extends RefCounted
## 法线图命名契约的唯一实现（注入 / 生成 / 校验三处共用此纯函数）。
## 规则（镜像 1:1，纯字符串变换，运行时零查表）：
##   assets/<类别>/<相对路径>/<文件名>.<ext>
##     → assets/normals/<类别>/<相对路径>/<文件名>_normal.png
## 例：
##   res://assets/maps/Map0003.jpg  → res://assets/normals/maps/Map0003_normal.png
##   res://assets/tiles/plain_2.png → res:///assets/normals/tiles/plain_2_normal.png
##   res://assets/characters/sword_warden/idle_down.png
##     → res://assets/normals/characters/sword_warden/idle_down_normal.png
## 依据：《HD2D底层设计.md》§二。禁止在别处重写此规则（口径漂移红线）。

const ASSETS_ROOT := "res://assets/"
const NORMALS_ROOT := "res://assets/normals/"


## 源图路径 → 法线图路径；非 assets 下路径返回空串（调用方据此跳过）
static func path_for(src: String) -> String:
	if not src.begins_with(ASSETS_ROOT):
		return ""
	var rel: String = src.substr(ASSETS_ROOT.length())
	# 已经是法线图则原样返回，防二次变换
	if rel.begins_with("normals/"):
		return src
	var no_ext: String = rel
	var dot: int = rel.rfind(".")
	if dot > 0:
		no_ext = rel.substr(0, dot)
	return NORMALS_ROOT + no_ext + "_normal.png"


## 法线图路径 → 源图路径（校验层反查用；无法反推返回空串）
static func source_for(normal: String) -> String:
	if not normal.begins_with(NORMALS_ROOT) or not normal.ends_with("_normal.png"):
		return ""
	var rel: String = normal.substr(NORMALS_ROOT.length())
	var stem: String = rel.substr(0, rel.length() - "_normal.png".length())
	# 源图扩展名未知（jpg/png），交给调用方按 AssetProbe 探测；此处优先 png
	return ASSETS_ROOT + stem + ".png"
