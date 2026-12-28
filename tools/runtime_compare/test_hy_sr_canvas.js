// Generated registers, pitch and frame markers. No game process or original bytes.
'use strict';
const {readFileSync} = require('node:fs');
const {join} = require('node:path');
const {test} = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const source = readFileSync(join(__dirname, 'native/hy_sr_canvas.js'), 'utf8');
const motionSource = readFileSync(join(__dirname, 'native/hy_sr_motion.js'), 'utf8');
const rhythmSource = readFileSync(join(__dirname, 'native/hy_sr_rhythm_view.js'), 'utf8');
const DRAW = 0x419eac, COPY = 0x4cd314, UNLOCK = 0x4abda8, HANDOFF = 0x4aea48;
const FORM = 0x1010000, DRIVER = 0x1011000, TARGET = 0x1012000, SCRATCH = 0x1013000;
const FP = 0x1014000, SP = FP - 0x300, RASTER = 0x2000000, VEC = 0x1020000;

function fixture({format = 1, bpp = 2, badSite = false, rowWitness = false, dynamic = null, clockWitness=false} = {}) {
    const hooks = new Map(), reads = [], rows = [], memory = new Map(), pitch = 640 * bpp + 16;
    const raster = new Uint8Array(pitch * 480), scratchRaster = new Uint8Array(pitch * 480), RASTER2=0x2100000;
    const byte = (p, v) => { memory.set(p, v & 255); };
    const word = (p, v) => { for (let i = 0; i < 4; i++) byte(p + i, v >> (8*i)); };
    const read = p => { assert(memory.has(p), 'unwritten cell ' + p); return memory.get(p); };
    const dword = p => read(p) | read(p+1)<<8 | read(p+2)<<16 | read(p+3)<<24;
    const ptr = p => ({
        toUInt32: () => p >>> 0, readU8: () => read(p), readU32: () => dword(p) >>> 0,
        readS32: () => dword(p),
        readByteArray(n) {
            if (p >= RASTER && p+n <= RASTER+raster.length) {
                assert.equal(read(TARGET+0x43), 1);
                assert.equal(dword(TARGET+0x44), 1);
                reads.push([p - RASTER, n]);
                return raster.slice(p - RASTER, p - RASTER + n).buffer;
            }
            if(clockWitness&&p>=RASTER2&&p+n<=RASTER2+scratchRaster.length) {
                assert.equal(read(SCRATCH+0x43),1);assert(dword(SCRATCH+0x44)>0);
                return scratchRaster.slice(p-RASTER2,p-RASTER2+n).buffer;
            }
            return Uint8Array.from({length:n}, (_, i) => read(p+i)).buffer;
        }
    });
    function enter(addr, ret, registers, threadId=9) {
        const cb = hooks.get(addr);
        const call = {threadId, returnAddress:ptr(ret),
            context:Object.fromEntries(Object.entries(registers).map(([k,v]) => [k,ptr(v)]))};
        if (typeof cb === 'function') { cb.call(call); return () => {}; }
        cb.onEnter.call(call);
        return (rv) => cb.onLeave?.call(call, ptr(rv));
    }
    for (const [at, code] of [
        [DRAW, [0x55,0x8b,0xec,0x81,0xc4,0x4c,0xfd,0xff,0xff]],
        [COPY, [0x55,0x8b,0xec,0x83,0xc4,0xb8,0x53,0x56,0x57]],
        [UNLOCK, [0x53,0x8b,0xd8,0x8a,0x43,0x34,0x84,0xc0]],
        [HANDOFF, [0x55,0x8b,0xec,0x83,0xc4,0xcc,0x53,0x56]],
        [0x41ab53, [0xff,0x52,0x4c]]
    ]) code.forEach((b,i) => byte(at+i,b));
    for (const [ret, at] of [[0x41ab10,COPY],[0x41aca4,HANDOFF],[0x4168f4,DRAW]]) {
        byte(ret-5, 0xe8); word(ret-4, at-ret);
    }
    if (badSite) byte(0x41ab55, 0x48);
    for (const [p,value] of [
        [0x5c2480+0x48,0x4abc88],[0x5c2480+0x4c,UNLOCK],
        [0x5dc740,0x58155c],[0x58155c,FORM],[FORM,0x58369c],
        [FORM+0x4d0,DRIVER],[FORM+0x31c,SCRATCH],
        [DRIVER,0x5c23fc],[DRIVER+0x24,FORM],[DRIVER+0x5c,TARGET],[DRIVER+0x58,TARGET],
        [TARGET,0x5c2480],[TARGET+0x38,640],[TARGET+0x3c,480],[TARGET+0x7c,0x1021000],
        [TARGET+0x48,RASTER],[TARGET+0x4c,pitch],[SCRATCH+0x38,640],[SCRATCH+0x3c,480],
        [FP-0x98,FORM],[FP-0x1c,VEC],[FP-0x18,VEC+16]
    ]) word(p, value);
    for (const [p, value] of [[0x57dd6b,1],[DRIVER+0x33,1],[DRIVER+0x48,1],[DRIVER+0x6c,0],
        [TARGET+0x34,1],[TARGET+0x40,bpp],[TARGET+0x41,format]]) byte(p,value);
    const context = { ptr,
        Interceptor: {attach(p, listeners) {
            hooks.set(p.toUInt32(), listeners);
            return {detach() { hooks.delete(p.toUInt32()); }};
        }, flush() { /* generated hook activation boundary */ }}
    };
    const make = vm.runInNewContext(source + '\nhySrCanvas', context);
    let t = 1e6;
    const stages = [];
    let witness = null, nativeScope = null, live = true;
    const U=0x1030000, CH=0x1040000, PF=0x1050000, SF=0x1060000, BF=0x1061000,
        P=0x1070000, STEM_SRC=0x1080000, LETTER_SRC=0x1090000, ROOT=0x1100000;
    const CLEAR=0x441661, INC=0x441792, COMPOSE=0x4db194, STAFF=0x43f17c, STEM=0x4ccb54, LETTER=0x4cc9a8;
    const expected = [268,361,295,427]; // independent generated slot / sheet geometry
    if(rowWitness) {
        // Source guard bytes are the documented executable instruction
        // boundaries; all heap objects, list rows, registers and pixels below
        // are independently generated, never a stock canvas.
        const sites = [
            [0x44165f,'33c9898b001c0000e94b010000'],
            [0x441746,'e8f94b09008b55b489178b4db0894f048b460cb90a00000099f7f98b0495ccdc57008947088a561484d274178b4f0883f9057d07b804000000eb05b8090000008947088b560c89570c83c710ff83001c0000'],
            [0x44178f,'83c710ff83001c00008b4e18497e13'],
            [0x44179e,'8b45d42946188b56184a7d07c7461801000000'],
            [COMPOSE,'558bec81c404feffff5356578955908bd8'],
            [0x419fa1,'8b8568ffffff8b901c03000089955cffffff'],
            [0x41a20c,'8b8d68ffffff8b955cffffff8b81d8040000e8710f0c00'],
            [0x4da5e0,'8b30ff5678'],[0x4d4df4,'ff93400100008bd8'],
            [STAFF,'558bec81c45cffffff535657894df48955f88945fc'],
            [STEM,'558bec83c4c4535657894dd08955d48bd88b7d108b7514'],
            [LETTER,'558bec83c4c4535657894dd08955d48bd88b7d148b7518']
        ];
        for(const [at,hex] of sites) for(let i=0;i<hex.length;i+=2) byte(at+i/2,parseInt(hex.slice(i,i+2),16));
        for(const [ret,at] of [[0x43f32a,STEM],[0x43f456,LETTER],[0x43f542,LETTER]]){byte(ret-5,0xe8);word(ret-4,at-ret);}
        [86,75,65,54,66,55,45,34,54,66].forEach((v,i)=>word(0x57dca4+4*i,v));
        [0,1,2,3,8,7,6,5,3,8].forEach((v,i)=>word(0x57dccc+4*i,v));
        for(const [p,v] of [[0x5c9d20+0x78,0x4d4dc4],[U+0xa8,P],[P,0x5c9d20],[P+0x140,STAFF],[P+0x144,U],
                [U+0x194,STEM_SRC],[U+0x198,LETTER_SRC],[FORM+0x4d8,ROOT],[FP-0xa4,SCRATCH],
                [STEM_SRC+0x38,135],[STEM_SRC+0x3c,132],[LETTER_SRC+0x38,270],[LETTER_SRC+0x3c,69]]) word(p,v);
        for(const p of [P+0x24,P+0x25,STEM_SRC+0x34,LETTER_SRC+0x34,SCRATCH+0x34]) byte(p,1);
        byte(SCRATCH+0x42,0);
        const create = vm.runInNewContext(source+'\nhySrRowPaint',context);
        witness = create(tid=>tid===9 ? nativeScope : null,s=>live && s.unit===U && s.chart===CH);
    }
    const local=[],clockFrames=[];
    let clock=null,clockScope=null,clockPair=null,clockOrdinal=0;
    if(clockWitness) {
        // The stock control catalog passes its one source-pinned native
        // COMPOSE owner to clock paint. Exercise the same interface here.
        const create=vm.runInNewContext(source+'\n'+motionSource+'\n'+rhythmSource+
            '\n({clock:hySrClockPaint,compose:hySrComposeOwner})',context);
        clockPair=vm.runInNewContext(motionSource+'\nhySrClockPaintPair',context);
        const code='558bec81c404feffff5356578955908bd8';
        for(let i=0;i<code.length;i+=2)byte(COMPOSE+i/2,parseInt(code.slice(i,i+2),16));
        for(const [ret,at] of [[0x41a223,COMPOSE],[0x4db118,0x4da13c],[0x4db50c,0x4da13c]]) {
            byte(ret-5,0xe8);word(ret-4,at-ret);
        }
        for(const [p,v] of [[FP-0xa4,SCRATCH],[FORM+0x4d8,ROOT],[SCRATCH+0x48,RASTER2],[SCRATCH+0x4c,pitch]]) word(p,v);
        for(const [p,v] of [[SCRATCH+0x34,1],[SCRATCH+0x40,bpp],[SCRATCH+0x41,format],[SCRATCH+0x42,0]])byte(p,v);
        clock=create.clock({u8:read,u32:p=>dword(p)>>>0,data:(p,n)=>p>=0x10000&&p<=0x80000000-n},
            draw=>draw.form===FORM&&draw.thread===9?clockScope:null,
            (shape,frame)=>clockFrames.push({...frame,generation:++clockOrdinal}),create.compose());
    }
    const dynamicWitness=dynamic!==null? {
        install(){return [];},drawEnter(){},drawLeave(){},
        handoff(draw,scratch,rects,crop){local.push({format:crop.format,bytes:Array.from(new Uint8Array(crop.bytes))});}
    }:null;
    const install = make(() => (t += 33333), tid => tid === 9,
        (row, crop) => rows.push({row:{...row}, crop}), phase => stages.push(phase), witness||dynamicWitness||clock,
        dynamic!==null?()=>dynamic:clock?clock.region:null);
    function perform({ordinal=0,state=5,ticks=0,skipCommit=false,wrongRow=false,lane=6,
            wrongSlot=false,duplicate=false,missingClear=false,overlap=false,foreignFrame=false,
            capSkip=false,tear=false,skipFinish=false,foreignThread=false,noIncrement=false,noReset=false}={}) {
        if(!witness) throw new Error('row witness fixture required');
        witness.begin();
        const count=capSkip?257:2,index=capSkip?256:0;
        nativeScope={token:{},unit:U,chart:CH,count,index,ebp:PF,ticks,ordinal,before:state,thread:9};
        word(PF-0x2c,ticks);word(PF-0x30,4410);word(PF-0x38,10);word(U+0x1c00,2);
        if(!missingClear && hooks.has(CLEAR)) enter(CLEAR,0,{ebx:U,ebp:PF,edi:U+0xc00,ecx:0})();
        if(!noReset)word(U+0x1c00,0);
        const supplied=capSkip?256:2;
        for(let i=0;i<count;i++) {
            const target=i===index, rowLane=target?lane:5, initial=target?state:0,
                x=target?114:capSkip?85:overlap?120:154, y=[86,75,65,54,66,55,45,34,54,66][rowLane%10]+Math.max(0,initial-1)*4,
                row=CH+28*i, slot=U+0xc00+16*i;
            for(const [p,v] of [[row,(x-84+10)*441],[row+8,1],[row+12,rowLane],[row+24,initial]])word(p,v);
            byte(row+20,0);
            if(i>=supplied) continue; // 441798 capacity branch bypasses 441792.
            for(const [j,v] of [x,y,[0,1,2,3,8,7,6,5,3,8][rowLane%10],rowLane].entries())word(slot+4*j,v);
            word(PF-0x3c,i);
            if(hooks.has(INC) && !(skipCommit && target)){
                const entry=()=>enter(INC,0,{ebx:U,ebp:foreignFrame&&target?PF+4:PF,
                    esi:wrongRow&&target?row+28:row,edi:wrongSlot&&target?slot+32:slot+16},foreignThread&&target?10:9);
                entry()();
                if(duplicate&&target)entry()();
            }
            if(!(noIncrement&&i===supplied-1))word(U+0x1c00,i+1);
            if(target && !skipFinish)word(row+24,Math.max(1,state-ticks));
        }
        if(!skipFinish) witness.finish(nativeScope,Math.max(1,state-ticks));
        if(tear)word(U+0xc00+4,62);
        nativeScope=null;
    }
    function paintRow({partial=false,wrongOwner=false,wrongPanel=false,wrongScratch=false,
            wrongStaffCaller=false,wrongSlot=false,wrongAtlas=false,wrongClip=false,
            badStem=false,badLetter=false,skipLetter=false,duplicate=false,duplicateBlit=false,
            noCompose=false,failedCompose=false,noStaff=false,adjacent=false,partialCopy=false,
            union=false,failCopy=false,misalignedCopy=false,otherGeneration=false,state=5,lane=6}={}) {
        const endDraw=enter(DRAW,0x4168f4,{eax:FORM,esp:FP+4});
        byte(SCRATCH+0x43,1);word(SCRATCH+0x44,1);
        const endCompose=noCompose||!hooks.has(COMPOSE)?()=>{}:enter(COMPOSE,0x41a223,{eax:ROOT,edx:SCRATCH,ebp:FP});
        const nativeY=[86,75,65,54,66,55,45,34,54,66][lane%10]+4*(state-1),
            sprite=[0,1,2,3,8,7,6,5,3,8][lane%10], dstY=300+nativeY,
            bounds=[expected[0],dstY,expected[2],dstY+66];
        if(wrongOwner)word(P+0x144,U+4);
        const oneStaff=()=>{
            for(const [i,v] of [partial?100:180,486,0,0,300,154].entries())word(SF+4+4*i,v);
            const endStaff=enter(STAFF,wrongStaffCaller?0x4d4dff:0x4d4dfa,{eax:U,edx:wrongPanel?P+4:P,
                ecx:wrongScratch?SCRATCH+4:SCRATCH,esp:SF});
            const fp=SF-4, slot=U+0xc00;
            function blit(letter) {
                const h=letter?23:66, sy=letter?Math.floor(lane/10)*23:(sprite>=5?66:0),
                    sx=letter?lane%10*27:sprite%5*27, src=letter?LETTER_SRC:STEM_SRC,
                    letterY=letter&&sprite<5?43:0;
                for(const [i,v] of [114,nativeY+letterY,wrongClip?140:141,nativeY+letterY+h].entries())word(fp-0x74+4*i,v);
                word(fp-(letter?0x24:0x20),0);
                const values=letter?[0,h,27,sy,sx,wrongAtlas?STEM_SRC:src]:[h,27,sy,sx,wrongAtlas?LETTER_SRC:src];
                for(const [i,v] of values.entries())word(BF+4+4*i,v);
                enter(letter?LETTER:STEM,letter?(sprite<5?0x43f456:0x43f542):0x43f32a,{eax:SCRATCH,edx:bounds[0],ecx:bounds[1]+letterY,
                    ebp:fp,ebx:wrongSlot?slot+16:slot,esp:BF})(letter&&badLetter||!letter&&badStem?0:1);
            }
            if(hooks.has(STEM))blit(false);
            if(duplicateBlit&&hooks.has(STEM))blit(false);
            if(!skipLetter&&hooks.has(LETTER))blit(true);
            endStaff(1);
        };
        if(!noStaff&&hooks.has(STAFF))oneStaff();
        if(duplicate&&hooks.has(STAFF))oneStaff();
        endCompose(failedCompose?0:1);
        if(otherGeneration) witness.begin();
        byte(SCRATCH+0x43,0);word(SCRATCH+0x44,0);
        byte(TARGET+0x43,1);word(TARGET+0x44,1);
        const copyRects=adjacent?[[150,360,155,365]]:partialCopy?[[bounds[0],bounds[1],bounds[2]-1,bounds[3]]]:
            union?[[bounds[0],bounds[1],bounds[0]+13,bounds[3]],[bounds[0]+13,bounds[1],bounds[2],bounds[3]]]:[bounds];
        word(FP-0x18,VEC+16*copyRects.length);
        for(const [i,[l,t,r,b]] of copyRects.entries()) {
            for(const [p,v] of [[FP-0x184,l],[FP-0x180,t],[FP-0x17c,r],[FP-0x178,b],
                    [SP+4,b-t],[SP+8,r-l],[SP+12,t],[SP+16,l],[SP+20,misalignedCopy?SCRATCH+4:SCRATCH]])word(p,v);
            enter(COPY,0x41ab10,{eax:TARGET,edx:l,ecx:t,ebx:i,ebp:FP,esp:SP})(failCopy?0:1);
        }
        const finish=enter(UNLOCK,0x41ab56,{eax:TARGET,ebp:FP});
        byte(TARGET+0x43,0);word(TARGET+0x44,0);finish(1);
        enter(HANDOFF,0x41aca4,{eax:DRIVER,ebp:FP})();
        endDraw();
    }

    function paint(rgbWord, {wrongThread=false, noCopy=false, abandoned=false, wrongUnlock=false,
        failCopy=false, duplicateIndex=false, truncated=false, wrongHandoff=false, badLock=false,
        besideRoi=false}={}) {
        const left = besideRoi ? 150 : 200;
        const endDraw = enter(DRAW, 0x4168f4, {eax:FORM, esp:FP+4}, wrongThread?10:9);
        byte(TARGET+0x43, 1); word(TARGET+0x44, badLock?2:1);
        word(FP-0x18,VEC+(truncated?32:16));
        for (const [p,v] of [[FP-0x184,left],[FP-0x180,360],[FP-0x17c,left+5],[FP-0x178,365],
            [SP+4,5],[SP+8,5],[SP+12,360],[SP+16,left],[SP+20,SCRATCH]]) word(p,v);
        if (!noCopy) {
            const copy = () => enter(COPY,0x41ab10,{eax:TARGET,edx:left,ecx:360,ebx:0,ebp:FP,esp:SP});
            const endCopy=copy();
            // Only this tiny asymmetrical generated marker can change for one frame.
            for (const [dx,dy,c] of [[0,0,rgbWord],[1,0,0x1fe0],[0,2,0x07e0]]) {
                for (let i=0;i<bpp;i++) raster[(360+dy)*pitch+(left+dx)*bpp+i] = c>>(8*i);
            }
            endCopy(failCopy?0:1);
            if (duplicateIndex) copy()(1);
        }
        const endUnlock = enter(UNLOCK,wrongUnlock?0x4ca219:0x41ab56,{eax:TARGET,ebp:FP});
        byte(TARGET+0x43,0); word(TARGET+0x44,0);
        endUnlock(1);
        if (!abandoned) enter(HANDOFF,wrongHandoff?0x419dd5:0x41aca4,{eax:DRIVER,ebp:FP})();
        endDraw();
    }
    function paintClock({visible=true, base=0x1234, skipPanel=false, noPixelChange=false, laterOverlay=false,
            cursorOverlay=false, wrongPanel=false, wrongScratch=false, wrongPanelCaller=false,
            unclosedPanel=false, unclosedCompose=false, failedCompose=false, partialCopy=false, changedScope=false}={}) {
        assert(clock);clockScope={id:[FORM,ROOT,P,1],roi:[200,360,5,5],visible,phase:visible?14:16,root:ROOT,panel:P};
        const finishDraw=enter(DRAW,0x4168f4,{eax:FORM,esp:FP+4});
        byte(SCRATCH+0x43,1);word(SCRATCH+0x44,1);
        for(let y=360;y<365;y++)for(let x=200;x<205;x++)for(let j=0;j<bpp;j++)
            scratchRaster[y*pitch+x*bpp+j]=base>>(8*j);
        const finishCompose=enter(COMPOSE,0x41a223,{eam:0,eax:ROOT,edx:SCRATCH,ebp:FP});
        if(visible&&!skipPanel) {
            const finishPanel=enter(0x4da13c,wrongPanelCaller?0x4db119:0x4db118,
                {eax:wrongPanel?P+4:P,edx:wrongScratch?SCRATCH+4:SCRATCH});
            if(!noPixelChange) scratchRaster[360*pitch+200*bpp]=0x5d;
            if(changedScope)clockScope={...clockScope,id:[FORM,ROOT,P,2]};
            if(!unclosedPanel)finishPanel(1);
        }
        if(laterOverlay)scratchRaster[360*pitch+200*bpp]=0x37;
        if(!unclosedCompose)finishCompose(failedCompose?0:1);
        // Same actual complete native COPY, unlock and handoff fixture; no
        // manual screenshot or private expected color fed to the witness.
        byte(TARGET+0x43,1);word(TARGET+0x44,1);word(FP-0x18,VEC+16);
        const right=partialCopy?204:205;
        for (const [p,v] of [[FP-0x184,200],[FP-0x180,360],[FP-0x17c,right],[FP-0x178,365],
            [SP+4,5],[SP+8,right-200],[SP+12,360],[SP+16,200],[SP+20,SCRATCH]])word(p,v);
        const finishCopy=enter(COPY,0x41ab10,{eax:TARGET,edx:200,ecx:360,ebx:0,ebp:FP,esp:SP});
        for(let y=360;y<365;y++)raster.set(scratchRaster.slice(y*pitch+200*bpp,y*pitch+right*bpp), y*pitch+200*bpp);
        if(cursorOverlay)raster[360*pitch+200*bpp]=0x44;
        finishCopy(1);
        const finishUnlock=enter(UNLOCK,0x41ab56,{eax:TARGET,ebp:FP});
        byte(TARGET+0x43,0);word(TARGET+0x44,0);finishUnlock(1);
        enter(HANDOFF,0x41aca4,{eax:DRIVER,ebp:FP})();finishDraw();
        byte(SCRATCH+0x43,0);word(SCRATCH+0x44,0);
    }
    return {install,paint,reads,rows,local,word,byte,stages,perform,paintRow,hooks,paintClock,clockFrames,clockPair,retire:()=>{live=false;}};

}

