// Observer only: the authenticated host owns process creation, digest and input.
'use strict';

const BASE = 0x400000, SIZE = 0x251000;
const START = 0x421be4, FRAME = 0x441200, KEY = 0x44183c, SCORE = 0x4410e8;
const FREE_PLAY = 0x4221d7, PERFORM = 0x43e9c8, BUFFERED = 0x4415d2, IMMEDIATE = 0x44162f;
const MISS = 0x4414c8, KEY_ZERO = 0x4418eb;
const POLL = 0x440e64, POLL_RETURN = 0x440e8b, PERFORM_POLL = 0x4415e8;
const KEYBOARD_GUID = [0x61,0x2b,0x1d,0x6f,0xa0,0xd5,0xcf,0x11,0xbf,0xc7,0x44,0x45,0x53,0x54,0,0];
const SCORERS = [KEY_ZERO, 0x441920, 0x441954, 0x441977];
const UNIT_SLOT = 0x5dc750, UNIT_GLOBAL = 0x5882d0, UNIT_TYPE = 0x589a78;
const MAX_CURSOR = 0x7fffffff;
const registered = [];
let stage = 'not_installed', installStage = 'not_installed';
let terminal = false;

const u8 = p => ptr(p).readU8();
const u32 = p => ptr(p).readU32();
const s32 = p => ptr(p).readS32();
const reg = (c, k) => c[k].toUInt32();
const ra = c => c.returnAddress.toUInt32();
const integer = (n, lo, hi) => Number.isInteger(n) && n >= lo && n <= hi;
const storage = (p, n) => (p & 3) === 0 && p >= 0x10000 && p <= 0x80000000 - n
    && (p + n <= BASE || p >= BASE + SIZE);

function record(value, keys) {
    return value !== null && typeof value === 'object' && !Array.isArray(value)
        && Object.keys(value).sort().join(',') === keys;
}

function valid(c) {
    const row = r => record(r, 'clock,index,lane') && integer(r.index, 0, c.count - 1)
        && integer(r.clock, 1, MAX_CURSOR - 14112) && integer(r.lane, 0, 7);
    return record(c, 'count,mode,next,scan,tag,target') && typeof c.mode === 'string' && /^(natural|keyboard|predictive)$/.test(c.mode) && typeof c.tag === 'string' && /^[A-Za-z0-9]{4}$/.test(c.tag)
        && integer(c.count, 2, 65536) && integer(c.scan, 0x1e, 0x27)
        && row(c.target) && row(c.next)
        && c.next.index === c.target.index + 1 && c.next.clock > c.target.clock;
}

function matches(p, expected) {
    const bytes = new Uint8Array(ptr(p).readByteArray(expected.length));
    return bytes.length === expected.length && bytes.every((b, i) => b === expected[i]);
}

function isCall(ret, target) {
    return u8(ret - 5) === 0xe8 && s32(ret - 4) === target - ret;
}

function invariant(test) {
    if (!test) throw new Error();
}

function typedUnit(unit) {
    return storage(unit, 0x4d10) && u32(UNIT_SLOT) === UNIT_GLOBAL && u32(UNIT_GLOBAL) === unit
        && u32(unit) === UNIT_TYPE;
}

function role(unit) {
    return typedUnit(unit) && u8(unit + 0x135) === 3 && u8(unit + 0x224) === 0
        && u8(unit + 0x225) === 0 && s32(unit + 0x238) === 0;
}

const chartTag = tag => [...tag].reduce((n, c, i) => (n | (c.charCodeAt(0) << (8 * i))) >>> 0, 0);
const rowAt = (chart, i) => chart + 28 * i;
const rowMatches = (p, r) => u32(p) === r.clock && s32(p + 0xc) === r.lane;
const ordinary = p => s32(p + 8) >= 0 && u8(p + 0x14) === 0;
const rowState = p => s32(p + 0x18);
const fresh = unit => s32(unit + 0x2018) === 0 && s32(unit + 0x2014) === 20
    && s32(unit + 0x201c) === 0;

