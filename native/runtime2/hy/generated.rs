//! Generated actual Hy scene owner. The fixture is authored neutral SR01;
//! source VM/image/scene/view/control logic drives every display decision.
//! The caller acquires the GPU target and must acknowledge actual present.
use super::{
    calendar::{Calendar, Date},
    image::ScriptImage,
    text::{ReadKey, TextBarrier, TextHost, TextSession},
    vm::{
        self, Vm,
        audio::{AudioCommand, AudioHost, AudioState},
        avg::{AvgControl, CtrlSide, Delivery, DeliveryInput},
        flow::{FlowCommand, FlowHost, FlowRequest, FlowState},
        scene::{SceneResolver, SceneTable},
        session::{Advance, Services, Session, State, Wait},
        view::{RetainedView, RevealClock},
    },
};
use std::{cell::RefCell, collections::BTreeSet};
#[path = "generated_fixture/bytes.rs"]
mod fixture;

const BUDGET: usize = 64;
pub const WIDTH: u32 = 320;
pub const HEIGHT: u32 = 240;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Error {
    Admission,
    UnsupportedState,
    UnsupportedVisual,
    StaleFrame,
    FramePending,
    OwnerExhausted,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Rect {
    pub x: u32,
    pub y: u32,
    pub width: u32,
    pub height: u32,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Background {
    Blue,
    Red,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Input {
    RevealFill,
    Click,
    SkipClick,
    ChoiceMove(i64),
    ChoiceSubmit(i64),
}
/// One fresh native navigation edge; no repeated or stale focus event.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ChoiceDirection {
    Up,
    Down,
}
impl ChoiceDirection {
    fn delta(self) -> i64 {
        match self {
            Self::Up => -1,
            Self::Down => 1,
        }
    }
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ChoiceSelection {
    pub generation: u64,
    pub selected: i64,
    pub enabled_mask: u8,
    pub presented: bool,
}
struct ChoiceOwner {
    generation: Option<u64>,
    selected: i64,
    presented: Option<(u64, i64)>,
    focused: bool,
}
impl Default for ChoiceOwner {
    fn default() -> Self {
        Self {
            generation: None,
            selected: 0,
            presented: None,
            focused: true,
        }
    }
}
impl ChoiceOwner {
    fn observe(&mut self, wait: Option<&vm::ChoiceWait>) {
        let generation = wait.map(|w| w.epoch);
        if generation != self.generation {
            self.generation = generation;
            self.selected = 0; // original _on_vm_choice
            self.presented = None;
        }
    }
    fn invalidate(&mut self) {
        self.presented = None;
    }
    fn selection(&self, wait: &vm::ChoiceWait) -> ChoiceSelection {
        ChoiceSelection {
            generation: wait.epoch,
            selected: self.selected,
            enabled_mask: wait.enabled_mask(),
            presented: self.focused && self.presented == Some((wait.epoch, self.selected)),
        }
    }
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Acknowledgment {
    None,
    Stage(u64),
    Reveal(u64),
    Choice(u64, i64),
}

/// Neutral render geometry in the fixture's logical 320x240 viewport.
/// A frame ID authorizes only the matching, real submitted presentation.
#[derive(Debug, PartialEq, Eq)]
pub struct Frame {
    pub id: u64,
    pub background: Background,
    pub rects: Vec<Rect>,
    pub stage_asset: i64,
    pub visible_chars: usize,
    pub text: String,
    pub input: Option<Input>,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Presented {
    pub id: u64,
    pub first_ready: bool,
    pub read_count: usize,
    pub input: Option<Input>,
}

#[derive(Default)]
struct Host {
    reads: RefCell<BTreeSet<ReadKey>>,
}
impl TextHost for Host {
    fn resolve_display(&self, image: &ScriptImage<'_>, index: usize, _: &[u8]) -> String {
        image
            .decoded_string(index as i64)
            .expect("generated admitted text index")
            .into()
    }
    fn has_read(&self, key: &ReadKey) -> bool {
        self.reads.borrow().contains(key)
    }
}
impl AudioHost for Host {
    // Only a neutral rain-route receipt can be admitted; no media playback.
    fn accepts(&self, command: &AudioCommand) -> bool {
        matches!(command, AudioCommand::RainPair(-1))
    }
    fn command(&self, _: &ScriptImage<'_>, _: &AudioState, _: AudioCommand) {}
}
impl FlowHost for Host {
    fn accepts(&self, _: &ScriptImage<'_>, command: &FlowCommand) -> bool {
        matches!(command,FlowCommand::Scene(name) if name=="neutral")
    }
    fn command(&self, _: &ScriptImage<'_>, _: &FlowState, _: bool, _: FlowRequest) {}
}
struct Resolver {
    target: &'static [u8],
    digest: [u8; 32],
}
impl SceneResolver<'static> for Resolver {
    fn script(&self, name: &str) -> Option<vm::ResolvedScript<'static>> {
        (name == "scr7002").then_some(vm::ResolvedScript {
            bytes: self.target,
            authored_digest: Some(self.digest),
        })
    }
}

pub struct GeneratedHy {
    session: Session<'static>,
    host: Host,
    view: RetainedView,
    reveal: RevealClock,
    avg: AvgControl,
    choice: ChoiceOwner,
    next_frame: u64,
    pending: Option<(u64, Acknowledgment, Option<Input>)>,
    ready: bool,
}
impl GeneratedHy {
    pub fn new() -> Result<Self, Error> {
        Self::with_system_flags(vm::SystemFlags::new(0, false))
    }
    pub fn with_system_flags(flags: vm::SystemFlags) -> Result<Self, Error> {
        Self::with_target(&fixture::TARGET, fixture::TARGET_SHA, flags)
    }
    /// Independent authored neutral choice program; same source/runtime owner.
    pub fn new_choice() -> Result<Self, Error> {
        Self::with_target(
            &fixture::CHOICE,
            fixture::CHOICE_SHA,
            vm::SystemFlags::new(0, false),
        )
    }
    fn with_target(
        target: &'static [u8],
        digest: [u8; 32],
        flags: vm::SystemFlags,
    ) -> Result<Self, Error> {
        let image = ScriptImage::parse(&fixture::ROOT).ok_or(Error::Admission)?;
        let date = Date::new(11, 28, 12, 0).ok_or(Error::Admission)?;
        let calendar = Calendar::new(date, 0, None).ok_or(Error::Admission)?;
        let mut vm = Vm::with_text(
            image,
            calendar,
            TextSession::new(Some(fixture::ROOT_SHA), false, false),
        );
        vm.bind_system_flags(flags);
        let mut owner = Self {
            session: Session::new(vm),
            host: Host::default(),
            view: RetainedView::default(),
            reveal: RevealClock::default(),
            avg: AvgControl::default(),
            choice: ChoiceOwner::default(),
            next_frame: 0,
            pending: None,
            ready: false,
        };
        let services = Services {
            text: Some(&owner.host),
            audio: Some(&owner.host),
            stage: Some(&owner.view),
            flow: Some(&owner.host),
        };
        owner.session.dispatch(&services, BUDGET);
        let State::Waiting(Wait::Scene(g)) = owner.session.state() else {
            return Err(Error::Admission);
        };
        let table = SceneTable::parse(&fixture::TABLE).map_err(|_| Error::Admission)?;
        owner
            .session
            .load_scene(g, &table, &Resolver { target, digest })
            .map_err(|_| Error::Admission)?;
        owner.view.reset_scene();
        owner.reveal.reset();
        owner.avg.reset_scene();
        owner.session.dispatch(&services, BUDGET);
        if !matches!(owner.session.state(), State::Waiting(Wait::Stage(_))) {
            return Err(Error::Admission);
        }
        Ok(owner)
    }
    pub fn ready(&self) -> bool {
        self.ready
    }
    pub fn state(&self) -> State {
        self.session.state()
    }
    pub fn seed_reads(&mut self, reads: impl IntoIterator<Item = ReadKey>) {
        self.host.reads.get_mut().extend(reads);
    }
    pub fn read_keys(&self) -> std::cell::Ref<'_, BTreeSet<ReadKey>> {
        self.host.reads.borrow()
    }
    pub fn read_count(&self) -> usize {
        self.host.reads.borrow().len()
    }
    pub fn ctrl(&mut self, side: CtrlSide, pressed: bool, repeat: bool) {
        self.avg.ctrl(side, pressed, repeat)
    }
    pub fn focus(&mut self, focused: bool) {
        self.avg.focus(focused);
        self.choice.focused = focused;
        if !focused {
            self.invalidate_choice();
        }
    }
    pub fn suspended(&mut self) {
        self.avg.suspended();
        self.invalidate_choice();
    }
    fn invalidate_choice(&mut self) {
        self.choice.invalidate();
        if let Some((_, ack @ Acknowledgment::Choice(_, _), input)) = self.pending.as_mut() {
            *ack = Acknowledgment::None;
            if matches!(input, Some(Input::ChoiceMove(_))) {
                *input = None;
            }
        }
    }
    /// Current authored choice selection; input is admitted only after the
    /// exact selected geometry was presented by the target owner.
    pub fn choice_selection(&self) -> Option<ChoiceSelection> {
        self.session
            .vm()
            .choice_wait()
            .map(|w| self.choice.selection(w))
    }
    /// Call only after acquiring the current valid native texture. Failed
    /// encoding/presentation after this operation is terminal, not a replay.
    /// Initial pending Stage and newly dispatched text never spend stale delta.
    pub fn prepare(
        &mut self,
        delta_seconds: f64,
        confirm: bool,
        running: bool,
    ) -> Result<Frame, Error> {
        self.prepare_input(delta_seconds, confirm, None, running)
    }
    /// Native owner supplies at most one fresh discrete command per frame.
    /// Navigation/confirmation is never replayed across target epochs.
    pub fn prepare_input(
        &mut self,
        delta_seconds: f64,
        confirm: bool,
        choice_direction: Option<ChoiceDirection>,
        running: bool,
    ) -> Result<Frame, Error> {
        if self.pending.is_some() {
            return Err(Error::FramePending);
        }
        if confirm && choice_direction.is_some() {
            return Err(Error::Admission);
        }
        if !delta_seconds.is_finite() || delta_seconds < 0.0 {
            return Err(Error::Admission);
        }
        let services = Services {
            text: Some(&self.host),
            audio: Some(&self.host),
            stage: Some(&self.view),
            flow: Some(&self.host),
        };
        self.avg.observe(&self.session);
        self.choice.observe(self.session.vm().choice_wait());
        if !running {
            self.choice.invalidate();
        }
        let mut input = None;
        let initial = self.session.state();
        if running {
            match initial {
                State::Waiting(Wait::Text(wait @ TextBarrier::Reveal(g))) => {
                    self.reveal.bind(self.session.vm(), 100, false);
                    if confirm
                        && self
                            .avg
                            .confirm(&mut self.session, &services, BUDGET, wait, false)
                            == Advance::RevealRequested(g)
                    {
                        if !self.reveal.fill(g) {
                            return Err(Error::UnsupportedState);
                        }
                        input = Some(Input::RevealFill);
                    } else if self.avg.skip_requested()
                        && !self.session.vm().text().unwrap().dispatch_override()
                    {
                        if !self.reveal.fill(g) {
                            return Err(Error::UnsupportedState);
                        }
                    } else if !self.reveal.advance(g, delta_seconds) {
                        return Err(Error::UnsupportedState);
                    }
                }
                State::Waiting(Wait::Text(wait @ TextBarrier::Click { .. })) if confirm => {
                    if !matches!(
                        self.avg
                            .confirm(&mut self.session, &services, BUDGET, wait, true),
                        Advance::Dispatched(_)
                    ) {
                        return Err(Error::UnsupportedState);
                    }
                    input = Some(Input::Click);
                }
                State::Waiting(Wait::Text(TextBarrier::Click { .. }))
                | State::Budget
                | State::Waiting(Wait::Timer(_)) => {
                    let held_skip = self.avg.skip_requested();
                    let delivered = self.avg.deliver(
                        &mut self.session,
                        &services,
                        BUDGET,
                        DeliveryInput {
                            delta: delta_seconds,
                            delay_ms: 2000,
                            fully_painted: true,
                            voice_playing: false,
                        },
                    );
                    if held_skip
                        && matches!(
                            initial,
                            State::Waiting(Wait::Text(TextBarrier::Click { .. }))
                        )
                        && matches!(delivered, Delivery::Advanced(Advance::Dispatched(_)))
                    {
                        input = Some(Input::SkipClick);
                    }
                }
                State::Waiting(Wait::Choice(generation)) => {
                    let wait = self
                        .session
                        .vm()
                        .choice_wait()
                        .ok_or(Error::UnsupportedState)?;
                    let selection = self.choice.selection(wait);
                    if selection.generation != generation || !wait.enabled(selection.selected) {
                        return Err(Error::UnsupportedState);
                    }
                    if selection.presented {
                        if let Some(direction) = choice_direction {
                            let next = wait.next_choice(selection.selected, direction.delta());
                            if next != selection.selected {
                                self.choice.selected = next;
                                self.choice.invalidate();
                                input = Some(Input::ChoiceMove(next));
                            }
                        } else if confirm {
                            let selected = selection.selected;
                            if !matches!(
                                self.avg.choose(
                                    &mut self.session,
                                    &services,
                                    BUDGET,
                                    generation,
                                    selected
                                ),
                                Advance::Dispatched(_)
                            ) {
                                return Err(Error::UnsupportedState);
                            }
                            input = Some(Input::ChoiceSubmit(selected));
                        }
                    }
                    // The ordinary source clock continues on the existing
                    // choice wait, but Auto/Ctrl cannot select it. A consumed
                    // command never spends this delta on its new barrier.
                    if input.is_none()
                        && self.choice.focused
                        && self.avg.deliver(
                            &mut self.session,
                            &services,
                            BUDGET,
                            DeliveryInput {
                                delta: delta_seconds,
                                delay_ms: 2000,
                                fully_painted: true,
                                voice_playing: false,
                            },
                        ) != Delivery::Held
                    {
                        return Err(Error::UnsupportedState);
                    }
                }
                State::Waiting(Wait::Stage(_)) | State::Stopped(vm::Stop::Halt) => (),
                _ => return Err(Error::UnsupportedState),
            }
        }
        // Bind after a new dispatch, but never advance its new reveal here.
        if matches!(
            self.session.state(),
            State::Waiting(Wait::Text(TextBarrier::Reveal(_)))
        ) {
            self.reveal.bind(self.session.vm(), 100, false);
        }
        self.choice.observe(self.session.vm().choice_wait());
        let plan = self
            .view
            .frame(self.session.vm(), &self.reveal)
            .ok_or(Error::UnsupportedVisual)?;
        let asset = plan.variant.ok_or(Error::UnsupportedVisual)?.asset;
        let background = match asset {
            110 => Background::Blue,
            120 => Background::Red,
            _ => return Err(Error::UnsupportedVisual),
        };
        let visible: String = plan.message.chars().take(plan.visible_chars).collect();
        let mut rects = geometry(plan.actors, &visible)?;
        if let Some(wait) = self.session.vm().choice_wait() {
            choice_geometry(&mut rects, wait, self.choice.selected)?;
        }
        let ack = match self.session.state() {
            State::Waiting(Wait::Stage(w)) if running => Acknowledgment::Stage(w.generation),
            State::Waiting(Wait::Stage(_)) => Acknowledgment::None,
            State::Waiting(Wait::Choice(g)) if running && self.choice.focused => {
                Acknowledgment::Choice(g, self.choice.selected)
            }
            State::Waiting(Wait::Choice(_)) => Acknowledgment::None,
            State::Waiting(Wait::Text(TextBarrier::Reveal(g)))
                if running && self.reveal.complete(g) =>
            {
                Acknowledgment::Reveal(g)
            }
            State::Waiting(Wait::Text(TextBarrier::Reveal(_) | TextBarrier::Click { .. }))
            | State::Stopped(vm::Stop::Halt) => Acknowledgment::None,
            _ => return Err(Error::UnsupportedState),
        };
        let id = self
            .next_frame
            .checked_add(1)
            .ok_or(Error::OwnerExhausted)?;
        self.next_frame = id;
        self.pending = Some((id, ack, input));
        Ok(Frame {
            id,
            background,
            rects,
            stage_asset: asset,
            visible_chars: plan.visible_chars,
            text: visible,
            input,
        })
    }
    /// Only the native platform owner calls this after the exact actual
    /// queue.present. Read marks and stage release are never inferred from
    /// encode, allocation, visible glyph count, or a test screenshot.
    pub fn after_present(&mut self, id: u64) -> Result<Presented, Error> {
        let Some((expected, ack, input)) = self.pending else {
            return Err(Error::StaleFrame);
        };
        if expected != id {
            return Err(Error::StaleFrame);
        }
        self.pending = None;
        let services = Services {
            text: Some(&self.host),
            audio: Some(&self.host),
            stage: Some(&self.view),
            flow: Some(&self.host),
        };
        match ack {
            Acknowledgment::None => (),
            Acknowledgment::Choice(g, selected) => {
                let wait = self
                    .session
                    .vm()
                    .choice_wait()
                    .ok_or(Error::UnsupportedState)?;
                if wait.epoch != g || selected != self.choice.selected || !wait.enabled(selected) {
                    return Err(Error::UnsupportedState);
                }
                self.choice.presented = Some((g, selected));
            }
            Acknowledgment::Stage(g) => {
                if !matches!(
                    self.view
                        .acknowledge_draw(&mut self.session, &services, BUDGET, g),
                    Advance::Dispatched(_)
                ) {
                    return Err(Error::UnsupportedState);
                }
            }
            Acknowledgment::Reveal(g) => {
                if self
                    .reveal
                    .acknowledge_paint(&mut self.session, &services, BUDGET, g, |key| {
                        self.host.reads.borrow_mut().insert(key);
                    })
                    .is_none()
                {
                    return Err(Error::UnsupportedState);
                }
            }
        }
        let first_ready = !self.ready
            && (matches!(ack, Acknowledgment::Reveal(_))
                && matches!(
                    self.session.state(),
                    State::Waiting(Wait::Text(TextBarrier::Click { .. }))
                )
                || matches!(ack, Acknowledgment::Choice(_, _)));
        if first_ready {
            self.ready = true
        }
        Ok(Presented {
            id,
            first_ready,
            read_count: self.read_count(),
            input,
        })
    }
}

// Authored simple 5x7 bitmap letters, deliberately not commercial artwork.
fn glyph(ch: char) -> Option<[u8; 7]> {
    Some(match ch {
        'H' => [17, 17, 17, 31, 17, 17, 17],
        'E' => [31, 16, 16, 30, 16, 16, 31],
        'L' => [16, 16, 16, 16, 16, 16, 31],
        'O' => [14, 17, 17, 17, 17, 17, 14],
        'N' => [17, 25, 21, 19, 17, 17, 17],
        'X' => [17, 17, 10, 4, 10, 17, 17],
        'T' => [31, 4, 4, 4, 4, 4, 4],
        _ => return None,
    })
}
fn choice_geometry(
    rects: &mut Vec<Rect>,
    wait: &vm::ChoiceWait,
    selected: i64,
) -> Result<(), Error> {
    if !wait.enabled(selected) {
        return Err(Error::UnsupportedVisual);
    }
    for (slot, label) in wait.labels.iter().enumerate() {
        if !wait.enabled(slot as i64) {
            continue;
        }
        let y = 22 + 36 * slot as u32;
        if selected == slot as i64 {
            rects.push(Rect {
                x: 20,
                y: y + 8,
                width: 12,
                height: 12,
            });
        }
        append_glyphs(rects, label, y)?;
    }
    Ok(())
}
fn geometry(actors: [i64; 3], visible: &str) -> Result<Vec<Rect>, Error> {
    let mut rects = Vec::new();
    for (slot, id) in actors.into_iter().enumerate() {
        if id == -1 {
            continue;
        }
        if id != 21 {
            return Err(Error::UnsupportedVisual);
        }
        rects.push(Rect {
            x: 48 + 64 * slot as u32,
            y: 35,
            width: 44,
            height: 95,
        });
    }
    append_glyphs(&mut rects, visible, 178)?;
    Ok(rects)
}

fn append_glyphs(rects: &mut Vec<Rect>, text: &str, y: u32) -> Result<(), Error> {
    for (column, ch) in text.chars().enumerate() {
        if column >= 8 {
            return Err(Error::UnsupportedVisual);
        }
        let mask = glyph(ch).ok_or(Error::UnsupportedVisual)?;
        for (row, bits) in mask.into_iter().enumerate() {
            for bit in 0..5 {
                if bits & (1 << (4 - bit)) != 0 {
                    rects.push(Rect {
                        x: 40 + 24 * column as u32 + 4 * bit,
                        y: y + 4 * row as u32,
                        width: 4,
                        height: 4,
                    });
                }
            }
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn generated_intermediate_stage_cannot_release_on_frozen_frame() {
        let mut owner = GeneratedHy::new().unwrap();
        let frame = owner.prepare(0.0, false, true).unwrap();
        owner.after_present(frame.id).unwrap();
        let frame = owner.prepare(0.0, true, true).unwrap();
        owner.after_present(frame.id).unwrap();
        // The ordinary source input can enqueue the second stage before
        // its render. Exercise that pending state without manufacturing a
        // preceding frame/receipt.
        let services = Services {
            text: Some(&owner.host),
            audio: Some(&owner.host),
            stage: Some(&owner.view),
            flow: Some(&owner.host),
        };
        let State::Waiting(Wait::Text(wait @ TextBarrier::Click { .. })) = owner.state() else {
            panic!("initial click not ready");
        };
        assert!(matches!(
            owner
                .avg
                .confirm(&mut owner.session, &services, BUDGET, wait, true),
            Advance::Dispatched(_)
        ));
        let pending = owner.state();
        assert!(matches!(pending, State::Waiting(Wait::Stage(_))));
        let frame = owner.prepare(100.0, true, false).unwrap();
        assert_eq!(frame.stage_asset, 120);
        assert_eq!(frame.input, None);
        owner.after_present(frame.id).unwrap();
        assert_eq!(owner.state(), pending);
        assert_eq!(owner.read_count(), 1);
        let frame = owner.prepare(0.0, false, true).unwrap();
        owner.after_present(frame.id).unwrap();
        assert!(matches!(
            owner.state(),
            State::Waiting(Wait::Text(TextBarrier::Reveal(_)))
        ));
        assert_eq!(owner.read_count(), 1);
    }
}
