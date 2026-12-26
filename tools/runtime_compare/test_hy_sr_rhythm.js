// node --test tools/runtime_compare/test_hy_sr_rhythm.js
// Generated registers/memory/source bytes, no native process or full game data.
'use strict';
const {readFileSync} = require('node:fs');
const {join} = require('node:path');
const {test} = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const source = readFileSync(join(__dirname, 'native/hy_sr_rhythm.js'), 'utf8');

function setup(overrides = {}, alter = () => {}, {captureCanvas = false, opportunity = false, keyed = false, observed = false, clockFailure = '', retained = false, rpcArgs = null, coarseReads = null, rowWitness=false} = {}) {
    const mem = new Map(), hooks = new Map(), results = [];
    const byte = (p, v) => { mem.set(p, v & 255); };
    const read = p => {
        assert(mem.has(p), 'fixture did not author this read');
        return mem.get(p);
    };
    const word = (p, v) => { for (let i = 0; i < 4; i++) byte(p + i, v >> (8 * i)); };
    const num = p => (read(p) | read(p+1)<<8 | read(p+2)<<16 | read(p+3)<<24);
    function ptr(p) { return {
        toUInt32: () => p >>> 0, isNull: () => p === 0, readU8: () => read(p), readS32: () => num(p), readU32: () => num(p) >>> 0,
        readByteArray: n => Uint8Array.from({length:n}, (_, i) => read(p + i)).buffer
    }; }
    const enter = (at, ret, registers, threadId = 11) => {
        const v = {threadId, returnAddress:ptr(ret),
            context:Object.fromEntries(Object.entries(registers).map(([r, n]) => [r, ptr(n)]))};
        const probe = hooks.get(at);
        if (typeof probe === "function") { probe.call(v); return () => {}; }
        probe.onEnter.call(v);
        return () => probe.onLeave.call(v);
    };
    const START = 0x421be4, FRAME = 0x441200, KEY = 0x44183c, SCORE = 0x4410e8;
    const PATH = 'C:\\test\\SR.exe';
    const UNIT = 0x10010000, CHART = 0x10020000, EBP = 0x10030000;
    const SLICE = UNIT + 0x1d08, lane = captureCanvas ? 6 : 4, scan = captureCanvas ? 0x26 : 0x24;
    const clock = captureCanvas ? 869395 : 100000;
    const role = {mode:'keyboard', count:captureCanvas ? 252 : 2, tag:captureCanvas ? 'SR01' : 'FAKE', scan,
        target:{index:0, clock,lane}, next:{index:1,clock:captureCanvas ? 888294 : clock+20000,lane:5}, ...overrides};
    const pcode = [
        [START, [0x55,0x8b,0xec,0x83,0xc4,0xc8,0x53,0x56,0x57]],
        [FRAME, [0x55,0x8b,0xec,0x81,0xc4,0x60,0xff,0xff,0xff,0x53,0x56,0x57]],
        [KEY, [0x53,0x56,0x8b,0xf2,0x8b,0xd8,0x57,0x55]], [SCORE,[0x53,0x56,0x8b,0xd8,0x33,0xc0,0x83,0xfa,0x03]],
        [0x440e64,[0x53,0x51,0x8b,0xd8,0xc7,0x04,0x24,0x20,0,0,0]],
        [0x440e88,[0xff,0x50,0x28,0x3d,0x1e,0,0x07,0x80,0x74,0x07]],
        [0x441819,[0x8b,0x4d,0xd0,0x89,0x8b,0xf0,0x0b,0,0]],
        [0x43a6d5,[0x6a,0,0x8d,0x93,0x48,0x02,0,0,0x52,0x68,0xc0,0xd7,0x5c,0,0x68,0x20,0xd7,0x5c,0]],
        [0x5cd720,[0x61,0x2b,0x1d,0x6f,0xa0,0xd5,0xcf,0x11,0xbf,0xc7,0x44,0x45,0x53,0x54,0,0]],
        [0x4414eb,[0xc7,0x46,0x18,0x01,0,0,0]], [0x44189f,[0xc7,0x44,0xaa,0x18,5,0,0,0]]
    ];
    for (const [p, bytes] of pcode) bytes.forEach((v, i) => byte(p + i, v));
    for (const [site, target] of [[0x4221d7,START], [0x43e9c8,FRAME], [0x4415d2,KEY], [0x44162f,KEY], [0x4415e8,0x440e64],
        ...[0x4414c8,0x4418eb,0x441920,0x441954,0x441977].map(p => [p,SCORE])]) {
        byte(site - 5,0xe8); word(site - 4,target-site);
    }
    word(0x57dc7c+scan*4,lane);
    const PROCESS = {mainModule:{base:ptr(0x400000),size:0x251000,path:PATH},
        platform:'windows',arch:'ia32',pointerSize:4,
        findModuleByAddress: p => p.toUInt32() === 0x1200ac44 ?
            {name:'dinput.dll',path:'C:\\Windows\\SysWOW64\\dinput.dll'} : null};
    const mutation = {Process: PROCESS, installPath: PATH, byte, word, role};
    alter(mutation);
    const v = {Process:mutation.Process, ptr, rpc:{},
        Interceptor:{attach(p, h) { hooks.set(p.toUInt32(),h); return {detach:() => hooks.delete(p.toUInt32())}; },
                     flush() {}},
        send: x => results.push(JSON.parse(JSON.stringify(x)))};
    let qpc = 1000000, hwnd = 99;
    if (keyed) {
        const address = 0x13000000, coarseAddress = 0x13000010, lookup = mutation.Process.findModuleByAddress;
        const backing = observed ? 'winmm.dll' : 'KernelBase.dll';
        mutation.Process.findModuleByAddress = p => p.toUInt32() === address ?
            {path:(clockFailure === 'foreign' ? 'D:/fake/System32/' : 'C:/Windows/SysWOW64/') + backing}
            : p.toUInt32() === coarseAddress ? {path:(clockFailure === 'coarse_foreign'
                ? 'D:/fake/System32/' : 'C:/Windows/SysWOW64/') + 'KernelBase.dll'} : lookup(p);
        mutation.Process.getModuleByName = dll => ({
            path:'C:/Windows/System32/' + dll,
            getExportByName:name => name === 'GetTickCount' ? ptr(coarseAddress) : name
        });
        v.Memory = {alloc:() => ({readU64:() => BigInt(qpc) * 10n}), allocUtf16String:s => s, allocUtf8String:s => s};
        v.NativeFunction = function(name, result, args, opts) {
            if (name === 'LoadLibraryExW') return (dll, file, flags) => {
                assert.equal(dll, observed ? 'winmm.dll' : 'api-ms-win-core-realtime-l1-1-1.dll');
                assert.equal(file.toUInt32(), 0);
                assert.equal(flags, 0x800);
                return ptr(clockFailure === 'module' ? 0 : 0x14000000);
            };
            if (name === 'GetProcAddress') return (dll, symbol) => {
                assert.equal(dll.toUInt32(), 0x14000000);
                assert.equal(symbol, observed ? 'timeGetTime' : 'QueryInterruptTimePrecise');
                return ptr(clockFailure === 'symbol' ? 0 : address);
            };
            if (typeof name === 'object' && name.toUInt32() === address) {
                assert.equal(opts.abi, 'stdcall');
                assert.equal(result, observed ? 'uint32' : 'void');
                assert.equal(args.join(','), observed ? '' : 'pointer');
                return observed ? () => 1000 : () => {};
            }
            if (typeof name === 'object' && name.toUInt32() === coarseAddress) {
                assert.equal(result,'uint32'); assert.equal(args.length,0);
                return () => coarseReads ? coarseReads.shift() : 996;
            }
            if (name === 'GetForegroundWindow') return () => ptr(hwnd);
            throw new Error('unmodeled native API');
        };
    }
    const judgments = [], frames = [], witnessFrames = [];
    let handoffCallback, canvasActive = true, witnessFactory = 0, witnessAttached = false;
    if(rowWitness) v.hySrRowPaint = (scopeFor,sameLive) => {
        witnessFactory++;
        return {begin(){},finish(s,after){
            if(s && sameLive(s)) witnessFrames.push([s.ordinal,s.ticks,s.before,after,s.ebp,s.index,s.thread]);
        }};
    };
    if (captureCanvas) {
        v.hySrCanvasTrace = () => ({now:() => qpc, active:() => canvasActive, judgment:(...args) => judgments.push(args),
            frame:record => frames.push(JSON.parse(JSON.stringify(record)))});
        v.hySrCanvas = (_now, _enabled, queue, _stage, witness) => {
            handoffCallback = queue; witnessAttached=!!witness;
            return () => []; // Generated context: no native drawing or input.
        };
    }
    const handoff = (crop = true, tid = 11, paint) =>
        handoffCallback({kind:'frame',seq:frames.length,t_us:++qpc,...(paint ? {row_paint:paint} : {})}, crop ? {} : null, tid);
    vm.runInNewContext(source,v);
    // The exact Frida RPC dispatcher appends no-binary requests' null
    // data after the host's declared arguments, not JS undefined.
    const args = rpcArgs ?? [captureCanvas, opportunity, keyed, observed, retained];
    const installed = v.rpc.exports.install(mutation.installPath, role, ...args, null);
    word(0x5dc750,0x5882d0); word(0x5882d0,UNIT); word(UNIT,0x589a78);
    byte(UNIT+0x135,3); byte(UNIT+0x224,0); byte(UNIT+0x225,0); word(UNIT+0x238,0);
    const tag = [...role.tag].reduce((n, ch, i) => n | ch.charCodeAt(0) << (8*i), 0);
    word(UNIT+0xbe0,CHART); word(UNIT+0xbe4,role.count); word(UNIT+0x229,tag);
    word(UNIT+0xbf0,0); word(UNIT+0x2018,0); word(UNIT+0x2014,20); word(UNIT+0x201c,0);
    for (const [offset, n] of [[0,clock],[8,1],[12,lane],[24,0],[28,role.next.clock],[28+12,5]])
        word(CHART+offset,n);
    byte(CHART+0x14,0);
    word(UNIT+0x1c14+lane*4,0);
    word(SLICE-4,scan); byte(SLICE,0x80);

    const start = (ret=0x4221d7, mode=1, tid=11) => enter(START,ret,{edx:mode},tid);
    const frame = (ret=0x43e9c8, tid=11, ticks) => enter(FRAME,ret,
        {eax:UNIT,esp:EBP+4,...(ticks === undefined ? {} : {edx:ticks})},tid);
    function prerun() { start(); frame()(); assert.equal(v.rpc.exports.progress(),'perform_verified'); }
    function key(tier, options = {}) {
        word(EBP-0x30,clock-[0,8000,3000,100][tier]);
        // Only the relative relation to previous/current matters here.
        word(UNIT+0xbf0, clock-12000);
        word(UNIT+0x1c8c+lane*4,tier);
        const endFrame = frame();
        word(EBP-0x44, options.count ?? 1);
        const endKey = enter(KEY,options.ret || 0x4415d2,{eax:UNIT,edx:lane,
            esi:options.data ?? SLICE,ebp:EBP,edi:options.index ?? 0});
        word(CHART+0x18,5);
        const endScore = enter(SCORE,options.scoreRet || [0,0x441920,0x441954,0x441977][tier],
            {eax:UNIT,ebx:UNIT,edx:tier,esi:lane,edi:0,ebp:0});
        word(UNIT+0x2018,[0,0,8,35][tier]);
        endScore();
        word(UNIT+0x1c8c+lane*4,-1);
        endKey();
        endFrame();
    }
    function poll({result=0,count=0,ret=0x4415e8,tid=11}={}) {
        word(EBP - 0xb8, count); word(EBP - 0xb8 + 8, ret);
        enter(0x440e8b,0,{eax:result,ebx:UNIT,ebp:EBP,esp:EBP-0xb8},tid)();
    }
    function observeFrame(current, tier, options={}) {
        const exit = frame();
        word(EBP - 0x30,current);
        word(UNIT + 0x1c8c + lane*4,tier);
        poll(options);
        qpc += options.commitDelayUs ?? 0;
        options.afterPoll?.();
        word(UNIT+0xbf0,options.commit ?? current);
        exit();
    }
    function playedL({count=2, close=true, result=0, tier=3, lostFocus=false, wrongWorker=false,
                      corruptRecord=false, edgeTick=1007, ticks, postState=5}={}) {
        qpc += 13000;
        const endFrame = frame(undefined,undefined,ticks);
        word(EBP-0x30, clock + 600);
        word(UNIT+0x1c8c+lane*4,tier);
        const fillEdge = (index, keyDown, tick, seq) => {
            const data=SLICE+index*16;
            word(data-4,scan); word(data,keyDown ? 0x80 : 0);
            word(data+4,tick); word(data+8,seq);
        };
        fillEdge(0,true,edgeTick,70); fillEdge(1,false,edgeTick,72);
        if (lostFocus) hwnd++;
        poll({count,result,tid:wrongWorker ? 13 : 11});
        if (corruptRecord) word(SLICE+8,80); // Same slot with different immutable identity.
        qpc += 10;
        word(EBP-0x44,count);
        const endKey = enter(KEY,0x4415d2,{eax:UNIT,edx:lane,esi:SLICE,ebp:EBP,edi:0});
        word(CHART+0x18,5);
        const endScore = enter(SCORE,[0,0x441920,0x441954,0x441977][tier],
            {eax:UNIT,ebx:UNIT,edx:tier,esi:lane,edi:0,ebp:0});
        qpc += 30;
        word(UNIT+0x2018,[0,0,8,35][tier]);
        endScore();
        word(UNIT+0x1c8c+lane*4,-1);
        endKey();
        qpc += 10;
        if (close) poll();
        word(UNIT+0xbf0,clock+600);
        word(CHART+0x18,postState);
        endFrame();
    }
    function observeWindow() {
        start(); observeFrame(clock-20000,0); observeFrame(clock-4000,2);
    }
    function finishWindow() {
        observeFrame(clock+14500,3);
        miss();
    }
    byte(UNIT+0x218,0); word(UNIT+0xbec,0);
    word(UNIT+0x248,0x10050000); word(0x10050000,0x1200a400); word(0x1200a428,0x1200ac44);

    function miss({row=0, state=1, award=true} = {}) {
        word(UNIT+0xbf0,clock+14500); word(EBP-0x30,clock+15000); word(EBP-0x3c,row);
        const endFrame = frame();
        const endScore = enter(SCORE,0x4414c8,{eax:UNIT,ebx:UNIT,edx:0,esi:CHART+28*row,ebp:EBP});
        if (award) endScore();
        word(CHART+0x18,state);
        if (role.mode === "predictive" || keyed) {
            poll(); word(UNIT+0xbf0,clock+15000);
        }
        endFrame();
    }
    return {start,frame,enter,key,miss,results,word,byte,prerun,installed,progress:v.rpc.exports.progress,
        UNIT, EBP, CHART, SLICE,lane,clock,observeFrame,observeWindow,finishWindow,playedL,judgments,frames,handoff,
        witnessFrames,witnessFactory,witnessAttached,
        closeCanvas: () => { canvasActive = false; },
        installStatus:v.rpc.exports.installStatus,
        setForeground: next => { hwnd = next; }};
}

