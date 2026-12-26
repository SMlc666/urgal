// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

use siglus_scene_vm::runtime::{
    CommandContext, DecideAction, DecideScope, DecidedWait, globals, input::VmKey,
};

#[test]
fn real_modal_dismissal_neither_consumes_nor_rekeys_the_underlying_wait() {
    let mut ctx = CommandContext::new(std::env::temp_dir());
    ctx.wait_for_keylist_decide(true);
    let armed = ctx.observe_decide_wait().expect("native hard wait");
    assert!(armed.enter);
    ctx.request_internal_system_messagebox_no_return(
        0,
        false,
        "Generated modal".to_owned(),
        vec![globals::SystemMessageBoxButton {
            label: "OK".to_owned(),
            value: 1,
        }],
    );
    assert_eq!(ctx.observe_decide_wait(), None);

    ctx.on_key_down_observed(VmKey::Enter, false);
    assert!(ctx.globals.system.messagebox_modal.is_none());
    assert_eq!(ctx.on_key_up_observed(VmKey::Enter), None);
    assert_eq!(ctx.observe_decide_wait(), Some(armed));

    ctx.on_key_down_observed(VmKey::Enter, false);
    assert_eq!(
        ctx.on_key_up_observed(VmKey::Enter),
        Some(DecidedWait {
            generation: armed.generation,
            action: DecideAction::Enter,
        }),
    );
    assert_eq!(ctx.observe_decide_wait(), None);
}

#[test]
fn actual_message_reveal_to_enter_wait_never_attests_held_or_auto_action() {
    fn start(ctx: &mut CommandContext) {
        ctx.ui.append_message("Generated ordinary message");
        ctx.ui.begin_wait_message();
        ctx.wait.wait_message_reveal_then_key();
    }
    fn reveal(ctx: &mut CommandContext) {
        ctx.ui.reveal_message_now();
        let _ = ctx.wait_poll();
        assert!(ctx.wait.message_key_waiting());
    }

    let mut ctx = CommandContext::new(std::env::temp_dir());
    start(&mut ctx);
    assert_eq!(ctx.observe_decide_wait(), None);
    ctx.on_key_down_observed(VmKey::Enter, false);
    reveal(&mut ctx);
    assert_eq!(ctx.on_key_up_observed(VmKey::Enter), None);
    ctx.input.next_frame();

    start(&mut ctx);
    reveal(&mut ctx);
    let first = ctx.observe_decide_wait().expect("normal message-key wait");
    assert_eq!(first.scope, DecideScope::MessageKey);
    assert!(first.enter && !first.primary_pointer);
    assert_eq!(ctx.on_key_up_observed(VmKey::Enter), None);
    ctx.globals.script.auto_mode_flag = true;
    assert_eq!(ctx.observe_decide_wait(), None);
    ctx.globals.script.auto_mode_flag = false;
    ctx.on_key_down_observed(VmKey::Enter, false);
    assert_eq!(
        ctx.on_key_up_observed(VmKey::Enter),
        Some(DecidedWait {
            generation: first.generation,
            action: DecideAction::Enter
        }),
    );
    assert!(!ctx.wait.message_key_waiting());
    assert_eq!(ctx.observe_decide_wait(), None);

    ctx.wait_for_keylist_decide(true);
    let hard = ctx.observe_decide_wait().expect("next ordinary hard wait");
    assert_eq!(hard.scope, DecideScope::Hard);
    assert!(hard.generation > first.generation);
}

#[cfg(feature = "test-fixtures")]
#[test]
fn authored_selector_restore_does_not_alias_a_wait_or_inherit_a_held_proof() {
    use siglus_scene_vm::{
        runtime::{DecideWait, forms::codes, input::VmMouseButton},
        scene_stream::SceneStream,
        vm::SceneVm,
    };
    use urgal_siglus_core::fixture;

    fn walk_to_wait(vm: &mut SceneVm<'_>) -> DecideWait {
        for _ in 0..32 {
            if let Some(offer) = vm.ctx.observe_decide_wait() {
                return offer;
            }
            assert!(vm.step().expect("generated program step"));
        }
        panic!("generated program never entered a native wait");
    }

    let mut code = fixture::Code::default();
    code.line(1)
        .command(&[codes::ELM_GLOBAL_SELPOINT], &[])
        .line(2)
        .command(&[codes::ELM_GLOBAL_KEY, codes::ELM_KEYLIST_WAIT_FORCE], &[])
        .line(3)
        .command(&[codes::ELM_GLOBAL_KEY, codes::ELM_KEYLIST_WAIT_FORCE], &[]);
    let body = fixture::scene_chunk(&code.eof(), &[]);
    let mut vm = SceneVm::new(
        SceneStream::new(&body).unwrap(),
        CommandContext::new(std::env::temp_dir()),
    );
    let first = walk_to_wait(&mut vm);
    assert!(vm.has_sel_point());
    vm.ctx.on_key_down_observed(VmKey::Enter, false);
    assert_eq!(
        vm.ctx.on_key_up_observed(VmKey::Enter).unwrap().generation,
        first.generation
    );
    let second = walk_to_wait(&mut vm);
    assert!(second.generation > first.generation);
    vm.ctx.on_key_down_observed(VmKey::Enter, false);
    assert!(vm.restore_last_sel_point());
    assert_eq!(vm.ctx.observe_decide_wait(), None);
    let recreated = walk_to_wait(&mut vm);
    assert!(recreated.generation > second.generation);
    assert_eq!(vm.ctx.on_key_up_observed(VmKey::Enter), None);

    vm.ctx.begin_runtime_load_apply();
    vm.ctx.wait_for_keylist_decide(true);
    let load = vm.ctx.observe_decide_wait().unwrap();
    assert!(load.generation > recreated.generation);
    vm.ctx.reset_for_scene_restart();
    vm.ctx.wait_for_keylist_decide(true);
    let restart = vm.ctx.observe_decide_wait().unwrap();
    assert!(restart.generation > load.generation);
    assert_eq!(vm.ctx.on_mouse_up_observed(VmMouseButton::Left, true), None);
}
