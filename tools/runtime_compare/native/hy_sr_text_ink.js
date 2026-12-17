// Optional read-only timed text-mask observation for the exact, host-owned SR.exe.
// This witnesses ink in the game's offscreen panel surface, not display pixels.
'use strict';

const BASE = 0x400000, IMAGE_SIZE = 0x251000, BLIT = 0x4d059c;
const AVG_SLOT = 0x587ab8, AVG_TYPE = 0x588204, SUB_TYPE = 0x5875ec, PANEL_TYPE = 0x5c9d20;
const PROLOGUE = [0x55, 0x8b, 0xec, 0x83, 0xc4, 0xc8, 0x53, 0x56, 0x57];
const ROUTES = {
    message: { ret: 0x4315c4, call: [0xe8, 0xd8, 0xef, 0x09, 0x00],
        chain: [0x78, 0x50, 0x58], stage: 0x200, state: 0x108, maxY: 72 },
    novel: { ret: 0x43206b, call: [0xe8, 0x31, 0xe5, 0x09, 0x00],
        chain: [0xa8, 0xac], stage: 0x5ac, state: 0x238, maxY: 360 }
};
let listener = null;
let armed = null;

const u8 = address => ptr(address).readU8();
const u32 = address => ptr(address).readU32();
const s32 = address => ptr(address).readS32();

function heap(address, size) {
    return Number.isInteger(address) && address >= 0x10000 && address <= 0x80000000 - size
        && (address + size <= BASE || address >= BASE + IMAGE_SIZE);
}

function object(address, size) {
    return (address & 3) === 0 && heap(address, size);
}

function typed(slot, type, size) {
    const address = u32(slot);
    return object(address, size) && u32(address) === type ? address : 0;
}

function panelOwner(route, mode) {
    const avg = typed(AVG_SLOT, AVG_TYPE, 0x78);
    if (!avg || u8(avg + 0x54) !== 1 || u8(avg + 0x55) !== mode) return null;
    const sub = typed(avg + 0x74, SUB_TYPE, 0x5b0);
    if (!sub) return null;
    const panels = [];
    for (const field of route.chain) {
        const panel = typed(sub + field, PANEL_TYPE, 0x64);
        const parent = panels[panels.length - 1];
        if (!panel || panels.includes(panel) || u8(panel + 0x24) !== 1 || u8(panel + 0x25) !== 1
            || (parent && u32(panel + 0x2c) !== parent)) return null;
        panels.push(panel);
    }
    const surface = u32(panels[panels.length - 1] + 0x60);
    return object(surface, 0x48) ? { avg, sub, panels, surface } : null;
}

function sameOwner(a, b) {
    return !!b && a.avg === b.avg && a.sub === b.sub && a.surface === b.surface
        && a.panels.every((panel, i) => panel === b.panels[i]);
}

function bitmap(address, x, y, width, height) {
    if (!object(address, 0x48) || u8(address + 0x34) !== 1) return null;
    const w = s32(address + 0x38), h = s32(address + 0x3c);
    const data = u32(address + 0x40), pitch = s32(address + 0x44);
    if (x < 0 || y < 0 || w <= 0 || h <= 0 || w > 1024 || h > 512
        || pitch < w || pitch > 4096 || x + width > w || y + height > h
        || !heap(data, pitch * h)) return null;
    return { w, h, data, pitch };
}

function sameBitmap(a, b) {
    return !!b && a.w === b.w && a.h === b.h && a.data === b.data && a.pitch === b.pitch;
}

function hasInk(surface, x, y, width, height) {
    for (let row = 0; row < height; ++row) {
        const start = surface.data + (y + row) * surface.pitch + x;
        const bytes = new Uint8Array(ptr(start).readByteArray(width));
        if (bytes.length !== width) throw new Error();
        if (bytes.some(byte => byte !== 0)) return true;
    }
    return false;
}

