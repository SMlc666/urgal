// Native event families for one authenticated Entis build. Rules match bounded
// CSX offsets, never memory addresses; callbacks return route markers or one bounded typed value.
'use strict';

const BASE = 0x400000;
const POLL = BASE + 0x5bcc0;
const CALL_COMMIT = BASE + 0x1aa50;
const IMAGE_SIZE = 0xc6eb1a;
const SITES = [[POLL, '518b4424108b54240c'], [CALL_COMMIT, '8b456485c0760f']];
const GET_COMMAND = '47006500740043006f006d006d0061006e006400';
// One source-proven call argument: Config's ID_VOL_BGM -> SetBgmVolume.
// No profile-specified pointer/stack index/range/type layout.
const CONFIG_POLL_CONTINUATION = 0x37622;
const TITLE_POLL = 0x2702f;
const TITLE_RETURN_TO_STARTING = 0x25196;
// These are two known Title command IDs, not an inventory of controls.
const TITLE_COMMANDS = [
    ['config', 9, '490044005f0043004f004e004600490047000000'],
    ['continue', 11, '490044005f0043004f004e00540049004e00550045000000']
];
// Continue creates LoadSaveWindow with fLoad=-1, then calls run from Title.
const TITLE_LOAD_CREATE = '020004ffffffff08020200000006000000630072006500610074006500';
const TITLE_LOAD_RUN = '0201040a00000008020100000003000000720075006e00';
const TITLE_LOAD_RETURN = 0x27233;
const LOAD_POLL_RETURN = 0x33cba;
const DIALOGUE_POLL_CONTINUATION = 0x14c9d;
const HITRET_CALL = '08050100000006000000480069007400720065007400';
// Only the direct commits from the fixed first-page caller; nested calls do not count.
const FIRST_PAGE_CALLS = [
    [0x28234, 0xbb5515, '08050200000004000000540061006c006b00', [true, false]],
    [0x28290, 0xbb5569, '080501000000040000004d00650073007300', [true]],
    [0x28290, 0xbb5585, '080501000000040000004d00650073007300', [true]],
    [0x282d6, 0xbb55aa, HITRET_CALL, null]
];
const FIRST_PAGE_PREAMBLE = [0xbb547c, 0xbb54bc, 0xbb54ee];
const START_CALL = '0805010000000c0000005300630065006e006100720069006f004c006f006f007000';
const EMPTY_LATCH_PROBES = {
    unverified: ['first_latch_empty', 'first_latch_empty_after_authored_calls'],
    empty: ['first_latch_empty_input_empty', 'first_latch_empty_authored_input_empty'],
    present: ['first_latch_empty_input_present', 'first_latch_empty_authored_input_present'],
};
const DIALOGUE_PROBES = ['owner_missing', 'no_active_text', 'first_complete', 'armed',
                         'first_ready', ...Object.values(EMPTY_LATCH_PROBES).flat(),
                         'first_latch_pending', 'first_latch_overshoot',
                         'source_retired', 'owner_retired',
                         'total_retired', 'regression_retired', 'overshoot_retired', 'early_latch_retired'];
const BGM_CONTROL = '490044005f0056004f004c005f00420047004d000000';
const BGM_ENTRY = 0x21e18;
const BGM_CONTINUATION = 0x37b92;
const SET_BGM = '530065007400420067006d0056006f006c0075006d006500';
const BGM_CALL = '02000500000000000070400c030805010000000c000000' + SET_BGM;
const BGM_PARAMETER = '040c000000' + SET_BGM + '01000000050300000076006f006c00';
let listeners = [];
let requestAccessibilityPhase = null, requestTitleWindowEntry = null;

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
    const boundary = u32(frame + 0x3c);
    const continuation = typedContinuation(ctx, boundary);
    if (continuation !== where.continuation) return false;
    // The immediate VM caller must be a GetCommand call, not a stale return PC.
    if (continuation < 30 ||
        !matches(image + continuation - 30, '0805020000000a000000' + GET_COMMAND)) throw new Error();
    if (where.parent_continuation !== undefined) {
        // GetCommand and LoadSaveWindow::run share code with Story Save.
        // Only the immediately enclosing frame can witness Title Continue.
        if (depth < 2) throw new Error();
        const modal = u32(frames + (depth - 2) * 4);
        if (!bounded(modal, 0x40) || u32(modal) !== BASE + 0x12cc54) throw new Error();
        const modalBoundary = u32(modal + 0x3c);
        if (!modalBoundary || modalBoundary >= boundary) throw new Error();
        if (typedContinuation(ctx, modalBoundary) !== where.parent_continuation) return false;
        if (!matches(image + 0x27167, TITLE_LOAD_CREATE) ||
            !matches(image + TITLE_LOAD_RETURN - TITLE_LOAD_RUN.length / 2, TITLE_LOAD_RUN)) throw new Error();
    }
    return true;
}

// A source-pinned projection, not a general guest-memory accessor. Resolve
// the active CSX `this` formal exactly as the interpreter does: named
// frame at the top of the live call chain, then its first declared local.
function namedObject(address, type, size) {
    if (!bounded(address, size) || u32(address) !== type) throw new Error();
    return address;
}

function wideCompare(address, expected) {
    if (!bounded(address, 0x10) || u32(address) !== 0x529518) throw new Error();
    const units = u32(address + 8), data = u32(address + 4);
    if (units > 128 || units > u32(address + 0xc) || (units && !bounded(data, units * 2))) throw new Error();
    if (!units) return -expected.length;
    const bytes = new Uint8Array(ptr(data).readByteArray(units * 2));
    if (bytes.length !== units * 2) throw new Error();
    for (let i = 0; i < Math.min(units, expected.length); i++) {
        const delta = (bytes[i * 2] | (bytes[i * 2 + 1] << 8)) - expected.charCodeAt(i);
        if (delta) return delta;
    }
    return units - expected.length;
}

function objectReference(address, type, size) {
    if (bounded(address, 0x20) && u32(address) === 0x529c68) {
        if (u32(address + 4) !== 1) throw new Error();
        address = u32(address + 0x1c); // exactly one typed Cotopha reference
    }
    const object = namedObject(address, type, size);
    if (u32(object + 4) !== 0) throw new Error();
    return object;
}

function member(object, name) {
    // 4a1910 reads the sorted name/value vector; do not inspect other values.
    const array = u32(object + 0x20), length = u32(object + 0x24);
    if (!length || length > 128 || !bounded(array, length * 4)) throw new Error();
    let lo = 0, hi = length;
    while (lo < hi) {
        const mid = (lo + hi) >>> 1, field = u32(array + mid * 4);
        const order = wideCompare(field, name);
        if (!order) return u32(field + 0x10);
        if (order < 0) lo = mid + 1;
        else hi = mid;
    }
    throw new Error();
}

