class_name UrgalMobileCoverCache
extends RefCounted

## Offline-first local cover extraction, manual image import, WebP normalization,
## transactional unique cache paths, and safe cache cleanup under user://urgal_covers/.

const DEFAULT_CACHE_DIR := "user://urgal_covers"
const MAX_INPUT_BYTES := 16 * 1024 * 1024 # 16 MiB
const MAX_DECODED_PIXELS := 16 * 1024 * 1024 # 16 MP (e.g. 4096x4096)
const MAX_DIMENSION := 512
const MIN_DIMENSION := 24
const WEBP_QUALITY := 0.85

# Ordered by preference when scanning a game directory (case-insensitive).
const PREFERRED_NAMES := [
	"cover.webp",
	"cover.png",
	"cover.jpg",
	"cover.jpeg",
	"cover.bmp",
	"folder.webp",
	"folder.png",
	"folder.jpg",
	"folder.jpeg",
	"poster.webp",
	"poster.png",
	"poster.jpg",
	"banner.webp",
	"banner.png",
	"banner.jpg",
	"start.bmp",
	"start.png",
	"start.jpg",
	"title.png",
	"title.jpg",
	"title.bmp",
	"icon.png",
	"icon.ico",
	"game.ico",
]

const IMAGE_EXTENSIONS := [".webp", ".png", ".jpg", ".jpeg", ".bmp", ".ico"]

static var _seq := 0


static func cache_path_for_uri(uri: String, cache_dir := DEFAULT_CACHE_DIR, unique := true) -> String:
	var base := cache_dir.rstrip("/")
	var digest := uri.sha256_text().substr(0, 24)
	if not unique:
		return "%s/%s.webp" % [base, digest]
	_seq += 1
	return "%s/%s_%d_%d.webp" % [base, digest, Time.get_ticks_usec(), _seq]


static func ensure_cache_dir(cache_dir := DEFAULT_CACHE_DIR) -> bool:
	var global_dir := ProjectSettings.globalize_path(cache_dir.rstrip("/"))
	return DirAccess.make_dir_recursive_absolute(global_dir) == OK


static func decode_image_bytes(bytes: PackedByteArray, filename_hint := "") -> Image:
	if bytes.is_empty() or bytes.size() > MAX_INPUT_BYTES:
		return null
	var img := Image.new()
	# PNG signature: 89 50 4E 47 0D 0A 1A 0A
	if bytes.size() >= 8 and bytes[0] == 0x89 and bytes[1] == 0x50 and bytes[2] == 0x4E and bytes[3] == 0x47:
		return img if img.load_png_from_buffer(bytes) == OK else null
	# JPEG signature: FF D8 FF
	if bytes.size() >= 3 and bytes[0] == 0xFF and bytes[1] == 0xD8 and bytes[2] == 0xFF:
		return img if img.load_jpg_from_buffer(bytes) == OK else null
	# WebP signature: RIFF....WEBP
	if bytes.size() >= 12 and bytes[0] == 0x52 and bytes[1] == 0x49 and bytes[2] == 0x46 and bytes[3] == 0x46 \
			and bytes[8] == 0x57 and bytes[9] == 0x45 and bytes[10] == 0x42 and bytes[11] == 0x50:
		return img if img.load_webp_from_buffer(bytes) == OK else null
	# BMP signature: BM
	if bytes.size() >= 2 and bytes[0] == 0x42 and bytes[1] == 0x4D:
		return img if img.load_bmp_from_buffer(bytes) == OK else null
	# ICO signature: 00 00 01 00 — extract largest PNG-encoded frame if present
	if bytes.size() >= 22 and bytes[0] == 0x00 and bytes[1] == 0x00 and bytes[2] == 0x01 and bytes[3] == 0x00:
		var ico_img := _decode_ico_png_frame(bytes)
		if ico_img != null:
			return ico_img
	# Fallback by hint extension
	var lower := filename_hint.to_lower()
	if lower.ends_with(".png") and img.load_png_from_buffer(bytes) == OK:
		return img
	if (lower.ends_with(".jpg") or lower.ends_with(".jpeg")) and img.load_jpg_from_buffer(bytes) == OK:
		return img
	if lower.ends_with(".webp") and img.load_webp_from_buffer(bytes) == OK:
		return img
	if lower.ends_with(".bmp") and img.load_bmp_from_buffer(bytes) == OK:
		return img
	if lower.ends_with(".tga") and img.load_tga_from_buffer(bytes) == OK:
		return img
	return null


