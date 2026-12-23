"""Typed closed observations from bounded generated Hy rhythm occurrences."""
NOTE = "rhythm.note"
FIELDS = {"ordinal": "int", "judge": "str", "points": "int", "motion": "str", "key_mix": "str"}
VISUAL_FIELDS = {**FIELDS, "treble": "str", "upper_art": "str"}
_REFUSALS = frozenset({
    "rhythm_unverified", "invalid_window", "owner_changed", "glyph_source_unavailable", "no_manual_note",
    "chart_budget", "note_overlap", "progress_budget", "clock_regressed", "clock_stalled",
    "candidate_stale", "input_unverified", "projection_budget", "note_projection_unobserved",
    "candidate_window_elapsed", "wall_budget", "key_or_paint_unverified",
    "post_hit_owner_changed", "post_hit_paint_gap", "post_hit_competing_input",
    "post_hit_competing_commit", "post_hit_miss_interference", "post_hit_clock_unobserved",
    "unverified_scope", "unverified_note", "key_mix_unobserved",
})


def note_occurrence_rows(packet, *, visual=False, partial_visual=False, expected_count=2, allow_absence=False):
    """An incomplete window is not an omitted event or a malformed receipt.

    The local generated profile supplies the exact number of rows; a child
    never decides which shorter prefix is sufficient.
    """
    if (type(expected_count) is not int or not 1 <= expected_count <= 4 or type(allow_absence) is not bool
            or (allow_absence and (not visual or partial_visual)) or (partial_visual and not visual)
            or type(packet) is not dict or packet.get("end") is not True):
        return (), "invalid"
    if packet.get("status") == "not_run":
        reason = packet.get("reason")
        if (packet.keys() == {"status", "reason", "end"} and type(reason) is str
                and (reason in _REFUSALS or visual and reason == "visual_unverified")):
            return (), reason
        return (), "invalid"
    if packet.keys() != {"status", "rows", "end"} or packet["status"] != "observed":
        return (), "invalid"
    rows = packet["rows"]
    if type(rows) is not list or len(rows) != expected_count:
        return (), "invalid"
    fields = VISUAL_FIELDS if visual else FIELDS
    motion = ("bounced", "stationary", "absent_samples") if allow_absence else ("bounced", "stationary")
    for i, row in enumerate(rows, 1):
        if (type(row) is not dict or row.keys() != {"event", "t_us", "fields"} or row["event"] != NOTE
                or type(row["t_us"]) is not int or row["t_us"] != 0 or type(row["fields"]) is not dict):
            return (), "invalid"
        f = row["fields"]
        if (f.keys() != fields.keys() or type(f["ordinal"]) is not int or f["ordinal"] != i
                or f["judge"] not in ("good", "great") or type(f["points"]) is not int
                or not 0 < f["points"] <= 311 or f["motion"] not in motion
                or f["key_mix"] not in ("present", "quiet")):
            return (), "invalid"
        unknown = ("unverified",) if partial_visual else ()
        if visual and (f["treble"] not in ("animated", "unchanged_samples", *unknown)
                       or f["upper_art"] not in ("matched_samples", "different_samples", *unknown)):
            return (), "invalid"
    return tuple(rows), None