test('same actual clear/slot, full stem+letter, and covered scratch handoff qualify only generated row scalar',()=>{
    for(const [state,ordinal,ticks,copy] of [[5,0,0,{}],[4,1,1,{union:true}],[1,4,0,{}],[1,4,0,{lane:13}]]){
        const f=fixture({rowWitness:true});f.install();
        assert(f.hooks.has(0x441792));assert(!f.hooks.has(0x441798));
        f.perform({state,ordinal,ticks,...(copy.lane?{lane:copy.lane}:{})});f.paintRow({state,...copy});
        assert.equal(f.rows.length,1);assert(f.rows[0].crop);
        assert.deepEqual(JSON.parse(JSON.stringify(f.rows[0].row.row_paint)),[ordinal,state]);
        assert.deepEqual(Object.keys(f.rows[0].row).sort(),['kind','row_paint','seq','t_us']);
    }
});

test('uncommitted/missing/overflow/duplicate/torn native lists cannot identify a row despite fresh final canvas',()=>{
    for(const options of [{skipCommit:true},{wrongRow:true},{wrongSlot:true},{duplicate:true},{missingClear:true},
            {overlap:true},{foreignFrame:true},{capSkip:true},{tear:true},{skipFinish:true},{foreignThread:true},
            {noIncrement:true},{noReset:true}]){
        const f=fixture({rowWitness:true});f.install();f.perform(options);f.paintRow();
        assert(f.rows[0].crop,JSON.stringify(options));assert.equal(f.rows[0].row.row_paint,undefined,JSON.stringify(options));
    }
});

