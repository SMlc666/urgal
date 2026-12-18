// Read-only semantic readiness from the owned, digest-pinned SR.exe.
'use strict';

const BASE = 0x400000, IMAGE_SIZE = 0x251000;
const PUMP = BASE + 0x167e4, WAIT_RETURN = BASE + 0x1f123;
const HYP_SLOT = BASE + 0x1dc740, HYP_GLOBAL = BASE + 0x18155c;
const OWNER_SLOT = BASE + 0x1dc744, OWNER_GLOBAL = BASE + 0x183954;
const TITLE_SLOT = BASE + 0x1dc75c, TITLE_GLOBAL = BASE + 0x18a080;
const OWNER_TYPE = BASE + 0x184824;
const TITLE_TYPE = BASE + 0x18a4e4, PANEL_TYPE = BASE + 0x1c9d20;
const BUTTON_TYPE = BASE + 0x1c9e94;
let listener = null;
let navigationSnapshot = null, navigationSequence = 0;
let selectorHyp = null, selectorOwner = null, selectorHover = null, selectorPost = null;
const STAGES = [
    'no_pump', 'pump_seen', 'common_wait', 'wait_context',
    'owner_verified', 'title_verified', 'panel_verified', 'menu_verified', 'start_verified', 'ready'
];
let stage = 0;
const reached = n => { stage = Math.max(stage, n); };

const u8 = address => ptr(address).readU8();
const u32 = address => ptr(address).readU32();

function data(address, size) {
    return (address & 3) === 0 && address >= 0x10000
        && address <= 0x80000000 - size
        && (address + size <= BASE || address >= BASE + IMAGE_SIZE);
}

function boundGlobal(slot, global) {
    return u32(slot) === global ? u32(global) : 0;
}

function typed(address, type, size) {
    return data(address, size) && u32(address) === type;
}

function active(address) {
    return u8(address + 0x24) === 1 && u8(address + 0x25) === 1;
}

function titleReady(owner, hyp) {
    if (boundGlobal(HYP_SLOT, HYP_GLOBAL) !== hyp || boundGlobal(OWNER_SLOT, OWNER_GLOBAL) !== owner
        || !typed(owner, OWNER_TYPE, 0x3c) || u8(owner + 0x0c) !== 0
        || u8(owner + 0x34) !== 0 || u8(owner + 0x39) !== 0)
        return null;
    reached(4);
    const title = boundGlobal(TITLE_SLOT, TITLE_GLOBAL);
    if (!typed(title, TITLE_TYPE, 0xb0) || u8(title + 0xa4) !== 1)
        return null;
    reached(5);
    const root = u32(hyp + 0x4d8), panel = u32(title + 0x50);
    const menu = u32(title + 0x54), start = u32(title + 0x58);
    if (root === panel || title === panel || !data(root, 4)
        || !typed(panel, PANEL_TYPE, 0x30) || u32(panel + 0x2c) !== root || !active(panel))
        return null;
    reached(6);
    if (menu === root || menu === panel || !typed(menu, PANEL_TYPE, 0x30)
        || u32(menu + 0x2c) !== panel || !active(menu))
        return null;
    reached(7);
    if (root === start || title === start || !typed(start, BUTTON_TYPE, 0x30)
        || u32(start + 0x2c) !== menu || u32(title + 0xac) !== start || !active(start))
        return null;
    reached(8);
    return [owner, hyp, title, root, panel, menu, start];
}

function matches(site, expected) {
    const bytes = new Uint8Array(ptr(site).readByteArray(expected.length));
    return bytes.length === expected.length && bytes.every((byte, index) => byte === expected[index]);
}