const verdict = (trigger,tier,score_after) => ({schema:1,event:'hy.rhythm.judgment',
    fields:{trigger,tier,score_before:0,score_after,motion:'unresolved'}});

test('pinned platform, staging path, phase caller instruction and prologues', () => {
    for (const change of [
        m => { m.Process.arch='x64'; }, m => { m.Process.platform='linux'; },
        m => { m.Process.pointerSize=8; }, m => { m.Process.mainModule.size--; },
        m => { m.installPath='C:\\different\\SR.exe'; }, m => m.byte(0x4410e8,0xcc),
        m => m.byte(0x4415d2-4,0), m => { m.role.next.lane=29; },
    ]) {
        const f = setup({},change);
        assert.equal(f.installed,false);
        assert.deepEqual(f.results,[]);
    }
});

for (const [tier,score] of [[1,0],[2,8],[3,35]]) {
    test('pinned keyboard path yields distinct tier '+tier, () => {
        const f = setup();
        assert.equal(f.installed,true);
        f.prerun(); f.key(tier);
        assert.deepEqual(f.results,[verdict('buffered_edge',tier,score)]);
    });
}

test('installation reports one fixed functional stage without weakening the exact source checks', () => {
    for (const [change, expected] of [
        [m => {m.Process.arch='x64';},'module_scope'],
        [m => {m.role.next.lane=29;},'profile_scope'],
        [m => m.byte(0x421be4,0xcc),'session_site'],
        [m => m.byte(0x441200,0xcc),'perform_site'],
        [m => m.byte(0x44183c,0xcc),'key_site'],
        [m => m.byte(0x4410e8,0xcc),'score_site'],
        [m => m.word(0x57dc7c+0x24*4,9),'lane_mapping'],
    ]) {
        const f = setup({},change);
        assert.equal(f.installed,false);
        assert.equal(f.installStatus(),expected);
        assert.deepEqual(f.results,[]);
    }
    assert.equal(setup().installStatus(),'ready');
});

