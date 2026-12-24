// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

#![cfg(feature = "test-fixtures")]
// Run the fork's exact file-backed tests with the existing Urgal-native
// dependency features and target directory, not a duplicate workspace build.
#[rustfmt::skip]
#[path = "../../../../third_party/siglus_rs/crates/siglus_scene_vm/tests/selbtn_observation.rs"]
mod selection;
