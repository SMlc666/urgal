//! Native Entis source-qualified retained scene encoder and bounded generated
//! owner. Surface acquisition, queue submission and presentation stay with
//! the platform owner; no CPU frame or second graphics context.
use anyhow::{Context, Result, ensure};
use urgal_entis_native_adapter::host_scene::BlankWindowProjection;
use wgpu::util::DeviceExt;
// Separate per-region compute passes preserve a byte-quantized destination
// between authored layers. A conventional premultiplied hardware blend
// cannot reproduce source Color.blend over transparent destinations.
#[doc(hidden)]
pub const ENTIS_ALPHA_SHADER: &str = r#"
@group(0) @binding(0) var<storage,read_write> pixels:array<u32>;
@group(0) @binding(1) var<storage,read> params:array<u32>;
fn quant(v:f32, scale:f32)->u32 {
    let x=clamp(v*scale,0.0,scale);
    let lower=floor(x);
    return u32(lower)+select(0u,1u,x-lower>=0.5);
}
fn stored(v:f32)->f32 {return bitcast<f32>(bitcast<u32>(v));}
fn source_over(d:u32, rgb:vec3<u32>, opacity:u32, divisor:u32)->u32 {
    let a=bitcast<f32>(opacity);
    if (a==0.0) {return d;}
    let source=rgb.x | (rgb.y<<8u) | (rgb.z<<16u) | (255u<<24u);
    if (a==1.0) {return source;}
    // Dynamic divisor avoids baking a reciprocal-multiply approximation.
    let scale=f32(divisor);
    let da=f32((d>>24u)&255u)/scale;
    let rem=stored(1.0-a);
    let ar=stored(stored(da*rem)+a);
    var result=quant(ar,scale)<<24u;
    for(var channel=0u;channel<3u;channel+=1u){
        let dc=f32((d>>(channel*8u))&255u)/scale;
        let sc=f32(rgb[channel])/scale;
        let dp=stored(stored(dc*da)*rem);
        let sp=stored(sc*a);
        let value=stored(stored(dp+sp)/ar);
        result|=quant(value,scale)<<(channel*8u);
    }
    return result;
}
@compute @workgroup_size(8,8)
fn paint(@builtin(global_invocation_id) id:vec3<u32>){
    if id.x>=params[2]||id.y>=params[3] {return;}
    let index=(params[1]+id.y)*params[8]+params[0]+id.x;
    pixels[index]=source_over(pixels[index],vec3<u32>(params[4],params[5],params[6]),params[7],params[9]);
}
// Same deterministic, generated neutral inputs as the actual Godot probe.
// No destination frame is uploaded: each invocation creates its own test
// input, then executes the exact same arithmetic as ordinary paint.
@compute @workgroup_size(64)
fn probe(@builtin(global_invocation_id) id:vec3<u32>){
    let index=id.x;
    if index>=params[0]{return;}
    let k=index%98304u;
    let d=k*2654435761u;
    let c=d*1664525u+1013904223u;
    var n=1u+k%255u;
    var q=256u;
    if k%3u==1u{n*=1u+(k*131u)%255u;q=65536u;}
    let rgb=vec3<u32>(c&255u,(c>>8u)&255u,(c>>16u)&255u);
    if index>=98304u {
        let t=k%257u;
        let a=((256u-t)*255u+128u)/256u;
        n=256u;q=256u;
        if k%3u==1u {n=1u+(k*131u)%255u;}
        if k%3u==2u {n=(1u+k%255u)*(1u+(k*131u)%255u);q=65536u;}
        let effective=stored(stored(f32(a)/f32(params[9]))*stored(f32(n)/f32(q)));
        pixels[index]=source_over(d,rgb,bitcast<u32>(effective),params[9]);
    } else {
        pixels[index]=source_over(d,rgb,bitcast<u32>(f32(n)/f32(q)),params[9]);
    }
}
"#;

