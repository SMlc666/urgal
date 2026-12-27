"""Generated startup-only movie input proof; no original file or program."""
from contextlib import contextmanager
import json
from pathlib import Path
import shutil
import struct
import subprocess
from threading import Event
from queue import Queue
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch, call

import hy_title_explore as adapter
from compare import Refused

NATIVE=Path(__file__).parent / "native"
NODE=r"""
const vm=require('vm'),fs=require('fs');
const input=JSON.parse(fs.readFileSync(0,'utf8')),mem=new Map(),hooks=new Map();
function load(rows){for(const [p,b] of rows)b.forEach((v,i)=>mem.set(p+i,v));}
function ptr(p){
  function read(n){const b=Array.from({length:n},(_,i)=>mem.get(p+i));if(b.some(x=>x===undefined))throw Error('unreadable');return Buffer.from(b);}
  return {toUInt32:()=>p,readU8:()=>read(1)[0],readU32:()=>read(4).readUInt32LE(),readByteArray:read};
}
let time=1000,id=0;const timers=new Map();
const scope={ptr,Date:{now:()=>time},rpc:{},
  setTimeout(fn){timers.set(++id,fn);return id;},clearTimeout(i){timers.delete(i);},Interceptor:{attach(p,h){hooks.set(p.toUInt32(),h);return {};}},send:()=>{throw Error('unexpected send');}};
load(input.rows);
vm.runInNewContext(fs.readFileSync(process.argv[1],'utf8')+'\n'+fs.readFileSync(process.argv[2],'utf8')
 + '\nconst opening=hySrOpeningSkip();rpc.exports.generated=opening;',scope);
const a=scope.rpc.exports.generated;
(async()=>{
const out={installed:a.install()};
if(!out.installed){console.log(JSON.stringify(out));return;}
const hook=hooks.get(0x416b80),callback=hooks.get(0x442b28);
function queue(){return {threadId:17,context:{eax:ptr(0x710000),ebp:ptr(0x750000)},returnAddress:ptr(0x41b619)};}
function closed(){const q=queue();hook.onEnter.call(q);hook.onLeave.call(q);}
closed();out.offer=a.offer();
if(!out.offer){console.log(JSON.stringify(out));return;}
load(input.afterOffer||[]);
const hoverQueue=queue();hook.onEnter.call(hoverQueue);
let waiting;
if(input.wait) {
    waiting=a.hit(1,1000).then(v=>out.waited=v);
    out.beforeMoveClose=a.hit(1);
}
if (!input.noMove) {
    load(input.moveBefore||[]);
    const move=a.moveEnter({root:input.moveRoot||0x730000,thread:17,point:input.movePoint||[320,240]});
    load(input.moveBetween||[]);
    if(!input.unclosedMove)a.moveLeave(move,17,!input.unconsumedMove);
}
if(input.expired)time+=1001;
hook.onLeave.call(hoverQueue);out.hit=a.hit(1);
if(input.wait) {
    for(const timer of [...timers.values()])timer();
    await waiting;
    out.pending=timers.size;
}
if(!out.hit){console.log(JSON.stringify(out));return;}
const q=queue();hook.onEnter.call(q);
load(input.held);
const h={threadId:17,context:{eax:ptr(0x720000),edx:ptr(input.sender||0x740000),ecx:ptr(input.button||0),esp:ptr(0x760000)},returnAddress:ptr(0x4d4c1f)};
callback.onEnter.call(h);
if(!input.keepPlaying)load([[0x72008c,[0]]]);
if(!input.unclosed)callback.onLeave.call(h);
out.beforeClose=a.result(1);
load(input.beforeClose||[]);
hook.onLeave.call(q);
out.result=a.result(1);out.stale=a.result(2);out.repeat=a.offer();
console.log(JSON.stringify(out));
})().catch(err=>{console.error(err);process.exitCode=1;});
"""


def u32(n):
    return list(struct.pack("<I",n))


