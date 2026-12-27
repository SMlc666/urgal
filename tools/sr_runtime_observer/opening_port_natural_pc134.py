"""Passive PC134 qualification for the retained natural port Start receiver."""
from dataclasses import dataclass
import os
from pathlib import Path
import re
import stat
import time

from PIL import Image

from hosted_port_room_route import RoomProjection, _owner_scope
from opening_a01_actor_tail_bridge import _app_image, _same_window
from opening_escape_stable import Acquired, Interval, NS_MS, Unobserved, valid
from opening_escape_x11 import record_scope
from opening_first_route import opening_refs
from opening_letter_route import Bracket, FRAME_MS, GAP_MS, State, wait_state
from opening_port_natural_start import PortNaturalStart

MARKER = State(134,"wait",(520,240))
STABLE_MS = 80
LIMIT_MS = 600
POLL_MS = 25
MAX_COUNT = 24


def need(ok,reason):
    if not ok:
        raise Unobserved(reason)


def directory(path):
    try:
        node=path.lstat()
        need(path.is_absolute() and path.resolve(strict=True)==path and stat.S_ISDIR(node.st_mode)
             and stat.S_IMODE(node.st_mode)==0o700 and node.st_uid==os.getuid(),
             "natural_pc134_directory")
    except (OSError,RuntimeError) as exc:
        raise Unobserved("natural_pc134_directory") from exc
    return node.st_dev,node.st_ino


def packet_stamp(path):
    try:
        node=path.lstat()
        need(stat.S_ISREG(node.st_mode) and node.st_uid==os.getuid() and node.st_nlink==1
             and stat.S_IMODE(node.st_mode)==0o600 and 1<=node.st_size<=80,
             "natural_pc134_projection")
    except OSError as exc:
        raise Unobserved("natural_pc134_projection") from exc
    return node.st_dev,node.st_ino,node.st_size,node.st_mtime_ns,node.st_ctime_ns


@dataclass(frozen=True,eq=False)
class _FirstPause:
    # In-process receipt only. Never reports a frame, a clock or next input
    # permission, and does not establish every unsampled interval.
    window: object
    scope: object


