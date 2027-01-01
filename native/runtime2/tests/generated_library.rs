//! A separate Rust consumer uses the same safe owner-local types that a later
//! platform adapter can import. No platform surface or mock GPU acceptance.
use std::time::Duration;
use urgal_native_runtime::{Extent, Session, TargetGate};

#[test]
fn external_owner_uses_the_shared_session_and_target_gate() {
    let size = Extent {
        width: 17,
        height: 9,
    };
    let mut gate = TargetGate::new();
    gate.attach(1, size, "generated target").unwrap();
    let mut session = Session::start(Duration::ZERO);
    session.confirm(true);
    let pressed = session
        .step(Duration::from_millis(16))
        .unwrap()
        .unwrap()
        .confirm_pressed;
    assert!(pressed);
    assert_eq!(
        gate.draw(1, size, |target| *target),
        Some("generated target")
    );
    assert_eq!(gate.retire_through(1), Some("generated target"));
    assert!(gate.draw(1, size, |_| ()).is_none());
}
