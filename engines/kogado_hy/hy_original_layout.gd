class_name HyOriginalLayout
extends RefCounted

## 100% Verbatim Pixel Coordinates, Sizes, Spritesheet Frame Counts, and Tables
## extracted directly from original Symphonic Rain SR.exe Delphi DFM resources
## (TTitleMenu @ 0x20FD7C, TSubWinUnit @ 0x20DC1C, TStageUnit @ 0x20D2C4,
## TMusicUnit @ 0x1FE608) and script_engine.c (FadeMask00..16).

const SCREEN_W := 640
const SCREEN_H := 480

# --- TTitleMenu (640x480) ---
const TITLE_BG := "SR/TitleBack"
const TITLE_BUTTONS: Array[Dictionary] = [
	{"id": "start",      "tag": 0, "res": "SR/TitleStart",    "x": 30, "y": 36,  "blocks": 3, "pat_focus": 1, "pat_down": 1},
	{"id": "load",       "tag": 1, "res": "SR/TitleLoad",     "x": 30, "y": 61,  "blocks": 3, "pat_focus": 1, "pat_down": 1},
	{"id": "album",      "tag": 2, "res": "SR/TitleAlbum",    "x": 30, "y": 111, "blocks": 3, "pat_focus": 1, "pat_down": 1},
	{"id": "music",      "tag": 3, "res": "SR/TitleMusic",    "x": 30, "y": 136, "blocks": 3, "pat_focus": 1, "pat_down": 1},
	{"id": "free_play",  "tag": 4, "res": "SR/TitleFree",     "x": 30, "y": 186, "blocks": 3, "pat_focus": 1, "pat_down": 1},
	{"id": "ranking",    "tag": 5, "res": "SR/TitleRanking",  "x": 30, "y": 236, "blocks": 3, "pat_focus": 1, "pat_down": 1},
	{"id": "net_rank",   "tag": 6, "res": "SR/TitleInternet", "x": 30, "y": 261, "blocks": 3, "pat_focus": 1, "pat_down": 1},
	{"id": "config",     "tag": 7, "res": "SR/TitleOption",   "x": 30, "y": 311, "blocks": 3, "pat_focus": 1, "pat_down": 1},
	{"id": "exit",       "tag": 8, "res": "SR/TitleQuit",     "x": 30, "y": 361, "blocks": 3, "pat_focus": 1, "pat_down": 1},
]

# SideWin (Da Capo / Al Fine selection modal)
const SIDE_FRAME_POS := Vector2i(225, 185)
const SIDE_FRAME_RES := "SR/TitleSidewind"
const SIDE_BUTTONS: Array[Dictionary] = [
	{"id": "dacapo", "res": "SR/TitleDacapo", "x": 270, "y": 216, "blocks": 3},
	{"id": "alfine", "res": "SR/TitleAlfine", "x": 277, "y": 250, "blocks": 3},
]

# ExitWin confirmation modal
const EXIT_FRAME_POS := Vector2i(216, 186)
const EXIT_FRAME_RES := "SR/ExitFrame"
const EXIT_BUTTONS: Array[Dictionary] = [
	{"id": "yes", "res": "SR/ExitYes", "x": 294, "y": 244, "blocks": 3},
	{"id": "no",  "res": "SR/ExitNo",  "x": 352, "y": 244, "blocks": 3},
]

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

# --- TMusicUnit @ 0x1FE608 (640x480 Original Rhythm Stage) ---
const MUSIC_BG_POS := Vector2i(0, 0)             # 640x300
const MUSIC_FRAME_LEFT_POS := Vector2i(0, 0)     # 32x303
const MUSIC_FRAME_RIGHT_POS := Vector2i(608, 0)  # 32x303
const MUSIC_FRAME_TOP_POS := Vector2i(32, 0)     # 576x72
const MUSIC_FRAME_BOTTOM_POS := Vector2i(0, 288) # 640x12
const MUSIC_TITLE_RECT := Rect2i(82, 56, 480, 188)
const MUSIC_WORD_RECT := Rect2i(32, 262, 576, 26)
const MUSIC_SCORE_FRAME_POS := Vector2i(0, 300)  # 154x180
const MUSIC_SHEET_POS := Vector2i(154, 300)      # 486x180
const MUSIC_GCLEF_POS := Vector2i(140, 270)      # 64x160
const MUSIC_HITLAMP_POS := Vector2i(239, 300)    # 25x27 -> judgment X = 251
const MUSIC_JUDGE_X := 251

