#[path = "../hy/mod.rs"]
pub mod hy;
use hy::generated::{Background, Error, GeneratedHy, Input};
use hy::text::TextBarrier;
use hy::vm::{
    Stop,
    avg::CtrlSide,
    session::{State, Wait},
};

#[test]
fn generated_hy_actual_scene_stage_read_and_input_require_exact_presentation() {
    let mut owner = GeneratedHy::new().unwrap();
    let frame = owner.prepare(10.0, true, true).unwrap();
    assert_eq!(frame.background, Background::Blue);
    assert_eq!(frame.stage_asset, 110);
    assert!(frame.text.is_empty());
    assert!(frame.rects.is_empty());
    assert_eq!(frame.input, None);
    assert_eq!(owner.prepare(0.0, false, true), Err(Error::FramePending));
    assert_eq!(owner.after_present(frame.id + 1), Err(Error::StaleFrame));
    assert_eq!(owner.read_count(), 0);
    assert!(!owner.after_present(frame.id).unwrap().first_ready);
    assert!(matches!(
        owner.state(),
        State::Waiting(Wait::Text(TextBarrier::Reveal(_)))
    ));
    let partial = owner.prepare(0.1, false, true).unwrap();
    assert_eq!(partial.text, "H");
    assert!(!partial.rects.is_empty());
    assert_eq!(partial.stage_asset, 110);
    assert_eq!(owner.read_count(), 0);
    assert!(!owner.after_present(partial.id).unwrap().first_ready);
    let full = owner.prepare(1.0, false, true).unwrap();
    assert_eq!(full.text, "HELLO");
    assert!(full.rects.len() > partial.rects.len());
    assert_eq!(owner.read_count(), 0);
    assert!(owner.after_present(full.id).unwrap().first_ready);
    assert!(owner.ready());
    assert_eq!(owner.read_count(), 1);
    assert_eq!(owner.after_present(full.id), Err(Error::StaleFrame));

    // Actual one physical confirm advances only the click barrier, not the
    // next stage and reveal in the same frame.
    let next = owner.prepare(20.0, true, true).unwrap();
    assert_eq!(next.background, Background::Red);
    assert_eq!(next.stage_asset, 120);
    assert!(next.text.is_empty());
    assert_eq!(next.rects.len(), 1); // authored neutral actor rectangle only
    assert_eq!(next.input, Some(Input::Click));
    assert_eq!(owner.read_count(), 1);
    assert_eq!(
        owner.after_present(next.id).unwrap().input,
        Some(Input::Click)
    );
    let full = owner.prepare(0.0, true, true).unwrap();
    assert_eq!(full.text, "NEXT");
    assert_eq!(full.input, Some(Input::RevealFill));
    assert_eq!(owner.read_count(), 1);
    assert_eq!(owner.after_present(full.id).unwrap().read_count, 2);

    // Held Ctrl is not a second persistent button. Release or focus loss
    // prevents old accumulated skip time from consuming this click.
    owner.ctrl(CtrlSide::Left, true, false);
    let a = owner.prepare(0.04, false, true).unwrap();
    owner.after_present(a.id).unwrap();
    owner.ctrl(CtrlSide::Left, false, false);
    let a = owner.prepare(1.0, false, true).unwrap();
    owner.after_present(a.id).unwrap();
    assert!(matches!(
        owner.state(),
        State::Waiting(Wait::Text(TextBarrier::Click { .. }))
    ));
    owner.ctrl(CtrlSide::Right, true, false);
    owner.focus(false);
    owner.suspended();
    let a = owner.prepare(10.0, true, false).unwrap();
    owner.after_present(a.id).unwrap();
    assert!(matches!(
        owner.state(),
        State::Waiting(Wait::Text(TextBarrier::Click { .. }))
    ));
    owner.focus(true);
    let a = owner.prepare(0.0, true, true).unwrap();
    assert_eq!(a.input, Some(Input::Click));
    assert_eq!(a.text, "NEXT");
    assert_eq!(a.visible_chars, 4);
    assert_eq!(a.stage_asset, 120);
    assert_eq!(owner.after_present(a.id).unwrap().read_count, 2);
    assert_eq!(owner.state(), State::Stopped(Stop::Halt));
}

#[test]
fn generated_hy_suspended_reveal_never_commits_read_or_accepts_input() {
    let mut owner = GeneratedHy::new().unwrap();
    let f = owner.prepare(0.0, false, true).unwrap();
    owner.after_present(f.id).unwrap();
    let f = owner.prepare(99.0, true, false).unwrap();
    assert_eq!(f.text, "");
    assert_eq!(f.input, None);
    assert_eq!(owner.after_present(f.id).unwrap().read_count, 0);
    let f = owner.prepare(0.0, true, true).unwrap();
    assert_eq!(f.text, "HELLO");
    assert_eq!(owner.read_count(), 0);
    assert_eq!(owner.after_present(f.id).unwrap().read_count, 1);
}

