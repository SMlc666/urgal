// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

use ethornell_vm::{
    HostPlanTexture, HostRenderPlan, HostTexturePixels, HostTextureSink,
    core::{EthornellError, Result as VmResult},
    image::DecodedImage,
    render::{HostPlanBlend, RenderCommand, TextureHandle, TextureId},
};
use serde_json::{Value, json};
use std::{cell::RefCell, collections::BTreeMap, rc::Rc, sync::Arc};
use urgal_core_host::{
    abi::*,
    render::{
        HOST_TEXTURE_LIMITS, MAX_RENDER_IR_BYTES, PixelLease, PixelProjection, RenderIrLease,
        RenderTextureSource, RevisionTextureLease, RevisionTextureStore, TextureRevision,
    },
};

struct EthImage;
impl PixelProjection<DecodedImage> for EthImage {
    fn rgba(image: &DecodedImage) -> &[u8] {
        &image.rgba
    }
}

fn vm_error(error: impl std::fmt::Display) -> EthornellError {
    EthornellError::Other(error.to_string())
}
fn id32(id: TextureId) -> VmResult<u32> {
    u32::try_from(id)
        .ok()
        .filter(|&id| id != 0)
        .ok_or_else(|| vm_error("invalid native texture identity"))
}
fn to_revision(desc: HostPlanTexture) -> VmResult<TextureRevision> {
    Ok(TextureRevision {
        stream: desc.stream,
        id: id32(desc.id)?,
        revision: desc.revision,
        width: desc.width,
        height: desc.height,
        opaque: desc.opaque,
    })
}
fn to_descriptor(desc: TextureRevision) -> HostPlanTexture {
    HostPlanTexture {
        stream: desc.stream,
        id: u64::from(desc.id),
        revision: desc.revision,
        width: desc.width,
        height: desc.height,
        opaque: desc.opaque,
    }
}

struct Store {
    textures: RevisionTextureStore,
    failed: bool,
}
struct TextureSink(Rc<RefCell<Store>>);

impl HostTextureSink for TextureSink {
    fn stream_id(&self) -> u64 {
        self.0.borrow().textures.stream()
    }
    fn cache_byte_limit(&self) -> usize {
        self.0.borrow().textures.limits().max_bytes
    }
    fn reserve_texture_bytes(&self, bytes: usize, temporary: usize) -> VmResult<()> {
        let state = self.0.borrow();
        if state.failed {
            return Err(vm_error("texture owner failed"));
        }
        state
            .textures
            .reserve_new_bytes(bytes, temporary)
            .map_err(vm_error)
    }
    fn put_texture(
        &mut self,
        previous: Option<&TextureHandle>,
        pixels: HostTexturePixels<'_>,
        opaque: bool,
    ) -> VmResult<TextureHandle> {
        let mut state = self.0.borrow_mut();
        if state.failed {
            return Err(vm_error("texture owner failed"));
        }
        let previous = previous
            .map(|handle| {
                state
                    .textures
                    .info(id32(handle.id)?)
                    .filter(|info| info.width == handle.width && info.height == handle.height)
                    .ok_or_else(|| vm_error("stale native texture handle"))
            })
            .transpose()?;
        let image = pixels.image();
        let [width, height] = [image.width, image.height];
        state
            .textures
            .check_put(previous, width, height, image.rgba.len())
            .map_err(vm_error)?;
        // Native graph images are borrowed mutable VM resources; snapshot once
        // on a real revision. Glyph ownership is transferred without copying.
        // The common store, rather than the upstream VM, owns both lifetimes.
        let image = Arc::new(match pixels {
            HostTexturePixels::Borrowed(image) => image.clone(),
            HostTexturePixels::Owned(image) => image,
        });
        let pixels = PixelLease::from_arc::<_, EthImage>(image);
        let info = state
            .textures
            .put(previous, width, height, pixels, opaque)
            .map_err(vm_error)?;
        Ok(TextureHandle {
            id: u64::from(info.id),
            width,
            height,
        })
    }
    fn remove_texture(&mut self, id: TextureId) {
        let mut state = self.0.borrow_mut();
        let removed = id32(id)
            .ok()
            .and_then(|id| state.textures.info(id))
            .is_some_and(|info| state.textures.remove(info).is_ok());
        if !removed {
            state.failed = true;
        }
    }
    fn texture_info(&self, id: TextureId) -> Option<HostPlanTexture> {
        let state = self.0.borrow();
        if state.failed {
            return None;
        }
        state.textures.info(id32(id).ok()?).map(to_descriptor)
    }
}

