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
let listener = null, installStage = 'not_installed';
let navigationSnapshot = null, navigationSequence = 0;
let selectorBinding = null, offeredSelector = null, selectorHover = null;
let selectorSpaceEnabled = false, selectorSpaceSpent = false;
let censusStatus = 'no_pump', titlePointer = null;
let controlCatalog = null;
let openingSkip = null;
const STAGES = [
    'no_pump', 'pump_seen', 'common_wait', 'wait_context',
    'owner_verified', 'title_verified', 'panel_verified', 'menu_verified', 'start_verified', 'ready'
];
let stage = 0;
const reached = n => { stage = Math.max(stage, n); };

const u8 = address => ptr(address).readU8();
const u32 = address => ptr(address).readU32();

// Same bounded Promise-at-native-close mechanism as the legacy title
// wait. A host RPC need not land in the few instructions between pumps.
function hySrClosedWait(timeoutValue) {
    let pending=null;
    function finish(generation,value) {
        if (!pending || pending.generation!==generation) return false;
        const request=pending;pending=null;clearTimeout(request.timer);
        const elapsed=Date.now()-request.started;
        request.resolve(elapsed>=0 && elapsed<request.ms ? (typeof value==='function'?value():value) : timeoutValue);
        return true;
    }
    return {
        has:generation=>pending?.generation===generation,
        wait(generation,ms) {
            if (pending || !Number.isInteger(ms) || ms<1 || ms>1500) return timeoutValue;
            return new Promise(resolve=>{
                const request={generation,ms,started:Date.now(),resolve,timer:null};
                pending=request;request.timer=setTimeout(()=>finish(generation,timeoutValue),ms);
            });
        },
        finish
    };
}

// FormMouseMove 416F9C -> queue 416A44 -> normal drain 416D68.
// EAX is the actual root, ECX client X, stack+4 client Y. Ignore the
// recursive child dispatch (different return), and the drawn cursor fields.
function installControlMove() {
    if (!matches(0x4d82e4,[0x55,0x8b,0xec,0x83,0xc4,0xf0,0x53,0x56,0x57])
        || !matches(0x416d55,[0x8b,0x55,0xb8,0x52,0x8b,0x4d,0xd8,0x8b,0x81,0xd8,0x04,0,0,
                            0x8b,0x4d,0xb4,0x8a,0x55,0xbc,0xe8,0x77,0x15,0x0c,0])) return false;
    return !!Interceptor.attach(ptr(0x4d82e4),{
        onEnter() {
            if (this.returnAddress.toUInt32()!==0x416d6d) return;
            const sp=this.context.esp.toUInt32();let event=null;
            try {
                if (data(sp,8)) event={root:this.context.eax.toUInt32(),thread:this.threadId,
                    point:[this.context.ecx.toUInt32()|0,u32(sp+4)|0]};
            } catch (_) { /* an unavailable queue argument cannot establish a hit */ }
            this.controlMove=controlCatalog?.moveEnter(event);
            this.openingMove=openingSkip?.moveEnter(event);
        },
        onLeave(value) {
            const consumed=(value.toUInt32()&255)===1;
            controlCatalog?.moveLeave(this.controlMove,this.threadId,consumed);
            openingSkip?.moveLeave(this.openingMove,this.threadId,consumed);
        }
    });
}