pub struct SceneEncoder {
    pipeline: wgpu::ComputePipeline,
}
impl SceneEncoder {
    pub fn new(device: &wgpu::Device) -> Self {
        let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("Entis source byte-state alpha"),
            source: wgpu::ShaderSource::Wgsl(ENTIS_ALPHA_SHADER.into()),
        });
        let pipeline = device.create_compute_pipeline(&wgpu::ComputePipelineDescriptor {
            label: Some("Entis source-over explicit byte quantization"),
            layout: None,
            module: &shader,
            entry_point: Some("paint"),
            compilation_options: Default::default(),
            cache: None,
        });
        Self { pipeline }
    }
    pub fn encode(
        &self,
        device: &wgpu::Device,
        encoder: &mut wgpu::CommandEncoder,
        target: &wgpu::Texture,
        plan: &BlankWindowProjection,
    ) -> Result<()> {
        ensure!(
            plan.extent[0] > 0
                && plan.extent[1] > 0
                && target.width() == plan.extent[0]
                && target.height() == plan.extent[1]
                && target.depth_or_array_layers() == 1
                && target.format() == wgpu::TextureFormat::Rgba8Unorm
                && target.usage().contains(wgpu::TextureUsages::COPY_DST),
            "incompatible Entis logical RGBA8 owner target"
        );
        let row = plan.extent[0]
            .checked_mul(4)
            .context("Entis logical row overflow")?
            .div_ceil(wgpu::COPY_BYTES_PER_ROW_ALIGNMENT)
            .checked_mul(wgpu::COPY_BYTES_PER_ROW_ALIGNMENT)
            .context("Entis logical aligned row overflow")?;
        let bytes = u64::from(row) * u64::from(plan.extent[1]);
        ensure!(
            bytes <= device.limits().max_storage_buffer_binding_size
                && bytes <= device.limits().max_buffer_size,
            "Entis logical GPU byte-state capacity"
        );

        let pixels = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("Entis GPU-only byte state"),
            size: bytes,
            usage: wgpu::BufferUsages::STORAGE
                | wgpu::BufferUsages::COPY_DST
                | wgpu::BufferUsages::COPY_SRC,
            mapped_at_creation: false,
        });
        encoder.clear_buffer(&pixels, 0, None);
        let layout = self.pipeline.get_bind_group_layout(0);
        for r in &plan.regions {
            ensure!(
                r.width > 0
                    && r.height > 0
                    && r.x
                        .checked_add(r.width)
                        .is_some_and(|x| x <= plan.extent[0])
                    && r.y
                        .checked_add(r.height)
                        .is_some_and(|y| y <= plan.extent[1]),
                "out-of-target alpha region"
            );
            let opacity = f32::from_bits(r.opacity_bits);
            ensure!(
                (0.0..=1.0).contains(&opacity)
                    && r.rgba[3] > 0
                    && opacity <= f32::from(r.rgba[3]) / 255.0,
                "unqualified source opacity"
            );
            let values = [
                r.x,
                r.y,
                r.width,
                r.height,
                u32::from(r.rgba[0]),
                u32::from(r.rgba[1]),
                u32::from(r.rgba[2]),
                r.opacity_bits,
                row / 4,
                255,
            ];
            let metadata = values
                .iter()
                .flat_map(|v| v.to_le_bytes())
                .collect::<Vec<_>>();
            let params = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
                label: Some("Entis rectangle metadata only"),
                contents: &metadata,
                usage: wgpu::BufferUsages::STORAGE,
            });
            let group = device.create_bind_group(&wgpu::BindGroupDescriptor {
                label: Some("Entis per-layer byte state"),
                layout: &layout,
                entries: &[
                    wgpu::BindGroupEntry {
                        binding: 0,
                        resource: pixels.as_entire_binding(),
                    },
                    wgpu::BindGroupEntry {
                        binding: 1,
                        resource: params.as_entire_binding(),
                    },
                ],
            });
            // A distinct pass per region orders GPU destination reads/writes
            // and commits the rounded RGBA8 state before the next layer.
            let mut pass = encoder.begin_compute_pass(&wgpu::ComputePassDescriptor {
                label: Some("Entis ordered source layer"),
                ..Default::default()
            });
            pass.set_pipeline(&self.pipeline);
            pass.set_bind_group(0, &group, &[]);
            pass.dispatch_workgroups(r.width.div_ceil(8), r.height.div_ceil(8), 1);
        }
        encoder.copy_buffer_to_texture(
            wgpu::TexelCopyBufferInfo {
                buffer: &pixels,
                layout: wgpu::TexelCopyBufferLayout {
                    offset: 0,
                    bytes_per_row: Some(row),
                    rows_per_image: Some(plan.extent[1]),
                },
            },
            target.as_image_copy(),
            wgpu::Extent3d {
                width: plan.extent[0],
                height: plan.extent[1],
                depth_or_array_layers: 1,
            },
        );
        Ok(())
    }
}