function firstDialoguePoll(ctx, window, where) {
    if (!windowPoll(ctx, where)) return null;
    const depth = u32(ctx + 0x64), frames = u32(ctx + 0x60);
    // null means no exact source poll; false means that poll lacked the owner.
    if (depth < 4) return false;
    const wrapper = u32(frames + (depth - 1) * 4);
    let limit = u32(wrapper + 0x3c);
    const owner = [];
    for (const [name, resume] of [['AdvScreen::hitret', 0x28345], ['Hitret', 0xbb55aa], ['sc00_Z000', 0x91ff]]) {
        const frame = namedObject(u32(frames + (depth - 2 - owner.length) * 4), 0x52cc54, 0x40);
        const boundary = u32(frame + 0x3c);
        if (!boundary || boundary >= limit) throw new Error();
        if (typedContinuation(ctx, boundary) !== resume || wideCompare(frame + 0x2c, name)) return false;
        owner.push([frame, boundary, limit]);
        limit = boundary;
    }
    return dialogueWaitView(ctx, window, owner, owner[2].slice(0, 2).join(':'));
}

function dialogueWaitView(ctx, window, owner, scenario) {
    const [frame, boundary, next] = owner[0];
    if (boundary + 3 >= next || u32(frame + 8) < 3 || wideCompare(u32(u32(frame + 4)), 'this')) throw new Error();
    const adv = objectReference(u32(u32(ctx + 0x30) + boundary * 4), 0x52cb58, 0x60);
    if (wideCompare(adv + 0x50, 'AdvScreen')) throw new Error();
    const message = objectReference(member(adv, 'msgFrame'), 0x52cb58, 0x60);
    if (wideCompare(message + 0x50, 'MessageFrame')) throw new Error();
    const sprite = objectReference(member(message, 'msprMess'), 0x52c5a8, 0x750);
    const blink = namedObject(member(message, 'isShowBlinkHit'), 0x529da0, 0x20);
    const shown = u32(blink + 0x1c);
    if (u32(blink + 4) !== 4 || (shown !== 0 && shown !== 0xffffffff)) throw new Error();
    // Native IsMessagePending (4828e0) returns -1 iff revealed < total.
    const total = u32(sprite + 0x738), revealed = u32(sprite + 0x74c);
    // Mode-5 GetCommand enters and destroys its own temporary wrapper every
    // poll. Validate its boundary above, but do not use its allocation address
    // as the identity of the persistent dialogue wait.
    return { key: [ctx, window, ...owner.flat(), adv, message, sprite].join(':'),
             scenario, adv, message, sprite, shown: shown !== 0, total, revealed };
}

// This descriptor is embedded in that same typed MessageSprite (47ed3c..47ed59).
// Never read the UTF-16 allocation: the header does not prove its
// contents, glyph creation or rendered output.
function dialogueInputUnits(sprite) {
    const header = sprite + 0x7d8;
    try {
        if (!bounded(header, 0x10)) return null;
        const bytes = new Uint8Array(ptr(header).readByteArray(0x10));
        if (bytes.byteLength !== 0x10) return null;
        const words = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
        if (words.getUint32(0, true) !== 0x529518) return null;
        const data = words.getUint32(4, true), units = words.getUint32(8, true);
        const capacity = words.getUint32(12, true);
        // Cap the descriptor's plausible extent for this diagnostic only.
        // The arithmetic checks do not attest allocation ownership or bytes.
        if (units > capacity || capacity > 0x10000 ||
            (data ? ((data & 1) !== 0 || !bounded(data, Math.max(2, capacity * 2))) : capacity !== 0)) {
            return null;
        }
        return units;
    } catch (_) {
        return null;
    }
}

function dialogueInputBuffer(sprite) {
    const units=dialogueInputUnits(sprite);
    return units===null?'unverified':units?'present':'empty';
}

// Take a stronger owner sample only for the opt-in diagnostic. The shared
// GetCommand frame can be allocated afresh each poll. Require the Title
// frame directly above it or the single known modal, not a deeper namesake.
function titleFrameOwner(ctx, nested = false) {
    const depth = u32(ctx + 0x64), frames = u32(ctx + 0x60);
    const level = nested ? 3 : 2;
    if (depth < level || depth > 128 || !bounded(frames, depth * 4)) throw new Error();
    const wrapper = namedObject(u32(frames + (depth - 1) * 4), 0x52cc54, 0x40);
    const title = namedObject(u32(frames + (depth - level) * 4), 0x52cc54, 0x40);
    const child = nested ? namedObject(u32(frames + (depth - 2) * 4), 0x52cc54, 0x40) : wrapper;
    const boundary = u32(title + 0x3c), childBoundary = u32(child + 0x3c);
    if (!boundary || boundary >= childBoundary || (nested && childBoundary >= u32(wrapper + 0x3c)) ||
        wideCompare(title + 0x2c, 'Title') || typedContinuation(ctx, boundary) !== TITLE_RETURN_TO_STARTING)
        throw new Error();
    return {ctx,title,boundary};
}

// Independent original-led semantic identity uses genuine native
// lexical frames, not the port's collapsed logical call stack.
function nativeTitleFrame(ctx) {
    const depth=u32(ctx+0x64),frames=u32(ctx+0x60);
    const wrapper=namedObject(u32(frames+(depth-1)*4),0x52cc54,0x40);
    const title=nativeNamedParent(ctx,depth-1,u32(wrapper+0x3c),new Set([wrapper]));
    if(wideCompare(title.frame+0x2c,'Title')||typedContinuation(ctx,title.boundary)!==TITLE_RETURN_TO_STARTING)throw Error();
    return title;
}

function titleStarting(ctx,title) {
    try {
        const root=nativeNamedParent(ctx,title.index,title.boundary,new Set([title.frame]));
        if(wideCompare(root.frame+0x2c,'Starting'))return null;
        const resume=typedContinuation(ctx,root.boundary);
        return {...root,resume,key:[ctx,root.index,root.frame,root.boundary,resume].join(':')};
    } catch (_) {return null;}
}

// Only the compiled native method and its reusable wrapper are fixed.
// The retained Starting frame and fresh native ScenarioLoop are proved
// across actual anonymous lexical scopes. Named scenario/helper frames
// may intervene; only their typed boundaries and return identities are
// read, never their text or unrelated data.
function storyWaitPoll(ctx,window,starting) {
    if(!windowPoll(ctx,{continuation:DIALOGUE_POLL_CONTINUATION})||!starting)return null;
    const depth=u32(ctx+0x64),frames=u32(ctx+0x60);
    const wrapper=namedObject(u32(frames+(depth-1)*4),0x52cc54,0x40),wb=u32(wrapper+0x3c);
    const seen=new Set([wrapper]);
    const wait=nativeNamedParent(ctx,depth-1,wb,seen);
    return storyWaitContext(ctx,window,starting,wait,wb,seen);
}

