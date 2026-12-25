// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

use anyhow::Result;
use std::collections::BTreeSet;
use std::fmt::Write as _;
use std::fs;
use std::path::PathBuf;
use urgal_siglus_core::render_backend::FrameTexture;

pub(super) struct TextureExporter {
    out_dir: PathBuf,
    seen_keys: BTreeSet<String>,
    entries: Vec<(String, u32, u32, String)>,
}

impl TextureExporter {
    pub(super) fn new(out_dir: PathBuf) -> Self {
        Self {
            out_dir,
            seen_keys: BTreeSet::new(),
            entries: Vec::new(),
        }
    }

    pub(super) fn export_if_new(
        &mut self,
        key: String,
        width: u32,
        height: u32,
        rgba: &[u8],
    ) -> Result<()> {
        if self.seen_keys.insert(key.clone()) {
            let idx = self.entries.len();
            let filename = format!("tex_{idx}.rgba");
            fs::write(self.out_dir.join(&filename), rgba)?;
            self.entries.push((key, width, height, filename));
        }
        Ok(())
    }

    /// Input is the production lease. The oracle may not privately inject pixels
    /// that a normal UrgalCoreHost consumer could never fetch.
    pub(super) fn export_lease(&mut self, images: &[(u32, FrameTexture)]) -> Result<()> {
        for (_, texture) in images {
            self.export_if_new(texture.key(), texture.width, texture.height, texture.rgba())?;
        }
        Ok(())
    }

    pub(super) fn write_manifest(&self) -> Result<()> {
        let mut out = String::from("{\n  \"textures\": [\n");
        for (idx, (key, w, h, file)) in self.entries.iter().enumerate() {
            if idx > 0 {
                out.push_str(",\n");
            }
            let _ = write!(
                out,
                "    {{\"key\": \"{key}\", \"width\": {w}, \"height\": {h}, \"file\": \"{file}\"}}"
            );
        }
        out.push_str("\n  ]\n}\n");
        fs::write(self.out_dir.join("textures_manifest.json"), out)?;
        Ok(())
    }
}
