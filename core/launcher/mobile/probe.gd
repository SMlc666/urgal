extends RefCounted
## Bounded, read-only checks before replacing a grant. Keep archive and
## script details out of the UI except where they help locate a missing file.

static func inspect_folder(path: String, importer: Variant) -> Dictionary:
	var hy := FileAccess.file_exists(UrgalResourcePath.child(path, "Script.pak")) \
		or FileAccess.file_exists(UrgalResourcePath.child(path, "SR.pak"))
	var entis := FileAccess.file_exists(UrgalResourcePath.child(path, "data1.noa")) \
		or FileAccess.file_exists(UrgalResourcePath.child(path, "system/yosuga.csx")) \
		or FileAccess.file_exists(UrgalResourcePath.child(path, "yosuga.csx"))
	if hy and entis:
		return _failure("这个文件夹中有多款游戏。请单独选择其中一款游戏的目录。")
	if entis:
		var reason: String = importer.validate_root(path)
		return {"ok": true, "title": "缘之空"} if reason.is_empty() else _failure(reason)
	if not hy:
		return _failure("没有找到支持的游戏。请确认文件已解压，并选择包含 Script.pak 或 data1.noa 的文件夹。")
	for pair in SrTitleProfile.new().get_archive_mounts():
		var name: String = pair[1]
		var file := FileAccess.open(UrgalResourcePath.child(path, name), FileAccess.READ)
		if file == null:
			return _failure("无法读取 %s。请检查游戏是否完整，并重新选择文件夹。" % name)
		var length := file.get_length()
		if length < 64 or file.get_buffer(6).get_string_from_ascii() != "HyPack" or file.get_16() not in [3, 0x300]:
			return _failure("文件格式不匹配：%s。请选择完整的原版游戏目录。" % name)
		var offset := 16 + file.get_32()
		var count := file.get_32()
		if count < 1 or count > 1000000 or offset + count * 48 > length:
			return _failure("文件不完整：%s。请先解压全部文件。" % name)
		file.seek(length - 1)
		if file.get_position() != length - 1 or file.get_buffer(1).size() != 1:
			return _failure("无法跳转读取 %s，请先将游戏保存到本机存储。" % name)
		file.seek(0)
		if file.get_buffer(6).get_string_from_ascii() != "HyPack":
			return _failure("无法重新读取 %s，请先将游戏保存到本机存储。" % name)
		file.close()
	if SrTitleProfile.mobile_forms(path).is_empty():
		return _failure("未找到可用的 SR.exe 界面资源，请选择完整的游戏目录。")
	return {"ok": true, "title": "交响乐之雨"}


static func _failure(reason: String) -> Dictionary:
	return {"ok": false, "reason": reason}
