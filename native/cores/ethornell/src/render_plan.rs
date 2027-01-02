// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

use ethornell_vm::{
    HostBitmapWork, HostBitmapWorkExecutor, HostPlanTexture, HostRenderPlan, HostTexturePixels,
    HostTextureSink,
    core::{EthornellError, Result as VmResult},
    image::DecodedImage,
    render::{HostPlanBlend, RenderCommand, TextureHandle, TextureId},
};
use serde_json::{Value, json};
use std::{
    borrow::Cow,
    cell::{Cell, RefCell},
    collections::BTreeMap,
    rc::Rc,
    sync::Arc,
};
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

fn unrecovered_blend_error(selector: i32, draw_index: usize) -> (Cow<'static, str>, i32) {
    (
        Cow::Owned(format!(
            "unrecovered native blend selector {selector} (draw {draw_index})"
        )),
        URGAL_CORE_ERR_UNSUPPORTED,
    )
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
    ) -> Result<PlanFrame, (Cow<'static, str>, i32)> {
        if self.failed || plan.sequence() <= self.last_sequence {
            return Err((
                Cow::Borrowed("stale native draw plan"),
                URGAL_CORE_ERR_INTERNAL,
            ));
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
    ) -> Result<PlanFrame, (Cow<'static, str>, i32)> {
        const BAD: (Cow<'static, str>, i32) = (
            Cow::Borrowed("invalid native draw plan"),
            URGAL_CORE_ERR_INTERNAL,
        );
        let state = self.store.borrow();
        if state.failed || plan.stream_id() != state.textures.stream() || plan.sequence() == 0 {
            return Err(BAD);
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
        // Preserve the actual numeric selector and ordered draw ordinal, not
        // script text, texture names, pixels or private asset paths. Strict
        // IR still refuses the entire unproved frame and does not replay.
        if let Some((draw_index, selector)) =
            plan.commands()
                .iter()
                .enumerate()
                .find_map(|(index, entry)| match entry.blend {
                    Some(HostPlanBlend::Unrecovered(raw)) => Some((index, raw)),
                    _ => None,
                })
        {
            return Err(unrecovered_blend_error(selector, draw_index));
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
                return Err((
                    Cow::Borrowed("texture content key collision"),
                    URGAL_CORE_ERR_INTERNAL,
                ));
            }
        }
        let draws = plan.commands().iter().enumerate().map(|(draw_index, entry)| {
            Ok(match &entry.draw {
                RenderCommand::Clear { color } if entry.blend.is_none() => {
                    json!({"op":"clear","color":color})
                }
                RenderCommand::NativeRgbxPrefixGradient{radius,clamp_edges,..}
                    if entry.blend.is_none()&&(1..=256).contains(radius)=>{
                    json!({"op":"native_rgbx_prefix_gradient","profile":"bgi16562_rgbx_horizontal",
                        "radius":radius,"clamp_edges":clamp_edges})
                }
                RenderCommand::NativeRgbxPrefixAffine{axis,..}
                    if entry.blend.is_none()&&axis.destination==[0,0,width as i32,height as i32]&&axis.source_format==1
                        &&!axis.direct_alpha&&axis.kind==ethornell_vm::render::NativeFixed16Kind::BackgroundCopy
                        &&axis.row_deform.is_none()&&axis.source_mix.is_none()&&axis.color_filters.is_none()=>{
                    json!({"op":"native_rgbx_prefix_affine","profile":"bgi16562_rgbx_partition_invariant_fixed16",
                        "start":axis.start_q16,"step_x":axis.step_x_q16,"step_y":axis.step_y_q16,
                        "filter":if axis.bilinear_q4{"bilinear_q4"}else{"nearest"}})
                }
                RenderCommand::NativeRgbxPrefixDisplacement{displacement,..} if entry.blend.is_none()&&
                    (1..=256).contains(&displacement.level)=>{
                    let map_entry=|id|->Result<Value,_>{
                        let source=by_id.get(&id).ok_or(BAD)?;
                        Ok(json!({"texture":source.frame().key(),"texture_id":source.info().id,
                            "revision":source.info().revision.to_string(),"format":4}))
                    };
                    json!({"op":"native_rgbx_prefix_displacement","profile":"bgi16562_rgbx_displacement",
                        "map":map_entry(displacement.map_texture)?,"second":displacement.second_texture.map(map_entry).transpose()?,
                        "level":displacement.level,"bilinear":displacement.bilinear})
                }
                RenderCommand::NativeRgbxPrefixRipple{vector,..}=>{
                    let map=by_id.get(&vector.map_texture).ok_or(BAD)?;
                    let waves=by_id.get(&vector.wave_texture).ok_or(BAD)?;
                    let bg=vector.background.ok_or(BAD)?;
                    json!({"op":"native_rgbx_prefix_ripple","profile":"bgi16562_rgbx_ripple",
                        "wave_count":vector.wave_count,"clip_xy":vector.clip_xy,"filter":if bg.bilinear{"bilinear_q4"}else{"nearest"},
                        "map":{"texture":map.frame().key(),"texture_id":map.info().id,"revision":map.info().revision.to_string()},
                        "waves":{"texture":waves.frame().key(),"texture_id":waves.info().id,"revision":waves.info().revision.to_string()}})
                },
                RenderCommand::NativeRgbxPrefixFeedback{owner,epoch,alpha,..}
                    if entry.blend.is_none()&&*epoch!=0&&*alpha<=256=>{
                    json!({"op":"native_rgbx_prefix_feedback","profile":"bgi16562_rgbx_feedback",
                        "owner":owner,"epoch":epoch.to_string(),"alpha":alpha})
                }
                RenderCommand::DrawTexture {
                    texture, x,y,width,height, src_x,src_y,src_width,src_height,
                    opacity, ignore_source_alpha, rotation_degrees, destination_quad,
                    linear_sampling, clip, blend_mode, native_rgbx_parameter, native_rgbx_raw_profile, native_rgbx_transition, native_rgbx_mask, native_rgbx_fixed16_sample,native_rgbx_vector_sample,native_rgbx_horizontal_filter,native_rgbx_mosaic,native_rgbx_displacement,native_rgbx_perspective, ..
                } => {
                    let tex = by_id.get(texture).ok_or(BAD)?;
                    let blend = match entry.blend {
                        Some(HostPlanBlend::Replace) => "replace",
                        Some(HostPlanBlend::SourceOver) => "source_over",
                        Some(HostPlanBlend::Additive) => "additive",
                        Some(HostPlanBlend::Subtractive) => "subtractive",
                        Some(HostPlanBlend::ConstantInterpolation) => "constant_interpolation",
                        Some(HostPlanBlend::LegacyRgbAlpha7) => "legacy_rgb_alpha7",
                        Some(HostPlanBlend::LegacyRgbxArithmetic) => "legacy_rgbx_arithmetic",
                        Some(HostPlanBlend::LegacyRgbxCopyInterpolation) => "legacy_rgbx_copy_interpolation",
                        Some(HostPlanBlend::LegacyRgbxFade) => "legacy_rgbx_fade",
                        Some(HostPlanBlend::LegacyRgbxMaskChannel) => "legacy_rgbx_mask_channel",
                        Some(HostPlanBlend::LegacyRgbxTransition) => "legacy_rgbx_transition",
                        Some(HostPlanBlend::LegacyRgbxMasked) => "legacy_rgbx_masked",
                        Some(HostPlanBlend::LegacyRgbxSpriteMask) => "legacy_rgbx_sprite_mask",
                        Some(HostPlanBlend::LegacyRgbxBinaryArgbGate) => "legacy_rgbx_binary_argb_gate",
                        Some(HostPlanBlend::Unrecovered(raw)) => return Err(unrecovered_blend_error(raw, draw_index)),
                        None => return Err(BAD),
                    };
                    let secondary = native_rgbx_transition.map(|transition| {
                        let texture = by_id.get(&transition.secondary_texture).ok_or(BAD)?;
                        use ethornell_vm::render::NativeRgbxTransitionKind;
                        let mut receipt=json!({"texture":texture.frame().key(),"texture_id":texture.info().id,
                            "revision":texture.info().revision.to_string(),"src":transition.secondary_src,"mix":transition.mix});
                        receipt["kind"]=json!(match transition.kind{
                            NativeRgbxTransitionKind::DirectArgb=>"direct_argb",
                            NativeRgbxTransitionKind::RgbCache=>"rgb_cache",
                            NativeRgbxTransitionKind::ArgbCache{reciprocal_texture}=>{
                                let profile=by_id.get(&reciprocal_texture).ok_or(BAD)?;
                                receipt["profile"]=json!("argb_q7_bgi16562_amd_q12");
                                receipt["reciprocal"]=json!({"texture":profile.frame().key(),"texture_id":profile.info().id,
                                    "revision":profile.info().revision.to_string()});
                                "argb_cache"
                            }
                        });
                        if let Some(filters)=transition.color_filters{
                            let source=by_id.get(&filters.coefficient_texture).ok_or(BAD)?;
                            receipt["color_filters"]=json!({"texture":source.frame().key(),"texture_id":source.info().id,
                                "revision":source.info().revision.to_string(),"count":filters.count});
                        }
                        Ok::<_,(Cow<'static,str>,i32)>(receipt)
                    }).transpose()?;
                    let mask=native_rgbx_mask.map(|mask| {
                        let source=by_id.get(&mask.mask_texture).ok_or(BAD)?;
                        use ethornell_vm::render::NativeRgbxMaskKind;
                        let mut value=json!({"texture":source.frame().key(),"texture_id":source.info().id,
                            "revision":source.info().revision.to_string(),"src":mask.mask_src,"format":3});
                        match mask.kind{
                            NativeRgbxMaskKind::Backf{coefficient_texture}=>{
                                let table=by_id.get(&coefficient_texture).ok_or(BAD)?;
                                value["coefficients"]=json!({"texture":table.frame().key(),"texture_id":table.info().id,"revision":table.info().revision.to_string()});
                            }
                            NativeRgbxMaskKind::Sprite{source_format,threshold,shift,direct,color_filters}=>{
                                value["kind"]=json!("sprite");value["source_format"]=json!(source_format);
                                value["threshold"]=json!(threshold);value["shift"]=json!(shift);value["direct"]=json!(direct);
                                if let Some(filters)=color_filters{
                                    let source=by_id.get(&filters.coefficient_texture).ok_or(BAD)?;
                                    value["color_filters"]=json!({"texture":source.frame().key(),"texture_id":source.info().id,
                                        "revision":source.info().revision.to_string(),"count":filters.count});
                                }
                            }
                            NativeRgbxMaskKind::PlainAux{source_format,mask_format,color_filters}=>{
                                value["kind"]=json!("plain_aux");value["source_format"]=json!(source_format);value["format"]=json!(mask_format);
                                if let Some(filters)=color_filters{
                                    let source=by_id.get(&filters.coefficient_texture).ok_or(BAD)?;
                                    value["color_filters"]=json!({"texture":source.frame().key(),"texture_id":source.info().id,"revision":source.info().revision.to_string(),"count":filters.count});
                                }
                            }
                            NativeRgbxMaskKind::BinaryArgbGate{direct}=>{
                                value["kind"]=json!("binary_argb_gate");value["direct"]=json!(direct);
                            }
                        }
                        Ok::<_,(Cow<'static,str>,i32)>(value)
                    }).transpose()?;
                    let fixed16=native_rgbx_fixed16_sample.map(|axis|{
                        let row=axis.row_deform.map(|row|{
                            let table=by_id.get(&row.coefficient_texture).ok_or(BAD)?;
                            Ok::<_,(Cow<'static,str>,i32)>(json!({"texture":table.frame().key(),"texture_id":table.info().id,
                                "revision":table.info().revision.to_string(),"virtual_extent":row.virtual_extent}))
                        }).transpose()?;
                        let mut value=json!({"kind":match axis.kind{
                            ethornell_vm::render::NativeFixed16Kind::Sprite=>"affine_fixed16",
                            ethornell_vm::render::NativeFixed16Kind::SpritePlainColorFilter=>"affine_color_filter_plain",
                            ethornell_vm::render::NativeFixed16Kind::BackgroundCopy=>"background_fixed16",
                            ethornell_vm::render::NativeFixed16Kind::BackgroundLayer=>"backml_fixed16",
                            ethornell_vm::render::NativeFixed16Kind::BackgroundDirectLayer=>"backml_direct_fixed16",
                            ethornell_vm::render::NativeFixed16Kind::BackgroundDirectArgbScaled=>"backml_argb_scaled_fixed16",
                            ethornell_vm::render::NativeFixed16Kind::BackgroundDirectArgbFull=>"backml_argb_full_fixed16",
                            ethornell_vm::render::NativeFixed16Kind::BackgroundLayerBgi16562=>"backml_bgi16562_fixed16",
                        },"destination":axis.destination,"start":axis.start_q16,
                            "step_x":axis.step_x_q16,"step_y":axis.step_y_q16,"source_format":axis.source_format,
                            "direct_alpha":axis.direct_alpha,"filter":if axis.bilinear_q4{"bilinear_q4"}else{"nearest"}});
                        if let Some(row)=row{value["row_deform"]=row;}
                        if let Some(mix)=axis.source_mix{
                            let second=by_id.get(&mix.secondary_texture).ok_or(BAD)?;
                            let mut receipt=json!({"texture":second.frame().key(),"texture_id":second.info().id,
                                "revision":second.info().revision.to_string(),"mix":mix.mix});
                            if let Some(id)=mix.reciprocal_texture{
                                let profile=by_id.get(&id).ok_or(BAD)?;
                                receipt["profile"]=json!("argb_q7_bgi16562_amd_q12");
                                receipt["reciprocal"]=json!({"texture":profile.frame().key(),"texture_id":profile.info().id,
                                    "revision":profile.info().revision.to_string()});
                            }
                            value["source_mix"]=receipt;
                        }
                        if let Some(filters)=axis.color_filters{
                            let coefficients=by_id.get(&filters.coefficient_texture).ok_or(BAD)?;
                            value["color_filters"]=json!({"texture":coefficients.frame().key(),"texture_id":coefficients.info().id,
                                "revision":coefficients.info().revision.to_string(),"count":filters.count});
                        }
                        Ok::<_,(Cow<'static,str>,i32)>(value)
                    }).transpose()?;
                    let vector=native_rgbx_vector_sample.map(|vector|{
                        let map=by_id.get(&vector.map_texture).ok_or(BAD)?;
                        let waves=by_id.get(&vector.wave_texture).ok_or(BAD)?;
                        let mut value=json!({"kind":"vector_q16_q4","clip_xy":vector.clip_xy,
                            "wave_count":vector.wave_count,
                            "map":{"texture":map.frame().key(),"texture_id":map.info().id,"revision":map.info().revision.to_string()},
                            "waves":{"texture":waves.frame().key(),"texture_id":waves.info().id,"revision":waves.info().revision.to_string()}});
                        if let Some(bg)=vector.background{
                            value["kind"]=json!("background_vector");
                            value["source_translation"]=json!(bg.source_translation);
                            value["map_extent"]=json!(bg.map_extent);
                            value["filter"]=json!(if bg.bilinear{"bilinear_q4"}else{"nearest"});
                        }
                        Ok::<_,(Cow<'static,str>,i32)>(value)
                    }).transpose()?;
                    let displacement=native_rgbx_displacement.map(|displacement|{
                        let entry=|id|->Result<Value,_>{
                            let map=by_id.get(&id).ok_or(BAD)?;
                            Ok(json!({"texture":map.frame().key(),"texture_id":map.info().id,
                                "revision":map.info().revision.to_string(),"format":4}))
                        };
                        Ok::<_,(Cow<'static,str>,i32)>(json!({"kind":"displacement","map":entry(displacement.map_texture)?,
                            "second":displacement.second_texture.map(entry).transpose()?,"level":displacement.level,
                            "bilinear":displacement.bilinear}))
                    }).transpose()?;
                    let perspective=native_rgbx_perspective.map(|perspective|{
                        let entry=|id|->Result<Value,_>{
                            let source=by_id.get(&id).ok_or(BAD)?;
                            Ok(json!({"texture":source.frame().key(),"texture_id":source.info().id,
                                "revision":source.info().revision.to_string()}))
                        };
                        let deformation=perspective.row_deform.map(|deform|{
                            let mut receipt=entry(deform.coefficient_texture)?;
                            receipt["virtual_extent"]=json!(deform.virtual_extent);
                            Ok::<_,(Cow<'static,str>,i32)>(receipt)
                        }).transpose()?;
                        let source_mix=perspective.source_mix.map(|mix|{
                            let mut receipt=entry(mix.secondary_texture)?;
                            receipt["mix"]=json!(mix.mix);
                            if let Some(id)=mix.reciprocal_texture{
                                receipt["profile"]=json!("argb_q7_bgi16562_amd_q12");
                                receipt["reciprocal"]=entry(id)?;
                            }
                            Ok::<_,(Cow<'static,str>,i32)>(receipt)
                        }).transpose()?;
                        let mut receipt=json!({"kind":"perspective_bgi16562_amd_q12",
                            "extent":perspective.extent,"source_format":perspective.source_format,
                            "direct":perspective.direct,"span_rows":perspective.span_rows,
                            "rows":entry(perspective.rows_texture)?,"reciprocal":entry(perspective.reciprocal_texture)?,
                            "row_deform":deformation,"source_mix":source_mix});
                        if let Some(filters)=perspective.color_filters{
                            let mut descriptor=entry(filters.coefficient_texture)?;
                            descriptor["count"]=json!(filters.count);
                            receipt["color_filters"]=descriptor;
                        }
                        Ok::<_,(Cow<'static,str>,i32)>(receipt)
                    }).transpose()?;
                    json!({
                        "op":"texture","texture":tex.frame().key(),"texture_id":tex.info().id,
                        "revision":tex.info().revision.to_string(),
                        "rect":[x,y,width,height],"src":[src_x,src_y,src_width,src_height],
                        "quad":destination_quad,"rotation_degrees":rotation_degrees,"clip":clip,
                        "opacity":opacity,"ignore_source_alpha":ignore_source_alpha,
                        "sampling":if *linear_sampling {"linear"} else {"nearest"},
                        "blend":blend,"native_blend":blend_mode,"rasterized_text":entry.rasterized_text,
                        "native_bitmap_format":if matches!(blend,"legacy_rgb_alpha7"|"legacy_rgbx_arithmetic"|"legacy_rgbx_copy_interpolation"|"legacy_rgbx_fade"|"legacy_rgbx_mask_channel"|"legacy_rgbx_transition"|"legacy_rgbx_masked"|"legacy_rgbx_sprite_mask"|"legacy_rgbx_binary_argb_gate") { Some(if *ignore_source_alpha {1} else {2}) } else { None },
                        "native_rgbx_secondary":secondary,
                        "native_rgbx_mask":mask,
                        "native_rgbx_raw_profile":native_rgbx_raw_profile.map(|profile|match profile{ethornell_vm::render::NativeRgbxRawProfile::Bgi16562ArgbToRgbx=>"bgi_16562_argb_to_rgbx"}),
                        "native_rgbx_fixed16_sample":fixed16,
                        "native_rgbx_vector_sample":vector,
                        "native_rgbx_horizontal_filter":native_rgbx_horizontal_filter.map(|filter|json!({
                            "kind":"horizontal_q16","level":filter.level,"clamp_edges":filter.clamp_edges})) ,
                        "native_rgbx_displacement":displacement,
                        "native_rgbx_perspective":perspective,
                        "native_rgbx_mosaic":native_rgbx_mosaic.map(|mosaic|json!({
                            "kind":"mosaic","level":mosaic.level,"average":mosaic.average,"transparency":mosaic.transparency})),
                        "native_bitmap_parameter":native_rgbx_transition.map(|transition|transition.parameter).or(*native_rgbx_parameter),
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
            "feedback_owners":plan.feedback_owners().iter().map(|(owner,epoch)|
                json!({"owner":owner,"epoch":epoch.to_string()})).collect::<Vec<_>>(),
            "retained_scene":plan.retained_scene(),"scene_sequence":plan.scene_sequence().to_string(),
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

struct BitmapWorkExecutor {
    owner: PlanHost,
    frame_hint: Rc<Cell<u64>>,
    callback: UrgalHostBitmapWorkCallbacksV1,
}

impl PlanHost {
    pub(super) fn bitmap_executor(
        &self,
        frame_hint: Rc<Cell<u64>>,
        callback: UrgalHostBitmapWorkCallbacksV1,
    ) -> Box<dyn HostBitmapWorkExecutor> {
        Box::new(BitmapWorkExecutor {
            owner: PlanHost {
                store: self.store.clone(),
                failed: false,
                last_sequence: 0,
            },
            frame_hint,
            callback,
        })
    }
}

impl HostBitmapWorkExecutor for BitmapWorkExecutor {
    fn execute(&mut self, mut request: HostBitmapWork<'_>) -> VmResult<DecodedImage> {
        let frame = self.frame_hint.get();
        let [width, height] = request.size;
        let bytes = (width as usize)
            .checked_mul(height as usize)
            .and_then(|n| n.checked_mul(4))
            .filter(|&n| n > 0 && n <= 64 * 1024 * 1024)
            .ok_or_else(|| vm_error("native bitmap work output budget"))?;
        if frame == 0 || request.id == 0 {
            return Err(vm_error("unowned native bitmap work generation"));
        }
        let mut out = vec![0; bytes];
        let lease = if request.retained {
            None
        } else {
            let mut sink = TextureSink(self.owner.store.clone());
            let (plan, ids) = request.build_plan(&mut sink)?;
            // The explicit readback plan borrows the same real texture store,
            // but does not move the normal published scene sequence.
            let result = self
                .owner
                .capture_inner(plan, frame)
                .map_err(|(message, _)| vm_error(message))
                .and_then(|packet| packet.acquire(frame).map_err(vm_error));
            for id in ids {
                sink.remove_texture(id);
            }
            Some(result?)
        };
        let wire = UrgalHostBitmapWorkRequestV1 {
            struct_size: std::mem::size_of::<UrgalHostBitmapWorkRequestV1>() as u32,
            kind: if request.retained {
                URGAL_HOST_BITMAP_WORK_RETAINED
            } else {
                URGAL_HOST_BITMAP_WORK_DRAW
            },
            request_id: request.id,
            frame_index: frame,
            width,
            height,
            draw_plan: lease.as_ref().map_or(std::ptr::null(), |lease| &lease.view),
            output_rgba8: out.as_mut_ptr(),
            output_len: bytes,
        };
        let call = self
            .callback
            .execute
            .ok_or_else(|| vm_error("missing native bitmap work callback"))?;
        let status = unsafe { call(self.callback.user_data, &wire) };
        if status != URGAL_CORE_OK {
            return Err(EthornellError::UnsupportedFormat(
                "native GPU script bitmap transaction was refused".into(),
            ));
        }
        if out.as_chunks::<4>().0.iter().any(|p| p[3] != 255) {
            return Err(vm_error(
                "native GPU script bitmap did not return normalized RGBX",
            ));
        }
        Ok(DecodedImage {
            width,
            height,
            rgba: out,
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
