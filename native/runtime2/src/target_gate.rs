//! Owner-local native presentation target epoch prototype (Urgal #927 P3).
//! No platform handles, GPU draining, Flutter dependencies or asynchronous acknowledgments.
#![forbid(unsafe_code)]

use std::{marker::PhantomData, rc::Rc};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Extent {
    pub width: u32,
    pub height: u32,
}

struct Live<T> {
    epoch: u64,
    extent: Extent,
    target: T,
}

/// Only the session owner may mutate the gate and use the target.
/// Even a thread-safe T must not make this owner transferable.
///
/// ```compile_fail,E0277
/// use urgal_native_runtime::TargetGate;
/// fn requires_send<T: Send>() {}
/// requires_send::<TargetGate<u8>>();
/// ```
pub struct TargetGate<T> {
    watermark: u64,
    live: Option<Live<T>>,
    _owner: PhantomData<Rc<()>>,
}

impl<T> TargetGate<T> {
    pub fn new() -> Self {
        Self {
            watermark: 0,
            live: None,
            _owner: PhantomData,
        }
    }

    /// Epochs are positive, monotone, and must never wrap or be reused.
    /// Failure returns the caller's resource, unchanged in ownership.
    pub fn attach(&mut self, epoch: u64, extent: Extent, target: T) -> Result<(), T> {
        if epoch <= self.watermark || self.live.is_some() {
            return Err(target);
        }
        self.watermark = epoch;
        self.live = Some(Live {
            epoch,
            extent,
            target,
        });
        Ok(())
    }

    /// Resize is exact-epoch only; zero in either dimension suspends drawing.
    pub fn resize(&mut self, epoch: u64, extent: Extent) -> bool {
        let Some(live) = self.live.as_mut().filter(|live| live.epoch == epoch) else {
            return false;
        };
        live.extent = extent;
        true
    }

    /// Retire an epoch or any earlier epoch. Cleanup may arrive before attach.
    /// A returned resource is no longer reachable via the gate. Its owner must
    /// stop submitting to it, drain outstanding GPU work and drop the resource
    /// before acknowledging platform cleanup. Merely calling this method is
    /// NOT a GPU drain or permission to acknowledge cleanup.
    pub fn retire_through(&mut self, epoch: u64) -> Option<T> {
        if epoch == 0 {
            return None;
        }
        self.watermark = self.watermark.max(epoch);
        if self.live.as_ref().is_some_and(|live| live.epoch <= epoch) {
            self.live.take().map(|live| live.target)
        } else {
            None
        }
    }

    /// Synchronous borrow gate, not a presentation receipt. Caller must not
    /// export target clones or asynchronously submit work outside owner control.
    pub fn draw<R>(
        &mut self,
        epoch: u64,
        extent: Extent,
        draw: impl FnOnce(&mut T) -> R,
    ) -> Option<R> {
        let live = self.live.as_mut()?;
        if live.epoch != epoch || live.extent != extent || extent.width == 0 || extent.height == 0 {
            return None;
        }
        Some(draw(&mut live.target))
    }
}