def fixture():
    owner,hyp,movie,root,panel,frame,parent,stack=range(0x700000,0x780000,0x10000)
    # Keep frame addresses nested within one stack page.
    frame,parent,stack=0x750000,0x750100,0x760000
    vec=0x770000
    rows=[(owner,[0]*0x3c),(hyp,[0]*0x508),(movie,[0]*0x90),(root,[0]*0x148),(panel,[0]*0x148)]
    def word(at,v):rows.append((at,u32(v)))
    def byte(at,v):rows.append((at,[v]))
    for p,g,obj in ((0x5dc740,0x58155c,hyp),(0x5dc744,0x583954,owner),(0x5dc758,0x589ea4,movie)):
        word(p,g);word(g,obj)
    word(owner,0x584824);word(owner+8,17)
    word(hyp,0x58369c);word(hyp+0x4d8,root);word(hyp+0x14c,444)
    byte(hyp+0x2d8,2);word(hyp+0x328,0xffffffff);word(hyp+0x32c,24);word(hyp+0x330,30)
    word(movie,0x589fd8);word(movie+0x50,panel);byte(movie+0x60,1);byte(movie+0x8c,1)
    for p in (root,panel):
        word(p,0x5c9d20);byte(p+0x24,1);byte(p+0x25,1);byte(p+0x27,1)
        word(p+0x70,640);word(p+0x74,480)
    word(root+0x34,vec);word(root+0x38,vec+4);word(vec,panel);word(root+0x58,panel)
    word(panel+0x2c,root);word(panel+0xe0,0x442b28);word(panel+0xe4,movie)
    word(frame,parent);word(frame+4,0x421595);word(parent+4,0x41fbe5)
    word(stack+4,240);word(stack+8,320)
    rows += [(0x416b80,[0x55,0x8b,0xec,0x81,0xc4,0x50,0xff,0xff,0xff,0x53,0x56,0x57]),
             (0x41b614,[0xe8,0x67,0xb5,0xff,0xff]),
             (0x421590,[0xe8,0x63,0xa0,0xff,0xff]),
             (0x41fbe0,[0xe8,0x3f,0x18,0,0]),
             (0x442b28,[0x55,0x8b,0xec,0x8a,0x90,0x8c,0,0,0,0x84,0xd2,0x74,5,0xe8]),
             (0x4d4c19,[0xff,0x93,0xe0,0,0,0]),(0x5c9d20+0x48,u32(0x4d4bf0))]
    return {"rows":rows,"held":[(root+0x54,u32(panel)),(panel+0x54,u32(panel)),(panel+0x51,[1])]}


