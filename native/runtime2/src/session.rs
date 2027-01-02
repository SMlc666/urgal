use std::{marker::PhantomData, rc::Rc, time::Duration};

use anyhow::{Context, Result, ensure};

/// The platform/engine owner advances this clock and snapshots game input.
/// Flutter or device callbacks must not step the session.
///
/// ```compile_fail,E0277
/// use urgal_native_runtime::Session;
/// fn requires_send<T: Send>() {}
/// requires_send::<Session>();
/// ```
pub struct Session {
    last: Duration,
    elapsed: Duration,
    pending_delta: Duration,
    running: bool,
    confirm_down: bool,
    confirm_pressed: bool,
    // This is owned by the thread that drives the engine and GPU.
    _owner: PhantomData<Rc<()>>,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Step {
    pub delta: Duration,
    pub elapsed: Duration,
    pub confirm_pressed: bool,
}

impl Session {
    pub fn start(now: Duration) -> Self {
        Self {
            last: now,
            elapsed: Duration::ZERO,
            pending_delta: Duration::ZERO,
            running: true,
            confirm_down: false,
            confirm_pressed: false,
            _owner: PhantomData,
        }
    }

    pub fn confirm(&mut self, down: bool) {
        self.confirm_pressed |= self.running && down && !self.confirm_down;
        // Even an event observed while suspended updates the physical key
        // state. It cannot queue a press, and a held key must release before
        // its next press can be recognized.
        self.confirm_down = down;
    }

    pub fn step(&mut self, now: Duration) -> Result<Option<Step>> {
        self.advance(now)?;
        Ok(self.running.then(|| Step {
            delta: std::mem::take(&mut self.pending_delta),
            elapsed: self.elapsed,
            confirm_pressed: std::mem::take(&mut self.confirm_pressed),
        }))
    }

    pub fn set_running(&mut self, running: bool, now: Duration) -> Result<()> {
        self.advance(now)?;
        if self.running != running {
            self.running = running;
            self.confirm_pressed = false;
        }
        Ok(())
    }

    fn advance(&mut self, now: Duration) -> Result<()> {
        ensure!(now >= self.last, "session clock regressed");
        let delta = now - self.last;
        if self.running {
            let elapsed = self
                .elapsed
                .checked_add(delta)
                .context("session elapsed overflow")?;
            let pending_delta = self
                .pending_delta
                .checked_add(delta)
                .context("session delta overflow")?;
            // Commit neither value (nor the timestamp) until both checks succeed.
            self.elapsed = elapsed;
            self.pending_delta = pending_delta;
        }
        self.last = now;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ms(n: u64) -> Duration {
        Duration::from_millis(n)
    }

    #[test]
    fn pause_excludes_wall_time_and_discards_stale_input() {
        let mut session = Session::start(ms(100));
        session.confirm(true);
        session.set_running(false, ms(105)).unwrap();
        session.confirm(true); // input while suspended
        assert!(session.step(ms(200)).unwrap().is_none());
        session.set_running(true, ms(1_000)).unwrap();
        session.confirm(true); // held or repeated key, not a new press
        assert_eq!(
            session.step(ms(1_010)).unwrap().unwrap(),
            Step {
                delta: ms(15),
                elapsed: ms(15),
                confirm_pressed: false
            }
        );
        session.confirm(false);
        session.confirm(true);
        assert!(session.step(ms(1_015)).unwrap().unwrap().confirm_pressed);
    }

    #[test]
    fn resume_allows_new_press_when_no_key_is_held() {
        for release_while_suspended in [false, true] {
            let mut session = Session::start(ms(0));
            if release_while_suspended {
                session.confirm(true);
            }
            session.set_running(false, ms(10)).unwrap();
            if release_while_suspended {
                session.confirm(false);
            }
            session.set_running(true, ms(20)).unwrap();
            session.confirm(true);
            assert!(session.step(ms(25)).unwrap().unwrap().confirm_pressed);
        }
    }

    #[test]
    fn clock_overflow_is_transactional() {
        // A valid monotone Duration sequence cannot accumulate more than
        // Duration::MAX. Exercise defensive arithmetic with injected state.
        for (elapsed, pending_delta) in [
            (Duration::MAX, Duration::ZERO),
            (Duration::ZERO, Duration::MAX),
        ] {
            let mut session = Session::start(Duration::ZERO);
            session.elapsed = elapsed;
            session.pending_delta = pending_delta;
            session.confirm(true);
            assert!(session.set_running(false, Duration::from_nanos(1)).is_err());
            assert_eq!(session.last, Duration::ZERO);
            assert_eq!(session.elapsed, elapsed);
            assert_eq!(session.pending_delta, pending_delta);
            assert!(session.running);
            assert!(session.confirm_down);
            assert!(session.confirm_pressed);
        }
        let mut valid = Session::start(Duration::ZERO);
        assert_eq!(
            valid.step(Duration::MAX).unwrap().unwrap().elapsed,
            Duration::MAX
        );
    }

    #[test]
    fn repeat_delivers_one_press_and_regression_does_not_mutate_state() {
        let mut session = Session::start(ms(10));
        session.confirm(true);
        session.confirm(true);
        assert!(session.step(ms(9)).is_err());
        session.set_running(true, ms(12)).unwrap(); // redundant lifecycle event
        assert_eq!(
            session.step(ms(15)).unwrap().unwrap(),
            Step {
                delta: ms(5),
                elapsed: ms(5),
                confirm_pressed: true
            }
        );
        session.confirm(true);
        assert!(!session.step(ms(17)).unwrap().unwrap().confirm_pressed);
        session.confirm(false);
        session.confirm(true);
        assert!(session.step(ms(20)).unwrap().unwrap().confirm_pressed);
    }
}
