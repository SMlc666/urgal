//! Generated direct Ethornell frame admission. JNI keeps ownership of the
//! actual surface/queue; this helper never claims a window or GPU present.
//! An upstream step is irreversible. A dropped frame transaction permanently
//! poisons play instead of replaying input after a lost surface.
#![forbid(unsafe_code)]

use anyhow::{Context, Result, ensure};
use std::time::Duration;
use urgal_native_runtime::{Extent, Step, ethornell_player::GeneratedEthornell};

const MAX_INPUT_FOLLOWUPS: u8 = 8;
const MAX_START_FOLLOWUPS: u8 = 8;
// Pinned upstream RuntimeTraceApi defaults to graph_frame_interval_ms=16.
// The generated fixture does not override its authored cadence. Wait one
// real active-owner interval after the authored transition is observed so
// the pending redraw can reach the upstream retained-scene deadline.
const GENERATED_SCENE_INTERVAL: Duration = Duration::from_millis(16);

fn transition_frame_due(
    observed: &mut Option<Duration>,
    now: Duration,
    authored: bool,
    stored: bool,
) -> Result<bool> {
    if !authored {
        return Ok(false);
    }
    ensure!(stored, "authored transition without actual generated store");
    let first = *observed.get_or_insert(now);
    let elapsed = now
        .checked_sub(first)
        .context("generated owner visual clock regressed")?;
    Ok(elapsed >= GENERATED_SCENE_INTERVAL)
}

#[derive(Debug, PartialEq, Eq)]
pub enum Presented {
    Frame,
    Followup,
    InputStored,
}

#[derive(Default)]
pub struct DirectEthornell {
    game: Option<GeneratedEthornell>,
    poisoned: bool,
    first_presented: bool,
    input_pending: bool,
    transition_observed: Option<Duration>,
    followups: u8,
    startup_followups: u8,
}

pub struct DirectTarget<'a> {
    pub device: &'a wgpu::Device,
    pub queue: &'a wgpu::Queue,
    pub format: wgpu::TextureFormat,
    pub extent: Extent,
}

#[must_use = "the real surface must be presented or the generated owner remains quarantined"]
pub struct UncommittedFrame<'a> {
    owner: &'a mut DirectEthornell,
    committed: bool,
    elapsed: Duration,
}

impl DirectEthornell {
    pub fn is_poisoned(&self) -> bool {
        self.poisoned
    }

    /// Call only after the current surface texture is acquired and its epoch
    /// admitted. The Step is the actual owner clock, not a fixed test delta.
    pub fn encode<'a>(
        &'a mut self,
        target: DirectTarget<'_>,
        step: &Step,
        confirm: bool,
        encoder: &mut wgpu::CommandEncoder,
        view: &wgpu::TextureView,
    ) -> Result<UncommittedFrame<'a>> {
        ensure!(!self.poisoned, "direct Ethornell owner quarantined");
        if confirm {
            ensure!(
                self.first_presented && !self.input_pending,
                "generated input before readiness or while pending"
            );
            ensure!(
                !self
                    .game
                    .as_ref()
                    .context("missing generated owner")?
                    .stored()?,
                "generated fixture accepts only one ordinary Enter"
            );
        }
        ensure!(
            step.confirm_pressed == confirm,
            "generated owner edge receipt mismatch"
        );
        // No rollback is available. Any error or abandonment after this line
        // leaves the owner poisoned; only actual present can acknowledge it.
        self.poisoned = true;
        if let Some(game) = self.game.as_mut() {
            game.reconfigure(target.device, target.queue, target.format, target.extent)?;
            game.set_running(true)?;
            if confirm {
                game.stage_enter(true)?;
                game.stage_enter(false)?;
                self.input_pending = true;
                self.transition_observed = None;
                self.followups = 0;
            } else if self.input_pending {
                ensure!(
                    self.followups < MAX_INPUT_FOLLOWUPS,
                    "generated input did not reach upstream store within actual owner draws"
                );
                self.followups += 1;
            }
            game.step(step)?;
        } else {
            self.game = Some(GeneratedEthornell::open_colored(
                target.device,
                target.queue,
                target.format,
                target.extent,
                step,
            )?);
        }
        self.game
            .as_mut()
            .context("missing generated owner")?
            .encode(encoder, view)?;
        Ok(UncommittedFrame {
            owner: self,
            committed: false,
            elapsed: step.elapsed,
        })
    }

    /// Call after the actual target has been drained/retired. Pending input
    /// cannot be replayed into a new epoch. A poisoned owner may still close.
    pub fn suspend(&mut self) -> Result<()> {
        self.poisoned |= self.input_pending;
        if let Some(game) = self.game.as_mut() {
            game.set_running(false)?;
        }
        Ok(())
    }

    /// Explicit upstream close; this is cleanup, not a play success receipt.
    pub fn close(mut self) -> Result<bool> {
        self.poisoned |= self.input_pending;
        if let Some(mut game) = self.game.take() {
            game.close()?;
        }
        Ok(!self.poisoned)
    }
}

