//! One owner of a running Hy VM and its ordinary bounded dispatch batches.
//! No renderer/audio simulation, implicit media completion or title policy.
use super::super::text::{PresentationAdvance, PresentationPhase, ReadKey, TextBarrier};
use super::{
    AudioHost, FlowHost, FlowWait, MediaKind, StageHost, StageWait, Stop, TextHost, Vm,
    scene::{SceneError, SceneRecord, SceneResolver, SceneTable},
    stage::MapWait,
    timer::{TimerAdvance, TimerPhase, TimerSnapshot},
};

#[derive(Default)]
pub struct Services<'a> {
    pub text: Option<&'a dyn TextHost>,
    pub audio: Option<&'a dyn AudioHost>,
    pub stage: Option<&'a dyn StageHost>,
    pub flow: Option<&'a dyn FlowHost>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Wait {
    Text(TextBarrier),
    Timer(TimerSnapshot),
    Choice(u64),
    Stage(StageWait),
    Flow(FlowWait),
    Map(MapWait),
    Scene(u64),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum State {
    Ready,
    Budget,
    Waiting(Wait),
    Stopped(Stop),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Batch {
    pub ran: usize,
    pub state: State,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Advance {
    Rejected,
    Waiting(State),
    Dispatched(Batch),
    /// A manual reveal request needs a real host paint receipt; it does
    /// not consume a future WAIT_CLICK or mark text read on its own.
    RevealRequested(u64),
    /// The click wait remains active until its restored prefix is painted.
    FillBeforeClick(TextBarrier),
}

pub struct Session<'a> {
    vm: Vm<'a>,
    budget_pending: bool,
}

impl<'a> Session<'a> {
    pub fn new(vm: Vm<'a>) -> Self {
        Self {
            vm,
            budget_pending: false,
        }
    }
    pub fn vm(&self) -> &Vm<'a> {
        &self.vm
    }

    pub fn state(&self) -> State {
        if let Some(stop) = self.vm.snapshot().stop {
            return if stop == Stop::SceneTransferRequested {
                State::Waiting(Wait::Scene(self.vm.flow_generation))
            } else {
                State::Stopped(stop)
            };
        }
        let timer = self.vm.timer_snapshot();
        let wait = if let Some(w) = self.vm.flow_state().wait {
            Some(Wait::Flow(w))
        } else if let Some(w) = self.vm.stage_wait() {
            Some(Wait::Stage(w))
        } else if let Some(w) = self.vm.map_wait() {
            Some(Wait::Map(w))
        } else if let Some(w) = self.vm.choice_wait() {
            Some(Wait::Choice(w.epoch))
        } else if timer.phase != TimerPhase::Idle {
            Some(Wait::Timer(timer))
        } else {
            self.vm.text().and_then(|t| t.barrier()).map(Wait::Text)
        };
        wait.map_or(
            if self.budget_pending {
                State::Budget
            } else {
                State::Ready
            },
            State::Waiting,
        )
    }

    /// A batch never fast-forwards any authored wait. The next normal
    /// frame can resume an exhausted batch, without using that delta again.
    pub fn dispatch(&mut self, services: &Services<'_>, budget: usize) -> Batch {
        let mut ran = 0;
        self.budget_pending = false;
        while ran < budget && self.state() == State::Ready {
            if !self.vm.step_with_services(
                services.text,
                services.audio,
                services.stage,
                services.flow,
            ) {
                break;
            }
            ran += 1;
        }
        let pc = self.vm.snapshot().pc;
        self.budget_pending = ran == budget
            && self.state() == State::Ready
            && pc >= 0
            && pc
                .checked_add(2)
                .is_some_and(|end| end as u64 <= self.vm.image().code().len() as u64);
        Batch {
            ran,
            state: self.state(),
        }
    }

    /// Deliver one ordinary AVG update. Caller owns modal/skip eligibility.
    /// One event cannot advance a new barrier using an old frame delta.
    pub fn tick(
        &mut self,
        services: &Services<'_>,
        budget: usize,
        delta: f64,
        skipping: bool,
    ) -> Advance {
        if !delta.is_finite() || delta < 0.0 {
            return Advance::Rejected;
        }
        let skipping = skipping && !self.vm.text().is_some_and(|t| t.dispatch_override());
        let resume = match self.state() {
            State::Budget => true,
            State::Waiting(Wait::Timer(t)) => {
                match self.vm.advance_timer(t.generation, delta, skipping) {
                    TimerAdvance::Rejected => return Advance::Rejected,
                    TimerAdvance::Resume => true,
                    _ => false,
                }
            }
            State::Waiting(Wait::Text(TextBarrier::Presentation {
                generation,
                phase: PresentationPhase::VisibilityYield,
            })) => self.vm.consume_visibility_yield(generation),
            State::Waiting(Wait::Text(TextBarrier::Presentation { generation, .. })) => match self
                .vm
                .advance_text_presentation(generation, delta, skipping)
            {
                PresentationAdvance::Rejected => return Advance::Rejected,
                PresentationAdvance::Resume => true,
                _ => false,
            },
            _ => return Advance::Rejected,
        };
        if resume {
            Advance::Dispatched(self.dispatch(services, budget))
        } else {
            Advance::Waiting(self.state())
        }
    }

    /// Confirm only the explicitly named current barrier. Real host paint
    /// completion is a separate call; choice input is separately indexed.
    pub fn confirm(
        &mut self,
        services: &Services<'_>,
        budget: usize,
        wait: TextBarrier,
    ) -> Advance {
        if self.state() != State::Waiting(Wait::Text(wait)) {
            return Advance::Rejected;
        }
        match wait {
            TextBarrier::Click { generation, .. } if self.vm.consume_text_click(generation) => {
                Advance::Dispatched(self.dispatch(services, budget))
            }
            TextBarrier::Reveal(generation) if !self.vm.text().unwrap().dispatch_override() => {
                Advance::RevealRequested(generation)
            }
            TextBarrier::Presentation {
                generation,
                phase: PresentationPhase::ModeSwitch,
            } if self.vm.request_text_mode_confirm(generation) => Advance::Waiting(self.state()),
            _ => Advance::Rejected,
        }
    }

    pub fn panel_presented(&mut self, generation: u64) -> bool {
        self.vm.commit_text_panel(generation)
    }
    /// Actual host paint/release acknowledgement, not a reveal simulation.
    /// Mark the read ledger before dispatching the next text; the caller
    /// owns durability. A repeat operand must see the new in-memory mark.
    pub fn reveal_presented(
        &mut self,
        services: &Services<'_>,
        budget: usize,
        generation: u64,
        mark_read: impl FnOnce(ReadKey),
    ) -> Option<Batch> {
        if let Some(key) = self.vm.release_text_reveal(generation, true)? {
            mark_read(key);
        }
        Some(self.dispatch(services, budget))
    }
    pub fn choose(
        &mut self,
        services: &Services<'_>,
        budget: usize,
        generation: u64,
        index: i64,
    ) -> Advance {
        if !self.vm.consume_choice(generation, index) {
            return Advance::Rejected;
        }
        Advance::Dispatched(self.dispatch(services, budget))
    }
    pub fn map_selected(
        &mut self,
        services: &Services<'_>,
        budget: usize,
        generation: u64,
        tag: i64,
    ) -> Advance {
        if !self.vm.consume_map_choice(generation, tag) {
            return Advance::Rejected;
        }
        Advance::Dispatched(self.dispatch(services, budget))
    }
    pub fn stage_presented(
        &mut self,
        services: &Services<'_>,
        budget: usize,
        generation: u64,
    ) -> Advance {
        if !self.vm.complete_stage_wait(generation) {
            return Advance::Rejected;
        }
        Advance::Dispatched(self.dispatch(services, budget))
    }
    pub fn media_completed(
        &mut self,
        services: &Services<'_>,
        budget: usize,
        generation: u64,
        kind: MediaKind,
    ) -> Advance {
        if !self.vm.complete_media_wait(generation, kind) {
            return Advance::Rejected;
        }
        Advance::Dispatched(self.dispatch(services, budget))
    }
    pub fn rhythm_completed(
        &mut self,
        services: &Services<'_>,
        budget: usize,
        generation: u64,
        gauge: i64,
    ) -> Advance {
        if !self.vm.submit_rhythm_result(generation, gauge) {
            return Advance::Rejected;
        }
        Advance::Dispatched(self.dispatch(services, budget))
    }

    /// Explicit scene resolution; dispatch of the new image is a new batch,
    /// not a continuation of the counted-false source transfer.
    pub fn load_scene(
        &mut self,
        generation: u64,
        table: &SceneTable,
        resolver: &dyn SceneResolver<'a>,
    ) -> Result<SceneRecord, SceneError> {
        self.vm.complete_scene_transfer(generation, table, resolver)
    }
}
