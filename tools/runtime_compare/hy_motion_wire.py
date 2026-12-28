"""Untimed Hy logical update evidence; no random phase or pixel comparison."""
from compare import Refused


MOTION_EVENT = "hy.motion.effect"
PAINT_EVENT = "hy.motion.paint"
NATURAL_EVENT = "hy.rhythm.natural"
MOTION_EVENTS = {MOTION_EVENT: {"fields": {"facet": "str", "update": "str"}},
                 PAINT_EVENT: {"fields": {"facet": "str", "change": "str"}},
                 NATURAL_EVENT: {"fields": {"facet": "str", "trigger": "str", "score": "str", "gauge": "str", "streak": "str", "clef": "str"}}}
MOTION_KEYS = {MOTION_EVENT: ("facet",), PAINT_EVENT: ("facet",), NATURAL_EVENT: ("facet",)}
MOTION_UNKNOWN = {MOTION_EVENT: ("update",), PAINT_EVENT: ("change",),
                  NATURAL_EVENT: ("trigger", "score", "gauge", "streak", "clef")}
FACETS = ("clock", "rain5", "eye0", "feather0", "eye1", "feather1", "eye2", "feather2")


def _check(ok):
    if not ok:
        raise Refused("explore_media_coverage")


def _integers(value, length):
    return (type(value) is list and len(value) == length
            and all(type(n) is int and -(2**31) <= n < 2**31 for n in value))