# Score00..Score08 (right-to-left, 12x20 digits from SongScore.png 12x200)
const MUSIC_SCORE_DIGIT_XS: PackedInt32Array = [123, 110, 97, 84, 71, 58, 45, 32, 19]
const MUSIC_SCORE_Y := 360

# PopBig00..04 (10-gauge units each, 19x22 from SongPopLarge.png 19x440, NumBlock=20)
const MUSIC_POP_BIG_XS: PackedInt32Array = [24, 46, 68, 90, 112]
const MUSIC_POP_BIG_Y := 408

# PopSmall00..09 (1-gauge unit each, 8x11 from SongPopSmall.png 8x220, NumBlock=20)
const MUSIC_POP_SMALL_XS: PackedInt32Array = [24, 35, 46, 57, 68, 79, 90, 101, 112, 123]
const MUSIC_POP_SMALL_Y := 442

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

# --- TSubWinUnit.NovelWin Backlog (0x20DC1C) ---
const BACKLOG_TEXT_RECT := Rect2i(60, 48, 520, 380)
const BACKLOG_UP_RECT := Rect2i(584, 48, 20, 20)
const BACKLOG_BAR_RECT := Rect2i(584, 68, 20, 340)
const BACKLOG_DOWN_RECT := Rect2i(584, 408, 20, 20)
const BACKLOG_POS_W := 18
const BACKLOG_POS_H := 18

# --- TSaveMenu (0x2021D0): 10 Visible Slots + Scroll + Save/Load/Close ---
const SAVE_LIST_X := 168
const SAVE_LIST_Y0 := 102
const SAVE_ROW_W := 282
const SAVE_ROW_H := 22
const SAVE_VISIBLE_ROWS := 10
const SAVE_TOTAL_SLOTS := 100
const SAVE_INFO_W := 150
const SAVE_FILE_INFO_OFFSET_X := 154
const SAVE_UP_RECT := Rect2i(456, 103, 16, 16)
const SAVE_SCROLL_BACK_RECT := Rect2i(456, 119, 16, 181)
const SAVE_SCROLL_BAR_H := 90
const SAVE_DOWN_RECT := Rect2i(456, 300, 16, 16)
const SAVE_ACTION_BTN_RECT := Rect2i(318, 333, 60, 14) # SaveSaveBtn / SaveLoadBtn
const SAVE_CLOSE_BTN_RECT := Rect2i(388, 333, 60, 14)  # SaveCloseBtn

# --- TConfigMenu (0x1F2D04): CfgBack (640x480) + CfgParts (552x224) + CfgMesBox (92x20) ---
const CFG_PART_BTN_W := 69
const CFG_PART_BTN_H := 28
const CFG_DIGIT_X := 483
const CFG_DIGIT_Y0 := 112
const CFG_DIGIT_W := 8
const CFG_DIGIT_H := 10
const CFG_KNOB_X := 491
const CFG_KNOB_Y0 := 112
const CFG_KNOB_W := 9
const CFG_KNOB_H := 15
const CFG_ARROW_L_X := 500
const CFG_ARROW_R_X := 511
const CFG_ARROW_Y0 := 112
const CFG_ARROW_W := 11
const CFG_ARROW_H := 12

