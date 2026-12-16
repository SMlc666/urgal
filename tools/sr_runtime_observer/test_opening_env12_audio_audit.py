"""Generated PCM/lease evidence only; never starts Pulse, a game, or a recorder."""
import array
import os
from dataclasses import replace
import sys
import unittest
from unittest.mock import Mock, patch

from hosted_title_mix import Refused
from opening_escape_stable import Interval, NS_MS
import opening_env12_audio_audit as audio
from test_opening_a01_env12 import Model

GAIN = (("front-left",65536),("front-right",65536))


def span(ms):
    return Interval(ms*NS_MS,(ms+2)*NS_MS)


def frames(ms):
    return int(ms*audio.RATE/1000)*audio.STEREO_FRAME


def tone(n):
    data=array.array("h", (1000 if (i//2)%100<50 else -1000 for i in range(n//2)))
    if sys.byteorder != "little":
        data.byteswap()
    return data.tobytes()


def arms():
    evidence={}
    family=object()
    for idx,key in enumerate(audio.ARMS):
        model=Model()
        model.now=1050*NS_MS
        lease=audio.Lease(model.scope,(400,501+idx),(5,6),(1,101,GAIN),(2,305,GAIN))
        proof=(audio.IdleHold(model.scope,span(1150),span(7600)) if key=="idle" else model.run())
        profile=audio.Profile(family,"original",0,0,0,0 if key == "muted" else 100,(0,0))
        polls=tuple(audio.Poll(span(ms),lease,frames(ms)) for ms in range(100,7501,200))
        extent=polls[-1].extent
        content=bytes(extent) if key != "enabled" else bytes(frames(1800))+tone(extent-frames(1800))
        evidence[key]=audio.Arm(profile,proof,polls,content,0)
    return evidence


class Env12AudioAudit(unittest.TestCase):
    def test_separately_owned_action_idle_and_front_muted_can_bound_association_only(self):
        rows=arms()
        out=audio.controlled_association(rows)
        self.assertEqual(out,{"status":"OBSERVED","stage":"ACTION_ASSOCIATED_MONITOR_SIGNAL","clock":"UNMAPPED"})
        own=rows["enabled"]
        rows["enabled"]=replace(own,pcm=bytes(len(own.pcm)))
        self.assertEqual(audio.controlled_association(rows),
                         {"status":"OBSERVED","stage":"OWNED_MONITOR_NEAR_QUIET","clock":"UNMAPPED"})

    def test_late_missing_wrong_or_changed_transport_gets_no_silence_credit(self):
        for kind,stage in (("late","env_audio_late_admission"),("producer","env_audio_producer_missing"),
                           ("recorder","env_audio_recorder_missing"),("owner","env_audio_scope"),
                           ("switch","env_audio_transport_changed"),("producer-swap","env_audio_transport_changed"),
                           ("poll-gap","env_audio_poll_unverified"),
                           ("drop","monitor_bad_drop"),("hole","monitor_hole"),
                           ("tail","env_audio_tail_uncovered"),("lead","env_audio_lead_uncovered")):
            with self.subTest(kind=kind):
                rows=arms()
                enabled=rows["enabled"]
                polls=enabled.polls
                if kind=="late":
                    enabled=replace(enabled,polls=polls[6:])
                elif kind in ("producer","recorder","owner"):
                    key="scope" if kind=="owner" else kind
                    value=object() if kind=="owner" else None
                    lease=replace(polls[0].lease,**{key:value})
                    enabled=replace(enabled,polls=tuple(replace(p,lease=lease) for p in polls))
                elif kind in ("switch","producer-swap"):
                    key,value=("socket",(400,999)) if kind=="switch" else ("producer",(1,999,GAIN))
                    changed=replace(polls[-1].lease,**{key:value})
                    enabled=replace(enabled,polls=(*polls[:-1],replace(polls[-1],lease=changed)))
                elif kind=="poll-gap":
                    enabled=replace(enabled,polls=(*polls[:8],*polls[12:]))
                elif kind in ("drop","hole"):
                    enabled=replace(enabled,exit_code=12 if kind=="drop" else 9)
                elif kind=="tail":
                    enabled=replace(enabled,polls=polls[:10],pcm=enabled.pcm[:polls[9].extent])
                else:
                    enabled=replace(enabled,polls=polls[3:])
                rows["enabled"]=enabled
                self.assertEqual(audio.controlled_association(rows),{"status":"NOT_RUN","stage":stage})

    def test_concurrent_bgm_or_rain_is_not_a_valid_control_or_quiet_lead(self):
        rows=arms()
        e=rows["enabled"]
        rows["enabled"]=replace(e,pcm=tone(frames(500))+e.pcm[frames(500):])
        self.assertEqual(audio.controlled_association(rows),{"status":"NOT_RUN","stage":"env_audio_background_lead"})
        for kind in ("idle","muted"):
            with self.subTest(kind=kind):
                rows=arms()
                e=rows[kind]
                rows[kind]=replace(e,pcm=bytes(frames(2000))+tone(len(e.pcm)-frames(2000)))
                self.assertEqual(audio.controlled_association(rows),{"status":"NOT_RUN","stage":"env_audio_control_signal"})
        # Even a late quiet interval doesn't conceal earlier mixed sound in an idle arm.
        rows=arms()
        e=rows["idle"]
        rows["idle"]=replace(e,pcm=bytes(frames(2000))+tone(frames(500))+bytes(len(e.pcm)-frames(2500)))
        self.assertEqual(audio.controlled_association(rows),{"status":"NOT_RUN","stage":"env_audio_signal_ambiguous"})

    def test_no_click_and_exact_front_mute_controls_cannot_be_substituted(self):
        for mutate,stage in (
            (lambda r: r.update(idle=replace(r["idle"],proof=r["enabled"].proof)),"env_audio_idle_unverified"),
            (lambda r: r.update(muted=replace(r["muted"],profile=replace(r["muted"].profile,se=100))),"env_audio_profile_unverified"),
            (lambda r: r.update(muted=replace(r["muted"],profile=replace(r["muted"].profile,placement=(0,1)))),"env_audio_profile_unverified"),
            (lambda r: r.update(enabled=replace(r["enabled"],profile=replace(r["enabled"].profile,rear=90))),"env_audio_profile_unverified"),
            (lambda r: r.update(idle=replace(r["idle"],proof=replace(r["idle"].proof,last_wait=span(3100)))),"env_audio_idle_unverified"),
            (lambda r: r.update(muted=replace(r["muted"],profile=replace(r["muted"].profile,family=object()))),"env_audio_controls_unmatched"),
        ):
            rows=arms()
            mutate(rows)
            self.assertEqual(audio.controlled_association(rows),{"status":"NOT_RUN","stage":stage})

    def test_string_tokens_cannot_replay_transport_or_profile_admission(self):
        rows=arms()
        e=rows["enabled"]
        rows["enabled"]=replace(e,profile=replace(e.profile,family="same"))
        self.assertEqual(audio.controlled_association(rows),{"status":"NOT_RUN","stage":"env_audio_profile_unverified"})
        rows=arms()
        e=rows["enabled"]
        scope="same"
        rows["enabled"]=replace(e,proof=replace(e.proof,scope=scope),
            polls=tuple(replace(p,lease=replace(p.lease,scope=scope)) for p in e.polls))
        self.assertEqual(audio.controlled_association(rows),{"status":"NOT_RUN","stage":"env_audio_action_unverified"})

    def test_pcm_truncation_and_extent_stall_are_not_near_quiet(self):
        rows=arms()
        e=rows["enabled"]
        rows["enabled"]=replace(e,pcm=e.pcm[:-4])
        self.assertEqual(audio.controlled_association(rows),{"status":"NOT_RUN","stage":"env_audio_extent_unverified"})
        rows=arms()
        e=rows["enabled"]
        rows["enabled"]=replace(e,polls=(*e.polls[:1], *(replace(p,extent=e.polls[0].extent) for p in e.polls[1:])))
        self.assertEqual(audio.controlled_association(rows),{"status":"NOT_RUN","stage":"env_audio_capture_stalled"})

    def test_already_running_pulse_adapter_reuses_graph_and_both_owned_stream_tokens(self):
        obs,fixture,receiver,recorder,scope=object(),Mock(),object(),object(),object()
        fixture.pactl.side_effect=lambda key: [{"field":key}]
        with patch.dict(os.environ,{"PULSE_SERVER":"unix:/private/pulse"}), \
             patch.object(audio,"_socket",return_value=(7,8)),patch.object(audio,"graph",return_value=(5,6)) as graph, \
             patch.object(audio,"stream_token",side_effect=((1,101,GAIN),(2,202,GAIN))) as streams:
            row=audio.owned_poll(obs,fixture,scope,receiver,recorder,lambda:0,
                                 clock=iter((NS_MS,2*NS_MS)).__next__,server="unix:/private/pulse")
        self.assertIs(row.lease.scope,scope)
        graph.assert_called_once_with(fixture)
        self.assertEqual([c.args for c in streams.call_args_list],[
            (obs,fixture,[{"field":"sink-inputs"}],"sink",5,receiver),
            (obs,fixture,[{"field":"source-outputs"}],"source",6,recorder),
        ])
        with patch.dict(os.environ,{"PULSE_SERVER":"unix:/private/pulse"}), \
             patch.object(audio,"_socket",return_value=(7,8)),patch.object(audio,"graph",return_value=(5,6)), \
             patch.object(audio,"stream_token",side_effect=Refused("stream")):
            with self.assertRaisesRegex(Refused,"env_audio_producer_unowned"):
                audio.owned_poll(obs,fixture,scope,receiver,recorder,lambda:0,
                                 clock=lambda:NS_MS,server="unix:/private/pulse")

        with patch.dict(os.environ,{"PULSE_SERVER":"unix:/another/daemon"}),patch.object(audio,"graph") as graph:
            with self.assertRaisesRegex(Refused,"env_audio_socket_unverified"):
                audio.owned_poll(obs,fixture,scope,receiver,recorder,lambda:0,
                                 clock=lambda:NS_MS,server="unix:/private/pulse")
            graph.assert_not_called()


    def test_real_stream_token_rejects_pid_from_another_session(self):
        obs,fixture,receiver=Mock(),Mock(),Mock(pid=101)
        row={"properties":{"application.process.id":"203"},"corked":False,
             "volume":{"front-left":{"value":65536},"front-right":{"value":65536}}}
        fixture.pactl.return_value=[row]
        fixture.one.return_value=row
        fixture.stream_on.return_value=17
        obs.owned_anchor.return_value=True
        with patch.dict(os.environ,{"PULSE_SERVER":"unix:/private/pulse"}), \
             patch.object(audio,"_socket",return_value=(7,8)),patch.object(audio,"graph",return_value=(5,6)), \
             patch("hosted_title_mix.os.getsid",return_value=404):
            with self.assertRaisesRegex(Refused,"env_audio_producer_unowned"):
                audio.owned_poll(obs,fixture,object(),receiver,object(),lambda:0,
                                 clock=lambda:NS_MS,server="unix:/private/pulse")
        fixture.pactl.assert_called_once_with("sink-inputs")