def _applied(facet, ticks, before, after):
    """Compare the actual state relation in each engine, never phase origins."""
    if facet == "clock":
        p, visible = before
        q, shown = after
        return 0 <= p < 30 and visible == int(p < 15) and q == (p + ticks) % 30 and shown == int(q < 15)
    if facet == "rain5":
        p, = before
        return 0 <= p < 2 and after == [0 if p + ticks >= 2 else p + ticks]
    p, f = before
    q, g = after
    if not (0 <= f <= 2 and 0 <= g <= 2):
        return False
    if facet.startswith("feather"):
        if not 0 <= p < 8:
            return False
        n = (p + 1) % 8
        return q == n and g == (f if n % 2 else (0, 1, 2, 1)[n // 2])
    if not 0 <= p < 4000:
        return False
    if p == 0:
        return 1014 <= q <= 1073 and g == f
    if p == 2000:
        return 3014 <= q <= 3073 and g == f
    n = 2090 if p == 1000 else 90 if p == 3000 else p - 1
    if (p > 1000 and p < 2000 and n <= 1014 or p > 3000 and n <= 3006) and n % 2 == 0:
        f = (0, 1, 2, 1, 0, 1, 2, 1)[(n % 1000) // 2]
    return q == n and g == f


def rows(samples):
    """Only independently qualified live fields enter this bounded projection.

    Missing effect eligibility, untouched/no delivery, or an unsupported
    branch is an explicit unknown; it cannot assert missing art or a pass.
    A known active effect whose state violates the native update relation
    is a genuine difference, independent of the other engine's random phase.
    """
    _check(type(samples) is dict and samples.keys() <= set(FACETS))
    result = []
    for facet in FACETS:
        sample = samples.get(facet)
        value = "unverified"
        if type(sample) is dict and sample == {"delivery": "omitted"}:
            # A qualified active port facet missed its actual ordinary
            # scheduling contract. This is not a fabricated tick value.
            value = "violates_update"
        elif sample is not None:
            _check(type(sample) is dict and sample.keys() == {"ticks", "before", "after"})
            ticks, before, after = sample["ticks"], sample["before"], sample["after"]
            _check(type(ticks) is int and 0 < ticks <= 1_000_000
                   and _integers(before, 1 if facet == "rain5" else 2)
                   and _integers(after, 1 if facet == "rain5" else 2))
            value = "applied" if _applied(facet, ticks, before, after) else "violates_update"
        result.append({"event": MOTION_EVENT, "t_us": 0, "fields": {"facet": facet, "update": value}})
    return tuple(result)


def paint_rows(value):
    _check(type(value) is str and value in ("changed", "stationary", "unverified"))
    return ({"event": PAINT_EVENT, "t_us": 0, "fields": {"facet": "clock", "change": value}},)


def native_rows(packet, generation):
    if packet is None:
        return (*rows({}), *paint_rows("unverified"))
    _check(type(packet) is dict and packet.keys() == {"generation", "sample"}
           and type(packet["generation"]) is int and packet["generation"] == generation)
    sample = packet["sample"]
    _check(type(sample) is dict and sample.keys() == {"event", "generation", "elapsed_ticks", "clock", "rain", "actors", "paint"}
           and sample["event"] == "hy.motion.update" and sample["paint"] in ("unverified", "changed")
           and type(sample["generation"]) is int and 0 < sample["generation"] < 2**53
           and type(sample["elapsed_ticks"]) is int and 0 < sample["elapsed_ticks"] <= 1_000_000
           and type(sample["actors"]) is list and len(sample["actors"]) == 3)
    values = {"clock": sample["clock"], "rain5": sample["rain"]}
    for i, actor in enumerate(sample["actors"]):
        _check(type(actor) is dict and actor.keys() == {"slot", "eye", "feather"}
               and type(actor["slot"]) is int and actor["slot"] == i)
        values[f"eye{i}"], values[f"feather{i}"] = actor["eye"], actor["feather"]
    observed = {}
    for name, item in values.items():
        if item == {"status": "unverified"}:
            continue
        required = {"status", "before", "after"} | ({"regenerated"} if name == "rain5" else set())
        _check(type(item) is dict and item.keys() == required and item["status"] == "observed")
        if name == "rain5":
            _check(type(item["regenerated"]) is bool and _integers(item["before"], 1)
                   and item["regenerated"] == (item["before"][0] + sample["elapsed_ticks"] >= 2))
        observed[name] = {"ticks": sample["elapsed_ticks"], "before": item["before"], "after": item["after"]}
    output = rows(observed)
    # The original projection already validated its exact code relation. If
    # the host decoder disagrees, refuse rather than label a false difference.
    _check(all(row["fields"]["update"] != "violates_update" for row in output))
    if sample["paint"] == "changed":
        _check(any(row["event"] == MOTION_EVENT and row["fields"] == {"facet": "clock", "update": "applied"}
                   for row in output))
    return (*output, *paint_rows(sample["paint"]))



def natural_rows(sample):
    fields = {"facet": "natural_timeout", "trigger": "unverified", "score": "unverified", "gauge": "unverified", "streak": "unverified", "clef": "unverified"}
    if sample is not None:
        _check(type(sample) is dict and sample.keys() == {"ordinal", "tier", "before", "after", "clef"}
               and type(sample["ordinal"]) is int and 0 < sample["ordinal"] < 2**32
               and type(sample["tier"]) is int and sample["tier"] == 0
               and (sample["clef"] is None or type(sample["clef"]) is int and 0 <= sample["clef"] <= 6))
        before, after = sample["before"], sample["after"]
        for values in (before, after):
            _check(_integers(values, 3) and 0 <= values[0] <= 999_999_999
                   and 0 <= values[1] <= 59 and 0 <= values[2] <= 10)
        fields = {"facet": "natural_timeout", "trigger": "timeout", "score": str(after[0]-before[0]),
                  "gauge": "applied" if after[1] == max(0, before[1]-1) else "violates_update",
                  "streak": str(after[2]), "clef": str(sample["clef"]) if sample["clef"] is not None else "unverified"}
    return ({"event": NATURAL_EVENT, "t_us": 0, "fields": fields},)


def native_natural_rows(value, generation):
    if value is None:
        return natural_rows(None)
    _check(type(value) is dict and value.keys() == {"generation", "sample"}
           and type(value["generation"]) is int and value["generation"] == generation)
    return natural_rows(value["sample"])