rpc.exports = {
    progress() { return STAGES[stage]; },
    latestTarget() {
        const target = navigationSnapshot;
        if (target !== null && target === selectorPost) {
            // A completed selector bracket is leased once, only until the
            // next pump starts. Ordinary title/entry reads are unchanged.
            selectorPost = navigationSnapshot = null;
        }
        return target;
    },
    armSelectorHover(x, y) {
        const target = navigationSnapshot;
        if (selectorHover !== null || selectorHyp === null
            || target === null || target.surface !== 'free_play_selector'
            || target.point[0] !== x || target.point[1] !== y) return false;
        // A FIFO record cannot count when the arm starts with a pending
        // native event. Arming is observation only and never emits input.
        let queueEligible = false;
        try { queueEligible = u32(selectorHyp + 0x388) === 0; } catch (_) {}
        selectorHover = {point: target.point, hyp: selectorHyp, owner: selectorOwner, queueEligible,
            cursor: 'unknown', route: 'unknown', queue: 'unobserved'};
        return true;
    },
    selectorHoverEvidence() {
        const observed = selectorHover;
        if (observed === null) return null;
        return {cursor: observed.cursor, route: observed.route, queue: observed.queue};
    },
    install(expectedPath, navTag) {
        const module = Process.mainModule;
        const windowsPath = name => name.replace(/^\\\\\?\\/, '').toLowerCase();
        if (listener !== null || Process.platform !== 'windows' || Process.arch !== 'ia32'
            || module.base.toUInt32() !== BASE || module.size !== IMAGE_SIZE
            || typeof expectedPath !== 'string' || windowsPath(module.path) !== windowsPath(expectedPath)
            || !matches(PUMP, [0x55, 0x8b, 0xec, 0x83, 0xc4, 0xd8, 0x53, 0x56, 0x57])
            || !matches(WAIT_RETURN - 5, [0xe8, 0xc1, 0x76, 0xff, 0xff]))
            return false;

        if (navTag !== undefined && (typeof navTag !== 'string' || !/^[A-Za-z0-9]{4}$/.test(navTag)
            || typeof hySrFreePlayProbe !== 'function')) return false;
        const chartTag = navTag === undefined ? null
            : [...navTag].reduce((n, c, i) => (n | (c.charCodeAt(0) << (8 * i))) >>> 0, 0);
        let terminal = false;
        listener = Interceptor.attach(ptr(PUMP), {
            onEnter() {
                if (terminal) return;
                selectorPost = navigationSnapshot = null;
                reached(1);
                if (this.returnAddress.toUInt32() !== WAIT_RETURN) return;
                reached(2);
                try {
                    const {eax, ebx, edx} = this.context;
                    const hyp = eax.toUInt32(), owner = edx.toUInt32();
                    // The common wrapper supplies the live renderer and owner.
                    // Detect the title by its active typed component tree, not
                    // the wrapper's outer caller or a specific stack frame.
                    if (!data(owner, 0x3c) || ebx.toUInt32() !== owner
                        || !data(hyp, 0x4dc) || hyp === owner)
                        return;
                    reached(3);
                    if (chartTag !== null) {
                        const ctx = {hyp, owner, ebx: ebx.toUInt32(), returnAddress: WAIT_RETURN};
                        for (const surface of ['title','free_play_selector']) {
                            const observed = selectorHover;
                            const evidence = surface === 'free_play_selector' && observed !== null
                                && hyp === observed.hyp && owner === observed.owner
                                ? (point, cursor, route, queue, witness, mode, count, exactSingle) => {
                                    if (observed.queue === 'exact_drained'
                                        || point[0] !== observed.point[0] || point[1] !== observed.point[1]) return;
                                    observed.cursor = cursor;
                                    observed.route = route;
                                    if (observed.queueEligible && queue !== 'unobserved'
                                        && observed.queue !== 'exact') observed.queue = queue;
                                    if (observed.queueEligible && exactSingle)
                                        this.selectorDrain = {ctx, observed, witness, mode};
                                } : null;
                            const state = hySrFreePlayProbe({u32,u8}, ctx, surface, chartTag, evidence);
                            if (state !== null && navigationSequence < 0xfffffffe) {
                                if (surface === 'free_play_selector') {
                                    selectorHyp = hyp;
                                    selectorOwner = owner;
                                }
                                navigationSnapshot = {observation: ++navigationSequence, surface, ...state};
                                if (this.selectorDrain) this.selectorDrain.entry = navigationSnapshot;
                                break;
                            }
                        }
                        return;
                    }
                    const first = titleReady(owner, hyp);
                    if (first === null) return;
                    const second = titleReady(owner, hyp);
                    if (second === null || !first.every((value, index) => value === second[index]))
                        return;
                    terminal = true;
                    reached(9);
                    send({schema: 1, event: 'hy.ui.pump', fields: {surface: 'title', start_ready: true}});
                } catch (_) {
                    terminal = true;
                    send('context_unavailable');
                }
            },
            onLeave() {
                const bracket = this.selectorDrain;
                if (!bracket || terminal || bracket.observed !== selectorHover
                    || selectorHover.queue === 'exact_drained'
                    || !bracket.entry || bracket.entry !== navigationSnapshot) return;
                const {ctx, observed, witness, mode} = bracket;
                // 4167E4 may schedule 41B5F8 -> 416B80. Only observe the
                // pending exact move's queue before/after the same pump;
                // zero afterward is not proof of callback dispatch.
                hySrFreePlayProbe({u32,u8}, ctx, 'free_play_selector', chartTag,
                    (point, cursor, route, _queue, after, afterMode, count) => {
                        if (afterMode !== mode || count !== 0 || u8(ctx.hyp + 0x2d8) !== mode
                            || u32(ctx.hyp + 0x388) !== 0
                            || point[0] !== observed.point[0] || point[1] !== observed.point[1]
                            || after.length !== witness.length || !witness.every((v, i) => v === after[i])) return;
                        observed.queue = 'exact_drained';
                        observed.cursor = cursor;
                        observed.route = route;
                        // The real return-side cursor and typed +58 path are
                        // current even though queue drain alone proves no hit.
                        if (cursor === 'point' && route === 'target'
                            && bracket.entry === navigationSnapshot && navigationSequence < 0xfffffffe) {
                            selectorPost = navigationSnapshot = {observation: ++navigationSequence,
                                surface: 'free_play_selector', point, hovered: true};
                        }
                    });
            }
        });
        Interceptor.flush();
        return true;
    }
};