impl UncommittedFrame<'_> {
    /// Invoke only after actual queue.present in the JNI owner. No epoch
    /// cleanup may be acknowledged before this call: the caller holds the
    /// actual operation barrier through final admission, present and receipt.
    pub fn after_actual_present(mut self, adapter: &wgpu::Adapter) -> Result<Presented> {
        let game = self
            .owner
            .game
            .as_mut()
            .context("missing generated owner")?;
        let ready = game.ready()?;
        let stored = game.store_awaits_present() && game.stored()?;
        ensure!(
            !stored || self.owner.input_pending,
            "upstream stored without pending generated input"
        );
        if !ready {
            ensure!(
                !self.owner.input_pending && !stored,
                "input before authored generated start"
            );
            ensure!(
                self.owner.startup_followups < MAX_START_FOLLOWUPS,
                "generated startup did not reach actual authored readiness"
            );
            self.owner.startup_followups += 1;
            self.owner.poisoned = false;
            self.committed = true;
            return Ok(Presented::Followup);
        }
        let input_complete = self.owner.input_pending
            && transition_frame_due(
                &mut self.owner.transition_observed,
                self.elapsed,
                game.input_visual_authored()?,
                stored,
            )?;
        game.presented_after_store_admission(!self.owner.first_presented, adapter, input_complete)?;
        self.owner.first_presented = true;
        self.owner.poisoned = false;
        self.committed = true;
        if input_complete {
            self.owner.input_pending = false;
            self.owner.transition_observed = None;
            Ok(Presented::InputStored)
        } else if self.owner.input_pending {
            Ok(Presented::Followup)
        } else {
            Ok(Presented::Frame)
        }
    }
}

impl Drop for UncommittedFrame<'_> {
    fn drop(&mut self) {
        if !self.committed {
            self.owner.poisoned = true;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use urgal_native_runtime::Session;

    #[test]
    fn generated_store_waits_for_authored_transition_and_real_owner_deadline() -> Result<()> {
        let mut seen = None;
        let t = Duration::from_millis;
        assert!(!transition_frame_due(&mut seen, t(17), false, true)?);
        assert_eq!(seen, None);
        assert!(transition_frame_due(&mut seen, t(17), true, false).is_err());
        assert!(!transition_frame_due(&mut seen, t(17), true, true)?);
        assert!(!transition_frame_due(&mut seen, t(32), true, true)?);
        assert!(transition_frame_due(&mut seen, t(16), true, true).is_err());
        assert!(transition_frame_due(&mut seen, t(33), true, true)?);
        Ok(())
    }

    #[test]
    fn actual_encoded_upstream_frame_abandonment_is_not_retryable() -> Result<()> {
        let instance =
            wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle().with_env());
        let adapter = pollster::block_on(instance.request_adapter(&Default::default()))?;
        let info = adapter.get_info();
        ensure!(
            info.device_type == wgpu::DeviceType::Cpu
                && info.name.to_ascii_lowercase().contains("llvmpipe"),
            "expected explicit software adapter"
        );
        let (device, queue) = pollster::block_on(adapter.request_device(&Default::default()))?;
        let format = wgpu::TextureFormat::Rgba8Unorm;
        let extent = Extent {
            width: 320,
            height: 240,
        };
        let texture = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("generated abandoned target"),
            size: wgpu::Extent3d {
                width: extent.width,
                height: extent.height,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
            view_formats: &[],
        });
        let target = || DirectTarget {
            device: &device,
            queue: &queue,
            extent,
            format,
        };
        let mut owner = DirectEthornell::default();
        let mut clock = Session::start(Duration::ZERO);
        let mut encoder = device.create_command_encoder(&Default::default());
        let view = texture.create_view(&Default::default());
        let first = clock.step(Duration::ZERO)?.context("owner clock")?;
        // A stale unsolicited input before readiness refuses without mutation.
        assert!(
            owner
                .encode(target(), &first, true, &mut encoder, &view)
                .is_err()
        );
        assert!(!owner.is_poisoned());
        // Exercise the exact direct upstream render encoder. Offscreen GPU
        // submission is not window presentation; drop the uncommitted token.
        let pending = owner.encode(target(), &first, false, &mut encoder, &view)?;
        let submission = queue.submit([encoder.finish()]);
        device.poll(wgpu::PollType::Wait {
            submission_index: Some(submission),
            timeout: Some(Duration::from_secs(10)),
        })?;
        drop(pending);
        assert!(owner.is_poisoned());
        let mut encoder = device.create_command_encoder(&Default::default());
        assert!(
            owner
                .encode(target(), &first, false, &mut encoder, &view)
                .is_err()
        );
        owner.suspend()?;
        // The first upstream step seeded the clock without executing the
        // authored close mode. We must report unverified upstream close.
        let error = owner
            .close()
            .expect_err("pre-ready close cannot be verified");
        assert!(
            error.to_string().contains("did not close explicitly"),
            "{error:#}"
        );
        // No call to after_actual_present or fabricated GPU/window receipt.
        Ok(())
    }
}
