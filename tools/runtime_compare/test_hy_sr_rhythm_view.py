"""Generated native callback controls; no stock chart, audio or frame contents."""
import json
from pathlib import Path
import shutil
import subprocess
import unittest

_SCRIPT = Path(__file__).with_name("native") / "hy_sr_rhythm_view.js"
_COMPOSE_OWNER_FIXTURE = r"""
const assert=require('node:assert/strict'),fs=require('fs'),vm=require('vm');
const mode=process.argv[2],site=0x4db194,pin='558bec81c404feffff5356578955908bd8';
let bytes=Buffer.from(pin,'hex'),hook=null,attachCount=0,flushed=false;
const ptr=at=>({toUInt32:()=>at,readByteArray:n=>Uint8Array.from(bytes.subarray(0,n)).buffer});
const owner=vm.runInNewContext(fs.readFileSync(process.argv[1],'utf8')+'\nhySrComposeOwner()',{
    ptr,Interceptor:{attach(p,callbacks){
        assert.equal(p.toUInt32(),site);++attachCount;
        if(mode==='attach_null')return null;
        if(mode==='attach_throw')throw Error('generated');
        hook=callbacks;return {detach(){if(mode==='flush_throw')throw Error('generated');hook=null;}};
    },flush(){bytes[0]=0xe9;flushed=true;if(mode==='flush_throw')throw Error('generated');}}});
let events=[],faults=[];
const enter=name=>function(){this.proof=name+':'+this.context.eax.toUInt32();events.push('enter:'+this.proof);};
const leave=name=>function(rv){
    assert.equal(this.context.eax.toUInt32(),99);
    assert.equal(this.proof.startsWith(name+':'),true);
    events.push('leave:'+this.proof+':'+rv.toUInt32());
};
const fault=name=>()=>faults.push(name);
const add=name=>owner.subscribe(name,enter(name),leave(name),fault(name));
const invoke=(n)=>{
    const native={threadId:17,returnAddress:ptr(0x41a223),context:{eax:ptr(n)}};
    hook.onEnter.call(native);
    return ()=>{native.context={eax:ptr(99)};hook.onLeave.call(native,ptr(1));};
};
if(mode==='wrong_raw'||mode==='preverified_torn') {
    if(mode==='preverified_torn')assert.equal(owner.verify(),true);
    bytes[0]=0xe9;assert.equal(add('rhythm'),null);
    bytes=Buffer.from(pin,'hex');assert.equal(add('clock'),null);
    assert.equal(attachCount,0);
} else if(['attach_null','attach_throw','flush_throw'].includes(mode)) {
    assert.equal(add('rhythm'),null);assert.equal(add('clock'),null);
    assert.equal(attachCount,1);
    if(hook)invoke(1)();
    assert.deepEqual(events,[]);
} else {
    const rhythm=mode==='fault'
        ? owner.subscribe('rhythm',function(){throw Error('generated private fault');},leave('rhythm'),fault('rhythm'))
        : mode==='leave_fault'
        ? owner.subscribe('rhythm',enter('rhythm'),function(){throw Error('generated private fault');},fault('rhythm'))
        : mode==='late_registration'
        ? owner.subscribe('rhythm',function(){enter('rhythm').call(this);add('clock');},leave('rhythm'),fault('rhythm'))
        : add('rhythm');
    assert.ok(rhythm);assert.ok(flushed);
    const clock=mode==='late_registration'?null:mode==='idle_clock'
        ? owner.subscribe('clock',enter('clock'),leave('clock'),fault('clock'),()=>false):add('clock');
    assert.ok(clock||mode==='late_registration');assert.equal(owner.verify(),true);assert.equal(attachCount,1);
    if(clock)assert.equal(add('clock'),null);
    assert.equal(add('foreign'),null);
    const outer=invoke(1);
    if(mode==='late_registration') {
        outer();
        assert.deepEqual(events,['enter:rhythm:1','leave:rhythm:1:1']);
        events=[];invoke(2)();
        assert.deepEqual(events,['enter:rhythm:2','enter:clock:2','leave:rhythm:2:1','leave:clock:2:1']);
    } else if(mode==='detached') {
        clock.detach();
        const replacement=add('clock');assert.ok(replacement);
        outer();
        assert.deepEqual(events,['enter:rhythm:1','enter:clock:1','leave:rhythm:1:1']);
        events=[];invoke(2)();
        assert.deepEqual(events,['enter:rhythm:2','enter:clock:2','leave:rhythm:2:1','leave:clock:2:1']);
    } else if(mode==='idle_clock') {
        outer();assert.deepEqual(events,['enter:rhythm:1','leave:rhythm:1:1']);
    } else if(mode==='fault') {
        outer();assert.deepEqual(events,['enter:clock:1','leave:clock:1:1']);
        assert.deepEqual(faults,['rhythm']);
    } else if(mode==='leave_fault') {
        outer();assert.deepEqual(events,['enter:rhythm:1','enter:clock:1','leave:clock:1:1']);
        assert.deepEqual(faults,['rhythm']);
    } else {
        const inner=invoke(2);inner();outer();
        assert.deepEqual(events,['enter:rhythm:1','enter:clock:1','enter:rhythm:2','enter:clock:2',
            'leave:rhythm:2:1','leave:clock:2:1','leave:rhythm:1:1','leave:clock:1:1']);
    }
}
console.log('PASS');
"""
_FIXTURE = r'''
const fs=require('fs'),vm=require('vm');
const fault=process.argv[2], cells=new Map(), hooks=new Map();
const owner=0x700000,hyp=0x710000,root=0x720000,unit=0x730000,panel=0x740000,
    sheet=0x750000,backing=0x760000,scratch=0x770000,fp=0x780100,sp=0x790100;
const B=0x400000, P=0x5c9d20, thread=23;
function wb(p,v) { cells.set(p,v&255); }
function wd(p,v) { for(let i=0;i<4;i++) wb(p+i,v>>>(8*i)); }
const u8=p=>cells.get(p)??0, u32=p=>(u8(p)|(u8(p+1)<<8)|(u8(p+2)<<16)|(u8(p+3)<<24))>>>0;
function bytes(p,s) { for(let i=0;i<s.length;i+=2) wb(p+i/2,parseInt(s.slice(i,i+2),16)); }
function ptr(at) { return {toUInt32:()=>at,readU8:()=>u8(at),readU32:()=>u32(at),
    readByteArray:n=>Uint8Array.from({length:n},(_,i)=>u8(at+i)).buffer}; }
const data=(at,n)=>(at&3)===0 && at>=0x10000 && at<=0x80000000-n && (at+n<=B || at>=0x651000);
const boundGlobal=(slot,global)=>u32(slot)===global?u32(global):0;
const typed=(at,type,n)=>data(at,n)&&u32(at)===type;
const active=p=>u8(p+0x24)===1&&u8(p+0x25)===1;
const mem={ptr,data,u8,u32,active,typed,boundGlobal,OWNER_TYPE:0x584824,OWNER_SLOT:0x5dc744,
    OWNER_GLOBAL:0x583954,HYP_SLOT:0x5dc740,HYP_GLOBAL:0x58155c,
    PANEL_TYPE:P, matches:(p,b)=>b.every((v,i)=>u8(p+i)===v),
    sameFields:(a,b)=>a.length===b.length&&a.every((v,i)=>v===b[i]),
    Interceptor:{attach(p,c){
        const address=p.toUInt32();
        if(fault==='attach_throw' && address===0x4db194) throw Error('generated attach refusal');
        if(fault==='attach_null' && address===0x43f17c) return null;
        hooks.set(address,c);return {detach:()=>{
            if(fault==='detach_throw' && address===0x43e6c4) throw Error('generated detach refusal');
            hooks.delete(address);
        }};
    },flush(){if(['flush_throw','detach_throw'].includes(fault)) throw Error('generated flush refusal');}}};
for(const [p,s] of [[0x43e6c4,'558bec83c4c45356578bfa8bd8'],[0x4db194,'558bec81c404feffff5356578955908bd8'],
    [0x43f17c,'558bec81c45cffffff535657894df48955f8'],[0x41b6a5,'ff9380040000'],[0x41a21e,'e8710f0c00'],
    [0x4d4df4,'ff9340010000']]) bytes(p,s);
wd(P+0x78,0x4d4dc4);
for(const [a,b,c] of [[0x5dc744,0x583954,owner],[0x5dc740,0x58155c,hyp],[0x5dc750,0x5882d0,unit]]) {wd(a,b);wd(b,c);}
wd(owner,0x584824);wd(owner+8,thread);wd(hyp,0x58369c);wd(hyp+0x4d8,root);wd(hyp+0x14c,91);
wd(hyp+0x480,0x43e6c4);wd(hyp+0x484,unit);wd(hyp+0x31c,scratch);wb(hyp+0x2d8,2);
wd(unit,0x589a78);wb(unit+0x135,3);wd(unit+0x50,panel);wd(unit+0xa8,sheet);bytes(unit+0x229,'53523032');
for(const [p,par] of [[root,0],[panel,root],[sheet,panel]]) {wd(p,P);wd(p+0x2c,par);wb(p+0x24,1);wb(p+0x25,1);}
wd(root+0x34,0x7a0000);wd(root+0x38,0x7a0004);wd(0x7a0000,panel);
wd(panel+0x34,0x7a1000);wd(panel+0x38,0x7a1004);wd(0x7a1000,sheet);
wd(sheet+0x140,0x43f17c);wd(sheet+0x144,unit);wd(sheet+0x5c,backing);wd(sheet+0x70,477);wd(sheet+0x74,180);
for(const [p,w,h] of [[backing,477,180],[scratch,640,480]]) {wb(p+0x34,1);wd(p+0x38,w);wd(p+0x3c,h);}
wb(scratch+0x43,1);wd(scratch+0x44,1);wd(fp-0x98,hyp);wd(fp-0xa4,scratch);
[50,100,3,4,5,6].forEach((v,i)=>wd(sp+4+i*4,v));
if(fault==='wrong_code') wb(0x41a21e,0);
if(fault==='wrong_unit') wd(unit,0x589a79);
if(fault==='wrong_phase') wb(unit+0x135,2);
if(fault==='wrong_owner') wd(owner+8,thread+1);
if(fault==='wrong_registration') wd(hyp+0x484,panel);
if(fault==='story_archive') wd(unit+0x238,1);
if(fault==='hidden_sheet') wb(sheet+0x25,0);
if(fault==='unbound_sheet') wd(sheet+0x144,panel);
if(fault==='detached_sheet') wd(panel+0x38,0x7a1000);
if(fault==='modal_front') {wd(root+0x38,0x7a0008);wd(0x7a0004,0x7b0000);wd(0x7b0000+0x2c,root);wb(0x7b0000+0x24,1);wb(0x7b0000+0x25,1);}
// A Perform paint is independent of a selector's mouse-idle readiness. Use
// a synthetic non-menu mode and queued ordinary input, not a claimed native
// mode value. The actual update and SheetP callbacks must still close.
if(['nonmenu','catalog_nonmenu','catalog_nonmenu_no_draw','catalog_nonmenu_failed_draw'].includes(fault)) wb(hyp+0x2d8,1);
if(['pending','catalog_pending','catalog_pending_no_draw','catalog_pending_failed_draw'].includes(fault)) wd(hyp+0x388,3);
if(['custom_draw','catalog_custom_draw','catalog_custom_draw_no_draw','catalog_custom_draw_failed_draw'].includes(fault)) wd(sheet+0x5c,0);
if(fault.startsWith('catalog')) {
    bytes(0x4d4b20,'536683b8b2000000007410');bytes(0x4dc0b4,'8a904801000084d27405e85d8affff');
    bytes(0x4d88d0,'ff5230');bytes(0x4d8d6f,'ff5230');
    // Use the actual shared pump helper (including its closed wait RPC).
    // Do not emulate it in the isolated rhythm fixture.
    const source=name=>fs.readFileSync(process.argv[1].replace('hy_sr_rhythm_view.js',name),'utf8');
    const catalog=vm.runInNewContext(source('hy_sr_rhythm_view.js')+'\n'+source('hy_sr_control_catalog.js')+'\n'
        +source('hy_sr_ui_pump.js')+'\nhySrControlCatalog()', {...mem,rpc:{exports:{}},setTimeout,clearTimeout});
    const installed=catalog.install('generated');
    function hook(address,registers,caller) {
        const c={context:Object.fromEntries(Object.entries(registers).map(([k,v])=>[k,ptr(v)])),
            returnAddress:ptr(caller),threadId:thread};
        const h=hooks.get(address);h.onEnter.call(c);return (rv=1)=>h.onLeave.call(c,ptr(rv));
    }
    function completePump(p,draw=true,fail=false,update=true,compose=true,closeThread=thread) {
        if(update) hook(0x43e6c4,{eax:unit,edx:3},0x41b6ab)();
        if(draw) {
            const end=hook(0x4db194,{eax:root,edx:scratch,ebp:fp},0x41a223);
            hook(0x43f17c,{eax:unit,edx:sheet,ecx:scratch,esp:sp},0x4d4dfa)(fail?0:1);end(compose?1:0);
        }
        catalog.leave(p,closeThread);
    }
    function closedPump(...args) { completePump(catalog.enter(owner,hyp,thread),...args); }
    const requested=catalog.request(null);
    if(fault.startsWith('catalog_queued_refresh_')) {
        const phase=fault.slice('catalog_queued_refresh_'.length);
        bytes(unit+0x229,'53523031'); // Generated symbolic selector identity, no chart data.
        closedPump(); const initial=catalog.view();
        if(phase==='already_requested') catalog.request(1);
        const p=catalog.enter(owner,hyp,phase==='foreign'?thread+1:thread);
        if(phase==='reentered') catalog.enter(owner,hyp,thread);
        const queued=catalog.request(phase==='stale'?2:phase==='new_generation'?null:1);
        const during=catalog.view(), duplicate=catalog.request(1), watch=catalog.watch(1,'tmusicunit.synthetic_key');
        if(phase==='torn') wd(unit+0xa8,panel);
        completePump(p,true,phase==='failed_paint',true,true,phase==='unclosed'?thread+1:thread);
        const afterCurrent=catalog.view();
        if(phase==='torn') wd(unit+0xa8,sheet);
        if(phase==='foreign_after_current') wd(owner+8,thread+1);
        closedPump(false);const deferred=catalog.view();
        if(phase==='foreign_after_current') wd(owner+8,thread);
        closedPump(true);const same=catalog.view();
        console.log(JSON.stringify({initial,queued,during,duplicate,watch,afterCurrent,deferred,same}));process.exit(0);
    }
    if(fault.startsWith('catalog_progress_')) {
        const before=catalog.view(true), phase=fault.slice('catalog_progress_'.length);
        if(phase==='inactive') wb(unit+0x135,2);
        if(phase==='unowned') wd(sheet+0x144,panel);
        closedPump(!['no_draw','inactive','unowned'].includes(phase),phase==='failed_sheet',phase!=='no_update',phase!=='failed_compose');
        const after=catalog.view(true), regular=catalog.view(), watch=catalog.watch(1,'tmusicunit.synthetic_key');
        const refresh=catalog.request(1), reset=catalog.view(true);
        console.log(JSON.stringify({before,after,regular,watch,refresh,reset}));process.exit(0);
    }
    // One clean no-dirty pump before the first true compose, rather than
    // requiring two consecutive full paintings.
    closedPump(fault.endsWith('_failed_draw'),fault.endsWith('_failed_draw')); const first=catalog.view();
    closedPump(!fault.endsWith('_no_draw')); const second=catalog.view();
    const watch=catalog.watch(1,'tmusicunit.synthetic_key');
    const refresh=catalog.request(1);closedPump(false);const deferred=catalog.view();
    closedPump(!fault.endsWith('_no_draw'));const same=catalog.view();
    catalog.invalidate();const retired=catalog.view();
    console.log(JSON.stringify({installed,requested,first,second,watch,refresh,deferred,same,retired}));process.exit(0);
}
const profile=vm.runInNewContext(fs.readFileSync(process.argv[1],'utf8')+'\nhySrRhythmView()',mem);
const ready=profile.install(); const ctx={owner,hyp,thread};
const invoke=(address,registers,caller,t=thread)=>{const c={context:Object.fromEntries(Object.entries(registers).map(([k,v])=>[k,ptr(v)])),returnAddress:ptr(caller),threadId:t};hooks.get(address).onEnter.call(c);return c;};
const leave=(address,c,rv=1)=>hooks.get(address).onLeave.call(c,ptr(rv));
const pre=!!profile.read(ctx);let after=null,again=null,stale=null;
if(ready) {
    const p=profile.begin(ctx);
    if(fault!=='no_update') {
      const u=invoke(0x43e6c4,{eax:fault==='wrong_receiver'?panel:unit,edx:3},fault==='wrong_update_caller'?0x41b6a6:0x41b6ab);
      if(fault!=='unclosed_update') leave(0x43e6c4,u);
    }
    if(fault!=='no_draw') {
      const c=invoke(0x4db194,{eax:root,edx:fault==='wrong_scratch'?backing:scratch,ebp:fp},0x41a223,
          fault==='foreign_compose_thread'?thread+1:thread);
      if(['nested_foreign_compose','nested_owned_compose'].includes(fault)) {
          const nested=invoke(0x4db194,{eax:root,edx:scratch,ebp:fp},
              fault==='nested_foreign_compose'?0x41a224:0x41a223);
          leave(0x4db194,nested);
      }
      if(fault!=='no_sheet') {
        const s=invoke(0x43f17c,{eax:unit,edx:sheet,ecx:scratch,esp:sp},0x4d4dfa,fault==='wrong_paint_thread'?thread+1:thread);
        if(fault!=='unclosed_sheet') leave(0x43f17c,s,fault==='failed_sheet'?0:1);
      }
      if(fault!=='unclosed_compose') leave(0x4db194,c,fault==='failed_compose'?0:1);
    }
    if(fault==='changed_at_close') wd(unit+0xa8,panel);
    profile.close(p,thread);
    after=profile.read(ctx)?.selection??null;
    if(after) {
        const q=profile.begin(ctx);
        again=profile.read(ctx,true)?.selection??null;
        // An update without a fresh closed paint cannot renew the view.
        profile.close(q,thread);
        stale=profile.read(ctx)?.selection??null;
        if(fault==='scope_loss') {profile.invalidate();stale=profile.read(ctx)?.selection??null;}
    }
}
if(['attach_throw','attach_null','flush_throw','detach_throw'].includes(fault)){
    const pending=profile.begin(ctx);
    // A hook which could not detach is still disabled, even if a late real
    // callback arrives after the failed optional installation.
    if(hooks.has(0x43e6c4)) {
        const c=invoke(0x43e6c4,{eax:unit,edx:3},0x41b6ab);leave(0x43e6c4,c);
    }
    console.log(JSON.stringify({ready,pre,after,again,stale,pending:!!pending,
        qualifies:profile.qualifies(ctx), leaked:!!profile.read(ctx,true)}));
} else console.log(JSON.stringify({ready,pre,after,again,stale}));
'''