// The ordinary root queue drains MouseDown and MouseUp using the same
// component methods that recursively dispatch to the actual captured leaf.
// The exact caller distinguishes the root input from recursive calls.
function installControlPointer() {
    const prefix=[0x8b,0x45,0xb4,0x50,0x8b,0x55,0xb8,0x52,0x8b,0x4d,0xd8,0x8b,0x81,
        0xd8,0x04,0,0,0x8a,0x4d,0xbc,0x8a,0x55,0xbd,0xe8];
    const sites=[['down',0x4d8408,0x416d72,0x34,[0x7a,0x16,0x0c,0]],
                 ['up',0x4d8800,0x416d93,0x2c,[0x51,0x1a,0x0c,0]]];
    // Failure-only observation must not turn an already working control
    // catalog into an unavailable profile. Enable both listeners or neither.
    let ready=false;
    const attached=[];
    try {
        if (!sites.every(([,site,call,frame,tail])=>
            matches(site,[0x55,0x8b,0xec,0x81,0xc4,frame,0xfe,0xff,0xff,0x53,0x56,0x57])
            && matches(call,[...prefix,...tail]))) return false;
        for (const [kind,site,call] of sites) {
            const listener=Interceptor.attach(ptr(site),{
                onEnter() {
                    if (!ready || this.returnAddress.toUInt32()!==call+28) return;
                    let event=null;
                    try {
                        const sp=this.context.esp.toUInt32();
                        if (data(sp,12)) event={root:this.context.eax.toUInt32(),thread:this.threadId,
                            button:this.context.edx.toUInt32()&255,point:[u32(sp+8)|0,u32(sp+4)|0]};
                    } catch (_) { /* No invented edge from unavailable native arguments. */ }
                    this.controlPointer=controlCatalog?.pointerEnter(kind,event);
                },
                onLeave(value) {
                    if (ready && this.controlPointer)
                        controlCatalog?.pointerLeave(this.controlPointer,this.threadId,(value.toUInt32()&255)===1);
                }
            });
            if (!listener) throw new Error('optional pointer observer unavailable');
            attached.push(listener);
        }
        Interceptor.flush();
        ready=true;
        return true;
    } catch (_) {
        for (const listener of attached) {
            try { listener.detach(); } catch (_) { /* Disabled; never contributes an observation. */ }
        }
        return false;
    }
}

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

