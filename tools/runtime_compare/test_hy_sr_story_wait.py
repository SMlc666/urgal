"""Generated owned-memory controls for the Hy story WAIT/advance projection."""
from pathlib import Path
import shutil
import subprocess
import unittest


_SCRIPT = Path(__file__).with_name('native') / 'hy_sr_story_wait.js'
_NODE = r"""
const fs=require('fs'), vm=require('vm'), assert=require('assert/strict');
const factory=vm.runInNewContext(fs.readFileSync(process.argv[1],'utf8')+'\n;hySrStoryWaitProfile');
const [owner,hyp,avg,vmPtr,sub,root,avgPanel,panel,back,text,marker,stack] =
    Array.from({length:12},(_,i)=>0x700000+i*0x1000);
const PANEL=0x5c9d20, BUTTON=0x5c9e94, SNAP=0x5dfff4;
const pins = [
    [0x436acc,'538bd88b4374'], [0x436a37,'e890000000'],
    [0x4377e8,'8b90880000004a7f05e8cef1ffffc3'], [0x437798,'8b90880000004a7f05e81ef2ffffc3'],
    [0x431b6e,'ff9308020000'], [0x4323d6,'ff93b8050000'], [0x4d4c19,'ff93e0000000'],
    [0x4d87e0,'ff5348'], [0x416d89,'e87a160c00'], [0x424a68,'e8a7000000'],
    [0x424b14,'558bec83c4d0535657'], [0x424c3d,'8b53688915a00d5e00']
];
function make(novel=false, initial=[42,0x8ddaa1,731]) {
    const bytes=new Map(), b=(p,v)=>bytes.set(p,v&255), d=(p,v)=>{for(let i=0;i<4;i++) b(p+i,v>>>(8*i));};
    const u8=p=>{if(!bytes.has(p)) throw Error('absent fixture cell'); return bytes.get(p);};
    const u32=p=>(u8(p)|(u8(p+1)<<8)|(u8(p+2)<<16)|(u8(p+3)<<24))>>>0;
    const p=factory({u8,u32}), ctx={owner,hyp,thread:17,pumpCaller:0x41f123};
    function cursor(where) {where.forEach((v,i)=>d(SNAP+0xda4+i*4,v));}
    cursor(initial);
    for (const [addr,v] of [[0x5dc740,0x58155c],[0x58155c,hyp],[0x5dc744,0x583954],[0x583954,owner],
        [0x5dc74c,0x587ab8],[0x587ab8,avg],[owner,0x584824],[hyp,0x58369c],[avg,0x588204],
        [sub,0x5875ec],[owner+8,17],[hyp+0x14c,123],[hyp+0x4d8,root],[hyp+0x480,0x4359b8],[hyp+0x484,avg],
        [hyp+0x388,0],[avg+0x50,avgPanel],[avg+0x68,vmPtr],[avg+0x74,sub],[avg+0x88,0],
        [vmPtr+0x20,4],[vmPtr+0x44,10000],[sub+(novel?0xa8:0x78),panel],[sub+(novel?0xac:0x58),text],
        [sub+(novel?0xfc:0x5c),marker],[sub+0x50,back],[sub+(novel?0x5a4:0x1f8),1],
        [panel+0xe0,novel?0x4323bc:0x431b54],[panel+0xe4,sub],
        [sub+(novel?0x5b8:0x208),novel?0x437798:0x4377e8],[sub+(novel?0x5bc:0x20c),avg]]) d(addr,v);
    for(const [addr,v] of [[owner+0xc,0],[owner+0x34,0],[hyp+0x2d8,2],[avg+0x54,1],[avg+0x55,3],
        [avg+0x78,1],[vmPtr+0x64,1],[SNAP,1],[SNAP+0xdb0,0],[SNAP+0xdb1,0],[0x5e13d4,+novel],[0x5e13d9,0],
        [avg+0x81,0],[avg+0x82,0],[avg+0x83,0],[avg+0x84,0],[sub+(novel?0x238:0x108),1]]) b(addr,v);
    let nextVector=0x730000;
    function node(n,type,parent,geom,children,mouse) {
        d(n,type); d(n+0x2c,parent); [0x24,0x25,0x27,0x28,0x51].forEach((off,i)=>b(n+off,[1,1,+mouse,0,0][i]));
        d(n+0x54,0); geom.forEach((v,i)=>d(n+0x68+i*4,v));
        const v=nextVector; nextVector+=0x500;
        d(n+0x34,v); d(n+0x38,v+children.length*4); children.forEach((child,i)=>d(v+4*i,child));
    }
    node(root,PANEL,0,[0,0,640,480],[avgPanel],true);
    node(avgPanel,PANEL,root,[0,0,640,480],novel?[panel]:[panel,marker],true);
    node(panel,PANEL,avgPanel,[35,20,530,450],novel?[text,marker]:[back],true);
    if(!novel) node(back,PANEL,panel,[2,200,520,230],[text],false);
    node(text,PANEL,novel?panel:back,[5,8,420,180],[],false);
    node(marker,BUTTON,novel?panel:avgPanel,[400,100,14,14],[],false);
    for (const [addr,hex] of pins) Buffer.from(hex,'hex').forEach((v,i)=>b(addr+i,v));
    function before(){const raw=p.readWait(ctx); assert.ok(raw); return p.sealWait(raw,ctx);}
    function input(){
        b(panel+0x51,1); d(panel+0x54,panel); // native down, not a host-proven event
        d(hyp+0x388,1);
        for(const [off,v] of [[4,sub],[8,novel?0x4377a6:0x4377f6],[12,novel?0x4323dc:0x431b74],
            [16,panel],[24,0x4d4c1f],[52,0x4d87e3]]) d(stack+off,v);
        return {...ctx,esp:stack,receiver:avg,caller:0x436a3c};
    }
    function exit(mode=1){b(avg+0x55,mode); d(sub+(novel?0x5a4:0x1f8),0); b(marker+0x25,0);}
    function dispatcher(){
        b(avg+0x55,1); b(vmPtr+0x64,0); b(SNAP,0);
        return {...ctx,receiver:vmPtr,caller:0x424a6d};
    }
    function next(where){cursor(where); b(SNAP,1); b(vmPtr+0x64,1); b(avg+0x55,3); b(marker+0x25,1);
        d(sub+(novel?0x5a4:0x1f8),1); d(panel+0x54,0); b(panel+0x51,0); d(hyp+0x388,0);}
    function barrier(first,where,ordinal=12){return {first,event:'hy.vm.dispatch',ordinal,fields:{
        after_script:where[0],after_crc:where[1],after_pc:where[2],after_kind:1,after_halted:false,
        after_pending:false,avg_mode:3,yielded:true}};}
    return {p,b,d,ctx,before,input,exit,dispatcher,next,barrier,cursor};
}
const scenario=process.argv[2];
if(scenario==='both_presentations') {
    for(const [novel,initial,target,mode] of [
        [false,[41,0x11,321],[41,0x11,337],1],
        [true,[987,0x22,776],[998,0x33,43],4],
        [true,[999,0x44,876],[999,0x44,876],2], // loop revisits same static PC, fresh execution required
    ]) {
        const f=make(novel,initial), before=f.before();
        assert.equal(f.p.codeMatches(),true); assert.deepEqual(Array.from(before.site),initial);
        assert.equal(before.novel,novel); assert.ok(before.point.every(Number.isFinite));
        const down=f.input(), entry=f.p.releaseEntry(before,down); assert.ok(entry);
        f.exit(mode); const release=f.p.releaseExit(entry,f.ctx); assert.equal(release.host_attributed,false);
        assert.equal(release.successor,'unobserved');
        const first=f.p.firstDispatch(release,f.dispatcher(),12); assert.ok(first);
        f.next(target); const state=f.p.readWait(f.ctx), closed=f.barrier(first,target);
        const got=f.p.successor(first,closed,state,f.ctx);
        assert.equal(JSON.stringify(got),JSON.stringify({action:'advance',state:{scene:'story_wait',selection:'none'},
            native_advance_observed:true,host_attributed:false,dialogue_emitted:'unverified'}));
    }
} else if(scenario==='unavailable_waits') {
    for(const [addr,v,wide] of [[avg+0x55,2],[avg+0x55,5],[avg+0x82,1],[avg+0x83,1],[avg+0x84,1],
         [avg+0x81,1],[avg+0x88,1,1],[SNAP+0xdb1,1],[SNAP,0],[0x5e13d9,1],
         [marker+0x25,0],[sub+0x108,3],[panel+0x27,0],[hyp+0x480,0x453620,1],[panel+0xe4,avg,1],
         [sub+0x20c,owner,1],[hyp+0x388,1,1]]) {
        const f=make(); (wide?f.d:f.b)(addr,v); assert.equal(f.p.readWait(f.ctx),null,addr.toString(16));
    }
} else if(scenario==='native_down_provenance') {
    for(const [offset,value] of [[4,owner],[8,0x43522e],[12,0x4323dc],[16,text],[24,0x4d4c28],[52,0x4d87e0]]) {
        const f=make(), before=f.before(), ctx=f.input(); f.d(stack+offset,value);
        assert.equal(f.p.releaseEntry(before,ctx),null,offset.toString());
    }
    for(const bad of [{caller:0x43603e},{thread:18},{receiver:sub}]) {
        const f=make(), before=f.before(), ctx=f.input(); assert.equal(f.p.releaseEntry(before,{...ctx,...bad}),null);
    }
    const f=make(), before=f.before(), ctx=f.input(); f.cursor([42,0x8ddaa1,733]);
    assert.equal(f.p.releaseEntry(before,ctx),null);
} else if(scenario==='closed_advance_and_fresh_dispatch') {
    for(const unchanged of [true,false]) {
        const f=make(), before=f.before(), entry=f.p.releaseEntry(before,f.input());
        if(!unchanged){f.exit(); f.cursor([42,0x8ddaa1,733]);}
        assert.equal(f.p.releaseExit(entry,f.ctx),null);
    }
    const target=[42,0x8ddaa1,775], f=make(), entry=f.p.releaseEntry(f.before(),f.input());
    f.exit(); const release=f.p.releaseExit(entry,f.ctx), dctx=f.dispatcher();
    for(const bad of [{caller:0x424a83},{receiver:avg},{thread:18}]) assert.equal(f.p.firstDispatch(release,{...dctx,...bad},12),null);
    f.b(SNAP,1); assert.equal(f.p.firstDispatch(release,dctx,12),null); // old save/wait latch
    f.b(SNAP,0); f.cursor([42,0x8ddaa1,733]); assert.equal(f.p.firstDispatch(release,dctx,12),null);
    f.cursor([42,0x8ddaa1,731]); const first=f.p.firstDispatch(release,dctx,12);
    f.next(target); const state=f.p.readWait(f.ctx), closed=f.barrier(first,target);
    assert.equal(f.p.successor(first,{...closed,first:{}},state,f.ctx),null);
    assert.equal(f.p.successor(first,{...closed,ordinal:11},state,f.ctx),null);
    assert.equal(f.p.successor(first,{...closed,fields:{...closed.fields,after_pc:731}},state,f.ctx),null);
    f.cursor([42,0x8ddaa1,777]); assert.equal(f.p.successor(first,closed,state,f.ctx),null);
} else if(scenario==='anchors_and_closed_view') {
    const f=make(); assert.equal(f.p.codeMatches(),true); f.b(0x4d87e0,0xcc); assert.equal(f.p.codeMatches(),false);
    const state=f.p.readWait(f.ctx); assert.ok(state); f.d(text+0x6c,9); assert.equal(f.p.sealWait(state,f.ctx),null);
}
"""


@unittest.skipUnless(shutil.which('node'), 'Node is required for generated Hy VM profile controls')
class HyStoryWaitTests(unittest.TestCase):
    def run_case(self, name):
        result = subprocess.run(['node', '-e', _NODE, str(_SCRIPT), name], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_both_presentations_arbitrary_cursor_and_fresh_loop(self):
        self.run_case('both_presentations')

    def test_refuses_reveal_waits_auto_modal_hidden_or_stale_control(self):
        self.run_case('unavailable_waits')

    def test_native_mouse_down_stack_not_timer_key_or_different_sender(self):
        self.run_case('native_down_provenance')

    def test_requires_consumption_and_first_dispatch_with_fresh_barrier(self):
        self.run_case('closed_advance_and_fresh_dispatch')

    def test_anchor_and_closed_pump_recheck(self):
        self.run_case('anchors_and_closed_view')
