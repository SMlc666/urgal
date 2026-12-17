"""Generated Wine 9 stage receipt; WGL entry is not X11 exchange or completion."""
from dataclasses import dataclass
import re

from wine_present_trace import (
    FRAME_DURATION, GDI_COPY, GL_GDI_ENTRY, GL_PRESENT_DC, HEADER, PRESENT, WGL_DC,
)

_QUEUE = re.compile(PRESENT.pattern.replace(rb"swap_interval [0-9]{1,3}", rb"swap_interval ([0-9]{1,3})"))


@dataclass(frozen=True)
class Event:
    pid: int
    tid: int
    kind: str
    token: int = 0
    interval: int = -1


def _number(raw):
    return 0 if raw in (b"(null)", b"(nil)") else int(raw,16)


def event(row):
    header = HEADER.fullmatch(row)
    if header is None:
        return None
    _, _, process, level, channel, function, body = header.groups()
    pid,tid = int(process,16), int(row.split(b":",3)[2],16)
    if not pid or not tid:
        return None
    if level == b"trace" and channel == b"d3d":
        if function == b"wined3d_swapchain_present" and (found := _QUEUE.fullmatch(body)):
            identity = _number(body.split(b",",1)[0].split()[1])
            return Event(pid,tid,"queue",identity,int(found[1]))
        if function == b"swapchain_gl_present":
            if context := GL_PRESENT_DC.fullmatch(body):
                return Event(pid,tid,"gl_context",int(context[1],16))
            if body == b"SwapBuffers called, Starting new frame":
                return Event(pid,tid,"gl_tail")
        if function == b"swapchain_blit_gdi" and GL_GDI_ENTRY.fullmatch(body):
            return Event(pid,tid,"fallback")
        if function == b"swapchain_gdi_frontbuffer_updated" and GDI_COPY.fullmatch(body):
            return Event(pid,tid,"copy")
    if (level,channel,function,body) == (
            b"warn",b"d3d",b"swapchain_gl_present",b"Invalid context, skipping present."):
        return Event(pid,tid,"invalid_context")
    if (level,channel,function) == (b"trace",b"wgl",b"glxdrv_wglSwapBuffers") and (found := WGL_DC.fullmatch(body)):
        return Event(pid,tid,"wgl_entry",int(found[1],16))
    if (level,channel,function) == (b"trace",b"frametime",b"wined3d_cs_exec_present") and FRAME_DURATION.fullmatch(body):
        return Event(pid,tid,"worker_return")
    return None


def _worker(segment):
    # One worker, one occurrence of each recognized marker, one branch.
    # A later matching marker does not repair an earlier ambiguous sequence.
    kinds = [item.kind for item in segment]
    if len(set(item.tid for item in segment)) > 1 or len(kinds) != len(set(kinds)):
        return None
    worker_return = bool(kinds and kinds[-1] == "worker_return")
    if worker_return:
        kinds = kinds[:-1]
    tail = bool(kinds and kinds[-1] == "gl_tail")
    if tail:
        kinds = kinds[:-1]
    if kinds == ["gl_context","wgl_entry"]:
        if not segment[0].token or segment[0].token != segment[1].token:
            return None
        backend = "matching_wgl_entry"
    elif kinds == ["gl_context","fallback"]:
        if not segment[0].token:
            return None
        backend = "gl_gdi_fallback_entry"
    elif kinds == ["gl_context"] and segment[0].token and not tail and not worker_return:
        backend = "gl_context_only"
    elif kinds == ["copy"] and not tail:
        backend = "gdi_copy_entry"
    elif kinds == ["invalid_context"] and not tail:
        backend = "invalid_context"
    elif not kinds and not tail:
        backend = "backend_unobserved"
    else:
        return None
    return backend, worker_return, tail