test('partial, foreign, duplicate, failed or retained sheet composition refuses row proof without erasing valid optical crop',()=>{
    for(const options of [{partial:true},{wrongOwner:true},{wrongPanel:true},{wrongScratch:true},
            {wrongStaffCaller:true},{wrongSlot:true},{wrongAtlas:true},{wrongClip:true},{badStem:true},
            {badLetter:true},{skipLetter:true},{duplicate:true},{duplicateBlit:true},{noCompose:true},
            {failedCompose:true},{noStaff:true},{adjacent:true},{partialCopy:true},{otherGeneration:true}]){
        const f=fixture({rowWitness:true});f.install();f.perform();f.paintRow(options);
        assert(f.rows[0].crop,JSON.stringify(options));assert.equal(f.rows[0].row.row_paint,undefined,JSON.stringify(options));
    }
    for(const options of [{failCopy:true},{misalignedCopy:true}]){
        const f=fixture({rowWitness:true});f.install();f.perform();f.paintRow(options);
        assert.equal(f.rows[0].crop,null);assert.equal(f.rows[0].row.row_paint,undefined);
    }
});

test('refused optional exact instruction guard and revoked owner do not break the ordinary canvas',()=>{
    const refused=fixture({rowWitness:true});refused.byte(0x441792,0xcc);refused.install();
    assert(!refused.hooks.has(0x441792));refused.perform();refused.paintRow();
    assert(refused.rows[0].crop);assert.equal(refused.rows[0].row.row_paint,undefined);
    const revoked=fixture({rowWitness:true});revoked.install();revoked.perform();revoked.retire();revoked.paintRow();
    assert(revoked.rows[0].crop);assert.equal(revoked.rows[0].row.row_paint,undefined);
});

