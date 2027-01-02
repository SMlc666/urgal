//! Scalar process-local admission; no native window or device is stored here.
#![forbid(unsafe_code)]

use std::{
    sync::{Mutex, TryLockError},
    thread,
    time::{Duration, Instant},
};

pub(crate) const OK: i32 = 0;
pub(crate) const STALE: i32 = 1;
pub(crate) const RETRY: i32 = 2;
pub(crate) const REPLACE: i32 = 3;
pub(crate) const INVALID: i32 = -1;
pub(crate) const GPU: i32 = -2;
pub(crate) const QUARANTINED: i32 = -3;
pub(crate) const OWNER: i32 = -4;
pub(crate) const PANIC: i32 = -5;

pub(crate) const MAX_EXTENT: u32 = 4096;
pub(crate) fn valid_extent(width: i32, height: i32, device_limit: u32) -> bool {
    let limit = MAX_EXTENT.min(device_limit);
    [width, height]
        .into_iter()
        .all(|value| u32::try_from(value).is_ok_and(|value| value != 0 && value <= limit))
}

pub(crate) struct Lifetime {
    active: u64,
    last: u64,
    watermark: u64,
    quarantined: bool,
}

impl Lifetime {
    pub(crate) const fn new() -> Self {
        Self {
            active: 0,
            last: 0,
            watermark: 0,
            quarantined: false,
        }
    }
    pub(crate) fn start(&mut self, id: u64) -> i32 {
        if id == 0 {
            return INVALID;
        }
        if self.quarantined {
            return QUARANTINED;
        }
        if self.active != 0 || id <= self.last {
            return OWNER;
        }
        self.active = id;
        self.last = id;
        self.watermark = 0;
        OK
    }
    pub(crate) fn owns(&self, id: u64) -> bool {
        id != 0 && self.active == id
    }
    pub(crate) fn draw_status(&self, id: u64, epoch: u64) -> i32 {
        if !self.owns(id) || epoch <= self.watermark {
            return STALE;
        }
        if self.quarantined { QUARANTINED } else { OK }
    }
    /// Publish retirement immediately. A true platform cleanup may upgrade the
    /// exact latest app retirement to a synchronous operation barrier.
    pub(crate) fn invalidate(&mut self, id: u64, epoch: u64, platform: bool) -> i32 {
        if !self.owns(id) {
            return STALE;
        }
        if epoch == 0 {
            return INVALID;
        }
        if epoch <= self.watermark {
            return if platform && epoch == self.watermark {
                OK
            } else {
                STALE
            };
        }
        self.watermark = epoch;
        OK
    }
    pub(crate) fn may_retire(&self, id: u64, epoch: u64) -> bool {
        self.owns(id) && epoch != 0 && epoch <= self.watermark
    }
    pub(crate) fn quarantine(&mut self, id: u64) {
        if self.owns(id) {
            self.quarantined = true;
        }
    }
    #[cfg(any(feature = "ethornell-generated", feature = "entis-generated"))]
    pub(crate) fn is_quarantined(&self, id: u64) -> bool {
        self.owns(id) && self.quarantined
    }
    /// Only the owning worker calls after it has actually drained/dropped all
    /// targets. Quarantine is sticky until process restart.
    pub(crate) fn finish(&mut self, id: u64) -> i32 {
        if !self.owns(id) {
            return STALE;
        }
        self.active = 0;
        OK
    }
}

/// Short admission barrier, not a GPU wait. A held or poisoned operation
/// guard must never be mistaken for a cleanup acknowledgment.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub(crate) enum BarrierResult {
    Clear,
    Deadline,
    Poisoned,
}