#[test]
fn generated_hy_suspended_stage_never_releases_or_dispatches() {
    let mut owner = GeneratedHy::new().unwrap();
    let original = owner.state();
    let frame = owner.prepare(10.0, true, false).unwrap();
    assert_eq!(frame.stage_asset, 110);
    assert_eq!(frame.input, None);
    owner.after_present(frame.id).unwrap();
    assert_eq!(owner.state(), original);
    assert_eq!(owner.read_count(), 0);
    let frame = owner.prepare(0.0, false, true).unwrap();
    owner.after_present(frame.id).unwrap();
    let frame = owner.prepare(0.0, true, true).unwrap();
    owner.after_present(frame.id).unwrap();
    assert_eq!(owner.read_count(), 1);
    let frame = owner.prepare(0.0, true, true).unwrap();
    // A consumed running click may be rendered, but the next Stage may
    // not be acknowledged on a later frozen frame.
    assert_eq!(frame.stage_asset, 120);
    owner.after_present(frame.id).unwrap();
    // A fresh initial Stage is the same owner rule; test the intermediate
    // by delivering the click and checking its actual stage ack above.
    let frame = owner.prepare(50.0, true, false).unwrap();
    assert!(frame.text.is_empty());
    owner.after_present(frame.id).unwrap();
    assert_eq!(owner.read_count(), 1);
    assert!(matches!(
        owner.state(),
        State::Waiting(Wait::Text(TextBarrier::Reveal(_)))
    ));
}

#[test]
fn generated_hy_held_ctrl_reports_only_its_actual_click_dispatch() {
    let mut owner = GeneratedHy::new().unwrap();
    let f = owner.prepare(0.0, false, true).unwrap();
    owner.after_present(f.id).unwrap();
    let f = owner.prepare(0.0, true, true).unwrap();
    owner.after_present(f.id).unwrap();
    owner.ctrl(CtrlSide::Left, true, false);
    let f = owner.prepare(0.04, false, true).unwrap();
    assert_eq!(f.input, None);
    owner.after_present(f.id).unwrap();
    let f = owner.prepare(0.04, false, true).unwrap();
    assert_eq!(f.input, Some(Input::SkipClick));
    assert_eq!(f.stage_asset, 120);
    assert_eq!(
        owner.after_present(f.id).unwrap().input,
        Some(Input::SkipClick)
    );
    owner.ctrl(CtrlSide::Left, false, false);
    let f = owner.prepare(0.0, false, true).unwrap();
    assert_eq!(f.text, "");
    assert_eq!(f.input, None);
    owner.after_present(f.id).unwrap();
    assert_eq!(owner.read_count(), 1);
}

fn enter_generated_choice(owner: &mut GeneratedHy) {
    let stage = owner.prepare(0.0, false, true).unwrap();
    assert!(stage.text.is_empty());
    owner.after_present(stage.id).unwrap();
    let text = owner.prepare(10.0, false, true).unwrap();
    assert_eq!(text.text, "HELLO");
    assert!(owner.after_present(text.id).unwrap().first_ready);
    let choice = owner.prepare(0.0, true, true).unwrap();
    assert_eq!(choice.input, Some(Input::Click));
    assert_eq!(choice.text, "");
    assert_eq!(owner.read_count(), 1);
    let selected = owner.choice_selection().unwrap();
    assert_eq!(
        (selected.selected, selected.enabled_mask, selected.presented),
        (0, 5, false)
    );
    assert!(
        choice
            .rects
            .iter()
            .any(|r| (r.x, r.y, r.width, r.height) == (20, 30, 12, 12))
    );
    assert_eq!(owner.after_present(choice.id + 1), Err(Error::StaleFrame));
    assert!(!owner.choice_selection().unwrap().presented);
    owner.after_present(choice.id).unwrap();
    assert!(owner.choice_selection().unwrap().presented);
}