# Exact slider track centers measured from SR.pak/CfgBack.png (all 115px wide)
const CFG_SLIDERS: Array = [
	{"id": "bgm_vol",    "x0": 148, "x1": 262, "y": 86,  "min": 0, "max": 100},
	{"id": "voice_vol",  "x0": 148, "x1": 262, "y": 103, "min": 0, "max": 100},
	{"id": "se_vol",     "x0": 148, "x1": 262, "y": 120, "min": 0, "max": 100},
	{"id": "rear_vol",   "x0": 148, "x1": 262, "y": 137, "min": 0, "max": 100},
	{"id": "text_speed", "x0": 148, "x1": 262, "y": 297, "min": 1, "max": 100},
	{"id": "mes_alpha",  "x0": 148, "x1": 262, "y": 353, "min": 0, "max": 100},
	{"id": "auto_delay", "x0": 148, "x1": 262, "y": 384, "min": 0, "max": 5000},
	{"id": "main_vol",   "x0": 468, "x1": 582, "y": 94,  "min": 0, "max": 100},
	{"id": "key_vol",    "x0": 468, "x1": 582, "y": 111, "min": 0, "max": 100},
]
const CFG_MES_BOX_SAMPLE_POS := Vector2i(160, 326)

# Pill buttons on CfgBack.png: (id, screen_x, screen_y, part_col, part_half[0=top,1=bottom], group, value)
const CFG_BUTTONS: Array = [
	{"id": "sys_default",   "x": 236, "y": 46,  "col": 5, "half": 1, "group": "action", "val": "sys_default"},
	{"id": "disp_full",     "x": 118, "y": 156, "col": 0, "half": 0, "group": "disp",   "val": 0},
	{"id": "disp_window",   "x": 192, "y": 156, "col": 1, "half": 0, "group": "disp",   "val": 1},
	{"id": "fps_nosync",    "x": 118, "y": 186, "col": 2, "half": 0, "group": "fps",    "val": 0},
	{"id": "fps_normal",    "x": 192, "y": 186, "col": 0, "half": 0, "group": "fps",    "val": 1},
	{"id": "fps_30",        "x": 266, "y": 186, "col": 3, "half": 0, "group": "fps",    "val": 2},
	{"id": "adv_default",   "x": 236, "y": 258, "col": 5, "half": 1, "group": "action", "val": "adv_default"},
	{"id": "fx_normal",     "x": 118, "y": 402, "col": 4, "half": 0, "group": "effect", "val": 0},
	{"id": "fx_simple",     "x": 192, "y": 402, "col": 5, "half": 0, "group": "effect", "val": 1},
	{"id": "place_on",      "x": 118, "y": 432, "col": 6, "half": 0, "group": "place",  "val": 1},
	{"id": "place_off",     "x": 192, "y": 432, "col": 7, "half": 0, "group": "place",  "val": 0},
	{"id": "music_default", "x": 556, "y": 46,  "col": 5, "half": 1, "group": "action", "val": "music_default"},
	{"id": "auto_adv_on",   "x": 456, "y": 134, "col": 6, "half": 0, "group": "auto_adv",  "val": 1},
	{"id": "auto_adv_off",  "x": 530, "y": 134, "col": 7, "half": 0, "group": "auto_adv",  "val": 0},
	{"id": "auto_free_on",  "x": 456, "y": 164, "col": 6, "half": 0, "group": "auto_free", "val": 1},
	{"id": "auto_free_off", "x": 530, "y": 164, "col": 7, "half": 0, "group": "auto_free", "val": 0},
	{"id": "rank_easy",     "x": 400, "y": 222, "col": 0, "half": 1, "group": "rank",   "val": 0},
	{"id": "rank_normal",   "x": 474, "y": 222, "col": 4, "half": 0, "group": "rank",   "val": 1},
	{"id": "rank_hard",     "x": 548, "y": 222, "col": 1, "half": 1, "group": "rank",   "val": 2},
	{"id": "word_normal",   "x": 400, "y": 280, "col": 4, "half": 0, "group": "word",   "val": 0},
	{"id": "word_hiqual",   "x": 474, "y": 280, "col": 2, "half": 1, "group": "word",   "val": 1},
	{"id": "word_off",      "x": 548, "y": 280, "col": 7, "half": 0, "group": "word",   "val": 2},
	{"id": "anime_on",      "x": 456, "y": 338, "col": 6, "half": 0, "group": "anime",  "val": 1},
	{"id": "anime_off",     "x": 530, "y": 338, "col": 7, "half": 0, "group": "anime",  "val": 0},
	{"id": "timing_sound",  "x": 456, "y": 368, "col": 3, "half": 1, "group": "timing", "val": 0},
	{"id": "timing_timer",  "x": 530, "y": 368, "col": 4, "half": 1, "group": "timing", "val": 1},
	{"id": "cfg_exit",      "x": 548, "y": 430, "col": 6, "half": 1, "group": "action", "val": "exit"},
]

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

