#!/usr/bin/env python3
"""Generated-only check of Pulse server record-queue position brackets.

Not a game monitor or onset detector. No existing recorder, workflow, or
public ENV12 result imports this. Run --self-test for generated controls.
"""
from dataclasses import dataclass, replace
import sys


FRAME_BYTES = 4  # The acknowledged 44100 Hz stereo s16le record format.
MAX_EXTENT = 28 * 44100 * FRAME_BYTES
MAX_QUERY_NS = 30_000_000
MAX_GAP_NS = 150_000_000
MAX_BACKLOG = 44100 * FRAME_BYTES // 4
BEFORE, AFTER, OVERLAP = "BEFORE", "AFTER", "OVERLAP"


class Refused(ValueError):
    pass


@dataclass(frozen=True)
class Span:
    begin: int
    end: int


@dataclass(frozen=True)
class ActionBracket:
    lease: object
    span: Span


@dataclass(frozen=True)
class QueueReply:
    # A future producer must emit this only from a successful, explicit
    # timing request and its own callback, in the observer time namespace.
    lease: object
    sequence: int
    span: Span
    client_before: int
    read_index: int
    write_index: int


def _bytes(value):
    return type(value) is int and 0 <= value <= MAX_EXTENT and value % FRAME_BYTES == 0


def _span(value):
    return (type(value) is Span and type(value.begin) is int and type(value.end) is int
            and 0 <= value.begin < value.end <= value.begin + MAX_QUERY_NS)


def queue_sample_span(lease, replies, pcm_extent, offset):
    """Bracket when one accepted sample entered the server *record queue*.

    The request and callback surround the actual query. A result with
    write_index <= offset excludes that frame, a later one with > includes
    it. We use the outer endpoints; the actual query times are unknown.
    The caller must already bind one never-restarted zero-origin stream to
    the verified PCM prefix and reject corrupt indices/known gaps. These
    checks do not prove that every sink frame reached the record queue.
    """
    if (type(lease) is not object or type(replies) is not tuple or not 2 <= len(replies) <= 256
            or not _bytes(pcm_extent) or not _bytes(offset) or offset + FRAME_BYTES > pcm_extent):
        raise Refused("shape")
    prior = low = high = None
    for number, row in enumerate(replies, 1):
        if (type(row) is not QueueReply or row.lease is not lease
                or type(row.sequence) is not int or row.sequence != number or not _span(row.span)):
            raise Refused("query")
        if (not all(_bytes(x) for x in (row.client_before, row.read_index, row.write_index))
                or not row.client_before <= row.read_index <= row.write_index
                or row.write_index - row.client_before > MAX_BACKLOG):
            raise Refused("extent")
        if prior is not None and (not 0 <= row.span.begin - prior.span.end <= MAX_GAP_NS
                or row.client_before < prior.client_before or row.read_index < prior.read_index
                or row.write_index < prior.write_index):
            raise Refused("discontinuity")
        if row.write_index <= offset:
            low = row
        elif high is None:
            high = row
        prior = row
    if low is None or high is None or pcm_extent > prior.write_index:
        raise Refused("unbracketed")
    return Span(low.span.begin, high.span.end)


def relation(lease, sample, action):
    """Compare queue residence to an independently bracketed local action."""
    if (type(sample) is not Span or type(sample.begin) is not int or type(sample.end) is not int
            or not 0 <= sample.begin < sample.end or type(action) is not ActionBracket
            or action.lease is not lease or not _span(action.span)):
        raise Refused("action")
    if sample.end < action.span.begin:
        return BEFORE
    if action.span.end < sample.begin:
        return AFTER
    return OVERLAP


def self_test():
    ms = 1_000_000
    lease = object()

    def row(seq, begin, end, client, read, write):
        return QueueReply(lease, seq, Span(begin * ms, end * ms), client, read, write)

    rows = (row(1, 100, 106, 400, 1000, 1200),
            row(2, 130, 139, 800, 1500, 2000),
            row(3, 180, 188, 1200, 3900, 4400),
            row(4, 210, 216, 4000, 4900, 5200))
    action = ActionBracket(lease, Span(150 * ms, 154 * ms))
    # The target was enqueued before the action even though the recorder's
    # client extent was still short of it on the *next* post-action query.
    # Arrival alone would suggest the opposite ordering.
    before = queue_sample_span(lease, rows, 5200, 1600)
    if (before != Span(100 * ms, 139 * ms) or relation(lease, before, action) != BEFORE
            or not rows[2].client_before <= 1600 < rows[3].client_before):
        raise AssertionError("delayed-arrival control")
    if (relation(lease, queue_sample_span(lease, rows, 5200, 4600), action) != AFTER
            or relation(lease, queue_sample_span(lease, rows, 5200, 2400), action) != OVERLAP
            or relation(lease, before, ActionBracket(lease, Span(139 * ms, 142 * ms))) != OVERLAP):
        raise AssertionError("after/overlap control")

    try:
        relation(lease, before, replace(action, lease=object()))
    except Refused:
        pass
    else:
        raise AssertionError("foreign action admitted")

    invalid = (
        (rows, 5200, 0),  # no earlier exclusion
        (rows, 5200, 5200),  # no captured target
        (rows, 5204, 4600),  # claimed PCM past final observed write index
        (rows, 5200, 1601),  # frame alignment
        ((rows[0], rows[2], rows[3]), 5200, 1600),  # missing reply
        ((rows[0], replace(rows[1], lease=object()), *rows[2:]), 5200, 1600),
        ((rows[0], replace(rows[1], span=Span(105 * ms, 140 * ms)), *rows[2:]), 5200, 1600),
        ((rows[0], replace(rows[1], read_index=400), *rows[2:]), 5200, 1600),
        ((rows[0], replace(rows[1], write_index=100_000), *rows[2:]), 5200, 1600),
        ((*rows[:3], replace(rows[3], span=Span(400 * ms, 401 * ms))), 5200, 1600),
    )
    for samples, size, offset in invalid:
        try:
            queue_sample_span(lease, samples, size, offset)
        except Refused:
            continue
        raise AssertionError("invalid queue evidence admitted")
    print("SYNTHETIC_SERVER_RECORD_QUEUE_BRACKET=PASS RUNTIME_AUDIO_CLOCK=UNMAPPED")


if __name__ == "__main__":
    if sys.argv[1:] != ["--self-test"]:
        raise SystemExit(2)
    self_test()