static func _decode_ico_png_frame(bytes: PackedByteArray) -> Image:
	var count := int(bytes[4]) | (int(bytes[5]) << 8)
	if count <= 0 or count > 64 or bytes.size() < 6 + count * 16:
		return null
	var best_img: Image = null
	var best_area := -1
	for i in count:
		var off := 6 + i * 16
		var size_bytes := int(bytes[off + 8]) | (int(bytes[off + 9]) << 8) | (int(bytes[off + 10]) << 16) | (int(bytes[off + 11]) << 24)
		var data_off := int(bytes[off + 12]) | (int(bytes[off + 13]) << 8) | (int(bytes[off + 14]) << 16) | (int(bytes[off + 15]) << 24)
		if size_bytes < 8 or data_off < 6 + count * 16 or data_off + size_bytes > bytes.size():
			continue
		if bytes[data_off] == 0x89 and bytes[data_off + 1] == 0x50 and bytes[data_off + 2] == 0x4E and bytes[data_off + 3] == 0x47:
			var slice := bytes.slice(data_off, data_off + size_bytes)
			var img := Image.new()
			if img.load_png_from_buffer(slice) == OK:
				var area := img.get_width() * img.get_height()
				if area > best_area:
					best_area = area
					best_img = img
	return best_img


static func save_normalized_cover(
	uri: String,
	image: Image,
	cache_dir := DEFAULT_CACHE_DIR,
	max_dim := MAX_DIMENSION
) -> Dictionary:
	if uri.is_empty():
		return {"ok": false, "error": "游戏标识为空，无法保存封面。", "path": ""}
	if image == null or image.is_empty():
		return {"ok": false, "error": "图片内容无效，无法解析。", "path": ""}
	var w := image.get_width()
	var h := image.get_height()
	if w < MIN_DIMENSION or h < MIN_DIMENSION:
		return {"ok": false, "error": "图片分辨率过小（%dx%d），请选择清晰封面。" % [w, h], "path": ""}
	if w * h > MAX_DECODED_PIXELS:
		return {"ok": false, "error": "图片像素尺寸过大（%dx%d），超出安全限制。" % [w, h], "path": ""}

	if not ensure_cache_dir(cache_dir):
		return {"ok": false, "error": "无法创建封面缓存目录。", "path": ""}

	var work := image.duplicate() as Image
	if work == null:
		return {"ok": false, "error": "无法复制图片数据。", "path": ""}
	if work.is_compressed():
		work.decompress()
	if w > max_dim or h > max_dim:
		var scale := float(max_dim) / float(maxi(w, h))
		var nw := maxi(1, int(round(float(w) * scale)))
		var nh := maxi(1, int(round(float(h) * scale)))
		work.resize(nw, nh, Image.INTERPOLATE_LANCZOS)

	var webp_bytes := work.save_webp_to_buffer(false, WEBP_QUALITY)
	if webp_bytes.is_empty():
		return {"ok": false, "error": "WebP 封面压缩失败。", "path": ""}

	# Always allocate a fresh unique cache file so replacing an existing cover
	# never overwrites the previous file before the store commits.
	var target := cache_path_for_uri(uri, cache_dir, true)
	var temp := target + ".new"
	var f := FileAccess.open(temp, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "error": "无法写入封面缓存文件。", "path": ""}
	f.store_buffer(webp_bytes)
	f.flush()
	f.close()

	var global_temp := ProjectSettings.globalize_path(temp)
	var global_target := ProjectSettings.globalize_path(target)
	if DirAccess.rename_absolute(global_temp, global_target) != OK:
		DirAccess.remove_absolute(global_temp)
		return {"ok": false, "error": "无法提交封面缓存文件。", "path": ""}

	return {
		"ok": true,
		"error": "",
		"path": target,
		"width": work.get_width(),
		"height": work.get_height(),
		"bytes": webp_bytes.size(),
	}


static func import_cover_bytes(
	uri: String,
	bytes: PackedByteArray,
	filename_hint := "",
	cache_dir := DEFAULT_CACHE_DIR
) -> Dictionary:
	if bytes.is_empty():
		return {"ok": false, "error": "封面图片为空。", "path": ""}
	if bytes.size() > MAX_INPUT_BYTES:
		return {"ok": false, "error": "图片文件超过 16 MB 限制。", "path": ""}
	var img := decode_image_bytes(bytes, filename_hint)
	if img == null:
		return {"ok": false, "error": "不支持或已损坏的图片格式（支持 PNG / JPG / WebP / BMP）。", "path": ""}
	return save_normalized_cover(uri, img, cache_dir)


