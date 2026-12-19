extends RefCounted

const TITLE := "Yosuga no Sora (ヨスガノソラ)"
const MOBILE_DISPLAY := "缘之空"
const PLAYER := "res://engines/entis_gls/profiles/yosuga_hosted_player.gd"
const SCRIPT := "yosuga.csx"
const NOA_MEMBERS := ["data1.noa", "data2.noa", "sound.noa", "voice.noa",
	"system/frame.noa", "system/option.noa", "system/title.noa", "system/system.noa", "system.noa"]


static func select_root(path: String) -> String:
	var base := path.rstrip("/")
	# Do not broaden a SAF grant. On desktop, selecting the script's
	# system directory keeps its sibling resources visible to the engine.
	if not UrgalResourcePath.is_saf(base) and base.get_file() == "system" \
			and FileAccess.file_exists(UrgalResourcePath.child(base, SCRIPT)):
		return base.get_base_dir()
	return base


static func find_script(root: String) -> String:
	for relative: String in ["system/" + SCRIPT, SCRIPT]:
		var path := UrgalResourcePath.child(root, relative)
		if not path.is_empty() and FileAccess.file_exists(path):
			return path
	return ""


static func matches_mobile(path: String) -> bool:
	return FileAccess.file_exists(UrgalResourcePath.child(path, NOA_MEMBERS[0])) or not find_script(path).is_empty()
