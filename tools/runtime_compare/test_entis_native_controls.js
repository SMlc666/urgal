// Asset-free Gum fixture exercising the production inline profile, not a
// simulated original run. Native addresses/objects below are generated.
'use strict';
const assert = require('node:assert/strict');
const fs = require('fs');
const vm = require('vm');
const path = require('path');

const B=0x400000, Q=0x100000, W=0x110000, S=W+0x118, PANEL=0x120000,
    A=0x130000, C=0x131000, CTX=0x140000, IMG=0x2000000, SP=0x160000,
    WRAP=0x170000, HWND=101, MUTEX=42, REC=0x180000, OUT=0x181000;
const aliases = {config:'ID_CONFIG',continue:'ID_CONTINUE'};
const asWord = n => {const b=Buffer.alloc(4); b.writeUInt32LE(n>>>0); return b;};
function fixture(opts={}) {
    let now=0;
    const action=opts.action??'config', button=action==='continue'?C:A,
          modalKind=opts.modalKind??(action==='continue'?'load':'config');
    const ALT_TITLE=0x14b000, ALT_CTX=0x14c000, ALT_W=0x1a0000,
          ALT_Q=0x1b0000, ALT_S=ALT_W+0x118, ALT_WRAP=0x1c0000,
          ALT_HWND=102, ALT_MUTEX=43;
    const mem=new Map(), hooks=new Map();
    const bytes=(a,b)=>Buffer.from(b).forEach((v,i)=>mem.set(a+i,v));
    const word=(a,n)=>bytes(a,asWord(n));
    const float=(a,n)=>{const b=Buffer.alloc(4);b.writeFloatLE(n);bytes(a,b);};
    const zero=(a,n)=>bytes(a,Buffer.alloc(n));
    function pointer(a) {
        const read=n=>Buffer.from(Array.from({length:n},(_,i)=>{
            if (!mem.has(a+i)) throw Error('unmapped fixture byte at '+(a+i).toString(16));
            return mem.get(a+i);
        }));
        return {toUInt32:()=>a>>>0,toInt32:()=>a|0,readU32:()=>read(4).readUInt32LE(),
            readFloat:()=>read(4).readFloatLE(),readByteArray:read};
    }
    function wide(a,text,data) {
        const encoded=Buffer.from(text,'utf16le');
        word(a,0x529518);word(a+4,data);word(a+8,text.length);word(a+12,text.length+1);
        bytes(data,encoded);
    }
    function vt(rva, extra={}) {
        for (const [slot,fn] of Object.entries({16:0xb4310,96:0x58780,232:0x59650,...extra}))
            word(B+rva+Number(slot),B+fn);
    }
    bytes(B+0x5bcc0,Buffer.from('518b4424108b54240c','hex'));
    bytes(B+0x1aa50,Buffer.from('8b456485c0760f','hex'));
    bytes(B+0x46c10,Buffer.from('53568bf133db','hex'));
    bytes(B+0xa31a0,Buffer.from('51568bf18b4654','hex'));
    word(B+0x12ae60+0xb4,B+0x46c10);
    vt(0x12ac08,{244:0x5c040});
    vt(0x12ad50);
    vt(0x12daa8,{112:0xc6920,132:0xc6b70,136:0xc6c00});
    word(B+0x12abbc+0x1c,B+0x46240);
    for (const node of [Q,W,PANEL,A,C]) zero(node,0x600);
    function sprite(n,v,parent,children,{visible=1,enabled=1,x=0,y=0,ox=0,oy=0,
                                          matrix=[1,0,0,1]}={}) {
        word(n,B+v);word(n+8,parent);word(n+0xc,visible);word(n+0x140,enabled);
        word(n+0x20,x);word(n+0x24,y);word(n+0x28,ox);word(n+0x2c,oy);
        matrix.forEach((v,i)=>float(n+0xa0+i*4,v));
        word(n+0xdc,children.length);
        const array=n+0x300;word(n+0xd8,array);
        children.forEach((child,i)=>{
            const entry=n+0x340+i*8;word(array+i*4,entry);word(entry,i);word(entry+4,child);
        });
    }
    sprite(Q,0x12ac08,0,[S],opts.root);
    word(Q+0x16c,B+0x12abbc);word(Q+0x1b8,W);word(Q+0x180,MUTEX);
    word(W,B+0x12ae60);word(W+0x55c,Q);
    sprite(S,0x12ad50,Q,[PANEL],opts.window);
    sprite(PANEL,opts.unknown?0x130000:0x12ad50,S,[A,C],{x:110,y:120,...opts.panel});
    if(opts.unknown) word(B+0x130000+0x10,0); // unknown facet, fail closed
    sprite(A,0x12daa8,PANEL,[],{x:20,y:40,enabled:opts.disabled?0:1,visible:opts.hidden?0:1,...opts.button});
    sprite(C,0x12daa8,PANEL,[],{x:20,y:80});
    [[A,aliases.config,20,40,80,60],[C,opts.duplicate?aliases.config:aliases.continue,20,80,80,100]]
        .forEach(([n,id,l,t,r,b])=>{
            wide(n+0x12c,id,n+0x500);
            // A cached rectangle may be unrelated to the chosen hit mask.
            word(n+0x54,l+(opts.badCachedRect?300:0));word(n+0x58,t);
            word(n+0x5c,r+(opts.badCachedRect?300:0));word(n+0x60,b);
            const address=n+0x800;
            word(n+0x20c,address);
            const size=n===A&&opts.imageSize?opts.imageSize:[r-l,b-t];
            word(address+0x18,size[0]);word(address+0x1c,size[1]);
            if (n===A&&opts.maskSize){
                word(n+0x228,address+0x100);
                word(address+0x118,opts.maskSize[0]);word(address+0x11c,opts.maskSize[1]);
            }
            if (n===A&&opts.noImage){word(n+0x20c,0);word(n+0x228,0);}
            if (n===A&&opts.fallback){
                word(n+0x20c,0);word(n+0x228,0);word(n+0x14,address);word(n+0x22c,3);
            }
        });
    word(WRAP+4,HWND);word(SP,MUTEX);
    const SCRIPT=0x141000, FRAMES=0x142000, VALUES=0x143000, TITLE=0x144000,
          MODAL=0x145000, FRAME=0x146000, SAVED1=0x147000, SAVED2=0x148000, SAVED3=0x149000;
    [CTX,ALT_CTX,SCRIPT,FRAMES,VALUES,TITLE,ALT_TITLE,MODAL,FRAME,SAVED1,SAVED2,SAVED3]
        .forEach(a=>zero(a,0x100));
    for (const context of [CTX,ALT_CTX]) {
        word(context,0x52a1c8);word(context+0x0c,SCRIPT);word(context+0xbc,0x8b40);
        word(context+0x30,VALUES);word(context+0x34,9);word(context+0x60,FRAMES);
    }
    word(SCRIPT+4,IMG);word(SCRIPT+8,0xc6eb1a);
    const get='47006500740043006f006d006d0061006e006400';
    bytes(IMG+0x8b22,Buffer.from('0802040000000a000000'+get,'hex'));
    for(const end of [0x2702f,0x37622,0x33cba])
        bytes(IMG+end-30,Buffer.from('0805020000000a000000'+get,'hex'));
    // Independently generated bytes for the already verified technical
    // Title-owned Load create/run signature; no original script asset.
    const create=Buffer.from('020004ffffffff08020200000006000000630072006500610074006500','hex');
    const run=Buffer.from('0201040a00000008020100000003000000720075006e00','hex');
    bytes(IMG+0x27167,create);bytes(IMG+0x27233-run.length,run);
    for(const [i,save,continuation] of [[2,SAVED1,0x25196],[5,SAVED2,0x2702f],[7,SAVED3,0x37622]]) {
        word(VALUES+i*4,save);word(save,0x529da0);word(save+4,4);word(save+0x1c,continuation);
    }
    [TITLE,ALT_TITLE,MODAL,FRAME].forEach(a=>word(a,0x52cc54));
    word(TITLE+0x3c,3);wide(TITLE+0x2c,'Title',0x14a000);
    word(ALT_TITLE+0x3c,3);wide(ALT_TITLE+0x2c,'Title',0x14b100);
    word(MODAL+0x3c,6);
    function scene(modal=false) {
        for (const context of [CTX,ALT_CTX]) word(context+0x64,modal?5:4);
        word(FRAMES+8,TITLE);word(FRAMES+12,modal?MODAL:FRAME);
        if(modal) word(FRAMES+16,FRAME);
        word(FRAME+0x3c,modal?8:6);
        word(SAVED2+0x1c,modal&&modalKind==='load'?0x27233:0x2702f);
        word(SAVED3+0x1c,modalKind==='load'?0x33cba:0x37622);
        wide(MODAL+0x2c,modalKind==='load'?'LoadSaveWindow::run':'ConfigWindow::run',0x14a100);
    }
    scene();
    function lexicalModal(before,after,{wrongName=false,duplicate=false,wrongOrder=false,badType=false}={}) {
        scene(true);
        let index=3, previous=null;
        function anonymous(depth) {
            const block=0x300000+index*0x1000;
            word(block,badType?0x529da0:0x52cc54);
            // Depths include equal adjacent native scope boundaries and
            // slots that are not typed return PCs.
            word(block+0x3c,wrongOrder?20:depth);
            wide(block+0x2c,wrongName?'UnexpectedFunction':'',block+0x100);
            word(FRAMES+index*4,duplicate&&previous?previous:block);
            previous=block;++index;
        }
        before.forEach(anonymous);
        word(FRAMES+index++*4,MODAL);
        after.forEach(anonymous);
        word(FRAMES+index++*4,FRAME);
        for(const context of [CTX,ALT_CTX])word(context+0x64,index);
    }
    function record(addr,full,notification=0) {
        zero(addr,0x2c);word(addr,B+0x12af20);
        wide(addr+4,aliases[action],addr+0x80);
        wide(addr+0x14,full,addr+0x100);
        word(addr+0x24,notification);word(addr+0x28,0);
    }
    record(REC,'ROOT/'+aliases[action],opts.notification??0);
    record(OUT,(opts.wrongFull?'OTHER/':'ROOT/')+aliases[action]);
    const scope={ptr:pointer,rpc:{},Date:{now:()=>now},
        Process:{platform:'windows',arch:'ia32',mainModule:{base:pointer(B),size:0x1d0000,path:'C:/fixture/yosuga.exe'}},
        Interceptor:{attach(p,h){const a=p.toUInt32()-B;
            // The exact hosted #650 installer refused the old midpoint.
            // Do not let the synthetic Gum fixture silently accept it.
            if (a===0x46c7c || opts.attachFailure===a) throw Error('generated private exception text');
            hooks.set(a,h);return{detach:()=>hooks.delete(a)};},flush(){}}};
    vm.runInNewContext(fs.readFileSync(path.join(__dirname,'native','entis_yosuga_title.js'),'utf8')+'\n'+
        fs.readFileSync(path.join(__dirname,'native','entis_yosuga_controls.js'),'utf8'),scope);
    const rpc=scope.rpc.exports;
    if (opts.badVtable) word(B+0x12ac08+0xf4,0);
    if (opts.badRetireVtable) word(B+0x12ae60+0xb4,0);
    if (opts.badRetireEntry) bytes(B+0x46c10,[0xcc]);
    const installResult=rpc.controlsinstall(opts.badPath?'c:/different.exe':'c:/fixture/yosuga.exe');
    if (opts.expectedRefusal) {
        assert.equal(installResult,'refused:'+opts.expectedRefusal);
        assert.equal(hooks.size,0);
        return {installResult};
    }
    assert.equal(installResult,'ready');
    const invocation=(regs={},caller=0,thread=1)=>({threadId:thread,returnAddress:pointer(caller),
        context:Object.fromEntries(Object.entries(regs).map(([k,v])=>[k,pointer(v)]))});
    function enter(rva,regs={},args=[],caller=0,thread=1) {
        const inv=invocation(regs,caller,thread);
        hooks.get(rva).onEnter.call(inv,args.map(pointer));return inv;
    }
    const leave=(rva,inv,value=0)=>hooks.get(rva).onLeave.call(inv,pointer(value));
    const site=(rva,regs={},thread=1)=>hooks.get(rva).call(invocation(regs,0,thread));
    const openCallback=(w=W,ctx=CTX)=>enter(0x484a0,{ecx:w},[ctx],0,2);
    const closeCallback=c=>leave(0x484a0,c);
    const copyback=(ctx=CTX)=>site(0x48663,{edi:ctx},2);
    function pollHelper(idle=true,{caller=0x48615,ctx=CTX,q=Q,copy=true,idlePop=false,beforeLeave=()=>{}}={}) {
        const p=enter(0x5bcc0,{ecx:q,edi:ctx},[OUT,0,opts.peek?0:(opts.consumeWord??1)],
            B+(opts.wrongCaller?0x48ff0:caller),2);
        if((!idle&&!opts.noPop)||idlePop) site(0x5bebb,{ebx:q},2);
        if(!idle) word(q+0x1a8,0);
        beforeLeave();
        leave(0x5bcc0,p,idle?4:0);
        if(!idle&&!opts.noCopy&&copy) copyback(ctx);
    }
    function poll(idle=true, options={}) {
        const c=openCallback(options.callbackW??options.w??W,options.callbackCtx??options.ctx??CTX);
        pollHelper(idle,options);closeCallback(c);
    }
    const [px,py]=opts.point??(action==='continue'?[160,210]:[160,170]);
    function msg(kind,x=px,y=py,body=()=>{},waitResult=opts.wait??0,target={q:Q,wrap:WRAP,mutex:MUTEX}) {
        const {q,wrap,mutex}=target;
        word(SP,mutex);
        const m=enter(0x5b050,{ecx:q+0x16c},[wrap,kind,0,(y<<16)|x]);
        const lock=enter(0x5c040,{ecx:q},[],B+0x5b0d8);
        site(0x5c071,{esi:q,esp:SP});site(0x5c077,{esi:q,eax:waitResult});
        leave(0x5c040,lock);
        site(0x5b0d8,{esi:q,ebx:q+0x16c,ebp:kind});
        body();leave(0x5b050,m);
    }
    function hit(success=true) {
        const h=enter(0xc6920,{ecx:button});leave(0xc6920,h,success?1:0);
    }
    function move(x=px,y=py) {
        msg(0x200,x,y,()=>{
            hit(!opts.noHit);const h=enter(0xc6a30,{ecx:button});leave(0xc6a30,h);
        });
    }
    function down(onEntry=()=>{},beforeReturn=()=>{}) {
        msg(0x201,px,py,()=>{
            const subject=opts.wrongDown?(button===A?C:A):button;
            hit();const h=enter(0xc6b70,{ecx:subject});
            onEntry();
            if (!opts.noHeldCommit) word(subject+0x238,6);
            beforeReturn();
            if (opts.wrongDownOwner) word(W+0x55c,0);
            if (opts.disabledDownReturn) word(subject+0x140,0);
            leave(0xc6b70,h,opts.downReturn??1);
        });
    }
    function up(onEntry=()=>{}) {
        if (opts.noUp) return;
        msg(0x202,px,py,()=>{
            const h=enter(0xc6c00,{ecx:button});
            onEntry();
            // Real ordinary release restores the prior state before
            // queueing the command; callbacks are tested with that sequence.
            word(button+0x238,1);
            if (!opts.noProduce) {
                word(Q+0x1a8,1);site(0x5b718,{esi:REC,edi:Q});
            }
            if (!opts.noReleaseClose) leave(0xc6c00,h,opts.upReturn??1);
        });
    }
    const snap=()=>JSON.parse(JSON.stringify(rpc.controlssnapshot()));
    function ready() {poll();msg(0xf);return snap();}
    function accept() {
        const before=ready();
        assert.ok(before);
        assert.equal(rpc.controlsbegin(before.generation,action,before.hwnd),true);
        move(); assert.equal(rpc.controlspermit(before.generation,'hover'),true);
        down(); assert.equal(rpc.controlspermit(before.generation,'held'),true);
        up(); poll(false); scene(true); poll(); msg(0xf);
        return rpc.controlsresult(before.generation);
    }
    return {rpc,word,ready,move,down,up,accept,snap,msg,poll,scene,
        openCallback,closeCallback,pollHelper,copyback,ALT_CTX,ALT_W,ALT_Q,ALT_HWND,
        newModalOwner:()=>{
            zero(ALT_Q,0x600);zero(ALT_W,0x600);
            sprite(ALT_Q,0x12ac08,0,[ALT_S]);sprite(ALT_S,0x12ad50,ALT_Q,[]);
            word(ALT_Q+0x16c,B+0x12abbc);word(ALT_Q+0x1b8,ALT_W);
            word(ALT_Q+0x180,ALT_MUTEX);word(ALT_W,B+0x12ae60);word(ALT_W+0x55c,ALT_Q);
            word(ALT_WRAP+4,ALT_HWND);
        },
        modalMessage:(wait=0)=>msg(0xf,undefined,undefined,undefined,wait,
            {q:ALT_Q,wrap:ALT_WRAP,mutex:ALT_MUTEX}),
        replaceTitle:()=>word(FRAMES+8,ALT_TITLE),
        lexicalModal,
        retireForeignScript:()=>site(0xa31a0,{ecx:0x170010},2),
        retireScript:(which)=>{
            word(CTX+0x64,which==='title'?3:4);
            site(0xa31a0,{ecx:CTX+0x10},2);
            // Simulate a subsequent allocation at the very same address.
            scene(true);
        },
        replaceWindow:()=>{
            zero(ALT_W,0x560);word(ALT_W,B+0x12ae60);word(ALT_W+0x55c,Q);
            word(Q+0x1b8,ALT_W);
        },
        advance:ms=>{now+=ms;}, mutate:()=>site(0xb6320,{ecx:PANEL}),
        retire:(w=W)=>site(0x46c10,{ecx:w,esi:Q}),
        // Retire while an idle typed poll is open, before its callback can
        // publish an obsolete owner. The caller's thread is still live.
        retireDuringPoll:()=>{
            const c=openCallback();
            const p=enter(0x5bcc0,{ecx:Q,edi:CTX},[OUT,0,1],B+0x48615,2);
            site(0x46c10,{ecx:W});
            leave(0x5bcc0,p,4);leave(0x484a0,c);
        },
        retireDuringCallback:()=>{
            const c=openCallback();
            const p=enter(0x5bcc0,{ecx:Q,edi:CTX},[OUT,0,1],B+0x48615,2);
            leave(0x5bcc0,p,4);
            site(0x46c10,{ecx:W});
            leave(0x484a0,c);
        }};
}
{
    const f=fixture(), ready=f.ready();
    assert.deepEqual(ready.offers,[{name:'config',x:160,y:170},{name:'continue',x:160,y:210}]);
    assert.deepEqual(ready.state,{scene:'title',modal_depth:0,modal_kind:'none'});
    assert.deepEqual(ready.coverage,{unmapped_buttons:0,unverified_subtrees:0,other_leaves:0});
    assert.equal(f.rpc.controlsbegin(ready.generation,'config',ready.hwnd),true);
    f.move();assert.equal(f.rpc.controlspermit(ready.generation,'hover'),true);
    f.down(()=>{
        assert.equal(f.rpc.controlsresult(ready.generation),'down_entered');
        assert.equal(f.rpc.controlspermit(ready.generation,'held'),false);
    },()=>{
        // Even seeing state six during the native call is not a closed hold.
        assert.equal(f.rpc.controlspermit(ready.generation,'held'),false);
    });
    assert.equal(f.rpc.controlsresult(ready.generation),'held');
    assert.equal(f.rpc.controlspermit(ready.generation,'held'),true);
    assert.equal(f.rpc.controlsresult(ready.generation),'release_allowed');
    f.up(()=>assert.equal(f.rpc.controlsresult(ready.generation),'release_open'));
    assert.equal(f.rpc.controlsresult(ready.generation),'produced');
    f.poll(false);
    assert.equal(f.rpc.controlsresult(ready.generation),'consumed');
    f.scene(true);f.poll();f.msg(0xf);
    assert.equal(f.rpc.controlsresult(ready.generation),'accepted');
    const settled=f.snap();
    assert.deepEqual(settled.state,{scene:'front_modal',modal_depth:1,modal_kind:'config'});
    assert.deepEqual(settled.offers,[]);
    assert.equal(f.rpc.controlsbegin(ready.generation,'config',ready.hwnd),false);
}
{
    // Independent hand-derived full affine chain: A image center (30,10)
    // -> A (60,44) -> rotated PANEL (73,175) -> W facet (78,185)
    // -> scaled Q (129,205). This is not a hard-coded game point.
    const opts={button:{ox:10,oy:2,matrix:[2,0,0,.5]},
                panel:{ox:5,oy:7,matrix:[0,1,-1,0]},
                window:{x:5,y:10},root:{x:12,y:20,matrix:[1.5,0,0,1]},
                badCachedRect:true,point:[129,205]};
    assert.deepEqual(fixture(opts).ready().offers,[
        {name:'config',x:129,y:205},{name:'continue',x:60,y:195}]);
    assert.equal(fixture(opts).accept(),'accepted');
}
{
    // Hit mask dimensions take priority over the ordinary image and the
    // irrelevant cached rectangle. The native fallback uses its own image.
    const opts={maskSize:[20,10],badCachedRect:true,point:[140,165]};
    assert.deepEqual(fixture(opts).ready().offers[0],{name:'config',x:140,y:165});
    assert.equal(fixture(opts).accept(),'accepted');
    assert.deepEqual(fixture({fallback:true}).ready().offers[0],{name:'config',x:160,y:170});
}
{
    // Native FISTP under the ordinary nearest/even mode: 31 * .5 = 15.5
    // rounds to 16; inverse recovers an interior pixel (32 of 62).
    const opts={button:{matrix:[.5,0,0,1]},imageSize:[62,20],point:[146,170]};
    assert.deepEqual(fixture(opts).ready().offers[0],{name:'config',x:146,y:170});
    assert.equal(fixture(opts).accept(),'accepted');
    const shear={button:{matrix:[1,.25,.5,1]},point:[165,178]};
    assert.deepEqual(fixture(shear).ready().offers[0],{name:'config',x:165,y:178});
    assert.equal(fixture(shear).accept(),'accepted');
    const tieEven={button:{matrix:[.5,0,0,1]},imageSize:[58,20],point:[144,170]};
    // 29 * .5 = 14.5 rounds down to even 14, unlike Math.round.
    assert.deepEqual(fixture(tieEven).ready().offers[0],{name:'config',x:144,y:170});
}
for(const opt of [
    {button:{matrix:[1,0,2,0]}}, {button:{matrix:[Infinity,0,0,1]}},
    {button:{matrix:[NaN,0,0,1]}}, {button:{x:900}}, {noImage:true},
    {imageSize:[0,20]}, {imageSize:[0xffffffff,20]},
    // Interior geometric center quantizes to an out-of-image integer.
    {button:{matrix:[.1,0,0,1],ox:5},imageSize:[1,20]},
]){
    const view=fixture(opt).ready();
    assert.deepEqual(view.offers.map(o=>o.name),['continue']);
    assert.equal(view.coverage.unmapped_buttons,1);
}
for(const consumeWord of [0xdeadbe01,0xdeadbe80,0xff000001])
    assert.equal(fixture({consumeWord}).accept(),'accepted');