const cropWord = (capture, x, y) => {
    const data = new Uint8Array(capture.crop.bytes);
    const index = ((y-345)*118 + x-190)*2;
    return data[index] | data[index+1]<<8;
};

test('canvas installation identifies which unchanged existing source gate refused', () => {
    for (const [at, stage] of [[DRAW,'canvas_draw_site'],[COPY,'canvas_copy_site'],
                               [UNLOCK,'canvas_unlock_site'],[HANDOFF,'canvas_handoff_site']]) {
        const f = fixture(); f.byte(at,0xcc);
        assert.throws(f.install,/hy_canvas_site/);
        assert.equal(f.stages.at(-1),stage);
        assert.deepEqual(f.rows,[]);
    }
    const f=fixture(); f.install();
    assert.equal(f.stages.at(-1),'canvas_attach');
});

test('one changed pitched RGB565 frame is neither stale nor the following frame', () => {
    const f = fixture();
    f.install();
    f.paint(0xf800); f.paint(0x001f); f.paint(0xf800);
    assert.deepEqual(f.rows.map(r => r.row.seq),[0,1,2]);
    assert.deepEqual(f.rows.map(r => r.row.t_us),[1033333,1066666,1099999]);
    assert.deepEqual(f.rows.map(r => cropWord(r,200,360)),[0xf800,0x001f,0xf800]);
    assert.deepEqual(f.rows.map(r => cropWord(r,200,362)),[0x07e0,0x07e0,0x07e0]);
    assert.equal(f.rows[1].crop.format,'rgb565le');
    assert.deepEqual(f.reads[0],[345*(1280+16)+190*2,118*2]);
    assert.deepEqual(f.reads[1],[346*(1280+16)+190*2,118*2]);
});

