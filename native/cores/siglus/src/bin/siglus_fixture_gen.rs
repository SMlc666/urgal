// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Asset-free CLI fixture generator for Siglus / RealLive / AVG32 / UK2 projects.

use std::env;
use std::path::PathBuf;
use std::process::ExitCode;

use urgal_siglus_core::fixture::{
    write_avg32_fixture, write_siglus_explore_fixture, write_siglus_explore_transition,
    write_siglus_fixture, write_siglus_observe_inputs_fixture, write_synthetic_reallive_fixture,
    write_uk2_fixture,
};

fn parse_u32(flag: &str, raw: &str) -> Result<u32, String> {
    let val = raw
        .parse::<u32>()
        .map_err(|_| format!("invalid {flag} value: {raw}"))?;
    if val == 0 || val > 8192 {
        return Err(format!("{flag} out of range (1..=8192): {val}"));
    }
    Ok(val)
}

fn run() -> Result<(), String> {
    let args: Vec<String> = env::args().skip(1).collect();
    let mut out_dir: Option<PathBuf> = None;
    let mut engine = String::from("siglus");
    let mut width: u32 = 320;
    let mut height: u32 = 240;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--out" => {
                i += 1;
                let Some(val) = args.get(i) else {
                    return Err("missing value for --out".to_string());
                };
                out_dir = Some(PathBuf::from(val));
            }
            "--engine" => {
                i += 1;
                let Some(val) = args.get(i) else {
                    return Err("missing value for --engine".to_string());
                };
                engine = val.clone();
            }
            "--width" => {
                i += 1;
                let Some(val) = args.get(i) else {
                    return Err("missing value for --width".to_string());
                };
                width = parse_u32("--width", val)?;
            }
            "--height" => {
                i += 1;
                let Some(val) = args.get(i) else {
                    return Err("missing value for --height".to_string());
                };
                height = parse_u32("--height", val)?;
            }
            other => {
                return Err(format!("unknown argument: {other}"));
            }
        }
        i += 1;
    }

    let Some(dir) = out_dir else {
        return Err("missing required --out <dir> argument".to_string());
    };

    match engine.as_str() {
        "siglus" => write_siglus_fixture(&dir, width, height)
            .map_err(|err| format!("failed to write Siglus fixture: {err}"))?,
        "siglus_mpeg_movie" => urgal_siglus_core::fixture::write_siglus_mpeg_movie_fixture(&dir)
            .map_err(|err| format!("failed to write Siglus MPEG movie fixture: {err}"))?,
        "siglus_movie_twice" => urgal_siglus_core::fixture::write_siglus_movie_repeat_fixture(&dir)
            .map_err(|err| format!("failed to write Siglus repeated movie fixture: {err}"))?,
        "siglus_boot_menu" => {
            let ini = format!(
                "#SCREEN_SIZE={width},{height}\n#START_SCENE=\"entry\",0\n#MENU_SCENE=\"title\",1\n"
            );
            urgal_siglus_core::fixture::write_siglus_boot_fixture(
                &dir,
                "entry",
                "title",
                Some(ini.as_bytes()),
                false,
            )
            .map_err(|err| format!("failed to write Siglus startup fixture: {err}"))?
        }
        "siglus_mwnd_choice" | "siglus_mwnd_choice_single" => {
            urgal_siglus_core::fixture::write_siglus_mwnd_choice_fixture(
                &dir,
                engine == "siglus_mwnd_choice_single",
            )
            .map_err(|err| format!("failed to write normal MWND choices: {err}"))?
        }
        "siglus_returnmenu_startup" => {
            urgal_siglus_core::fixture::write_siglus_returnmenu_fixture(&dir, false)
                .map_err(|err| format!("failed to write ordinary returnmenu fixture: {err}"))?
        }
        "siglus_activity_progress" => {
            urgal_siglus_core::fixture::write_siglus_activity_progress_fixture(&dir).map_err(
                |err| format!("failed to write Siglus native progression fixture: {err}"),
            )?
        }
        "siglus_activity_omitted_wait" => {
            urgal_siglus_core::fixture::write_siglus_activity_omitted_wait_fixture(&dir)
                .map_err(|err| format!("failed to write Siglus omitted wait fixture: {err}"))?
        }
        "siglus_activity_warning" => {
            urgal_siglus_core::fixture::write_siglus_returnmenu_fixture(&dir, true)
                .map_err(|err| format!("failed to write Siglus native warning fixture: {err}"))?
        }
        "siglus_explore" | "siglus_explore_short" | "siglus_explore_silent" => {
            write_siglus_explore_fixture(
                &dir,
                engine == "siglus_explore_short",
                engine == "siglus_explore_silent",
            )
            .map_err(|err| format!("failed to write Siglus frontier: {err}"))?
        }
        "siglus-audio-se-fade"
        | "siglus-audio-silent"
        | "siglus-audio-pcm-ready"
        | "siglus-audio-ready-overlap"
        | "siglus-audio-bgm-ready"
        | "siglus-audio-bgm-ready-overlap" => {
            urgal_siglus_core::fixture::write_siglus_audio_transition_fixture(
                &dir,
                engine.strip_prefix("siglus-audio-").expect("fixture mode"),
            )
            .map_err(|err| format!("failed to write authored audio transition fixture: {err}"))?
        }
        "siglus_observe_inputs" | "siglus_observe_inputs_short" => {
            write_siglus_observe_inputs_fixture(&dir, engine == "siglus_observe_inputs_short")
                .map_err(|err| format!("failed to write Siglus input fixture: {err}"))?
        }
        "siglus_selbtn" | "siglus_selbtn_late" | "siglus_selbtn_wrong_index" => {
            urgal_siglus_core::fixture::write_siglus_selbtn_fixture(
                &dir,
                engine == "siglus_selbtn_late",
                engine == "siglus_selbtn_wrong_index",
            )
            .map_err(|err| format!("failed to write native selection fixture: {err}"))?
        }
        "siglus_selbtn_continuous" | "siglus_selbtn_continuous_single" => {
            urgal_siglus_core::fixture::write_siglus_selbtn_continuous_fixture(
                &dir,
                engine == "siglus_selbtn_continuous_single",
            )
            .map_err(|err| format!("failed to write continuous selection fixture: {err}"))?
        }
        "siglus_selbtn_authored" | "siglus_selbtn_authored_single" => {
            urgal_siglus_core::fixture::write_siglus_selbtn_authored_fixture(
                &dir,
                engine == "siglus_selbtn_authored_single",
                (width, height),
                120,
            )
            .map_err(|err| format!("failed to write authored selection fixture: {err}"))?
        }
        "siglus_explore_wipe" | "siglus_explore_cut" => {
            let ms = if engine == "siglus_explore_wipe" {
                96
            } else {
                0
            };
            write_siglus_explore_transition(&dir, ms)
                .map_err(|err| format!("failed to write Siglus transition frontier: {err}"))?
        }
        "siglus_group_startup" | "siglus_group_startup_single" | "siglus_group_startup_overlap" => {
            urgal_siglus_core::fixture::write_siglus_group_startup_fixture(
                &dir,
                engine == "siglus_group_startup_single",
                engine == "siglus_group_startup_overlap",
            )
            .map_err(|err| format!("failed to write ordinary generated group fixture: {err}"))?
        }
        "siglus_emote" => urgal_siglus_core::fixture::write_siglus_emote_fixture(&dir)
            .map_err(|err| format!("failed to write Siglus E-mote fixture: {err}"))?,
        "siglus_emote_hit" => urgal_siglus_core::fixture::write_siglus_emote_hit_fixture(&dir)
            .map_err(|err| format!("failed to write Siglus E-mote hit-test fixture: {err}"))?,
        "siglus_emote_startup_gap" => {
            urgal_siglus_core::fixture::write_siglus_emote_startup_gap_fixture(&dir).map_err(
                |err| format!("failed to write Siglus E-mote startup gap fixture: {err}"),
            )?
        }
        "siglus_raster" => urgal_siglus_core::fixture::write_siglus_raster_fixture(&dir)
            .map_err(|err| format!("failed to write Siglus raster fixture: {err}"))?,
        "reallive" => write_synthetic_reallive_fixture(&dir)
            .map_err(|err| format!("failed to write RealLive fixture: {err}"))?,
        "avg32" => write_avg32_fixture(&dir)
            .map_err(|err| format!("failed to write AVG32 fixture: {err}"))?,
        "uk2" => {
            write_uk2_fixture(&dir).map_err(|err| format!("failed to write UK2 fixture: {err}"))?
        }
        other => {
            return Err(format!(
                "unsupported --engine value '{other}' (expected siglus|siglus_mpeg_movie|siglus_movie_twice|siglus-audio-{{se-fade,silent,pcm-ready,ready-overlap,bgm-ready,bgm-ready-overlap}}|siglus_boot_menu|siglus_returnmenu_startup|siglus_mwnd_choice[_single]|siglus_activity_progress|siglus_activity_omitted_wait|siglus_activity_warning|siglus_explore[_short|_silent|_wipe|_cut]|siglus_observe_inputs[_short]|siglus_selbtn[_late|_wrong_index|_continuous[_single]|_authored[_single]]|siglus_emote[_hit|_startup_gap]|siglus_raster|reallive|avg32|uk2)"
            ));
        }
    }

    println!(
        "[OK] siglus_fixture_gen: generated engine={engine} at {}",
        dir.display()
    );
    Ok(())
}

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(msg) => {
            eprintln!("[FAIL] siglus_fixture_gen: {msg}");
            ExitCode::from(2)
        }
    }
}