for(const consumeWord of [0xdeadbe00,0xff000000])
    assert.notEqual(fixture({consumeWord}).accept(),'accepted');
for(const opt of [{disabled:true},{hidden:true}])
    assert.deepEqual(fixture(opt).ready().offers.map(o=>o.name),['continue']);
for(const opt of [{duplicate:true},{unknown:true}])
    assert.deepEqual(fixture(opt).ready()?.offers,[]);
assert.equal(fixture({duplicate:true}).ready().coverage.unmapped_buttons,2);
assert.equal(fixture({unknown:true}).ready().coverage.unverified_subtrees,1);
for(const opt of [{wait:0xffffffff},{wait:0x80},{wrongCaller:true}])
    assert.equal(fixture(opt).ready(),null);
for (const opt of [
    {noHeldCommit:true},{downReturn:0},{wrongDown:true},{wrongDownOwner:true},
    {disabledDownReturn:true}
]) {
    const f=fixture(opt),s=f.ready();
    assert.equal(f.rpc.controlsbegin(s.generation,'config',s.hwnd),true);
    f.move();assert.equal(f.rpc.controlspermit(s.generation,'hover'),true);
    f.down();
    assert.equal(f.rpc.controlsresult(s.generation),'refused');
    // A state write after the corresponding callback closed cannot
    // retroactively turn its refusal into held or allow the release.
    f.word(A+0x238,6);f.word(A+0x140,1);f.word(W+0x55c,Q);
    assert.equal(f.rpc.controlspermit(s.generation,'held'),false);
}
for (const [opt,expected] of [
    [{noUp:true},'release_allowed'],[{noReleaseClose:true},'release_open'],
    [{noProduce:true},'release_closed'],[{upReturn:0},'refused']
]) {
    const f=fixture(opt),s=f.ready();
    assert.equal(f.rpc.controlsbegin(s.generation,'config',s.hwnd),true);
    f.move();assert.equal(f.rpc.controlspermit(s.generation,'hover'),true);
    f.down();assert.equal(f.rpc.controlspermit(s.generation,'held'),true);
    f.up();
    assert.equal(f.rpc.controlsresult(s.generation),expected);
}
{
    const f=fixture(),s=f.ready();
    assert.equal(f.rpc.controlsbegin(s.generation,'config',s.hwnd),true);
    f.move();assert.equal(f.rpc.controlspermit(s.generation,'hover'),true);
    f.down();assert.equal(f.rpc.controlspermit(s.generation,'held'),true);
    // A host may have submitted cleanup UP after the original hold was
    // cancelled. The native release must still observe state six.
    f.word(A+0x238,1);f.up();
    assert.equal(f.rpc.controlsresult(s.generation),'refused');
}
for(const opt of [{peek:true},{noPop:true},{noCopy:true},{wrongFull:true},{notification:1}])
    assert.notEqual(fixture(opt).accept(),'accepted',JSON.stringify(opt));
{
    const f=fixture({noHit:true}), s=f.ready();
    assert.equal(f.rpc.controlsbegin(s.generation,'config',s.hwnd),true);
    f.move();assert.equal(f.rpc.controlspermit(s.generation,'hover'),false);
}
{
    const f=fixture(), s=f.ready();
    assert.equal(f.rpc.controlsbegin(s.generation,'config',s.hwnd),true);
    f.move(161,170);assert.equal(f.rpc.controlspermit(s.generation,'hover'),false);
}
{
    const f=fixture({wrongDown:true}), s=f.ready();
    assert.equal(f.rpc.controlsbegin(s.generation,'config',s.hwnd),true);
    f.move();assert.equal(f.rpc.controlspermit(s.generation,'hover'),true);
    f.down();assert.equal(f.rpc.controlspermit(s.generation,'held'),false);
}
{
    const f=fixture(), s=f.ready();f.mutate();
    assert.equal(f.rpc.controlsbegin(s.generation,'config',s.hwnd),false);
}
{
    const f=fixture(), s=f.ready();f.advance(1001);
    assert.equal(f.rpc.controlsbegin(s.generation,'config',s.hwnd),false);
}
{
    const f=fixture(), s=f.ready();
    // Unrelated Window retirement cannot expire a live original offer.
    f.retire(W+0x1000);
    assert.equal(f.snap().generation,s.generation);
    f.retire();
    assert.equal(f.snap(),null);
    assert.equal(f.rpc.controlsbegin(s.generation,'config',s.hwnd),false);
    // Q/W can retain their old numeric addresses after retiring. A locked
    // message alone cannot resurrect the old typed poll; only a fresh poll
    // re-establishes a new generation.
    f.msg(0xf);assert.equal(f.snap(),null);
    const fresh=f.ready();assert.ok(fresh);
    assert.notEqual(fresh.generation,s.generation);
    assert.equal(f.rpc.controlsbegin(s.generation,'config',s.hwnd),false);
    assert.equal(f.rpc.controlsbegin(fresh.generation,'config',fresh.hwnd),true);
}
{
    const f=fixture(),s=f.ready();
    assert.equal(f.rpc.controlsbegin(s.generation,'config',s.hwnd),true);
    f.move();assert.equal(f.rpc.controlspermit(s.generation,'hover'),true);
    f.retire();
    assert.equal(f.rpc.controlspermit(s.generation,'held'),false);
    assert.equal(f.rpc.controlsresult(s.generation),'refused');
}
for (const consumed of [false,true]) {
    const f=fixture(),s=f.ready();
    assert.equal(f.rpc.controlsbegin(s.generation,'config',s.hwnd),true);
    f.move();assert.equal(f.rpc.controlspermit(s.generation,'hover'),true);
    f.down();assert.equal(f.rpc.controlspermit(s.generation,'held'),true);
    f.up();
    if (consumed) f.poll(false);
    f.retire();
    f.scene(true);f.poll();f.msg(0xf);
    // Consumption remains proved after retirement, but this exact
    // Title-owned modal cannot reuse the retired owner's identity merely
    // because the same numeric addresses have been allocated again.
    assert.equal(f.rpc.controlsresult(s.generation),consumed?'successor_owner_retired':'refused');
}
function consumeTitle(f, action='continue', longOpen=false) {
    // The long native Window.GetCommand path can close idle helper waits
    // repeatedly while its outer callback is still open. Both initial
    // readiness and the actual consume use this same native call chain.
    const c=longOpen?f.openCallback():null;
    if (c) {f.pollHelper(true,{caller:0x485d5});f.msg(0xf);}
    const s=c?f.snap():f.ready();
    assert.ok(s);
    assert.equal(f.rpc.controlsbegin(s.generation,action,s.hwnd),true);
    f.move();assert.equal(f.rpc.controlspermit(s.generation,'hover'),true);
    f.down();assert.equal(f.rpc.controlspermit(s.generation,'held'),true);
    f.up();assert.equal(f.rpc.controlsresult(s.generation),'produced');
    if (c) {
        f.pollHelper(false,{caller:0x485d5,copy:false});
        assert.equal(f.rpc.controlsresult(s.generation),'produced');
        f.copyback();
        assert.equal(f.rpc.controlsresult(s.generation),'produced');
        f.closeCallback(c);
    } else f.poll(false);
    assert.equal(f.rpc.controlsresult(s.generation),'consumed');
    return s.generation;
}
{
    const f=fixture({action:'continue'}), gen=consumeTitle(f,'continue',true);
    f.scene(true);
    const c=f.openCallback();
    f.pollHelper(true,{caller:0x485d5});
    assert.equal(f.rpc.controlsresult(gen),'successor_poll_only');
    // The accepted Load modal is determined by independent actual typed
    // continuation and retained Title key, then the locked empty view.
    f.msg(0xf);
    assert.equal(f.rpc.controlsresult(gen),'accepted');
    assert.deepEqual(f.snap().state,{scene:'front_modal',modal_depth:1,modal_kind:'load'});
    f.advance(1001);f.closeCallback(c);f.msg(0xf);
    // Closing the long outer callback is NOT a new idle observation.
    assert.equal(f.snap(),null);
}
{
    const f=fixture({action:'continue'}),gen=consumeTitle(f);
    f.poll();f.msg(0xf);
    assert.equal(f.rpc.controlsresult(gen),'successor_title_poll');
    f.scene(true);f.poll();
    assert.equal(f.rpc.controlsresult(gen),'successor_poll_only');
    // No real WAIT_OBJECT_0 on this message, no view qualification.
    f.msg(0xf,undefined,undefined,undefined,0xffffffff);
    assert.equal(f.rpc.controlsresult(gen),'successor_poll_only');
    // The helper's old idle return cannot be revived by a later message.
    f.advance(1001);f.msg(0xf);
    assert.equal(f.rpc.controlsresult(gen),'consumed');
    f.poll();f.word(Q+0x1a8,1);f.msg(0xf);
    assert.equal(f.rpc.controlsresult(gen),'successor_queue_busy');
    f.word(Q+0x1a8,0);
    // Merely changing memory without a fresh locked observation is not
    // enough to establish the empty queue.
    assert.equal(f.rpc.controlsresult(gen),'successor_queue_busy');
    f.msg(0xf);assert.equal(f.rpc.controlsresult(gen),'accepted');
}
for (const how of ['title','ctx','window','retired','owner_changed_during_poll',
                   'wrong_parent_return','idle_pop']) {
    const f=fixture({action:'continue'}),gen=consumeTitle(f);f.scene(true);
    if (how==='title') f.replaceTitle(); // same class, fresh native identity
    if (how==='window') f.replaceWindow(); // same Q, different complete W
    if (how==='retired') f.retire(); // old numeric W/Q still in fixture
    if (how==='wrong_parent_return') f.word(0x148000+0x1c,0x27342);
    f.poll(true,{ctx:how==='ctx'?f.ALT_CTX:CTX,
                 w:how==='window'?f.ALT_W:W,idlePop:how==='idle_pop',
                 beforeLeave:how==='owner_changed_during_poll'?f.replaceWindow:()=>{}});
    f.msg(0xf);
    assert.notEqual(f.rpc.controlsresult(gen),'accepted',how);
    assert.equal(f.snap(),null,how);
}
for (const action of ['config','continue']) for (const retired of [false,true]) {
    const f=fixture({action}),gen=consumeTitle(f,action);
    if (retired) f.retire();
    f.scene(true);f.newModalOwner();
    const c=f.openCallback(f.ALT_W,CTX);
    f.pollHelper(true,{q:f.ALT_Q,caller:0x485d5});
    assert.equal(f.rpc.controlsresult(gen),'successor_poll_only');
    // A locked message from the old title's unrelated Q cannot qualify
    // the new native receiver, even if that same process remains live.
    f.msg(0xf);
    assert.equal(f.rpc.controlsresult(gen),'successor_poll_only');
    f.modalMessage();
    assert.equal(f.rpc.controlsresult(gen),'accepted');
    assert.deepEqual(f.snap().state,{scene:'front_modal',modal_depth:1,
                                    modal_kind:action==='continue'?'load':'config'});
    assert.equal(f.snap().hwnd,f.ALT_HWND);
    f.closeCallback(c);
}
for (const [fault,expected] of [
    ['wrong_callback_w','successor_callback_unverified'],
    ['wrong_callback_ctx','successor_callback_unverified'],
    ['other_script_ctx','consumed'],
    ['unrelated_title','successor_lineage_unverified'],
    ['wrong_modal_parent','successor_modal_frame_unverified'],
]) {
    const f=fixture({action:'continue'}),gen=consumeTitle(f);f.scene(true);f.newModalOwner();
    if(fault==='unrelated_title') f.replaceTitle();
    if(fault==='wrong_modal_parent') f.word(0x148000+0x1c,0x27342);
    f.poll(true,{q:f.ALT_Q,w:f.ALT_W,
        callbackW:fault==='wrong_callback_w'?W:f.ALT_W,
        callbackCtx:fault==='wrong_callback_ctx'?f.ALT_CTX:(fault==='other_script_ctx'?f.ALT_CTX:CTX),
        ctx:fault==='other_script_ctx'?f.ALT_CTX:CTX});
    f.modalMessage();
    assert.equal(f.rpc.controlsresult(gen),expected,fault);
    assert.equal(f.snap(),null,fault);
}
{
    const f=fixture({action:'continue'}),gen=consumeTitle(f);f.scene(true);f.newModalOwner();
    f.poll(true,{q:f.ALT_Q,w:f.ALT_W});
    assert.equal(f.rpc.controlsresult(gen),'successor_poll_only');
    // This exact independently admitted modal receiver retired before
    // its locked view. A newly recycled pair cannot resurrect it.
    f.retire(f.ALT_W);f.newModalOwner();
    f.poll(true,{q:f.ALT_Q,w:f.ALT_W});f.modalMessage();
    assert.equal(f.rpc.controlsresult(gen),'successor_owner_retired');
    assert.equal(f.snap(),null);
}
{
    const f=fixture({action:'continue'}),gen=consumeTitle(f);f.scene(true);f.newModalOwner();
    f.poll(true,{q:f.ALT_Q,w:f.ALT_W});
    // Even a valid old title W/Q cannot replace the modal owner already
    // bound by its closed typed poll.
    f.poll();f.msg(0xf);
    assert.notEqual(f.rpc.controlsresult(gen),'accepted');
    assert.equal(f.snap(),null);
}
// Original Cotopha Enter allocates every anonymous lexical scope. The
// port's logical stack collapsed these; the old adjacent-frame assumption
// rejects these real native shapes even when the accepted owners are exact.
for(const action of ['config','continue'])
for(const [before,after] of [[[3,4,4,5],[]],[[],[6,6,7]],[[3,5],[6,7]]]) {
    const f=fixture({action}),gen=consumeTitle(f,action);
    f.lexicalModal(before,after);f.newModalOwner();f.retireForeignScript();
    f.poll(true,{q:f.ALT_Q,w:f.ALT_W});
    assert.equal(f.rpc.controlsresult(gen),'successor_poll_only');
    f.modalMessage();
    assert.equal(f.rpc.controlsresult(gen),'accepted');
    assert.equal(f.snap().state.modal_kind,action==='config'?'config':'load');
}
for(const [fault,before,after] of [
    ['wrongName',[3],[6]],['duplicate',[3,4],[6]],['wrongOrder',[3],[6]],['badType',[],[6]],
]) {
    const f=fixture({action:'continue'}),gen=consumeTitle(f);
    f.lexicalModal(before,after,{[fault]:true});f.newModalOwner();
    f.poll(true,{q:f.ALT_Q,w:f.ALT_W});f.modalMessage();
    assert.notEqual(f.rpc.controlsresult(gen),'accepted',fault);
    assert.equal(f.snap(),null,fault);
}
for(const fault of ['title','modal']) {
    const f=fixture({action:'continue'}),gen=consumeTitle(f);
    f.scene(true);f.newModalOwner();
    if(fault==='modal')f.poll(true,{q:f.ALT_Q,w:f.ALT_W});
    f.retireScript(fault);f.lexicalModal([3,4],[6,7]);
    f.poll(true,{q:f.ALT_Q,w:f.ALT_W});f.modalMessage();
    assert.notEqual(f.rpc.controlsresult(gen),'accepted',fault);
    assert.equal(f.snap(),null,fault);
}
for (const when of ['retireDuringPoll','retireDuringCallback']) {
    const f=fixture();f.ready();f[when]();f.msg(0xf);
    assert.equal(f.snap(),null,when);
    assert.ok(f.ready());
}
for (const opts of [
    {badPath:true,expectedRefusal:'module'},
    {badVtable:true,expectedRefusal:'mutex_vtable'},
    {badRetireVtable:true,expectedRefusal:'owner_retire'},
    {badRetireEntry:true,expectedRefusal:'owner_retire'},
    {attachFailure:0x46c10,expectedRefusal:'owner_retire'},
    {attachFailure:0xa31a0,expectedRefusal:'frame_retire'},
    {attachFailure:0x5b050,expectedRefusal:'message'},
    {attachFailure:0x5c077,expectedRefusal:'wait_return'},
    {attachFailure:0x48663,expectedRefusal:'copyback'},
    {attachFailure:0xb6320,expectedRefusal:'tree_detach'},
]) assert.equal(fixture(opts).installResult,'refused:'+opts.expectedRefusal);
console.log('Entis native control live-tree/receipt generated checks passed');