test('selected real clock panel paint survives compose and full handoff; opposite underlay restores without exporting pixels',()=>{
    for(const order of [[true,false],[false,true]]){
        const f=fixture({clockWitness:true});f.install();
        for(const visible of order)f.paintClock({visible});
        assert.equal(f.clockFrames.length,2);assert.equal(f.clockPair(...f.clockFrames),'changed');
        assert(f.rows.every(row=>row.crop===null));
        assert.equal(f.clockPair(f.clockFrames[1],f.clockFrames[0]),'unverified');
    }
    for(const fault of [{skipPanel:true},{noPixelChange:true},{laterOverlay:true},{cursorOverlay:true},{wrongPanel:true},
            {wrongScratch:true},{wrongPanelCaller:true},{unclosedPanel:true},{unclosedCompose:true},
            {failedCompose:true},{partialCopy:true},{changedScope:true}]){
        const f=fixture({clockWitness:true});f.install();
        f.paintClock(fault);f.paintClock({visible:false});
        assert.equal(f.clockFrames.length,1,JSON.stringify(fault));assert(f.rows.every(row=>row.crop===null));
    }
    const torn=fixture({clockWitness:true});torn.install();
    torn.paintClock();torn.paintClock({visible:false,base:0x4321});
    assert.equal(torn.clockFrames.length,2);assert.equal(torn.clockPair(...torn.clockFrames),'unverified');
});

