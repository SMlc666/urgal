// Native event families for one authenticated Entis build. Rules match bounded
// CSX offsets, never memory addresses; callbacks return only route markers.
'use strict';

const BASE = 0x400000;
const POLL = BASE + 0x5bcc0;
const CALL_COMMIT = BASE + 0x1aa50;
const IMAGE_SIZE = 0xc6eb1a;
const SITES = [[POLL, '518b4424108b54240c'], [CALL_COMMIT, '8b456485c0760f']];
const GET_COMMAND = '47006500740043006f006d006d0061006e006400';
let listeners = [];

function bounded(address, size) {
    return Number.isInteger(address) && address >= 0x10000 && address <= 0x100000000 - size;
}

function csxOffset(value) {
    return Number.isInteger(value) && value >= 0 && value < IMAGE_SIZE;
}

function u32(address) {
    if (!bounded(address, 4) || (address & 3) !== 0) throw new Error();
    return ptr(address).readU32();
}

function matches(address, hex) {
    if (!bounded(address, hex.length / 2)) throw new Error();
    const bytes = new Uint8Array(ptr(address).readByteArray(hex.length / 2));
    if (bytes.length * 2 !== hex.length) throw new Error();
    return bytes.every((byte, i) => byte === parseInt(hex.slice(i * 2, i * 2 + 2), 16));
}

function contextPc(ctx) {
    if (!bounded(ctx, 0xc8) || u32(ctx) !== BASE + 0x12a1c8) throw new Error();
    return u32(ctx + 0xbc);
}

function scriptImage(ctx) {
    const script = u32(ctx + 0x0c);
    if (!bounded(script, 0x0c)) throw new Error();
    const image = u32(script + 4);
    if (u32(script + 8) !== IMAGE_SIZE || !bounded(image, IMAGE_SIZE) ||
        !matches(image + 0x8b22, '0802040000000a000000' + GET_COMMAND)) throw new Error();
    return image;
}

function typedContinuation(ctx, frameBoundary) {
    const used = u32(ctx + 0x34), values = u32(ctx + 0x30);
    const boundary = frameBoundary ?? used;
    if (!used || used > 4096 || !boundary || boundary > used ||
        !bounded(values, used * 4)) throw new Error();
    const caller = u32(values + (boundary - 1) * 4);
    if (!bounded(caller, 0x20) || u32(caller) !== BASE + 0x129da0 ||
        u32(caller + 4) !== 4) throw new Error();
    const continuation = u32(caller + 0x1c);
    if (!csxOffset(continuation)) throw new Error();
    return continuation;
}

function windowPoll(ctx, where) {
    if (contextPc(ctx) !== 0x8b40) return false;  // Not the actual window poll wrapper.
    const image = scriptImage(ctx);
    const depth = u32(ctx + 0x64), frames = u32(ctx + 0x60);
    if (!depth || depth > 128 || !bounded(frames, depth * 4)) throw new Error();
    const frame = u32(frames + (depth - 1) * 4);
    if (!bounded(frame, 0x40) || u32(frame) !== BASE + 0x12cc54) throw new Error();
    const continuation = typedContinuation(ctx, u32(frame + 0x3c));
    if (continuation !== where.continuation) return false;
    // The immediate VM caller must be a GetCommand call, not a stale return PC.
    if (continuation < 30 ||
        !matches(image + continuation - 30, '0805020000000a000000' + GET_COMMAND)) throw new Error();
    return true;
}

function scriptCall(ctx, entry, where) {
    if (entry !== where.entry) return false;
    if (contextPc(ctx) !== entry) throw new Error();
    if (typedContinuation(ctx) !== where.continuation) return false;
    scriptImage(ctx);
    return true;
}

function keys(object, expected) {
    return object !== null && typeof object === 'object' && !Array.isArray(object) &&
        Object.keys(object).sort().join(',') === expected;
}

function validRules(rules) {
    if (!Array.isArray(rules) || rules.length < 1 || rules.length > 16) return false;
    const markers = new Set();
    return rules.every(rule => {
        if (!keys(rule, 'family,marker,where') || typeof rule.marker !== 'string' ||
            !/^[a-z][a-z0-9_]{0,31}$/.test(rule.marker) || rule.marker === 'context_unavailable' ||
            markers.has(rule.marker)) return false;
        markers.add(rule.marker);
        if (rule.family === 'window.poll') {
            return keys(rule.where, 'continuation') && csxOffset(rule.where.continuation) &&
                rule.where.continuation >= 30;
        }
        return rule.family === 'script.call' && keys(rule.where, 'continuation,entry') &&
            csxOffset(rule.where.continuation) && csxOffset(rule.where.entry);
    });
}

rpc.exports = {
    install(expectedPath, rules) {
        const module = Process.mainModule;
        const windowsPath = name => name.replace(/^\\\\\?\\/, '').toLowerCase();
        if (listeners.length || Process.platform !== 'windows' || Process.arch !== 'ia32' ||
            module.base.toUInt32() !== BASE || windowsPath(module.path) !== windowsPath(expectedPath) ||
            !validRules(rules) || !SITES.every(([site, bytes]) =>
                site - BASE + bytes.length / 2 <= module.size && matches(site, bytes))) return false;
        let next = 0;
        function observe(family, match) {
            const rule = rules[next];
            if (rule?.family !== family) return;
            try {
                if (!match(rule.where)) return;
                next++;
                send(rule.marker);
            } catch (_) {
                next = rules.length;
                send('context_unavailable');
            }
        }
        try {
            listeners.push(Interceptor.attach(ptr(POLL), {
                onEnter() {
                    observe('window.poll', where => {
                        const caller = this.returnAddress.toUInt32();
                        if (caller !== BASE + 0x485d5 && caller !== BASE + 0x48615) return false;
                        return windowPoll(this.context.edi.toUInt32(), where);
                    });
                }
            }));
            // Frida's instruction-probe form: EAX = committed CSX entry and
            // EBP = interpreter. No function-argument or return-address view.
            listeners.push(Interceptor.attach(ptr(CALL_COMMIT), function () {
                observe('script.call', where =>
                    scriptCall(this.context.ebp.toUInt32(), this.context.eax.toUInt32(), where));
            }));
            Interceptor.flush();
            return true;
        } catch (_) {
            for (const listener of listeners) listener.detach();
            listeners = [];
            return false;
        }
    }
};