test('Frida trailing binary null cannot occupy an omitted rhythm mode', () => {
    for (const [flags, options, expected] of [
        [[], {}, false],
        [[false,false,false,false,false], {}, true],
        [[true,true,true,true], {captureCanvas:true,opportunity:true,keyed:true,observed:true}, false],
        [[true,true,true,true,false], {captureCanvas:true,opportunity:true,keyed:true,observed:true}, true],
        [[true,true,true,true,null], {captureCanvas:true,opportunity:true,keyed:true,observed:true}, false],
        [[false,null,false,false,false], {}, false],
    ]) {
        const f = setup({},()=>{},{...options,rpcArgs:flags});
        assert.equal(f.installed,expected,JSON.stringify(flags));
        assert.equal(f.installStatus(),expected ? 'ready' : 'profile_scope');
    }
});

test('retained natural emits a distinct actual closed first Perform before the existing first miss', () => {
    const f = setup({mode:'natural'}, () => {}, {captureCanvas:true, retained:true});
    assert.equal(f.installed,true);
    f.start();
    const close = f.frame();
    assert.deepEqual(f.results,[]); // Entry and latched progress are insufficient.
    close();
    const first = {schema:1,event:'hy.rhythm.perform',fields:{selection:'SR01',phase:3,worker:11}};
    assert.deepEqual(f.results,[first]);
    f.frame()(); f.miss();
    assert.deepEqual(f.results,[first,verdict('timeout',0,0)]);
    const changed = setup({mode:'natural'}, () => {}, {captureCanvas:true, retained:true});
    changed.start();
    const closeChanged = changed.frame();
    changed.word(changed.UNIT+0xbe0,changed.CHART+28);
    closeChanged();
    assert.deepEqual(changed.results,['context_unavailable']);
    for (const mode of ['keyboard','predictive']) {
        assert.equal(setup({mode}, () => {}, {captureCanvas:true,retained:true}).installed,false);
    }
    assert.equal(setup({mode:'natural'}, () => {}, {retained:true}).installed,false);
});