// Passive pair only. No input/clickable point or complete menu claim.
// Read the current child vectors instead of accepting a detached object
// with an old parent pointer. The title fields identify the two meanings;
// neither an authored coordinate nor the previous pump is an offer.
function readTitleCensus(owner, hyp, thread, held = false, detail = false, diagnosticLinks = null, allowFlat = false) {
    const base = titleReady(owner, hyp);
    if (base === null || !typed(hyp, 0x58369c, 0x508)
        || !Number.isInteger(thread) || thread <= 0 || u32(owner + 8) !== thread)
        return 'title_scope';
    const [, , title, root, panel, menu, start] = base;
    const freePlay = u32(title + 0x68), mode = u8(hyp + 0x2d8);
    if ((mode !== 2 && mode !== 4) || (!held && u32(hyp + 0x388) !== 0)) return 'input_not_idle';
    const capture = held ? new Map([[root, panel], [panel, menu], [menu, freePlay]]) : new Map();
    let chain = true, flat = held && allowFlat;
    const components = [...base, freePlay];
    if (new Set(components).size !== components.length) return 'component_alias';
    const witness = [...components, thread, mode];

    function box(p, outer) {
        const x = u32(p + 0x68) | 0, y = u32(p + 0x6c) | 0;
        const w = u32(p + 0x70) | 0, h = u32(p + 0x74) | 0;
        if (Math.abs(x) > 640 || Math.abs(y) > 480 || w < 1 || w > 640 || h < 1 || h > 480)
            return null;
        witness.push(x, y, w, h);
        const ox = outer.x + x, oy = outer.y + y;
        return {x: ox, y: oy, l: Math.max(outer.l, ox), t: Math.max(outer.t, oy),
            r: Math.min(outer.r, ox + w), b: Math.min(outer.b, oy + h)};
    }
    function node(p, parent, type, callback = null) {
        if (!typed(p, type, callback === null ? 0x78 : 0x149) || u32(p + 0x2c) !== parent)
            return 'component_binding';
        if (!active(p) || u8(p + 0x27) !== 1) return 'component_inactive';
        const link = u32(p + 0x54);
        // Receipt-only census just collects links. The existing authored
        // Free Play hold can also require the complete observed flat shape,
        // never a mix of independent per-link alternatives.
        if (diagnosticLinks !== null) diagnosticLinks.push(link);
        else {
            chain = chain && link === (capture.get(p) || 0);
            flat = flat && link === freePlay;
            if (!chain && !flat) return held && detail ? 'capture_route_mismatch' : 'component_inactive';
        }
        if (callback !== null && (u32(p + 0xb0) !== callback || u32(p + 0xb4) !== title
            || u8(p + 0x148) !== 1)) return 'button_binding';
        return null;
    }
    const full = {x: 0, y: 0, l: 0, t: 0, r: 640, b: 480};
    const required = [[root, 0, PANEL_TYPE], [panel, root, PANEL_TYPE], [menu, panel, PANEL_TYPE],
        [start, menu, BUTTON_TYPE, 0x442ea8], [freePlay, menu, BUTTON_TYPE, 0x443070]];
    const rect = new Map([[0, full]]);
    for (const [p, parent, type, callback] of required) {
        const problem = node(p, parent, type, callback);
        if (problem) return problem;
        const q = box(p, rect.get(parent));
        if (q === null || q.r - q.l < 3 || q.b - q.t < 3) return 'geometry_unverified';
        if (p === root && (q.x !== 0 || q.y !== 0 || q.r !== full.r || q.b !== full.b))
            return 'geometry_unverified';
        rect.set(p, q);
    }
    const hitOverlap = (a, b) => Math.max(a.l, b.l) < Math.min(a.r, b.r)
        && Math.max(a.t, b.t) < Math.min(a.b, b.b);
    if (hitOverlap(rect.get(start), rect.get(freePlay))) return 'potential_overlap';

    // 4D839D walks this live child vector in reverse. If a possible
    // higher-priority sibling covers either candidate, do not guess the
    // virtual HitTest result. This is still not a pointer-route proof.
    const checks = [[root, [panel]], [panel, [menu]], [menu, [start, freePlay]]];
    for (const [p, targets] of checks) {
        const begin = u32(p + 0x34), end = u32(p + 0x38), len = end - begin;
        if (len === 0) return 'missing_membership';
        if (len < 0 || len > 64 * 4 || len % 4 || !data(begin, len))
            return 'child_vector_unverified';
        const ids = [];
        witness.push(begin, end);
        for (let at = begin; at < end; at += 4) ids.push(u32(at));
        if (new Set(ids).size !== ids.length || ids.some(id => id === 0 || id === p))
            return 'child_vector_unverified';
        const positions = targets.map(t => ids.indexOf(t));
        if (positions.includes(-1)) return 'missing_membership';
        witness.push(...ids);
        for (let i = Math.min(...positions) + 1; i < ids.length; i++) {
            const sibling = ids[i];
            if (targets.includes(sibling)) continue;
            if (components.includes(sibling) || !data(sibling, 0x78)
                || u32(sibling + 0x2c) !== p) return 'sibling_unverified';
            // 4D7F30 reads these common flags before the rectangle. A
            // hidden/non-hit-tested decorative child cannot compete here.
            const type = u32(sibling);
            const flags = [u8(sibling + 0x24), u8(sibling + 0x25), u8(sibling + 0x27)];
            if (flags.some(v => v !== 0 && v !== 1)) return 'sibling_unverified';
            witness.push(type, ...flags);
            if (flags.includes(0)) continue;
            if (type !== BUTTON_TYPE && type !== PANEL_TYPE) return 'sibling_unverified';
            const q = box(sibling, rect.get(p));
            if (q === null) return 'sibling_unverified';
            const shadowed = p === menu ? targets.filter((_, j) => positions[j] < i) : [start, freePlay];
            if (shadowed.some(s => hitOverlap(q, rect.get(s)))) return 'potential_overlap';
        }
    }
    const q = rect.get(freePlay);
    return {witness, owner, hyp, thread, title, path: [root, panel, menu, freePlay],
        ...(held && allowFlat && diagnosticLinks === null ? {captureShape: chain ? 'chain' : 'flat'} : {}),
        point: [Math.floor((q.l + q.r) / 2), Math.floor((q.t + q.b) / 2)]};
}

function matches(site, expected) {
    const bytes = new Uint8Array(ptr(site).readByteArray(expected.length));
    return bytes.length === expected.length && bytes.every((byte, index) => byte === expected[index]);
}

// Never serve a previously observed hover to the host. The previous
// pump's diagnostic can remain true after the active route changes.
function sameFields(a, b) {
    return a.length === b.length && a.every((value, i) => value === b[i]);
}

