// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! A frame's referenced pixels, owned by their original immutable allocation.
//! Rendering and the C ABI use the same content keys; no oracle-only textures.

use siglus_scene_vm::assets::RgbaImage;
use siglus_scene_vm::emote::EmoteDecodedTexture;
use std::collections::BTreeMap;
use std::sync::Arc;
use urgal_core_host::render::{PixelLease, PixelProjection, VecRgba};

pub(crate) use urgal_core_host::render::ImageHashMemo;
#[cfg(test)]
pub(crate) use urgal_core_host::render::RECENT_IMAGE_HASHES;
pub use urgal_core_host::render::{FrameTexture, hash_rgba_image};

// Only this native image projection belongs to the Siglus adapter.
struct SpritePixels;
impl PixelProjection<RgbaImage> for SpritePixels {
    fn rgba(image: &RgbaImage) -> &[u8] {
        &image.rgba
    }
}
fn sprite_pixels(image: &Arc<RgbaImage>) -> PixelLease {
    PixelLease::from_arc::<_, SpritePixels>(image.clone())
}
#[cfg(test)]
pub(crate) fn hash_sprite(memo: &mut ImageHashMemo, image: &Arc<RgbaImage>) -> u64 {
    memo.hash_owner(&sprite_pixels(image), image.width, image.height)
}

#[derive(Default)]
pub(crate) struct FrameTextures {
    sprites: BTreeMap<u32, FrameTexture>, // Preserve the upstream ImageHandle's ABI id.
    materials: BTreeMap<u64, FrameTexture>, // Directly owned material with no ImageManager handle.
}
impl FrameTextures {
    pub(crate) fn sprite(
        &mut self,
        id: u32,
        image: &Arc<RgbaImage>,
        memo: Option<&mut ImageHashMemo>,
    ) -> u64 {
        self.sprites
            .entry(id)
            .or_insert_with(|| {
                FrameTexture::new(image.width, image.height, sprite_pixels(image), memo)
            })
            .hash
    }

    pub(crate) fn material(
        &mut self,
        t: &EmoteDecodedTexture,
        memo: Option<&mut ImageHashMemo>,
    ) -> Result<String, String> {
        let len = u64::from(t.width) * u64::from(t.height);
        if len == 0 || len.checked_mul(4) != Some(t.rgba.len() as u64) {
            return Err("invalid native E-mote texture dimensions or RGBA8 length".into());
        }
        let view = FrameTexture::new(
            t.width,
            t.height,
            PixelLease::from_arc::<_, VecRgba>(t.rgba.clone()),
            memo,
        );
        self.insert_material(view)
    }

    pub(crate) fn generated_mask(
        &mut self,
        image: &Arc<RgbaImage>,
        memo: Option<&mut ImageHashMemo>,
    ) -> Result<String, String> {
        let len = u64::from(image.width) * u64::from(image.height);
        if len == 0 || len.checked_mul(4) != Some(image.rgba.len() as u64) {
            return Err("invalid generated wipe mask dimensions or RGBA8 length".into());
        }
        let view = FrameTexture::new(image.width, image.height, sprite_pixels(image), memo);
        self.insert_material(view)
    }

    fn insert_material(&mut self, view: FrameTexture) -> Result<String, String> {
        let key = view.key();
        match self.materials.entry(view.hash) {
            std::collections::btree_map::Entry::Vacant(slot) => {
                slot.insert(view);
            }
            std::collections::btree_map::Entry::Occupied(slot) if !slot.get().matches(&view) => {
                return Err("ambiguous native material content key".into());
            }
            _ => {}
        }
        Ok(key)
    }