test('natural timeout is actual row expiry, not absence of score', () => {
    const f = setup({mode:'natural'});
    f.prerun(); f.miss();
    assert.deepEqual(f.results,[verdict('timeout',0,0)]);
    const bad = setup({mode:'natural'});
    bad.prerun(); bad.key(1);
    assert.deepEqual(bad.results,['trial_mismatch']);
});

test('wrong architecture sources, earlier UI/story, other thread and wrong score return do not attach a receipt', () => {
    const f = setup({mode:'natural'});
    f.start(0x420c81,0)();
    f.frame()();
    f.start();
    f.frame(0x43e9c8,55)();
    f.frame(0x43e9c7)();
    const endFrame = f.frame();
    f.enter(0x4410e8,0x441954,{eax:f.UNIT,edx:2},55)();
    f.enter(0x4410e8,0x441955,{eax:f.UNIT,edx:2})();
    endFrame();
    assert.deepEqual(f.results,[]);
    f.miss();
    assert.deepEqual(f.results,[verdict('timeout',0,0)]);
});

test('earlier other-row timeout cannot be credited to target', () => {
    const f=setup({mode:'natural'});
    f.prerun(); f.miss({row:1,state:0});
    assert.deepEqual(f.results,[]);
    f.miss();
    assert.deepEqual(f.results,[verdict('timeout',0,0)]);
});

test('reject wrong buffer/register/scan/edge and optional immediate source', () => {
    for (const [mutate, opts] of [
        [f => f.word(f.SLICE-4,0x23),{}], [f => f.byte(f.SLICE,0),{}],
        [() => {},{data:0x10080000}], [() => {},{data:0x10010000+0x1d09}],
        [() => {},{ret:0x44162f}], [() => {},{scoreRet:0x441955}],
        [() => {},{count:0}], [() => {},{count:33}], [() => {},{index:1,count:2}],
    ]) {
        const f=setup();
        f.prerun(); mutate(f); f.key(2,opts);
        assert.deepEqual(f.results,['context_unavailable']);
    }
});

test('caller may not start observation late or replace row / chart', () => {
    for (const mutate of [
        f => f.word(f.UNIT+0xbf0,3),
        f => f.word(f.UNIT+0x229,0),
        f => f.word(f.CHART+28,999),
        f => f.word(f.UNIT+0xbe0,0x11110000),
        f => f.byte(f.UNIT+0x225,1),
        f => f.word(f.UNIT,0x589a79),
    ]) {
        const f=setup();
        f.start(); mutate(f); f.frame()();
        assert.deepEqual(f.results,['context_unavailable']);
    }
});

test('missing score exit or missing row commit does not look like timeout', () => {
    for (const change of [{state:0}, {award:false}]) {
        const f=setup({mode:'natural'});
        f.prerun(); f.miss(change);
        assert.deepEqual(f.results,['context_unavailable']);
    }
});

const forecast = (value, interior=false, refused=false, source='timer') =>
    ({schema:1,event:'hy.rhythm.key-window', fields:{clock_source:source,
        best_clean_candidate:value, interior_good_interval:interior, device_refused:refused,
        timing:'future_poll_unbounded'}});

test('passive poll joins the real row, valid stream clock and empty DI_OK before score timeout', () => {
    const f=setup({mode:'predictive'});
    assert.equal(f.installed,true);
    f.byte(f.UNIT+0x218,1); f.word(f.UNIT+0xbec,0x10060000);
    f.observeWindow(); f.observeFrame(f.clock-1700,3); f.finishWindow();
    assert.deepEqual(f.results,[forecast('great',true,false,'stream')]);
});

test('a coarse cursor jump is not an interior interval, even with a genuine GREAT candidate', () => {
    const f=setup({mode:'predictive'});
    f.start(); f.observeFrame(f.clock-20000,0); f.observeFrame(f.clock+14500,3); f.miss();
    assert.deepEqual(f.results,[forecast('great')]);
});

