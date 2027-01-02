//! Shared generated fixture encoder. The platform owner retains surface,
//! device/queue, acquired target and submission/presentation responsibility.
use anyhow::{Context, Result, ensure};

use crate::{
    Extent,
    hy::generated::{Background, Frame, HEIGHT, Rect, WIDTH},
};

const SHADER: &str = r#"
@vertex fn vert(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
    let vertices = array(vec2f(-1, -1), vec2f(3, -1), vec2f(-1, 3));
    return vec4f(vertices[i], 0, 1);
}
@fragment fn frag() -> @location(0) vec4f {
    return vec4f(0, 1, 0, 1);
}
@fragment fn frag_blue() -> @location(0) vec4f {
    return vec4f(0, 0, 1, 1);
}
@fragment fn frag_red() -> @location(0) vec4f {
    return vec4f(1, 0, 0, 1);
}
"#;

/// Minimal generated fixture pipeline shared by platform owners. No surface,
/// swapchain, CPU readback or queue submission is owned by this type.
pub struct FixtureRenderer {
    pipeline: wgpu::RenderPipeline,
}

impl FixtureRenderer {
    pub fn new(device: &wgpu::Device, format: wgpu::TextureFormat) -> Self {
        let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("native smoke fixture"),
            source: wgpu::ShaderSource::Wgsl(SHADER.into()),
        });
        let pipeline = solid_pipeline(device, format, &shader, "frag");
        Self { pipeline }
    }

    /// Encode the same fixture into a caller-owned texture view. The caller
    /// proves its actual extent/format and coordinates its live target epoch.
    /// This function records commands only; it never submits or presents.
    pub fn encode(
        &self,
        encoder: &mut wgpu::CommandEncoder,
        view: &wgpu::TextureView,
        extent: Extent,
        draw_right: bool,
    ) -> Result<()> {
        let (x, width) = scissor(extent, draw_right).context("zero-sized fixture target")?;
        let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
            color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                view,
                depth_slice: None,
                resolve_target: None,
                ops: wgpu::Operations {
                    load: wgpu::LoadOp::Clear(wgpu::Color::RED),
                    store: wgpu::StoreOp::Store,
                },
            })],
            ..Default::default()
        });
        pass.set_pipeline(&self.pipeline);
        pass.set_scissor_rect(x, 0, width, extent.height);
        pass.draw(0..3, 0..1);
        Ok(())
    }
}

fn solid_pipeline(
    device: &wgpu::Device,
    format: wgpu::TextureFormat,
    shader: &wgpu::ShaderModule,
    fragment: &str,
) -> wgpu::RenderPipeline {
    device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
        label: Some("native smoke rectangle"),
        layout: None,
        vertex: wgpu::VertexState {
            module: shader,
            entry_point: Some("vert"),
            buffers: &[],
            compilation_options: Default::default(),
        },
        primitive: Default::default(),
        depth_stencil: None,
        multisample: Default::default(),
        fragment: Some(wgpu::FragmentState {
            module: shader,
            entry_point: Some(fragment),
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

/// Generated Hy fixture uses the same solid geometry encoder, not a new
/// surface owner or an original-game renderer. All visual choices originate
/// in the actual interpreter's retained Frame.
pub struct HyFixtureRenderer {
    blue: wgpu::RenderPipeline,
    red: wgpu::RenderPipeline,
    glyph: wgpu::RenderPipeline,
}
impl HyFixtureRenderer {
    pub fn new(device: &wgpu::Device, format: wgpu::TextureFormat) -> Self {
        let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("native generated Hy solid geometry"),
            source: wgpu::ShaderSource::Wgsl(SHADER.into()),
        });
        Self {
            blue: solid_pipeline(device, format, &shader, "frag_blue"),
            red: solid_pipeline(device, format, &shader, "frag_red"),
            glyph: solid_pipeline(device, format, &shader, "frag"),
        }
    }
    pub fn drawable(extent: Extent) -> bool {
        hy_viewport(extent).is_some()
    }
    pub fn encode(
        &self,
        encoder: &mut wgpu::CommandEncoder,
        view: &wgpu::TextureView,
        extent: Extent,
        frame: &Frame,
    ) -> Result<()> {
        let viewport =
            hy_viewport(extent).context("generated Hy needs at least 128x96 meaningful pixels")?;
        let rectangles = frame
            .rects
            .iter()
            .map(|rect| {
                scale_hy_rect(viewport, *rect).context("invalid generated logical rectangle")
            })
            .collect::<Result<Vec<_>>>()?;
        let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
            color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                view,
                depth_slice: None,
                resolve_target: None,
                ops: wgpu::Operations {
                    load: wgpu::LoadOp::Clear(wgpu::Color::BLACK),
                    store: wgpu::StoreOp::Store,
                },
            })],
            ..Default::default()
        });
        pass.set_pipeline(match frame.background {
            Background::Blue => &self.blue,
            Background::Red => &self.red,
        });
        pass.set_scissor_rect(viewport.x, viewport.y, viewport.width, viewport.height);
        pass.draw(0..3, 0..1);
        pass.set_pipeline(&self.glyph);
        for r in rectangles {
            ensure!(r.width > 0 && r.height > 0, "scaled generated glyph absent");
            pass.set_scissor_rect(r.x, r.y, r.width, r.height);
            pass.draw(0..3, 0..1);
        }
        Ok(())
    }
}