test('dynamic fully covered dirty region reaches only local observer; never transports raw pixels',()=>{
    const f=fixture({dynamic:[200,360,5,5]});f.install();
    f.paint(0xf800);f.paint(0x001f,{besideRoi:true});f.paint(0x001f,{failCopy:true});
    f.paint(0x001f,{badLock:true});f.paint(0x001f,{wrongUnlock:true});f.paint(0x001f);
    assert.equal(f.local.length,2);assert.equal(f.reads.length,10);
    assert.equal(f.local[0].bytes[1],0xf8);assert.equal(f.local[1].bytes[0],0x1f);
    assert(f.rows.every(row=>row.crop===null));
    for(const roi of [[200,360,6,5],[639,479,2,1],[-1,0,1,1],[200,360,0,5],[200,360,65,5]]){
        const z=fixture({dynamic:roi});z.install();z.paint(0xf800);
        assert.equal(z.local.length,0);assert.equal(z.reads.length,0);assert.equal(z.rows[0].crop,null);
    }
});

test('a successful handoff with a dirty write beside the ROI retains the previous marker', () => {
    const f = fixture();
    f.install();
    f.paint(0xf800);
    f.paint(0x001f,{besideRoi:true});
    assert.deepEqual(f.rows.map(r => r.row.seq),[0,1]);
    assert.deepEqual(f.rows.map(r => cropWord(r,200,360)),[0xf800,0xf800]);
});