use crate::Extent;
use std::{cell::RefCell, rc::Rc, sync::OnceLock};
use urgal_entis_native_adapter::{
    host_scene::{HostScene, WindowRedrawRequest},
    pure_vm::{PureLoad, PureVm, Step},
    storage::Value,
};

const FIXTURE: &str = include_str!("../entis-adapter/tests/fixtures/native_owner_scene.hex");
pub const GENERATED_LOGICAL: Extent = Extent {
    width: 8,
    height: 6,
};
static FIXTURE_BYTES: OnceLock<Vec<u8>> = OnceLock::new();

fn fixture_bytes() -> &'static [u8] {
    FIXTURE_BYTES.get_or_init(|| {
        let (pairs, rest) = FIXTURE.trim().as_bytes().as_chunks::<2>();
        assert!(rest.is_empty(), "generated Entis CSX fixture hex");
        pairs
            .iter()
            .map(|pair| u8::from_str_radix(std::str::from_utf8(pair).unwrap(), 16).unwrap())
            .collect()
    })
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct FrameId {
    serial: u64,
    request: WindowRedrawRequest,
    stage: i64,
}

/// A pending actual native scene, not a platform presentation receipt.
pub struct PreparedEntisFrame {
    owner: Rc<()>,
    id: FrameId,
    plan: BlankWindowProjection,
}
impl PreparedEntisFrame {
    pub fn plan(&self) -> &BlankWindowProjection {
        &self.plan
    }
    pub fn request(&self) -> WindowRedrawRequest {
        self.id.request
    }
    pub fn stage(&self) -> i64 {
        self.id.stage
    }
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct EntisPresented {
    pub first_ready: bool,
    pub changed_revision: bool,
    pub request: WindowRedrawRequest,
    pub stage: i64,
}

/// Generated neutral authored entry bodies run in the native VM. Enter is
/// mapped to the fixture's named Advance entry by the platform host. It is
/// NOT a claim about Entis form/button input or an original game's input.
pub struct GeneratedEntis {
    owner: Rc<()>,
    vm: PureVm<'static>,
    redraws: Rc<RefCell<Vec<WindowRedrawRequest>>>,
    plan: BlankWindowProjection,
    stage: i64,
    next_serial: u64,
    pending: Option<FrameId>,
    presented: Option<WindowRedrawRequest>,
    closed: bool,
}

impl GeneratedEntis {
    pub fn open() -> Result<Self> {
        let redraws = Rc::new(RefCell::new(Vec::new()));
        let sink = redraws.clone();
        let PureLoad::Ready(mut vm) = PureVm::load_with_host_scene(
            fixture_bytes(),
            HostScene::new(move |request| sink.borrow_mut().push(request)),
            None,
        )
        .map_err(|e| anyhow::anyhow!("generated Entis load: {e:?}"))?
        else {
            anyhow::bail!("generated Entis initialization failed");
        };
        ensure!(redraws.borrow().is_empty(), "unexpected storage redraw");
        let plan = Self::entry(&mut vm, &redraws, "Start", 0)?;
        Ok(Self {
            owner: Rc::new(()),
            vm,
            redraws,
            plan,
            stage: 0,
            next_serial: 1,
            pending: None,
            presented: None,
            closed: false,
        })
    }
    fn entry(
        vm: &mut PureVm<'static>,
        redraws: &RefCell<Vec<WindowRedrawRequest>>,
        name: &str,
        stage: i64,
    ) -> Result<BlankWindowProjection> {
        ensure!(redraws.borrow().is_empty(), "stale generated Entis redraw");
        vm.start_entry(name, vec![])
            .map_err(|e| anyhow::anyhow!("Entis generated entry: {e:?}"))?;
        let mut halted = false;
        for _ in 0..128 {
            if vm
                .step()
                .map_err(|e| anyhow::anyhow!("Entis generated step: {e:?}"))?
                == Step::Halted
            {
                halted = true;
                break;
            }
        }
        ensure!(
            halted && vm.returned() == Some(&Value::Integer(stage)),
            "generated Entis entry returned wrong stage"
        );
        let events = std::mem::take(&mut *redraws.borrow_mut());
        let expected = WindowRedrawRequest {
            window: 1,
            revision: stage + 1,
        };
        ensure!(
            events == [expected],
            "generated Entis redraw revision differs"
        );
        let plan = vm
            .host_scene()
            .context("missing Entis scene")?
            .project_blank_window(expected)
            .map_err(|e| anyhow::anyhow!("Entis generated projection: {e:?}"))?;
        ensure!(
            plan.extent == [GENERATED_LOGICAL.width, GENERATED_LOGICAL.height],
            "generated Entis logical extent changed"
        );
        Ok(plan)
    }
    pub fn ready(&self) -> bool {
        !self.closed && self.presented.is_some()
    }
    pub fn stage(&self) -> i64 {
        self.stage
    }
    pub fn executed(&self) -> u64 {
        self.vm.executed()
    }
    pub fn prepare(&mut self, confirm: bool) -> Result<PreparedEntisFrame> {
        ensure!(
            !self.closed && self.pending.is_none(),
            "Entis owner is closed or already has a prepared frame"
        );
        if confirm {
            ensure!(
                self.ready() && self.stage < 2,
                "generated Entis input is outside source-anchored advances"
            );
            let stage = self.stage + 1;
            self.plan = Self::entry(&mut self.vm, &self.redraws, "Advance", stage)?;
            self.stage = stage;
        }
        let serial = self.next_serial;
        self.next_serial = serial
            .checked_add(1)
            .context("Entis frame serial exhausted")?;
        let id = FrameId {
            serial,
            request: self.plan.request,
            stage: self.stage,
        };
        self.pending = Some(id);
        Ok(PreparedEntisFrame {
            owner: self.owner.clone(),
            id,
            plan: self.plan.clone(),
        })
    }
    pub fn after_present(&mut self, frame: &PreparedEntisFrame) -> Result<EntisPresented> {
        ensure!(
            !self.closed && Rc::ptr_eq(&self.owner, &frame.owner) && self.pending == Some(frame.id),
            "stale or foreign Entis presentation"
        );
        let first_ready = self.presented.is_none();
        let changed_revision = self.presented != Some(frame.id.request);
        self.pending = None;
        self.presented = Some(frame.id.request);
        Ok(EntisPresented {
            first_ready,
            changed_revision,
            request: frame.id.request,
            stage: frame.id.stage,
        })
    }
    /// Called only after the platform retires its target and drains GPU work.
    /// No authored close behavior or save is simulated in this fixture.
    pub fn close(&mut self) {
        self.pending = None;
        self.closed = true;
    }
}

const BLIT_SHADER: &str = r#"
@group(0) @binding(0) var src:texture_2d<f32>;
@group(0) @binding(1) var<uniform> viewport:vec4u;
@vertex fn vert(@builtin(vertex_index) i:u32)->@builtin(position) vec4f {
 let p=array(vec2f(-1.0,-1.0),vec2f(3.0,-1.0),vec2f(-1.0,3.0));
 return vec4f(p[i],0.0,1.0);
}
fn byte_color(p:vec4f)->vec3f {
 let local=vec2u(p.xy)-viewport.xy;
 let dims=textureDimensions(src);
 let sample_pos=((2u*local+vec2u(1u))*dims)/(2u*viewport.zw);
 return textureLoad(src,vec2i(sample_pos),0).rgb;
}
@fragment fn frag(@builtin(position) p:vec4f)->@location(0) vec4f {
 return vec4f(byte_color(p),1.0);
}
@fragment fn frag_srgb(@builtin(position) p:vec4f)->@location(0) vec4f {
 let c=byte_color(p);
 // Byte-encoded logical source to linear before hardware sRGB target
 // encoding; no optional format-view downlevel capability required.
 let linear=select(c/12.92,pow((c+vec3f(0.055))/1.055,vec3f(2.4)),c>vec3f(0.04045));
 return vec4f(linear,1.0);
}
"#;

pub fn generated_viewport(extent: Extent) -> Option<[u32; 4]> {
    let (w, h) = (u64::from(extent.width), u64::from(extent.height));
    let (lw, lh) = (
        u64::from(GENERATED_LOGICAL.width),
        u64::from(GENERATED_LOGICAL.height),
    );
    // Wgpu target dimensions bounded so exact integer shader calculations
    // can't overflow. No fabricated zero-sized frame.
    if w > 16_384 || h > 16_384 {
        return None;
    }
    let (vw, vh) = if w * lh <= h * lw {
        (w, w * lh / lw)
    } else {
        (h * lw / lh, h)
    };
    (vw >= lw && vh >= lh).then_some([
        ((w - vw) / 2) as u32,
        ((h - vh) / 2) as u32,
        vw as u32,
        vh as u32,
    ])
}

/// GPU-only logical texture then nearest native display projection. The
/// renderer records commands; the shared target owner alone submits and
/// presents, and commits this cache only after its actual presentation.
pub struct WindowRenderer {
    owner: Option<Rc<()>>,
    scene: SceneEncoder,
    logical: wgpu::Texture,
    format: wgpu::TextureFormat,
    pipeline: wgpu::RenderPipeline,
    rendered: Option<WindowRedrawRequest>,
    pending: Option<FrameId>,
}
impl WindowRenderer {
    pub fn new(device: &wgpu::Device, format: wgpu::TextureFormat) -> Self {
        let logical = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("Entis retained logical GPU target"),
            size: wgpu::Extent3d {
                width: GENERATED_LOGICAL.width,
                height: GENERATED_LOGICAL.height,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: wgpu::TextureFormat::Rgba8Unorm,
            usage: wgpu::TextureUsages::COPY_DST
                | wgpu::TextureUsages::COPY_SRC
                | wgpu::TextureUsages::TEXTURE_BINDING,
            view_formats: &[],
        });
        Self {
            owner: None,
            scene: SceneEncoder::new(device),
            logical,
            format,
            pipeline: Self::blit_pipeline(device, format),
            rendered: None,
            pending: None,
        }
    }
    fn blit_pipeline(device: &wgpu::Device, format: wgpu::TextureFormat) -> wgpu::RenderPipeline {
        let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("Entis GPU nearest logical projection"),
            source: wgpu::ShaderSource::Wgsl(BLIT_SHADER.into()),
        });
        device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("Entis retained target blit"),
            layout: None,
            vertex: wgpu::VertexState {
                module: &shader,
                entry_point: Some("vert"),
                buffers: &[],
                compilation_options: Default::default(),
            },
            primitive: Default::default(),
            depth_stencil: None,
            multisample: Default::default(),
            fragment: Some(wgpu::FragmentState {
                module: &shader,
                entry_point: Some(if format.is_srgb() {
                    "frag_srgb"
                } else {
                    "frag"
                }),
                compilation_options: Default::default(),
                targets: &[Some(wgpu::ColorTargetState {
                    format,
                    blend: None,
                    write_mask: wgpu::ColorWrites::ALL,
                })],
            }),
            multiview_mask: None,
            cache: None,
        })
    }
    pub fn drawable(extent: Extent) -> bool {
        generated_viewport(extent).is_some()
    }
    pub fn resize_format(
        &mut self,
        device: &wgpu::Device,
        format: wgpu::TextureFormat,
    ) -> Result<()> {
        ensure!(
            self.pending.is_none(),
            "pending Entis frame during target-format replacement"
        );
        if self.format != format {
            self.pipeline = Self::blit_pipeline(device, format);
            self.format = format;
        }
        Ok(())
    }
    pub fn encode(
        &mut self,
        device: &wgpu::Device,
        encoder: &mut wgpu::CommandEncoder,
        target: &wgpu::TextureView,
        extent: Extent,
        frame: &PreparedEntisFrame,
    ) -> Result<bool> {
        ensure!(self.pending.is_none(), "uncommitted Entis GPU frame");
        ensure!(
            self.owner
                .as_ref()
                .is_none_or(|owner| Rc::ptr_eq(owner, &frame.owner)),
            "foreign Entis GPU frame"
        );
        let viewport = generated_viewport(extent).context("unqualified Entis physical extent")?;
        let redraw = self.rendered != Some(frame.id.request);
        if redraw {
            self.scene
                .encode(device, encoder, &self.logical, &frame.plan)?;
        }
        // Explicit sRGB decode in the format-specific shader lets GL
        // downlevel devices without optional texture views share the
        // same retained logical RGBA8 owner.
        let source = self.logical.create_view(&Default::default());
        let values = viewport
            .iter()
            .flat_map(|n| n.to_le_bytes())
            .collect::<Vec<_>>();
        let metadata = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
            label: Some("Entis display viewport metadata only"),
            contents: &values,
            usage: wgpu::BufferUsages::UNIFORM,
        });
        let layout = self.pipeline.get_bind_group_layout(0);
        let bind = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("Entis retained logical source"),
            layout: &layout,
            entries: &[
                wgpu::BindGroupEntry {
                    binding: 0,
                    resource: wgpu::BindingResource::TextureView(&source),
                },
                wgpu::BindGroupEntry {
                    binding: 1,
                    resource: metadata.as_entire_binding(),
                },
            ],
        });
        let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
            color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                view: target,
                depth_slice: None,
                resolve_target: None,
                ops: wgpu::Operations {
                    load: wgpu::LoadOp::Clear(wgpu::Color::BLACK),
                    store: wgpu::StoreOp::Store,
                },
            })],
            ..Default::default()
        });
        pass.set_pipeline(&self.pipeline);
        pass.set_scissor_rect(viewport[0], viewport[1], viewport[2], viewport[3]);
        pass.set_bind_group(0, &bind, &[]);
        pass.draw(0..3, 0..1);
        drop(pass);
        if self.owner.is_none() {
            self.owner = Some(frame.owner.clone());
        }
        self.pending = Some(frame.id);
        Ok(redraw)
    }
    pub fn after_present(&mut self, frame: &PreparedEntisFrame) -> Result<()> {
        ensure!(
            self.owner
                .as_ref()
                .is_some_and(|owner| Rc::ptr_eq(owner, &frame.owner))
                && self.pending == Some(frame.id),
            "stale or foreign Entis GPU frame commit"
        );
        self.pending = None;
        self.rendered = Some(frame.id.request);
        Ok(())
    }
}
