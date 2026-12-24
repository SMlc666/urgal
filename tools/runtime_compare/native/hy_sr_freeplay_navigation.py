"""One-shot navigator for already-owned, profile-verified Hy process.

Receipt sequence comes from the existing native UI pump. Coordinate/public
trace separation is the caller's responsibility. No game/session discovery.
"""
from dataclasses import dataclass


SELECTOR_HOVER_REFUSALS = frozenset({
    "hover_missing", "hover_stale", "hover_not_target", "hover_geometry_changed",
})
SELECTOR_INPUT_REFUSALS = SELECTOR_HOVER_REFUSALS | {
    "hover_binding_unavailable", "foreground_owner", "client_geometry", "invalid_point", "cursor_placement",
    "cursor_move", "observer_unreadable", "observer_pending", "observer_phase_changed",
    "same_window_recheck", "mouse_down", "mouse_up_or_focus", "other",
}
SELECTOR_HOVER_BUCKETS = (
    ("cursor", ("point", "elsewhere", "unknown"), "unknown"),
    ("route", ("target", "root_empty", "root_other", "selector_empty",
               "selector_other", "unknown"), "unknown"),
    ("queue", ("exact", "exact_drained", "other", "unobserved"), "unobserved"),
)


SELECTOR_HOVER_PROBE_PREFIX = "selector_hover_probe:"
_SELECTOR_READ_GUARDS = {
    "wrapper_scope", "hyp_binding", "owner_binding", "owner_type", "owner_flag_a", "owner_flag_b",
    "selector_form", "selector_active", "selector_preview", "selector_index",
    "difficulty", "autoplay", "forced_autoplay", "chart_list", "chart_count", "chart_rows",
    "chart_string", "chart_length", "chart_tag", "component_alias",
    "play_callback", "play_callback_owner", "play_click_enabled", "root_geometry", "clip",
} | {
    f"{component}_{gate}" for component in ("root", "panel", "play")
    for gate in ("type", "enabled", "visible", "hit_test", "capture", "parent", "position", "size")
}
_SELECTOR_READ_BUCKETS = (
    {f"read_{prefix}{guard}" for prefix in ("", "flip_") for guard in _SELECTOR_READ_GUARDS}
    | {"read_guard_changed", "read_witness_changed", "read_body_exception"}
)
SELECTOR_HOVER_PROBE_BUCKETS = (
    {"not_polled", "different_binding", "unverified_read", "hover_transition", "not_hovered",
     "cursor_or_point_mismatch", "issued", "read_exception", "pump_revoked"} | _SELECTOR_READ_BUCKETS,
    {"unobserved", "same_binding", "different_binding", "both"},
    {"no_late_receipt", "receipt_after_deadline"},
)


def selector_hover_probe_phase(probe, hit, timing):
    values = (probe, hit, timing)
    return SELECTOR_HOVER_PROBE_PREFIX + ":".join(
        v if type(v) is str and v in allowed else "unknown"
        for v, allowed in zip(values, SELECTOR_HOVER_PROBE_BUCKETS))


def is_selector_hover_probe_phase(category):
    if type(category) is not str or not category.startswith(SELECTOR_HOVER_PROBE_PREFIX):
        return False
    values = category[len(SELECTOR_HOVER_PROBE_PREFIX):].split(":")
    return len(values) == 3 and category == selector_hover_probe_phase(*values)


def selector_diagnostic(category):
    """Unpack only the native probe's fixed selector-refusal vocabulary."""
    if type(category) is not str:
        return None
    prefix = "selector_input_"
    if category.startswith(prefix):
        reason = category[len(prefix):]
        return {"reason": reason} if reason in SELECTOR_INPUT_REFUSALS else None
    prefix = "selector_hover_evidence:"
    if category.startswith(prefix):
        values = category[len(prefix):].split(":")
        if len(values) == len(SELECTOR_HOVER_BUCKETS) and all(
                value in allowed for value, (_, allowed, _) in zip(values, SELECTOR_HOVER_BUCKETS)):
            return {"hover": {key: value for value, (key, _, _) in zip(values, SELECTOR_HOVER_BUCKETS)}}
    return None


@dataclass(frozen=True)
class Target:
    observation: int
    surface: str
    point: tuple[int, int]
    hovered: bool

    @classmethod
    def from_wire(cls, value):
        if (type(value) is not dict or value.keys() != {"observation", "surface", "point", "hovered"}
                or type(value["point"]) is not list):
            return None
        return cls(value["observation"], value["surface"], tuple(value["point"]), value["hovered"])

    def valid_after(self, surface, observation):
        return (type(self.observation) is int and observation < self.observation < 2**32
                and self.surface == surface and type(self.hovered) is bool
                and type(self.point) is tuple and len(self.point) == 2
                and all(type(v) is int and 0 < v < end for v, end in zip(self.point, (639,479))))


def run_free_play_route(await_target, tap, await_perform, *, selector_key=None, selector_only=False):
    """Call once for one fresh owned child. Return first refusal, never retry.

    await_target(surface, after, point) waits for bounded fresh pump receipt;
    point=None accepts a typed unhovered target; otherwise require hover at point.
    tap(point, before_press) must check owner/focus/point again immediately after
    before_press returns (not only before it), then issue at most one normal
    down/up pair. Returns a fixed error or None; release on successful down.
    selector_key=(send_space, admit_space) optionally replaces only the selector tap;
    admit_space independently proves a fresh keyboard owner and returns its sequence.
    await_perform(after) consumes only the independent typed rhythm adapter's
    actual Musicu phase-3 Free Play join, newer than the last selector witness.
    """
    # A retained title adapter may already have consumed its actual title
    # route. Continue on the same owner with the very same selector gate.
    if type(selector_only) is not bool:
        return "free_play_selector_target_unavailable"
    sequence = 0
    for surface in ("free_play_selector",) if selector_only else ("title", "free_play_selector"):
        target = await_target(surface, sequence, None)
        if type(target) is not Target or not target.valid_after(surface, sequence):
            return f"{surface}_target_unavailable"
        sequence = target.observation
        admitted = False
        keyboard = surface == 'free_play_selector' and selector_key is not None

        def before_press():
            nonlocal sequence, admitted
            if admitted:
                return False
            if keyboard:
                fresh = selector_key[1](sequence)
                if type(fresh) is not int or not sequence < fresh < 2**32:
                    return False
                sequence = fresh
                admitted = True
                return True
            hovered = await_target(surface, sequence, target.point)
            if (type(hovered) is not Target or not hovered.valid_after(surface, sequence)
                    or not hovered.hovered or hovered.point != target.point):
                return False
            sequence = hovered.observation
            admitted = True
            return True

        error = selector_key[0](before_press) if keyboard else tap(target.point, before_press)
        if error is not None:
            return f"{surface}_input_refused"
        if not admitted:
            return f"{surface}_target_unavailable"
    return "perform" if await_perform(sequence) is True else "perform_unobserved"
