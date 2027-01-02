#![forbid(unsafe_code)]

mod audio;
#[cfg(all(feature = "desktop-window", feature = "ethornell-upstream"))]
mod ethornell_window;
mod gpu;
#[cfg(any(feature = "desktop-window", test))]
mod player_protocol;
#[cfg(feature = "siglus-upstream")]
mod siglus;
#[cfg(any(feature = "siglus-upstream", test))]
mod siglus_time;
#[cfg(feature = "desktop-window")]
mod window;

use anyhow::{Result, bail};

fn main() -> Result<()> {
    match std::env::args().skip(1).collect::<Vec<_>>().as_slice() {
        [arg] if arg == "gpu-smoke" => gpu::smoke(),
        [arg] if arg == "hy-gpu-smoke" => gpu::hy_fixture_smoke(),
        #[cfg(feature = "desktop-window")]
        [arg] if arg == "window-smoke" => window::smoke(),
        #[cfg(feature = "desktop-window")]
        [arg, flag, id, generated]
            if arg == "window-player" && flag == "--session-id" && generated == "--generated" =>
        {
            window::player(id)
        }
        #[cfg(feature = "desktop-window")]
        [arg, flag, id, generated]
            if arg == "window-player"
                && flag == "--session-id"
                && generated == "--generated-hy" =>
        {
            window::hy_player(id)
        }
        #[cfg(feature = "desktop-window")]
        [arg, flag, id, generated]
            if arg == "window-player"
                && flag == "--session-id"
                && generated == "--generated-hy-choice" =>
        {
            window::hy_choice_player(id)
        }
        #[cfg(feature = "desktop-window")]
        [arg, flag, id, generated]
            if arg == "window-player"
                && flag == "--session-id"
                && generated == "--generated-entis" =>
        {
            window::entis_player(id)
        }
        #[cfg(all(feature = "desktop-window", feature = "siglus-upstream-fixture"))]
        [arg, flag, id, generated]
            if arg == "window-player"
                && flag == "--session-id"
                && generated == "--generated-siglus" =>
        {
            window::siglus_player(id)
        }
        #[cfg(all(feature = "desktop-window", feature = "ethornell-upstream"))]
        [arg, flag, id, generated]
            if arg == "window-player"
                && flag == "--session-id"
                && generated == "--generated-ethornell" =>
        {
            window::ethornell_player(id)
        }
        [arg, device] if arg == "audio-smoke" && device == "null" => audio::smoke(true),
        [arg, device] if arg == "audio-smoke" && device == "device" => audio::smoke(false),
        _ => bail!(
            "usage: urgal-native-runtime <gpu-smoke | audio-smoke <null|device> | window-smoke | window-player --session-id <u64> (--generated | --generated-hy | --generated-hy-choice | --generated-entis) (desktop-window feature)>"
        ),
    }
}