#[test]
fn generated_hy_choice_navigation_is_authored_and_input_follows_presented_selection() {
    use hy::generated::ChoiceDirection::*;
    let mut owner = GeneratedHy::new_choice().unwrap();
    enter_generated_choice(&mut owner);
    let initial = owner.choice_selection().unwrap();

    // No wrap at the first row; source-disabled slots 1 and 3 cannot select.
    let edge = owner.prepare_input(0.0, false, Some(Up), true).unwrap();
    assert_eq!(edge.input, None);
    owner.after_present(edge.id).unwrap();
    let movement = owner.prepare_input(0.0, false, Some(Down), true).unwrap();
    assert_eq!(movement.input, Some(Input::ChoiceMove(2)));
    let selected = owner.choice_selection().unwrap();
    assert_eq!(
        (selected.generation, selected.selected, selected.presented),
        (initial.generation, 2, false)
    );
    assert!(
        movement
            .rects
            .iter()
            .any(|r| (r.x, r.y, r.width, r.height) == (20, 102, 12, 12))
    );
    assert!(
        !movement
            .rects
            .iter()
            .any(|r| (r.x, r.y, r.width, r.height) == (20, 30, 12, 12))
    );
    assert_eq!(owner.prepare(0.0, true, true), Err(Error::FramePending));
    assert_eq!(
        owner.after_present(movement.id).unwrap().input,
        Some(Input::ChoiceMove(2))
    );
    assert!(owner.choice_selection().unwrap().presented);
    let edge = owner.prepare_input(0.0, false, Some(Down), true).unwrap();
    assert_eq!(edge.input, None);
    owner.after_present(edge.id).unwrap();

    let branch = owner.prepare(9.0, true, true).unwrap();
    assert_eq!(branch.input, Some(Input::ChoiceSubmit(2)));
    assert_eq!(
        (branch.stage_asset, branch.background),
        (120, Background::Red)
    );
    assert!(branch.text.is_empty());
    assert_eq!(branch.rects.len(), 1);
    assert_eq!(owner.choice_selection(), None);
    assert_eq!(owner.after_present(branch.id).unwrap().read_count, 1);
    let text = owner.prepare(10.0, false, true).unwrap();
    assert_eq!(text.text, "NEXT");
    assert_eq!(owner.after_present(text.id).unwrap().read_count, 2);
    let end = owner.prepare(0.0, true, true).unwrap();
    assert_eq!(end.input, Some(Input::Click));
    owner.after_present(end.id).unwrap();
    assert_eq!(owner.state(), State::Stopped(Stop::Halt));
}

#[test]
fn generated_hy_choice_default_branch_and_reverse_navigation_are_actual_vm_dispatch() {
    use hy::generated::ChoiceDirection::*;
    let mut owner = GeneratedHy::new_choice().unwrap();
    enter_generated_choice(&mut owner);
    for (dir, chosen) in [(Down, 2), (Up, 0)] {
        let move_frame = owner.prepare_input(0.0, false, Some(dir), true).unwrap();
        assert_eq!(move_frame.input, Some(Input::ChoiceMove(chosen)));
        owner.after_present(move_frame.id).unwrap();
    }
    let branch = owner.prepare(0.0, true, true).unwrap();
    assert_eq!(branch.input, Some(Input::ChoiceSubmit(0)));
    assert_eq!(
        (branch.stage_asset, branch.background),
        (110, Background::Blue)
    );
    assert!(branch.rects.is_empty());
    owner.after_present(branch.id).unwrap();
    let text = owner.prepare(10.0, false, true).unwrap();
    assert_eq!(text.text, "ONE");
    assert_eq!(owner.after_present(text.id).unwrap().read_count, 2);
}

#[test]
fn generated_hy_choice_focus_suspend_and_held_ctrl_never_replay_unpainted_input() {
    use hy::generated::ChoiceDirection::*;
    let mut owner = GeneratedHy::new_choice().unwrap();
    enter_generated_choice(&mut owner);
    owner.ctrl(CtrlSide::Left, true, false);
    let held = owner.prepare(99.0, false, true).unwrap();
    owner.after_present(held.id).unwrap();
    assert_eq!(owner.choice_selection().unwrap().selected, 0);
    let moved = owner.prepare_input(0.0, false, Some(Down), true).unwrap();
    owner.focus(false);
    assert_eq!(owner.after_present(moved.id).unwrap().input, None);
    assert!(!owner.choice_selection().unwrap().presented);
    let frozen = owner.prepare_input(99.0, false, Some(Up), false).unwrap();
    assert_eq!(frozen.input, None);
    owner.after_present(frozen.id).unwrap();
    let refused = owner.prepare(99.0, true, true).unwrap(); // mismatched running/focus cannot confirm
    assert_eq!(refused.input, None);
    owner.after_present(refused.id).unwrap();
    assert!(!owner.choice_selection().unwrap().presented);
    owner.focus(true);
    let fresh = owner.prepare(99.0, true, true).unwrap();
    assert_eq!(fresh.input, None); // first new paint, stale confirm discarded
    owner.after_present(fresh.id).unwrap();
    assert_eq!(owner.choice_selection().unwrap().selected, 2);
    owner.suspended();
    let repaint = owner.prepare_input(0.0, false, Some(Up), true).unwrap();
    assert_eq!(repaint.input, None);
    owner.after_present(repaint.id).unwrap();
    assert!(owner.choice_selection().unwrap().presented);
    let branch = owner.prepare(0.0, true, true).unwrap();
    assert_eq!(branch.input, Some(Input::ChoiceSubmit(2)));
}

#[test]
fn generated_hy_choice_rejects_overlapping_command_without_mutating_pending_owner() {
    use hy::generated::ChoiceDirection::*;
    let mut owner = GeneratedHy::new_choice().unwrap();
    enter_generated_choice(&mut owner);
    let before = owner.choice_selection();
    assert_eq!(
        owner.prepare_input(0.0, true, Some(Down), true),
        Err(Error::Admission)
    );
    assert_eq!(owner.choice_selection(), before);
    let branch = owner.prepare(0.0, true, true).unwrap();
    assert_eq!(branch.input, Some(Input::ChoiceSubmit(0)));
}