# --- TSongSelectMenu (0x2062E4): 17-Song Free Play Selector ---
const SSEL_TITLE_RECT := Rect2i(140, 44, 360, 148)
const SSEL_INFO_RECT := Rect2i(193, 218, 254, 187)
const SSEL_BTN_BACK_RECT := Rect2i(83, 384, 100, 27)
const SSEL_BTN_NEXT_RECT := Rect2i(456, 384, 100, 27)
const SSEL_BTN_PLAY_RECT := Rect2i(271, 432, 100, 27)
const SSEL_BTN_EXIT_RECT := Rect2i(564, 450, 60, 14)
const SONG_CODES: PackedStringArray = [
	"SR01", "SR02", "SR03", "SR04", "SR05", "SR06", "SR07", "SR08", "SR09",
	"SR10", "SR12", "SR13", "SR14", "SR15", "SR16", "SR17", "SR18",
]

# --- TAlbumMenu (0x1F15B0): 2-Page 5x4 Event CG Gallery ---
# 4528E4 hides PageBtn3 (+0xB8); 452D28 selects only PageBtn1 and PageBtn2.
const ALBUM_PAGE_RECTS: Array = [
	Rect2i(241, 48, 69, 14),
	Rect2i(325, 48, 69, 14),
]
const ALBUM_THUMB_X0 := 39
const ALBUM_THUMB_Y0 := 73
const ALBUM_THUMB_STEP_X := 114
const ALBUM_THUMB_STEP_Y := 88
const ALBUM_THUMB_W := 106
const ALBUM_THUMB_H := 80
const ALBUM_COLS := 5
const ALBUM_ROWS := 4
const ALBUM_PER_PAGE := 20
const ALBUM_TOTAL_CGS := 40 # 45309C gates total original thumbnail rows.
const ALBUM_EXIT_RECT := Rect2i(469, 434, 60, 14)
const ALBUM_GOOD_NUM_POS := Vector2i(315, 433)
const ALBUM_GOOD_MAX_POS := Vector2i(331, 433)
const ALBUM_BAD_NUM_POS := Vector2i(315, 453)
const ALBUM_BAD_MAX_POS := Vector2i(331, 453)

# --- TMusicSelMenu (0x1FD3A0): 19-row BGM Jukebox ---
const MSEL_NAMES_POS := Vector2i(47, 79)
const MSEL_COL0_X := 47
const MSEL_COL1_X := 331
const MSEL_ROW_Y0 := 79
const MSEL_ROW_STEP_Y := 28
const MSEL_ITEM_W := 280
const MSEL_ITEM_H := 21
# 4513C0 indexes 59066C. Only 19 of the design-time buttons are registered.
const MSEL_TRACK_IDS := [29, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 30]
const MSEL_TOTAL_TRACKS := 19
const MSEL_BTN_BACK_RECT := Rect2i(407, 349, 21, 21)
const MSEL_BTN_PLAY_RECT := Rect2i(434, 349, 21, 21)
const MSEL_BTN_STOP_RECT := Rect2i(461, 349, 21, 21)
const MSEL_BTN_NEXT_RECT := Rect2i(488, 349, 21, 21)
const MSEL_BTN_ONEREP_RECT := Rect2i(539, 354, 16, 16)
const MSEL_BTN_ALLREP_RECT := Rect2i(560, 354, 16, 16)
const MSEL_BTN_EXIT_RECT := Rect2i(494, 411, 60, 14)
const MSEL_TRACK10_POS := Vector2i(457, 381)
const MSEL_TRACK1_POS := Vector2i(465, 381)
const MSEL_MIN_POS := Vector2i(512, 381)
const MSEL_SEC_POS := Vector2i(547, 381)