@unittest.skipUnless(shutil.which("node"),"Node native hook fixture")
class HyStartupDismissNativeTests(unittest.TestCase):
    def run_case(self, **kwargs):
        inputs=fixture()
        inputs["rows"] += kwargs.pop("rows",[])
        inputs.update(kwargs)
        result=subprocess.run(["node","-e",NODE,str(NATIVE/"hy_sr_ui_pump.js"),str(NATIVE/"hy_sr_opening_skip.js")],
                              input=json.dumps(inputs),text=True,capture_output=True,timeout=5,check=True)
        return json.loads(result.stdout)

    def test_ordinary_startup_owner_down_returns_only_after_closed_queue(self):
        r=self.run_case()
        self.assertTrue(r["installed"])
        self.assertEqual(r["offer"],{"generation":1,"point":[320,240],"window":444})
        self.assertTrue(r["hit"])
        self.assertIsNone(r["beforeClose"])
        self.assertEqual(r["result"],{"generation":1,"status":"dismissed"})
        self.assertIsNone(r["stale"])
        self.assertIsNone(r["repeat"])

    def test_no_offer_foreign_mode_binding_and_startup_frames(self):
        for bad in ([(0x750104,u32(0x41fbe6))],[(0x750004,u32(0x421596))],
                    [(0x72005c,u32(1))],[(0x72008c,[0])],[(0x7400e0,u32(0x442b29))],
                    [(0x7400e4,u32(0x710000))],[(0x700008,u32(18))],[(0x740027,[0])]):
            with self.subTest(bad=bad):
                self.assertIsNone(self.run_case(rows=bad)["offer"])
        self.assertFalse(self.run_case(rows=[(0x41fbe0,[0])])["installed"])

    def test_hidden_render_cursor_and_prior_route_do_not_supply_fresh_move(self):
        self.assertTrue(self.run_case()["hit"])
        for defect in ({"noMove":True},{"unclosedMove":True},{"unconsumedMove":True},
                       {"moveRoot":0x740000},{"movePoint":[319,240]},
                       {"moveBefore":[(0x7400e4,u32(0x710000))],"moveBetween":[(0x7400e4,u32(0x720000))]}):
            with self.subTest(defect=defect):
                self.assertFalse(self.run_case(**defect)["hit"])

    def test_opening_hover_waits_for_the_actual_queue_close(self):
        r=self.run_case(wait=True)
        self.assertFalse(r['beforeMoveClose'])
        self.assertTrue(r['waited'])
        self.assertEqual(r['pending'],0)
        for defect in ({'noMove':True}, {'unclosedMove':True}, {'expired':True}):
            with self.subTest(defect=defect):
                got=self.run_case(wait=True,**defect)
                self.assertFalse(got['waited'])
                self.assertEqual(got['pending'],0)

    def test_stale_geometry_or_unclosed_or_wrong_down_never_dismisses(self):
        self.assertFalse(self.run_case(afterOffer=[(0x740068,u32(1))])["hit"])
        for defect in ({"sender":0x730000},{"button":1},{"unclosed":True},{"keepPlaying":True},
                       {"beforeClose":[(0x72008c,[1])]},
                       {"beforeClose":[(0x589ea4,u32(0x730000))]}):
            with self.subTest(defect=defect):
                got=self.run_case(**defect)
                self.assertIsNone(got["result"])


