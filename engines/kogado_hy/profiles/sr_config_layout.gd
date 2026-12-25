extends RefCounted

# SR initializer 44624B..446ACE, 58B4E8..58B9C0 supplies fallback positions
# for designer stubs, and 58B358 supplies atlas cells. Event, fallback
# geometry, art and command share one row; authored explicit geometry wins.
const BUTTONS := {
	"sys_default": {"stem": "SysBtnNormalSet", "pos": Vector2i(245, 45), "cell": Vector2i(5, 1), "group": "action", "val": "sys_default"},
	"disp_full": {"stem": "DispFullBtn", "pos": Vector2i(137, 153), "cell": Vector2i(0, 0), "group": "disp", "val": 0},
	"disp_window": {"stem": "DispWindowBtn", "pos": Vector2i(210, 153), "cell": Vector2i(1, 0), "group": "disp", "val": 1},
	"fps_nosync": {"stem": "FpsNoSyncBtn", "pos": Vector2i(102, 181), "cell": Vector2i(2, 0), "group": "fps", "val": 0},
	"fps_normal": {"stem": "FpsFullBtn", "pos": Vector2i(174, 181), "cell": Vector2i(0, 0), "group": "fps", "val": 1},
	"fps_30": {"stem": "Fps30Btn", "pos": Vector2i(246, 181), "cell": Vector2i(3, 0), "group": "fps", "val": 2},
	"adv_default": {"stem": "AdvBtnNormalSet", "pos": Vector2i(245, 257), "cell": Vector2i(5, 1), "group": "action", "val": "adv_default"},
	"fx_normal": {"stem": "EffectNormal", "pos": Vector2i(138, 399), "cell": Vector2i(4, 0), "group": "effect", "val": 0},
	"fx_simple": {"stem": "EffectSimple", "pos": Vector2i(210, 399), "cell": Vector2i(5, 0), "group": "effect", "val": 1},
	"place_on": {"stem": "PlaceON", "pos": Vector2i(138, 427), "cell": Vector2i(6, 0), "group": "place", "val": 1},
	"place_off": {"stem": "PlaceOFF", "pos": Vector2i(210, 427), "cell": Vector2i(7, 0), "group": "place", "val": 0},
	"music_default": {"stem": "MusicBtnNormalSet", "pos": Vector2i(565, 45), "cell": Vector2i(5, 1), "group": "action", "val": "music_default"},
	"auto_adv_on": {"stem": "AutoAdvON", "pos": Vector2i(458, 134), "cell": Vector2i(6, 0), "group": "auto_adv", "val": 1},
	"auto_adv_off": {"stem": "AutoAdvOFF", "pos": Vector2i(530, 134), "cell": Vector2i(7, 0), "group": "auto_adv", "val": 0},
	"auto_free_on": {"stem": "AutoFreeON", "pos": Vector2i(458, 162), "cell": Vector2i(6, 0), "group": "auto_free", "val": 1},
	"auto_free_off": {"stem": "AutoFreeOFF", "pos": Vector2i(530, 162), "cell": Vector2i(7, 0), "group": "auto_free", "val": 0},
	"rank_easy": {"stem": "RankEasy", "pos": Vector2i(422, 220), "cell": Vector2i(0, 1), "group": "rank", "val": 0},
	"rank_normal": {"stem": "RankNormal", "pos": Vector2i(494, 220), "cell": Vector2i(4, 0), "group": "rank", "val": 1},
	"rank_hard": {"stem": "RankHard", "pos": Vector2i(566, 220), "cell": Vector2i(1, 1), "group": "rank", "val": 2},
	"word_normal": {"stem": "WordNormal", "pos": Vector2i(422, 279), "cell": Vector2i(4, 0), "group": "word", "val": 0},
	"word_hiqual": {"stem": "WordHiQuality", "pos": Vector2i(494, 279), "cell": Vector2i(2, 1), "group": "word", "val": 1},
	"word_off": {"stem": "WordOFF", "pos": Vector2i(566, 279), "cell": Vector2i(7, 0), "group": "word", "val": 2},
	"anime_on": {"stem": "AnimeON", "pos": Vector2i(458, 337), "cell": Vector2i(6, 0), "group": "anime", "val": 1},
	"anime_off": {"stem": "AnimeOFF", "pos": Vector2i(530, 337), "cell": Vector2i(7, 0), "group": "anime", "val": 0},
	"timing_sound": {"stem": "TimingSound", "pos": Vector2i(458, 365), "cell": Vector2i(3, 1), "group": "timing", "val": 0},
	"timing_timer": {"stem": "TimingTimer", "pos": Vector2i(530, 365), "cell": Vector2i(4, 1), "group": "timing", "val": 1},
	"cfg_exit": {"stem": "BtnExit", "pos": Vector2i(564, 424), "cell": Vector2i(6, 1), "group": "action", "val": "exit"},
}
# All tracks are zero-based; ASkip is milliseconds, not a percentage.
const TRACKS := {
	"bgm_vol": {"stem": "BGMV", "pos": Vector2i(147, 79), "max": 100},
	"voice_vol": {"stem": "VoiceV", "pos": Vector2i(147, 96), "max": 100},
	"se_vol": {"stem": "SEV", "pos": Vector2i(147, 113), "max": 100},
	"rear_vol": {"stem": "RearV", "pos": Vector2i(147, 130), "max": 100},
	"text_speed": {"stem": "Speed", "pos": Vector2i(147, 290), "max": 100},
	"mes_alpha": {"stem": "MesBox", "pos": Vector2i(147, 346), "max": 100},
	"auto_delay": {"stem": "ASkip", "pos": Vector2i(147, 377), "max": HyConfigState.AUTO_DELAY_MAX_MS},
	"main_vol": {"stem": "MainV", "pos": Vector2i(467, 87), "max": 100},
	"key_vol": {"stem": "KeyV", "pos": Vector2i(467, 105), "max": 100},
}
