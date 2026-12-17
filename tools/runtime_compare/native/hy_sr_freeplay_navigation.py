"""One-shot navigator for already-owned, profile-verified Hy process.

Receipt sequence comes from the existing native UI pump. Coordinate/public
trace separation is the caller's responsibility. No game/session discovery.
"""
from dataclasses import dataclass


@dataclass(frozen=True)
class Target:
    observation: int
    surface: str
    point: tuple[int, int]
    hovered: bool

    def valid_after(self, surface, observation):
        return (type(self.observation) is int and observation < self.observation < 2**32
                and self.surface == surface and type(self.hovered) is bool
                and type(self.point) is tuple and len(self.point) == 2
                and all(type(v) is int and 0 < v < end for v, end in zip(self.point, (639,479))))


def run_free_play_route(await_target, tap, await_perform):
    """Call once for one fresh owned child. Return first refusal, never retry.

    await_target(surface, after, point) waits for bounded fresh pump receipt;
    point=None accepts a typed unhovered target; otherwise require hover at point.
    tap(point, before_press) must check owner/focus/point again immediately after
    before_press returns (not only before it), then issue at most one normal
    down/up pair. Returns a fixed error or None; release on successful down.
    await_perform(after) consumes only the independent typed rhythm adapter's
    actual Musicu phase-3 Free Play join, newer than the last selector witness.
    """
    sequence = 0
    for surface in ("title", "free_play_selector"):
        target = await_target(surface, sequence, None)
        if type(target) is not Target or not target.valid_after(surface, sequence):
            return f"{surface}_target_unavailable"
        sequence = target.observation
        admitted = False

        def before_press():
            nonlocal sequence, admitted
            if admitted:
                return False
            hovered = await_target(surface, sequence, target.point)
            if (type(hovered) is not Target or not hovered.valid_after(surface, sequence)
                    or not hovered.hovered or hovered.point != target.point):
                return False
            sequence = hovered.observation
            admitted = True
            return True

        error = tap(target.point, before_press)
        if error is not None:
            return f"{surface}_input_refused"
        if not admitted:
            return f"{surface}_target_unavailable"
    return "perform" if await_perform(sequence) is True else "perform_unobserved"
