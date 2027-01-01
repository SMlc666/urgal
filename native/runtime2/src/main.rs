#![forbid(unsafe_code)]

mod audio;
mod gpu;
#[cfg(any(feature = "desktop-window", test))]
mod player_protocol;
mod session;
#[cfg(feature = "siglus-upstream")]
mod siglus;
#[cfg(any(feature = "siglus-upstream", test))]
mod siglus_time;
mod target_gate;
#[cfg(feature = "desktop-window")]
mod window;

use anyhow::{Result, bail};

fn main() -> Result<()> {
    match std::env::args().skip(1).collect::<Vec<_>>().as_slice() {
        [arg] if arg == "gpu-smoke" => gpu::smoke(),
        #[cfg(feature = "desktop-window")]
        [arg] if arg == "window-smoke" => window::smoke(),
        #[cfg(feature = "desktop-window")]
        [arg, flag, id, generated]
            if arg == "window-player" && flag == "--session-id" && generated == "--generated" =>
        {
            window::player(id)
        }
        [arg, device] if arg == "audio-smoke" && device == "null" => audio::smoke(true),
        [arg, device] if arg == "audio-smoke" && device == "device" => audio::smoke(false),
        _ => bail!(
            "usage: urgal-native-runtime <gpu-smoke | audio-smoke <null|device> | window-smoke | window-player --session-id <u64> --generated (desktop-window feature)>"
        ),
    }
}