function storyWaitContext(ctx,window,starting,wait,wb,seen) {
    const image=scriptImage(ctx),hit=nativeNamedParent(ctx,wait.index,wait.boundary,seen);
    if(wideCompare(wait.frame+0x2c,'AdvScreen::hitret')||wideCompare(hit.frame+0x2c,'Hitret')||
        typedContinuation(ctx,wait.boundary)!==0x28345)return null;
    const hitReturn=typedContinuation(ctx,hit.boundary);
    if(hitReturn<HITRET_CALL.length/2||!matches(image+hitReturn-HITRET_CALL.length/2,HITRET_CALL))return null;
    let child=hit;
    const lineage=[];
    while(child.index>starting.index) {
        child=nativeNamedParent(ctx,child.index,child.boundary,seen);
        if(child.index>starting.index)
            lineage.push({...child,resume:typedContinuation(ctx,child.boundary)});
    }
    if(child.index!==starting.index||child.frame!==starting.frame||child.boundary!==starting.boundary||
        typedContinuation(ctx,child.boundary)!==starting.resume||wideCompare(child.frame+0x2c,'Starting')||
        lineage.length<2)return null;
    const loop=lineage.pop();
    if(wideCompare(loop.frame+0x2c,'ScenarioLoop')||loop.resume!==0x251eb||
        !matches(image+0x251eb-START_CALL.length/2,START_CALL))return null;
    const ancestry=lineage.reverse();
    const owner=[[wait.frame,wait.boundary,wb],[hit.frame,hit.boundary,wait.boundary],
        [loop.frame,loop.boundary,hit.boundary]];
    const view=dialogueWaitView(ctx,window,owner,[starting.key,loop.frame,loop.boundary,hitReturn,
        ...ancestry.flatMap(a=>[a.frame,a.boundary,a.resume])].join(':'));
    const persistentLineage=[starting,loop,...ancestry,{...hit,resume:hitReturn},{...wait,resume:0x28345}];
    // Output happens before the temporary Window.GetCommand is entered.
    // This stamp depends on the same named native owner/receiver, not
    // on that later poll's stack boundary or window pointer.
    const messageGeneration=[ctx,...persistentLineage.flatMap(f=>[f.frame,f.boundary,f.resume]),
        view.adv,view.message,view.sprite].join(':');
    return {...view,owner,lineage:persistentLineage,frames:persistentLineage.map(f=>f.frame),messageGeneration,
        starterFrame:starting.frame,loopFrame:loop.frame,waitFrame:wait.frame};
}

function storyOutputOwner(ctx,starting,sprite) {
    // OutputMessage can run inside native empty scopes or independent
    // named helpers, before the retained wait's GetCommand wrapper.
    const depth=u32(ctx+0x64),frames=u32(ctx+0x60),used=u32(ctx+0x34);
    if(!starting||depth<3||depth>128||!bounded(frames,depth*4)||used<1||used>4096)return null;
    const seen=new Set();
    let at=depth,above=used+1;
    while(at>starting.index+1) {
        const f=nativeNamedParent(ctx,at,above,seen);
        if(!wideCompare(f.frame+0x2c,'AdvScreen::hitret')) {
            const view=storyWaitContext(ctx,0,starting,f,above,seen);
            return view?.sprite===sprite?view:null;
        }
        typedContinuation(ctx,f.boundary);
        at=f.index;above=f.boundary;
    }
    return null;
}

function titleFrameKey(ctx, nested = false) {
    const frame=titleFrameOwner(ctx,nested);
    return [frame.ctx,frame.title,frame.boundary].join(':');
}

function titleOwner(ctx, window, nested = false) {
    if (!bounded(window, 4) || (window & 3)) throw new Error();
    const frame=titleFrameOwner(ctx,nested);
    return [frame.ctx,window,frame.title,frame.boundary].join(':');
}

function modalPoll(ctx) {
    // No prediction from the command alias. Both supported modal continuations
    // are independently classified from the live poll.
    const scene = windowPoll(ctx, {continuation: CONFIG_POLL_CONTINUATION}) ? 'config' :
        windowPoll(ctx, {continuation: LOAD_POLL_RETURN, parent_continuation: TITLE_LOAD_RETURN}) ? 'load' : null;
    if (scene === null) throw new Error();
    const depth = u32(ctx + 0x64), frames = u32(ctx + 0x60);
    const modal = namedObject(u32(frames + (depth - 2) * 4), 0x52cc54, 0x40);
    if (wideCompare(modal + 0x2c, scene === 'config' ? 'ConfigWindow::run' : 'LoadSaveWindow::run')) throw new Error();
    const boundary = u32(modal + 0x3c);
    return {scene, owner: [modal, boundary, typedContinuation(ctx, boundary)].join(':')};
}

function titleNextPoll(ctx, window, title) {
    // Preserve the old same-queue diagnostic's complete Title key.
    const next=modalPoll(ctx);
    if (titleOwner(ctx,window,true)!==title.key) throw Error();
    return next;
}

// Actual native opcode Enter (1bf40 -> a3080) pushes a new StackFrame
// even for an empty lexical-block name; unlike the port's logical call
// stack, these inner frames are not merged into the enclosing function.
// Their boundaries are value-stack depths, NOT saved return-PC objects.
function nativeNamedParent(ctx, index, childBoundary, seen) {
    const frames=u32(ctx+0x60);
    let limit=childBoundary-1; // named child has its own pushed return PC
    for(let i=index-1;i>=0;--i) {
        const frame=namedObject(u32(frames+i*4),0x52cc54,0x40);
        const boundary=u32(frame+0x3c), descriptor=frame+0x2c;
        if(!boundary||boundary>limit||seen.has(frame)||u32(descriptor)!==0x529518)
            throw Error();
        seen.add(frame);
        if(u32(descriptor+8)>0) return {frame,boundary,index:i};
        // Empty native scopes can enter at the identical live depth.
        // Do not read a typed continuation from an anonymous block.
        limit=boundary;
    }
    throw Error();
}

