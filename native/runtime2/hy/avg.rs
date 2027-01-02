//! Ordinary AVG button/held input, click wait and manual message crop owner.
//! Driven only by delivered native time; no device input, voice simulation,
//! asset-specific animation tiles, or original renderer claims.
use super::super::text::{PresentationPhase, TextBarrier};
use super::session::{Advance, Services, Session, State, Wait};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CtrlSide {
    Unspecified,
    Left,
    Right,
}
impl CtrlSide {
    fn bit(self) -> u8 {
        1 << self as u8
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MessagePhase {
    Idle,
    Hiding,
    Hidden,
    Showing,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Delivery {
    Rejected,
    Held,
    MessageCrop,
    /// A restored/incomplete click prefix needs paint before dispatch.
    FillBeforeClick(TextBarrier),
    Advanced(Advance),
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct DeliveryInput {
    pub delta: f64,
    pub delay_ms: i64,
    pub fully_painted: bool,
    pub voice_playing: bool,
}

/// Source HyAutoDeliveryClock.ClickWait compensated 30Hz addition.
#[derive(Default)]
pub struct ClickClock {
    ticks: f64,
    low: f64,
}
impl ClickClock {
    pub fn seconds(&self) -> f64 {
        (self.ticks + self.low) / 30.0
    }
    pub fn reset(&mut self) {
        self.ticks = 0.0;
        self.low = 0.0;
    }
    pub fn advance(&mut self, delta: f64, target_ticks: i64) -> bool {
        if !delta.is_finite() || delta < 0.0 {
            return false;
        }
        if delta != 0.0 {
            let wide = delta * 32.0;
            let narrow = -delta * 2.0;
            let term = wide + narrow;
            let next = self.ticks + term;
            if !next.is_finite() {
                return false;
            }
            let sum_low = if self.ticks.abs() >= term.abs() {
                (self.ticks - next) + term
            } else {
                (term - next) + self.ticks
            };
            self.low += (narrow - (term - wide)) + sum_low;
            self.ticks = next;
        }
        self.ticks + self.low >= target_ticks as f64
    }
}

pub fn auto_target_ticks(delay_ms: i64) -> i64 {
    (delay_ms.clamp(0, 5000) * 30 / 1000).max(1)
}

struct MessageCrop {
    phase: MessagePhase,
    concealed: u8,
    fraction: f64,
}
impl Default for MessageCrop {
    fn default() -> Self {
        Self {
            phase: MessagePhase::Idle,
            concealed: 0,
            fraction: 0.0,
        }
    }
}
impl MessageCrop {
    fn owns(&self) -> bool {
        self.phase != MessagePhase::Idle
    }
    fn step(&mut self, delta: f64) -> bool {
        if !matches!(self.phase, MessagePhase::Hiding | MessagePhase::Showing) {
            return false;
        }
        self.fraction += delta * 30.0;
        let elapsed = (self.fraction + 0.000001).floor();
        if elapsed <= 0.0 {
            return false;
        }
        self.fraction = (self.fraction - elapsed).max(0.0);
        match self.phase {
            MessagePhase::Hiding => {
                if self.concealed == 5 {
                    self.phase = MessagePhase::Hidden
                } else {
                    self.concealed += 1
                }
            }
            MessagePhase::Showing => {
                if self.concealed == 0 {
                    *self = Self::default()
                } else {
                    self.concealed -= 1
                }
            }
            _ => unreachable!(),
        }
        true
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Snapshot {
    pub auto: bool,
    pub skip_button: bool,
    pub ctrl: bool,
    pub menu: bool,
    pub message_visible: bool,
    pub message_phase: MessagePhase,
    pub concealed: u8,
    pub auto_seconds: f64,
    pub skip_seconds: f64,
    pub anim_tick: i64,
    pub auto_tick: i64,
    pub skip_tick: i64,
}

/// One owner for one Session; call observe after any external dispatch.
/// Controls do not confer renderer or actual voice completion authority.
pub struct AvgControl {
    auto: bool,
    skip_button: bool,
    ctrl: u8,
    focused: bool,
    window_visible: bool,
    menu: bool,
    message_visible: bool,
    crop: MessageCrop,
    click: ClickClock,
    skip_seconds: f64,
    last_click: Option<u64>,
    last_reveal: Option<u64>,
    anim_fraction: f64,
    anim_tick: i64,
    auto_origin: i64,
    skip_origin: i64,
}
impl Default for AvgControl {
    fn default() -> Self {
        Self {
            auto: false,
            skip_button: false,
            ctrl: 0,
            focused: true,
            window_visible: true,
            menu: false,
            message_visible: true,
            crop: MessageCrop::default(),
            click: ClickClock::default(),
            skip_seconds: 0.0,
            last_click: None,
            last_reveal: None,
            anim_fraction: 0.0,
            anim_tick: 0,
            auto_origin: 0,
            skip_origin: 0,
        }
    }
}
impl AvgControl {
    pub fn snapshot(&self) -> Snapshot {
        Snapshot {
            auto: self.auto,
            skip_button: self.skip_button,
            ctrl: self.ctrl != 0,
            menu: self.menu,
            message_visible: self.message_visible,
            message_phase: self.crop.phase,
            concealed: self.crop.concealed,
            auto_seconds: self.click.seconds(),
            skip_seconds: self.skip_seconds,
            anim_tick: self.anim_tick,
            auto_tick: self.anim_tick - self.auto_origin,
            skip_tick: self.anim_tick - self.skip_origin,
        }
    }
    pub fn set_auto(&mut self, value: bool) {
        if value && !self.auto {
            self.auto_origin = self.anim_tick;
            self.set_skip(false);
        }
        self.auto = value;
    }
    pub fn set_skip(&mut self, value: bool) {
        if value != self.skip_button {
            self.skip_seconds = 0.0;
        }
        if value && !self.skip_button {
            self.skip_origin = self.anim_tick;
            self.set_auto(false);
        }
        self.skip_button = value;
    }
    pub fn skip_requested(&self) -> bool {
        self.skip_button || self.ctrl != 0
    }
    fn clear_ctrl(&mut self) {
        if self.ctrl != 0 {
            self.ctrl = 0;
            self.skip_seconds = 0.0;
        }
    }
    pub fn focus(&mut self, focused: bool) {
        self.focused = focused;
        if !focused {
            self.clear_ctrl();
        }
    }
    pub fn window_visible(&mut self, visible: bool) {
        self.window_visible = visible;
        if !visible {
            self.clear_ctrl();
        }
    }
    pub fn suspended(&mut self) {
        self.clear_ctrl();
    }
    pub fn set_menu(&mut self, open: bool) {
        if self.menu != open {
            self.skip_seconds = 0.0;
            if open {
                self.clear_ctrl();
            }
        }
        self.menu = open;
    }
    pub fn ctrl(&mut self, side: CtrlSide, pressed: bool, repeat: bool) {
        let held = self.ctrl != 0;
        if !pressed {
            if side == CtrlSide::Unspecified {
                self.ctrl = 0
            } else {
                self.ctrl &= !(side.bit() | CtrlSide::Unspecified.bit());
            }
        } else if !repeat && self.focused && self.window_visible && !self.menu && !self.crop.owns()
        {
            self.ctrl |= side.bit();
        }
        if held != (self.ctrl != 0) && !self.skip_button {
            self.skip_seconds = 0.0;
        }
    }
    /// Source scene presentation resets toggles/crop, not shared animation
    /// time or the independent physical Ctrl latch.
    pub fn reset_scene(&mut self) {
        self.crop = MessageCrop::default();
        self.message_visible = true;
        self.set_menu(false);
        self.set_auto(false);
        self.set_skip(false);
        self.last_click = None;
        self.last_reveal = None;
    }
    pub fn observe(&mut self, session: &Session<'_>) {
        match session.state() {
            State::Waiting(Wait::Text(TextBarrier::Click { generation, .. }))
                if self.last_click != Some(generation) =>
            {
                self.last_click = Some(generation);
                self.click.reset();
            }
            State::Waiting(Wait::Text(TextBarrier::Reveal(generation)))
                if self.last_reveal != Some(generation) =>
            {
                self.last_reveal = Some(generation);
                if !session.vm().text().unwrap().was_read() {
                    self.set_skip(false);
                }
            }
            _ => (),
        }
    }
    pub fn request_message(&mut self, session: &Session<'_>, visible: bool) -> bool {
        if self.menu {
            return false;
        }
        if visible {
            if self.crop.phase != MessagePhase::Hidden {
                return false;
            }
            self.crop.phase = MessagePhase::Showing;
            self.crop.fraction = 0.0;
        } else {
            let Some(text) = session.vm().text() else {
                return false;
            };
            if self.crop.owns()
                || !self.message_visible
                || text.novel_mode()
                || !text.visible()
                || !matches!(
                    session.state(),
                    State::Waiting(Wait::Text(TextBarrier::Click { .. }) | Wait::Choice(_))
                )
            {
                return false;
            }
            self.crop = MessageCrop {
                phase: MessagePhase::Hiding,
                ..MessageCrop::default()
            };
            self.clear_ctrl();
        }
        self.message_visible = visible;
        true
    }
    fn animate(&mut self, session: &Session<'_>, delta: f64) {
        let visible = session
            .vm()
            .text()
            .is_some_and(|t| t.visible() && !t.novel_mode());
        if self.crop.owns()
            || !self.message_visible
            || !visible
            || matches!(
                session.state(),
                State::Waiting(Wait::Text(TextBarrier::Presentation {
                    phase: PresentationPhase::ModeSwitch,
                    ..
                }))
            )
        {
            return;
        }
        let acc = self.anim_fraction + delta;
        let ticks = (acc * 30.0 + 0.000001).floor();
        if !ticks.is_finite() || ticks >= i64::MAX as f64 {
            return;
        }
        self.anim_fraction = acc;
        if ticks > 0.0
            && let Some(next) = self.anim_tick.checked_add(ticks as i64)
        {
            self.anim_fraction = (acc - ticks / 30.0).max(0.0);
            self.anim_tick = next;
        }
    }
    fn skip_unprotected(&self, session: &Session<'_>) -> bool {
        self.skip_requested()
            && !self.menu
            && !self.crop.owns()
            && !session.vm().text().is_some_and(|t| t.dispatch_override())
            && !matches!(session.state(), State::Waiting(Wait::Choice(_)))
    }
    /// Ordinary AVG update. The real host still owns the source Skip voice/SE
    /// stop policy; this clock does not claim to execute it.
    /// Renderer supplies actual fully-painted/voice
    /// state; no automatic text/media/stage completion is inferred here.
    /// A click dispatch never also spends this delta on the new barrier.
    pub fn deliver(
        &mut self,
        session: &mut Session<'_>,
        services: &Services<'_>,
        budget: usize,
        input: DeliveryInput,
    ) -> Delivery {
        let DeliveryInput {
            delta,
            delay_ms,
            fully_painted,
            voice_playing,
        } = input;
        if !delta.is_finite() || delta < 0.0 {
            return Delivery::Rejected;
        }
        self.observe(session);
        if self.menu {
            return Delivery::Held;
        }
        if self.crop.owns() {
            return if self.crop.step(delta) {
                Delivery::MessageCrop
            } else {
                Delivery::Held
            };
        }
        self.animate(session, delta);
        let skipping = self.skip_unprotected(session);
        if !skipping {
            self.skip_seconds = 0.0;
        }
        if let State::Waiting(Wait::Text(wait @ TextBarrier::Click { .. })) = session.state() {
            let fire = if skipping {
                self.skip_seconds += delta;
                if self.skip_seconds >= 0.06 {
                    self.skip_seconds = 0.0;
                    true
                } else {
                    false
                }
            } else if self.auto && fully_painted && !voice_playing {
                if self.click.advance(delta, auto_target_ticks(delay_ms)) {
                    self.click.reset();
                    true
                } else {
                    false
                }
            } else {
                false
            };
            if fire {
                if !fully_painted {
                    return Delivery::FillBeforeClick(wait);
                }
                let result = session.confirm(services, budget, wait);
                self.observe(session);
                return Delivery::Advanced(result);
            }
            return Delivery::Held;
        }
        match session.tick(services, budget, delta, skipping) {
            Advance::Rejected => Delivery::Held,
            result => {
                self.observe(session);
                Delivery::Advanced(result)
            }
        }
    }
    /// Source manual confirm retires persistent Auto/Skip only, never Ctrl.
    pub fn confirm(
        &mut self,
        session: &mut Session<'_>,
        services: &Services<'_>,
        budget: usize,
        wait: TextBarrier,
        fully_painted: bool,
    ) -> Advance {
        self.observe(session);
        if self.menu || self.crop.owns() || session.state() != State::Waiting(Wait::Text(wait)) {
            return Advance::Rejected;
        }
        if matches!(
            wait,
            TextBarrier::Click { .. }
                | TextBarrier::Reveal(_)
                | TextBarrier::Presentation {
                    phase: PresentationPhase::ModeSwitch | PresentationPhase::ModeSwitchReleased,
                    ..
                }
        ) {
            self.set_skip(false);
            self.set_auto(false);
        }
        if matches!(wait, TextBarrier::Click { .. }) && !fully_painted {
            return Advance::FillBeforeClick(wait);
        }
        let result = session.confirm(services, budget, wait);
        self.observe(session);
        result
    }
    pub fn choose(
        &mut self,
        session: &mut Session<'_>,
        services: &Services<'_>,
        budget: usize,
        generation: u64,
        index: i64,
    ) -> Advance {
        if self.menu || self.crop.owns() {
            return Advance::Rejected;
        }
        let result = session.choose(services, budget, generation, index);
        self.observe(session);
        result
    }
}