def stage4(events, pid, *, positive):
    """Record only allowlisted labels; caller proves owned XID and prior phases."""
    own = [e for e in events if e.pid == pid]
    if not positive:
        return "no_positive_queue" if not any(e.kind == "queue" for e in own) else "not_joined"
    queues = [i for i,e in enumerate(own) if e.kind == "queue"]
    if len(queues) != 3 or queues[0] != 0:
        return "not_joined"
    queue_rows = [own[i] for i in queues]
    if (len({e.tid for e in queue_rows}) != 1 or len({e.token for e in queue_rows}) != 1
            or not all(e.interval == 1 and e.token for e in queue_rows)):
        return "not_joined"
    prior_segments = [own[a+1:b] for a,b in zip(queues, queues[1:])]
    earlier = [_worker(segment) for segment in prior_segments]
    # Earlier successful X11 frames are necessary but not enough: without
    # a recorded backend boundary at each earlier queue, refuse to assign
    # a delayed/unrelated worker marker to phase 4.
    observable = {"matching_wgl_entry", "gl_gdi_fallback_entry", "gdi_copy_entry"}
    if any(item is None or item[0] not in observable for item in earlier):
        return "not_joined"
    # The first Wine frametime marker can legitimately be absent. Its GL
    # path still needs the post-swap/fallback tail. Phase 2 must have a
    # returned worker before phase 4, not only an entry or an X11 color.
    if (earlier[0][0] != "gdi_copy_entry" and not earlier[0][2]) or not earlier[1][1]:
        return "not_joined"
    final_segment = own[queues[-1]+1:]
    if len({e.tid for part in prior_segments + [final_segment] for e in part}) > 1:
        return "not_joined"
    outcome = _worker(final_segment)
    if outcome is None:
        return "not_joined"
    backend, returned, tail = outcome
    return f"queued:backend={backend}:worker_return={'yes' if returned else 'unobserved'}:gl_tail={'yes' if tail else 'unobserved'}"


def self_test(require):
    from dataclasses import replace

    def row(tid, level, args):
        return f"1.000:00ab:{tid:04x}:{level}:{args}\n".encode().rstrip(b"\n")

    queue = event(row(10,"trace","d3d:wined3d_swapchain_present swapchain 00010000, "
                                    "src_rect (null), dst_rect (null), dst_window_override 0, swap_interval 1, flags 0."))
    gl = event(row(11,"trace","d3d:swapchain_gl_present Presenting DC 00010012."))
    wgl = event(row(11,"trace","wgl:glxdrv_wglSwapBuffers (00010012)"))
    tail = event(row(11,"trace","d3d:swapchain_gl_present SwapBuffers called, Starting new frame"))
    returned = event(row(11,"trace","frametime:wined3d_cs_exec_present Frame duration 12 μs."))
    fallback = event(row(11,"trace","d3d:swapchain_blit_gdi swapchain 1, context 2, src_rect (null), dst_rect (null)."))
    invalid = event(row(11,"warn","d3d:swapchain_gl_present Invalid context, skipping present."))
    require(all((queue,gl,wgl,tail,returned,fallback,invalid)),"execution_exact_grammar")
    first = [queue,gl,wgl,tail]
    prior = first + [queue,gl,wgl,tail,returned]
    expected = "queued:backend=matching_wgl_entry:worker_return=yes:gl_tail=yes"
    require(stage4(prior+[queue,gl,wgl,tail,returned],171,positive=True)==expected,"execution_wgl_entry")
    require(stage4(prior+[queue,gl,wgl],171,positive=True)==
            "queued:backend=matching_wgl_entry:worker_return=unobserved:gl_tail=unobserved","exchange_not_proven")
    require("backend=gl_gdi_fallback_entry" in stage4(prior+[queue,gl,fallback,tail,returned],171,positive=True),
            "shared_tail_not_wgl")
    require("backend=invalid_context" in stage4(prior+[queue,invalid,returned],171,positive=True),
            "invalid_context_worker_can_return")
    require("backend=backend_unobserved" in stage4(prior+[queue,returned],171,positive=True),"return_not_draw")
    require("worker_return=unobserved" in stage4(prior+[queue],171,positive=True),"queue_not_worker")
    wrong = (
        prior+[queue,gl,replace(wgl,token=wgl.token+1),tail,returned],
        prior+[queue,gl,replace(wgl,tid=wgl.tid+1),tail,returned],
        first+[queue,gl,wgl,tail,queue,gl,wgl,tail,returned],  # no phase-2 worker returned
        prior+[replace(queue,token=2),gl,wgl,tail,returned],
        prior+[replace(queue,interval=0),gl,wgl,tail,returned],
        prior+[queue,gl,wgl,wgl,tail,returned],
        prior+[queue,gl,tail,returned],  # shared tail alone is not a driver branch
        prior+[queue,gl,replace(wgl,pid=180),tail,returned],
        prior+[queue,gl,wgl,tail,returned,queue],
    )
    require(all(stage4(case,171,positive=True)=="not_joined" for case in wrong),"execution_strict_negative")
    require(stage4([],171,positive=False)=="no_positive_queue","nosync_has_no_positive_queue")