test('failed, missing, truncated or duplicate dirty writes never credit retained pixels', () => {
    for (const options of [{failCopy:true},{noCopy:true},{wrongUnlock:true},
        {badLock:true},{truncated:true},{duplicateIndex:true}]) {
        const f=fixture(); f.install(); f.paint(0xf800); f.paint(0x001f, options);
        assert.deepEqual(f.rows.map(r => r.row.seq),[0,1]);
        assert.equal(f.rows[1].crop,null);
        assert.equal(f.reads.length,82);
    }
});

test('abandoned draw cannot supply a later metadata-only handoff at the same stack address', () => {
    const f=fixture(); f.install();
    f.paint(0xf800, {abandoned:true}); f.paint(0x001f, {noCopy:true});
    assert.equal(f.rows.length,1); assert.equal(f.rows[0].crop,null);
    f.paint(0x001f,{wrongHandoff:true}); assert.equal(f.rows.length,1);
});

test('wrong proof site, overlay, surface, thread and focus mode fail closed', () => {
    assert.throws(fixture({badSite:true}).install,/hy_canvas_site/);
    for (const alter of [f => f.byte(DRIVER+0x6c,1), f => f.word(DRIVER+0x5c,SCRATCH)]) {
        const f=fixture(); f.install(); alter(f); f.paint(0xf800);
        assert.deepEqual([f.rows.length,f.reads.length],[1,0]);
        assert.equal(f.rows[0].crop,null);
    }
    for (const alter of [f => f.byte(0x57dd6b,0), f => f.word(FORM,0x583698)]) {
        const f=fixture(); f.install(); alter(f); f.paint(0xf800);
        assert.deepEqual([f.rows.length,f.reads.length],[0,0]);
    }
    const f=fixture(); f.install(); f.paint(0xf800,{wrongThread:true});
    assert.deepEqual([f.rows.length,f.reads.length],[0,0]);
});