class PortNaturalFirstPause:
    """Bind before Start, consume once after the existing qualified opening.

    Run/nonce must be the already authorized app producer's private route.
    This helper cannot launch, write, repair, refocus, or dispatch input.
    """
    def __init__(self,start,run,nonce,*,retain_room=False,natural_actor=False):
        need(type(start) is PortNaturalStart and isinstance(run,Path)
             and type(nonce) is str and re.fullmatch("[a-f0-9]{32}",nonce)
             and type(retain_room) is bool and type(natural_actor) is bool
             and (not natural_actor or retain_room),
             "natural_pc134_scope")
        self._start,self._run,self._nonce=start,run,nonce
        self._port=run/"port"
        self._path=self._port/"letter-state"
        self._root_id,self._port_id=directory(run),directory(self._port)
        self._key=object()
        self._used=False
        self._retain_room=retain_room
        self._natural_actor=natural_actor
        self._room_ready=None
        start._bind_prefix(self._key,run/"pair")

    def _directory(self):
        need(directory(self._run)==self._root_id and directory(self._port)==self._port_id,
             "natural_pc134_directory")

    def _wait(self,projection):
        successor=None
        for attempt in range(2):
            self._directory()
            before=packet_stamp(self._path)
            need(successor is None or before==successor,"natural_pc134_projection")
            rejected=[]
            result=projection.read("prefix",_audit=rejected.append,_distinguish_unlinked=True)
            after=packet_stamp(self._path)
            self._directory()
            if not rejected and before==after and projection.previous_mtime==before[3]:
                need(type(result) is State and result==MARKER,"natural_pc134_wait")
                return result,projection.previous
            # The producer atomically publishes a new generation. Discard a
            # raced read (including an opened but never read, unlinked fd),
            # not a malformed, stale, or in-place modified packet. Require one
            # independently valid and stable read of that exact successor.
            need(attempt==0 and before[0]==after[0] and before[1]!=after[1]
                 and before[3]<after[3] and (
                     rejected==["unlinked_inode"] and result is None
                     or not rejected and type(result) is State and result==MARKER
                     and projection.previous_mtime in (before[3],after[3])),
                 "natural_pc134_projection")
            successor=after
        raise Unobserved("natural_pc134_projection")

    def _observe(self,proof,checkpoint,*,clock,sleep,wall):
        need(not self._used,"natural_pc134_consumed")
        self._used=True
        need(callable(checkpoint),"natural_pc134_scope")
        window,binding=self._start._claim_prefix(self._key,proof)
        self._directory()
        refs=opening_refs(self._run/"pair")
        projection=RoomProjection(self._path,self._nonce,wall=wall,
                                  **({"natural_actor":True,"actor_motion":True,"env12_enabled":True}
                                     if self._natural_actor else {}))
        scope=object()

        def verify(owner):
            self._start._verify_prefix_receiver(window,binding)
            self._directory()
            owner.check()
            _same_window(owner.view,owner.root,None,window)

        with _owner_scope(window) as owner:
            since=clock()
            deadline=since+LIMIT_MS*NS_MS
            first=None
            prior=None
            for _ in range(MAX_COUNT):
                checkpoint()
                lo=clock()
                need(since<=lo<deadline,"natural_pc134_clock")
                verify(owner)
                before,first_seq=self._wait(projection)
                # RGB bytes on their own are not viewport evidence. Same
                # owner, root/position/stack and typed source bracket the shot.
                rgb=_app_image(owner.view,window)
                after,last_seq=self._wait(projection)
                verify(owner)
                hi=clock()
                interval=Interval(lo,hi)
                need(hi<=deadline and valid(interval,FRAME_MS),"natural_pc134_clock")
                if prior is not None:
                    need(0<=lo-prior.end<=GAP_MS*NS_MS,"natural_pc134_clock")
                need(isinstance(rgb,Image.Image) and rgb.mode=="RGB" and rgb.size==(640,480),
                     "natural_pc134_drawable")
                frame=Bracket(Acquired(interval,rgb.convert("L")),before,after)
                need(wait_state(frame,134),"natural_pc134_book")
                try:
                    visible=refs.observe(rgb)[0]=="pause"
                except ValueError:
                    visible=False
                need(visible,"natural_pc134_visual")
                if first is None:
                    first=interval,first_seq
                elif lo-first[0].end>=STABLE_MS*NS_MS and first_seq>first[1] and last_seq>=first_seq:
                    checkpoint()
                    record_scope(window)
                    verify(owner)
                    self._wait(projection)
                    verify(owner)
                    done=clock()
                    need(hi<=done<=deadline and done-hi<=FRAME_MS*NS_MS,"natural_pc134_clock")
                    pause=_FirstPause(window,scope)
                    if self._retain_room:
                        self._room_ready=(pause,window,binding,projection)
                    return pause
                prior=interval
                sleep(POLL_MS/1000)
        raise Unobserved("natural_pc134_cohort")

    def observe(self,proof,checkpoint):
        return self._observe(proof,checkpoint,clock=time.monotonic_ns,sleep=time.sleep,wall=time.time_ns)


    def continue_to_room(self,pause,checkpoint,*,phase_changed=None):
        """One shot inside the same worker, after the Start recorder closed.

        A fresh exact PC134 read still gates route entry, but no prior optical
        frame is replayed and no image/summary is allowed to grant a click.
        """
        return self._continue_to_room(pause,checkpoint,clock=time.monotonic_ns,sleep=time.sleep,
                                      phase_changed=phase_changed)

    def continue_to_actor(self,pause,checkpoint,*,phase_changed=None,landmark=None):
        """Actor-only entry on an explicitly actor-capable natural role."""
        need(self._natural_actor and (landmark is None or callable(landmark)),"natural_actor_scope")
        return self._continue_to_room(pause,checkpoint,clock=time.monotonic_ns,sleep=time.sleep,
                                      phase_changed=phase_changed,to_actor=True,landmark=landmark)

    def _continue_to_room(self,pause,checkpoint,*,clock,sleep,phase_changed=None,to_actor=False,landmark=None):
        import hosted_port_room_route as room_route

        ready=self._room_ready
        self._room_ready=None # No retry, even for a refused claim or transient.
        need(self._retain_room and to_actor is self._natural_actor and callable(checkpoint) and ready is not None
             and type(pause) is _FirstPause and pause is ready[0],
             "natural_room_pause")
        _,window,binding,projection=ready
        need(pause.window is window,"natural_room_pause")

        def retained():
            checkpoint()
            self._directory()
            self._start._verify_prefix_receiver(window,binding)

        retained()
        with _owner_scope(window) as owner:
            class ExactOwner:
                def check(self):
                    retained()
                    owner.check()
                    _same_window(owner.view,owner.root,None,window)

            bound=ExactOwner()
            bound.check()
            self._wait(projection) # Same monotonic generation history as the observed pause.
            bound.check()
            if to_actor and landmark is not None:
                landmark("pc134")
            row=room_route._run(window,projection,retained,through_956=False,
                                clock=clock,sleep=sleep,owner=bound,
                                grab=lambda: _app_image(owner.view,window),
                                **({"phase_changed":phase_changed} if phase_changed is not None else {}))
            bound.check()
            if type(row) is not dict or row != {"status":"OBSERVED","stage":room_route.room.SUCCESS}:
                return False
            if not to_actor:
                return True
            # Same projection object and display connection: no reread or reset
            # of the nonce timeline, and no public PC790 row can invoke this.
            from opening_port_natural_actor import observe_after_room
            return observe_after_room(
                window,projection,bound,retained,clock=clock,sleep=sleep,
                grab=lambda: _app_image(owner.view,window),phase_changed=phase_changed,landmark=landmark)