function titleModalPoll(ctx, expectedTitleFrame) {
    // Classify the actual typed wrapper's caller first, independent of
    // the requested action. Load's own saved parent and exact create/run
    // instructions are then checked at its nearest *named* native frame.
    let scene;
    try {
        scene=windowPoll(ctx,{continuation:CONFIG_POLL_CONTINUATION})?'config':
            windowPoll(ctx,{continuation:LOAD_POLL_RETURN})?'load':null;
        if(!scene)throw Error();
    } catch (_) {throw Error('successor_modal_poll_unverified');}
    const depth=u32(ctx+0x64),frames=u32(ctx+0x60);
    const wrapper=namedObject(u32(frames+(depth-1)*4),0x52cc54,0x40);
    const seen=new Set([wrapper]);
    let modal,resume;
    try {
        modal=nativeNamedParent(ctx,depth-1,u32(wrapper+0x3c),seen);
        if(wideCompare(modal.frame+0x2c,scene==='config'?'ConfigWindow::run':'LoadSaveWindow::run'))throw Error();
        resume=typedContinuation(ctx,modal.boundary);
        if(scene==='load') {
            const image=scriptImage(ctx);
            if(resume!==TITLE_LOAD_RETURN||!matches(image+0x27167,TITLE_LOAD_CREATE)||
                !matches(image+TITLE_LOAD_RETURN-TITLE_LOAD_RUN.length/2,TITLE_LOAD_RUN))throw Error();
        }
    } catch (_) {throw Error('successor_modal_frame_unverified');}
    const title=nativeNamedParent(ctx,modal.index,modal.boundary,seen);
    if(wideCompare(title.frame+0x2c,'Title')||typedContinuation(ctx,title.boundary)!==TITLE_RETURN_TO_STARTING||
        [ctx,title.frame,title.boundary].join(':')!==expectedTitleFrame)throw Error('successor_lineage_unverified');
    return {scene,frame:modal.frame,owner:[modal.frame,modal.boundary,resume].join(':')};
}

function titleCommand(command) {
    if (!bounded(command, 0x2c) || u32(command) !== BASE + 0x12af20) throw new Error();
    const units = u32(command + 0x0c);
    // No free-form string, notification, parameter, pointer or queue contents
    // leave this process. Read only bytes needed to verify known exact IDs.
    for (const [alias, size, hex] of TITLE_COMMANDS) {
        if (units === size && matches(u32(command + 8), hex)) return alias;
    }
    return null;
}

// The two Window.GetCommand callers pass the address of their own typed
// WndSpriteCmd output at [ESP+4]. 45bcc0 publishes it only on success;
// 44861b..44865e copies ID, notification and parameter back to the CSX object.
function bgmCommand(command) {
    if (!bounded(command, 0x2c) || u32(command) !== BASE + 0x12af20) throw new Error();
    if (u32(command + 0x0c) !== 10 || !matches(u32(command + 8), BGM_CONTROL)) return null;
    const notification = u32(command + 0x24);
    if (notification > 5) throw new Error();
    return {marker: 'bgm_command', notification};
}

function bgmStep(ctx, image) {
    // Dividing the authored rail position by 256 precedes the one-argument
    // call; the declaration describes one Real. Verify the same VM image.
    if (!matches(image + BGM_CONTINUATION - BGM_CALL.length / 2, BGM_CALL) ||
        !matches(image + BGM_ENTRY, BGM_PARAMETER)) throw new Error();

    // 41aa43 calls the native stack push (4a3510), appending the typed
    // return PC after all arguments. 41aa4a commits the callee PC. At our
    // existing site 41aa50 the top native frame is still the caller, and
    // the sole argument is at old depth-1, above its saved return boundary.
    const used = u32(ctx + 0x34), values = u32(ctx + 0x30);
    const depth = u32(ctx + 0x64), frames = u32(ctx + 0x60);
    if (used < 3 || used > 4096 || !bounded(values, used * 4) ||
        !depth || depth > 128 || !bounded(frames, depth * 4)) throw new Error();
    const frame = u32(frames + (depth - 1) * 4);
    if (!bounded(frame, 0x40) || u32(frame) !== BASE + 0x12cc54) throw new Error();
    const boundary = u32(frame + 0x3c);
    if (!boundary || boundary > used - 2) throw new Error();
    typedContinuation(ctx, boundary);

    const real = u32(values + (used - 2) * 4);
    if (!bounded(real, 0x28) || u32(real) !== BASE + 0x129d38 || u32(real + 4) !== 5) throw new Error();
    const value = ptr(real + 0x20).readDouble();
    const step = value * 256;
    if (!Number.isInteger(step) || step < 0 || step > 256 || Object.is(step, -0)) throw new Error();
    return step;
}

function scriptCall(ctx, entry, where) {
    if (entry !== where.entry) return false;
    if (contextPc(ctx) !== entry) throw new Error();
    if (typedContinuation(ctx) !== where.continuation) return false;
    const image = scriptImage(ctx);
    return where.value === 'bgm_step' ? {step: bgmStep(ctx, image)} : true;
}

// This is a diagnostic state only. Never send a receipt or use it to admit readiness.
// Pinned Start uses return 251eb; load enters at 30372/2ee0f, or takes 2525f.
function firstPageCommit(page, ctx, entry) {
    if (contextPc(ctx) !== entry) throw new Error();
    const resume = typedContinuation(ctx);
    if ((entry === 0x30372 && resume === 0x2ee0f) ||
        (entry === 0x8f83 && resume === 0x2525f)) throw new Error();
    if (!page.started) return;

    const depth = u32(ctx + 0x64), frames = u32(ctx + 0x60);
    if (!depth || depth > 128 || !bounded(frames, depth * 4)) throw new Error();
    const frame = namedObject(u32(frames + (depth - 1) * 4), 0x52cc54, 0x40);
    if (wideCompare(frame + 0x2c, 'sc00_Z000')) return;
    const boundary = u32(frame + 0x3c), owner = [frame, boundary].join(':');
    if (typedContinuation(ctx, boundary) !== 0x91ff || (page.owner && page.owner !== owner)) throw new Error();
    page.owner = owner;
    if (!page.next && FIRST_PAGE_PREAMBLE.includes(resume)) return;

    const call = FIRST_PAGE_CALLS[page.next];
    if (!call || entry !== call[0] || resume !== call[1] ||
        !matches(scriptImage(ctx) + resume - call[2].length / 2, call[2])) throw new Error();
    const used = u32(ctx + 0x34), values = u32(ctx + 0x30);
    const args = call[3];
    if (boundary >= used - (args?.length ?? 1)) throw new Error();
    if (args) {
        for (let i = 0; i < args.length; i++) {
            // The typed arguments precede the continuation (41aa43). Read
            // their roles only, never the game string or any of its bytes.
            const string = namedObject(u32(values + (used - 1 - args.length + i) * 4), 0x529b30, 0x2c);
            if (u32(string + 4) !== 6 || u32(string + 0x1c) !== 0x529518) throw new Error();
            const units = u32(string + 0x24);
            if (Boolean(units) !== args[i] || units > 128 || units > u32(string + 0x28) ||
                (units && !bounded(u32(string + 0x20), units * 2))) throw new Error();
        }
    } else {
        const id = namedObject(u32(values + (used - 2) * 4), 0x529da0, 0x20);
        if (u32(id + 4) !== 4 || u32(id + 0x1c) !== 1) throw new Error();
    }
    page.next++;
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
            !/^[a-z][a-z0-9_]{0,31}$/.test(rule.marker) || ['context_unavailable', 'bgm_command_context_unavailable', 'bgm_command',
                 'title_command_seen', 'title_command_context_unavailable', 'title_command_prebaseline',
                 'title_command_other', 'title_command_next_poll', 'title_command_next_scope_lost',
                 'title_command_next_busy', 'title_accessibility_ready', 'title_accessibility_before',
                 'title_accessibility_after', 'title_accessibility_scope_lost'].includes(rule.marker) ||
            markers.has(rule.marker)) return false;
        markers.add(rule.marker);
        if (rule.family === 'window.poll') {
            if (keys(rule.where, 'continuation,value')) {
                return rule.where.value === 'dialogue_ready' && rule.where.continuation === DIALOGUE_POLL_CONTINUATION;
            }
            if (keys(rule.where, 'continuation,parent_continuation')) {
                return rule.where.continuation === LOAD_POLL_RETURN &&
                    rule.where.parent_continuation === TITLE_LOAD_RETURN;
            }
            return keys(rule.where, 'continuation') && csxOffset(rule.where.continuation) &&
                rule.where.continuation >= 30;
        }
        if (rule.family !== 'script.call') return false;
        if (keys(rule.where, 'continuation,entry,value')) {
            return rule.where.value === 'bgm_step' && rule.where.continuation === BGM_CONTINUATION &&
                rule.where.entry === BGM_ENTRY;
        }
        return keys(rule.where, 'continuation,entry') &&
            csxOffset(rule.where.continuation) && csxOffset(rule.where.entry);
    });
}

