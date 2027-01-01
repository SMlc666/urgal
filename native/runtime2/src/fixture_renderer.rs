//! Shared generated fixture encoder. The platform owner retains surface,
//! device/queue, acquired target and submission/presentation responsibility.
use anyhow::{Context, Result};

use crate::Extent;

const SHADER: &str = r#"
@vertex fn vert(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
    let vertices = array(vec2f(-1, -1), vec2f(3, -1), vec2f(-1, 3));
    return vec4f(vertices[i], 0, 1);
}
@fragment fn frag() -> @location(0) vec4f {
    return vec4f(0, 1, 0, 1);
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
        let pipeline = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("native smoke rectangle"),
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
                entry_point: Some("frag"),
                compilation_options: Default::default(),
                targets: &[Some(wgpu::ColorTargetState {
                    format,
                    blend: None,
                    write_mask: wgpu::ColorWrites::ALL,
                })],
            }),
            multiview_mask: None,
            cache: None,
        });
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
}
