#![cfg(feature = "ethornell-upstream")]
// Same actual safe Android owner source, without linking a host fake Android DSO.
#[path = "../android-adapter/src/direct_ethornell.rs"]
pub mod direct_ethornell;
