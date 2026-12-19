// node --test tools/runtime_compare/test_hy_sr_rhythm.js
// Generated registers/memory/source bytes, no native process or full game data.
'use strict';
const {readFileSync} = require('node:fs');
const {join} = require('node:path');
const {test} = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const source = readFileSync(join(__dirname, 'native/hy_sr_rhythm.js'), 'utf8');

function setup(overrides = {}, alter = () => {}) {
    const mem = new Map(), hooks = new Map(), results = [];
    const byte = (p, v) => { mem.set(p, v & 255); };
    const read = p => {
        assert(mem.has(p), 'fixture did not author this read');
        return mem.get(p);
    };
    const word = (p, v) => { for (let i = 0; i < 4; i++) byte(p + i, v >> (8 * i)); };
    const num = p => (read(p) | read(p+1)<<8 | read(p+2)<<16 | read(p+3)<<24);
    function ptr(p) { return {
        toUInt32: () => p >>> 0, readU8: () => read(p), readS32: () => num(p), readU32: () => num(p) >>> 0,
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
    const SLICE = UNIT + 0x1d08, lane = 4, scan = overrides.scan ?? 0x24, clock = 100000;
    const role = {mode:'keyboard', count:2, tag:'FAKE', scan,
        target:{index:0, clock,lane}, next:{index:1,clock:clock+20000,lane:5}, ...overrides};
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
    const nonce = '0123456789abcdef'.repeat(2);
    const calls = [];
    const mutation = {Process: PROCESS, installPath: PATH, byte, word, role,
        timedTrial: undefined, matchBufferedEdge: false, qpf: 10000000n, samples: [9007199254740993n, 9007199254741003n]};
    PROCESS.getModuleByName = name => {
        assert.equal(name, 'kernel32.dll');
        return {getExportByName: name => name};
    };
    alter(mutation);
    const v = {Process:mutation.Process, ptr, rpc:{},
        Memory: {alloc(n) { assert.equal(n, 8); return {readS64() { return this.value; }}; }},
        NativeFunction: function(address, result, args, options) {
            assert.equal(result, 'int'); assert.deepEqual([...args], ['pointer']);
            assert.equal(options.abi, 'stdcall');
            assert.equal(options.scheduling, 'exclusive');
            assert.equal(options.traps, 'none');
            if (address === 'QueryPerformanceFrequency')
                return slot => { calls.push('frequency'); slot.value = mutation.qpf; return +!mutation.qpfFailure; };
            assert.equal(address, 'QueryPerformanceCounter');
            return slot => {
                calls.push([num(UNIT + 0x2018), num(CHART + 0x18), num(UNIT + 0x1c8c + lane * 4)]);
                slot.value = mutation.samples.shift();
                return +(slot.value !== undefined);
            };
        },
        Interceptor:{attach(p, h) { hooks.set(p.toUInt32(),h); return {detach:() => hooks.delete(p.toUInt32())}; },
                     flush() {}},
        send: x => results.push(JSON.parse(JSON.stringify(x)))};
    vm.runInNewContext(source,v);
    const installed = v.rpc.exports.install(mutation.installPath, role, mutation.timedTrial, mutation.matchBufferedEdge);
    word(0x5dc750,0x5882d0); word(0x5882d0,UNIT); word(UNIT,0x589a78);
    byte(UNIT+0x135,3); byte(UNIT+0x224,0); byte(UNIT+0x225,0); word(UNIT+0x238,0);
    word(UNIT+0xbe0,CHART); word(UNIT+0xbe4,2); word(UNIT+0x229,0x454b4146);
    word(UNIT+0xbf0,0); word(UNIT+0x2018,0); word(UNIT+0x2014,20); word(UNIT+0x201c,0);
    for (const [offset, n] of [[0,clock],[8,1],[12,lane],[24,0],[28,clock+20000],[28+12,5]])
        word(CHART+offset,n);
    byte(CHART+0x14,0);
    word(UNIT+0x1c14+lane*4,0);
    word(SLICE-4,scan); byte(SLICE,0x80);

    const start = (ret=0x4221d7, mode=1, tid=11) => enter(START,ret,{edx:mode},tid);
    const frame = (ret=0x43e9c8, tid=11) => enter(FRAME,ret,{eax:UNIT,esp:EBP+4},tid);
    function prerun() { start(); frame()(); assert.equal(v.rpc.exports.progress(),'perform_verified'); }
    function key(tier, options = {}) {
        word(EBP-0x30,clock-[0,8000,3000,100][tier]);
        // Only the relative relation to previous/current matters here.
        word(UNIT+0xbf0, clock-12000);
        word(UNIT+0x1c8c+lane*4,tier);
        const endFrame = frame();
        if (options.beforeKey) options.beforeKey();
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
        if (options.afterKey) options.afterKey();
        endFrame();
    }
    function edgeRecord(slot, {code=scan,data=0x80,tick=10,sequence=20}={}) {
        const at = SLICE + 16 * slot;
        word(at-4,code); word(at,data); word(at+4,tick); word(at+8,sequence);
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
        word(UNIT+0xbf0,options.commit ?? current);
        exit();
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
        if (role.mode === "predictive") {
            poll(); word(UNIT+0xbf0,clock+15000);
        }
        endFrame();
    }
    return {start,frame,enter,key,miss,results,word,byte,prerun,installed,progress:v.rpc.exports.progress,
        UNIT, EBP, CHART, SLICE,lane,clock,observeFrame,observeWindow,finishWindow,calls,nonce,poll,edgeRecord};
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


test('timed keyboard receipt samples native QPC around the score and key commit exactly once', () => {
    const fixture = setup({}, m => { m.timedTrial = '0123456789abcdef'.repeat(2); });
    assert.equal(fixture.installed, true);
    fixture.prerun();
    fixture.key(3);
    // Before score write (row armed); after score and tier have committed.
    assert.deepEqual(fixture.calls, ['frequency', [0,5,3], [35,5,-1]]);
    assert.deepEqual(fixture.results,[{schema:2,event:'hy.rhythm.key-commit',fields:{
        trigger:'buffered_edge',tier:3,score_before:0,score_after:35,motion:'unresolved',
        trial:fixture.nonce,generation:1,frame:2,target:{index:0,clock:fixture.clock,lane:fixture.lane},
        clock:{domain:'windows.qpc',frequency:'10000000',lower:'9007199254740993',upper:'9007199254741003'}
    }}]);
    fixture.key(3);
    assert.equal(fixture.calls.length, 3);
    assert.equal(fixture.results.length, 1);
});

test('timed install rejects non-keyboard, invalid nonce, failed QPF, and absent clock export', () => {
    for (const change of [
        m => { m.role.mode = 'natural'; }, m => { m.role.mode = 'predictive'; },
        m => { m.timedTrial += '\n'; }, m => { m.timedTrial = '0'.repeat(32); },
        m => { m.qpfFailure = true; }, m => { m.qpf = 0n; },
        m => { delete m.Process.getModuleByName; },
    ]) {
        const f = setup({}, m => { m.timedTrial = '0123456789abcdef'.repeat(2); change(m); });
        assert.equal(f.installed, false);
        assert.deepEqual(f.results, []);
    }
});

test('timed missing, reversed or tied QPC refuses rather than sending a wall-clock substitute', () => {
    for (const samples of [[10n], [10n, 9n], [10n, 10n], [0n, 10n]]) {
        const f = setup({}, m => { m.timedTrial = '0123456789abcdef'.repeat(2); m.samples = samples; });
        f.prerun(); f.key(3);
        assert.deepEqual(f.results, ['context_unavailable']);
    }
    const normal = setup();
    normal.prerun(); normal.key(3);
    assert.deepEqual(normal.results, [verdict('buffered_edge',3,35)]);
    assert.deepEqual(normal.calls, []); // schema 1 never touches the clock.
});


const edgeFixture = (overrides={}) => setup({scan:0x26, ...overrides}, m => {
    m.timedTrial = '0123456789abcdef'.repeat(2); m.matchBufferedEdge = true;
});

test('one native buffered L down+up in the same poll, with multiple calls in its frame', () => {
    const f = edgeFixture();
    assert.equal(f.installed,true);
    f.prerun();
    f.key(3,{count:2,beforeKey:() => {
        f.edgeRecord(0,{data:0,tick:8,sequence:19}); f.poll({count:1});
        f.edgeRecord(0); f.edgeRecord(1,{data:0,tick:11,sequence:21}); f.poll({count:2});
    },afterKey:() => f.poll()}); // A later empty poll cannot erase the already matched KEY.
    assert.equal(f.results.length,1);
    assert.equal(f.results[0].schema,3);
    assert.deepEqual(f.results[0].fields.edge,{poll:1,slot:0});
    assert.deepEqual(Object.keys(f.results[0].fields.edge).sort(),['poll','slot']);
    assert.equal(f.results[0].fields.score_after,35);
    assert.equal(f.results[0].fields.motion,'unresolved');
});

test('a lone admitted down is enough for native identity, not for release', () => {
    const f = edgeFixture();
    f.prerun(); f.key(3,{beforeKey:() => {f.edgeRecord(0); f.poll({count:1});}});
    assert.deepEqual(f.results[0].fields.edge,{poll:0,slot:0});
    assert.equal(f.results[0].fields.release_observed,undefined);
});

test('refuse stale or different event, foreign keys, duplicates, or bad HRESULT', () => {
    const controls = [
        f => f.edgeRecord(0), // no qualified poll
        f => {f.edgeRecord(0); f.poll({count:1}); f.poll();}, // overwritten poll generation
        f => {f.edgeRecord(0); f.poll({count:1}); f.edgeRecord(0,{tick:11});},
        f => {f.edgeRecord(0); f.poll({count:1}); f.edgeRecord(0,{sequence:21});},
        f => {f.edgeRecord(0); f.poll({count:1}); f.edgeRecord(0,{data:0x81});},
        f => {f.edgeRecord(0); f.edgeRecord(1,{code:0x25,data:0}); f.poll({count:2});},
        f => {f.edgeRecord(0); f.edgeRecord(1,{sequence:21}); f.poll({count:2});},
        f => {f.edgeRecord(0,{data:0}); f.edgeRecord(1); f.poll({count:2});},
        f => {f.edgeRecord(0); f.poll({count:1}); f.poll({count:1});}, // exact replay
        f => {f.edgeRecord(0); f.poll({count:1,result:1});}, // overflow
        f => {f.edgeRecord(0); f.poll({count:1,result:0x8007001e});}, // device lost
    ];
    for (let i=0; i<controls.length; i++) {
        const f = edgeFixture();
        f.prerun(); f.key(3,{count:i>=5 && i<=7?2:1,beforeKey:() => controls[i](f)});
        assert.deepEqual(f.results,['context_unavailable'],'control '+i);
    }
    const extra = edgeFixture();
    extra.prerun(); extra.key(3,{beforeKey:() => {extra.edgeRecord(0); extra.poll({count:1});},
        afterKey:() => {extra.edgeRecord(0,{code:0x25}); extra.poll({count:1});}});
    assert.deepEqual(extra.results,['context_unavailable']);
});

test('edge opt-in requires typed L and a timed keyboard nonce', () => {
    for (const f of [edgeFixture({mode:'natural'}),edgeFixture({scan:0x25}),
        setup({scan:0x26},m => { m.matchBufferedEdge = true; })]) {
        assert.equal(f.installed,false);
        assert.deepEqual(f.results,[]);
    }
});
