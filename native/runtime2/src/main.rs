#![forbid(unsafe_code)]

mod audio;
mod gpu;
mod session;
#[cfg(feature = "siglus-upstream")]
mod siglus;
#[cfg(any(feature = "siglus-upstream", test))]
mod siglus_time;
mod target_gate;

use anyhow::{Result, bail};

fn main() -> Result<()> {
    match std::env::args().skip(1).collect::<Vec<_>>().as_slice() {
        [arg] if arg == "gpu-smoke" => gpu::smoke(),
        [arg, device] if arg == "audio-smoke" && device == "null" => audio::smoke(true),
        [arg, device] if arg == "audio-smoke" && device == "device" => audio::smoke(false),
        _ => bail!("usage: urgal-native-runtime <gpu-smoke | audio-smoke <null|device>>"),
    }
}
