class_name HyOriginalLayout
extends RefCounted

## 100% Verbatim Pixel Coordinates, Sizes, Spritesheet Frame Counts, and Tables
## extracted directly from original Symphonic Rain SR.exe Delphi DFM resources
## (TTitleMenu @ 0x20FD7C, TSubWinUnit @ 0x20DC1C, TStageUnit @ 0x20D2C4) and
## script_engine.c (FadeMask00..16).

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
const MES_SKIP_BTN := {"id": "skip", "res": "SR/MesSkip", "x": 575, "y": 418, "w": 17, "h": 17, "blocks": 4}
const MES_WAIT_SPR := {"res": "SR/MesWait", "x": 612, "y": 452, "w": 20, "h": 20, "blocks": 7, "anime_wait": 3}

# NovelWin (full-screen prologue/monologue mode)
const NOVEL_TEXT_RECT := Rect2i(60, 48, 520, 380)
const NOVEL_WAIT_POS := Vector2i(560, 408)

# SelWin (Choice window)
const SEL_WIN_POS := Vector2i(50, 180)
const SEL_WIN_RES := "SR/SelWindow"
const SEL_CUR_RES := "SR/SelCursor"
const SEL_TEXT_RECT := Rect2i(60, 194, 520, 92)
const SEL_ROW_HEIGHT := 23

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