test('passive forecast aliases a real early-GREAT interval and a coarse late crossing', () => {
    const early = [[-3500,2],[-1500,3],[-700,3]];
    const coarse = [[-6000,2],[-3500,2],[-2000,2]];
    // Only early has a clean, nonempty entire interval in early GREAT.
    const hasEarly = steps => steps.some(([current,tier], i) =>
        i > 0 && tier === 3 && steps[i-1][0] >= -1764 && steps[i-1][0] < current && current <= 0);
    assert.equal(hasEarly(early), true);
    assert.equal(hasEarly(coarse), false);
    for (const schedule of [early,coarse]) {
        const f=setup({mode:'predictive'});
        f.start();
        for (const [relative,tier] of schedule) {
            f.observeFrame(f.clock+relative,tier);
            assert.equal(f.progress(),'perform_verified');
            assert.deepEqual(f.results,[]);  // No fresh pre-actuation observation.
        }
        // Both cross the upper bound in one later update. In the coarse
        // case it alone supplies GREAT; an earlier different frame supplies
        // interior GOOD. The terminal aggregates cannot identify the poll.
        f.observeFrame(f.clock+14500,3);
        assert.deepEqual(f.results,[]);
        f.miss();
        assert.deepEqual(f.results,[forecast('great',true)]);
    }
});

const naturalOpportunity = (role, alter) =>
    setup({mode:'natural', ...role}, alter, {captureCanvas:true,opportunity:true});
const candidate = f => f.results.filter(row => row?.event === 'hy.rhythm.first-l-opportunity');

test('one clean pinned opportunity remains a normal L timeout, not a keyed score', () => {
    assert.equal(setup({},undefined,{opportunity:true}).installed,false);
    assert.equal(naturalOpportunity({mode:'keyboard'}).installed,false);
    assert.equal(naturalOpportunity({tag:'FAKE'}).installed,false);
    const f=naturalOpportunity();
    assert.equal(f.installed,true);
    f.start();
    f.observeFrame(f.clock-1600,3);
    assert.deepEqual(f.results,[]);
    f.observeFrame(f.clock-600,3,{commitDelayUs:250});
    assert.deepEqual(f.results,[{schema:1,event:'hy.rhythm.first-l-opportunity',fields:{
        worker:11, sequence:2, sampled_us:1000000, previous:867795, current:868795
    }}]); // The QPC is from the clean poll, not the later cursor commit.
    f.observeFrame(f.clock-300,3);
    assert.equal(candidate(f).length,1);
    assert.deepEqual(f.judgments,[]);
    f.finishWindow();
    assert.deepEqual(f.results.at(-1).fields, {...verdict('timeout',0,0).fields, opportunity:'offered'});
    assert.deepEqual(f.judgments,[[undefined,1000250,0]]);
});

test('only committed coarse steps touching the early-GREAT interval qualify cadence refusal', () => {
    for (const [steps, expected] of [
        [[-1900,-900,100], 'missing'],
        [[-2000,500], 'cadence_noncomparable'],
        [[-3300,-600,200], 'cadence_noncomparable'],
    ]) {
        const f=naturalOpportunity();
        f.start();
        for (const relative of steps) f.observeFrame(f.clock+relative,3);
        assert.deepEqual(f.results,[]);
        f.finishWindow();
        assert.deepEqual(f.results.at(-1).fields, {...verdict('timeout',0,0).fields, opportunity:expected});
    }
    const discontinuous=naturalOpportunity();
    discontinuous.start();
    discontinuous.observeFrame(discontinuous.clock-2000,3);
    discontinuous.word(discontinuous.UNIT+0xbf0,discontinuous.clock-1600);
    discontinuous.observeFrame(discontinuous.clock-600,3);
    discontinuous.finishWindow();
    assert.deepEqual(discontinuous.results.at(-1).fields,
        {...verdict('timeout',0,0).fields, opportunity:'refused'});
});

test('early-GREAT offer refuses old, nonempty, changed and uncommitted observations', () => {
    for (const [scenario, previous, current, makeOptions, alter] of [
        ['past lower boundary',-1765,-800,() => ({})],
        ['one >20ms chart interval enters early GREAT',-3000,-400,() => ({})],
        ['one >20ms chart interval exits early GREAT',-1600,800,() => ({})],
        ['already late',-1600,1,() => ({})],
        ['stale poll',-1600,-600,() => ({commitDelayUs:8001})],
        ['backwards QPC',-1600,-600,() => ({commitDelayUs:-1})],
        ['queued key',-1600,-600,() => ({count:1})],
        ['lost device',-1600,-600,() => ({result:0x8007001e})],
        ['wrong worker',-1600,-600,() => ({tid:19})],
        ['wrong commit',-1600,-600,f => ({commit:f.clock-601})],
        ['changed phase',-1600,-600,f => ({afterPoll:() => f.byte(f.UNIT+0x135,2)})],
        ['changed device',-1600,-600,f => ({afterPoll:() => f.word(f.UNIT+0x248,0x10050004)})],
        ['unbound row',-1600,-600,f => ({afterPoll:() => f.word(f.CHART, f.clock-1)})],
        ['wrong keyboard module',-1600,-600,() => ({}),m => {
            m.Process.findModuleByAddress = () => ({name:'dinput.dll',path:'C:/fixture/dinput.dll'});
        }]
    ]) {
        const f=naturalOpportunity({},alter);
        f.start();
        f.observeFrame(f.clock+previous,3);
        f.observeFrame(f.clock+current,3,makeOptions(f));
        if (scenario === 'stale poll') f.observeFrame(f.clock-300,3); // No second offer.
        assert.deepEqual(candidate(f),[],scenario);
        assert.deepEqual(f.judgments,[],scenario);
        if (['stale poll','backwards QPC','queued key','lost device','wrong worker','wrong commit',
             'changed device','wrong keyboard module'].includes(scenario)) {
            f.finishWindow();
            const opportunity = scenario === 'stale poll' ? 'stale' : 'refused';
            assert.deepEqual(f.results.at(-1).fields,
                {...verdict('timeout',0,0).fields, opportunity}, scenario);
        }
    }
});