pub(crate) fn await_operation_barrier(lock: &Mutex<()>, timeout: Duration) -> BarrierResult {
    let start = Instant::now();
    loop {
        match lock.try_lock() {
            Ok(_guard) => return BarrierResult::Clear,
            Err(TryLockError::Poisoned(_)) => return BarrierResult::Poisoned,
            Err(TryLockError::WouldBlock) => {
                if start.elapsed() >= timeout {
                    return BarrierResult::Deadline;
                }
                thread::sleep(Duration::from_millis(1));
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn stale_session_and_epoch_never_reopen_retired_admission() {
        let mut life = Lifetime::new();
        assert_eq!(life.start(4), OK);
        assert_eq!(life.invalidate(4, 9, false), OK);
        assert!(life.may_retire(4, 9));
        assert_eq!(life.draw_status(4, 9), STALE);
        assert_eq!(life.invalidate(4, 7, false), STALE);
        assert_eq!(life.draw_status(4, 10), OK);
        assert_eq!(life.finish(4), OK);
        assert_eq!(life.start(4), OWNER);
        assert_eq!(life.start(5), OK);
        assert_eq!(life.invalidate(4, 100, false), STALE);
        assert_eq!(life.draw_status(5, 1), OK);
    }
    #[test]
    fn quarantine_blocks_draw_and_future_sessions_but_permits_verified_teardown() {
        let mut life = Lifetime::new();
        assert_eq!(life.start(1), OK);
        assert_eq!(life.invalidate(1, 2, false), OK);
        life.quarantine(1);
        assert_eq!(life.draw_status(1, 3), QUARANTINED);
        assert!(life.may_retire(1, 2));
        assert_eq!(life.finish(1), OK);
        assert_eq!(life.start(2), QUARANTINED);
    }
    #[test]
    fn operation_barrier_refuses_held_and_poisoned_guards() {
        let guard = Mutex::new(());
        let held = guard.lock().unwrap();
        assert_eq!(
            await_operation_barrier(&guard, Duration::ZERO),
            BarrierResult::Deadline
        );
        drop(held);
        assert_eq!(
            await_operation_barrier(&guard, Duration::ZERO),
            BarrierResult::Clear
        );
        let _ = std::panic::catch_unwind(|| {
            let _held = guard.lock().unwrap();
            panic!("generated unavailable guard");
        });
        assert_eq!(
            await_operation_barrier(&guard, Duration::ZERO),
            BarrierResult::Poisoned
        );
    }
    #[test]
    fn app_retirement_publishes_while_owner_busy_and_platform_can_upgrade_exact_epoch() {
        let mut life = Lifetime::new();
        let operation = Mutex::new(());
        let held = operation.lock().unwrap();
        assert_eq!(life.start(1), OK);
        assert_eq!(life.invalidate(1, 2, false), OK); // no wait for held operation
        assert_eq!(life.draw_status(1, 2), STALE);
        assert!(life.may_retire(1, 2));
        assert_eq!(life.invalidate(1, 2, false), STALE);
        assert_eq!(life.invalidate(1, 2, true), OK); // caller must now await real barrier
        assert_eq!(
            await_operation_barrier(&operation, Duration::ZERO),
            BarrierResult::Deadline
        );
        drop(held);
        assert_eq!(
            await_operation_barrier(&operation, Duration::ZERO),
            BarrierResult::Clear
        );
        assert_eq!(life.invalidate(1, 3, false), OK);
        assert_eq!(life.invalidate(1, 2, true), STALE);
        assert_eq!(life.invalidate(9, 3, true), STALE);
        assert_eq!(life.draw_status(1, 3), STALE);
    }
    #[test]
    fn extent_admission_is_bounded_before_any_native_acquisition() {
        assert!(valid_extent(4096, 4096, 8192));
        assert!(valid_extent(1, 256, 256));
        for (w, h, limit) in [
            (0, 1, 4096),
            (-1, 1, 4096),
            (4097, 1, 8192),
            (1, 4097, 8192),
            (257, 1, 256),
            (1, 1, 0),
        ] {
            assert!(!valid_extent(w, h, limit));
        }
    }
}