fn hy_viewport(extent: Extent) -> Option<Rect> {
    let (w, h) = (u64::from(extent.width), u64::from(extent.height));
    let (vw, vh) = if w * 3 <= h * 4 {
        (w, w * 3 / 4)
    } else {
        (h * 4 / 3, h)
    };
    (vw >= 128 && vh >= 96).then_some(Rect {
        x: ((w - vw) / 2) as u32,
        y: ((h - vh) / 2) as u32,
        width: vw as u32,
        height: vh as u32,
    })
}

fn scale_hy_rect(viewport: Rect, rect: Rect) -> Option<Rect> {
    let x1 = rect.x.checked_add(rect.width)?;
    let y1 = rect.y.checked_add(rect.height)?;
    if rect.width == 0 || rect.height == 0 || x1 > WIDTH || y1 > HEIGHT {
        return None;
    }
    let scale = |v: u32, span: u32, total: u32| -> u32 {
        (u64::from(v) * u64::from(span) / u64::from(total)) as u32
    };
    let left = scale(rect.x, viewport.width, WIDTH);
    let right = scale(x1, viewport.width, WIDTH);
    let top = scale(rect.y, viewport.height, HEIGHT);
    let bottom = scale(y1, viewport.height, HEIGHT);
    (right > left && bottom > top).then_some(Rect {
        x: viewport.x + left,
        y: viewport.y + top,
        width: right - left,
        height: bottom - top,
    })
}

fn scissor(extent: Extent, draw_right: bool) -> Option<(u32, u32)> {
    if extent.width == 0 || extent.height == 0 {
        return None;
    }
    let half = (extent.width / 2).max(1);
    Some((if draw_right { extent.width - half } else { 0 }, half))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn generated_scissor_matches_existing_even_odd_and_single_pixel_geometry() {
        for (width, left, right) in [
            (16, (0, 8), (8, 8)),
            (5, (0, 2), (3, 2)),
            (1, (0, 1), (0, 1)),
        ] {
            let extent = Extent { width, height: 8 };
            assert_eq!(scissor(extent, false), Some(left));
            assert_eq!(scissor(extent, true), Some(right));
        }
        for extent in [
            Extent {
                width: 0,
                height: 8,
            },
            Extent {
                width: 16,
                height: 0,
            },
        ] {
            assert_eq!(scissor(extent, false), None);
            assert_eq!(scissor(extent, true), None);
        }
    }
    #[test]
    fn generated_hy_letterbox_and_small_glyphs_preserve_meaningful_geometry() {
        let wide = hy_viewport(Extent {
            width: 640,
            height: 360,
        })
        .unwrap();
        assert_eq!(
            wide,
            Rect {
                x: 80,
                y: 0,
                width: 480,
                height: 360
            }
        );
        let tall = hy_viewport(Extent {
            width: 320,
            height: 640,
        })
        .unwrap();
        assert_eq!(
            tall,
            Rect {
                x: 0,
                y: 200,
                width: 320,
                height: 240
            }
        );
        let small = hy_viewport(Extent {
            width: 128,
            height: 96,
        })
        .unwrap();
        assert!(
            hy_viewport(Extent {
                width: 127,
                height: 96
            })
            .is_none()
        );
        assert!(
            hy_viewport(Extent {
                width: 128,
                height: 95
            })
            .is_none()
        );
        let glyph = scale_hy_rect(
            small,
            Rect {
                x: 40,
                y: 178,
                width: 4,
                height: 4,
            },
        )
        .unwrap();
        assert!(glyph.width > 0 && glyph.height > 0);
        assert!(
            scale_hy_rect(
                small,
                Rect {
                    x: 319,
                    y: 0,
                    width: 2,
                    height: 1
                }
            )
            .is_none()
        );
        assert!(
            scale_hy_rect(
                small,
                Rect {
                    x: 0,
                    y: 0,
                    width: 0,
                    height: 1
                }
            )
            .is_none()
        );
    }
}
