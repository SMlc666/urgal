// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

#![cfg(feature = "test-fixtures")]

use anyhow::{Error, Result, ensure};
use siglus_scene_vm::{image_manager::ImageManager, layer::RenderFrame};
use urgal_siglus_core::render_backend::RenderFrameCache;

#[path = "../src/bin/support/emote_clip_cases.rs"]
mod emote_clip_cases;

fn verify_native_cpu(
    width: u32,
    height: u32,
    count: usize,
    (images, frames, mut expected): (
        ImageManager,
        Vec<RenderFrame>,
        emote_clip_cases::ClipVerifier,
    ),
) -> Result<()> {
    ensure!(frames.len() == count, "missing exact E-mote controls");
    let mut renderer = RenderFrameCache::default();
    for (i, frame) in frames.iter().enumerate() {
        let out = renderer
            .translate(frame, &images, width, height, i as u64)
            .map_err(Error::msg)?;
        ensure!(!out.cpu_frame_omits_emote, "CPU omitted control frame {i}");
        expected.verify(i, &out.framebuffer_rgba)?;
    }
    Ok(())
}

#[test]
fn exact_native_cpu_emote_clipping_and_nested_stencils() -> Result<()> {
    for (width, height) in [(1280, 720), (1920, 1080)] {
        verify_native_cpu(width, height, 12, emote_clip_cases::build(width, height)?)?;
    }
    Ok(())
}

#[test]
fn exact_native_cpu_emote_stencil_alpha_threshold_and_wipe() -> Result<()> {
    verify_native_cpu(64, 48, 18, emote_clip_cases::build_stencil_alpha(64, 48)?)
}