    pub(crate) fn into_lease(self) -> Result<Vec<(u32, FrameTexture)>, String> {
        // Material ids are lease-local. They must never shadow an ImageHandle,
        // even when a later pass registers an ordinary image with a high id.
        let ordinary = self.sprites.len();
        if ordinary <= 1 && self.materials.is_empty() {
            return Ok(self.sprites.into_iter().collect());
        }
        let mut textures: Vec<(u32, FrameTexture)> =
            Vec::with_capacity(ordinary + self.materials.len());
        let mut by_hash = BTreeMap::<u64, usize>::new();
        for (id, view) in self.sprites {
            // Preserve every native id; a repeated content key is shared only when its pixels agree.
            let index = *by_hash.entry(view.hash).or_insert(textures.len());
            if let Some((_, prior)) = textures.get(index)
                && !prior.matches(&view)
            {
                return Err("ambiguous native texture content key".into());
            }
            textures.push((id, view));
        }
        let mut free = u32::MAX;
        for view in self.materials.into_values() {
            if let Some(&index) = by_hash.get(&view.hash) {
                if !textures[index].1.matches(&view) {
                    return Err("ambiguous native texture content key".into());
                }
                continue;
            }
            while free > 0
                && textures[..ordinary]
                    .binary_search_by_key(&free, |(id, _)| *id)
                    .is_ok()
            {
                free -= 1;
            }
            if free == 0 {
                return Err("exhausted the native texture id space".into());
            }
            textures.push((free, view));
            free -= 1;
        }
        Ok(textures)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ordinary_descriptors_with_one_key_must_agree_without_losing_native_ids() {
        let image = |w: u32, fill: u8| {
            Arc::new(RgbaImage {
                width: w,
                height: 4 / w,
                center_x: 0,
                center_y: 0,
                rgba: vec![fill; 16],
            })
        };
        let first = image(2, 12);
        for (second, equal) in [
            (first.clone(), true),
            (image(2, 12), true),
            (image(2, 13), false),
            (image(1, 12), false),
        ] {
            let mut frame = FrameTextures::default();
            let hash = frame.sprite(3, &first, None);
            frame.sprite(9, &second, None);
            // Inject a duplicate catalog key, independent of the fingerprint implementation.
            frame.sprites.get_mut(&9).unwrap().hash = hash;
            match frame.into_lease() {
                Ok(rows) if equal => {
                    assert_eq!(rows.iter().map(|r| r.0).collect::<Vec<_>>(), [3, 9]);
                    assert!(rows.iter().all(|r| r.1.hash == hash));
                }
                Err(reason) if !equal => assert!(reason.contains("ambiguous")),
                _ => panic!("ambiguous ordinary descriptors must reject the complete frame"),
            }
        }
    }

    #[test]
    fn shared_keys_do_not_shadow_native_handles_or_keep_an_old_image_alive() {
        let colors = Arc::new(vec![93; 1024]);
        let mut t = EmoteDecodedTexture {
            width: 16,
            height: 16,
            rgba: colors.clone(),
        };
        let mut memo = ImageHashMemo::default();
        let mut all = FrameTextures::default();
        let hash16 = all.material(&t, Some(&mut memo)).unwrap();
        let sprite = Arc::new(RgbaImage {
            width: 16,
            height: 16,
            center_x: 0,
            center_y: 0,
            rgba: colors.as_ref().clone(),
        });
        let sprite_hash = all.sprite(u32::MAX, &sprite, Some(&mut memo));
        assert_eq!(format!("img_{sprite_hash:016x}"), hash16);
        t.width = 8;
        t.height = 32;
        let hash8 = all.material(&t, Some(&mut memo)).unwrap();
        assert_ne!(hash16, hash8, "shared bytes, different dimensions");
        assert_eq!(all.material(&t, Some(&mut memo)).unwrap(), hash8);
        let lease = all.into_lease().unwrap();
        assert_eq!(
            lease.len(),
            2,
            "sprite+same material must not publish duplicate bytes"
        );
        assert!(
            lease
                .iter()
                .any(|(id, v)| *id == u32::MAX && v.key() == hash16)
        );
        assert!(lease.iter().any(|(id, v)| *id != u32::MAX
            && v.key() == hash8
            && std::ptr::eq(v.rgba().as_ptr(), colors.as_ptr())));
        let witness = Arc::downgrade(&colors);
        drop((colors, t, lease));
        assert!(
            witness.upgrade().is_none(),
            "hash memo must not retain pixels after last lease"
        );
    }
}