// This uses only Win32 metadata returned to our own scratch buffers. The
// known queue receiver is not an HWND, and a returned procedure value can
// be an opaque A/W token. Do not call or dereference either candidate.
function titleWindowEntry(module, expected, callbackThread, locator, detailed = false) {
    try {
        const win = Process.getModuleByName('user32.dll'), kernel = Process.getModuleByName('kernel32.dll');
        const api = (lib, name, ret, args) => new NativeFunction(lib.getExportByName(name), ret, args,
            {abi: 'stdcall', traps: 'none'});
        const foreground = api(win, 'GetForegroundWindow', 'pointer', []);
        const owner = api(win, 'GetWindowThreadProcessId', 'uint32', ['pointer', 'pointer']);
        const ancestor = api(win, 'GetAncestor', 'pointer', ['pointer', 'uint32']);
        const nativeUnicode = api(win, 'IsWindowUnicode', 'int', ['pointer']);
        const metadata = Memory.alloc(4);

        function snapshot() {
            const hwnd = foreground();
            if (hwnd.toUInt32() !== expected) return 'window_changed';
            metadata.writeU32(0);
            const creator = owner(hwnd, metadata);
            if (!creator || metadata.readU32() !== Process.id) return 'owner_unverified';
            if (locator ? creator === callbackThread : creator !== callbackThread)
                return locator ? 'creator_not_distinct' : 'scope_mismatch';
            if (ancestor(hwnd, 2).toUInt32() !== expected || ancestor(hwnd, 3).toUInt32() !== expected)
                return 'child_or_owned_window';
            const wide = nativeUnicode(hwnd) !== 0;
            // On Win32 the Ptr macros name GetWindowLong/GetClassLong.
            const suffix = wide ? 'W' : 'A';
            const getClass = api(win, 'GetClassLong' + suffix, 'uint32', ['pointer', 'int']);
            const atom = getClass(hwnd, -32);
            if (!atom || atom > 0xffff) return 'class_unverified';
            return [atom, wide, api(win, 'GetWindowLong' + suffix, 'int32', ['pointer', 'int'])(hwnd, -4) >>> 0,
                getClass(hwnd, -24), creator];
        }

        const a = snapshot();
        if (typeof a === 'string') return a;
        const b = snapshot();
        if (typeof b === 'string' || a.some((value, i) => value !== b[i])) return 'window_changed';

        // Native IA32 MEMORY_BASIC_INFORMATION is seven DWORDs (no PartitionId).
        // Check only values numerically inside the already pinned main image.
        const base = module.base.toUInt32();
        const query = api(kernel, 'VirtualQuery', 'uint32', ['pointer', 'pointer', 'uint32']);
        const region = Memory.alloc(28);
        const main = address => {
            if (address < base || address - base >= module.size || query(ptr(address), region, 28) !== 28)
                return false;
            const protect = region.add(20).readU32();
            return region.add(4).readU32() === base && region.add(16).readU32() === 0x1000 &&
                region.add(24).readU32() === 0x1000000 && (protect === 0x10 || protect === 0x20);
        };
        const [, , current, registered] = a;
        const instanceCode = main(current);
        // Locator only: class metadata can corroborate stability but does
        // not qualify the installed instance. An in-image value is a review
        // nominee, not proof of execution, lock, or lifetime.
        if (locator) return instanceCode ? (detailed ? a : 'installed_instance_candidate') : 'no_installed_game_entry_candidate';
        const classCode = main(registered);
        if (!instanceCode && !classCode) return 'no_game_entry_candidate';
        return !instanceCode ? 'class_only' : !classCode ? 'instance_only' :
            current === registered ? 'same_entry' : 'distinct_entries';
    } catch (_) {
        return 'window_metadata_unavailable';
    }
}

