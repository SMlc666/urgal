class_name HyOriginalLayout
extends RefCounted

## SR runtime constants recovered from the original DFM and executable.
## Retains the AVG fallback geometry, native map initializer, save/gallery limits,
## music atlas data and rule-wipe masks. Authored form geometry comes from DFM;
## generated-only form descriptors belong to the test fixtures.

const SCREEN_W := 640
const SCREEN_H := 480

# --- TSubWinUnit (AVG Message Window, Choices, Novel Mode, Calendar/Clock) ---
const MES_WIN_POS := Vector2i(50, 322)
const MES_BACK_RES := "SR/MesBack"
const MES_FRAME_RES := "SR/MesFrame"
const MES_RAIN_POS := Vector2i(50, 442)
const MES_RAIN_RES := "SR/MesRain"
const MES_TEXT_RECT := Rect2i(60, 336, 520, 92)
const MES_FONT_SIZE := 20
const MES_LINE_HEIGHT := 23

# Buttons inside MesFrame (absolute screen coords = MesWin + Offset)
const MES_LOOK_BTN := {"id": "hide", "res": "SR/MesHide", "x": 575, "y": 329, "w": 17, "h": 17, "blocks": 4}
const MES_AUTO_BTN := {"id": "auto", "res": "SR/MesAuto", "x": 575, "y": 393, "w": 17, "h": 17, "blocks": 7}
const MES_SKIP_BTN := {"id": "skip", "res": "SR/MesSkip", "x": 575, "y": 418, "w": 17, "h": 17, "blocks": 7}
const MES_WAIT_SPR := {"res": "SR/MesWait", "x": 612, "y": 452, "w": 20, "h": 20, "blocks": 7, "anime_wait": 3}

# NovelWin (full-screen prologue/monologue mode)
const NOVEL_TEXT_RECT := Rect2i(60, 48, 520, 380)
const NOVEL_WAIT_POS := Vector2i(560, 408)

# SelWin (Choice window)
const SEL_WIN_POS := Vector2i(50, 180)
const SEL_WIN_RES := "SR/SelWindow"
const SEL_CUR_RES := "SR/SelCursor"
const SEL_TEXT_RECT := Rect2i(60, 194, 520, 92)
const SEL_ROW_HEIGHT := 24 # 433224: cursor offset 14 + index * 24
const SEL_ROW_INK_HEIGHT := 20 # 43359C excludes four-pixel row gaps

# DateWin (top-left) & TimeWin (top-right)
const DATE_MONTH1_POS := Vector2i(0, 1)
const DATE_MONTH2_POS := Vector2i(16, 1)
const DATE_SLASH_POS  := Vector2i(32, 0)
const DATE_DAY1_POS   := Vector2i(41, 1)
const DATE_DAY2_POS   := Vector2i(57, 1)
const DATE_WEEK_POS   := Vector2i(1, 26)
const TIME_HOUR1_POS  := Vector2i(560, 0)
const TIME_HOUR2_POS  := Vector2i(576, 0)
const TIME_COLON_POS  := Vector2i(595, 2)
const TIME_MIN1_POS   := Vector2i(603, 0)
const TIME_MIN2_POS   := Vector2i(619, 0)

# SR.exe 43E66C, ASCII table 57DC24. Atlas order is NOT keyboard order.
# The punctuation tiles show shifted symbols; the chart also accepts unshifted ASCII.
const MUSIC_QWERTY_ROWS: PackedStringArray = ["asdfjkl;gh", "qweruiopty", "zxcvm,./bn"]
const MUSIC_ALPHABET_TILE_W := 27
const MUSIC_ALPHABET_TILE_H := 23
const MUSIC_NOTE_TILE_W := 27
const MUSIC_NOTE_TILE_H := 66
# 4416D9 / 441761: pitch and note pattern depend on the alphabet column only.
const MUSIC_NOTE_Y: PackedInt32Array = [86, 75, 65, 54, 66, 55, 45, 34, 54, 66]
const MUSIC_NOTE_PATTERN: PackedInt32Array = [0, 1, 2, 3, 8, 7, 6, 5, 3, 8]

# --- 17 Original Rule-Wipe Masks (script_engine.c:4757-4853) ---
const FADE_MASKS: PackedStringArray = [
	"SR/FadeMask00_BlindR",
	"SR/FadeMask01_BlindL",
	"SR/FadeMask02_LucasR",
	"SR/FadeMask03_LucasL",
	"SR/FadeMask04_Circle",
	"SR/FadeMask05_CircleR",
	"SR/FadeMask06_Clock",
	"SR/FadeMask07_Swirl",
	"SR/FadeMask08_Crystal",
	"SR/FadeMask09_StripesB",
	"SR/FadeMask10_StripesN",
	"SR/FadeMask11_Star",
	"SR/FadeMask12_Radiation",
	"SR/FadeMask13_RadiationR",
	"SR/FadeMask14_Windmill",
	"SR/FadeMask15_Naruto",
	"SR/FadeMask16_Noise",
]


static func get_fade_mask_path(transition_id: int) -> String:
	if transition_id >= 0 and transition_id < FADE_MASKS.size():
		return FADE_MASKS[transition_id]
	return ""


static func get_qwerty_tile(key_char: String) -> Vector2i:
	## Maps a Musicu note key ('q'..'/', ';', etc.) to (col, row) inside SongAlphabet.png (10x3).
	if key_char.length() != 1:
		return Vector2i(-1, -1)
	var ch := key_char.to_lower()
	var shifted := "+<>?".find(ch)
	if shifted >= 0:
		ch = ";,./"[shifted]
	for r in range(MUSIC_QWERTY_ROWS.size()):
		var c := MUSIC_QWERTY_ROWS[r].find(ch)
		if c >= 0:
			return Vector2i(c, r)
	return Vector2i(-1, -1)

# SR save menu slot limits.
const SAVE_VISIBLE_ROWS := 10
const SAVE_TOTAL_SLOTS := 100

# --- TMapUnit (0x1FC814): Town Map 0x80 (MapFrame + MapPoint + MapTN) ---
# 42FC50: settled preview positions (no slide animation here).
const MAP_TN_LEFT := Vector2i(22, 173)
const MAP_TN_RIGHT := Vector2i(442, 173)
const MAP_TN_SIZE := Vector2i(176, 136)
const MAP_POINT_SIZE := Vector2i(30, 30)
# TMapUnit 42F48D overrides DFM design positions. 586E2C has ten
# (thumbnail, x, y) triples. Array index is the original button Tag.
const MAP_POINTS: Array[Vector2i] = [
	Vector2i(97, 419), Vector2i(254, 269), Vector2i(296, 226), Vector2i(360, 343),
	Vector2i(462, 317), Vector2i(109, 134), Vector2i(67, 125), Vector2i(191, 99),
	Vector2i(109, 156), Vector2i(524, 102),
]
const MAP_THUMBNAILS: Array[int] = [0, 1, 2, 3, 4, 5, 5, 6, 7, 8]

# SR gallery page/CG limits.
const ALBUM_PER_PAGE := 20
const ALBUM_TOTAL_CGS := 40 # 45309C gates total original thumbnail rows.

# 4513C0 indexes 59066C. Only 19 of the design-time buttons are registered.
const MSEL_TRACK_IDS := [29, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 30]
const MSEL_TOTAL_TRACKS := 19