function install(path, config, captureCanvas = false, firstLOpportunity = false, firstLKeyed = false, observed = false, retained = false) {
    installStage = 'module_scope';
    const module = Process.mainModule;
    const winPath = s => s.replace(/^\\\\\?\\/, '').toLowerCase();
    if (stage !== 'not_installed' || Process.platform !== 'windows' || Process.arch !== 'ia32'
        || Process.pointerSize !== 4 || module.base.toUInt32() !== BASE || module.size !== SIZE
        || typeof path !== 'string' || !/^[a-z]:\\.+\\sr\.exe$/i.test(winPath(path))
        || winPath(path) !== winPath(module.path))
        return false;
    installStage = 'profile_scope';
    if (!valid(config)) return false;
    // The input/score hook remains general. This optional canvas trial has its
    // own exact chart identity and must be staged by the authenticated host.
    if (typeof captureCanvas !== 'boolean' || (captureCanvas &&
        (config.tag !== 'SR01' || config.mode === 'predictive' || config.count !== 252
            || config.scan !== 0x26 || config.target.index !== 0 || config.target.lane !== 6
            || config.target.clock !== 869395 || config.next.index !== 1
            || config.next.clock !== 888294 || config.next.lane !== 5))) return false;
    if (typeof firstLOpportunity !== 'boolean' || typeof firstLKeyed !== 'boolean'
        || typeof observed !== 'boolean' || (observed && !firstLKeyed)
        || typeof retained !== 'boolean' || (retained && (!captureCanvas || config.mode !== 'natural'
            || firstLOpportunity || firstLKeyed || observed))
        || (firstLKeyed && !firstLOpportunity)
        || (firstLOpportunity && (!captureCanvas || config.mode !== (firstLKeyed ? 'keyboard' : 'natural'))))
        return false;
    const tag = chartTag(config.tag);
    const {target, next, count, scan, mode} = config;
    const predictive = mode === 'predictive';
    const forecast = {best: 0, inside_good: false, device_refused: false};
    const early = target.clock - 1764;
    let session = null, canvas = null, opportunity = null, coarse = false, frameSequence = 0;
    // Optional observed-only tail: completed native updates, NOT paint or consumed ticks.
    const MAX_TAIL_PERFORMS = 64;
    let tail = null;
    let keyed = null, uptime, coarseUptime, foreground, keyedOfferSent = false;
    // Optional only on the already-owned observed keyed trial. A failed
    // row/paint witness must never alter the judgment or independent optics.
    function paintScope(tid) {
        if (!session || session.thread !== tid || !session.capture) return null;
        const entry = terminal ? tail?.entered : session.frame;
        if (!entry) return null;
        const frame = terminal ? tail.frame : entry;
        if (!terminal && !(frame.award?.keyCommitted && frame.award.tier === 3
                && frame.award.after === 35)) return null;
        return {token:entry, frame, unit:frame.unit, chart:frame.chart, count, index:target.index,
            ebp:entry.ebp, ticks:entry.ticks, ordinal:terminal ? tail.next : 0,
            before:terminal ? entry.before : 5, thread:tid};
    }
    const rowPaint = observed && captureCanvas && typeof hySrRowPaint === 'function'
        ? hySrRowPaint(paintScope, s => !!session && session.thread === s.thread && sameFrame(s.frame)) : null;
    function finish(value) {
        if (!terminal) {
            stage = typeof value === 'string' ? value : 'complete';
            terminal = true;
            if (firstLKeyed && typeof value === 'string') {
                // Keep the admission result when the explicitly keyed trial
                // cannot yield a judgment. Only a proved expiry means missing.
                const source = (keyedOfferSent ? 'offered' : opportunity) || (value === 'native_timeout'
                    ? (coarse ? 'cadence_noncomparable' : 'missing') : 'unobserved');
                send({schema:1,event:'hy.rhythm.keyed-terminal',fields:{native:value,source}});
            } else send(value);
        }
    }
    const guarded = f => function() {
        if (!terminal) {
            try { f.call(this); } catch (_) { finish('context_unavailable'); }
        }
    };
    function hook(p, entry, exit, followup) {
        const start = guarded(entry), end = guarded(exit);
        // Only FRAME reads observation after terminal (START can invalidate its
        // lifetime). Input, poll, score and judgment
        // callbacks retain the original terminal guard.
        const observe = (normal, after) => function() {
            if (!terminal) return normal.call(this);
            if (tail && canvas.active()) {
                try { after.call(this); } catch (_) { tail = null; }
            }
        };
        registered.push(Interceptor.attach(ptr(p), followup ? {
            onEnter: observe(start, followup[0]), onLeave: observe(end, followup[1])
        } : {onEnter: start, onLeave: end}));
    }
    function context(invocation) {
        return session && session.thread === invocation.threadId && session.frame;
    }
    function sameFrame(frame) {
        const {unit, chart, row} = frame;
        return role(unit) && u32(unit + 0xbe0) === chart && s32(unit + 0xbe4) === count
            && u32(unit + 0x229) === tag && rowMatches(row, target)
            && rowMatches(rowAt(chart, next.index), next) && ordinary(row);
    }
    function tailEnter() {
        const c = this.context;
        invariant(this.threadId === session.thread && ra(this) === PERFORM
            && reg(c, 'eax') === tail.frame.unit && storage(reg(c, 'esp') - 0xa4, 0xa8)
            && tail.entered === null && tail.next < MAX_TAIL_PERFORMS
            && sameFrame(tail.frame) && rowState(tail.frame.row) === tail.state);
        const ticks = reg(c, 'edx');
        invariant(integer(ticks, 0, MAX_CURSOR));
        if (rowPaint) rowPaint.begin();
        this.tailEntry = tail.entered = {ticks, before: tail.state, ebp: reg(c,'esp')-4};
    }
    function tailLeave() {
        // A non-tail invocation or nested/changed receiver cannot bridge a gap.
        invariant(this.threadId === session.thread && this.tailEntry
            && this.tailEntry === tail.entered && sameFrame(tail.frame));
        const state = rowState(tail.frame.row);
        invariant(integer(state, 1, 5));
        if (rowPaint) rowPaint.finish(paintScope(this.threadId), state);
        tail.pending.push([tail.next++, this.tailEntry.ticks, this.tailEntry.before, state]);
        tail.state = state;
        tail.entered = null;
    }
    function tailHandoff(record, crop, enabled) {
        if (!tail) return;
        try {
            // One handoff may follow zero, one or several completed Performs.
            // Do not label any of them as the painted row. No unfinished or
            // unverified handoff can connect two observations.
            invariant(enabled && crop && tail.entered === null
                && sameFrame(tail.frame) && rowState(tail.frame.row) === tail.state);
            record.perform_tail = tail.pending;
            tail.pending = [];
        } catch (_) { tail = null; }
    }
    function distanceFor(frame, current) {
        invariant(integer(current, frame.previous, MAX_CURSOR));
        return target.clock <= frame.previous ? frame.previous - target.clock + 1
            : Math.max(0, target.clock - current);
    }
    function timing(frame, ebp) {
        invariant(ebp === frame.ebp);
        return distanceFor(frame, u32(ebp - 0x30));
    }
    const tierFor = d => d <= 1764 ? 3 : d <= 7056 ? 2 : d <= 14112 ? 1 : 0;

    function stableClock(unit) {
        const mode = u8(unit + 0x218), stream = u32(unit + 0xbec);
        invariant(integer(mode, 0, 1) && (mode === 0 || stream !== 0));
        const clock = mode === 0 ? 'timer' : 'stream';
        if (!session.clock) {
            session.clock = clock;
            session.stream = mode === 0 ? 0 : stream;
        }
        invariant(session.clock === clock && (mode === 0 || session.stream === stream));
    }

    function keyboardBinding(unit) {
        const device = u32(unit + 0x248);
        invariant(storage(device, 4));
        const vtable = u32(device);
        invariant(integer(vtable, 0x10000, 0x7fffffd4) && (vtable & 3) === 0);
        const entry = u32(vtable + 0x28);
        const module = Process.findModuleByAddress(ptr(entry));
        invariant(module && /^dinput8?\.dll$/i.test(module.name)
            && /[\\/](?:syswow64|system32)[\\/]dinput8?\.dll$/i.test(module.path));
        return {device, vtable, entry};
    }

    function sameKeyboard(unit, {device, vtable, entry}) {
        return u32(unit + 0x248) === device && u32(device) === vtable && u32(vtable + 0x28) === entry;
    }

    function bindKeyedClocks() {
        if (uptime) return;
        const bind = (p, result, args) => new NativeFunction(p, result, args,
            {abi:'stdcall', scheduling:'exclusive', traps:'none'});
        const kernel = Process.getModuleByName('kernel32.dll');
        const load = bind(kernel.getExportByName('LoadLibraryExW'), 'pointer', ['pointer','pointer','uint']);
        const resolve = bind(kernel.getExportByName('GetProcAddress'), 'pointer', ['pointer','pointer']);
        const dll = observed ? 'winmm.dll' : 'api-ms-win-core-realtime-l1-1-1.dll';
        const api = load(Memory.allocUtf16String(dll), ptr(0), 0x800);
        invariant(!api.isNull()); // LOAD_LIBRARY_SEARCH_SYSTEM32, no application-path fallback.
        const address = resolve(api, Memory.allocUtf8String(observed ? 'timeGetTime' : 'QueryInterruptTimePrecise'));
        invariant(!address.isNull());
        const path = p => p.replace(/\\/g, '/').replace(/^\/\/\?\//, '').toLowerCase();
        const root = /^(.+)\/(?:system32|syswow64)\/kernel32\.dll$/.exec(path(kernel.path))?.[1];
        const systemClock = p => {
            const backing = Process.findModuleByAddress(p), file = backing && path(backing.path);
            return root && file && file.startsWith(root + '/')
                && /^(?:system32|syswow64)\/[^/]+\.dll$/.test(file.slice(root.length + 1));
        };
        invariant(systemClock(address));
        foreground = bind(Process.getModuleByName('user32.dll').getExportByName('GetForegroundWindow'),
            'pointer', []);
        if (observed) {
            uptime = bind(address, 'uint32', []);
            // Optional independently sampled system clock, not a replacement
            // for the native clock or a strict timestamp fence.
            try {
                const coarseAddress = kernel.getExportByName('GetTickCount');
                if (systemClock(coarseAddress)) coarseUptime = bind(coarseAddress, 'uint32', []);
            } catch (_) {}
        } else {
            const clock = bind(address, 'void', ['pointer']);
            const slot = Memory.alloc(8);
            uptime = () => {
                clock(slot);
                return Number(BigInt(slot.readU64().toString()) / 10000n & 0xffffffffn);
            };
        }
    }

    function clockSample() {
        if (!coarseUptime) return [uptime()];
        let before = null, after = null;
        try { before = coarseUptime(); } catch (_) {}
        const tick = uptime();
        try { after = coarseUptime(); } catch (_) {}
        return [tick, integer(before, 0, 0xffffffff) && before === after ? before : null];
    }

    // Existing read-only site after GetDeviceData returned, not the next poll.
    function observePoll() {
        const frame = context(this);
        const c = this.context, esp = reg(c, 'esp');
        if (!frame || esp !== frame.ebp - 0xb8 || u32(esp + 8) !== PERFORM_POLL) return;
        invariant(reg(c, 'ebp') === frame.ebp && reg(c, 'ebx') === frame.unit
            && sameFrame(frame) && frame.poll === undefined && frame.award?.trigger !== 'buffered_edge');
        const current = u32(frame.ebp - 0x30);
        // The canary needs only a whole positive early-GREAT step. It is
        // supplemental: an invalid poll never changes native timeout scoring.
        if (firstLOpportunity && !(frame.previous < current && current <= target.clock)) return;
        const tier = tierFor(distanceFor(frame, current));
        stableClock(frame.unit);
        frame.poll = current;

        if (reg(c, 'eax') !== 0) {
            if (firstLOpportunity) opportunity = 'refused';
            else if (tier !== 0) forecast.device_refused = true; // includes buffer overflow
            return;
        }
        const count = u32(esp);
        invariant(integer(count, 0, 32));
        if (count !== 0) {
            if (firstLOpportunity) opportunity = 'refused';
            else finish('predictive_input_seen');
            return;
        }

        if (!tier || frame.award || u32(frame.unit + 0x1c14 + target.lane * 4) !== target.index)
            return;
        invariant(rowState(frame.row) === 0 && fresh(frame.unit)
            && s32(frame.unit + 0x1c8c + target.lane * 4) === tier);
        const binding = keyboardBinding(frame.unit);
        if (firstLOpportunity) {
            invariant(tier === 3);
            const sampled_us = canvas.now();
            frame.opportunity = {...binding, sampled_us};
            if (firstLKeyed) {
                bindKeyedClocks();
                const window = foreground().toUInt32(), [tick, coarseTick] = clockSample();
                if (!integer(window, 1, 0xffffffff)) { opportunity = 'foreground_refused'; return; }
                Object.assign(frame.opportunity, {window, tick, coarseTick});
            }
            return;
        }
        forecast.best = Math.max(forecast.best, tier);
        // A coarse update spanning the entire GOOD window may still generate
        // GREAT by interval geometry, but is not a measured interior interval.
        if (frame.previous >= target.clock - 7056 && current <= target.clock + 7055
            && current > frame.previous) forecast.inside_good = true;
    }

    // After one offered clean sample, capture only this owned keyboard's next
    // bounded polls. Never consume, inject, or rewrite the device's buffer.
    function edgeAt(unit, slot) {
        const p = unit + 0x1d04 + 16 * slot; // KEY's ESI is p + 4 (dwData).
        return [u32(p), (u8(p + 4) & 0x80) !== 0, u32(p + 8), u32(p + 12)];
    }

    function keyedPoll() {
        const frame = context(this), c = this.context, esp = reg(c, 'esp');
        if (!frame || esp !== frame.ebp - 0xb8 || u32(esp + 8) !== PERFORM_POLL) return;
        invariant(reg(c, 'ebp') === frame.ebp && reg(c, 'ebx') === frame.unit && sameFrame(frame)
            && reg(c, 'eax') === 0 && keyed.polls.length < 12 && !keyed.closed
            && sameKeyboard(frame.unit, keyed) && foreground().toUInt32() === keyed.window);
        stableClock(frame.unit);
        const current = u32(frame.ebp - 0x30), n = u32(esp);
        invariant(integer(current, frame.previous, MAX_CURSOR) && integer(n, 0, 2)
            && (frame.poll === undefined || frame.poll === current));
        const edges = Array.from({length:n}, (_, i) => edgeAt(frame.unit, i));
        invariant(edges.every(e => e[0] === scan));
        frame.poll = current;
        const [tick, coarseTick] = clockSample();
        const row = [frame.sequence, frame.ordinal++, tick, canvas.now(), edges];
        if (coarseUptime) row.push(coarseTick);
        frame.keyPoll = row;
        keyed.polls.push(row);
        if (n === 0 && frame.award) keyed.closed = true;
    }

    function opportunityCommit(frame, current) {
        const previous = frame.previous;
        if (!integer(current, previous, MAX_CURSOR)
                || (session.opportunityCursor ?? previous) !== previous
                || (frame.opportunity && frame.poll !== current)) {
            opportunity = 'refused';
            return;
        }
        session.opportunityCursor = current;
        if (previous < target.clock && current > early && current - previous > 1764) coarse = true;
        if (!(early <= previous && previous < current && current <= target.clock)) return;
        try {
            invariant(!frame.award && frame.poll === current && frame.opportunity);
            const {device, vtable, entry, sampled_us} = frame.opportunity;
            invariant(fresh(frame.unit) && sameKeyboard(frame.unit, frame.opportunity)
                && integer(session.thread, 1, 0xffffffff) && integer(frame.sequence, 1, 0xffffffff));
            const age = canvas.now() - sampled_us;
            invariant(Number.isSafeInteger(age) && age >= 0);
            opportunity = age <= 8000 ? 'offered' : 'stale';
            if (opportunity === 'offered') {
                const fields = {worker:session.thread, sequence:frame.sequence, sampled_us, previous, current};
                if (firstLKeyed) {
                    const {window,tick,coarseTick} = frame.opportunity;
                    if (foreground().toUInt32() !== window) { opportunity = 'foreground_refused'; return; }
                    keyed = {device,vtable,entry,window,current,closed:false,
                        polls:[[frame.sequence,0,tick,sampled_us,[]]]};
                    Object.assign(fields,{window,tick});
                    if (observed) {
                        fields.clock = coarseUptime ? 'winmm_coarse' : 'winmm';
                        if (coarseUptime) {
                            fields.coarse_tick = coarseTick;
                            keyed.polls[0].push(coarseTick);
                        }
                    }
                }
                send({schema:1, event:'hy.rhythm.first-l-opportunity', fields});
                if (firstLKeyed) keyedOfferSent = true;
            }
        } catch (_) { opportunity = 'refused'; }
    }

    try {
        // Fixed functional stage only; no exception strings, addresses or bytes.
        installStage = 'session_site';
        if (!matches(START, [0x55,0x8b,0xec,0x83,0xc4,0xc8,0x53,0x56,0x57])
            || !isCall(FREE_PLAY, START)) return false;
        installStage = 'perform_site';
        if (!matches(FRAME, [0x55,0x8b,0xec,0x81,0xc4,0x60,0xff,0xff,0xff,0x53,0x56,0x57])
            || !isCall(PERFORM, FRAME)) return false;
        installStage = 'key_site';
        if (!matches(KEY, [0x53,0x56,0x8b,0xf2,0x8b,0xd8,0x57,0x55])
            || !isCall(BUFFERED, KEY) || !isCall(IMMEDIATE, KEY)) return false;
        installStage = 'score_site';
        if (!matches(SCORE, [0x53,0x56,0x8b,0xd8,0x33,0xc0,0x83,0xfa,0x03])
            || !matches(0x4414eb, [0xc7,0x46,0x18,0x01,0x00,0x00,0x00])
            || !matches(0x44189f, [0xc7,0x44,0xaa,0x18,0x05,0x00,0x00,0x00])
            || ![MISS, ...SCORERS].every(ret => isCall(ret, SCORE))) return false;
        installStage = 'lane_mapping';
        if (s32(0x57dc7c + scan * 4) !== target.lane) return false;
        installStage = 'keyboard_site';
        if ((predictive || firstLOpportunity) && (!isCall(PERFORM_POLL, POLL)
            || !matches(POLL, [0x53,0x51,0x8b,0xd8,0xc7,0x04,0x24,0x20,0,0,0])
            || !matches(POLL_RETURN-3, [0xff,0x50,0x28,0x3d,0x1e,0,0x07,0x80,0x74,0x07])
            || !matches(0x441819, [0x8b,0x4d,0xd0,0x89,0x8b,0xf0,0x0b,0,0])
            || !matches(0x43a6d5, [0x6a,0,0x8d,0x93,0x48,0x02,0,0,0x52,0x68,0xc0,0xd7,0x5c,0,0x68,0x20,0xd7,0x5c,0])
            || !matches(0x5cd720, KEYBOARD_GUID)))
            return false;
        installStage = 'keyboard_attach';
        if (predictive || firstLOpportunity)
            registered.push(Interceptor.attach(ptr(POLL_RETURN), firstLOpportunity ? function() {
                if (terminal) return;
                if (keyed) {
                    try { keyedPoll.call(this); } catch (_) { finish('context_unavailable'); }
                } else if (!opportunity && context(this)?.wantOpportunity) {
                    try { observePoll.call(this); } catch (_) { opportunity = 'refused'; }
                }
            } : guarded(observePoll)));
        if (captureCanvas) {
            installStage = 'canvas_clock';
            canvas = hySrCanvasTrace();
            installStage = 'canvas_site';
            const enabled = tid => !!session && session.capture && session.thread === tid
                && canvas.active() && typedUnit(session.unit) && u8(session.unit + 0x135) === 3
                && u32(session.unit + 0xbe0) === session.chart && u32(session.unit + 0x229) === tag;
            registered.push(...hySrCanvas(canvas.now, enabled, (record, crop, tid) => {
                let cursor;
                try {
                    // Exact chart already joined; this is its committed timing
                    // cursor for horizontal alignment, not a rendered X/Y list.
                    if (crop && enabled(tid)) cursor = u32(session.unit + 0xbf0);
                } catch (_) { /* No optical match without the frame's cursor. */ }
                if (terminal && tail) {
                    try { tailHandoff(record, crop, enabled(tid)); }
                    catch (_) { tail = null; }
                }
                if (record.row_paint && (!record.perform_tail?.length
                    || record.perform_tail[record.perform_tail.length-1][0] !== record.row_paint[0]))
                    delete record.row_paint;
                canvas.frame(record, crop, cursor);
            }, phase => { installStage = phase; }, rowPaint)());
        }
        installStage = 'rhythm_attach';
        hook(START, function() {
            if (ra(this) !== FREE_PLAY || reg(this.context, 'edx') !== 1) return;
            invariant(session === null);
            if (firstLKeyed) {
                try { bindKeyedClocks(); } catch (_) { finish('first_l_observer_clock_unavailable'); return; }
            }
            session = {thread: this.threadId, first: true, frame: null};
            this.session = session;
            stage = 'free_play_entered';
        }, function() {
            if (this.session && session === this.session)
                finish(this.session.first ? 'phase_unobserved' : 'trial_unobserved');
        }, observed ? [() => { tail = null; if (rowPaint) rowPaint.begin(); },
            () => { tail = null; if (rowPaint) rowPaint.begin(); }] : null);
        hook(FRAME, function() {
            if (ra(this) !== PERFORM || !session || session.thread !== this.threadId) return;
            const unit = reg(this.context, 'eax');
            const esp = reg(this.context, 'esp');
            invariant(session.frame === null && role(unit) && storage(esp - 0xa4, 0xa8));
            const chart = u32(unit + 0xbe0);
            invariant(storage(chart, 28 * count));
            const frame = {unit, chart, ebp: esp - 4, row: rowAt(chart, target.index), key: null,
                award: null, previous: u32(unit + 0xbf0)};
            if (observed && this.context.edx) {
                const ticks = reg(this.context, 'edx');
                if (integer(ticks, 0, MAX_CURSOR)) {
                    frame.ticks = ticks;
                    frame.tickBucket = Math.min(ticks, 4);
                }
            }
            invariant(sameFrame(frame) && integer(frame.previous, 0, MAX_CURSOR));
            if (session.first) {
                frame.initial = true;
                invariant(frame.previous === 0 && rowState(frame.row) === 0 && fresh(unit));
                for (let i = 0; i < target.index; i++) invariant(!ordinary(rowAt(chart, i)));
                session.first = false;
                session.unit = unit;
                session.chart = chart;
                stage = 'perform_verified';
            }
            invariant(unit === session.unit && chart === session.chart && rowState(frame.row) === 0);
            if (predictive) invariant(session.committed === undefined || session.committed === frame.previous);
            if (firstLOpportunity && (!opportunity || keyed)) {
                frame.sequence = ++frameSequence;
                frame.wantOpportunity = !opportunity && early <= frame.previous && frame.previous < target.clock;
                if (keyed) {
                    invariant(keyed.current === frame.previous);
                    frame.ordinal = 0;
                }
            }
            if (rowPaint) rowPaint.begin();
            session.frame = this.frame = frame;
        }, function() {
            const frame = context(this);
            if (!this.frame || this.frame !== frame) return;
            const paint = rowPaint ? paintScope(this.threadId) : null;
            session.frame = null;
            invariant(sameFrame(frame) && frame.key === null);
            if (predictive) {
                invariant(frame.poll !== undefined && u32(frame.unit + 0xbf0) === frame.poll);
                session.committed = frame.poll;
            }
            if (canvas) {
                const current = u32(frame.unit + 0xbf0);
                if (current >= target.clock - 17640) session.capture = true;
                if (keyed) {
                    invariant(frame.keyPoll && frame.keyPoll[4].length === 0 && current === frame.poll);
                    keyed.current = current;
                }
                if (firstLOpportunity && !opportunity && !frame.award) opportunityCommit(frame, current);
            }
            if (!frame.award) {
                invariant(rowState(frame.row) === 0);
                if (retained && frame.initial) {
                    invariant(fresh(frame.unit) && integer(u32(frame.unit + 0xbf0), 0, target.clock - 1));
                    // Existing actual first Perform return, not the entry's latched progress stage.
                    // Worker identity stays inside the owned host's private join.
                    send({schema: 1, event: 'hy.rhythm.perform',
                        fields: {selection: config.tag, phase: 3, worker: session.thread}});
                }
                return;
            }
            const a = frame.award;
            invariant(a.trigger === 'timeout' ? rowState(frame.row) === 1 : a.keyCommitted);
            if (predictive) {
                invariant(a.trigger === 'timeout');
                finish({schema: 1, event: 'hy.rhythm.key-window', fields: {
                    clock_source: session.clock,
                    best_clean_candidate: ['none', 'bad', 'good', 'great'][forecast.best],
                    interior_good_interval: forecast.inside_good,
                    device_refused: forecast.device_refused,
                    timing: 'future_poll_unbounded'
                }});
                return;
            }
            if ((mode === 'natural') !== (a.trigger === 'timeout')) {
                finish(firstLKeyed ? 'native_timeout' : 'trial_mismatch');
                return;
            }
            const fields = {trigger: a.trigger, tier: a.tier, score_before: a.before,
                score_after: a.after, motion: 'unresolved'};
            if (firstLKeyed) {
                invariant(keyed?.closed && a.tier === 3 && a.after === 35 && a.edge
                    && a.inputUs < a.timeUs && foreground().toUInt32() === keyed.window
                    && sameKeyboard(frame.unit, keyed));
                fields.keyed_receipt = {worker:session.thread, window:keyed.window,
                    polls:keyed.polls, consumed:a.edge, input_us:a.inputUs, judgment_us:a.timeUs};
                if (observed) {
                    fields.keyed_receipt.clock = coarseUptime ? 'winmm_coarse' : 'winmm';
                    // Same verified exact row and same Perform return. A state
                    // read is not proof of row placement or an actual paint.
                    const state = rowState(frame.row);
                    if (integer(frame.tickBucket, 0, 4) && integer(state, 1, 5)) {
                        fields.keyed_receipt.hit_phase = [frame.tickBucket, state];
                        if (canvas && session.capture && canvas.active()) {
                            if (rowPaint) rowPaint.finish(paint, state);
                            tail = {frame: {unit: frame.unit, chart: frame.chart, row: frame.row},
                                state, entered: null, next: 1,
                                pending: [[0, frame.ticks, 0, state]]};
                        }
                    }
                }
            } else if (firstLOpportunity) {
                fields.opportunity = opportunity || (coarse ? 'cadence_noncomparable' : 'missing');
            }
            if (canvas) canvas.judgment(a.inputUs, a.timeUs, a.after - a.before);
            finish({schema: 1, event: 'hy.rhythm.judgment', fields});
        }, observed ? [tailEnter, tailLeave] : null);
        hook(KEY, function() {
            const frame = context(this), ret = ra(this);
            if (!frame || (ret !== BUFFERED && ret !== IMMEDIATE)) return;
            const c = this.context, lane = reg(c, 'edx');
            invariant(reg(c, 'eax') === frame.unit && integer(lane, 0, 29));
            const index = s32(frame.unit + 0x1c14 + lane * 4);
            if (index !== target.index) return;
            // Other device or target consumption during this tracking window is
            // not evidence of a buffered keyboard observation.
            invariant(ret === BUFFERED && frame.key === null && frame.award === null
                && lane === target.lane && sameFrame(frame) && rowState(frame.row) === 0);
            const data = reg(c, 'esi'), offset = data - (frame.unit + 0x1d08);
            const recordIndex = reg(c, 'edi'), count = s32(frame.ebp - 0x44);
            invariant(integer(count, 1, 32) && recordIndex < count && offset === 16 * recordIndex
                && u32(data - 4) === scan && (u8(data) & 0x80) === 0x80);
            const tier = s32(frame.unit + 0x1c8c + 4 * lane);
            const distance = timing(frame, reg(c, 'ebp'));
            invariant(tier === tierFor(distance)
                && integer(tier, 1, 3));
            frame.key = this.key = {tier, inputUs: canvas ? canvas.now() : undefined};
            if (firstLKeyed) {
                invariant(tier === 3 && keyed && frame.keyPoll && frame.poll === u32(frame.ebp - 0x30)
                    && count === frame.keyPoll[4].length && foreground().toUInt32() === keyed.window
                    && sameKeyboard(frame.unit, keyed));
                const edge = edgeAt(frame.unit, recordIndex);
                invariant(frame.keyPoll[4][recordIndex]?.every((v,i) => v === edge[i]));
                this.key.edge = [frame.sequence, frame.keyPoll[1], recordIndex, edge];
            }
        }, function() {
            if (!this.key) return;
            const frame = context(this);
            invariant(frame && frame.key === this.key && frame.award && frame.award.trigger === 'buffered_edge'
                && rowState(frame.row) === 5 && s32(frame.unit + 0x1c8c + 4 * target.lane) === -1);
            frame.key = null;
            frame.award.keyCommitted = true;
            if (firstLKeyed) frame.award.edge = this.key.edge;
        });
        hook(SCORE, function() {
            const frame = context(this), ret = ra(this);
            if (!frame || (ret !== MISS && !SCORERS.includes(ret))) return;
            const c = this.context;
            invariant(reg(c, 'eax') === frame.unit);
            const tier = reg(c, 'edx');
            if (ret === MISS) {
                const ebp = reg(c, 'ebp');
                invariant(ebp === frame.ebp);
                if (s32(ebp - 0x3c) !== target.index) return;
                invariant(tier === 0 && frame.award === null && frame.key === null && sameFrame(frame)
                    && reg(c, 'esi') === frame.row && reg(c, 'ebx') === frame.unit
                    && rowState(frame.row) === 0 && frame.previous >= target.clock && timing(frame, ebp) > 14112);
                this.award = {trigger: 'timeout', tier, before: s32(frame.unit + 0x2018)};
            } else {
                if (!frame.key) return;
                invariant(tier === frame.key.tier && SCORERS[tier] === ret && frame.award === null
                    && sameFrame(frame) && reg(c, 'ebx') === frame.unit
                    && reg(c, 'ebp') === 7 * target.index && reg(c, 'edi') === target.index
                    && reg(c, 'esi') === target.lane && rowState(frame.row) === 5);
                this.award = {trigger: 'buffered_edge', tier, before: s32(frame.unit + 0x2018)};
            }
            invariant(fresh(frame.unit));
            this.frame = frame;
        }, function() {
            if (!this.award) return;
            const frame = context(this);
            invariant(frame === this.frame && frame.award === null && sameFrame(frame));
            this.award.after = s32(frame.unit + 0x2018);
            if (canvas) {
                this.award.timeUs = canvas.now();
                this.award.inputUs = frame.key?.inputUs;
            }
            invariant(this.award.before === 0 && this.award.after === [0, 0, 8, 35][this.award.tier]);
            frame.award = this.award;
        });
        installStage = 'flush';
        Interceptor.flush();
        stage = 'waiting_free_play';
        installStage = 'ready';
        return true;
    } catch (_) {
        for (const item of registered.splice(0)) item.detach();
        stage = 'install_refused';
        return false;
    }
}

rpc.exports = {install, progress: () => stage, installStatus: () => installStage};