pub(super) struct PlanHost {
    store: Rc<RefCell<Store>>,
    pub(super) failed: bool,
    last_sequence: u64,
}

impl PlanHost {
    pub(super) fn new() -> Result<(Self, Box<dyn HostTextureSink>), i32> {
        let textures =
            RevisionTextureStore::new(HOST_TEXTURE_LIMITS).map_err(|_| URGAL_CORE_ERR_INTERNAL)?;
        let store = Rc::new(RefCell::new(Store {
            textures,
            failed: false,
        }));
        Ok((
            Self {
                store: store.clone(),
                failed: false,
                last_sequence: 0,
            },
            Box::new(TextureSink(store)),
        ))
    }

    pub(super) fn capture(
        &mut self,
        plan: HostRenderPlan,
        frame_index: u64,
    ) -> Result<PlanFrame, (&'static str, i32)> {
        if self.failed || plan.sequence() <= self.last_sequence {
            return Err(("stale native draw plan", URGAL_CORE_ERR_INTERNAL));
        }
        let result = self.capture_inner(plan, frame_index);
        match &result {
            Ok(frame) => self.last_sequence = frame.sequence,
            Err(_) => self.failed = true,
        }
        result
    }

    fn capture_inner(
        &self,
        plan: HostRenderPlan,
        frame_index: u64,
    ) -> Result<PlanFrame, (&'static str, i32)> {
        const BAD: (&str, i32) = ("invalid native draw plan", URGAL_CORE_ERR_INTERNAL);
        const UNSUPPORTED: (&str, i32) = (
            "unrecovered native blend selector",
            URGAL_CORE_ERR_UNSUPPORTED,
        );
        let state = self.store.borrow();
        if state.failed || plan.stream_id() != state.textures.stream() || plan.sequence() == 0 {
            return Err(BAD);
        }
        if plan.has_unrecovered_blend() {
            return Err(UNSUPPORTED);
        }
        let [width, height] = plan.size();
        if width == 0
            || height == 0
            || width > 8192
            || height > 8192
            || plan.commands().len() > 65_536
        {
            return Err(BAD);
        }
        let revisions = plan
            .textures()
            .iter()
            .copied()
            .map(to_revision)
            .collect::<VmResult<Vec<_>>>()
            .map_err(|_| BAD)?;
        let textures = state.textures.snapshot(&revisions).map_err(|_| BAD)?;
        let mut by_id = BTreeMap::new();
        let mut by_hash = BTreeMap::new();
        for tex in &textures {
            let descriptor = tex.info();
            let frame = tex.frame();
            if by_id.insert(u64::from(descriptor.id), tex).is_some() {
                return Err(BAD);
            }
            if let Some(prior) = by_hash.insert(frame.hash, frame)
                && !frame.matches(prior)
            {
                return Err(("texture content key collision", URGAL_CORE_ERR_INTERNAL));
            }
        }
        let draws = plan.commands().iter().map(|entry| {
            Ok(match &entry.draw {
                RenderCommand::Clear { color } if entry.blend.is_none() => {
                    json!({"op":"clear","color":color})
                }
                RenderCommand::DrawTexture {
                    texture, x,y,width,height, src_x,src_y,src_width,src_height,
                    opacity, ignore_source_alpha, rotation_degrees, destination_quad,
                    linear_sampling, clip, blend_mode, ..
                } => {
                    let tex = by_id.get(texture).ok_or(BAD)?;
                    let blend = match entry.blend {
                        Some(HostPlanBlend::Replace) => "replace",
                        Some(HostPlanBlend::SourceOver) => "source_over",
                        Some(HostPlanBlend::Additive) => "additive",
                        Some(HostPlanBlend::Subtractive) => "subtractive",
                        Some(HostPlanBlend::ConstantInterpolation) => "constant_interpolation",
                        Some(HostPlanBlend::Unrecovered(_)) => return Err(UNSUPPORTED),
                        None => return Err(BAD),
                    };
                    json!({
                        "op":"texture","texture":tex.frame().key(),"texture_id":tex.info().id,
                        "revision":tex.info().revision.to_string(),
                        "rect":[x,y,width,height],"src":[src_x,src_y,src_width,src_height],
                        "quad":destination_quad,"rotation_degrees":rotation_degrees,"clip":clip,
                        "opacity":opacity,"ignore_source_alpha":ignore_source_alpha,
                        "sampling":if *linear_sampling {"linear"} else {"nearest"},
                        "blend":blend,"native_blend":blend_mode,"rasterized_text":entry.rasterized_text,
                    })
                }
                _ => return Err(BAD),
            })
        }).collect::<Result<Vec<Value>,_>>()?;
        // Neutral presentation contract: version and exact native frame owner,
        // no engine bytecode, glyph strings, native pointers or CPU framebuffer.
        let bytes = serde_json::to_vec(&json!({
            "schema":"urgal.render.affine.v1", "frame_index":frame_index,
            "sequence":plan.sequence().to_string(), "stream":plan.stream_id().to_string(),
            "logical_width":width, "logical_height":height, "forced":plan.forced(),
            "raster_wait":plan.raster_wait(), "commands":draws,
        }))
        .map_err(|_| BAD)?;
        if bytes.len() > MAX_RENDER_IR_BYTES {
            return Err(BAD);
        }
        Ok(PlanFrame {
            sequence: plan.sequence(),
            count: draws.len() as u32,
            bytes: Arc::new(bytes),
            textures,
        })
    }
}

