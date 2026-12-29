// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

pub(super) fn linear_wipe_progress_bits(elapsed_units: u64, duration_units: u64) -> u32 {
    // The authored linear schedule maps to an integer tick before rendering.
    // Compute the exact rational independently of the VM's easing/output code.
    const ONE: u64 = 65_536;
    ((elapsed_units * ONE / duration_units) as f32 / ONE as f32).to_bits()
}