// RegisterClass inputs supply the documented actual WNDPROC function pointer,
// unlike GetWindowLong's possibly opaque return. Keep only bounded scalar
// tuples from successful registrations on this process's initial run.
function registeredWindowCallbacks(module) {
    const records = new Map(), hooks = [], seen = new Set();
    const base = module.base.toUInt32();
    let win, moduleObserver = null, installed = false;
    let generation = 0, usable = true, closeFailed = false;
    function hook(name, callback) {
        const site = win.getExportByName(name), key = site.toString();
        if (seen.has(key)) throw new Error();
        seen.add(key);
        hooks.push(Interceptor.attach(site, callback));
    }
    function read(address, extended) {
        if (!bounded(address, extended ? 48 : 40) || (extended && u32(address) !== 48)) throw new Error();
        const offset = extended ? 4 : 0, proc = u32(address + offset + 4);
        if (u32(address + offset + 16) !== base || proc < base || proc - base >= module.size)
            throw new Error();
        return proc;
    }
    function install(found) {
        installed = true;
        try {
            win = found;
            for (const suffix of ['A', 'W']) {
                for (const extended of [false, true]) {
                    hook('RegisterClass' + (extended ? 'Ex' : '') + suffix, {
                        onEnter(args) {
                            const error = this.lastError;
                            try {
                                this.info = args[0].toUInt32();
                                this.proc = read(this.info, extended);
                            } catch (_) { this.proc = null; }
                            finally { this.lastError = error; }
                        },
                        onLeave(result) {
                            const atom = result.toUInt32() & 0xffff;
                            if (!atom || !usable) return;
                            generation++;
                            if (!records.has(atom) && records.size >= 128) {
                                usable = false; records.clear(); return;
                            }
                            const error = this.lastError;
                            try {
                                if (!this.proc || read(this.info, extended) !== this.proc) throw new Error();
                                const row = [suffix === 'W', this.proc, Process.getCurrentThreadId()];
                                if (records.has(atom) &&
                                    (!records.get(atom) || row.some((v, i) => records.get(atom)[i] !== v)))
                                    records.set(atom, null); // Ambiguous atom, never reuse it.
                                else records.set(atom, row);
                            } catch (_) { records.set(atom, null); }
                            finally { this.lastError = error; }
                        }
                    });
                }
                // No class names or opaque atoms are read from UnregisterClass.
                // A successful unregistration retires the whole retained generation.
                hook('UnregisterClass' + suffix, {onLeave(result) {
                    if (result.toInt32()) { generation++; records.clear(); }
                }});
            }
            Interceptor.flush();
        } catch (_) {
            try { close(); } catch (_) { /* owned child cleanup; later retirement refuses */ }
        }
    }
    function sameModule(a, b) {
        return a && b && a.base.toUInt32() === b.base.toUInt32() && a.path.toLowerCase() === b.path.toLowerCase();
    }
    function loaded() {
        try { return Process.getModuleByName('user32.dll'); }
        catch (_) { return null; }
    }
    function closeObserver() {
        const observer = moduleObserver;
        moduleObserver = null;
        try { observer?.detach(); } catch (_) { closeFailed = true; usable = false; }
    }
    function close() {
        usable = false;
        records.clear();
        closeObserver();
        // Only this owner detaches these listeners, once each, even after a
        // partial install or a failed detach. The enclosing child still exits.
        for (const listener of hooks.splice(0)) {
            try { listener.detach(); } catch (_) { closeFailed = true; }
        }
        if (closeFailed) throw new Error();
    }
    listeners.push({detach() { try { close(); } catch (_) { /* owned child cleanup */ } }});
    const found = loaded();
    if (found) install(found);
    else {
        // A suspended Windows process may not have loaded USER32 yet.
        // Observe only its natural load, and detach as soon as it is installed.
        try {
            const observer = Process.attachModuleObserver({onAdded(added) {
                if (!usable || installed || added.name.toLowerCase() !== 'user32.dll' || !sameModule(added, loaded())) return;
                install(added);
                closeObserver();
            }});
            moduleObserver = observer;
            if (installed) closeObserver(); // onAdded may have run synchronously.
        } catch (_) { try { close(); } catch (_) { /* owned child cleanup */ } }
    }
    return {
        qualify(sample) {
            const [atom, wide, current, registered, creator] = sample, row = records.get(atom);
            return usable && sameModule(win, loaded()) && current === registered && row &&
                row[0] === wide && row[1] === current && row[2] === creator ? generation : null;
        },
        valid(epoch) { return usable && sameModule(win, loaded()) && epoch === generation; },
        close
    };
}

function watchWindowCallback(module, window, pollThread, sample, classes) {
    const epoch = classes.qualify(sample);
    if (epoch === null) return null;
    const witness = {active: false, complete: false, invalid: false, polls: 0, deadline: Date.now() + 3000};
    const [,, address,, creator] = sample;
    witness.current = () => {
        const now = titleWindowEntry(module, window, pollThread, true, true);
        return classes.valid(epoch) && Array.isArray(now) && now.every((v, i) => v === sample[i]);
    };
    try {
        witness.listener = Interceptor.attach(ptr(address), {
            onEnter(args) {
                if (witness.invalid) return;
                if (witness.active) { witness.invalid = true; return; }
                if (args[0].toUInt32() !== window || Process.getCurrentThreadId() !== creator) return;
                const message = args[1].toUInt32();
                // Retire on recreation/destruction even after the first observed return.
                if (message === 1 || message === 2 || message === 0x81 || message === 0x82) { witness.invalid = true; return; }
                if (witness.complete || (message !== 0x0f && (message !== 0x113 || args[3].toUInt32() !== 0))) return;
                const error = this.lastError;
                witness.active = true;
                try {
                    if (!witness.current() || witness.invalid) {
                        witness.invalid = true; witness.active = false; return;
                    }
                    this.callbackWitness = true;
                } finally { this.lastError = error; }
            },
            onLeave() {
                if (!this.callbackWitness) return;
                const error = this.lastError;
                try {
                    if (witness.invalid || !witness.active || Process.getCurrentThreadId() !== creator ||
                        !witness.current()) witness.invalid = true;
                    else witness.complete = true; // A matching return, not LRESULT semantics.
                } finally { witness.active = false; this.lastError = error; }
            }
        });
        Interceptor.flush();
        return witness;
    } catch (_) {
        witness.listener?.detach();
        return null;
    }
}