pub(super) struct PlanFrame {
    sequence: u64,
    count: u32,
    bytes: Arc<Vec<u8>>,
    textures: Vec<RevisionTextureLease>,
}

impl PlanFrame {
    pub(super) fn acquire(&self, generation: u64) -> Result<RenderIrLease, i32> {
        RenderIrLease::new(
            2,
            self.count,
            generation,
            self.bytes.clone(),
            self.textures
                .iter()
                .map(|tex| RenderTextureSource::from_frame(tex.info().id, tex.frame()))
                .collect(),
        )
        .map_err(|_| URGAL_CORE_ERR_INTERNAL)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn external_sink_transfers_owned_pixels_and_snapshots_borrowed_revisions() {
        let (host, mut sink) = PlanHost::new().unwrap();
        let image = DecodedImage {
            width: 2,
            height: 2,
            rgba: vec![255; 16],
        };
        let ptr = image.rgba.as_ptr();
        let first = sink
            .put_texture(None, HostTexturePixels::Owned(image), true)
            .unwrap();
        let old = to_revision(sink.texture_info(first.id).unwrap()).unwrap();
        let lease = host.store.borrow().textures.snapshot(&[old]).unwrap();
        assert_eq!(lease[0].rgba().as_ptr(), ptr);
        let mut image = DecodedImage {
            width: 2,
            height: 2,
            rgba: vec![7; 16],
        };
        let second = sink
            .put_texture(Some(&first), HostTexturePixels::Borrowed(&image), false)
            .unwrap();
        assert_eq!(first.id, second.id);
        image.rgba.fill(9);
        let new = to_revision(sink.texture_info(second.id).unwrap()).unwrap();
        assert!(new.revision > old.revision);
        assert!(host.store.borrow().textures.snapshot(&[old]).is_err());
        let new_lease = host.store.borrow().textures.snapshot(&[new]).unwrap();
        assert_eq!(new_lease[0].rgba(), &[7; 16]);
        assert_eq!(lease[0].rgba(), &[255; 16]);
        sink.remove_texture(second.id);
        assert!(sink.texture_info(second.id).is_none());
        assert_eq!(new_lease[0].rgba(), &[7; 16]);
    }
}
