"""Closed technical source facts, not a portable scene or input offer."""
_FIELDS = ("load", "branch", "handler", "site", "target")
_REASONS = frozenset(("limit", "bounds", "decode", "loop", "condition", "indirect",
                      "call", "call_before", "return", "write", "opcode"))


def valid_source(row):
    if type(row) is not dict or row.keys() != {*_FIELDS, "reason", "hit"}:
        return False
    if not all(type(row[k]) is int and (row[k] == 0 or
                0x63a470 <= row[k] < 0x63b657) for k in _FIELDS[:-1]):
        return False
    if type(row["target"]) is not int or not (row["target"] == 0 or
                                              0x400000 <= row["target"] < 0x5011000):
        return False
    return (type(row["reason"]) is str and row["reason"] in _REASONS
            and type(row["hit"]) is bool and bool(row["branch"]) == bool(row["handler"])
            and (not row["handler"] or row["load"] != 0)
            and (not row["hit"] or row["handler"] != 0)
            and ((row["reason"] == "call") == bool(row["target"]))
            and (not row["target"] or bool(row["handler"] and row["site"])))


def format_source(row):
    if row is None:
        return "none"
    if not valid_source(row):
        raise ValueError("unverified_proc1_source")
    return "_".join([*(f"{row[k]:x}" for k in _FIELDS),
                      str(int(row["hit"])), row["reason"]])


def valid_source_token(token, proc_type):
    if token == "none":
        return True
    if proc_type != "1":
        return False
    try:
        *words, hit, reason = token.split("_", 6)
        if len(words) != len(_FIELDS) or hit not in ("0", "1"):
            return False
        row = {k: int(v, 16) for k, v in zip(_FIELDS, words)}
        row.update(hit=hit == "1", reason=reason)
        return valid_source(row) and format_source(row) == token
    except (TypeError, ValueError):
        return False