function readBoundSelector(binding, allowHoverTransition = false, diagnosticArm = null) {
    const note = diagnosticArm === null ? null : {};
    if (binding.proof && !titlePointer?.selectorCurrent(binding.proof)) return null;
    const state = hySrFreePlayProbe({u32,u8}, binding.ctx, 'free_play_selector',
        binding.chartTag, null, true, allowHoverTransition, note);
    if (state && sameFields(state.witness, binding.witness)
        && (!binding.proof || titlePointer?.selectorCurrent(binding.proof))) return state;
    if (diagnosticArm !== null)
        diagnosticArm.probe = state ? 'different_binding' : note.reason || 'unverified_read';
    return null;
}

function rememberSelectorHit(arm, cursor, route, witness) {
    if (cursor !== 'point' || route !== 'target') return;
    const hit = sameFields(witness, arm.binding.witness) ? 'same_binding' : 'different_binding';
    if (arm.hit === 'unobserved') arm.hit = hit;
    else if (arm.hit !== hit) arm.hit = 'both';
}

rpc.exports = {
    progress() { return STAGES[stage]; },
    titleCensusProgress() { return censusStatus; },
    titleOffer() { return titlePointer?.offer() ?? null; },
    awaitClosedTitleOffer(id, timeoutMs) {
        return titlePointer?.awaitClosedOffer(id, timeoutMs) ?? {status: 'unavailable'};
    },
    awaitClosedTitleArm(id, action, window, timeoutMs) {
        return titlePointer?.awaitClosedArm(id, action, window, timeoutMs) ?? {status: 'unavailable'};
    },
    titleOfferAudit() { return titlePointer?.offerAudit() ?? null; },
    titleArmAudit() { return titlePointer?.armAudit() ?? null; },
    armTitleAction(id, action, window) { return titlePointer?.arm(id, action, window) ?? null; },
    admitTitleDown(id, diagnose = false, timeoutMs = null) {
        if (timeoutMs !== null)
            return diagnose === true ? titlePointer?.awaitClosedDown(id, timeoutMs) ?? null : false;
        return diagnose === true ? titlePointer?.down(id, true) ?? null : titlePointer?.down(id) === true;
    },
    admitTitleUp(id, diagnose = false, timeoutMs = null) {
        if (timeoutMs !== null)
            return diagnose === true ? titlePointer?.awaitClosedUp(id, timeoutMs) ?? null : false;
        return diagnose === true ? titlePointer?.up(id, true) ?? null : titlePointer?.up(id) === true;
    },
    titleActionResult() { return titlePointer?.result() ?? null; },
    awaitClosedTitleSelector(id, timeoutMs) {
        return titlePointer?.awaitClosedSelector(id, timeoutMs) ?? {status: 'unavailable'};
    },
    awaitClosedTitlePlay(id, timeoutMs) {
        return titlePointer?.awaitClosedPlay(id, timeoutMs) ?? {status: 'unavailable'};
    },
    latestTarget() {
        const arm = selectorHover;
        if (arm === null) {
            if (navigationSnapshot?.surface === 'free_play_selector' && selectorBinding !== null)
                offeredSelector = {target: navigationSnapshot, binding: selectorBinding};
            return navigationSnapshot;
        }
        if (arm.spent || arm.revoked || navigationSequence >= 0xfffffffe) return null;
        try {
            const before = hySrSelectorCursor(u32, arm.binding.ctx.hyp);
            const current = readBoundSelector(arm.binding, true, arm);
            const after = hySrSelectorCursor(u32, arm.binding.ctx.hyp);
            // A changed or unreadable binding must not be reused (even if
            // the allocator subsequently reuses all old addresses).
            if (!current) { arm.revoked = true; return null; }
            if (!current.hovered) {
                arm.probe = current.hoverTransition ? 'hover_transition' : 'not_hovered';
                return null;
            }
            if (!sameFields(current.point, arm.point)
                || !sameFields(before, arm.point) || !sameFields(after, arm.point)) {
                arm.probe = 'cursor_or_point_mismatch';
                return null;
            }
            if (arm.binding.proof && !titlePointer?.selectorCurrent(arm.binding.proof, true)) return null;
            arm.probe = 'issued';
            arm.spent = true;
            return {observation: ++navigationSequence, surface: 'free_play_selector',
                point: current.point, hovered: true};
        } catch (_) {
            arm.probe = 'read_exception';
            arm.revoked = true;
            return null;
        }
    },
    armSelectorHover(x, y) {
        if (selectorHover !== null || offeredSelector === null) return false;
        const {target, binding} = offeredSelector;
        if (target.point[0] !== x || target.point[1] !== y) return false;
        try {
            const state = readBoundSelector(binding);
            if (!state || !sameFields(state.point, target.point)) return false;
            // The queue is diagnostic only; a preexisting event is
            // ineligible for that diagnostic, not a current hover read.
            const queueEligible = u32(binding.ctx.hyp + 0x388) === 0;
            selectorHover = {point: target.point, binding, queueEligible, spent: false, revoked: false,
                cursor: 'unknown', route: 'unknown', queue: 'unobserved',
                probe: 'not_polled', hit: 'unobserved'};
            return true;
        } catch (_) { return false; }
    },
    admitSelectorSpace(observation, window) {
        const refuse = reason => ({refusal: reason});
        if (!selectorSpaceEnabled || selectorSpaceSpent || selectorHover !== null
            || offeredSelector?.target.observation !== observation || navigationSequence >= 0xfffffffe)
            return refuse('request');
        selectorSpaceSpent = true;
        try {
            const {binding} = offeredSelector, {hyp, owner, thread} = binding.ctx;
            const first = readBoundSelector(binding);
            if (!first) {
                const form = boundGlobal(0x5dc76c, 0x58c624);
                return refuse(form === binding.form && typed(form, 0x58cbac, 0x85)
                    && u8(form + 0x70) === 1 && u8(form + 0x80) !== 1
                    ? 'selector_preview_inactive' : 'selector_state');
            }
            if (selectorBinding === null || !sameFields(binding.witness, selectorBinding.witness))
                return refuse('pump_binding');
            const guiToWorker = () => {
                // TGameForm Handle (5138A4); VCL CM_KEYDOWN (512528) passes
                // Shift and dispatches the +1B0h/+1B4h OnKeyDown pair.
                // The queue consumer is a separate created worker (51F83C).
                if (!typed(hyp, 0x58369c, 0x508)) return 'gui_form';
                if (!Number.isInteger(window) || window <= 0 || window > 0xffffffff
                    || u32(hyp + 0x14c) !== window) return 'gui_window';
                if (u32(hyp + 0x1b0) !== 0x4170fc || u32(hyp + 0x1b4) !== hyp)
                    return 'gui_key_binding';
                if (!Number.isInteger(thread) || thread <= 0 || thread > 0xffffffff
                    || selectorBinding?.ctx.thread !== thread || u32(owner + 8) !== thread)
                    return 'worker_thread';
                return null;
            };
            const before = guiToWorker();
            if (before !== null) return refuse(before);
            const {form, root, panel} = first.selector;
            const a = hySrSelectorKeyWitness({u32,u8}, hyp, form, root, panel, refuse);
            if (a.refusal) return a;
            const b = hySrSelectorKeyWitness({u32,u8}, hyp, form, root, panel, refuse);
            if (b.refusal) return b;
            if (!sameFields(a,b) || !readBoundSelector(binding)) return refuse('witness_changed');
            const after = guiToWorker();
            return after === null ? {observation: ++navigationSequence, window, worker: thread} : refuse(after);
        } catch (_) { return refuse('unreadable'); }
    },
    selectorHoverEvidence(includeProbe = false) {
        const observed = selectorHover;
        if (observed === null) return null;
        const evidence = {cursor: observed.cursor, route: observed.route, queue: observed.queue};
        return includeProbe === true ? {...evidence, probe: observed.probe, hit: observed.hit} : evidence;
    },
    requestControlView(expected = null) { return controlCatalog?.request(expected) === true; },
    controlView(diagnose=false) { return controlCatalog?.view(diagnose) ?? null; },
    watchControlClick(generation, id) { return controlCatalog?.watch(generation, id) === true; },
    controlPoint(generation,waitMs=null) { return controlCatalog?.point(generation,waitMs) ?? null; },
    controlHit(generation,waitMs=null) { return controlCatalog?.confirmedHit(generation,waitMs) ?? false; },
    controlClickResult(diagnose=false) { return controlCatalog?.result(diagnose) ?? null; },
    enableControlMotion() { return controlCatalog?.enableMotion()===true; },
    requestControlMotion(generation) {return controlCatalog?.requestMotion(generation)===true;},
    controlMotionResult(generation) {return controlCatalog?.motionResult(generation)??null;},
    cancelControlMotion(generation) {controlCatalog?.cancelMotion(generation);},

    controlDragPhase(generation,phase,waitMs=null) { return controlCatalog?.dragPhase(generation,phase,waitMs) ?? false; },
    controlAudioResult(generation, successor) { return controlCatalog?.audioResult(generation, successor) ?? null; },
    installControls(expectedPath, dragMode = false, audioStarts = false, audioRoles = false, audioBgmCurrent = false) {
        if (listener !== null || controlCatalog !== null || typeof hySrControlCatalog !== 'function'
            || ![null,false,true].includes(dragMode) || ![null,false,true].includes(audioStarts)
            || ![null,false,true].includes(audioRoles) || ![null,false,true].includes(audioBgmCurrent)
            || (audioRoles===true || audioBgmCurrent===true) && audioStarts!==true) return false;
        controlCatalog = hySrControlCatalog(dragMode===true,audioStarts===true,audioRoles===true,audioBgmCurrent===true);
        return rpc.exports.install(expectedPath, null, false, false, false, false);
    },
    installOpeningSkip() {
        if (listener === null || controlCatalog === null || openingSkip !== null
            || typeof hySrOpeningSkip !== 'function') return false;
        openingSkip = hySrOpeningSkip();
        if (!openingSkip.install()) return false;
        Interceptor.flush();
        return true;
    },
    openingSkipOffer() { return openingSkip?.offer() ?? null; },
    openingSkipHit(generation,waitMs=null) { return openingSkip?.hit(generation,waitMs) ?? false; },
    openingSkipResult(generation) { return openingSkip?.result(generation) ?? null; },
    installStatus: () => installStage,
    install(expectedPath, navTag, useSpace = false, pairedNatural = false, passiveTitle = false, pointerTitle = false) {
        // A fixed source stage, never the native error, address or bytes.
        installStage = 'module_scope';
        const module = Process.mainModule;
        const windowsPath = name => name.replace(/^\\\\\?\\/, '').toLowerCase();
        if (listener !== null || Process.platform !== 'windows' || Process.arch !== 'ia32'
            || module.base.toUInt32() !== BASE || module.size !== IMAGE_SIZE) return false;
        installStage = 'path_scope';
        if (typeof expectedPath !== 'string' || windowsPath(module.path) !== windowsPath(expectedPath)) return false;
        installStage = 'pump_site';
        if (!matches(PUMP, [0x55, 0x8b, 0xec, 0x83, 0xc4, 0xd8, 0x53, 0x56, 0x57])) return false;
        installStage = 'wrapper_site';
        if (!matches(WAIT_RETURN - 5, [0xe8, 0xc1, 0x76, 0xff, 0xff])) return false;

        // JSON RPC represents the unused optional chart argument as null.
        installStage = 'navigation_scope';
        if (navTag === null) navTag = undefined;
        if (navTag !== undefined && (typeof navTag !== 'string' || !/^[A-Za-z0-9]{4}$/.test(navTag))) return false;
        installStage = 'free_play_probe';
        if (navTag !== undefined && typeof hySrFreePlayProbe !== 'function') return false;
        const chartTag = navTag === undefined ? null
            : [...navTag].reduce((n, c, i) => (n | (c.charCodeAt(0) << (8 * i))) >>> 0, 0);
        installStage = 'mode_scope';
        if (typeof useSpace !== 'boolean' || (useSpace && chartTag === null)) return false;
        installStage = 'selector_key_probe';
        if (useSpace && typeof hySrSelectorKeyWitness !== 'function') return false;
        installStage = 'mode_scope';
        if (typeof pairedNatural !== 'boolean' || (pairedNatural && (useSpace || navTag !== 'SR01'))) return false;
        // The one exact existing natural profile may extend a retained title
        // child. Both modes still share this single actual UI pump.
        const retainedNatural = pointerTitle && navTag === 'SR01' && pairedNatural && !useSpace;
        if (typeof passiveTitle !== 'boolean' || typeof pointerTitle !== 'boolean'
            || ((passiveTitle || pointerTitle && !retainedNatural) && chartTag !== null)
            || (pointerTitle && passiveTitle)) return false;
        if (controlCatalog) {
            installStage = 'control_catalog_site';
            if (pointerTitle || passiveTitle || chartTag !== null || !controlCatalog.install(expectedPath)
                || !installControlMove()) return false;
            controlCatalog.observePointers(installControlPointer());
        }
        installStage = 'title_pointer_probe';
        if (pointerTitle && typeof hySrTitlePointer !== 'function') return false;
        if (retainedNatural) titlePointer = hySrTitlePointer(
            (s, thread, proof) => {
                const ctx = {hyp: s.hyp, owner: s.owner, ebx: s.owner, returnAddress: WAIT_RETURN,
                    thread, allowEndedPreview: true};
                const state = hySrFreePlayProbe({u32,u8}, ctx, 'free_play_selector', chartTag, null, true);
                return state && state.selector.form === proof[0] && state.selector.root === proof[1]
                    && state.selector.panel === proof[2] ? state : null;
            },
            (state, s, thread, proof) => {
                if (offeredSelector || selectorHover || navigationSequence >= 0xfffffffe) return null;
                const ctx = {hyp: s.hyp, owner: s.owner, ebx: s.owner, returnAddress: WAIT_RETURN,
                    thread, allowEndedPreview: true};
                const target = {observation: ++navigationSequence, surface: 'free_play_selector',
                    point: state.point, hovered: state.hovered};
                const binding = {ctx, chartTag, witness: state.witness, form: state.selector.form, proof};
                offeredSelector = {target, binding};
                return {target, worker: thread, window: u32(s.hyp + 0x14c)};
            });
        else if (pointerTitle) titlePointer = hySrTitlePointer();
        selectorSpaceEnabled = useSpace;
        let terminal = false, openCensus = null;
        installStage = 'pump_attach';
        listener = Interceptor.attach(ptr(PUMP), {
            onEnter() {
                if (terminal) return;
                if (passiveTitle) openCensus = null;
                titlePointer?.enterPump();
                navigationSnapshot = null;
                selectorBinding = null;
                reached(1);
                if (this.returnAddress.toUInt32() !== WAIT_RETURN) {
                    controlCatalog?.invalidate();
                    if (pointerTitle) this.titlePointerRefusal = 'other_wrapper';
                    return;
                }
                reached(2);
                try {
                    const {eax, ebx, edx} = this.context;
                    const hyp = eax.toUInt32(), owner = edx.toUInt32();
                    // The common wrapper supplies the live renderer and owner.
                    // Detect the title by its active typed component tree, not
                    // the wrapper's outer caller or a specific stack frame.
                    if (!data(owner, 0x3c) || ebx.toUInt32() !== owner
                        || !data(hyp, 0x4dc) || hyp === owner) {
                        controlCatalog?.invalidate();
                        if (pointerTitle) this.titlePointerRefusal = 'wrapper_context';
                        return;
                    }
                    reached(3);
                    if (controlCatalog) {
                        this.controlPump = controlCatalog.enter(owner, hyp, this.threadId);
                        this.motionPump = controlCatalog.enterMotion(owner,hyp,this.threadId);
                        return;
                    }
                    if (pointerTitle) {
                        this.titlePointerSample = titlePointer.enter(owner, hyp, this.threadId);
                        if (retainedNatural && offeredSelector && !selectorHover?.spent) {
                            const binding = offeredSelector.binding;
                            if (hyp !== binding.ctx.hyp || owner !== binding.ctx.owner
                                || this.threadId !== binding.ctx.thread || !readBoundSelector(binding, true)) {
                                if (selectorHover) selectorHover.revoked = true;
                                offeredSelector = null;
                            }
                        }
                        return;
                    }
                    if (passiveTitle) {
                        const sample = readTitleCensus(owner, hyp, this.threadId);
                        if (typeof sample === 'string') {
                            censusStatus = sample;
                            return;
                        }
                        censusStatus = 'sample_unclosed';
                        this.titleCensus = openCensus = {owner, hyp, witness: sample.witness};
                        return;
                    }
                    if (chartTag !== null) {
                        const ctx = {hyp, owner, ebx: ebx.toUInt32(), returnAddress: WAIT_RETURN,
                            thread: this.threadId, allowEndedPreview: pairedNatural};
                        for (const surface of ['title','free_play_selector']) {
                            const observed = selectorHover;
                            const evidence = surface === 'free_play_selector' && observed !== null
                                && hyp === observed.binding.ctx.hyp && owner === observed.binding.ctx.owner
                                ? (point, cursor, route, queue, witness, mode, count, exactSingle) => {
                                    if (observed.queue === 'exact_drained'
                                        || point[0] !== observed.point[0] || point[1] !== observed.point[1]) return;
                                    observed.cursor = cursor;
                                    observed.route = route;
                                    rememberSelectorHit(observed, cursor, route, witness);
                                    if (observed.queueEligible && queue !== 'unobserved'
                                        && observed.queue !== 'exact') observed.queue = queue;
                                    if (observed.queueEligible && exactSingle)
                                        this.selectorDrain = {ctx, observed, witness, mode};
                                } : null;
                            const state = hySrFreePlayProbe({u32,u8}, ctx, surface, chartTag, evidence, true);
                            if (state !== null && navigationSequence < 0xfffffffe) {
                                if (surface === 'free_play_selector')
                                    selectorBinding = {ctx, chartTag, witness: state.witness, form: state.selector.form};
                                const prior = observed?.binding || offeredSelector?.binding;
                                if (prior && (surface !== 'free_play_selector'
                                    || !sameFields(state.witness, prior.witness))) {
                                    if (observed) {
                                        if (!observed.revoked && !observed.spent) observed.probe = 'pump_revoked';
                                        observed.revoked = true;
                                    }
                                    offeredSelector = null;
                                }
                                navigationSnapshot = {observation: ++navigationSequence, surface,
                                    point: state.point, hovered: state.hovered};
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
                    if (controlCatalog) { controlCatalog.invalidate(); return; }
                    if (pointerTitle) {
                        this.titlePointerRefusal = 'read_unavailable';
                        titlePointer.reject();
                        return;
                    }
                    if (passiveTitle) {
                        censusStatus = 'read_unavailable';
                        return;
                    }
                    terminal = true;
                    send('context_unavailable');
                }
            },
            onLeave() {
                if (controlCatalog) {
                    controlCatalog.leave(this.controlPump, this.threadId);
                    controlCatalog.leaveMotion(this.motionPump,this.threadId);
                    return;
                }
                if (pointerTitle) {
                    titlePointer.leave(this.titlePointerSample, this.threadId, this.titlePointerRefusal);
                    return;
                }
                if (passiveTitle) {
                    const bracket = this.titleCensus;
                    if (terminal || !bracket || openCensus !== bracket) return;
                    openCensus = null;
                    try {
                        const after = readTitleCensus(bracket.owner, bracket.hyp, this.threadId);
                        if (typeof after === 'string') {
                            censusStatus = after;
                            return;
                        }
                        if (!sameFields(bracket.witness, after.witness)) {
                            censusStatus = 'generation_changed';
                            return;
                        }
                        terminal = true;
                        censusStatus = 'candidate_pair';
                        send({schema: 1, event: 'hy.ui.title_candidates',
                            fields: {surface: 'title', controls: ['start', 'free_play']}});
                    } catch (_) {
                        censusStatus = 'read_unavailable';
                    }
                    return;
                }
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
                        rememberSelectorHit(observed, cursor, route, after);
                    });
            }
        });
        installStage = 'flush';
        Interceptor.flush();
        installStage = 'ready';
        return true;
    }
};