static func import_cover_file(
	uri: String,
	src_path: String,
	cache_dir := DEFAULT_CACHE_DIR
) -> Dictionary:
	if src_path.is_empty():
		return {"ok": false, "error": "未选择图片文件。", "path": ""}
	var f := FileAccess.open(src_path, FileAccess.READ)
	if f == null:
		return {"ok": false, "error": "无法读取所选图片文件。", "path": ""}
	var length := f.get_length()
	if length <= 0:
		f.close()
		return {"ok": false, "error": "所选图片文件为空。", "path": ""}
	if length > MAX_INPUT_BYTES:
		f.close()
		return {"ok": false, "error": "图片文件超过 16 MB 限制。", "path": ""}
	var bytes := f.get_buffer(length)
	f.close()
	return import_cover_bytes(uri, bytes, src_path.get_file(), cache_dir)


static func extract_local_cover(
	uri: String,
	game_root: String,
	cache_dir := DEFAULT_CACHE_DIR
) -> Dictionary:
	if uri.is_empty() or game_root.is_empty():
		return {"ok": false, "error": "游戏目录无效，无法提取本地封面。", "path": "", "matched_file": ""}
	var candidates := discover_local_candidates(game_root)
	if candidates.is_empty():
		return {"ok": false, "error": "游戏根目录未发现可用的本地封面图片（如 cover.png / Start.bmp）。", "path": "", "matched_file": ""}

	for rel_name: String in candidates:
		var full := _join_path(game_root, rel_name)
		var res := import_cover_file(uri, full, cache_dir)
		if bool(res.get("ok", false)):
			res["matched_file"] = rel_name
			return res
	return {"ok": false, "error": "已扫描到候选图片，但均无法解码或分辨率过小。", "path": "", "matched_file": ""}


static func discover_local_candidates(game_root: String) -> PackedStringArray:
	var ordered := PackedStringArray()
	var seen := {}
	if game_root.is_empty():
		return ordered

	var listed_by_lower := {}
	var extra_images := PackedStringArray()
	var dir := DirAccess.open(game_root)
	if dir != null:
		dir.list_dir_begin()
		while true:
			var name := dir.get_next()
			if name.is_empty():
				break
			if dir.current_is_dir() or name.begins_with("."):
				continue
			var lower := name.to_lower()
			listed_by_lower[lower] = name
			if _has_image_ext(lower):
				extra_images.append(name)
		dir.list_dir_end()

	# 1. Preferred names first (either matched from directory listing or probed directly)
	for pref: String in PREFERRED_NAMES:
		if listed_by_lower.has(pref):
			var actual := String(listed_by_lower[pref])
			if not seen.has(actual):
				seen[actual] = true
				ordered.append(actual)
		elif dir == null:
			var probed := _join_path(game_root, pref)
			if not probed.is_empty() and FileAccess.file_exists(probed) and not seen.has(pref):
				seen[pref] = true
				ordered.append(pref)

	# 2. Remaining root-level image files sorted deterministically
	var sorted_extras := Array(extra_images)
	sorted_extras.sort()
	for extra_var: Variant in sorted_extras:
		var extra := String(extra_var)
		if not seen.has(extra):
			seen[extra] = true
			ordered.append(extra)
	return ordered


static func load_cover_texture(cover_path: String) -> ImageTexture:
	if cover_path.is_empty() or not FileAccess.file_exists(cover_path):
		return null
	var bytes := FileAccess.get_file_as_bytes(cover_path)
	if bytes.is_empty():
		return null
	var img := decode_image_bytes(bytes, cover_path.get_file())
	if img == null or img.is_empty():
		return null
	return ImageTexture.create_from_image(img)


static func remove_cover(cover_path: String, cache_dir := DEFAULT_CACHE_DIR) -> bool:
	if cover_path.is_empty():
		return true
	var norm_dir := ProjectSettings.globalize_path(cache_dir.rstrip("/"))
	var norm_file := ProjectSettings.globalize_path(cover_path)
	# Safety guardrail: only delete files inside the dedicated cover cache directory.
	if not norm_file.begins_with(norm_dir + "/"):
		return false
	if not FileAccess.file_exists(cover_path):
		return true
	return DirAccess.remove_absolute(norm_file) == OK


static func _has_image_ext(lower_name: String) -> bool:
	for ext: String in IMAGE_EXTENSIONS:
		if lower_name.ends_with(ext):
			return true
	return false


static func _join_path(base: String, child: String) -> String:
	if UrgalResourcePath.is_tree(base):
		return UrgalResourcePath.child(base, child)
	return base.rstrip("/") + "/" + child.lstrip("/")
