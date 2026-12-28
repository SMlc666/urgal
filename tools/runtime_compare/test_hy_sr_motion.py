"""Generated callback controls of the original Hy logical motion projection."""
import shutil
import subprocess
import unittest
from pathlib import Path


_NATIVE=Path(__file__).with_name('native')
_NODE=r"""
const assert=require('node:assert/strict'),fs=require('fs'),vm=require('vm');
const context=vm.createContext({});
vm.runInContext(fs.readFileSync(process.argv[1]+'/hy_sr_story_wait.js','utf8')+'\n'
    +fs.readFileSync(process.argv[1]+'/hy_sr_motion.js','utf8'),context);
const pins=[
    [0x4168d7,'e81c4d0000'],[0x41b69c,'8b55d48b8084040000ff9380040000'],
    [0x4359b8,'53565783c4e08bf28bf8'],[0x435a5f,'8b476ce8c16fffff'],
    [0x435a83,'8b4774e825cfffff'],[0x42ca4b,'8a1514d15f0084d20f8586000000'],
    [0x42ca95,'8bce33d28bc3e8a4fdffff8bce33d28bc3e8f9feffff'],
    [0x42c5c2,'0153108b531083fa020f8c6b02000033c0894310'],[0x42c618,'e897cdffff'],
    [0x42c876,'8b4f0c85c90f8c1c010000'],[0x42c998,'e86fcdffff'],
    [0x42c9ca,'8b4b2885c97c5233c9ff433c8b7b3c'],
    [0x42ca03,'8b4b3cd1f9790383d100894b4083f9037507c7434001000000'],
    [0x432be4,'8b14240193ec050000b91e0000008b83ec05000099f7f989'],
    [0x432c01,'8b8bec05000083f90f7d0fb2018b83d8000000e857240a00eb0d33d28b83d8000000e848'],
    [0x4d5070,'8a48253ad1740f84d27406e8700700'],[0x429044,'8a90a100000080fa010f95c0'],
    [0x42e6cb,'8b9080080000e802f3ffff'],[0x42e488,'8b83840800008bbb380100008d3440'],
    [0x42d4be,'8db31c060000'],[0x42d566,'8db360060000'],[0x42d60e,'8db3a4060000'],
    [0x434745,'e83248ffff'],[0x4348cf,'e83cdcffff'],
        [0x42e544,'8b83880800008bbb3c010000'],[0x42e600,'8b838c0800008bbb40010000'],
        [0x42d156,'8b43248945f88a531c84d2750b8b4df885c90f847e0100008b4b148b43188945f085c90f846d0100'],
        [0x42d306,'8b43408945f88a533884d2750b8b4df885c90f847e0100008b4b308b43348945f085c90f846d0100'],
        [0x42d05c,'8b42048b52088955f885c00f'],[0x43253d,'8bd68b83cc000000e802290a00'],
        [0x428f7c,'8b4050e8c8be0a00c3'],[0x435ff7,'8a8f8300000084c974248b87ac0000'],
        [0x436025,'84db750e8b97ac00000085d20f8d2c010000'],[0x429191,'c60101'],
        [0x42dd52,'8b53088a4a3484c97438']
];
const [owner,hyp,avg,vmPtr,sub,stage,root,avgPanel,stagePanel,time,sep,rain,rain2,left,center,right,
    left2,center2,right2,nested,body,eyeImage,featherImage,mask]=Array.from({length:24},(_,i)=>0x710000+i*0x1000);
const PANEL=0x5c9d20,SNAP=0x5dfff4,record=slot=>stage+0x61c+slot*0x44,w=stage+0x1c4;
const ctx={owner,hyp,thread:7,pumpCaller:0x41f123};
const native=(ticks=2,extra={})=>({...ctx,receiver:avg,caller:0x41b6ab,elapsedTicks:ticks,...extra});
function fixture(alterPin=false) {
    const bytes=new Map(),b=(p,v)=>bytes.set(p,v&255),
        d=(p,v)=>{for(let i=0;i<4;i++)b(p+i,v>>>(i*8));},
        u8=p=>{if(!bytes.has(p))throw Error('unmapped checked cell');return bytes.get(p);},
        u32=p=>(u8(p)|(u8(p+1)<<8)|(u8(p+2)<<16)|(u8(p+3)<<24))>>>0;
    for(const [p,h] of pins)Buffer.from(h,'hex').forEach((v,i)=>b(p+i,v));
    if(alterPin)b(0x435a5f,0xcc);
    for(const [p,v] of [[0x5dc744,0x583954],[0x583954,owner],[0x5dc740,0x58155c],[0x58155c,hyp],
        [0x5dc74c,0x587ab8],[0x587ab8,avg],[owner,0x584824],[hyp,0x58369c],
        [avg,0x588204],[sub,0x5875ec],[stage,0x5868a0],[owner+8,ctx.thread],[hyp+0x14c,125],
        [hyp+0x4d8,root],[hyp+0x480,0x4359b8],[hyp+0x484,avg],[hyp+0x388,0],[avg+0x68,vmPtr],
        [avg+0x74,sub],[avg+0x6c,stage],[avg+0x50,avgPanel],[avg+0x88,0],[avg+0xac,0x7fffffff],
        [SNAP+0xda4,19],[SNAP+0xda8,0x555212],[SNAP+0xdac,117],[vmPtr+0x44,7777],
        [sub+0xcc,time],[sub+0xd8,sep],[sub+0x5ec,14],[stage+0x50,stagePanel],
        [stage+0x70,rain],[stage+0x90,rain2],[stage+0x58,left],[stage+0x84,left2],
        [stage+0x60,center],[stage+0x88,center2],[stage+0x5c,right],[stage+0x8c,right2],
        [stage+0x880,0],[stage+0x884,0],[stage+0x888,0],[stage+0x88c,0],[w+0xc,5],[w+8,mask],[w+0x10,1]])d(p,v);
    for(const [p,v] of [[owner+0xc,0],[owner+0x34,0],[hyp+0x2d8,2],[avg+0x54,1],[avg+0x55,3],
        [avg+0x78,1],[vmPtr+0x64,1],[SNAP,1],[SNAP+0xdb0,0],[SNAP+0xdb1,0],[0x5e13d9,0],
        [0x5fd114,0],[avg+0x81,0],[avg+0x82,0],[avg+0x83,0],[avg+0x84,0],[stage+0xa1,1],[sub+0x5d9,1],[w,1]])b(p,v);
    let vector=0x790000;
    function node(p,parent,geometry,children=[],visible=1,draw=0) {
        d(p,PANEL);d(p+0x2c,parent);b(p+0x24,1);b(p+0x25,visible);
        geometry.forEach((v,i)=>d(p+0x68+4*i,v));
        d(p+0x34,vector);d(p+0x38,vector+4*children.length);
        children.forEach((v,i)=>d(vector+4*i,v)); vector+=0x100;
        d(p+0x140,draw);d(p+0x144,stage);
    }
    node(root,0,[0,0,640,480],[avgPanel]);
    node(avgPanel,root,[0,0,640,480],[stagePanel,time]);
    node(time,avgPanel,[501,5,125,30],[sep]);
    node(sep,time,[24,1,11,21]);
    node(stagePanel,avgPanel,[0,0,640,480],[rain,rain2,nested,center,right,left2,center2,right2]);
    node(nested,stagePanel,[20,0,400,480],[left]);
    node(rain,stagePanel,[0,0,640,480],[],1,0x42e340);
    node(rain2,stagePanel,[0,0,640,480],[],0,0x42e6b0);
    node(left,nested,[0,0,320,480],[],1,0x42d4a8);
    node(center,stagePanel,[160,0,320,480],[],1,0x42d550);
    node(right,stagePanel,[320,0,320,480],[],0,0x42d5f8);
    node(left2,stagePanel,[0,0,320,480],[],0,0x42e47c);
    node(center2,stagePanel,[160,0,320,480],[],0,0x42e538);
    node(right2,stagePanel,[320,0,320,480],[],0,0x42e5f4);
    for(let slot=0;slot<3;slot++) {
        const r=record(slot);
        d(r+4,body);d(r+0xc,12);d(r+0x10,2);d(r+0x14,eyeImage);d(r+0x18,mask);b(r+0x1c,1);
        d(r+0x20,slot===1?0:1013);d(r+0x24,1);
        d(r+0x28,9);d(r+0x2c,4);d(r+0x30,featherImage);d(r+0x34,0);b(r+0x38,0);
        d(r+0x3c,slot===1?3:7);d(r+0x40,1);
    }
    const mem={u8,u32},story=context.hySrStoryWaitProfile(mem),profile=context.hySrMotionProfile(mem,story);
    // Same callbacks the existing inline hook supplies; never a fabricated
    // report object or arbitrary previous/next sample accepted by the API.
    let lease=null;
    const cb={
        pump:{onEnter(c=ctx){lease=profile.beginPump(c);return lease;},
            onLeave(c=ctx){return JSON.parse(JSON.stringify(profile.closePump(lease,c)));}},
        avg:{onEnter(c=native()){return profile.enterUpdate(lease,c);},
            onLeave(c=ctx){return profile.leaveUpdate(lease,c);}}
    };
    function normalEffects(ticks=2) {
        const p=(u32(sub+0x5ec)+ticks)%30;d(sub+0x5ec,p);b(sep+0x25,+(p<15));
        const next=u32(w+0x10)+ticks;d(w+0x10,next>=2?0:next);
        for(let slot=0;slot<3;slot++){
            const r=record(slot),ec=u32(r+0x20),fc=(u32(r+0x3c)+1)%8;
            const nc=ec===0?1032:ec-1;d(r+0x20,nc);
            if(ec>1000&&ec<2000&&nc<=1014&&nc%2===0)d(r+0x24,[0,1,2,1,0,1,2,1][(nc%1000)/2]);
            d(r+0x3c,fc);if(fc%2===0)d(r+0x40,[0,1,2,1][fc/2]);
        }
    }
    function cycle(ticks=2,fn=normalEffects,after=()=>{}){
        assert.ok(cb.pump.onEnter());assert.equal(cb.avg.onEnter(native(ticks)),true);
        fn(ticks);assert.equal(cb.avg.onLeave(),true);after();return cb.pump.onLeave();
    }
    return {b,d,u8,u32,profile,cb,cycle,normalEffects};
}
const unknown={status:'unverified'},observed=(before,after,more={})=>({status:'observed',before,after,...more});
switch(process.argv[2]){
case 'wire_sample': {
    const h=fixture();h.b(left+0x25,0);
    console.log(JSON.stringify(h.cycle()));
    break;
}
case 'normal':{
    const h=fixture();assert.equal(h.profile.codeMatches(),true);
    const a=h.cycle();
    assert.deepEqual(a,{event:'hy.motion.update',generation:1,elapsed_ticks:2,
        clock:observed([14,1],[16,0]),rain:observed([1],[0],{regenerated:true}),
        actors:[{slot:0,eye:observed([1013,1],[1012,2]),feather:observed([7,1],[0,0])},
            {slot:1,eye:observed([0,1],[1032,1]),feather:observed([3,1],[4,2])},
            {slot:2,eye:unknown,feather:unknown}],paint:'unverified'});
    const b=h.cycle(1);assert.equal(b.generation,2);assert.equal(b.elapsed_ticks,1);
    assert.deepEqual(b.rain,observed([0],[1],{regenerated:false}));
    assert.deepEqual(b.actors[0].eye,observed([1012,2],[1011,2]));
    assert.deepEqual(b.actors[0].feather,observed([0,0],[1,0]));
    assert.equal(h.cb.pump.onLeave(),null);
    // Native 0xBBE is 3006, not the random lead-in 0xBC6 (3014).
    for (const [before,after,expectedFrame,observedFrame] of [
        [3073,3072,1,1],[3015,3014,1,1],[3009,3008,1,1],[3007,3006,1,1],
        [3005,3004,2,2],[3001,3000,0,0],[3000,90,1,1],[2000,3073,1,1],
        [3015,3014,1,2],[3005,3004,2,1]
    ]){
        const z=fixture();z.d(record(0)+0x20,before);
        const q=z.cycle(1,t=>{z.normalEffects(t);z.d(record(0)+0x20,after);z.d(record(0)+0x24,observedFrame);});
        assert.deepEqual(q.actors[0].eye,expectedFrame===observedFrame?
            observed([before,1],[after,expectedFrame]):unknown);
    }
    break;}
case 'independent':
    for(const [mutate,facet] of [
        [h=>h.b(0x5fd114,1),'stage'],[h=>h.b(stage+0xa1,2),'stage'],
        [h=>h.d(stage+0x880,1),'rain'],[h=>h.b(rain+0x25,0),'rain'],
        [h=>h.b(time+0x25,0),'clock'],[h=>h.b(sub+0x5d9,2),'clock'],
        [h=>h.d(sep+0x2c,stagePanel),'clock'],[h=>h.b(nested+0x25,0),'left'],
        [h=>h.d(left+0x144,sub),'left'],[h=>h.d(left+0x140,0x42d550),'left'],
        [h=>h.d(left+0x68,3900),'left'],[h=>h.d(record(0)+0xc,-1),'eye'],
        [h=>h.d(record(0)+0x14,0),'eye'],[h=>h.d(record(0)+0x18,0),'eye'],
        [h=>h.d(record(0)+0x28,-1),'feather'],[h=>h.d(record(0)+0x30,0),'feather']
    ]){
        const h=fixture();mutate(h);const a=h.cycle();
        if(facet==='stage'){
            assert.deepEqual(a.rain,unknown);assert.deepEqual(a.actors[0].eye,unknown);
            assert.deepEqual(a.actors[0].feather,unknown);assert.equal(a.clock.status,'observed');
        }else if(facet==='rain'||facet==='clock'){
            assert.deepEqual(a[facet],unknown);assert.equal(a.actors[0].eye.status,'observed');
            assert.equal(a[facet==='rain'?'clock':'rain'].status,'observed');
        }else{
            assert.equal(a.clock.status,'observed');assert.equal(a.rain.status,'observed');assert.equal(a.actors[1].eye.status,'observed');
            if(facet==='left'||facet==='eye')assert.deepEqual(a.actors[0].eye,unknown);
            else assert.equal(a.actors[0].eye.status,'observed');
            if(facet==='left'||facet==='feather')assert.deepEqual(a.actors[0].feather,unknown);
            else assert.equal(a.actors[0].feather.status,'observed');
        }
    }
    // Secondary renderer really selects bank zero, not a duplicate guessed actor.
    {
        const h=fixture();h.b(left+0x25,0);h.b(left2+0x25,1);h.b(rain+0x25,0);h.b(rain2+0x25,1);
        assert.equal(h.cycle().actors[0].eye.status,'observed');
        // Independently retained bank one stays unverified while the clock is live.
        h.d(stage+0x884,1);assert.deepEqual(h.cycle().actors[0].eye,unknown);
    }
    break;
case 'independent_stage_owner':
    // SubWin and Stage are independently scheduled by the same genuine
    // normal AVG callback. An untyped/absent stage is not evidence that
    // its effects are absent, nor a reason to discard a live clock.
    for(const mutate of [h=>h.d(avg+0x6c,0),h=>h.d(avg+0x6c,sub),
          h=>h.d(avg+0x6c,0x7f0000),h=>h.d(avg+0x6c,stage+1),h=>h.d(stage,0x5875ec)]){
        const h=fixture();mutate(h);
        const a=h.cycle(2,t=>{h.d(sub+0x5ec,16);h.b(sep+0x25,0);});
        assert.deepEqual(a.clock,observed([14,1],[16,0]));
        assert.deepEqual(a.rain,unknown);
        assert(a.actors.every(x=>x.eye.status==='unverified'&&x.feather.status==='unverified'));
    }
    for(const at of ['before_update','during_update','before_close']){
        const h=fixture();assert(h.cb.pump.onEnter());
        if(at==='before_update')h.d(avg+0x6c,sub);
        assert.equal(h.cb.avg.onEnter(),at!=='before_update');
        h.normalEffects();if(at==='during_update')h.d(avg+0x6c,sub);
        assert.equal(h.cb.avg.onLeave(),at==='before_close');
        if(at==='before_close')h.d(avg+0x6c,sub);
        assert.equal(h.cb.pump.onLeave(),null); // same field was replaced
    }
    break;
case 'callback':
    for(const change of [{receiver:sub},{caller:0x435a67},{thread:8},{elapsedTicks:0},{elapsedTicks:-1},{elapsedTicks:1.1}]){
        const h=fixture();assert.ok(h.cb.pump.onEnter());assert.equal(h.cb.avg.onEnter(native(2,change)),false);
        h.normalEffects();assert.equal(h.cb.avg.onLeave(),false);assert.equal(h.cb.pump.onLeave(),null);
    }
    for(const mutate of [h=>h.b(avg+0x55,2),h=>h.b(avg+0x83,1),h=>h.d(hyp+0x388,1),
        h=>h.b(owner+0x34,1),h=>h.d(owner+8,8),h=>h.d(0x587ab8,stage)]){
        const h=fixture();mutate(h);assert.equal(h.cb.pump.onEnter(),null);
    }
    {
        const h=fixture(true);assert.equal(h.profile.codeMatches(),false);assert.equal(h.cb.pump.onEnter(),null);
    }
    {
        const h=fixture();assert.ok(h.cb.pump.onEnter());assert.equal(h.cb.avg.onEnter(),true);
        h.normalEffects();assert.equal(h.cb.pump.onLeave(),null);assert.equal(h.cb.avg.onLeave(),false);
        assert.equal(h.cycle().generation,2); // do not hide the discarded pump
    }
    {
        const h=fixture();const old=h.cb.pump.onEnter();assert.ok(old);assert.equal(h.cb.pump.onEnter(),null);
        const fresh=h.cb.pump.onEnter();assert.ok(fresh);assert.notEqual(fresh,old);
        assert.equal(h.profile.enterUpdate(old,native()),false);assert.equal(h.cb.avg.onEnter(),true);
        h.normalEffects();assert.equal(h.cb.avg.onLeave(),true);assert.equal(h.profile.closePump(old,ctx),null);
        assert.equal(h.cb.pump.onLeave().generation,3);
    }
    {
        const h=fixture();assert.ok(h.cb.pump.onEnter());assert.equal(h.cb.avg.onEnter(),true);h.normalEffects();
        assert.equal(h.cb.avg.onEnter(),false);assert.equal(h.cb.avg.onLeave(),false);assert.equal(h.cb.pump.onLeave(),null);
    }
    {
        const h=fixture();assert.ok(h.cb.pump.onEnter());assert.equal(h.cb.avg.onEnter(),true);h.normalEffects();
        h.profile.invalidate();assert.equal(h.cb.avg.onLeave(),false);assert.equal(h.cb.pump.onLeave(),null);
    }
    break;
case 'clock_paint_scope': {
    const art=0x795000;
    for(const fault of ['none','bad_backing','small_backing','foreign_draw','nonleaf','clipped','torn_phase','torn_owner']){
        const h=fixture();
        h.d(sep+0x5c,art);h.b(art+0x34,1);h.d(art+0x38,11);h.d(art+0x3c,21);
        if(fault==='bad_backing')h.b(art+0x34,0);
        if(fault==='small_backing')h.d(art+0x38,10);
        if(fault==='foreign_draw')h.d(sep+0x140,0x42e340);
        if(fault==='nonleaf')h.d(sep+0x38,h.u32(sep+0x34)+4);
        if(fault==='clipped')h.d(sep+0x68,120);
        const token=h.cb.pump.onEnter();assert(token);
        assert.equal(h.profile.paintScope(token,ctx),null);
        assert.equal(h.cb.avg.onEnter(),true);h.normalEffects();assert.equal(h.cb.avg.onLeave(),true);
        if(fault==='torn_phase')h.d(sub+0x5ec,17);
        if(fault==='torn_owner')h.d(hyp+0x14c,127);
        const actual=h.profile.paintScope(token,ctx);
        if(fault==='none'){
            assert(actual);assert.equal(actual.panel,sep);
            assert.deepEqual(Array.from(actual.roi),[525,6,11,21]);assert.equal(actual.visible,false);
        } else assert.equal(actual,null,fault);
        h.cb.pump.onLeave();assert.equal(h.profile.paintScope(token,ctx),null);
    }
    break;}
case 'fresh':
    for(const mutate of [h=>h.d(SNAP+0xdac,118),h=>h.d(avg+0x6c,sub),
        h=>h.d(hyp+0x484,sub),h=>h.b(avg+0x81,1),h=>h.d(hyp+0x14c,126)]){
        const h=fixture();assert.ok(h.cb.pump.onEnter());assert.equal(h.cb.avg.onEnter(),true);h.normalEffects();
        assert.equal(h.cb.avg.onLeave(),true);mutate(h);assert.equal(h.cb.pump.onLeave(),null);
    }
    // A torn/currently changed effect is never a known absence or a pass;
    // independent domains remain observed through the same closed pulse.
    for(const [mutate,field] of [
        [h=>h.d(record(0)+0x24,2),'eye'], // use a different current value below
        [h=>h.d(record(0)+0x3c,5),'feather'],[h=>h.b(sep+0x25,1),'clock'],[h=>h.d(w+0x10,1),'rain']
    ]){
        const h=fixture();const a=h.cycle(2,h.normalEffects,()=>{
            mutate(h);if(field==='eye')h.d(record(0)+0x24,1);
        });
        if(field==='clock'||field==='rain') assert.deepEqual(a[field],unknown);
        else assert.deepEqual(a.actors[0][field],unknown);
        assert.equal(a.actors[1].feather.status,'observed');
    }
    {
        const h=fixture();const a=h.cycle(2,t=>{h.normalEffects(t);h.d(record(0)+0x3c,6);});
        assert.deepEqual(a.actors[0].feather,unknown);assert.equal(a.clock.status,'observed');
    }
    {
        const h=fixture();assert.ok(h.cb.pump.onEnter());assert.equal(h.cb.avg.onEnter(),true);h.normalEffects();
        h.d(record(0)+0x14,featherImage);assert.equal(h.cb.avg.onLeave(),true);
        const a=h.cb.pump.onLeave();assert.deepEqual(a.actors[0].eye,unknown);assert.equal(a.actors[0].feather.status,'observed');
    }
    break;
default:throw Error('unknown test');
}
"""


@unittest.skipUnless(shutil.which('node'), 'Node is unavailable')
class HyMotionProfileTests(unittest.TestCase):
    def check(self, name):
        subprocess.run(['node','-e',_NODE,str(_NATIVE),name],check=True,capture_output=True,text=True)

    def test_actual_callback_fields_and_distinct_tick_semantics(self):
        self.check('normal')

    def test_independent_visibility_draw_binding_and_retained_bank_refusals(self):
        self.check('independent')

    def test_independent_stage_type_never_masks_a_closed_clock_delivery(self):
        self.check('independent_stage_owner')

    def test_exact_pump_callback_lifetime_and_scope(self):
        self.check('callback')

    def test_actual_dynamic_clock_panel_scope_requires_closed_update_and_backing(self):
        self.check('clock_paint_scope')

    def test_torn_effect_state_and_stale_owner_refusals(self):
        self.check('fresh')
