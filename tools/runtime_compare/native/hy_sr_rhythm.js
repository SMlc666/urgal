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
let stage = 'not_installed';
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

// Existing checked hooks bracket the score write; no clock is sampled on
// the host's receipt-arrival path. QPC values cross JSON as exact decimals.
function commitClock() {
    const kernel = Process.getModuleByName('kernel32.dll');
    const options = {abi: 'stdcall', scheduling: 'exclusive', traps: 'none'};
    const bind = name => new NativeFunction(kernel.getExportByName(name), 'int', ['pointer'], options);
    const counter = bind('QueryPerformanceCounter');
    const frequency = bind('QueryPerformanceFrequency');
    const storage = Memory.alloc(8);
    const sample = f => {
        invariant(f(storage) !== 0);
        const value = storage.readS64().toString();
        invariant(BigInt(value) > 0n);
        return value;
    };
    const hz = sample(frequency);
    return {hz, now: () => sample(counter)};
}

function install(path, config, timedTrial = null, matchBufferedEdge = false) {
    const module = Process.mainModule;
    const winPath = s => s.replace(/^\\\\\?\\/, '').toLowerCase();
    if (stage !== 'not_installed' || Process.platform !== 'windows' || Process.arch !== 'ia32'
        || Process.pointerSize !== 4 || module.base.toUInt32() !== BASE || module.size !== SIZE
        || typeof path !== 'string' || !/^[a-z]:\\.+\\sr\.exe$/i.test(winPath(path))
        || winPath(path) !== winPath(module.path) || !valid(config)
        || typeof matchBufferedEdge !== 'boolean'
        || (matchBufferedEdge && (timedTrial === null || config.scan !== 0x26))
        || (timedTrial !== null && (config.mode !== 'keyboard' || typeof timedTrial !== 'string'
            || timedTrial.length !== 32 || !/^[0-9a-f]{32}$/.test(timedTrial) || /^0+$/.test(timedTrial))))
        return false;
    const tag = chartTag(config.tag);
    const {target, next, count, scan, mode} = config;
    const predictive = mode === 'predictive';
    const forecast = {best: 0, inside_good: false, device_refused: false};
    let session = null, clock = null;
    function finish(value) {
        if (!terminal) {
            stage = typeof value === 'string' ? value : 'complete';
            terminal = true;
            send(value);
        }
    }
    const guarded = f => function() {
        if (!terminal) {
            try { f.call(this); } catch (_) { finish('context_unavailable'); }
        }
    };
    function hook(p, entry, exit) {
        registered.push(Interceptor.attach(ptr(p), {onEnter: guarded(entry), onLeave: guarded(exit)}));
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

    function pollDevice(frame) {
        const device = u32(frame.unit + 0x248);
        invariant(storage(device, 4));
        const vtable = u32(device);
        invariant(integer(vtable, 0x10000, 0x7fffffd4) && (vtable & 3) === 0);
        const entry = u32(vtable + 0x28);
        const module = Process.findModuleByAddress(ptr(entry));
        invariant(module && /^dinput8?\.dll$/i.test(module.name)
            && /[\\/](?:syswow64|system32)[\\/]dinput8?\.dll$/i.test(module.path));
        return [device, vtable, entry];
    }

    const sameWords = (a, b) => a && b && a.every((word, i) => word === b[i]);
    const edgeWords = data => Object.freeze([u32(data - 4), u32(data), u32(data + 4), u32(data + 8)]);

    function observeBufferedEdge(frame, c, esp) {
        // This is the checked return site. Non-OK may contain arbitrary output;
        // refuse without touching count or payload (including buffer overflow).
        invariant(reg(c, 'eax') === 0 && frame.key === null && sameFrame(frame));
        const count = u32(esp);
        const ordinal = frame.edgePoll ? frame.edgePoll.ordinal + 1 : 0;
        invariant(integer(count, 0, 32) && integer(ordinal, 0, 63));
        const device = pollDevice(frame);
        if (session.edgeDevice) invariant(sameWords(device, session.edgeDevice));
        else session.edgeDevice = device;

        // One down, optionally followed by its up in this same buffer. Keep
        // only the down copy. A new return invalidates a previous poll's slots.
        let edge = null, slot = -1, admitted = count <= 2;
        for (let i = 0; i < count; ++i) {
            const data = frame.unit + 0x1d08 + 16 * i;
            if (u32(data - 4) !== scan) admitted = false;
            else if (u8(data) & 0x80) {
                const copy = edgeWords(data);
                if (frame.downSeen || sameWords(copy, session.lastDown)) admitted = false;
                frame.downSeen = true;
                session.lastDown = copy;
                edge = copy;
                slot = i;
            } else if (i !== count - 1) admitted = false;
        }
        if (!admitted) frame.edgeAmbiguous = true;
        frame.edgePoll = {ordinal, count, slot, edge: admitted ? edge : null};
    }

    // This is after GetDeviceData returned, not the next poll.
    function observePoll() {
        const frame = context(this);
        const c = this.context, esp = reg(c, 'esp');
        if (!frame || esp !== frame.ebp - 0xb8 || u32(esp + 8) !== PERFORM_POLL) return;
        invariant(reg(c, 'ebp') === frame.ebp && reg(c, 'ebx') === frame.unit && sameFrame(frame));
        if (matchBufferedEdge) {
            observeBufferedEdge(frame, c, esp);
            return;
        }
        invariant(frame.poll === undefined && frame.award?.trigger !== 'buffered_edge');
        const current = u32(frame.ebp - 0x30);
        const tier = tierFor(distanceFor(frame, current));
        const mode = u8(frame.unit + 0x218), stream = u32(frame.unit + 0xbec);
        invariant(integer(mode, 0, 1) && (mode === 0 || stream !== 0));
        const clock = mode === 0 ? 'timer' : 'stream';
        if (!session.clock) {
            session.clock = clock;
            session.stream = mode === 0 ? 0 : stream;
        }
        invariant(session.clock === clock && (mode === 0 || session.stream === stream));
        frame.poll = current;

        if (reg(c, 'eax') !== 0) {
            if (tier !== 0) forecast.device_refused = true; // includes buffer overflow
            return;
        }
        const count = u32(esp);
        invariant(integer(count, 0, 32));
        if (count !== 0) {
            finish('predictive_input_seen'); // never attribute one edge of an unknown/double dose
            return;
        }

        if (!tier || frame.award || u32(frame.unit + 0x1c14 + target.lane * 4) !== target.index)
            return;
        invariant(rowState(frame.row) === 0 && fresh(frame.unit)
            && s32(frame.unit + 0x1c8c + target.lane * 4) === tier);
        pollDevice(frame);
        forecast.best = Math.max(forecast.best, tier);
        // A coarse update spanning the entire GOOD window may still generate
        // GREAT by interval geometry, but is not a measured interior interval.
        if (frame.previous >= target.clock - 7056 && current <= target.clock + 7055
            && current > frame.previous) forecast.inside_good = true;
    }

    try {
        if (!matches(START, [0x55,0x8b,0xec,0x83,0xc4,0xc8,0x53,0x56,0x57])
            || !matches(FRAME, [0x55,0x8b,0xec,0x81,0xc4,0x60,0xff,0xff,0xff,0x53,0x56,0x57])
            || !matches(KEY, [0x53,0x56,0x8b,0xf2,0x8b,0xd8,0x57,0x55])
            || !matches(SCORE, [0x53,0x56,0x8b,0xd8,0x33,0xc0,0x83,0xfa,0x03])
            || !matches(0x4414eb, [0xc7,0x46,0x18,0x01,0x00,0x00,0x00])
            || !matches(0x44189f, [0xc7,0x44,0xaa,0x18,0x05,0x00,0x00,0x00])
            || !isCall(FREE_PLAY, START) || !isCall(PERFORM, FRAME)
            || !isCall(BUFFERED, KEY) || !isCall(IMMEDIATE, KEY)
            || ![MISS, ...SCORERS].every(ret => isCall(ret, SCORE))
            || s32(0x57dc7c + scan * 4) !== target.lane)
            return false;
        if ((predictive || matchBufferedEdge) && (!isCall(PERFORM_POLL, POLL)
            || !matches(POLL, [0x53,0x51,0x8b,0xd8,0xc7,0x04,0x24,0x20,0,0,0])
            || !matches(POLL_RETURN-3, [0xff,0x50,0x28,0x3d,0x1e,0,0x07,0x80,0x74,0x07])
            || !matches(0x441819, [0x8b,0x4d,0xd0,0x89,0x8b,0xf0,0x0b,0,0])
            || !matches(0x43a6d5, [0x6a,0,0x8d,0x93,0x48,0x02,0,0,0x52,0x68,0xc0,0xd7,0x5c,0,0x68,0x20,0xd7,0x5c,0])
            || !matches(0x5cd720, KEYBOARD_GUID)))
            return false;
        if (timedTrial !== null) clock = commitClock();
        if (predictive || matchBufferedEdge) registered.push(Interceptor.attach(ptr(POLL_RETURN), guarded(observePoll)));
        hook(START, function() {
            if (ra(this) !== FREE_PLAY || reg(this.context, 'edx') !== 1) return;
            invariant(session === null);
            session = {thread: this.threadId, first: true, frame: null, serial: 0};
            this.session = session;
            stage = 'free_play_entered';
        }, function() {
            if (this.session && session === this.session)
                finish(this.session.first ? 'phase_unobserved' : 'trial_unobserved');
        });
        hook(FRAME, function() {
            if (ra(this) !== PERFORM || !session || session.thread !== this.threadId) return;
            const unit = reg(this.context, 'eax');
            const esp = reg(this.context, 'esp');
            invariant(session.frame === null && role(unit) && storage(esp - 0xa4, 0xa8));
            const chart = u32(unit + 0xbe0);
            invariant(storage(chart, 28 * count));
            const frame = {unit, chart, ebp: esp - 4, row: rowAt(chart, target.index), key: null,
                award: null, previous: u32(unit + 0xbf0)};
            invariant(sameFrame(frame) && integer(frame.previous, 0, MAX_CURSOR));
            if (session.first) {
                invariant(frame.previous === 0 && rowState(frame.row) === 0 && fresh(unit));
                for (let i = 0; i < target.index; i++) invariant(!ordinary(rowAt(chart, i)));
                session.first = false;
                session.unit = unit;
                session.chart = chart;
                stage = 'perform_verified';
            }
            invariant(unit === session.unit && chart === session.chart && rowState(frame.row) === 0);
            if (predictive) invariant(session.committed === undefined || session.committed === frame.previous);
            if (clock) {
                frame.serial = ++session.serial;
                invariant(integer(frame.serial, 1, 0x7fffffff));
            }
            session.frame = this.frame = frame;
        }, function() {
            const frame = context(this);
            if (!this.frame || this.frame !== frame) return;
            session.frame = null;
            invariant(sameFrame(frame) && frame.key === null);
            if (predictive) {
                invariant(frame.poll !== undefined && u32(frame.unit + 0xbf0) === frame.poll);
                session.committed = frame.poll;
            }
            if (!frame.award) {
                invariant(rowState(frame.row) === 0);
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
                finish('trial_mismatch');
                return;
            }
            const fields = {trigger: a.trigger, tier: a.tier, score_before: a.before,
                score_after: a.after, motion: 'unresolved'};
            if (clock) {
                invariant(a.keyCommitted && a.lower && a.upper);
                const commit = {...fields, trial: timedTrial, generation: 1, frame: frame.serial, target,
                    clock: {domain: 'windows.qpc', frequency: clock.hz, lower: a.lower, upper: a.upper}};
                if (matchBufferedEdge) {
                    invariant(a.edge && !frame.edgeAmbiguous);
                    finish({schema: 3, event: 'hy.rhythm.key-commit', fields: {...commit, edge: a.edge}});
                } else finish({schema: 2, event: 'hy.rhythm.key-commit', fields: commit});
            } else finish({schema: 1, event: 'hy.rhythm.judgment', fields});
        });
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
            let edge;
            if (matchBufferedEdge) {
                const poll = frame.edgePoll;
                invariant(!frame.edgeAmbiguous && poll && poll.edge && poll.count === count && poll.slot === recordIndex
                    && sameWords(poll.edge, edgeWords(data)));
                edge = {poll: poll.ordinal, slot: poll.slot};
            }
            frame.key = this.key = {tier, edge};
        }, function() {
            if (!this.key) return;
            const frame = context(this);
            invariant(frame && frame.key === this.key && frame.award && frame.award.trigger === 'buffered_edge'
                && rowState(frame.row) === 5 && s32(frame.unit + 0x1c8c + 4 * target.lane) === -1);
            if (clock) {
                const a = frame.award;
                // KEY return has committed row state/cleared tier; reread the
                // closed same-row score before taking the conservative bound.
                invariant(a.lower && sameFrame(frame) && s32(frame.unit + 0x2018) === a.after);
                a.upper = clock.now();
                invariant(BigInt(a.upper) > BigInt(a.lower));
            }
            if (matchBufferedEdge) frame.award.edge = this.key.edge;
            frame.key = null;
            frame.award.keyCommitted = true;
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
            if (clock && this.award.trigger === 'buffered_edge') this.award.lower = clock.now();
            this.frame = frame;
        }, function() {
            if (!this.award) return;
            const frame = context(this);
            invariant(frame === this.frame && frame.award === null && sameFrame(frame));
            this.award.after = s32(frame.unit + 0x2018);
            invariant(this.award.before === 0 && this.award.after === [0, 0, 8, 35][this.award.tier]);
            frame.award = this.award;
        });
        Interceptor.flush();
        stage = 'waiting_free_play';
        return true;
    } catch (_) {
        for (const item of registered.splice(0)) item.detach();
        stage = 'install_refused';
        return false;
    }
}

rpc.exports = {install, progress: () => stage};
