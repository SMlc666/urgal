// Generated registers, pitch and frame markers. No game process or original bytes.
'use strict';
const {readFileSync} = require('node:fs');
const {join} = require('node:path');
const {test} = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const source = readFileSync(join(__dirname, 'native/hy_sr_canvas.js'), 'utf8');
const DRAW = 0x419eac, COPY = 0x4cd314, UNLOCK = 0x4abda8, HANDOFF = 0x4aea48;
const FORM = 0x1010000, DRIVER = 0x1011000, TARGET = 0x1012000, SCRATCH = 0x1013000;
const FP = 0x1014000, SP = FP - 0x300, RASTER = 0x2000000, VEC = 0x1020000;

function fixture({format = 1, bpp = 2, badSite = false} = {}) {
    const hooks = new Map(), reads = [], rows = [], memory = new Map(), pitch = 640 * bpp + 16;
    const raster = new Uint8Array(pitch * 480);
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
            return Uint8Array.from({length:n}, (_, i) => read(p+i)).buffer;
        }
    });
    function enter(addr, ret, registers, threadId=9) {
        const cb = hooks.get(addr);
        const call = {threadId, returnAddress:ptr(ret),
            context:Object.fromEntries(Object.entries(registers).map(([k,v]) => [k,ptr(v)]))};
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
        }}
    };
    const make = vm.runInNewContext(source + '\nhySrCanvas', context);
    let t = 1e6;
    const stages = [];
    const install = make(() => (t += 33333), tid => tid === 9,
        (row, crop) => rows.push({row:{...row}, crop}), phase => stages.push(phase));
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
    return {install,paint,reads,rows,word,byte,stages};
}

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