test('format and storage are read from the original surface, not as RGBA', () => {
    for (const [format,bpp,name] of [[2,2,'rgb555le'],[5,3,'bgr24'],[6,4,'bgrx32']]) {
        const f=fixture({format,bpp}); f.install(); f.paint(0x1122);
        assert.equal(f.rows[0].crop.format,name);
        assert.equal(f.rows[0].crop.bytes.byteLength,118*82*bpp);
        const marker = ((360-345)*118 + 200-190)*bpp;
        const data = new Uint8Array(f.rows[0].crop.bytes);
        assert.deepEqual([...data.slice(marker,marker+2)], [0x22,0x11]);
    }
    for (const alter of [f => f.word(TARGET+0x4c,1279), f => f.word(TARGET+0x4c,-1280),
        f => f.byte(TARGET+0x41,4), f => f.byte(TARGET+0x40,4)]) {
        const f=fixture(); f.install(); alter(f); f.paint(0xf800);
        assert.equal(f.rows[0].crop,null); assert.equal(f.reads.length,0);
    }
});

function traceFixture() {
    const enqueued = [], packets = [];
    let qpc = 123000000n;
    const context = {
        Process: {getModuleByName: () => ({getExportByName: name => name})},
        Memory: {alloc: () => ({readS64() { return this.value; }})},
        NativeFunction: function(name) {
            return slot => {
                slot.value = name === 'QueryPerformanceCounter' ? qpc : 10000000n;
                return 1;
            };
        },
        send: (packet, data) => packets.push({record:{...packet.record},layout:packet.layout,data,
            ...(Object.hasOwn(packet,'pcm_cursor') ? {cursor:packet.pcm_cursor} : {})}),
        setImmediate: task => enqueued.push(task)
    };
    const make = vm.runInNewContext(source + '\nhySrCanvasTrace', context);
    return {trace:make(), packets, drain: () => enqueued.splice(0).forEach(f => f()),
        ns: n => { qpc += BigInt(n); }};
}

test('transport orders native input, score and actual canvas-window end without synchronous send', () => {
    const f = traceFixture();
    const t = f.trace.now();
    assert.equal(t,12300000);
    f.trace.frame({kind:'frame',seq:0,t_us:t},null);
    f.ns(2*10);
    const input = f.trace.now();
    f.ns(7*10);
    const judgment = f.trace.now();
    f.trace.judgment(input,judgment,35);
    f.ns(200000*10);
    const end = f.trace.now();
    f.trace.frame({kind:'frame',seq:1,t_us:end},{format:'rgb565le',bytes:new Uint8Array(8).buffer},869395);
    assert.equal(f.trace.active(),false);
    assert.equal(f.packets.length,0);
    f.drain();
    assert.deepEqual(f.packets.map(p => p.record.name || p.record.kind),
        ['frame','input_received','judgment','frame','window_end']);
    assert.equal(f.packets[1].record.t_us,input);
    assert.equal(f.packets[2].record.score_delta,35);
    assert.equal(f.packets[4].record.t_us,end);
    assert.equal(f.packets[3].layout,'rgb565le');
    assert.equal(f.packets[3].cursor,869395);
    assert.equal(Object.hasOwn(f.packets[3].record,'pcm_cursor'),false);
    assert.equal(f.packets[4].data,undefined);
});

test('transport publishes an explicit gap and discards buffered bytes on overflow', () => {
    const f = traceFixture();
    for (let seq=0; seq<33; seq++)
        f.trace.frame({kind:'frame',seq,t_us:seq},{format:'rgb565le',bytes:new Uint8Array(8).buffer});
    f.drain();
    assert.equal(f.trace.active(),false);
    assert.deepEqual(f.packets,[{record:{kind:'capture_gap',t_us:32},layout:null,data:undefined}]);
});