rpc.exports = {
    accessibilityphase(phase, expectedWindow) {
        return requestAccessibilityPhase?.(phase, expectedWindow) === true;
    },
    requesttitlewindowentry(expectedWindow) {
        return requestTitleWindowEntry?.(expectedWindow) === true;
    },
    install(expectedPath, rules, diagnostic) {
        const module = Process.mainModule;
        const windowsPath = name => name.replace(/^\\\\\?\\/, '').toLowerCase();
        if (listeners.length || Process.platform !== 'windows' || Process.arch !== 'ia32' ||
            module.base.toUInt32() !== BASE || windowsPath(module.path) !== windowsPath(expectedPath) ||
            !validRules(rules) || !SITES.every(([site, bytes]) =>
                site - BASE + bytes.length / 2 <= module.size && matches(site, bytes))) return false;
        const watchTitleCommand = diagnostic === 'title_command';
        const locateWindowEntry = diagnostic === 'title_window_locator';
        const watchWindowEntry = diagnostic === 'title_window_entry' || locateWindowEntry;
        const watchAccessibility = diagnostic === 'title_accessibility';
        const watchTitle = watchTitleCommand || watchAccessibility || watchWindowEntry;
        const scopeLost = watchWindowEntry ? 'title_window_entry_context_retired' :
            watchAccessibility ? 'title_accessibility_scope_lost' : 'title_command_context_unavailable';
        if (diagnostic !== undefined && (!watchTitle || rules.length !== 1 ||
            rules[0].family !== 'window.poll' || rules[0].marker !== 'title' ||
            !keys(rules[0].where, 'continuation') || rules[0].where.continuation !== TITLE_POLL)) return false;
        let title = null, titleClosed = false, titlePending = null, titleRetired = false;
        let followingTitleCommand = false;
        let accessibilityPhase = 0, requestedPhase = 0, windowRequest = null;
        let registeredClasses = null, callbackWitness = null;

        function retireTitle(reason) {
            titleRetired = true;
            titlePending = null;
            windowRequest = null;
            try { callbackWitness?.listener.detach(); }
            catch (_) { reason = scopeLost; }
            try { registeredClasses?.close(); }
            catch (_) { reason = scopeLost; }
            callbackWitness = null;
            send(reason);
        }

        function enterTitlePoll(invocation, ctx) {
            if (titleRetired) return;
            const window = invocation.context.ecx.toUInt32();
            if (followingTitleCommand) {
                if (ctx !== title.ctx) return;
                try {
                    if (titlePending) throw new Error();
                    titlePending = {ctx, window, nextPoll: titleNextPoll(ctx, window, title)};
                    invocation.titleReceipt = titlePending;
                } catch (_) {
                    retireTitle('title_command_next_scope_lost');
                }
                return;
            }
            try {
                if (!windowPoll(ctx, {continuation: TITLE_POLL})) {
                    // A different script poll in the bound interpreter means
                    // we cannot assume the old Title lifetime still exists.
                    if (title?.ctx === ctx) retireTitle(scopeLost);
                    return;
                }
                const key = titleOwner(ctx, window);
                if (titlePending || (title && title.key !== key)) throw new Error();
                const token = {ctx, window, key, phase: requestedPhase, entryRequest: windowRequest,
                    callbackClosed: callbackWitness?.complete === true,
                    command: watchTitleCommand && titleClosed ? u32(invocation.context.esp.toUInt32() + 4) : null};
                titlePending = token;
                invocation.titleReceipt = token;
                if (title === null) {
                    title = {ctx, key};
                    if (watchTitleCommand) send('title');
                }
            } catch (_) {
                retireTitle(scopeLost);
            }
        }

        function leaveTitlePoll(invocation, result) {
            if (titleRetired || !titlePending || invocation.titleReceipt !== titlePending) return;
            const {command, ctx, window, key, phase, entryRequest, nextPoll, callbackClosed} = titlePending;
            titlePending = null;
            if (nextPoll) {
                try {
                    const after = titleNextPoll(ctx, window, title);
                    if (after.scene !== nextPoll.scene || after.owner !== nextPoll.owner) throw new Error();
                    // Report only a closed logical poll without successful output.
                    // Not a proven input-ready render, offer, or command copyback.
                    retireTitle(result.toInt32() === 0 ? 'title_command_next_busy' :
                        {marker: 'title_command_next_poll', scene: after.scene});
                } catch (_) {
                    retireTitle('title_command_next_scope_lost');
                }
                return;
            }
            try {
                if (!windowPoll(ctx, {continuation: TITLE_POLL}) || titleOwner(ctx, window) !== key) throw new Error();
                if (watchWindowEntry) {
                    if (result.toInt32() === 0) {
                        // Do not inspect a successful command, or rearm.
                        retireTitle('title_window_entry_command_retired');
                    } else if (!titleClosed) {
                        titleClosed = true;
                        send('title_window_entry_ready');
                    } else if (callbackWitness) {
                        const savedError = invocation.lastError;
                        try {
                            if (callbackWitness.invalid || callbackClosed ||
                                ++callbackWitness.polls >= 512 || Date.now() >= callbackWitness.deadline) {
                                const executed = callbackClosed && callbackWitness.current() && !callbackWitness.invalid;
                                retireTitle({marker: 'title_window_entry_closed', entry: 'installed_instance_candidate',
                                    execution: executed ? 'executed' : 'unverified'});
                            }
                        } finally { invocation.lastError = savedError; }
                    } else if (entryRequest && entryRequest === windowRequest) {
                        // Only the poll that entered with this one-shot request
                        // can sample. A pre-request close cannot spend it.
                        const savedError = invocation.lastError;
                        let entry;
                        try {
                            const thread = Process.getCurrentThreadId();
                            entry = titleWindowEntry(module, entryRequest.expectedWindow, thread,
                                locateWindowEntry, locateWindowEntry);
                            if (!windowPoll(ctx, {continuation: TITLE_POLL}) || titleOwner(ctx, window) !== key)
                                throw new Error();
                            if (Array.isArray(entry)) {
                                callbackWitness = registeredClasses && watchWindowCallback(module,
                                    entryRequest.expectedWindow, thread, entry, registeredClasses);
                                if (callbackWitness) return;
                                retireTitle({marker: 'title_window_entry_closed', entry: 'installed_instance_candidate',
                                    execution: 'unverified'});
                            } else {
                                retireTitle({marker: 'title_window_entry_closed', entry});
                            }
                        } finally { invocation.lastError = savedError; }
                    }
                    return;
                }
                if (watchAccessibility) {
                    if (result.toInt32() === 0) {
                        // A command in the bracket invalidates the passive
                        // owner observation. Never read its output slot.
                        retireTitle(scopeLost);
                    } else if (!titleClosed) {
                        titleClosed = true;
                        send('title_accessibility_ready');
                    } else if (phase && phase === requestedPhase) {
                        requestedPhase = 0;
                        accessibilityPhase = phase;
                        if (phase === 1) send('title_accessibility_before');
                        else retireTitle('title_accessibility_after');
                    }
                    return;
                }
                if (result.toInt32() !== 0) {
                    // No successful output from this poll. This is not a claim
                    // that every queue was empty or that any control was ready.
                    titleClosed = true;
                    return;
                }
                if (command === null) {
                    retireTitle('title_command_prebaseline');
                    return;
                }
                const control = titleCommand(command);
                if (control === null) {
                    retireTitle('title_command_other');
                    return;
                }
                followingTitleCommand = true;
                send({marker: 'title_command_seen', control});
            } catch (_) {
                retireTitle(watchWindowEntry ? (titleClosed ? 'title_window_entry_close_invalid' :
                    'title_window_entry_ready_invalid') : 'title_command_context_unavailable');
            }
        }

        let next = 0, configWindow = 0, configContext = 0;
        let startContext = 0, dialogue = null, dialogueRetired = false, lastDialogueProbe = -1, page = null;
        const observePage = rules.length === 3 && rules[0].marker === 'title' &&
            rules[0].where.continuation === 0x2702f && rules[1].marker === 'new_game' &&
            rules[1].where.entry === 0x8f83 && rules[1].where.continuation === 0x251eb &&
            rules[2].where.value === 'dialogue_ready';
        function dialogueProbe(label) {
            const index = DIALOGUE_PROBES.indexOf(label);
            if (index <= lastDialogueProbe) return;
            lastDialogueProbe = index;
            send({dialogue_probe: label});
        }
        function unavailable(reason = 'context_unavailable') {
            next = rules.length;
            send(reason);
        }
        function observe(family, match) {
            const rule = rules[next];
            if (rule?.family !== family) return;
            try {
                const result = match(rule.where);
                if (!result) return;
                next++;
                send(result === true ? rule.marker : {marker: rule.marker, step: result.step});
            } catch (_) {
                unavailable();
            }
        }
        try {
            listeners.push(Interceptor.attach(ptr(POLL), {
                onEnter() {
                    const caller = this.returnAddress.toUInt32();
                    if (caller !== BASE + 0x485d5 && caller !== BASE + 0x48615) return;
                    const ctx = this.context.edi.toUInt32();
                    if (watchTitle) {
                        enterTitlePoll(this, ctx);
                        return;
                    }
                    const wantsBgm = rules[next]?.where.value === 'bgm_step';
                    if (wantsBgm) {
                        // Reuse only this existing poll callback. An unrelated
                        // VM, HWND wrapper/sprite window, or poll does not count.
                        if (ctx !== configContext || this.context.ecx.toUInt32() !== configWindow) return;
                        try {
                            if (!windowPoll(ctx, {continuation: CONFIG_POLL_CONTINUATION})) return;
                            this.commandOrdinal = next;
                            this.bgmCommand = u32(this.context.esp.toUInt32() + 4);
                        } catch (_) {
                            unavailable('bgm_command_context_unavailable');
                        }
                        return;
                    }
                    observe('window.poll', where => {
                        if (where.value === 'dialogue_ready') {
                            if (dialogueRetired || ctx !== startContext) return false;
                            const sample = firstDialoguePoll(ctx, this.context.ecx.toUInt32(), where);
                            if (!dialogue) {
                                if (sample === false) dialogueProbe('owner_missing');
                                else if (sample?.shown) {
                                    dialogueRetired = true;
                                    if (sample.total === 0) {
                                        const authored = page?.next === FIRST_PAGE_CALLS.length && page.owner === sample.scenario;
                                        dialogueProbe(EMPTY_LATCH_PROBES[dialogueInputBuffer(sample.sprite)][authored ? 1 : 0]);
                                    } else {
                                        dialogueProbe(sample.revealed < sample.total ? 'first_latch_pending' :
                                            sample.revealed > sample.total ? 'first_latch_overshoot' : 'first_ready');
                                    }
                                } else if (sample && sample.revealed < sample.total) {
                                    dialogue = sample;
                                    dialogueProbe('armed');
                                } else if (sample) {
                                    dialogueProbe(sample.total > 0 && sample.revealed === sample.total
                                        ? 'first_complete' : 'no_active_text');
                                }
                                return false;
                            }
                            // Preserve rejection order; classify the first failed invariant only.
                            const retired = sample === null ? 'source_retired' :
                                sample === false || dialogue.key !== sample.key ? 'owner_retired' :
                                dialogue.total !== sample.total ? 'total_retired' :
                                sample.revealed < dialogue.revealed ? 'regression_retired' :
                                sample.revealed > sample.total ? 'overshoot_retired' :
                                sample.shown && sample.revealed < sample.total ? 'early_latch_retired' : null;
                            if (retired) {
                                // Cannot reuse a stale prompt or re-arm on another owner/generation.
                                dialogueRetired = true;
                                dialogueProbe(retired);
                                return false;
                            }
                            dialogue = sample;
                            return sample.shown && sample.revealed === sample.total;
                        }
                        if (!windowPoll(ctx, where)) return false;
                        if (observePage && next === 0) page = {ctx, started: false, next: 0, owner: null};
                        if (where.continuation === CONFIG_POLL_CONTINUATION &&
                            rules[next + 1]?.where.value === 'bgm_step') {
                            configWindow = this.context.ecx.toUInt32();
                            configContext = ctx;
                            if (!bounded(configWindow, 4)) throw new Error();
                        }
                        return true;
                    });
                },
                onLeave(result) {
                    if (watchTitle) {
                        leaveTitlePoll(this, result);
                        return;
                    }
                    if (this.commandOrdinal !== next || result.toInt32() !== 0) return;
                    try {
                        const receipt = bgmCommand(this.bgmCommand);
                        if (receipt !== null) send(receipt);
                    } catch (_) {
                        unavailable('bgm_command_context_unavailable');
                    }
                }
            }));
            // The passive Title command witness only needs the queue listener.
            if (watchTitle) {
                if (locateWindowEntry) registeredClasses = registeredWindowCallbacks(module);
                Interceptor.flush();
                if (watchAccessibility) {
                    requestAccessibilityPhase = (phase, expectedWindow) => {
                        if (titleRetired || !titleClosed || requestedPhase ||
                            (phase !== 1 && phase !== 2) || phase !== accessibilityPhase + 1) return false;
                        if (expectedWindow !== undefined) return false;
                        requestedPhase = phase;
                        return true;
                    };
                }
                if (watchWindowEntry) {
                    requestTitleWindowEntry = expectedWindow => {
                        if (titleRetired || !titleClosed || windowRequest ||
                            !Number.isInteger(expectedWindow) || expectedWindow <= 0 ||
                            expectedWindow > 0xffffffff) return false;
                        windowRequest = {expectedWindow};
                        return true;
                    };
                }
                return true;
            }

            // Frida's instruction-probe form: EAX = committed CSX entry and
            // EBP = interpreter. No function-argument or return-address view.
            listeners.push(Interceptor.attach(ptr(CALL_COMMIT), function () {
                const ctx = this.context.ebp.toUInt32(), entry = this.context.eax.toUInt32();
                if (page?.ctx === ctx) {
                    // Optional evidence may fail closed; it cannot break the existing route.
                    try { firstPageCommit(page, ctx, entry); } catch (_) { page = null; }
                }
                observe('script.call', where => {
                    if (where.value === 'bgm_step' && ctx !== configContext) return false;
                    const result = scriptCall(ctx, entry, where);
                    if (result && where.entry === 0x8f83 && where.continuation === 0x251eb) {
                        startContext = ctx;
                        if (page?.ctx === ctx) {
                            try {
                                page.started = matches(scriptImage(ctx) + 0x251c9, START_CALL);
                            } catch (_) { page = null; }
                        }
                    }
                    return result;
                });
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
