//! Safe, reusable owner-local Urgal 2 native foundation for platform adapters.
//! Generated fixture only; no platform handle, JNI or platform surface ownership.
#![forbid(unsafe_code)]

pub mod entis;
#[cfg(feature = "ethornell-upstream")]
pub mod ethornell_player;
mod fixture_renderer;
#[path = "../hy/mod.rs"]
pub mod hy;
pub mod hy_read_ledger;
mod hy_save_lock;
pub mod hy_system_save;
mod session;
mod target_gate;

pub use fixture_renderer::{FixtureRenderer, HyFixtureRenderer};
pub use session::{Session, Step};
pub use target_gate::{Extent, TargetGate};