const keyedTerminal = (native,source) => ({schema:1,event:'hy.rhythm.keyed-terminal',fields:{native,source}});

test('proved keyed expiry retains only the original offer disposition', () => {
    for (const [steps, source, extra] of [
        [[-1900,-900,100],'missing'],
        [[-2000,500],'cadence_noncomparable'],
        [[-2000,-1600,-600],'stale',() => ({commitDelayUs:8001})],
        [[-2000,-1600,-600],'foreground_refused',f => ({afterPoll:() => f.setForeground(100)})],
        [[-2000,-1600,-600,-300],'offered'],
    ]) {
        const f=setup({},undefined,{captureCanvas:true,opportunity:true,keyed:true});
        f.start();
        steps.forEach((relative,i) => f.observeFrame(f.clock+relative,3,
            i === steps.length-1 && extra ? extra(f) : {}));
        f.finishWindow();
        assert.deepEqual(f.results.at(-1), keyedTerminal('native_timeout',source), source);
        assert.equal(candidate(f).length, source === 'offered' ? 1 : 0, source);
        assert.deepEqual(f.judgments,[]);
    }
    const f=setup({},undefined,{captureCanvas:true,opportunity:true,keyed:true});
    f.start()();
    assert.deepEqual(f.results,[keyedTerminal('phase_unobserved','unobserved')]);

    const afterOffer=setup({},undefined,{captureCanvas:true,opportunity:true,keyed:true});
    afterOffer.start();
    afterOffer.observeFrame(afterOffer.clock-1600,3);
    afterOffer.observeFrame(afterOffer.clock-600,3);
    afterOffer.setForeground(0);
    afterOffer.observeFrame(afterOffer.clock-300,3);
    assert.equal(candidate(afterOffer).length,1);
    assert.deepEqual(afterOffer.results.at(-1),keyedTerminal('context_unavailable','offered'));
    assert.deepEqual(afterOffer.judgments,[]);

    const withoutOffer=setup({},undefined,{captureCanvas:true,opportunity:true,keyed:true});
    withoutOffer.start();
    withoutOffer.observeFrame(withoutOffer.clock-1600,3);
    withoutOffer.setForeground(0);
    withoutOffer.observeFrame(withoutOffer.clock-600,3);
    assert.equal(candidate(withoutOffer).length,0);
    withoutOffer.finishWindow();
    assert.deepEqual(withoutOffer.results.at(-1),keyedTerminal('native_timeout','foreground_refused'));
});

test('only the system realtime API-set binding enables a keyed candidate', () => {
    for (const clockFailure of ['module','symbol','foreign']) {
        const f=setup({},undefined,{captureCanvas:true,opportunity:true,keyed:true,clockFailure});
        assert.equal(f.installed,true);
        f.start();
        assert.deepEqual(f.results,[keyedTerminal('first_l_observer_clock_unavailable','unobserved')]);
        assert.deepEqual(f.judgments,[]);
    }
});

test('same verified Perform row reports delivered tick bucket and actual post-state only in observation mode', () => {
    for (const [ticks,postState,want] of [[0,5,[0,5]], [1,4,[1,4]], [2,3,[2,3]], [3,2,[3,2]],
            [4,1,[4,1]], [9,1,[4,1]], [2,5,[2,5]], [2,0,undefined], [2,6,undefined],
            [0xffffffff,1,undefined], [undefined,4,undefined]]) {
        const f=setup({},undefined,{captureCanvas:true,opportunity:true,keyed:true,observed:true});
        f.start(); f.observeFrame(f.clock-1600,3); f.observeFrame(f.clock-600,3);
        f.playedL({ticks,postState});
        assert.deepEqual(f.results.at(-1).fields.keyed_receipt.hit_phase,want);
    }
    const strict=setup({},undefined,{captureCanvas:true,opportunity:true,keyed:true});
    strict.start(); strict.observeFrame(strict.clock-1600,3); strict.observeFrame(strict.clock-600,3);
    strict.playedL({ticks:2,postState:3});
    assert.equal(strict.results.at(-1).fields.keyed_receipt.hit_phase,undefined);
});

function observedTail(hit = {}, observed = true, rowWitness=false) {
    const f = setup({},undefined,{captureCanvas:true,opportunity:true,keyed:true,observed,rowWitness});
    f.endStart = f.start();
    f.observeFrame(f.clock-1600,3);
    f.observeFrame(f.clock-600,3);
    f.playedL({ticks:0,postState:5,...hit});
    return f;
}

test('only completed native follow-up Performs are carried by the existing observed canvas; terminal is not reopened', () => {
    const f = observedTail();
    const result = JSON.stringify(f.results);
    const judgment = JSON.stringify(f.judgments);
    f.handoff();
    f.handoff(); // A handoff with no new Perform is not a new tick.
    const one = f.frame(undefined,undefined,1);
    f.word(f.CHART+0x18,4);
    one();
    const two = f.frame(undefined,undefined,9);
    f.word(f.CHART+0x18,1);
    two();
    f.handoff();
    const three = f.frame(undefined,undefined,0);
    three();
    f.handoff();
    assert.deepEqual(f.frames.map(x => x.perform_tail), [
        [[0,0,0,5]], [], [[1,1,5,4],[2,9,4,1]], [[3,0,1,1]]
    ]);
    // Reads of the unmodeled registers in these callbacks would throw if the
    // existing judgment/input observers had been reopened.
    for (const address of [0x44183c,0x4410e8,0x440e8b]) f.enter(address,0,{})();
    f.closeCanvas();
    f.frame(undefined,undefined,2)();
    f.endStart();
    assert.equal(JSON.stringify(f.results),result);
    assert.equal(JSON.stringify(f.judgments),judgment);
    assert.equal(f.progress(),'complete');
});

