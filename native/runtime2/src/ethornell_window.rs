//! Desktop entry reuses the safe platform-independent generated Ethornell owner.
pub(crate) use urgal_native_runtime::ethornell_player::GeneratedEthornell;

#[cfg(test)]
mod tests {
    use super::*;
    use anyhow::{Context, Result, ensure};
    use std::time::Duration;
    use urgal_native_runtime::Extent;
    use urgal_native_runtime::Session;

    #[test]
    fn generated_ethornell_owner_stages_real_input_and_renders_directly() -> Result<()> {
        let instance =
            wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle().with_env());
        let adapter = pollster::block_on(instance.request_adapter(&Default::default()))?;
        let info = adapter.get_info();
        ensure!(
            info.device_type == wgpu::DeviceType::Cpu
                && info.name.to_ascii_lowercase().contains("llvmpipe"),
            "expected explicit CPU software GPU: {info:?}"
        );
        let (device, queue) = pollster::block_on(adapter.request_device(&Default::default()))?;
        let mut owner = Session::start(Duration::ZERO);
        let size = Extent {
            width: 320,
            height: 240,
        };
        let mut abandoned = GeneratedEthornell::open(
            &device,
            &queue,
            wgpu::TextureFormat::Rgba8Unorm,
            size,
            &owner.step(Duration::ZERO)?.context("cancelled bootstrap")?,
        )?;
        ensure!(
            !abandoned.ready()?,
            "initial clock seed was treated as ready"
        );
        ensure!(
            abandoned.presented(true, &adapter).is_err(),
            "unready owner fabricated present receipt"
        );

        abandoned.cancel_before_ready()?;
        let mut game = GeneratedEthornell::open(
            &device,
            &queue,
            wgpu::TextureFormat::Rgba8Unorm,
            size,
            &owner.step(Duration::ZERO)?.context("bootstrap")?,
        )?;
        ensure!(
            !game.ready()?,
            "first clock seed falsely marked authored readiness"
        );
        game.stage_enter(true)?;
        game.set_running(false)?;
        owner.set_running(false, Duration::ZERO)?;
        ensure!(
            game.pending_enter_edges().next().is_none() && !game.enter_is_held(),
            "pause retained staged input"
        );
        game.set_running(true)?;
        owner.set_running(true, Duration::from_secs(2))?;
        for ms in [2016, 2032, 2048] {
            let step = owner
                .step(Duration::from_millis(ms))?
                .context("resumed owner")?;
            ensure!(
                step.elapsed == Duration::from_millis(ms - 2000),
                "owner counted surface-loss suspension time"
            );
            game.step(&step)?;
        }
        ensure!(
            game.ready()?,
            "actual authored readiness title was not observed"
        );
        ensure!(
            game.cancel_before_ready().is_err(),
            "ready owner bypassed authored close"
        );

        ensure!(
            !game.stored()?,
            "cancelled input wrote actual upstream storage"
        );
        game.stage_enter(true)?;
        game.stage_enter(false)?;
        ensure!(
            game.pending_enter_edges().eq([true, false]),
            "ordinary edge order changed"
        );
        ensure!(!game.stored()?, "input dispatched before valid draw step");
        for ms in [2064, 2080, 2096] {
            game.step(
                &owner
                    .step(Duration::from_millis(ms))?
                    .context("valid owner step")?,
            )?;
        }
        ensure!(
            game.store_awaits_present() && game.stored()?,
            "missing actual store receipt before presentation"
        );
        // Real direct GPU submissions with the exact target. Exercise a
        // matching resize and a new surface-format attachment without a
        // synthetic `presented` marker; this test has no window/surface.
        for (size, format) in [
            (size, wgpu::TextureFormat::Rgba8Unorm),
            (
                Extent {
                    width: 160,
                    height: 120,
                },
                wgpu::TextureFormat::Rgba8Unorm,
            ),
            (
                Extent {
                    width: 160,
                    height: 120,
                },
                wgpu::TextureFormat::Bgra8UnormSrgb,
            ),
        ] {
            game.reconfigure(&device, &queue, format, size)?;
            let target = device.create_texture(&wgpu::TextureDescriptor {
                label: Some("generated Ethornell owner target"),
                size: wgpu::Extent3d {
                    width: size.width,
                    height: size.height,
                    depth_or_array_layers: 1,
                },
                mip_level_count: 1,
                sample_count: 1,
                dimension: wgpu::TextureDimension::D2,
                format,
                usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
                view_formats: &[],
            });
            let mut encoder = device.create_command_encoder(&Default::default());
            game.encode(&mut encoder, &target.create_view(&Default::default()))?;
            let submission = queue.submit([encoder.finish()]);
            device.poll(wgpu::PollType::Wait {
                submission_index: Some(submission),
                timeout: Some(Duration::from_secs(10)),
            })?;
        }
        game.close()?;
        println!(
            "direct generated Ethornell owner PASS backend={:?} targets=3 cancelled_input=1 input_to_store=1 closed=1",
            info.backend
        );
        Ok(())
    }
}
