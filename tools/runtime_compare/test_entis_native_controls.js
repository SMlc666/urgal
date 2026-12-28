// Asset-free Gum fixture exercising the production inline profile, not a
// simulated original run. Native addresses/objects below are generated.
'use strict';
const assert = require('node:assert/strict');
const fs = require('fs');
const vm = require('vm');
const path = require('path');
const crypto = require('node:crypto');

const B=0x400000, Q=0x100000, W=0x110000, S=W+0x118, PANEL=0x120000,
    A=0x130000, C=0x131000, CTX=0x140000, IMG=0x2000000, SP=0x160000,
    WRAP=0x170000, HWND=101, MUTEX=42, REC=0x180000, OUT=0x181000;
// Generated dispatcher targets, not claimed native RVA anchors.
const LOAD_ZERO_RVA=0x1d040, COMPARE_INT_RVA=0x1d240;
const aliases = {config:'ID_CONFIG',continue:'ID_CONTINUE',new_game:'ID_START'};
const asWord = n => {const b=Buffer.alloc(4); b.writeUInt32LE(n>>>0); return b;};
function fixture(opts={}) {
    let now=0;
    const action=opts.action??'config', button=action==='continue'?C:A,
          modalKind=opts.modalKind??(action==='continue'?'load':'config');
    const PATH_PANEL=0x121000;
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
            readFloat:()=>read(4).readFloatLE(),readS32:()=>read(4).readInt32LE(),readByteArray:read};
    }
    function wide(a,text,data) {
        const encoded=Buffer.from(text,'utf16le');
        word(a,0x529518);word(a+4,data);word(a+8,text.length);word(a+12,text.length+1);
        bytes(data,encoded);
    }
    function spriteID(a,text,data) {
        // Real EButton construction 4c6410 -> 4b80f0 -> 458490
        // initializes Sprite+0x12c as 529708, unlike lexical strings.
        wide(a,text,data);word(a,B+0x129708);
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
    if(opts.storyOutput) {
        vt(0x12c5a8,{0:0x83440,176:0x7f560,184:0x80fb0});
        vt(0x12c498);vt(0x12c434);
        vt(0x12d100,{16:0xb21f0});
        for(const [site,hex] of [[0x7f560,'6aff6839075000'],[0x80fb0,'83ec105355'],
            [0x83440,'568bf1e8f8b9ffff'],[0x8273b,'ff92b0000000'],
            [0xb21f0,'558bec6aff686d345000'],[0x8025d,'ff5210']])bytes(B+site,Buffer.from(hex,'hex'));
        if(opts.fontStages){
            vt(0x12d100,{16:0xb21f0,28:0xb3260});
            for(const [rva,hex] of [
                [0xb2346,'ff15a0905200'],[0xb234c,'8b4e04898548ffffff'],
                [0xb2360,'ff1584905200'],[0xb2366,'85c074098b9578feff'],
                [0xb2387,'8b45e08d0cc5000000'],[0xb2413,'3b45cc7e038945cc8b'],
                [0xb24c8,'8a464c84c075108b56'],[0xb24ed,'8b55ec84c08b462c89'],
                [0xb280d,'ff5650'],[0xb2810,'83f8ff0f8423010000'],
                [0xb295a,'ff5650'],[0xb295d,'83f8ff0f84a1010000'],
                [0xb3260,'568b710c576a008b7e'],[0xb2afe,'ff521c'],
                [0xb2bf7,'8b55c433ff575257e8']])bytes(B+rva,Buffer.from(hex,'hex'));
            if(opts.badFontStage)bytes(B+0xb280d,[0xcc]);
        }
    }
    word(B+0x12abbc+0x1c,B+0x46240);
    if(opts.filter) {
        word(B+0x129664+0x10,B+0x42c0);word(B+0x12b248+0x10,B+0x4c90);
        word(B+0x12b248+0x18,B+0x5a20);word(B+0x129eb0+7*4,B+0x1c5d0);
        word(B+0x129eb0+4*4,B+(opts.badCompareTable?0x1bf41:0x1bf40));
        word(B+0x129eb0+2*4,B+LOAD_ZERO_RVA);word(B+0x129eb0+14*4,B+(opts.badCompareDispatch?0x1d1000:COMPARE_INT_RVA));
        for(const [site,hex] of [[0x5be0,'568b742408578bf9'],[0x5c30,'538b5c24085657'],
            [0x5a20,'8b515833c0'],[0x5ca0,'538bd95533ed'],[0x46a20,'e8bbf1fbff'],
            [0x46bcf,'e80cf0fbff'],[0x46a31,'e8faf1fbff'],[0x46bef,'e83cf0fbff']])
            bytes(B+site,Buffer.from(hex,'hex'));
    }
    const EXIT=0x132000;
    for (const node of [Q,W,PANEL,A,C,EXIT]) zero(node,0x600);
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
    sprite(PANEL,opts.unknown?0x130000:0x12ad50,S,opts.story?[A,C,EXIT]:[A,C],{x:110,y:120,...opts.panel});
    if(opts.unknown) word(B+0x130000+0x10,0); // unknown facet, fail closed
    sprite(A,0x12daa8,PANEL,[],{x:20,y:40,enabled:opts.disabled?0:1,visible:opts.hidden?0:1,...opts.button});
    sprite(C,0x12daa8,PANEL,[],{x:20,y:80});
    if(opts.story) sprite(EXIT,0x12daa8,PANEL,[],{x:20,y:120});
    const rows=[[A,opts.story?aliases.new_game:aliases.config,20,40,80,60],
        [C,opts.duplicate?aliases.config:aliases.continue,20,80,80,100]];
    if(opts.story) rows.push([EXIT,'ID_EXITGAME',20,120,80,140]);
    rows.forEach(([n,id,l,t,r,b])=>{
            spriteID(n+0x12c,id,n+0x500);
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
    for(const end of [0x2702f,0x37622,0x33cba,0x14c9d])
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
    let titleIndex=2,modalIndex=3,modalTop=4,storyDepth=0,filterLexical=false,
        filterDistinct=false,filterStory=false,filterVK=0x1b;
    const queryDepth=()=>filterStory?26:9;
    const storyIndices=new Map();
    function scene(modal=false) {
        titleIndex=2;modalIndex=3;modalTop=4;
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
            const block=0x3a0000+index*0x1000;
            word(block,badType?0x529da0:0x52cc54);
            // Depths include equal adjacent native scope boundaries and
            // slots that are not typed return PCs.
            word(block+0x3c,wrongOrder?20:depth);
            wide(block+0x2c,wrongName?'UnexpectedFunction':'',block+0x100);
            word(FRAMES+index*4,duplicate&&previous?previous:block);
            previous=block;++index;
        }
        before.forEach(anonymous);
        modalIndex=index;word(FRAMES+index++*4,MODAL);
        after.forEach(anonymous);
        modalTop=index;word(FRAMES+index++*4,FRAME);
        for(const context of [CTX,ALT_CTX])word(context+0x64,index);
    }
    // Only generated VM method metadata. The current scenario/caller and
    // Hitret return are intentionally not the authored opening fixture.
    const STARTING=0x300000, LOOP=0x301000, STORY=0x302000, DEEP=0x303000,
        HIT=0x304000, WAIT=0x305000, STORY_WRAP=0x306000, WRONG_STARTING=0x307000;
    function frame(index, address, boundary, resume, name) {
        zero(address,0x100);word(address,0x52cc54);word(address+0x3c,boundary);
        wide(address+0x2c,name,address+0x100);
        word(FRAMES+index*4,address);
        const save=0x310000+index*0x100;
        word(VALUES+(boundary-1)*4,save);word(save,0x529da0);word(save+4,4);word(save+0x1c,resume);
    }
    if (opts.story && !opts.noStarting) {
        frame(1,STARTING,1,0x12345,'Starting');
        if(opts.titleLexical) {
            for(const [index,boundary] of [[2,1],[3,2],[5,3],[6,4]]) {
                const block=0x3b0000+index*0x1000;
                word(block,0x52cc54);wide(block+0x2c,'',block+0x100);
                word(block+0x3c,boundary);word(FRAMES+index*4,block);
            }
            titleIndex=4;word(FRAMES+4*4,TITLE);word(FRAMES+7*4,FRAME);
            for(const ctx of [CTX,ALT_CTX])word(ctx+0x64,8);
        }
    }
    function storyScene({badStarting=false,badLoop=false,badHit=false,badCall=false,
        badWait=false,badOrder=false,foreignMessage=false,hitReturn=0x71123,deep=true,
        lexical=false,badLexical=false}={}) {
        const start=badStarting?WRONG_STARTING:STARTING;
        const named=[[start,1,0x12345,'Starting'],[LOOP,3,badLoop?0x2525f:0x251eb,'ScenarioLoop'],
            [STORY,5,0x91ff,'sc_generated_nonopening']];
        if(deep)named.push([DEEP,7,0x63210,'helper_generated']);
        named.push([HIT,badOrder?5:9,hitReturn,'Hitret'],
            [WAIT,12,badWait?0x28346:0x28345,badHit?'Other::hitret':'AdvScreen::hitret'],
            [STORY_WRAP,24,0x14c9d,'GetCommand']);
        let index=1,prior=0;
        storyIndices.clear();
        for(const [address,boundary,resume,name] of named) {
            if(lexical&&prior)for(let i=0;i<2;++i) {
                const scope=0x3c0000+index*0x1000;
                word(scope,0x52cc54);wide(scope+0x2c,badLexical&&address===STORY_WRAP?'OtherNamedFrame':'',scope+0x100);
                word(scope+0x3c,prior);word(FRAMES+index++*4,scope);
            }
            storyIndices.set(name,index);
            frame(index++,address,boundary,resume,name);prior=boundary;
        }
        storyDepth=index;
        for (const context of [CTX,ALT_CTX]) {
            word(context+0x34,26);word(context+0x64,index);
        }
        const startCall=Buffer.from('0805010000000c0000005300630065006e006100720069006f004c006f006f007000','hex');
        bytes(IMG+0x251eb-startCall.length,startCall);
        const hitCall=Buffer.from('08050100000006000000480069007400720065007400','hex');
        bytes(IMG+hitReturn-hitCall.length,badCall?Buffer.alloc(hitCall.length):hitCall);
        const formal=0x320000, name=0x321000, adv=0x330000, message=0x331000,
            glyphs=0x332000, blink=0x333000, af=0x334000, bf=0x335000, mf=0x336000;
        word(WAIT+4,formal);word(WAIT+8,3);word(formal,name);wide(name,'this',name+0x100);
        function cls(addr,name,ary,fields) {
            word(addr,0x52cb58);word(addr+4,0);wide(addr+0x50,name,addr+0x100);
            word(addr+0x20,ary);word(addr+0x24,fields.length);
            fields.forEach((field,i)=>word(ary+i*4,field));
        }
        function field(addr,key,value) {wide(addr,key,addr+0x100);word(addr+0x10,value);}
        cls(adv,'AdvScreen',0x337000,[af]);cls(message,foreignMessage?'Other':'MessageFrame',0x338000,[bf,mf]);
        field(af,'msgFrame',message);field(bf,'isShowBlinkHit',blink);field(mf,'msprMess',glyphs);
        word(VALUES+12*4,adv);word(glyphs,0x52c5a8);word(glyphs+4,0);
        word(blink,0x529da0);word(blink+4,4);
        storyReveal(0,1,12);
    }
    function storyReveal(blink,revealed,total) {
        word(0x333000+0x1c,blink?0xffffffff:0);word(0x332000+0x738,total);word(0x332000+0x74c,revealed);
    }
    const MESSAGE_SPRITE=0x332000, CANVAS=MESSAGE_SPRITE+0x118, GLYPHS=0x342000,
        FIRST_GLYPH=0x343000, EMITTED_GLYPH=0x344000, GLYPH_IMAGE=0x345000, OUTPUT_FRAME=0x346000;
    function clearStoryOutput(destructor=false,sprite=MESSAGE_SPRITE) {
        const hook=destructor?0x83440:0x80fb0;
        if(hooks.has(hook))site(hook,{ecx:sprite},2);
    }
    // Before the idle poll, the native script is in a different wrapper
    // below the same persistent wait, and the prompt latch is not set.
    function fontProducer(kind) {
        const r=MESSAGE_SPRITE+0x6d0,v=0x34a000,other=0x34b000,ary=0x34c000;
        word(r,0x52d100);word(r+0xc,v);
        for(const node of [v,other]){
            word(node,kind==='badVector'?0x52d0ec:0x52d0e8);
            word(node+4,ary);word(node+8,kind==='oldEntries'?1:0);word(node+0xc,8);
        }
        const hook=0xb21f0;
        const call=hooks.has(hook)?enter(hook,{ecx:kind==='foreignRenderer'?r+4:r},[],
            B+(kind==='foreignCaller'?0x80265:0x80260),kind==='wrongThread'?3:2):null;
        if(kind==='wrongGeneration'){
            word(CTX+0x64,storyIndices.get('AdvScreen::hitret')+1);
            site(0xa31a0,{ecx:CTX+0x10},2);word(CTX+0x64,storyDepth);
        }
        if(kind==='replacedVector')word(r+0xc,other);
        let consumed=0;
        if(kind.startsWith('stages_'))consumed=fontStages(kind.slice(7),r,v);
        else word(v+8,kind==='empty'?0:2);
        if(kind==='badCapacity')word(v+0xc,1);
        if(call&&kind!=='unclosed')leave(hook,call,consumed);
        // The actual MessageSprite path drains the temporary vector
        // after converting it; no generated glyph payload is present.
        word(v+8,0);word(other+8,0);
    }
    function fontStages(kind,r,v) {
        // Only generated structural values and genuine API return categories.
        // No source sentence, codepoint, glyph or pixel is constructed.
        const frame=0x34d000, units=kind==='input_empty'?0:kind==='input_large'?4097:2;
        const blocked=['geometry_h','geometry_v','geometry_mismatch'].includes(kind);
        const vertical=kind==='geometry_v';
        word(r+4,kind==='dc_missing'?0:88);
        word(r+8,kind==='font_missing'?0:89);
        word(r+0x28,vertical?-20:0);
        word(r+0x2c,blocked&&!vertical?481:0);word(r+0x1c,480);
        word(r+0x30,16);word(r+0x4c,vertical?1:0);
        word(frame-0x20,units);
        const step=(site_,eax=0,extra={})=>{
            if(hooks.has(site_))site(site_,{esi:kind==='foreign_renderer'?r+4:r,
                ebp:frame,eax,...extra},kind==='foreign_thread'?3:2);
        };
        step(0xb234c,['dc_missing','select_failed','font_missing'].includes(kind)?0:90);
        step(0xb2366,kind==='metrics_failed'?0:1,kind==='bad_frame'?{ebp:frame+4}:{});
        step(0xb2387,units);
        const query=kind==='query_zero'?0:kind==='query_error'?0xffffffff:16;
        for(let i=0;i<(kind==='query_extra'?3:Math.min(units,2));++i)step(0xb2413,query);
        if(units&&kind!=='input_large'){
            step(0xb24c8);
            if(!blocked||kind==='geometry_mismatch'){
                if(kind!=='geometry_missing_body')step(0xb24ed);
                if(!['query_zero','query_error','geometry_missing_body'].includes(kind)){
                    for(let i=0;i<2;++i){
                        const mono=['mono_error','mono_zero'].includes(kind);
                        const success=['bitmap_success','append','append_open','append_bad'].includes(kind)||
                            kind==='mixed_bitmap'&&i===0;
                        if(!mono)step(0xb2810,success?16:0xffffffff);
                        if(!success&&kind!=='missing_mono')step(0xb295d,kind==='mono_zero'?0:0xffffffff);
                        if(['append','append_open','append_bad'].includes(kind)&&hooks.has(0xb3260)){
                            const append=enter(0xb3260,{ecx:r},[],B+0xb2b01,2);
                            if(kind==='append')word(v+8,i+1);
                            if(kind!=='append_open')leave(0xb3260,append);
                        }
                    }
                }
            }
        }
        if(kind!=='missing_cleanup')step(0xb2bf7);
        return blocked||kind==='input_empty'||kind==='input_large'?0:units;
    }
    function storyOutput(fault='',q=Q,producers=[]) {
        const total=fault==='zeroGlyphs'?0:2, before=fault==='onlyOldVisible'?1:0;
        const header=MESSAGE_SPRITE+0x7d8;
        const wrapper=storyIndices.get('GetCommand');
        frame(wrapper,OUTPUT_FRAME,24,0x14502,'MessageFrame::output');
        word(header,0x529518);
        word(header+4,before?0x347000:0);
        word(header+8,before?2:0);word(header+12,before?8:0);
        storyReveal(fault==='latchAtEntry',before,before);
        const output=0x7f560;
        const inv=fault!=='noOutput'&&hooks.has(output)?
            enter(output,{ecx:fault==='wrongReceiver'?0x349000:MESSAGE_SPRITE,
                edi:fault==='wrongContext'?ALT_CTX:CTX},[],B+(fault==='wrongCaller'?0x82740:0x82741),2):null;
        for(const producer of producers)fontProducer(producer);
        if(fault==='clearDuringOutput')clearStoryOutput();
        if(fault==='differentWait')frame(storyIndices.get('AdvScreen::hitret'),0x348000,12,0x28345,'AdvScreen::hitret');
        word(header+4,0x347000);word(header+8,fault==='noInputGrowth'?0:8);word(header+12,16);
        storyReveal(0,before,total);
        word(MESSAGE_SPRITE+0x730,0x52c664);word(MESSAGE_SPRITE+0x734,GLYPHS);
        word(MESSAGE_SPRITE+0x73c,fault==='badVector'?1:8);
        // Synthetic typed objects, not text or test bitmaps. Verify a
        // newly emitted glyph, not a previous page's visible remainder.
        sprite(CANVAS,0x12c498,q,[FIRST_GLYPH,EMITTED_GLYPH],{visible:fault==='hiddenCanvas'?0:1});
        sprite(FIRST_GLYPH,0x12c434,CANVAS,[],{visible:fault==='onlyOldVisible'?1:0});
        sprite(EMITTED_GLYPH,0x12c434,fault==='detachedGlyph'?0:CANVAS,[],
            {visible:fault==='hiddenGlyph'||fault==='onlyOldVisible'?0:1});
        word(CANVAS+0x48,0);word(FIRST_GLYPH+0x48,0);word(EMITTED_GLYPH+0x48,fault==='transparentGlyph'?256:0);
        word(GLYPHS,FIRST_GLYPH);word(GLYPHS+4,EMITTED_GLYPH);
        word(FIRST_GLYPH+0x14,GLYPH_IMAGE);word(EMITTED_GLYPH+0x14,GLYPH_IMAGE);
        word(GLYPH_IMAGE+0x18,fault==='emptyBitmap'?0:9);word(GLYPH_IMAGE+0x1c,10);
        if(inv&&fault!=='openOutput')leave(output,inv);
        // Restore the actual independently closing GetCommand callback.
        frame(wrapper,STORY_WRAP,24,0x14c9d,'GetCommand');
        if(fault==='differentWait')word(FRAMES+storyIndices.get('AdvScreen::hitret')*4,WAIT);
        storyReveal(1,total,total);
    }
    function hideStoryOutput(){word(EMITTED_GLYPH+0xc,0);}
    // Generated actual native filter objects and ordinary callback path.
    // No authored game input.xml is read by this fixture.
    const FILTER=0x380000, NF=FILTER+0x1c, RF=0x381000, BANK_ARRAY=0x382000,
          BANK=0x383000, MAP_ARRAY=0x384000, KEY_ROW=0x385000, DEST=0x386000,
          EVENT=0x387000, INPUT=0x388000, RET_INT=0x389000, INDEX=5, SLOT=BANK+INDEX*4;
    function nativeFilter({alias=false,duplicate=false,wrongKey=false,wrongOwner=false,noMap=false,
        otherThread=false,lexical=false,distinct=false,storyInput=false,key="escape",bothKeys=false,
        multipleSlots=false,nonEmptyKey=false,modifiedKey=false,
        deferred=false,mode=1,deferFault=''}={}) {
        filterLexical=lexical;filterDistinct=distinct;filterStory=storyInput;
        filterVK={escape:0x1b,enter:0x0d,space:0x20}[key]??parseInt(key.replace(/^vk_/,''),16);
        if(lexical&&!storyInput)lexicalModal([3,4,5],[6,6,7]);
        zero(FILTER,0x564);zero(RF,0x100);zero(BANK,0x90);
        word(FILTER,0x52b270);word(NF,0x52b248);word(NF+0x14,0x5296d8);
        word(NF+0x18,MAP_ARRAY);word(NF+0x1c,duplicate||alias||bothKeys||multipleSlots?2:1);word(NF+0x20,2);
        word(MAP_ARRAY,KEY_ROW);word(MAP_ARRAY+4,alias?DEST:bothKeys||multipleSlots?KEY_ROW+0x100:KEY_ROW);
        function row(ptr,type,dev,code,out) {word(ptr,type);word(ptr+4,dev);word(ptr+8,code);
            word(ptr+0xc,0x529708);word(ptr+0x14,0);word(ptr+0x1c,out);}
        row(KEY_ROW,0,0,wrongKey?0x10:modifiedKey?(0x2000|filterVK):filterVK,DEST);row(DEST,2,0,INDEX,0);
        if(nonEmptyKey)word(KEY_ROW+0x14,1);
        if(bothKeys)row(KEY_ROW+0x100,0,0,filterVK===0x0d?0x20:0x0d,DEST);
        if(multipleSlots){row(KEY_ROW+0x100,0,0,0x58,DEST+0x100);row(DEST+0x100,2,0,INDEX+1,0);}
        word(NF+0x2c,BANK_ARRAY);word(NF+0x30,1);word(BANK_ARRAY,BANK);
        const load=enter(0x5fc0,{ecx:NF});
        // Actual complete map only qualifies after its detached load
        // return, regardless of its own nested mutation. A concurrent
        // different-thread mutation invalidates that transaction.
        site(0x6f10,{ecx:NF},otherThread?2:1);
        leave(0x5fc0,load,noMap?1:0);
        const open=deferFault==='loadedOnly'?null:enter(0x509e0,{ecx:FILTER},[deferFault==='foreignContext'?ALT_CTX:CTX],0,2);
        word(FILTER+0x504,0x529c68);word(FILTER+0x508,1);word(FILTER+0x520,distinct?ALT_W:W);word(FILTER+0x55c,mode);
        if(deferred){
            assert.equal(distinct,true);
            zero(ALT_W,0x600);word(ALT_W,B+0x12ae60);
            word(ALT_W+0x588,deferFault==='foreignParked'?FILTER+4:FILTER);
            if(open)leave(0x509e0,open,deferFault==='failedOpen'?1:0);
            if(deferFault==='closeBeforeAttach')site(0x50b20,{ecx:FILTER});
            if(deferFault==='windowRecycled')site(0x46c10,{ecx:ALT_W});
            return;
        }
        word(NF+4,RF);word(RF,0x529664);word(RF+4,distinct?ALT_HWND:HWND);word(RF+8,wrongOwner?NF+4:NF);word((distinct?ALT_Q:Q)+0x170,RF);
        leave(0x509e0,open);
    }
    function completeDeferredFilter({mode=1,deferFault='',lateHwnd=false}={}) {
        word(RF,0x529664);word(RF+4,lateHwnd?0:ALT_HWND);word(ALT_Q+0x170,RF);
        if(mode===1)word(ALT_W+0x558,RF);
        const rva=mode===1?0x5be0:0x5c30,caller=mode===1?0x46bd4:0x46bf4,arg=mode===1?RF:ALT_Q;
        const attach=deferFault==='noAttach'||!hooks.has(rva)?null:
            enter(rva,{ecx:deferFault==='foreignFilter'?NF+4:NF},
                [deferFault==='foreignTarget'?arg+4:arg],
                B+(deferFault==='foreignCaller'?0x50aba:caller),2);
        if(deferFault==='mapRebuiltDuringAttach')site(0x6f10,{ecx:NF},2);
        if(deferFault==='foreignWindowOnReturn')word(FILTER+0x520,W);
        word(NF+4,RF);word(RF+8,deferFault==='brokenReciprocal'?NF+4:NF);
        if(mode===2){word(NF+8,ALT_Q);word(ALT_Q+0x1b4,deferFault==='brokenDirect'?NF+4:NF);}
        if(attach&&deferFault!=='openAttach')leave(rva,attach,deferFault==='failedAttach'?1:0);
        if(deferFault==='foreignWindowOnReturn')word(FILTER+0x520,ALT_W);
        if(deferFault!=='pendingNotConsumed')word(ALT_W+0x588,0);
        if(lateHwnd)word(RF+4,ALT_HWND);
        if(deferFault==='nativeDetached'&&hooks.has(0x5a20))site(0x5a20,{ecx:NF});
        if(deferFault==='lowerDetached'&&hooks.has(0x5ca0))site(0x5ca0,{ecx:NF});
    }
    function filterPc(name,resume) {
        // The actual Get/Flush method calls are technical generated
        // instruction shapes. Each test discovers the current return.
        const encoded=Buffer.from(name,'utf16le');
        const call=Buffer.concat([Buffer.from([8,2]),asWord(2),asWord(name.length),encoded]);
        bytes(IMG+resume-call.length,call);word(CTX+0xbc,resume);word(CTX+0x64,filterStory?storyDepth-1:modalTop);word(CTX+0x34,queryDepth());
    }
    function filterGet(count,{wrongIndex=false,wrongBranch=false,wrongValue=false,noPredicate=false,wrongOwner=false,
        retireAfterRead=false,foreignScope=false,otherSlot=false,otherResume=false,
        comparePositive=false,compareFault='',compareTruth=0xffffffff}={}) {
        const pc=otherSlot||otherResume?0x76643:0x76543;filterPc('GetJoyButtonPushed',pc);
        if(foreignScope&&filterStory) {
            const other=0x3e0000;word(other,0x52cc54);word(other+0x3c,25);
            wide(other+0x2c,'OtherNamedOverlay',other+0x100);
            word(FRAMES+(storyDepth-1)*4,other);word(CTX+0x64,storyDepth);
        }
        const callback=enter(0x51310,{ecx:wrongOwner?FILTER+4:FILTER},[CTX],0,2);
        const get=enter(0x7950,{ecx:NF},[wrongIndex||otherSlot?INDEX+1:INDEX,0],B+0x5136e,2);
        leave(0x7950,get,count);
        word(VALUES+queryDepth()*4,RET_INT);word(RET_INT,0x529da0);word(RET_INT+4,4);word(RET_INT+0x1c,count);word(CTX+0x34,queryDepth()+1);
        leave(0x51310,callback,0);
        if(retireAfterRead)site(0xa31a0,{ecx:CTX+0x10},2);
        if(!noPredicate){
            const cond=1,relative=17;
            let predicatePc=pc;
            if(comparePositive){
                const operand=compareFault==='nonzeroLiteral'?1:0,cmp=compareFault==='wrongOperator'?5:4;
                const zeroInt=RET_INT+0x40,resultInt=RET_INT+0x80;
                bytes(IMG+pc,Buffer.concat([Buffer.from([2,0,4]),asWord(operand),Buffer.from([14,cmp])]));
                word(CTX+0xbc,pc+1);
                const load=hooks.has(LOAD_ZERO_RVA)&&enter(LOAD_ZERO_RVA,{ecx:CTX},[],0,2);
                word(zeroInt,0x529da0);word(zeroInt+4,4);word(zeroInt+0x1c,compareFault==='wrongZeroValue'?2:operand);
                word(VALUES+(queryDepth()+1)*4,zeroInt);word(CTX+0x34,queryDepth()+2);word(CTX+0xbc,pc+7);
                if(load&&compareFault!=='openLoad')leave(LOAD_ZERO_RVA,load,compareFault==='failedLoad'?1:0);
                if(compareFault==='wrongGetterObject')word(VALUES+queryDepth()*4,zeroInt);
                word(CTX+0xbc,pc+8);
                const compared=hooks.has(COMPARE_INT_RVA)&&enter(COMPARE_INT_RVA,{ecx:CTX},[],0,compareFault==='foreignCompareThread'?1:2);
                word(resultInt,0x529da0);word(resultInt+4,4);word(resultInt+0x1c,(compareFault==='wrongResult'?(!count):count)?compareTruth:0);
                word(VALUES+queryDepth()*4,resultInt);word(CTX+0x34,queryDepth()+1);word(CTX+0xbc,pc+9);
                if(compared&&compareFault!=='openCompare')leave(COMPARE_INT_RVA,compared,compareFault==='failedCompare'?1:0);
                if(compareFault==='rewrittenResult')word(VALUES+queryDepth()*4,zeroInt);
                if(compareFault==='sameResultDifferentObject'){word(zeroInt+0x1c,count?compareTruth:0);word(VALUES+queryDepth()*4,zeroInt);}
                if(compareFault==='retiredCompare')site(0xa31a0,{ecx:CTX+0x10},2);
                predicatePc=pc+9;
            }
            bytes(IMG+predicatePc,Buffer.concat([Buffer.from([7,cond]),asWord(relative)]));word(CTX+0xbc,predicatePc+1);
            if(wrongValue)word(VALUES+queryDepth()*4,RET_INT+4);
            const branch=enter(0x1c5d0,{ecx:CTX},[],0,2);
            word(CTX+0x34,queryDepth());word(CTX+0xbc,predicatePc+6+(count?relative:0)+(wrongBranch?1:0));
            leave(0x1c5d0,branch,0);
        }
        if(foreignScope&&filterStory)word(FRAMES+(storyDepth-1)*4,STORY_WRAP);
    }
    function filterEvent(down,{wrongKey=false,otherPhysical=false,wrongReceiver=false,wrongTranslation=false,noWrite=false,noClose=false,afterTranslate=()=>{}}={}) {
        const vk=otherPhysical?0x20:wrongKey?(filterVK===0x1b?0x0d:0x1b):filterVK,msg=down?0x100:0x101;
        const wrapper=enter(0x42c0,{ecx:RF},[msg,vk,0]);
        word(EVENT,filterDistinct?ALT_HWND:HWND);word(EVENT+4,msg);word(EVENT+8,vk);
        const input=enter(0x4c90,{ecx:wrongReceiver?NF+4:NF},[EVENT]);
        word(INPUT,0);word(INPUT+4,0);word(INPUT+8,wrongTranslation?(0x2000|vk):vk);
        const call=enter(0x5710,{ecx:NF},[INPUT,down?1:0],B+0x4ebb);
        if(!noWrite)word(SLOT,down?0x80000001:(u32word(SLOT)&0x7fffffff));
        leave(0x5710,call,1);afterTranslate();if(!noClose)leave(0x4c90,input,1);leave(0x42c0,wrapper,0);
    }
    function u32word(a){return pointer(a).readU32();}
    function filterFlush({wrongSlot=false,noClear=false}={}) {
        filterPc('FlushJoyButtonPushed',0x76234);
        const callback=enter(0x513c0,{ecx:FILTER},[CTX],0,2);
        const clear=enter(0x7990,{ecx:NF},[0,wrongSlot?INDEX+1:INDEX],B+0x5141f,2);
        if(!noClear)word(SLOT,u32word(SLOT)&0x80000000);
        leave(0x7990,clear,1);word(RET_INT+0x1c,1);word(VALUES+queryDepth()*4,RET_INT);word(CTX+0x34,queryDepth()+1);
        leave(0x513c0,callback,0);
    }
    function afterFilterPoll(modal=true){
        if(modal&&filterLexical)lexicalModal([3,4,5],[6,6,7]);else scene(modal);
        word(CTX+0xbc,0x8b40);word(CTX+0x34,9);
        if(modal&&filterDistinct){poll(true,{q:ALT_Q,w:ALT_W});msg(0xf,undefined,undefined,undefined,0,{q:ALT_Q,wrap:ALT_WRAP,mutex:ALT_MUTEX});}
        else {poll();msg(0xf);}
    }
    function afterStoryPoll({distinct=filterDistinct,lock=true}={}) {
        word(CTX+0xbc,0x8b40);word(CTX+0x34,26);word(CTX+0x64,storyDepth);
        if(distinct) {
            poll(true,{q:ALT_Q,w:ALT_W});
            if(lock)msg(0xf,undefined,undefined,undefined,0,{q:ALT_Q,wrap:ALT_WRAP,mutex:ALT_MUTEX});
        } else {poll();if(lock)msg(0xf);}
    }
    function record(addr,full,notification=0,leaf=aliases[action],parameter=0) {
        zero(addr,0x2c);word(addr,B+0x12af20);
        wide(addr+4,leaf,addr+0x80);
        wide(addr+0x14,full,addr+0x100);
        word(addr+0x24,notification);word(addr+0x28,parameter);
    }
    record(REC,'ROOT/'+aliases[action],opts.notification??0);
    record(OUT,(opts.wrongFull?'OTHER/':'ROOT/')+aliases[action]);
    const scope={ptr:pointer,rpc:{},Date:{now:()=>now},
        Process:{platform:'windows',arch:'ia32',mainModule:{base:pointer(B),size:0x1d0000,path:'C:/fixture/yosuga.exe'},
            findRangeByAddress(p){const a=p.toUInt32();return a>=B+0x1000&&a<B+0x110000?
                {base:pointer(B+0x1000),size:0x10f000,protection:opts.badCompareRange?'rw-':'r-x'}:null;}},
        Interceptor:{attach(p,h){const a=p.toUInt32()-B;
            // The exact hosted #650 installer refused the old midpoint.
            // Do not let the synthetic Gum fixture silently accept it.
            if (a===0x46c7c || opts.attachFailure===a) throw Error('generated private exception text');
            hooks.set(a,h);return{detach:()=>hooks.delete(a)};},flush(){}}};
    if(opts.dynamicButtons)scope.Checksum={compute:(algorithm,buffer)=>crypto.createHash(algorithm).update(Buffer.from(buffer)).digest('hex')};
    vm.runInNewContext(fs.readFileSync(path.join(__dirname,'native','entis_yosuga_title.js'),'utf8')+'\n'+
        fs.readFileSync(path.join(__dirname,'native','entis_yosuga_controls.js'),'utf8'),scope);
    const rpc=scope.rpc.exports;
    if (opts.badVtable) word(B+0x12ac08+0xf4,0);
    if (opts.badRetireVtable) word(B+0x12ae60+0xb4,0);
    if (opts.badRetireEntry) bytes(B+0x46c10,[0xcc]);
    if(opts.pathButtons)bytes(B+0x5b580,Buffer.from('64a1000000006aff6856ed4f00','hex'));
    if(opts.badPathProducer)bytes(B+0x5b580,[0xcc]);
    const installResult=rpc.controlsinstall(opts.badPath?'c:/different.exe':'c:/fixture/yosuga.exe',!!opts.semanticGlyph,!!opts.pathButtons);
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
    // Native modal buttons with generated technical IDs and their actual
    // ordinary Win32/Sprite callback/command queue owners.
    const modalTarget=distinct=>distinct?{q:ALT_Q,wrap:ALT_WRAP,mutex:ALT_MUTEX}:{q:Q,wrap:WRAP,mutex:MUTEX};
    const modalPoll=(idle,distinct,options={})=>poll(idle,{q:distinct?ALT_Q:Q,w:distinct?ALT_W:W,...options});
    const parentID=node=>node===A?'PARENT_A':opts.sameParentPath?'PARENT_A':'PARENT_B';
    const attachedID=(node,leaf)=>['MODAL',parentID(node),leaf,leaf].join('\\');
    function modalButtons(ids,distinct=false) {
        const root=distinct?ALT_S:S,q=distinct?ALT_Q:Q;
        if(opts.pathButtons){
            zero(PATH_PANEL,0x600);
            sprite(root,0x12ad50,q,[PANEL,PATH_PANEL]);spriteID(root+0x12c,'MODAL',root+0x500);
            sprite(PANEL,0x12ad50,root,[A],{x:110,y:120});spriteID(PANEL+0x12c,parentID(A),PANEL+0x500);
            sprite(PATH_PANEL,0x12ad50,root,[C],{x:240,y:120});spriteID(PATH_PANEL+0x12c,parentID(C),PATH_PANEL+0x500);
            if(opts.badParentType)word(PANEL+0x12c,B+0x129518);
        }else{
            sprite(root,0x12ad50,q,[PANEL]);
            sprite(PANEL,0x12ad50,root,[A,C],{x:110,y:120});
        }
        for(const [n,i] of [[A,0],[C,1]]) {
            sprite(n,0x12daa8,opts.pathButtons&&n===C?PATH_PANEL:PANEL,[],{x:20,y:40+i*40});
            spriteID(n+0x12c,ids[i],n+0x500);
            if(i===0&&opts.wrongSpriteDescriptor)word(n+0x12c,B+opts.wrongSpriteDescriptor);
            word(n+0x20c,n+0x800);word(n+0x818,60);word(n+0x81c,20);
        }
    }
    function modalMove(node,offer,distinct=false,actualHit=true) {
        msg(0x200,offer.x,offer.y,()=>{
            const h=enter(0xc6920,{ecx:node});leave(0xc6920,h,actualHit?1:0);
            const move=enter(0xc6a30,{ecx:node});leave(0xc6a30,move);
        },0,modalTarget(distinct));
    }
    function modalDown(node,offer,distinct=false) {
        msg(0x201,offer.x,offer.y,()=>{
            const h=enter(0xc6920,{ecx:node});leave(0xc6920,h,1);
            const down=enter(0xc6b70,{ecx:node});
            word(node+0x238,6);leave(0xc6b70,down,1);
        },0,modalTarget(distinct));
    }
    function modalUp(node,offer,leaf,distinct=false,{parameter=0,notification=0,fault=''}={}) {
        const full=opts.pathButtons?attachedID(node,leaf):'MODAL/'+leaf+'/'+leaf, q=distinct?ALT_Q:Q;
        record(REC,full,notification,fault==='wrongLeaf'?'WRONG_CONTROL':leaf,parameter);
        record(OUT,fault==='wrongFull'?'OTHER/'+leaf:full,
            fault==='wrongNotification'?notification+1:notification,leaf,
            fault==='wrongParameter'?parameter+1:parameter);
        msg(0x202,offer.x,offer.y,()=>{
            const up=enter(0xc6c00,{ecx:node});
            word(node+0x238,parameter!==0?3:1);
            const producer=opts.pathButtons&&fault!=='noProducer'?enter(0x5b580,{ecx:q},[fault==='wrongSender'?(node===A?C:A):node]):null;
            word(q+0x1a8,1);site(0x5b718,{esi:REC,edi:q});
            if(producer&&fault!=='noProducerClose')leave(0x5b580,producer);
            if(fault!=='noReleaseClose')leave(0xc6c00,up,1);
        },0,modalTarget(distinct));
    }
    function afterModal(distinct=false,lock=true) {
        modalPoll(true,distinct);
        if(lock)msg(0xf,undefined,undefined,undefined,0,modalTarget(distinct));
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
    return {rpc,word,ready,move,down,up,accept,snap,msg,poll,scene,storyScene,storyReveal,
        modalButtons,modalMove,modalDown,modalUp,modalPoll,afterModal,
        changeModalParentID:value=>spriteID(PANEL+0x12c,value,PANEL+0x500),
        storyOutput,clearStoryOutput,hideStoryOutput,
        nativeFilter,completeDeferredFilter,filterGet,filterEvent,filterFlush,afterFilterPoll,afterStoryPoll,
        detachDeferredFilter:(direct)=>site(direct?0x5ca0:0x5a20,{ecx:NF}),
        mutateFilter:()=>site(0x6f10,{ecx:NF}),filterClose:()=>site(0x50b20,{ecx:FILTER}),
        openCallback,closeCallback,pollHelper,copyback,ALT_CTX,ALT_W,ALT_Q,ALT_HWND,
        newModalOwner:(keepWindow=false)=>{
            zero(ALT_Q,0x600);if(!keepWindow)zero(ALT_W,0x600);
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
        retireStoryFrame:(name)=>{
            word(CTX+0x64,storyIndices.get(name)+1);
            site(0xa31a0,{ecx:CTX+0x10},2);
        },
        retireScript:(which)=>{
            word(CTX+0x64,which==='title'?titleIndex+1:modalIndex+1);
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

// New Game is discovered from its actual generated EButton ID and
// dynamic native hit extent; Exit remains an unmapped eligible button.
{
    const f=fixture({story:true,action:'new_game'}),view=f.ready();
    assert.deepEqual(view.offers.map(o=>o.name),['continue','new_game']);
    assert.equal(view.coverage.unmapped_buttons,1);
    const refused=fixture({story:true,action:'new_game',noStarting:true}).ready();
    assert.deepEqual(refused.offers.map(o=>o.name),['continue']);
    assert.equal(refused.coverage.unmapped_buttons,2);
}
for (const deep of [false,true]) for (const retired of [false,true]) for (const lexical of [false,true]) {
    const f=fixture({story:true,action:'new_game',titleLexical:lexical}),gen=consumeTitle(f,'new_game');
    f.retireScript('title');
    if (retired) {f.retire();f.newModalOwner();}
    f.storyScene({deep,lexical,hitReturn:deep?0x71123:0x81234});
    const q=retired?f.ALT_Q:Q,w=retired?f.ALT_W:W;
    const locked=()=>retired?f.modalMessage():f.msg(0xf);
    f.poll(true,{q,w});locked();
    assert.equal(f.rpc.controlsresult(gen),'successor_story_unready');
    assert.equal(f.snap(),null);
    f.storyReveal(0,12,12);f.poll(true,{q,w});
    assert.equal(f.rpc.controlsresult(gen),'successor_story_unready');
    f.storyReveal(1,12,12);f.poll(true,{q,w});
    assert.equal(f.rpc.controlsresult(gen),'successor_poll_only');
    // Still requires a fresh successful mutex-locked empty native view.
    locked();
    assert.equal(f.rpc.controlsresult(gen),'accepted');
    assert.deepEqual(f.snap().state,{scene:'story_wait',modal_depth:0,modal_kind:'none'});
    assert.deepEqual(f.snap().offers,[]);
    assert.equal(f.rpc.controlsbegin(f.snap().generation,'advance',f.snap().hwnd),false);
}
for (const fault of ['badStarting','badLoop','badHit','badWait','badCall','badOrder','foreignMessage']) {
    const f=fixture({story:true,action:'new_game'}),gen=consumeTitle(f,'new_game');
    f.retireScript('title');f.storyScene({[fault]:true});f.poll();f.msg(0xf);
    f.storyReveal(1,12,12);f.poll();f.msg(0xf);
    assert.notEqual(f.rpc.controlsresult(gen),'accepted',fault);
    assert.equal(f.snap(),null,fault);
}
// A normal source-attested output may complete before the first empty
// native poll. No synthetic pending sample is inserted before it.
for(const lexical of [false,true])for(const distinct of [false,true]) {
    const f=fixture({story:true,storyOutput:true,action:'new_game',titleLexical:lexical}),gen=consumeTitle(f,'new_game');
    f.retireScript('title');f.storyScene({lexical,hitReturn:0x81234});
    if(distinct)f.newModalOwner();
    f.storyOutput('',distinct?f.ALT_Q:Q);
    f.afterStoryPoll({distinct,lock:false});
    assert.equal(f.rpc.controlsresult(gen),'successor_poll_only','closed fast native output');
    assert.equal(f.snap(),null);
    if(distinct)f.modalMessage();else f.msg(0xf);
    assert.equal(f.rpc.controlsresult(gen),'accepted');
    assert.deepEqual(f.snap().state,{scene:'story_wait',modal_depth:0,modal_kind:'none'});
}
for(const fault of ['noOutput','openOutput','zeroGlyphs','noInputGrowth','latchAtEntry','wrongCaller',
    'wrongContext','wrongReceiver','differentWait','badVector','hiddenCanvas','hiddenGlyph','transparentGlyph',
    'emptyBitmap','detachedGlyph','onlyOldVisible','clearDuringOutput','clearRecycled','destroyRecycled',
    'waitRecycled','clearAfterPoll','hideAfterPoll','installUnavailable']){
    const f=fixture({story:true,storyOutput:true,action:'new_game',
        attachFailure:fault==='installUnavailable'?0x83440:undefined}),gen=consumeTitle(f,'new_game');
    f.retireScript('title');f.storyScene();
    f.storyOutput(fault);
    if(fault==='clearRecycled'||fault==='destroyRecycled')f.clearStoryOutput(fault==='destroyRecycled');
    if(fault==='waitRecycled') {
        f.retireStoryFrame('AdvScreen::hitret');
        f.storyScene();f.storyReveal(1,2,2);
    }
    f.afterStoryPoll({lock:false});
    if(fault==='clearAfterPoll')f.clearStoryOutput();
    if(fault==='hideAfterPoll')f.hideStoryOutput();
    f.msg(0xf);
    assert.notEqual(f.rpc.controlsresult(gen),'accepted',fault);
    assert.equal(f.snap(),null,fault);
}
// The same ongoing action receipt can distinguish what native Story
// still lacks. None of these observations may produce an action trace.
for(const [fault,reason] of [
    ['zeroGlyphs','empty_after_output'],
    ['noOutput','ready_unwitnessed'],
    ['openOutput','ready_unwitnessed'],
    ['hiddenGlyph','glyph_visibility_unverified'],
    ['hiddenCanvas','glyph_visibility_unverified'],
    ['detachedGlyph','glyph_visibility_unverified'],
    ['onlyOldVisible','glyph_visibility_unverified'],
    ['installUnavailable','output_observer_unavailable']
]){
    const f=fixture({story:true,storyOutput:true,action:'new_game',
        attachFailure:fault==='installUnavailable'?0x83440:undefined}),gen=consumeTitle(f,'new_game');
    f.retireScript('title');f.storyScene();f.storyOutput(fault);f.afterStoryPoll();
    assert.equal(f.rpc.controlsresult(gen),'successor_story_'+reason,'qualified native Story failure stage');
    assert.equal(f.snap(),null);
}
for(const [units,reason] of [[null,'empty_latch'],[0,'empty_input'],[7,'empty_input_present']]) {
    const f=fixture({story:true,storyOutput:true,action:'new_game'}),gen=consumeTitle(f,'new_game');
    f.retireScript('title');f.storyScene();f.storyReveal(1,0,0);
    // Synthetic embedded descriptor only; do not construct any text.
    if(units!==null){
        f.word(0x332000+0x7d8,0x529518);f.word(0x332000+0x7dc,units?0x347000:0);
        f.word(0x332000+0x7e0,units);f.word(0x332000+0x7e4,units?16:0);
    }
    f.afterStoryPoll();
    assert.equal(f.rpc.controlsresult(gen),'successor_story_'+reason);
    assert.equal(f.snap(),null);
}
for(const invalidation of ['clear','destroy','reuseWait']){
    const f=fixture({story:true,storyOutput:true,action:'new_game'}),gen=consumeTitle(f,'new_game');
    f.retireScript('title');f.storyScene();f.storyOutput('zeroGlyphs');
    if(invalidation==='reuseWait'){f.retireStoryFrame('AdvScreen::hitret');f.storyScene();f.storyReveal(1,0,0);}
    else f.clearStoryOutput(invalidation==='destroy');
    // Even identical later numeric input cannot revive the retired
    // native output callback receipt.
    f.afterStoryPoll();
    assert.equal(f.rpc.controlsresult(gen),'successor_story_empty_input_present',invalidation);
    assert.equal(f.snap(),null);
}
for(const [producers,reason] of [
    [['empty'],'empty_font_layout'],[['positive'],'empty_after_font_glyphs'],
    [['empty','empty'],'empty_font_layout'],[['empty','positive'],'empty_after_font_glyphs'],
    [['positive','empty'],'empty_after_font_glyphs'],
    ...['foreignCaller','foreignRenderer','wrongThread','oldEntries','badVector','replacedVector',
        'badCapacity','unclosed'].map(kind=>[[kind],'empty_after_output']),
    [['empty','oldEntries'],'empty_after_output'],
    [['wrongGeneration'],'empty_input_present']
]){
    const f=fixture({story:true,storyOutput:true,action:'new_game'}),gen=consumeTitle(f,'new_game');
    f.retireScript('title');f.storyScene();f.storyOutput('zeroGlyphs',Q,producers);f.afterStoryPoll();
    assert.equal(f.rpc.controlsresult(gen),'successor_story_'+reason,'same-generation font producer closure');
    assert.equal(f.snap(),null);
}
for(const [producers,reason] of [
    [['input_empty'],'font_input_empty'],[['geometry_h'],'font_geometry_limit'],
    [['geometry_v'],'font_geometry_limit'],[['dc_missing'],'font_gdi_dc_unavailable'],
    [['font_missing'],'font_gdi_select_failed'],[['select_failed'],'font_gdi_select_failed'],
    [['metrics_failed'],'font_gdi_metrics_failed'],[['bitmap_error'],'font_bitmap_gdi_error'],
    [['mono_error'],'font_bitmap_gdi_error'],[['bitmap_success'],'font_bitmap_not_inserted'],
    [['mono_zero'],'font_bitmap_not_inserted'],[['query_zero'],'font_query_nonpositive'],
    [['query_error'],'font_query_nonpositive'],[['append'],'empty_after_font_glyphs'],
    [['bitmap_error','mono_error'],'font_bitmap_gdi_error'],
    [['bitmap_error','geometry_h'],'empty_font_layout'],
    ...['input_large','bad_frame','foreign_renderer','foreign_thread','query_extra','geometry_mismatch',
        'geometry_missing_body','mixed_bitmap','missing_mono','missing_cleanup','append_open',
        'append_bad'].map(kind=>[[kind],'empty_font_layout'])
]){
    const f=fixture({story:true,storyOutput:true,fontStages:true,action:'new_game'}),gen=consumeTitle(f,'new_game');
    f.retireScript('title');f.storyScene();f.storyOutput('zeroGlyphs',Q,producers.map(kind=>'stages_'+kind));
    f.afterStoryPoll();
    assert.equal(f.rpc.controlsresult(gen),'successor_story_'+reason,'closed same-producer native font stage: '+producers);
    assert.equal(f.snap(),null);
}
for(const opts of [{attachFailure:0xb2810},{badFontStage:true},{}])for(const visible of [false,true]){
    const f=fixture({story:true,storyOutput:true,fontStages:true,action:'new_game',...opts}),gen=consumeTitle(f,'new_game');
    f.retireScript('title');f.storyScene();
    f.storyOutput(visible?'':'zeroGlyphs',Q,['stages_missing_cleanup']);f.afterStoryPoll();
    assert.equal(f.rpc.controlsresult(gen),visible?'accepted':'successor_story_empty_font_layout');
    assert.equal(!!f.snap(),visible);
}
// Losing the optional producer hook, or receiving malformed secondary
// evidence, cannot veto an already qualified ordinary text submission.
for(const fail of [false,true])for(const empty of [false,true]){
    const f=fixture({story:true,storyOutput:true,action:'new_game',attachFailure:fail?0xb21f0:undefined}),gen=consumeTitle(f,'new_game');
    f.retireScript('title');f.storyScene();f.storyOutput(empty?'zeroGlyphs':'',Q,[fail?'positive':'badCapacity']);f.afterStoryPoll();
    assert.equal(f.rpc.controlsresult(gen),empty?'successor_story_empty_after_output':'accepted');
    assert.equal(!!f.snap(),!empty);
}
for(const fault of ['noTitleLeave','retiredStarting','retiredWait','badLexical']) {
    const f=fixture({story:true,action:'new_game',titleLexical:true}),gen=consumeTitle(f,'new_game');
    if(fault!=='noTitleLeave')f.retireScript('title');
    f.storyScene({lexical:true,badLexical:fault==='badLexical'});f.poll();f.msg(0xf);
    if(fault==='retiredStarting'||fault==='retiredWait') {
        f.retireStoryFrame(fault==='retiredStarting'?'Starting':'AdvScreen::hitret');
        f.storyScene({lexical:true});
    }
    f.storyReveal(1,12,12);f.poll();f.msg(0xf);
    assert.notEqual(f.rpc.controlsresult(gen),'accepted',fault);
    assert.equal(f.snap(),null,fault);
}
for (const fault of ['already_ready','empty','overshoot','regression','changed_total','early_latch','old_wait','busy','no_lock']) {
    const f=fixture({story:true,action:'new_game'}),gen=consumeTitle(f,'new_game');f.retireScript('title');f.storyScene();
    if (fault==='already_ready') f.storyReveal(1,12,12);
    if (fault==='empty') f.storyReveal(1,0,0);
    f.poll();f.msg(0xf);
    if (fault==='regression') f.storyReveal(0,0,12);
    else if (fault==='overshoot') f.storyReveal(1,13,12);
    else if (fault==='changed_total') f.storyReveal(0,2,13);
    else if (fault==='early_latch') f.storyReveal(1,2,12);
    else if (fault==='old_wait') f.storyScene({hitReturn:0x81234});
    else if (fault==='already_ready'||fault==='empty') { /* No pending sample. */ }
    else f.storyReveal(1,12,12);
    f.poll();
    if (fault==='busy') f.word(Q+0x1a8,1);
    f.msg(0xf,undefined,undefined,undefined,fault==='no_lock'?0xffffffff:0);
    assert.notEqual(f.rpc.controlsresult(gen),'accepted',fault);
    assert.equal(f.snap(),null,fault);
}
for (const fault of ['peek','noCopy','wrongFull']) {
    const f=fixture({story:true,action:'new_game',[fault]:true}),view=f.ready();
    assert.equal(f.rpc.controlsbegin(view.generation,'new_game',view.hwnd),true);
    f.move();assert.equal(f.rpc.controlspermit(view.generation,'hover'),true);
    f.down();assert.equal(f.rpc.controlspermit(view.generation,'held'),true);
    f.up();f.poll(false);f.retireScript('title');f.storyScene();f.poll();f.storyReveal(1,12,12);f.poll();f.msg(0xf);
    assert.notEqual(f.rpc.controlsresult(view.generation),'accepted',fault);
}
const commandDigest=value=>crypto.createHash('sha256').update(Buffer.from(value,'utf16le')).digest('hex');
const dynamicButton=value=>'b.'+commandDigest(value).slice(0,62);
function openedDynamicModal({action='config',distinct=false,ids=['ID_GENERATED_TOGGLE','ID_GENERATED_RADIO'],...opts}={}) {
    const f=fixture({action,dynamicButtons:true,...opts}),title=consumeTitle(f,action);
    f.scene(true);if(distinct)f.newModalOwner();
    f.modalButtons(ids,distinct);f.afterModal(distinct);
    assert.equal(f.rpc.controlsresult(title),'accepted');
    return f;
}
function pressDynamic(f,node,leaf,distinct=false,options={}) {
    const view=f.snap(),name=dynamicButton(leaf),offer=view.offers.find(o=>o.name===name);
    assert.ok(offer);
    assert.equal(f.rpc.controlsbegin(view.generation,name,view.hwnd),true);
    f.modalMove(node,offer,distinct);
    assert.equal(f.rpc.controlspermit(view.generation,'hover'),true);
    f.modalDown(node,offer,distinct);
    assert.equal(f.rpc.controlspermit(view.generation,'held'),true);
    f.modalUp(node,offer,leaf,distinct,options);
    return view.generation;
}
for(const action of ['config','continue'])for(const distinct of [false,true]) {
    const f=openedDynamicModal({action,distinct});
    const ids=['ID_GENERATED_TOGGLE','ID_GENERATED_RADIO'];
    assert.deepEqual(f.snap().offers.map(o=>o.name),ids.map(dynamicButton).sort());
    // Two different ordinary modal command receivers, not a per-scene table.
    for(const [node,leaf,notification,parameter] of [[A,ids[0],0,1],[C,ids[1],3,-7]]){
        const gen=pressDynamic(f,node,leaf,distinct,{notification,parameter});
        assert.equal(f.rpc.controlsresult(gen),'produced');
        f.modalPoll(false,distinct);assert.equal(f.rpc.controlsresult(gen),'consumed');
        assert.equal(f.rpc.controlscommand(gen,gen+1),null);
        f.afterModal(distinct,false);
        assert.equal(f.rpc.controlsresult(gen),'consumed');
        f.afterModal(distinct);
        assert.equal(f.rpc.controlsresult(gen),'accepted');
        const next=f.snap();
        assert.equal(next.state.scene,'front_modal');
        assert.notEqual(next.generation,gen);
        assert.deepEqual(JSON.parse(JSON.stringify(f.rpc.controlscommand(gen,next.generation))),{
            id_sha256:commandDigest(leaf),full_id_sha256:commandDigest('MODAL/'+leaf+'/'+leaf),
            notification,parameter});
        assert.equal(f.rpc.controlscommand(gen,next.generation+1),null);
    }
}
// The native Sprite descriptor is owned 129708. Lexical temporary
// 129518 and destructor/base 1294e8 must not become live offers.
for (const wrongSpriteDescriptor of [0x129518,0x1294e8]) {
    const f=openedDynamicModal({wrongSpriteDescriptor});
    const view=f.snap();
    assert.deepEqual(view.offers.map(o=>o.name),[dynamicButton('ID_GENERATED_RADIO')]);
    assert.equal(view.coverage.unmapped_buttons,1);
    assert.equal(f.rpc.controlsbegin(view.generation,dynamicButton('ID_GENERATED_TOGGLE'),view.hwnd),false);
}
// Two actual attached parent instances may independently expose the same
// raw sender leaf. The typed command is copied back from the true producer,
// not guessed from the selected hashed path. Actual duplicates still refuse.
const slotLeaf='ID_GENERATED_SLOT';
const slotPath=node=>['MODAL',node===A?'PARENT_A':'PARENT_B',slotLeaf,slotLeaf].join('\\');
function pressPath(f,node,distinct=false,fault='') {
    const view=f.snap(),name=dynamicButton(slotPath(node)),offer=view.offers.find(o=>o.name===name);
    assert.ok(offer,name);
    assert.equal(f.rpc.controlsbegin(view.generation,name,view.hwnd),true);
    f.modalMove(node,offer,distinct);
    assert.equal(f.rpc.controlspermit(view.generation,'hover'),true);
    f.modalDown(node,offer,distinct);
    assert.equal(f.rpc.controlspermit(view.generation,'held'),true);
    f.modalUp(node,offer,slotLeaf,distinct,{notification:3,parameter:7,fault});
    return view.generation;
}
fixture({pathButtons:true,badPathProducer:true,expectedRefusal:'module_sites'});
// #772: a unique independently discovered leaf must remain comparable
// across implementations even when their complete attached ancestry differs.
// The unmodified producer's full ID and source ownership are still required.
for(const semanticGlyph of [false,true])for(const distinct of [false,true]){
    const ids=[slotLeaf,'ID_GENERATED_OTHER'];
    const f=openedDynamicModal({ids,distinct,pathButtons:true,semanticGlyph});
    assert.deepEqual(f.snap().offers.map(o=>o.name),ids.map(dynamicButton).sort());
    const gen=pressDynamic(f,A,slotLeaf,distinct,{notification:3,parameter:7});
    f.modalPoll(false,distinct);f.afterModal(distinct);
    assert.equal(f.rpc.controlsresult(gen),'accepted');
    const next=f.snap();
    assert.deepEqual(JSON.parse(JSON.stringify(f.rpc.controlscommand(gen,next.generation))),{
        id_sha256:commandDigest(slotLeaf),full_id_sha256:commandDigest(slotPath(A)),
        control_sha256:commandDigest(slotLeaf),notification:3,parameter:7});
    // The same unique leaf changes its ancestry while the old lease is
    // current. A later observation must create a new lease, not bless it.
    f.changeModalParentID('PARENT_RENAMED');f.afterModal(distinct);
    assert.notEqual(f.snap().generation,next.generation);
    assert.equal(f.rpc.controlsbegin(next.generation,dynamicButton(slotLeaf),next.hwnd),false);
    // A second eligible sibling with that leaf, even without a valid click
    // point, cannot leave a silently ambiguous leaf action.
    const dup=openedDynamicModal({ids:[slotLeaf,slotLeaf],distinct,pathButtons:true,semanticGlyph});
    dup.word(C+0x818,0);dup.afterModal(distinct);
    assert.deepEqual(dup.snap().offers.map(o=>o.name),[dynamicButton(slotPath(A))]);
}

for(const semanticGlyph of [false,true])for(const distinct of [false,true]){
    const old=openedDynamicModal({ids:[slotLeaf,slotLeaf],distinct,semanticGlyph});
    assert.deepEqual(old.snap().offers,[]); // real old leaf ambiguity
    const f=openedDynamicModal({ids:[slotLeaf,slotLeaf],distinct,pathButtons:true,semanticGlyph});
    assert.deepEqual(f.snap().offers.map(o=>o.name),[dynamicButton(slotPath(A)),dynamicButton(slotPath(C))].sort());
    for(const node of [A,C]){
        const gen=pressPath(f,node,distinct);
        assert.equal(f.rpc.controlsresult(gen),'produced');
        f.modalPoll(false,distinct);assert.equal(f.rpc.controlsresult(gen),'consumed');
        f.afterModal(distinct);assert.equal(f.rpc.controlsresult(gen),'accepted');
        const next=f.snap();
        assert.deepEqual(JSON.parse(JSON.stringify(f.rpc.controlscommand(gen,next.generation))),{
            id_sha256:commandDigest(slotLeaf),full_id_sha256:commandDigest(slotPath(node)),
            control_sha256:commandDigest(slotPath(node)),notification:3,parameter:7});
    }
    const ambiguous=openedDynamicModal({ids:[slotLeaf,slotLeaf],distinct,pathButtons:true,semanticGlyph,sameParentPath:true});
    assert.deepEqual(ambiguous.snap().offers,[]);
    const foreign=openedDynamicModal({ids:[slotLeaf,slotLeaf],distinct,pathButtons:true,semanticGlyph,badParentType:true});
    assert.deepEqual(foreign.snap().offers.map(o=>o.name),[dynamicButton(slotPath(C))]);
    for(const fault of ['wrongSender','noProducer','noProducerClose','wrongFull','wrongLeaf']){
        const bad=openedDynamicModal({ids:[slotLeaf,slotLeaf],distinct,pathButtons:true,semanticGlyph});
        const gen=pressPath(bad,A,distinct,fault);
        if(bad.rpc.controlsresult(gen)!=='refused')bad.modalPoll(false,distinct);
        bad.afterModal(distinct);
        assert.notEqual(bad.rpc.controlsresult(gen),'accepted',fault);
        assert.equal(bad.rpc.controlscommand(gen,gen+1),null,fault);
    }
}
// One shared live modal can independently offer ordinary pointer controls
// and a real queried physical key. A closed button command does not destroy
// the retained Title ancestry or lend its receipt to the next key lease.
for(const distinct of [false,true]){
    const f=openedDynamicModal({filter:true,distinct}),leaf='ID_GENERATED_TOGGLE';
    f.nativeFilter({key:'vk_51',distinct});f.filterGet(0);f.afterFilterPoll();
    const initial=f.snap();
    assert.deepEqual(initial.offers.map(o=>o.name),[dynamicButton(leaf),
        dynamicButton('ID_GENERATED_RADIO'),'cancel_request'].sort());
    assert.equal(initial.offers.find(o=>o.name==='cancel_request').key,'vk_51');
    const gen=pressDynamic(f,A,leaf,distinct,{notification:3,parameter:1});
    f.modalPoll(false,distinct);f.filterGet(0);f.afterFilterPoll();
    assert.equal(f.rpc.controlsresult(gen),'accepted');
    const next=f.snap();
    assert.deepEqual(next.offers.map(o=>o.name),initial.offers.map(o=>o.name));
    assert.deepEqual(JSON.parse(JSON.stringify(f.rpc.controlscommand(gen,next.generation))),{
        id_sha256:commandDigest(leaf),full_id_sha256:commandDigest('MODAL/'+leaf+'/'+leaf),
        notification:3,parameter:1});
    assert.equal(f.rpc.controlsbegin(initial.generation,'cancel_request',next.hwnd),false);
    assert.equal(f.rpc.controlsbegin(next.generation,'cancel_request',next.hwnd),true);
    assert.equal(f.rpc.controlskeypermit(next.generation),true);
    f.filterEvent(true);f.filterEvent(false);f.filterGet(1);f.filterFlush();
    assert.equal(f.rpc.controlsresult(next.generation),'consumed');
    f.filterClose();f.retireScript('modal');
    // The generated modal shares Sprite storage with the title fixture.
    // Recreate the actual title parent/IDs on normal modal Leave.
    f.modalButtons([aliases.config,aliases.continue],false);
    f.afterFilterPoll(false);
    assert.equal(f.rpc.controlsresult(next.generation),'accepted');
    assert.deepEqual(f.snap().state,{scene:'title',modal_depth:0,modal_kind:'none'});
    assert.equal(f.rpc.controlscommand(gen,next.generation),null);
}
{
    const f=openedDynamicModal({ids:['DUPLICATE','DUPLICATE']});
    assert.deepEqual(f.snap().offers,[]);
    assert.equal(f.snap().coverage.unmapped_buttons,2);
}
for(const fault of ['wrongLeaf','wrongFull','wrongNotification','wrongParameter','noReleaseClose','noCopy','retire','retireTitle']) {
    const f=openedDynamicModal(),leaf='ID_GENERATED_TOGGLE';
    const gen=pressDynamic(f,A,leaf,false,{fault});
    if(fault==='retire')f.retireScript('modal');
    if(fault==='retireTitle')f.retireScript('title');
    f.modalPoll(false,false,{copy:fault!=='noCopy'});f.afterModal();
    assert.notEqual(f.rpc.controlsresult(gen),'accepted',fault);
    assert.equal(f.rpc.controlscommand(gen,gen+1),null);
}
{
    const f=openedDynamicModal(),leaf='ID_GENERATED_TOGGLE',gen=pressDynamic(f,A,leaf);
    f.modalPoll(false,false);
    // Actual old modal Leave, then the retained Title, not a guessed exit.
    f.retireScript('modal');f.scene(false);f.poll();f.msg(0xf);
    assert.equal(f.rpc.controlsresult(gen),'accepted');
    assert.deepEqual(f.snap().state,{scene:'title',modal_depth:0,modal_kind:'none'});
}
{
    const f=openedDynamicModal(),leaf='ID_GENERATED_TOGGLE',gen=pressDynamic(f,A,leaf);
    f.modalPoll(false,false);
    f.retireScript('modal');f.afterModal();
    // Recycled frame/root at identical addresses is not an accepted successor.
    assert.notEqual(f.rpc.controlsresult(gen),'accepted');
}
{
    const f=openedDynamicModal(),view=f.snap(),offer=view.offers.find(o=>o.name===dynamicButton('ID_GENERATED_TOGGLE'));
    assert.equal(f.rpc.controlsbegin(view.generation,offer.name,view.hwnd),true);
    f.modalMove(C,offer,false);
    assert.equal(f.rpc.controlspermit(view.generation,'hover'),false);
}
{
    const f=openedDynamicModal(),view=f.snap();
    f.modalButtons(['CHANGED_CONTROL','OTHER_CONTROL']);f.mutate();f.afterModal();
    assert.equal(f.rpc.controlsbegin(view.generation,view.offers[0].name,view.hwnd),false);
}
function modalFilter(opts={}) {
    const action=opts.action??'config';
    const f=fixture({filter:true,action,badCompareDispatch:opts.badCompareDispatch,badCompareRange:opts.badCompareRange,badCompareTable:opts.badCompareTable,
        attachFailure:opts.deferInstallFailure?0x5ca0:opts.compareInstallFailure?COMPARE_INT_RVA:undefined});
    const gen=consumeTitle(f,action);
    if(opts.lexical)f.lexicalModal([3,4],[6,7]);else f.scene(true);
    if(opts.deferred)f.nativeFilter(opts); // The actual modal W does not yet own Q.
    if(opts.distinct){
        f.newModalOwner(opts.deferred);
        if(opts.deferred)f.completeDeferredFilter(opts);
        f.poll(true,{q:f.ALT_Q,w:f.ALT_W});f.modalMessage();
    }
    else {f.poll();f.msg(0xf);}
    assert.equal(f.rpc.controlsresult(gen),'accepted');
    if(!opts.deferred)f.nativeFilter(opts);
    f.filterGet(0,opts);
    if(opts.twoQueries)f.filterGet(0,{otherSlot:true});
    if(opts.twoCallers)f.filterGet(0,{otherResume:true});
    f.afterFilterPoll();return f;
}
for(const lexical of [false,true])for(const action of ['config','continue'])for(const distinct of [false,true]) {
    const f=modalFilter({lexical,action,distinct}),view=f.snap();
    assert.deepEqual(view.offers,[{name:'cancel_request',key:'escape'}]);
    assert.equal(f.rpc.controlsbegin(view.generation,'cancel_request',view.hwnd),true);
    assert.equal(f.rpc.controlskeypermit(view.generation),true);
    f.filterEvent(true);assert.equal(f.rpc.controlsresult(view.generation),'key_release_pending');
    f.filterEvent(false);assert.equal(f.rpc.controlsresult(view.generation),'key_predicate_pending');
    f.filterGet(1);assert.equal(f.rpc.controlsresult(view.generation),'key_flush_pending');
    f.filterFlush();assert.equal(f.rpc.controlsresult(view.generation),'consumed');
    // Typed predicate and actual count flush do not predict the successor.
    f.afterFilterPoll();assert.notEqual(f.rpc.controlsresult(view.generation),'accepted');
    f.filterClose();f.retireScript('modal');f.afterFilterPoll(false);
    assert.equal(f.rpc.controlsresult(view.generation),'accepted');
    assert.deepEqual(f.snap().state,{scene:'title',modal_depth:0,modal_kind:'none'});
}
for(const fault of ['alias','duplicate','wrongKey','wrongOwner','noMap','otherThread','wrongIndex','wrongBranch','wrongValue','noPredicate']){
    const f=modalFilter({[fault]:true});assert.deepEqual(f.snap().offers,[],fault);
}
for(const action of ['config','continue'])for(const mode of [1,2])for(const lateHwnd of [false,true]) {
    const f=modalFilter({action,mode,lateHwnd,lexical:true,distinct:true,deferred:true}),view=f.snap();
    assert.deepEqual(view.offers,[{name:'cancel_request',key:'escape'}],'closed native deferred attachment');
    assert.equal(f.rpc.controlsbegin(view.generation,'cancel_request',view.hwnd),true);
    assert.equal(f.rpc.controlskeypermit(view.generation),true);
    f.filterEvent(true);f.filterEvent(false);f.filterGet(1);f.filterFlush();
    assert.equal(f.rpc.controlsresult(view.generation),'consumed');
    f.filterClose();f.retireScript('modal');f.afterFilterPoll(false);
    assert.equal(f.rpc.controlsresult(view.generation),'accepted');
    assert.deepEqual(f.snap().state,{scene:'title',modal_depth:0,modal_kind:'none'});
}
for(const deferFault of ['loadedOnly','failedOpen','foreignContext','foreignParked','noAttach','foreignFilter',
    'foreignTarget','foreignCaller','openAttach','failedAttach','brokenReciprocal','brokenDirect',
    'mapRebuiltDuringAttach','foreignWindowOnReturn','pendingNotConsumed','closeBeforeAttach',
    'windowRecycled','nativeDetached','lowerDetached']){
    const f=modalFilter({lexical:true,distinct:true,deferred:true,mode:2,deferFault});
    assert.deepEqual(f.snap().offers,[],deferFault);
}
assert.deepEqual(modalFilter({distinct:true,deferred:true,noMap:true}).snap().offers,[]);
assert.deepEqual(modalFilter({distinct:true,deferred:true,deferInstallFailure:true}).snap().offers,[]);
assert.deepEqual(modalFilter({deferInstallFailure:true}).snap().offers,[{name:'cancel_request',key:'escape'}]);
for(const directDetach of [true,false]){
    const f=modalFilter({distinct:true,deferred:true,mode:2}),view=f.snap();
    f.detachDeferredFilter(directDetach);
    f.filterGet(0);f.afterFilterPoll();
    assert.deepEqual(f.snap().offers,[]);
    assert.equal(f.rpc.controlsbegin(view.generation,'cancel_request',view.hwnd),false);
}
{
    const f=modalFilter({lexical:true,retireAfterRead:true});
    assert.deepEqual(f.snap().offers,[]);
}
{
    const f=modalFilter({lexical:true}),view=f.snap();
    assert.equal(f.rpc.controlsbegin(view.generation,'cancel_request',view.hwnd),true);
    assert.equal(f.rpc.controlskeypermit(view.generation),true);
    f.filterEvent(true);f.filterEvent(false);
    f.filterGet(1,{retireAfterRead:true});f.filterFlush();f.retireScript('modal');f.afterFilterPoll(false);
    assert.notEqual(f.rpc.controlsresult(view.generation),'accepted');
}
{
    const f=modalFilter(), view=f.snap();f.mutateFilter();f.afterFilterPoll();
    assert.deepEqual(f.snap().offers,[]);assert.equal(f.rpc.controlsbegin(view.generation,'cancel_request',view.hwnd),false);
}
for(const fault of ['wrongKey','wrongReceiver','wrongTranslation','noWrite','noClose','noRelease','wrongBranch','wrongValue','noPredicate','wrongSlot','noClear','wrongTitle','retiredTitle','retiredTitleFrame','earlyModalLeave','noModalLeave']){
    const f=modalFilter(), view=f.snap();
    assert.equal(f.rpc.controlsbegin(view.generation,'cancel_request',view.hwnd),true);
    assert.equal(f.rpc.controlskeypermit(view.generation),true);
    f.filterEvent(true,{[fault]:true});
    if(fault==='earlyModalLeave')f.retireScript('modal');
    if(fault!=='noRelease')f.filterEvent(false);
    f.filterGet(1,{[fault]:true});f.filterFlush({[fault]:true});
    if(fault==='retiredTitle')f.retire();
    if(fault==='retiredTitleFrame')f.retireScript('title');
    if(fault!=='noModalLeave')f.retireScript('modal');
    f.afterFilterPoll(false);
    if(fault==='wrongTitle') {f.replaceTitle();f.poll();f.msg(0xf);}
    assert.notEqual(f.rpc.controlsresult(view.generation),'accepted',fault);
}
function currentStoryFilter({key='enter',lexical=false,distinct=false,fastOutput=false,...opts}={}) {
    const f=fixture({story:true,filter:true,storyOutput:fastOutput,action:'new_game',titleLexical:lexical}),gen=consumeTitle(f,'new_game');
    f.retireScript('title');f.storyScene({lexical});
    if(distinct)f.newModalOwner();
    if(fastOutput)f.storyOutput('',distinct?f.ALT_Q:Q);
    else {f.afterStoryPoll({distinct});f.storyReveal(1,12,12);}
    f.afterStoryPoll({distinct});
    assert.equal(f.rpc.controlsresult(gen),'accepted');
    f.nativeFilter({storyInput:true,key,lexical,distinct,...opts});
    f.filterGet(0,opts);f.afterStoryPoll();
    return f;
}
function beginAdvance(f,key='enter') {
    const view=f.snap();
    assert.deepEqual(view.offers,[{name:'advance',key}]);
    assert.equal(f.rpc.controlsbegin(view.generation,'advance',view.hwnd),true);
    assert.equal(f.rpc.controlskeypermit(view.generation),true);
    return view.generation;
}
function issueAdvance(f,gen,{wrongKey=false,noRelease=false,wrongBranch=false,noClear=false,retireAfterRead=false,omitFlush=false}={}) {
    f.filterEvent(true,{wrongKey});
    if(!noRelease)f.filterEvent(false);
    f.filterGet(1,{wrongBranch,retireAfterRead});
    if(!omitFlush)f.filterFlush({noClear});
}
// A proven empty native glyph vector does not establish visual readiness.
// Nevertheless a later independently closed ordinary key predicate can
// attest the real semantic Story wait, without claiming visible glyphs.
for(const pathButtons of [false,true])for(const [key,distinct] of [['enter',false],['space',true]]){
    const f=fixture({story:true,filter:true,storyOutput:true,semanticGlyph:true,pathButtons,action:'new_game'}),gen=consumeTitle(f,'new_game');
    f.retireScript('title');f.storyScene({lexical:true});if(distinct)f.newModalOwner();
    f.storyOutput('zeroGlyphs',distinct?f.ALT_Q:Q,['empty']);f.afterStoryPoll({distinct});
    assert.equal(f.rpc.controlsresult(gen),'successor_story_empty_font_layout');
    assert.equal(f.snap(),null,'empty output alone must not become a semantic offer');
    f.nativeFilter({storyInput:true,key,lexical:true,distinct});
    f.filterGet(0);f.afterStoryPoll({distinct});
    assert.equal(f.rpc.controlsresult(gen),'accepted','actual native wait and closed independent zero predicate');
    assert.deepEqual(f.snap().offers,[{name:'advance',key}]);
    assert.equal(f.snap().glyph_presence,'absent','no glyphs were created');
    const next=beginAdvance(f,key);issueAdvance(f,next);f.retireStoryFrame('AdvScreen::hitret');
    f.storyScene({lexical:true});f.storyOutput('zeroGlyphs',distinct?f.ALT_Q:Q,['empty']);
    f.afterStoryPoll({distinct});assert.notEqual(f.rpc.controlsresult(next),'accepted');
    f.filterGet(0);f.afterStoryPoll({distinct});
    assert.equal(f.rpc.controlsresult(next),'accepted','fresh ordinary wait following native positiven predicate, complete release and Leave');
    assert.deepEqual(f.snap().offers,[{name:'advance',key}]);
    assert.equal(f.snap().glyph_presence,'absent');
}
for(const fault of ['noMap','wrongBranch','foreignScope','clearAfterPoll','waitRecycled','wrongReceiver']){
    const f=fixture({story:true,filter:true,storyOutput:true,semanticGlyph:true,action:'new_game'}),gen=consumeTitle(f,'new_game');
    f.retireScript('title');f.storyScene({lexical:true});
    f.storyOutput(fault==='wrongReceiver'?'wrongReceiver':'zeroGlyphs',Q,['empty']);f.afterStoryPoll();
    if(fault==='clearAfterPoll')f.clearStoryOutput();
    if(fault==='waitRecycled'){f.retireStoryFrame('AdvScreen::hitret');f.storyScene({lexical:true});f.storyReveal(1,0,0);}
    f.nativeFilter({storyInput:true,lexical:true,[fault]:true});f.filterGet(0,{[fault]:true});f.afterStoryPoll();
    assert.notEqual(f.rpc.controlsresult(gen),'accepted',fault);assert.equal(f.snap(),null,fault);
}
for(const key of ['enter','space'])for(const lexical of [false,true])for(const distinct of [false,true]) {
    const f=currentStoryFilter({key,lexical,distinct});
    // Two ordinary edges on the same owned session. The actual Leave + a
    // fresh pending/ready native wait qualifies the next generation even
    // if frame allocation and callsite addresses are numerically reused.
    for(let step=0;step<2;++step){
        const gen=beginAdvance(f,key);issueAdvance(f,gen);
        assert.equal(f.rpc.controlsresult(gen),'key_wait_retire_pending');
        f.retireStoryFrame('AdvScreen::hitret');
        f.storyScene({lexical});f.afterStoryPoll();
        assert.equal(f.rpc.controlsresult(gen),'successor_story_unready');
        f.storyReveal(1,12,12);f.afterStoryPoll({distinct,lock:false});
        assert.equal(f.rpc.controlsresult(gen),'successor_poll_only');
        f.afterStoryPoll();
        assert.equal(f.rpc.controlsresult(gen),'accepted');
        assert.deepEqual(f.snap().state,{scene:'story_wait',modal_depth:0,modal_kind:'none'});
        assert.deepEqual(f.snap().offers,[]);
        f.filterGet(0);f.afterStoryPoll();
    }
}
// The fast output witness also follows ordinary Advance through two
// genuinely retired native waits, even with identical frame addresses.
for(const [key,distinct] of [['enter',false],['space',true]]) {
    const f=currentStoryFilter({key,distinct,lexical:true,fastOutput:true});
    for(let step=0;step<2;++step) {
        const gen=beginAdvance(f,key);issueAdvance(f,gen);
        f.retireStoryFrame('AdvScreen::hitret');f.storyScene({lexical:true});
        f.storyOutput('',distinct?f.ALT_Q:Q);
        f.afterStoryPoll({distinct,lock:false});
        assert.equal(f.rpc.controlsresult(gen),'successor_poll_only');
        f.afterStoryPoll({distinct});
        assert.equal(f.rpc.controlsresult(gen),'accepted');
        f.filterGet(0);f.afterStoryPoll({distinct});
        assert.deepEqual(f.snap().offers,[{name:'advance',key}]);
    }
}
{
    const f=currentStoryFilter({fastOutput:true}),gen=beginAdvance(f);issueAdvance(f,gen);
    f.storyScene();f.storyOutput();f.afterStoryPoll();
    assert.notEqual(f.rpc.controlsresult(gen),'accepted','cannot replace old wait without its native Leave');
}
for(const fault of ['wrongKey','alias','duplicate','noMap','wrongIndex','wrongBranch','noPredicate','retireAfterRead','foreignScope']) {
    const f=currentStoryFilter({lexical:true,[fault]:true});
    assert.deepEqual(f.snap().offers,[],fault);
}
// No physical key is implicitly an advance or cancel. A discovered
// ordinary mapping and the exact current getter/predicate establish a
// request; only the real positive consumption and successor accept it.
for(const key of ['vk_5a','vk_28','escape']){
    const f=currentStoryFilter({key,lexical:true}),gen=beginAdvance(f,key);
    issueAdvance(f,gen);
    assert.equal(f.rpc.controlsresult(gen),'key_wait_retire_pending');
    f.retireStoryFrame('AdvScreen::hitret');f.storyScene({lexical:true});
    f.afterStoryPoll();f.storyReveal(1,12,12);f.afterStoryPoll();
    assert.equal(f.rpc.controlsresult(gen),'accepted');
}
for(const action of ['config','continue'])for(const key of ['vk_51','vk_25','enter']) {
    const f=modalFilter({action,key,lexical:true}),view=f.snap();
    assert.deepEqual(view.offers,[{name:'cancel_request',key}]);
    assert.equal(f.rpc.controlsbegin(view.generation,'cancel_request',view.hwnd),true);
    assert.equal(f.rpc.controlskeypermit(view.generation),true);
    f.filterEvent(true);f.filterEvent(false);f.filterGet(1);f.filterFlush();
    f.afterFilterPoll();
    // A positive logical button doesn't itself prove modal navigation.
    assert.notEqual(f.rpc.controlsresult(view.generation),'accepted');
    f.filterClose();f.retireScript('modal');f.afterFilterPoll(false);
    assert.equal(f.rpc.controlsresult(view.generation),'accepted');
}
// Independently generated native callbacks express the source-documented
// ordinary count > 0 path, not an assumed true/false getter result. Every
// positive path still needs real physical release, flush and fresh wait.
for(const [key,distinct,compareTruth] of [['vk_51',false,0xffffffff],['space',true,1]]) {
    const f=fixture({story:true,filter:true,storyOutput:true,semanticGlyph:true,action:'new_game'}),gen=consumeTitle(f,'new_game');
    f.retireScript('title');f.storyScene({lexical:true});if(distinct)f.newModalOwner();
    f.storyOutput('zeroGlyphs',distinct?f.ALT_Q:Q,['empty']);f.afterStoryPoll({distinct});
    f.nativeFilter({storyInput:true,key,lexical:true,distinct});
    f.filterGet(0,{comparePositive:true});f.afterStoryPoll({distinct});
    assert.equal(f.rpc.controlsresult(gen),'accepted','closed native count > 0 conditional leases the independent semantic Story wait');
    assert.equal(f.snap().glyph_presence,'absent');
    const next=beginAdvance(f,key);f.filterEvent(true);f.filterEvent(false);
    f.filterGet(1,{comparePositive:true,compareTruth});f.filterFlush();f.retireStoryFrame('AdvScreen::hitret');
    f.storyScene({lexical:true});f.storyOutput('zeroGlyphs',distinct?f.ALT_Q:Q,['empty']);f.afterStoryPoll({distinct});
    f.filterGet(0,{comparePositive:true});f.afterStoryPoll({distinct});
    assert.equal(f.rpc.controlsresult(next),'accepted','fresh independent wait after actual positive comparison and flush');
    assert.deepEqual(f.snap().offers,[{name:'advance',key}]);
}
for(const fault of ['nonzeroLiteral','wrongOperator','wrongZeroValue','openLoad','failedLoad','wrongGetterObject',
    'foreignCompareThread','wrongResult','openCompare','failedCompare','rewrittenResult','sameResultDifferentObject','retiredCompare']){
    const f=modalFilter({comparePositive:true,compareFault:fault,lexical:true});
    assert.deepEqual(f.snap().offers,[],fault);
}
for(const fault of ['badCompareDispatch','badCompareRange','badCompareTable','compareInstallFailure']) {
    const f=modalFilter({comparePositive:true,[fault]:true});assert.deepEqual(f.snap().offers,[],fault);
    assert.deepEqual(modalFilter({[fault]:true}).snap().offers,[{name:'cancel_request',key:'escape'}],fault);
}
{
    const f=modalFilter({comparePositive:true,lexical:true}),view=f.snap();
    assert.deepEqual(view.offers,[{name:'cancel_request',key:'escape'}]);
    assert.equal(f.rpc.controlsbegin(view.generation,'cancel_request',view.hwnd),true);
    assert.equal(f.rpc.controlskeypermit(view.generation),true);
    f.filterEvent(true);f.filterEvent(false);f.filterGet(1,{comparePositive:true});f.filterFlush();
    f.filterClose();f.retireScript('modal');f.afterFilterPoll(false);
    assert.equal(f.rpc.controlsresult(view.generation),'accepted');
}
{
    const f=modalFilter({comparePositive:true}),view=f.snap();
    assert.equal(f.rpc.controlsbegin(view.generation,'cancel_request',view.hwnd),true);
    assert.equal(f.rpc.controlskeypermit(view.generation),true);
    f.filterEvent(true);f.filterEvent(false);f.filterGet(1);f.filterFlush(); // other predicate form
    f.filterClose();f.retireScript('modal');f.afterFilterPoll(false);
    assert.notEqual(f.rpc.controlsresult(view.generation),'accepted');
}
for(const fault of ['wrongResult','wrongOperator','nonzeroLiteral','openCompare','failedLoad','rewrittenResult','sameResultDifferentObject','retiredCompare']) {
    const f=modalFilter({comparePositive:true}),view=f.snap();
    assert.equal(f.rpc.controlsbegin(view.generation,'cancel_request',view.hwnd),true);
    assert.equal(f.rpc.controlskeypermit(view.generation),true);
    f.filterEvent(true);f.filterEvent(false);f.filterGet(1,{comparePositive:true,compareFault:fault});f.filterFlush();
    f.filterClose();f.retireScript('modal');f.afterFilterPoll(false);
    assert.notEqual(f.rpc.controlsresult(view.generation),'accepted',fault);
}
for(const opts of [{multipleSlots:true,twoQueries:true},{twoCallers:true},
    {nonEmptyKey:true},{modifiedKey:true},{key:'vk_5b'},{key:'vk_12'},{key:'vk_00'}]){
    const f=modalFilter({key:'vk_51',...opts});
    assert.deepEqual(f.snap().offers,[],JSON.stringify(opts));
}
{
    const f=modalFilter({key:'vk_51',noPredicate:true});
    assert.deepEqual(f.snap().offers,[]);
    f.filterGet(0);f.msg(0xf);
    // The fresh locked view alone cannot settle an open native query interval.
    assert.deepEqual(f.snap().offers,[]);
    f.afterFilterPoll();
    assert.deepEqual(f.snap().offers,[{name:'cancel_request',key:'vk_51'}]);
}
{
    const f=modalFilter({key:'vk_51',multipleSlots:true}),view=f.snap();
    assert.deepEqual(view.offers,[{name:'cancel_request',key:'vk_51'}]);
    f.filterGet(0);f.filterGet(0,{otherSlot:true});f.afterFilterPoll();
    assert.deepEqual(f.snap().offers,[]);
    assert.equal(f.rpc.controlsbegin(view.generation,'cancel_request',view.hwnd),false);
    // A subsequently closed single-query interval may qualify anew.
    f.filterGet(0,{otherSlot:true});f.afterFilterPoll();
    assert.deepEqual(f.snap().offers,[{name:'cancel_request',key:'vk_58'}]);
}
{
    const f=modalFilter({key:'vk_51',bothKeys:true}),view=f.snap();
    // Multiple physical aliases of the same exact direct logical query
    // are one request, deterministically choosing the smallest real VK.
    assert.deepEqual(view.offers,[{name:'cancel_request',key:'enter'}]);
    assert.equal(f.rpc.controlsbegin(view.generation,'cancel_request',view.hwnd),true);
    assert.equal(f.rpc.controlskeypermit(view.generation),true);
    f.filterEvent(true); // the alternative physical Q is *not* the lease
    assert.equal(f.rpc.controlsresult(view.generation),'refused');
}
for(const fault of ['noRelease','wrongKey','wrongBranch','noClear','omitFlush','retireAfterRead',
                    'noWaitLeave','alreadyReady','retireStarting','retireNextWait']) {
    const f=currentStoryFilter({lexical:true}),gen=beginAdvance(f);issueAdvance(f,gen,{[fault]:true});
    if(fault!=='noWaitLeave')f.retireStoryFrame('AdvScreen::hitret');
    f.storyScene({lexical:true});
    if(fault==='retireStarting'){f.retireStoryFrame('Starting');f.storyScene({lexical:true});}
    if(fault==='alreadyReady')f.storyReveal(1,12,12);
    f.afterStoryPoll();
    if(fault==='retireNextWait'){f.retireStoryFrame('AdvScreen::hitret');f.storyScene({lexical:true});}
    f.storyReveal(1,12,12);f.afterStoryPoll();
    assert.notEqual(f.rpc.controlsresult(gen),'accepted',fault);
}
// The native script thread may consume/flush and return before
// ordinary physical release. Preserve only the typed pending new wait;
// never grant acceptance before the same real held-bit release closes.
for(const up of [false,true]){
    const f=currentStoryFilter({lexical:true}),gen=beginAdvance(f);
    f.filterEvent(true,{afterTranslate:()=>{
        f.filterGet(1);f.filterFlush();f.retireStoryFrame('AdvScreen::hitret');
        f.storyScene({lexical:true});f.afterStoryPoll();
    }});
    f.storyReveal(1,12,12);f.afterStoryPoll();
    assert.equal(f.rpc.controlsresult(gen),'key_release_pending');
    if(up)f.filterEvent(false);
    assert.equal(f.rpc.controlsresult(gen),up?'accepted':'key_release_pending');
}
for(const up of [false,true]) {
    const f=modalFilter({lexical:true}),view=f.snap();
    assert.equal(f.rpc.controlsbegin(view.generation,'cancel_request',view.hwnd),true);
    assert.equal(f.rpc.controlskeypermit(view.generation),true);
    f.filterEvent(true,{afterTranslate:()=>{
        f.filterGet(1);f.filterFlush();f.retireScript('modal');f.afterFilterPoll(false);
    }});
    assert.equal(f.rpc.controlsresult(view.generation),'key_release_pending');
    if(up)f.filterEvent(false);
    assert.equal(f.rpc.controlsresult(view.generation),up?'accepted':'key_release_pending');
}
// A separate native successor owner is independently admitted only
// when the prior actual owner really retires; a recycled same pair is not.
for(const recycled of [false,true]){
    const f=currentStoryFilter({lexical:true}),gen=beginAdvance(f);
    issueAdvance(f,gen);f.retireStoryFrame('AdvScreen::hitret');f.retire();
    f.storyScene({lexical:true});
    if(!recycled)f.newModalOwner();
    f.afterStoryPoll({distinct:!recycled});f.storyReveal(1,12,12);f.afterStoryPoll({distinct:!recycled});
    assert.equal(f.rpc.controlsresult(gen)==='accepted',!recycled);
}
// Two real direct physical mappings can share one actual logical slot.
// The offered lease names the exact ordinary key selected, never an
// interchangeable synthetic alias or a different actual key event.
{
    const f=currentStoryFilter({bothKeys:true}),gen=beginAdvance(f);
    f.filterEvent(true,{otherPhysical:true});f.filterEvent(false);
    f.filterGet(1);f.filterFlush();f.retireStoryFrame('AdvScreen::hitret');
    f.storyScene();f.afterStoryPoll();f.storyReveal(1,12,12);f.afterStoryPoll();
    assert.notEqual(f.rpc.controlsresult(gen),'accepted');
}
// Refused optional keyboard capability leaves the existing proved native
// pointer branch intact with a deliberately incomplete catalog.
assert.equal(fixture({filter:true,attachFailure:0x51310}).accept(),'accepted');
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
