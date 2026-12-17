// Fixed profile code for the authenticated original; no caller-supplied address.
'use strict';

const BASE = 0x400000;
const POLL = BASE + 0x5bcc0;
const IMAGE_SIZE = 0xc6eb1a;
const PROLOGUE = '518b4424108b54240c';
const GET_COMMAND = '47006500740043006f006d006d0061006e006400';
let listener = null;

function bounded(address, size) {
    return Number.isInteger(address) && address >= 0x10000 && address <= 0x100000000 - size;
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

function isTitle(ctx) {
    if (!bounded(ctx, 0xc8) || u32(ctx) !== BASE + 0x12a1c8) throw new Error();
    if (u32(ctx + 0xbc) !== 0x8b40) return false;
    const script = u32(ctx + 0x0c);
    if (!bounded(script, 0x0c)) throw new Error();
    const image = u32(script + 4);
    if (u32(script + 8) !== IMAGE_SIZE || !bounded(image, IMAGE_SIZE) ||
        !matches(image + 0x8b22, '0802040000000a000000' + GET_COMMAND)) throw new Error();

    const depth = u32(ctx + 0x64), frames = u32(ctx + 0x60);
    const used = u32(ctx + 0x34), values = u32(ctx + 0x30);
    if (!depth || depth > 128 || !used || used > 4096 ||
        !bounded(frames, depth * 4) || !bounded(values, used * 4)) throw new Error();
    const frame = u32(frames + (depth - 1) * 4);
    if (!bounded(frame, 0x40) || u32(frame) !== BASE + 0x12cc54) throw new Error();
    const boundary = u32(frame + 0x3c);
    if (!boundary || boundary > used) throw new Error();
    const caller = u32(values + (boundary - 1) * 4);
    if (!bounded(caller, 0x20) || u32(caller) !== BASE + 0x129da0 ||
        u32(caller + 4) !== 4) throw new Error();
    if (u32(caller + 0x1c) !== 0x2702f) return false;
    if (!matches(image + 0x27011, '0805020000000a000000' + GET_COMMAND)) throw new Error();
    return true;
}

rpc.exports = {
    install(expectedPath) {
        const module = Process.mainModule;
        const windowsPath = name => name.replace(/^\\\\\?\\/, '').toLowerCase();
        if (listener !== null || Process.platform !== 'windows' || Process.arch !== 'ia32' ||
            module.base.toUInt32() !== BASE || module.size <= POLL - BASE + PROLOGUE.length / 2 ||
            windowsPath(module.path) !== windowsPath(expectedPath) || !matches(POLL, PROLOGUE))
            return false;
        let finished = false;
        listener = Interceptor.attach(ptr(POLL), {
            onEnter() {
                if (finished) return;
                try {
                    // Gum exposes the original return address even when it uses a trampoline.
                    const caller = this.returnAddress.toUInt32();
                    if (caller !== BASE + 0x485d5 && caller !== BASE + 0x48615) return;
                    if (!isTitle(this.context.edi.toUInt32())) return;
                    finished = true;
                    send('title');
                } catch (_) {
                    finished = true;
                    send('context_unavailable');
                }
            }
        });
        Interceptor.flush();
        return true;
    }
};