test('existing rhythm admission forwards only the latest completed same-handoff row candidate',()=>{
    const f=observedTail({},true,true);
    assert.equal(f.witnessFactory,1);assert(f.witnessAttached);
    f.handoff(true,11,[0,5]);
    f.handoff(true,11,[0,5]); // No completed new Perform, no replay.
    const one=f.frame(undefined,undefined,1);f.word(f.CHART+0x18,4);one();
    const two=f.frame(undefined,undefined,1);f.word(f.CHART+0x18,3);two();
    f.handoff(true,11,[1,5]); // Earlier sealed list in same multi-update handoff.
    const three=f.frame(undefined,undefined,1);f.word(f.CHART+0x18,2);three();
    f.handoff(true,11,[3,3]);
    assert.deepEqual(f.frames.map(r=>r.row_paint),[[0,5],undefined,undefined,[3,3]]);
    assert.deepEqual(f.witnessFrames,[[0,0,5,5,f.EBP,0,11],[1,1,5,4,f.EBP,0,11],
        [2,1,4,3,f.EBP,0,11],[3,1,3,2,f.EBP,0,11]]);
    const ordinary=observedTail({},false,true);
    assert.equal(ordinary.witnessFactory,0);assert(!ordinary.witnessAttached);
    ordinary.handoff(true,11,[0,5]);assert.equal(ordinary.frames[0].row_paint,undefined);
});

test('observed follow-up refuses unknown identity, lifetime, unfinished or unbounded visits without changing the optical frame', () => {
    for (const corrupt of [
        f => f.frame(undefined,13,1)(),
        f => f.frame(0x43e9c9,11,1)(),
        f => f.enter(0x441200,0x43e9c8,{eax:f.UNIT+4,esp:f.EBP+4,edx:1})(),
        f => { f.word(f.UNIT+0xbe0,f.CHART+28); f.frame(undefined,undefined,1)(); },
        f => { f.word(f.UNIT+0xbe4,251); f.frame(undefined,undefined,1)(); },
        f => { f.word(f.UNIT+0x229,0); f.frame(undefined,undefined,1)(); },
        f => { f.word(f.CHART,f.clock+1); f.frame(undefined,undefined,1)(); },
        f => { f.byte(f.UNIT+0x224,1); f.frame(undefined,undefined,1)(); },
        f => { f.word(f.CHART+0x18,4); f.frame(undefined,undefined,1)(); },
        f => f.frame(),
        f => f.frame(undefined,undefined,0xffffffff)(),
        f => { const done=f.frame(undefined,undefined,1); f.word(f.CHART+0x18,0); done(); },
        f => { const done=f.frame(undefined,undefined,1); f.frame(undefined,undefined,1)(); done(); },
        f => { f.frame(undefined,undefined,1); f.handoff(); },
        f => f.handoff(false),
        f => f.handoff(true,13),
        f => f.endStart(),
        f => { for(let n=0;n<64;n++) f.frame(undefined,undefined,0)(); },
    ]) {
        const f = observedTail();
        f.handoff();
        const result = JSON.stringify(f.results);
        corrupt(f);
        f.handoff();
        assert.equal(f.frames.at(-1).perform_tail,undefined);
        assert.deepEqual(Object.keys(f.frames.at(-1)).sort(),['kind','seq','t_us']);
        assert.equal(JSON.stringify(f.results),result);
        assert.equal(f.judgments.length,1);
    }
    for (const live of [observedTail({ticks:undefined}),observedTail({postState:0}),observedTail({},false)]) {
        live.handoff();
        live.frame(undefined,undefined,1)();
        live.handoff();
        assert(live.frames.every(row => !('perform_tail' in row)));
        assert.equal(live.judgments.length,1);
    }
});

test('explicit observation uses the separate real-API clock shape without creating a strict source receipt', () => {
    assert.equal(setup({}, undefined, {captureCanvas:true, observed:true}).installed, false);
    const options = {captureCanvas:true, opportunity:true, keyed:true, observed:true};
    const f = setup({}, undefined, options);
    assert.equal(f.installed, true);
    f.start(); f.observeFrame(f.clock-1600,3);
    f.observeFrame(f.clock-600,3,{commitDelayUs:250});
    assert.equal(candidate(f)[0].fields.clock, 'winmm_coarse');
    assert.equal(candidate(f)[0].fields.tick, 1000);
    assert.equal(candidate(f)[0].fields.coarse_tick, 996);
    f.playedL();
    const proof = f.results.at(-1).fields.keyed_receipt;
    assert.equal(proof.clock, 'winmm_coarse');
    assert.deepEqual(proof.polls.map(poll => poll[2]), [1000,1000,1000]);
    assert.deepEqual(proof.polls.map(poll => poll[5]), [996,996,996]);
    assert.deepEqual(proof.consumed,[3,0,0,[0x26,true,1007,70]]);
    const earlier = setup({}, undefined, options);
    earlier.start(); earlier.observeFrame(earlier.clock-1600,3);
    earlier.observeFrame(earlier.clock-600,3,{commitDelayUs:250});
    earlier.playedL({edgeTick:996});
    const earlierProof = earlier.results.at(-1).fields.keyed_receipt;
    assert.deepEqual(earlierProof.consumed,[3,0,0,[0x26,true,996,70]]);
    assert(earlierProof.polls.every(p => p[5]===996));

    const crossing = setup({}, undefined, {...options, coarseReads:[996,997,997,997,997,998]});
    crossing.start(); crossing.observeFrame(crossing.clock-1600,3);
    crossing.observeFrame(crossing.clock-600,3,{commitDelayUs:250});
    assert.equal(candidate(crossing)[0].fields.coarse_tick,null);
    crossing.playedL();
    assert.deepEqual(crossing.results.at(-1).fields.keyed_receipt.polls.map(poll => poll[5]),
        [null,997,null]);
    const partial = setup({}, undefined, {...options, clockFailure:'coarse_foreign'});
    partial.start(); partial.observeFrame(partial.clock-1600,3);
    partial.observeFrame(partial.clock-600,3,{commitDelayUs:250});
    assert.equal(candidate(partial)[0].fields.clock,'winmm');
    assert.equal(candidate(partial)[0].fields.coarse_tick,undefined);
    partial.playedL();
    assert(partial.results.at(-1).fields.keyed_receipt.polls.every(p => p.length===5));
    const wrong = setup({}, undefined, {...options, clockFailure:'foreign'});
    wrong.start();
    assert.deepEqual(wrong.results,[keyedTerminal('first_l_observer_clock_unavailable','unobserved')]);
});