function prepare(shot, context) {
    if (!sameOwner(shot.owner, panelOwner(shot.route, 5))
        || u8(shot.owner.sub + shot.route.state) !== 4) return null;
    const x = context.edx.toInt32(), y = context.ecx.toInt32(), stack = context.esp.toUInt32();
    if (x < 0 || x % 20 || y < 0 || y > shot.route.maxY || y % 24
        || !object(stack, 24)) return null;
    const height = s32(stack + 4), width = s32(stack + 8);
    if (height !== 20 || width <= 0 || width > 520 || width % 20 || x + width > 520
        || s32(stack + 12) !== 0 || s32(stack + 16) !== x) return null;
    const source = u32(stack + 20);
    if (source === shot.owner.surface || source !== u32(shot.owner.sub + shot.route.stage)) return null;
    const src = bitmap(source, x, 0, width, height);
    const dest = bitmap(shot.owner.surface, x, y, width, height);
    if (!src || !dest || (src.data < dest.data + dest.pitch * dest.h
        && dest.data < src.data + src.pitch * src.h)) return null;
    // If an already inked rectangle is repainted, new-ink order is uncertain.
    // Refuse the arm instead of falsely labeling a later blank range as first.
    if (hasInk(dest, x, y, width, height)) return null;
    return { shot, dest, x, y, width, height };
}

function exact(address, expected) {
    const bytes = new Uint8Array(ptr(address).readByteArray(expected.length));
    return bytes.length === expected.length && bytes.every((byte, i) => byte === expected[i]);
}

rpc.exports = {
    install(expectedPath) {
        try {
            const module = Process.mainModule;
            const clean = path => path.replace(/^\\\\\?\\/, '').toLowerCase();
            if (listener !== null || Process.platform !== 'windows' || Process.arch !== 'ia32'
                || module.base.toUInt32() !== BASE || module.size !== IMAGE_SIZE
                || typeof expectedPath !== 'string' || clean(module.path) !== clean(expectedPath)
                || !exact(BLIT, PROLOGUE)
                || !Object.values(ROUTES).every(route => exact(route.ret - 5, route.call))) return false;
            listener = Interceptor.attach(ptr(BLIT), {
                onEnter() {
                    const shot = armed;
                    if (!shot || this.returnAddress.toUInt32() !== shot.route.ret) return;
                    try {
                        const c = this.context;
                        if (c.eax.toUInt32() !== shot.owner.surface || c.ebx.toUInt32() !== shot.owner.sub) return;
                        this.ink = prepare(shot, c);
                        if (!this.ink) armed = null;
                    } catch (_) {
                        if (armed === shot) armed = null;
                    }
                },
                onLeave(retval) {
                    const read = this.ink;
                    if (!read || armed !== read.shot) return;
                    const { shot, dest, x, y, width, height } = read;
                    try {
                        if ((retval.toUInt32() & 0xff) !== 1
                            || !sameOwner(shot.owner, panelOwner(shot.route, 5))
                            || u8(shot.owner.sub + shot.route.state) !== 4
                            || !sameBitmap(dest, bitmap(shot.owner.surface, x, y, width, height))) {
                            armed = null;
                            return;
                        }
                        // Blank-to-blank is the only earlier owned copy proven
                        // not to contain ink; it leaves the arm live.
                        if (!hasInk(dest, x, y, width, height)) return;
                        armed = null;
                        send({ schema: 1, event: 'hy.text.mask_ink', fields: { style: shot.style } });
                    } catch (_) {
                        if (armed === shot) armed = null;
                    }
                }
            });
            Interceptor.flush();
            return true;
        } catch (_) {
            return false;
        }
    },
    arm(style) {
        if (!listener || armed || (style !== 'message' && style !== 'novel')) return false;
        try {
            const route = ROUTES[style], owner = panelOwner(route, 3);
            if (!owner || u8(owner.sub + route.state) !== 1) return false;
            armed = { style, route, owner };
            return true;
        } catch (_) {
            return false;
        }
    },
    disarm() {
        armed = null;
    }
};
