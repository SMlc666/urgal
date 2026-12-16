"""Unwired, source-only port witness for a separately authenticated transfer."""
from dataclasses import dataclass

from hosted_port_room_route import OwnedScope, RoomProjection
from opening_a01_actor_tail import FRESH_MS, SOURCE, Wait, _preserved, _typed, _visible
from opening_a01_actor_tail_bridge import PassiveClose, _app_image, _bracket, _check_receipt, _same_window
from opening_a01_room_ordinary import _body
from opening_escape_stable import Interval, NS_MS, Unobserved, valid
from opening_escape_x11 import record_scope

SEED = f"actor wait {SOURCE}".encode("ascii")


@dataclass(frozen=True, eq=False)
class TransferProof:
    """Private same-role receipt; a trusted verifier binds it, not its fields."""
    closed: PassiveClose
    legacy_last: int
    first_new: int
    interval: Interval   # Same host clock spanning authenticated adoption.


def qualify_seed(closed, bind_transfer, *, verify_transfer, verify_process, clock):
    """Qualify one independent app-frame bracket. Never authorizes input.

    No live bind_transfer/verify_transfer provider is installed. A future
    reviewed provider must authenticate sole legacy callback entry,
    disconnection, drained in-flight work and the same new writer lease
    at the same role process/window/file. Packet equality alone is never
    that attestation. The receipt/frames don't leave this function.
    """
    def refuse(stage):
        raise Unobserved(stage)

    def key():
        return (window.display,window.xid,window.expected_pid,window.depth,window.role,window.exact_focus,
                window.env.get("XAUTHORITY"),owner.window is window,owner.root,owner.display,
                id(owner.api),id(owner.view),owner.view.display,owner.pid_atom,
                projection.path,projection.nonce,projection.strict_file,projection.max_age_ns)

    try:
        if type(closed) is not PassiveClose or not all(callable(f) for f in
                (bind_transfer,verify_transfer,verify_process,clock)):
            refuse("seed_transfer_setup")
        window,owner,projection = closed.window,closed.owner,closed.projection
        if (type(owner) is not OwnedScope or owner.window is not window
                or type(projection) is not RoomProjection or projection.actor_motion is not True
                or projection.strict_file is not True or projection.max_age_ns != 72*NS_MS
                or closed.native_binding != () or not owner.root or owner.root == window.xid
                or not owner.display or owner.view.display != owner.display or owner.view.api is not owner.api):
            refuse("seed_transfer_setup")
        _check_receipt(closed,"port",clock)
        receiver = key()
        prior = projection.previous
        if type(prior) is not int or prior < 1 or projection.previous_raw != b"%s %d %s" % (
                projection.nonce,prior,SEED):
            refuse("seed_transfer_previous")
        proof = None

        def verify():
            if (key() != receiver or verify_process() is not None
                    or (proof is not None and verify_transfer(proof) is not True)):
                refuse("seed_transfer_owner")
            record_scope(window)
            owner.check()
            if key() != receiver:
                refuse("seed_transfer_owner")

        verify()
        previous = closed.terminal.image.copy()
        request = clock()
        proof = bind_transfer(closed)
        if (type(proof) is not TransferProof or proof.closed is not closed
                or type(proof.legacy_last) is not int or type(proof.first_new) is not int
                or not prior <= proof.legacy_last or proof.first_new != proof.legacy_last+1
                or proof.first_new > 9999999999
                or not valid(proof.interval,150) or not request <= proof.interval.begin
                or not proof.interval.end <= clock() or clock()-closed.done_ns > 150*NS_MS):
            refuse("seed_transfer_receipt")
        generation = proof.first_new

        def typed():
            nonlocal generation
            row = projection._payload()
            if row is None or row[0] < generation or row[1] != SEED:
                return None
            generation = row[0]
            return Wait(SOURCE)

        try:
            frame = _bracket(closed,typed,verify,lambda:_same_window(owner.view,owner.root,None,window),
                             lambda:_app_image(owner.view,window),clock)
        except Unobserved as exc:
            if str(exc) in ("tail_capture_x11","tail_capture_cover","port_actor_image"):
                refuse("seed_transfer_capture")
            raise
        if (not valid(frame.interval,FRESH_MS) or frame.interval.begin < proof.interval.end
                or not _typed(frame,SOURCE)):
            refuse("seed_transfer_wait")
        if not _visible(frame) or not _preserved(previous,frame.image) or _body(previous) != _body(frame.image):
            refuse("seed_transfer_optics")
        verify()
        if clock()-frame.interval.end > FRESH_MS*NS_MS:
            refuse("seed_transfer_wait")
        # Intentionally no XRecord or authorization. A caller may report
        # only the scoped same-seed qualification, never batch coverage.
        return {"status":"OBSERVED","stage":"port_seed_transfer"}
    except Unobserved as exc:
        # Legacy receipt failures are fixed internally but don't expand
        # the stage vocabulary of this standalone witness.
        label = str(exc)
        if label not in ("seed_transfer_setup","seed_transfer_previous","seed_transfer_owner",
                         "seed_transfer_receipt","seed_transfer_wait","seed_transfer_optics",
                         "seed_transfer_capture"):
            label = "seed_transfer_setup"
        return {"status":"NOT_RUN","stage":label}
    except (OSError,ValueError,RuntimeError,AttributeError,TypeError):
        return {"status":"NOT_RUN","stage":"seed_transfer_setup"}