test('keyed pilot reads one exact buffered poll, actual consumption, score and closing drain', () => {
    const f=setup({},undefined,{captureCanvas:true,opportunity:true,keyed:true});
    assert.equal(f.installed,true);
    f.start(); f.observeFrame(f.clock-1600,3);
    f.observeFrame(f.clock-600,3,{commitDelayUs:250});
    assert.deepEqual(f.results[0].fields,{worker:11,sequence:2,window:99,tick:1000,
        sampled_us:1000000,previous:867795,current:868795});
    f.playedL();
    const terminal=f.results[1], proof=terminal?.fields?.keyed_receipt;
    assert.equal(terminal.event,'hy.rhythm.judgment');
    assert.deepEqual({...terminal.fields,keyed_receipt:undefined},
        {...verdict('buffered_edge',3,35).fields,keyed_receipt:undefined});
    assert.deepEqual(proof.consumed,[3,0,0,[0x26,true,1007,70]]);
    assert.deepEqual(proof.polls.map(r => [r[0],r[1],r[4].length]),[[2,0,0],[3,0,2],[3,1,0]]);
    assert.deepEqual(f.judgments,[[proof.input_us,proof.judgment_us,35]]);
});

test('keyed pilot cannot fabricate GREAT or canvas anchors after native refusal', () => {
    for (const options of [
        {close:false}, {result:1}, {result:0x8007001e}, {corruptRecord:true}, {lostFocus:true},
        {wrongWorker:true}, {count:3}, {tier:1},
    ]) {
        const f=setup({},undefined,{captureCanvas:true,opportunity:true,keyed:true});
        f.start(); f.observeFrame(f.clock-1600,3); f.observeFrame(f.clock-600,3);
        f.playedL(options);
        assert.deepEqual(f.results.slice(1), [keyedTerminal('context_unavailable','offered')]);
        assert.deepEqual(f.judgments,[]);
    }
    for (const [role, flags] of [
        [{mode:'natural'},{captureCanvas:true,opportunity:true,keyed:true}],
        [{},{captureCanvas:true,keyed:true}],
        [{tag:'ALIA'},{captureCanvas:true,opportunity:true,keyed:true}],
    ]) assert.equal(setup(role,undefined,flags).installed,false);
});

test('device loss and buffer overflow are never classified as clean reads', () => {
    for (const result of [1, 0x8007000c, 0x8007001e, 0x80004005]) {
        const f=setup({mode:'predictive'});
        f.start(); f.observeFrame(f.clock-20000,0);
        f.observeFrame(f.clock+14500,3,{result}); f.miss();
        assert.deepEqual(f.results,[forecast('none',false,true)]);
    }
});

test('wrong source, row/tier, context, uncommitted and backwards clocks refuse', () => {
    for (const corrupt of [
        f => { f.byte(f.UNIT+0x218,1); f.observeFrame(f.clock-2000,2); },
        f => { f.observeFrame(f.clock-5000,2); },
        f => { f.observeFrame(f.clock-3000,3); },
        f => { f.observeFrame(f.clock-3000,2,{tid:90}); },
        f => { f.observeFrame(f.clock-3000,2,{ret:0x4415d2}); },
        f => { f.observeFrame(f.clock-3000,2,{commit:f.clock-3001}); },
        f => { f.word(f.UNIT+0xbf0,f.clock-5000); f.observeFrame(f.clock-3000,2); }
    ]) {
        const f=setup({mode:'predictive'});
        f.observeWindow(); corrupt(f);
        assert.deepEqual(f.results,['context_unavailable']);
    }
    const device=setup({mode:'predictive'},m => {
        m.Process.findModuleByAddress=()=>({name:'dinput.dll',path:'C:\\test\\dinput.dll'});
    });
    device.observeWindow();
    assert.deepEqual(device.results,['context_unavailable']);
    const other=setup({mode:'predictive'});
    other.start(); other.observeFrame(other.clock-20000,0);
    other.word(other.UNIT+0x1c14+other.lane*4,1);
    other.observeFrame(other.clock+14500,3); other.miss();
    assert.deepEqual(other.results,[forecast('none')]);
});

test('one or multiple physical buffered records are contamination, never a successful trial', () => {
    for (const count of [1, 2, 4]) {
        const f=setup({mode:'predictive'});
        f.observeWindow(); f.observeFrame(f.clock-1700,3,{count}); f.finishWindow();
        assert.deepEqual(f.results,['predictive_input_seen']);
    }
});

test('passive-only instruction signatures and keyboard GUID are checked', () => {
    for (const at of [0x440e8b,0x441819,0x43a6d5,0x5cd720]) {
        const change = m => m.byte(at,0xaa);
        assert.equal(setup({mode:'predictive'},change).installed,false);
        assert.equal(setup({mode:'natural'},change).installed,true);
    }
});
