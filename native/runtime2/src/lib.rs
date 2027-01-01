//! Safe, reusable owner-local Urgal 2 native foundation for platform adapters.
//! Generated fixture only; no platform handle, JNI, engine or surface ownership.
#![forbid(unsafe_code)]

mod fixture_renderer;
mod session;
mod target_gate;

pub use fixture_renderer::FixtureRenderer;
pub use session::{Session, Step};
pub use target_gate::{Extent, TargetGate};
