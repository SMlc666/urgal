"""Typed closed observations from the generated Hy pair witness."""
NOTE = "rhythm.note"
FIELDS = {"ordinal": "int", "judge": "str", "points": "int", "motion": "str", "key_mix": "str"}
_REFUSALS = frozenset({
    "rhythm_unverified", "invalid_window", "owner_changed", "glyph_source_unavailable", "no_manual_note",
    "chart_budget", "note_overlap", "progress_budget", "clock_regressed", "clock_stalled",
    "candidate_stale", "input_unverified", "projection_budget", "note_projection_unobserved",
    "candidate_window_elapsed", "wall_budget", "key_or_paint_unverified",
    "post_hit_owner_changed", "post_hit_paint_gap", "post_hit_competing_input",
    "post_hit_competing_commit", "post_hit_miss_interference", "post_hit_clock_unobserved",
    "unverified_scope", "unverified_note", "key_mix_unobserved",
})


def note_occurrence_rows(packet):
    """An incomplete window is not an omitted event or a malformed receipt."""
    if type(packet) is not dict or packet.get("end") is not True:
        return (), "invalid"
    if packet.get("status") == "not_run":
        reason = packet.get("reason")
        return (), (reason if packet.keys() == {"status", "reason", "end"}
                    and type(reason) is str and reason in _REFUSALS else "invalid")
    if packet.keys() != {"status", "rows", "end"} or packet["status"] != "observed":
        return (), "invalid"
    rows = packet["rows"]
    if type(rows) is not list or len(rows) != 2:
        return (), "invalid"
    for i, row in enumerate(rows, 1):
        if (type(row) is not dict or row.keys() != {"event", "t_us", "fields"} or row["event"] != NOTE
                or type(row["t_us"]) is not int or row["t_us"] != 0 or type(row["fields"]) is not dict):
            return (), "invalid"
        f = row["fields"]
        if (f.keys() != FIELDS.keys() or type(f["ordinal"]) is not int or f["ordinal"] != i
                or f["judge"] not in ("good", "great") or type(f["points"]) is not int
                or not 0 < f["points"] <= 311 or f["motion"] not in ("bounced", "stationary")
                or f["key_mix"] not in ("present", "quiet")):
            return (), "invalid"
    return tuple(rows), None