class HyStartupDismissHostTests(unittest.TestCase):
    def live(self):
        api=Mock()
        api.opening_skip_offer.return_value={"generation":1,"point":[310,220],"window":44}
        api.opening_skip_hit.return_value=True
        api.opening_skip_result.side_effect=[None,{"generation":1,"status":"dismissed"}]
        live=SimpleNamespace(pid=91,ui=SimpleNamespace(exports_sync=api),inbox=Queue(),overflow=Event(),detached=Event())
        waiter=Mock()
        waiter.request_call.side_effect=lambda provider,*args,**kwargs:provider(*args)
        return live,api,waiter

    def test_loader_default_is_unchanged_and_only_owned_raw_scope_opts_in(self):
        import capture_hy_inline as capture
        cwd=Path("/fixture")
        for enabled in (False,True):
            device=Mock()
            session=device.attach.return_value
            session.is_detached=False
            script=session.create_script.return_value
            script.exports_sync.install_controls.return_value=True
            script.exports_sync.install_opening_skip.return_value=True
            with patch.object(capture,"verified_game",return_value=(cwd,cwd/"SR.exe")):
                with capture.owned_hy_child(device,cwd,cwd/"SR.exe",RuntimeError,progress=lambda _:None,
                                            ui_only=True,control_catalog=True,opening_skip=enabled):
                    pass
            source=session.create_script.call_args.args[0]
            self.assertEqual("function hySrOpeningSkip()" in source,enabled)
            self.assertEqual(script.exports_sync.install_opening_skip.call_count,int(enabled))
            script.exports_sync.install_controls.assert_called_once_with(str(cwd/"SR.exe"))
            device.kill.assert_called_once_with(device.spawn.return_value)
        device=Mock()
        with self.assertRaises(capture.NativeLaunchRefused),capture.owned_hy_child(
                device,cwd,cwd/"SR.exe",RuntimeError,progress=lambda _:None,ui_only=True,opening_skip=True):
            self.fail("non-control profile installed optional startup hook")
        device.spawn.assert_not_called()

    def test_only_one_owned_left_gesture_and_native_terminal(self):
        live,api,waiter=self.live()
        def tap(pid,**kw):
            self.assertEqual(pid,91)
            self.assertEqual(kw["point"],(310,220))
            self.assertEqual(kw["expected_window"],44)
            self.assertTrue(kw["recheck"] and kw["uncoalesced_move"])
            self.assertTrue(kw["before_press"]())
            self.assertTrue(kw["before_release"]())
        with patch.object(adapter,"foreground_owned_client",return_value=44),patch.object(adapter,"tap_owned_client",side_effect=tap) as pointer:
            self.assertTrue(adapter._dismiss_startup_opening(live,waiter))
            pointer.assert_called_once()
        self.assertEqual(api.opening_skip_result.call_args_list,[call(1),call(1)])

    def test_no_offer_or_malformed_grant_never_sends_pointer(self):
        for bad in (None,{"generation":True,"point":[310,220],"window":44},{"generation":1,"point":[0,220],"window":44}):
            with self.subTest(bad=bad):
                live,api,waiter=self.live();api.opening_skip_offer.return_value=bad
                with patch.object(adapter,"foreground_owned_client",return_value=44),patch.object(adapter,"tap_owned_client") as pointer:
                    if bad is None:
                        self.assertFalse(adapter._dismiss_startup_opening(live,waiter,offer_seconds=.001))
                    else:
                        with self.assertRaises(Refused):adapter._dismiss_startup_opening(live,waiter)
                    pointer.assert_not_called()

    def test_preexisting_dismissal_is_not_a_host_click(self):
        live,api,waiter=self.live()
        api.opening_skip_result.side_effect=[{"generation":1,"status":"dismissed"}]
        def tap(pid,**kw):
            self.assertFalse(kw["before_press"]())
            return "native_input_refused"
        with patch.object(adapter,"foreground_owned_client",return_value=44),patch.object(adapter,"tap_owned_client",side_effect=tap):
            with self.assertRaises(Refused):
                adapter._dismiss_startup_opening(live,waiter)
        api.opening_skip_result.assert_called_once_with(1)

    def test_pre_press_rpc_deadline_cannot_send_down_or_retry(self):
        live,api,waiter=self.live()
        api.opening_skip_result.side_effect=adapter.TitleOfferHostDeadline("generated pending")
        def tap(pid,**kw):
            self.assertFalse(kw["before_press"]())
            return "native_input_refused"
        with patch.object(adapter,"foreground_owned_client",return_value=44),patch.object(adapter,"tap_owned_client",side_effect=tap):
            with self.assertRaises(Refused):
                adapter._dismiss_startup_opening(live,waiter)
        api.opening_skip_result.assert_called_once_with(1)

    def test_unobserved_safe_pair_falls_back_once_and_never_credits_dismissal(self):
        for missing in ("hover", "callback", "pointer"):
            with self.subTest(missing=missing):
                live,api,waiter=self.live();waiter.thread=None
                api.opening_skip_result.side_effect=None
                api.opening_skip_result.return_value=None
                if missing=="hover":
                    api.opening_skip_hit.return_value=False
                diagnostic={}
                clock=iter(i*.05 for i in range(1000))
                def tap(_pid,**kw):
                    a=kw["attempt"]
                    if missing=="hover":
                        self.assertFalse(kw["before_press"]())
                        a.boundary="native_hover_gate"
                        return "native_input_unexpected_prior_event"
                    if missing=="pointer":
                        a.boundary="client_geometry"
                        return "native_input_geometry_refused"
                    self.assertTrue(kw["before_press"]())
                    a.down="queued"; self.assertTrue(kw["before_release"]()); a.up="queued"
                with patch.object(adapter,"monotonic",side_effect=lambda:next(clock)), \
                     patch.object(adapter,"sleep"),patch.object(adapter,"foreground_owned_client",return_value=44), \
                     patch.object(adapter,"tap_owned_client",side_effect=tap) as pointer:
                    self.assertFalse(adapter._dismiss_startup_opening(live,waiter,diagnostic=diagnostic))
                    pointer.assert_called_once()
                counts=diagnostic["opening_skip_outcomes"]
                self.assertEqual(counts["offer_observed"],1)
                self.assertEqual(counts["natural_fallback"],1)
                self.assertNotIn("callback_observed",counts)
                self.assertIn({"hover":"hover_unobserved","callback":"callback_unobserved",
                               "pointer":"pointer_client_geometry"}[missing],counts)

    def test_fallback_refuses_pending_rpc_lost_owner_or_incomplete_up(self):
        for defect in ("pending", "owner", "up", "prior", "malformed"):
            with self.subTest(defect=defect):
                live,api,waiter=self.live();waiter.thread=None
                api.opening_skip_result.side_effect=None;api.opening_skip_result.return_value=None
                if defect=="prior":api.opening_skip_result.return_value={"generation":1,"status":"dismissed"}
                if defect=="malformed":api.opening_skip_result.side_effect=[None,{"generation":1,"status":"invented"}]
                diagnostic={}
                clock=iter(i*.05 for i in range(1000))
                def tap(_pid,**kw):
                    a=kw["attempt"]
                    allowed=kw["before_press"]()
                    if defect=="prior":
                        self.assertFalse(allowed);return "native_input_unexpected_prior_event"
                    self.assertTrue(allowed)
                    a.down="queued";a.up="submission_refused" if defect=="up" else "queued"
                    if defect=="pending":waiter.thread=object()
                    if defect=="owner":live.detached.set()
                    if defect!="malformed":return "native_input_release_unverified"
                with patch.object(adapter,"monotonic",side_effect=lambda:next(clock)), \
                     patch.object(adapter,"sleep"),patch.object(adapter,"foreground_owned_client",return_value=44), \
                     patch.object(adapter,"tap_owned_client",side_effect=tap) as pointer:
                    with self.assertRaises(Refused):
                        adapter._dismiss_startup_opening(live,waiter,diagnostic=diagnostic)
                    pointer.assert_called_once()
                self.assertNotIn("natural_fallback",diagnostic["opening_skip_outcomes"])

    def test_verified_skip_must_reach_fresh_title(self):
        profile=adapter.title_profile("1"*40,control_identity=True)
        live,api,waiter=self.live()
        @contextmanager
        def child(*args,**kwargs):
            self.assertIs(kwargs["opening_skip"],True)
            yield live
        for dismissed,scene in ((True,"title"),(True,"config"),(False,"title"),(False,"config")):
            diagnostic={}
            session=Mock()
            session.observe.return_value={"state":{"fields":{"scene":scene,"selection":"none"}}}
            with patch.object(adapter,"verified_runtime",return_value=(0,0,0,0)), \
                 patch.object(adapter,"owned_hy_child",side_effect=child), \
                 patch.object(adapter,"_dismiss_startup_opening",return_value=dismissed), \
                 patch.object(adapter,"OriginalControlCatalog",return_value=session):
                if scene=="title":
                    with adapter.start_hy_original_control("generated",profile,lambda _:None,diagnostic,control_identity=True,opening_skip=True):
                        self.assertEqual(diagnostic["opening_dismissed_title_observed" if dismissed else
                                                    "opening_dismissal_unobserved"],1)
                else:
                    with self.assertRaises(Refused),adapter.start_hy_original_control("generated",profile,lambda _:None,diagnostic,control_identity=True,opening_skip=True):
                        self.fail("opening stop was misreported as title")
                    self.assertNotIn("opening_dismissed_title_observed",diagnostic)


if __name__=="__main__":
    unittest.main()