impl<T> Default for TargetGate<T> {
    fn default() -> Self {
        Self::new()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::Cell;

    const SIZE: Extent = Extent {
        width: 800,
        height: 600,
    };
    const NEXT_SIZE: Extent = Extent {
        width: 1920,
        height: 1080,
    };

    #[test]
    fn cleanup_before_attach_and_duplicates_cannot_resurrect() {
        let mut gate = TargetGate::new();
        assert_eq!(gate.retire_through(0), None);
        assert_eq!(gate.retire_through(2), None);
        assert_eq!(gate.attach(0, SIZE, 10), Err(10));
        assert_eq!(gate.attach(1, SIZE, 11), Err(11));
        assert_eq!(gate.attach(2, SIZE, 12), Err(12));
        assert_eq!(gate.attach(3, SIZE, 13), Ok(()));
        assert_eq!(gate.retire_through(2), None);
        assert_eq!(gate.draw(3, SIZE, |t| *t), Some(13));
        assert_eq!(gate.retire_through(3), Some(13));
        assert_eq!(gate.retire_through(3), None);
        assert_eq!(gate.attach(3, SIZE, 14), Err(14));
        assert_eq!(gate.attach(4, SIZE, 15), Ok(()));
    }

    #[test]
    fn overlap_refuses_without_mutating_watermark_or_dropping_target() {
        let mut gate = TargetGate::new();
        assert_eq!(gate.attach(1, SIZE, 1), Ok(()));
        assert_eq!(gate.attach(5, NEXT_SIZE, 5), Err(5));
        assert_eq!(gate.draw(1, SIZE, |t| *t), Some(1));
        assert_eq!(gate.retire_through(1), Some(1));
        assert_eq!(gate.attach(2, SIZE, 2), Ok(()));
    }

    #[test]
    fn stale_resize_and_cleanup_do_not_touch_newer_target() {
        let mut gate = TargetGate::new();
        assert_eq!(gate.attach(1, SIZE, 1), Ok(()));
        assert_eq!(gate.retire_through(1), Some(1));
        assert_eq!(gate.attach(2, SIZE, 2), Ok(()));
        assert!(!gate.resize(1, NEXT_SIZE));
        assert!(!gate.resize(3, NEXT_SIZE));
        assert_eq!(gate.retire_through(1), None);
        assert_eq!(gate.draw(1, SIZE, |_| panic!("stale draw")), None::<()>);
        assert_eq!(gate.draw(2, SIZE, |t| *t), Some(2));
        assert_eq!(
            gate.draw(2, NEXT_SIZE, |_| panic!("wrong extent")),
            None::<()>
        );
    }

    #[test]
    fn suspended_extent_refuses_draw_until_exact_resize() {
        let mut gate = TargetGate::new();
        let zero_width = Extent {
            width: 0,
            height: 600,
        };
        let zero_height = Extent {
            width: 800,
            height: 0,
        };
        assert_eq!(gate.attach(1, zero_width, 1), Ok(()));
        assert_eq!(
            gate.draw(1, zero_width, |_| panic!("suspended draw")),
            None::<()>
        );
        assert!(gate.resize(1, SIZE));
        assert_eq!(gate.draw(1, SIZE, |t| *t), Some(1));
        assert!(gate.resize(1, zero_height));
        assert_eq!(
            gate.draw(1, zero_height, |_| panic!("suspended draw")),
            None::<()>
        );
        assert!(gate.resize(1, NEXT_SIZE));
        assert_eq!(
            gate.draw(1, NEXT_SIZE, |t| {
                *t += 1;
                *t
            }),
            Some(2)
        );
    }

    #[test]
    fn future_cleanup_is_monotone_and_max_does_not_wrap() {
        let mut gate = TargetGate::new();
        assert_eq!(gate.attach(1, SIZE, 1), Ok(()));
        assert_eq!(gate.retire_through(10), Some(1));
        assert_eq!(gate.retire_through(5), None);
        assert_eq!(gate.attach(10, SIZE, 10), Err(10));
        assert_eq!(gate.attach(u64::MAX, SIZE, 11), Ok(()));
        assert_eq!(gate.retire_through(u64::MAX), Some(11));
        assert_eq!(gate.attach(1, SIZE, 1), Err(1));
        assert_eq!(gate.attach(u64::MAX, SIZE, 12), Err(12));
    }

    #[test]
    fn resource_return_and_drop_counts_are_exact() {
        #[derive(Debug)]
        struct Counted(Rc<Cell<usize>>);
        impl Drop for Counted {
            fn drop(&mut self) {
                self.0.set(self.0.get() + 1);
            }
        }
        let drops = Rc::new(Cell::new(0));
        let mut gate = TargetGate::new();
        gate.attach(1, SIZE, Counted(Rc::clone(&drops))).unwrap();
        let rejected = gate
            .attach(2, SIZE, Counted(Rc::clone(&drops)))
            .unwrap_err();
        assert_eq!(drops.get(), 0);
        drop(rejected);
        assert_eq!(drops.get(), 1);
        let retired = gate.retire_through(1).unwrap();
        assert_eq!(drops.get(), 1);
        assert!(gate.retire_through(1).is_none());
        drop(retired); // represents explicit owner teardown, not a GPU drain test
        assert_eq!(drops.get(), 2);
        gate.attach(2, SIZE, Counted(Rc::clone(&drops))).unwrap();
        drop(gate);
        assert_eq!(drops.get(), 3);
    }
}