@unittest.skipUnless(shutil.which("node"), "Node callback control required")
class HyRhythmViewTests(unittest.TestCase):
    def test_shared_compose_owner_keeps_per_invocation_and_per_observer_private_state(self):
        for mode in ("shared","fault","leave_fault","detached","late_registration","idle_clock","wrong_raw","preverified_torn",
                     "attach_null","attach_throw","flush_throw"):
            with self.subTest(mode=mode):
                got=subprocess.run(["node","-e",_COMPOSE_OWNER_FIXTURE,str(_SCRIPT),mode],
                                   text=True,capture_output=True,timeout=10)
                self.assertEqual(got.returncode,0,got.stderr)
                self.assertEqual(got.stdout.strip(),"PASS")

    def run_fixture(self, fault):
        result = subprocess.run(["node", "-e", _FIXTURE, str(_SCRIPT), fault],
                                text=True, capture_output=True, check=True, timeout=10)
        return json.loads(result.stdout)

    def test_active_actual_callback_chain_and_no_stale_paint(self):
        for case in ("none","nested_foreign_compose"):
            with self.subTest(case=case):
                self.assertEqual(self.run_fixture(case),
                                 dict(ready=True, pre=False, after="SR02", again="SR02", stale=None))

    def test_wrong_owner_phase_or_unclosed_actual_callback_refuses(self):
        for fault in ("wrong_unit", "wrong_phase", "wrong_owner", "wrong_registration", "story_archive",
                      "hidden_sheet", "unbound_sheet", "detached_sheet", "modal_front", "wrong_receiver",
                      "wrong_update_caller", "unclosed_update", "no_update", "no_draw", "wrong_scratch",
                      "no_sheet", "wrong_paint_thread", "unclosed_sheet", "failed_sheet", "unclosed_compose",
                      "failed_compose", "changed_at_close", "nested_owned_compose", "foreign_compose_thread"):
            with self.subTest(fault=fault):
                self.assertEqual(self.run_fixture(fault),
                                 dict(ready=True, pre=False, after=None, again=None, stale=None))

    def test_existing_catalog_waits_for_actual_native_closed_compose(self):
        value = dict(generation=1, candidates=[], catalog_complete=False,
                     state=dict(scene="rhythm_ready", selection="SR02"))
        self.assertEqual(self.run_fixture("catalog"), dict(installed=True, requested=True,
                         first=None, second=value, watch=False, refresh=True, deferred=None, same=value, retired=None))
        self.assertEqual(self.run_fixture("catalog_no_draw"), dict(installed=True, requested=True,
                         first=None, second=None, watch=False, refresh=False, deferred=None, same=None, retired=None))
        self.assertEqual(self.run_fixture("catalog_failed_draw"), dict(installed=True, requested=True,
                         first=None, second=None, watch=False, refresh=False, deferred=None, same=None, retired=None))

    def test_perform_paint_is_not_a_mouse_idle_lease(self):
        value = dict(generation=1, candidates=[], catalog_complete=False,
                     state=dict(scene="rhythm_ready", selection="SR02"))
        for state in ("nonmenu", "pending", "custom_draw"):
            with self.subTest(state=state):
                self.assertEqual(self.run_fixture(state), dict(ready=True, pre=False,
                    after="SR02", again="SR02", stale=None))
                self.assertEqual(self.run_fixture("catalog_" + state), dict(installed=True,
                    requested=True, first=None, second=value, watch=False, refresh=True,
                    deferred=None, same=value, retired=None))
                for failure in ("_no_draw", "_failed_draw"):
                    self.assertEqual(self.run_fixture("catalog_" + state + failure),
                        dict(installed=True, requested=True, first=None, second=None,
                             watch=False, refresh=False, deferred=None, same=None, retired=None))

    def test_existing_successor_poll_only_reports_proven_pending_stage(self):
        for phase, observed in (("inactive", "perform_not_observed"), ("unowned", "perform_active"),
                ("no_update", "owned"), ("no_draw", "update_closed"), ("failed_sheet", "update_closed"),
                ("failed_compose", "sheet_closed")):
            with self.subTest(phase=phase):
                got = self.run_fixture("catalog_progress_" + phase)
                self.assertEqual(got, dict(before="rhythm_no_pump", after="rhythm_" + observed,
                     regular=None, watch=False, refresh=False, reset="rhythm_" + observed))
        value = dict(generation=1, candidates=[], catalog_complete=False,
                     state=dict(scene="rhythm_ready", selection="SR02"))
        self.assertEqual(self.run_fixture("catalog_progress_success"), dict(before="rhythm_no_pump",
            after=value, regular=value, watch=False, refresh=True, reset="rhythm_no_pump"))

    def test_retained_passive_rhythm_refresh_waits_for_a_new_genuine_pump(self):
        value=dict(generation=1,candidates=[],catalog_complete=False,
                   state=dict(scene="rhythm_ready",selection="SR01"))
        got=self.run_fixture("catalog_queued_refresh_valid")
        self.assertEqual(got,dict(initial=value,queued=True,during=None,duplicate=False,
            watch=False,afterCurrent=None,deferred=None,same=value))

    def test_passive_refresh_does_not_reuse_torn_or_unclosed_native_window(self):
        for phase in ("failed_paint","torn","unclosed","foreign_after_current"):
            with self.subTest(phase=phase):
                got=self.run_fixture("catalog_queued_refresh_"+phase)
                self.assertTrue(got["queued"],got)
                self.assertIsNone(got["during"],got)
                self.assertIsNone(got["afterCurrent"],got)
                self.assertIsNone(got["deferred"],got)
                self.assertIsNone(got["same"],got)
                self.assertFalse(got["watch"],got)
        for phase in ("foreign","reentered","already_requested","stale","new_generation"):
            with self.subTest(phase=phase):
                got=self.run_fixture("catalog_queued_refresh_"+phase)
                self.assertFalse(got["queued"],got)
                self.assertFalse(got["watch"],got)
                if phase in ("foreign","reentered","already_requested"):
                    self.assertFalse(got["duplicate"],got)
                if phase in ("foreign","reentered"):
                    self.assertIsNone(got["same"],got)
                if phase in ("stale","new_generation"):
                    # Rejecting a wrong request must not retarget or consume
                    # the existing generation. The subsequent correct one is
                    # the only accepted queue and needs a new closed frame.
                    self.assertEqual(got["during"],got["initial"],got)
                    self.assertTrue(got["duplicate"],got)
                    self.assertIsNone(got["afterCurrent"],got)
                    self.assertIsNone(got["deferred"],got)
                    self.assertEqual(got["same"],got["initial"],got)

    def test_failed_optional_install_disables_all_partial_hooks(self):
        for fault in ("attach_throw", "attach_null", "flush_throw", "detach_throw"):
            with self.subTest(fault=fault):
                self.assertEqual(self.run_fixture(fault), dict(ready=False, pre=False, after=None,
                    again=None, stale=None, pending=False, qualifies=False, leaked=False))

    def test_unrecognized_build_does_not_install(self):
        self.assertEqual(self.run_fixture("wrong_code"),
                         dict(ready=False, pre=False, after=None, again=None, stale=None))
