// Actual new generated owner drives current choice/input/stage/text pipeline,
// using matching logical presentation receipts (no actual GPU in this probe).
#![allow(dead_code)]
#[path = "../mod.rs"]
mod hy;
use hy::generated::{ChoiceDirection, GeneratedHy, Input};
use hy::vm::{Stop, session::State};

fn main() {
    for selected in [0, 2] {
        let mut owner = GeneratedHy::new_choice().unwrap();
        let stage = owner.prepare(0.0, false, true).unwrap();
        owner.after_present(stage.id).unwrap();
        let text = owner.prepare(10.0, false, true).unwrap();
        owner.after_present(text.id).unwrap();
        let choice = owner.prepare(0.0, true, true).unwrap();
        owner.after_present(choice.id).unwrap();
        if selected == 2 {
            let nav = owner
                .prepare_input(0.0, false, Some(ChoiceDirection::Down), true)
                .unwrap();
            assert_eq!(nav.input, Some(Input::ChoiceMove(2)));
            owner.after_present(nav.id).unwrap();
        }
        let stage = owner.prepare(0.0, true, true).unwrap();
        assert_eq!(stage.input, Some(Input::ChoiceSubmit(selected)));
        owner.after_present(stage.id).unwrap();
        let text = owner.prepare(10.0, false, true).unwrap();
        let actor = text
            .rects
            .iter()
            .any(|r| (r.x, r.y, r.width, r.height) == (112, 35, 44, 95));
        owner.after_present(text.id).unwrap();
        let end = owner.prepare(0.0, true, true).unwrap();
        owner.after_present(end.id).unwrap();
        assert_eq!(owner.state(), State::Stopped(Stop::Halt));
        println!(
            "HY_GENERATED_BRANCH selected={selected} asset={} text={} actor={}",
            text.stage_asset,
            text.text,
            u8::from(actor)
        );
    }
}
