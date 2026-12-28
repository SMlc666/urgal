// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Shared, engine-independent Urgal V1 host boundary.
//! Engine VM, resource format and semantic observation tails remain in each
//! engine core. This crate has no engine or graphics/audio dependencies.

pub mod abi;
pub mod instance;
pub mod render;
pub mod vfs;
