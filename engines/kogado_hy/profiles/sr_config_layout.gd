extends RefCounted

# 44624B..446ACE, 58B4E8..58B9C0: (callback stem, runtime x, runtime y).
# The column/half in CFG_BUTTONS selects the corresponding 58B358 atlas entry.
const BUTTONS := {
	"sys_default": ["SysBtnNormalSet", 245, 45],
	"disp_full": ["DispFullBtn", 137, 153], "disp_window": ["DispWindowBtn", 210, 153],
	"fps_nosync": ["FpsNoSyncBtn", 102, 181], "fps_normal": ["FpsFullBtn", 174, 181],
	"fps_30": ["Fps30Btn", 246, 181], "adv_default": ["AdvBtnNormalSet", 245, 257],
	"fx_normal": ["EffectNormal", 138, 399], "fx_simple": ["EffectSimple", 210, 399],
	"place_on": ["PlaceON", 138, 427], "place_off": ["PlaceOFF", 210, 427],
	"music_default": ["MusicBtnNormalSet", 565, 45],
	"auto_adv_on": ["AutoAdvON", 458, 134], "auto_adv_off": ["AutoAdvOFF", 530, 134],
	"auto_free_on": ["AutoFreeON", 458, 162], "auto_free_off": ["AutoFreeOFF", 530, 162],
	"rank_easy": ["RankEasy", 422, 220], "rank_normal": ["RankNormal", 494, 220],
	"rank_hard": ["RankHard", 566, 220], "word_normal": ["WordNormal", 422, 279],
	"word_hiqual": ["WordHiQuality", 494, 279], "word_off": ["WordOFF", 566, 279],
	"anime_on": ["AnimeON", 458, 337], "anime_off": ["AnimeOFF", 530, 337],
	"timing_sound": ["TimingSound", 458, 365], "timing_timer": ["TimingTimer", 530, 365],
	"cfg_exit": ["BtnExit", 564, 424],
}
const TRACKS := {
	"bgm_vol": ["BGMV", 147, 79], "voice_vol": ["VoiceV", 147, 96],
	"se_vol": ["SEV", 147, 113], "rear_vol": ["RearV", 147, 130],
	"text_speed": ["Speed", 147, 290], "mes_alpha": ["MesBox", 147, 346],
	"auto_delay": ["ASkip", 147, 377], "main_vol": ["MainV", 467, 87],
	"key_vol": ["KeyV", 467, 105],
}
