'use strict';

// Pinned Hy adapter. No game method invocation or input. See HY_UI_PUMP_WIRE.md.
function hySrControlCatalog() {
    const PANEL = 0x5c9d20, BUTTON = 0x5c9e94;
    const types = new Set([PANEL, BUTTON, 0x5ca008, 0x5ca484]);
    const code = (p, n = 1) => p >= 0x401000 && p + n <= 0x57c400;
    const image = (p, n) => code(p, n) || (p >= 0x57d000 && p + n <= 0x5dcc00);
    const read16 = p => u8(p) | (u8(p + 1) << 8);
    let wanted = null, snapshot = null, observation = 0, watched = null, result = null, pump = null;
    let pointRefusal = null, clickRefusal = null;
    let pointerAvailable=false;
    const pointWait=hySrClosedWait(null),hitWait=hySrClosedWait(false);
    let rhythm = null;
    let story = null, advancing = null, nextStory = null, storyRevoked = false;
    const context = (owner,hyp,thread) => ({owner,hyp,thread,pumpCaller:0x41f123});
    function abandonStory() {
        if (advancing || nextStory || watched?.target.story) { storyRevoked = true; result = null; }
        advancing = nextStory = null;
        if (watched?.target.story) watched = null;
        if (snapshot?.story) snapshot = null;
        if (wanted?.prior?.story || wanted?.successor) wanted = null;
        if (pump?.watch?.target.story || pump?.advancing) pump.bad = true;
    }
    function clickFailure(w,reason) {
        if (!w?.pointDelivered || w.target.story) return null;
        return {generation:w.view.generation,id:w.id,refused:reason,...w.trace};
    }
    function capturePhase(w,shape) {
        if (w.trace.capture==='changed') return;
        if (w.trace.capture==='chain' || w.trace.capture==='flat') {
            if (shape!==w.trace.capture) w.trace.capture='changed';
        } else if (shape) w.trace.capture=shape;
        else if (w.trace.capture==='not_seen') w.trace.capture='unverified';
    }
    function retireWatch(reason) {
        // A refused, never-delivered grant is different from a pending
        // pump. Retain only the existing watch's finite terminal outcome.
        if (watched) {
            const generation=watched.view.generation;
            if (!watched.pointDelivered) pointRefusal={generation,refused:reason};
            else clickRefusal=clickFailure(watched,reason);
            pointWait.finish(generation,pointRefusal?.generation===generation?pointRefusal:null);
            hitWait.finish(generation,false);
        }
        if (watched?.target.story) abandonStory(); else watched=null;
    }
    function storyView(s) {
        const root=u32(s.hyp+0x4d8), id=s.novel ? 'tsubwinunit.novelwinmousedown' : 'tsubwinunit.meswinmousedown';
        const target={story:s, chain:[root,u32(s.avg+0x50),s.panel], point:s.point};
        return {owner:s.owner,hyp:s.hyp,thread:s.thread,window:s.window,root,vector:membership(root),
            witness:[...s.witness,'story_wait','none',id], candidates:new Map([[id,target]]),
            state:{scene:'story_wait',selection:'none'}, story:s};
    }
    // The private dispatcher path has one occurrence lease; it cannot
    // skip an unclosed or competing dispatch to find a convenient successor.
    const dispatchHooks = {
        interested: () => !!story && !!(advancing || nextStory || watched?.target.story || snapshot?.story
                                         || wanted?.prior?.story || wanted?.successor),
        fault: () => { abandonStory(); story=null; },
        enter(o) {
            const a=advancing, p=pump;
            if (!a || !p || p.bad || a.inDispatch || a.barrier || Date.now()>a.deadline
                || o.thread!==a.watch.view.thread || o.receiver!==a.release.entry.sample.vm
                || o.avg!==a.release.entry.sample.avg) { abandonStory(); return; }
            if (!a.first) {
                a.first=story.firstDispatch(a.release,{...p.ctx,receiver:o.receiver,caller:o.caller},o.ordinal);
                if (!a.first) { abandonStory(); return; }
            }
            a.inDispatch=o.ordinal;
        },
        returned(o) {
            const a=advancing;
            if (!a || a.inDispatch!==o.ordinal || o.thread!==a.watch.view.thread || !pump || pump.bad) {
                abandonStory(); return;
            }
            a.inDispatch=null;
            if (!o.barrier) return;
            const f=o.barrier.fields;
            if (f.after_halted || f.after_pending || f.after_kind>1) { abandonStory(); return; }
            if (f.after_kind===1) {
                if (f.avg_mode!==3 || !f.yielded) { abandonStory(); return; }
                a.barrier={...o.barrier,first:a.first,ordinal:o.ordinal};
            }
        }
    };
    function installStory(expectedPath) {
        if (typeof hySrStoryWaitProfile!=='function' || typeof hySrDispatchProvider!=='function') return true;
        story=hySrStoryWaitProfile({u8,u32});
        // A different/unavailable story anchor must never invent an offer.
        if (story.codeMatches()!==true) { story=null; return true; }
        if (!hySrDispatchProvider(dispatchHooks).install(expectedPath)) return false;
        return !!Interceptor.attach(ptr(0x436acc), {
            onEnter() {
                if (!story) return;
                const p=pump, w=p?.watch;
                if (advancing || nextStory) { abandonStory(); return; }
                if (!w?.target.story) {
                    if (watched?.target.story || snapshot?.story || wanted?.prior?.story) abandonStory();
                    return;
                }
                if (!w.armed || !w.hit || p.bad || p.hit || watched!==w || this.threadId!==p.ctx.thread
                    || Date.now()>w.deadline) { abandonStory(); return; }
                try {
                    const entry=story.releaseEntry(w.target.story,{...p.ctx,receiver:this.context.eax.toUInt32(),
                        caller:this.returnAddress.toUInt32(),esp:this.context.esp.toUInt32()});
                    if (!entry) { abandonStory(); return; }
                    this.advanceEntry={p,entry};
                    p.hit=true;
                } catch (_) { abandonStory(); }
            },
            onLeave() {
                const proof=this.advanceEntry;
                if (!proof) return;
                const {p,entry}=proof;
                if (!story || p!==pump || p.bad || this.threadId!==p.ctx.thread || !watched || watched!==p.watch) {
                    abandonStory(); return;
                }
                const release=story.releaseExit(entry,p.ctx);
                if (!release) { abandonStory(); return; }
                p.returned=true;
                // The first VM dispatch may occur in THIS pump, before the
                // host has released the physical mouse. Track now, publish later.
                advancing={watch:watched,release,first:null,inDispatch:null,barrier:null,closed:false,
                    deadline:Date.now()+100000};
            }
        });
    }
    const fail = () => { throw new Error('control_catalog_unverified'); };
    const yes = p => flag(p) === 1;
    function flag(p) {
        const value = u8(p);
        if (value !== 0 && value !== 1) fail();
        return value;
    }
    function name(p) {
        if (!image(p, 1)) fail();
        const n = u8(p);
        if (!n || n > 48 || !image(p + 1, n)) fail();
        let text = '';
        for (let i = 1; i <= n; i++) text += String.fromCharCode(u8(p + i));
        if (!/^[A-Za-z][A-Za-z0-9_]*$/.test(text)) fail();
        return [text.toLowerCase(), n + 1];
    }
    function vmt(p) {
        if (!image(p - 0x4c, 0x50) || u32(p - 0x4c) !== p) fail();
        const size = u32(p - 0x28);
        if (size < 0x24 || size > 0x10000) fail();
        return size;
    }
    function membership(p) {
        const begin = u32(p + 0x34), end = u32(p + 0x38), span = end - begin;
        if (span < 0 || span > 256 || span % 4 || ((begin !== 0 || span) && !data(begin, span || 4))) fail();
        return [begin, end];
    }
    function bindings(sender, cache) {
        const callback = u32(sender + 0xb0), receiver = u32(sender + 0xb4);
        if (!code(callback) || !data(receiver, 4)) return null;
        const ownerVmt = u32(receiver);
        // Published metadata is immutable on the pinned build. Decode only
        // the live receiver type, once per bounded sample, never a screen list.
        if (!cache.has(ownerVmt)) {
            if (cache.size >= 16) fail();
            let size, form, fields, methods;
            try {
                size = vmt(ownerVmt);
                [form] = name(u32(ownerVmt - 0x2c));
                const fieldTable = u32(ownerVmt - 0x38), methodTable = u32(ownerVmt - 0x34);
                if (!image(fieldTable, 6) || !image(methodTable, 2)) fail();
                const count = read16(fieldTable), cls = u32(fieldTable + 2), methodCount = read16(methodTable);
                if (count > 128 || methodCount > 128 || !image(cls, 2)) fail();
                const classCount = read16(cls);
                if (!classCount || classCount > 32 || !image(cls, 2 + 4 * classCount)) fail();
                const pointers = Array.from({length:classCount}, (_, i) => {
                    const ref = u32(cls + 2 + 4 * i);
                    if (!image(ref, 4)) fail();
                    const type = u32(ref);
                    vmt(type);
                    return type;
                });
                fields = new Map();
                const fieldOffsets = new Set(), fieldNames = new Set();
                for (let p = fieldTable + 6, i = 0; i < count; i++) {
                    if (!image(p, 7)) fail();
                    const offset = u32(p), typeIndex = read16(p + 4), [field, n] = name(p + 6);
                    if (offset < 4 || offset % 4 || offset > size - 4 || typeIndex >= pointers.length
                        || fieldOffsets.has(offset) || fieldNames.has(field)) fail();
                    fieldOffsets.add(offset); fieldNames.add(field);
                    if (pointers[typeIndex] === BUTTON) fields.set(offset, field);
                    p += 6 + n;
                }
                methods = new Set();
                for (let p = methodTable + 2, i = 0; i < methodCount; i++) {
                    if (!image(p, 7)) fail();
                    const span = read16(p), target = u32(p + 2), [, n] = name(p + 6);
                    if (span < 6 + n || span > 512 || !image(p, span) || !code(target) || methods.has(target)) fail();
                    methods.add(target);
                    p += span;
                }
            } catch (_) {
                cache.set(ownerVmt, null);
                return null;
            }
            cache.set(ownerVmt, {size, form, fields, methods});
        }
        const cls = cache.get(ownerVmt);
        if (!cls || !cls.methods.has(callback) || !data(receiver, cls.size)) return null;
        const matches = [...cls.fields].filter(([offset]) => u32(receiver + offset) === sender);
        if (matches.length !== 1) return null;
        const [[offset, field]] = matches, id = `${cls.form}.${field}`;
        if (id.length > 64) return null;
        return {id, identity: [sender, ownerVmt, receiver, offset, callback, u32(sender + 0xc)]};
    }
    function scope(owner, hyp, thread) {
        return typed(owner, OWNER_TYPE, 0x3c) && typed(hyp, 0x58369c, 0x508)
            && boundGlobal(OWNER_SLOT, OWNER_GLOBAL) === owner && boundGlobal(HYP_SLOT, HYP_GLOBAL) === hyp
            && thread > 0 && u32(owner + 8) === thread && !yes(owner + 0xc);
    }
    function clipped(node, ox, oy, clip, root) {
        const [x,y,w,h]=[0x68,0x6c,0x70,0x74].map(off=>u32(node+off)|0);
        if ([x,y,w,h].some(v=>Math.abs(v)>4096) || w<0 || h<0
            || (root && (x || y || w!==640 || h!==480))) fail();
        ox+=x; oy+=y;
        return [ox,oy,Math.max(clip[0],ox),Math.max(clip[1],oy),
            Math.min(clip[2],ox+w),Math.min(clip[3],oy+h)];
    }
    function read(owner, hyp, thread, pendingRhythm=false, privatePending=false) {
        if (!scope(owner, hyp, thread) || yes(owner + 0x34)) return null;
        const window = u32(hyp + 0x14c), root = u32(hyp + 0x4d8);
        if (!window || !typed(root, PANEL_TYPE, 0x78)) return null;
        // Preserve ordinary menu/WAIT readiness and the private pending
        // FIFO witness used only to validate an already issued pointer.
        // Perform is state-only, with no input offers: independently prove
        // the actual normal update and SheetP draw instead.
        const ordinary=[2,4].includes(u8(hyp+0x2d8)) && (privatePending || u32(hyp+0x388)===0);
        const storyWait=ordinary && story?.readWait(context(owner,hyp,thread));
        if (storyWait) return storyView(storyWait);
        const performance=rhythm?.read(context(owner,hyp,thread),pendingRhythm);
        if (performance) return {owner,hyp,thread,window,root,vector:membership(root),
            witness:[...performance.witness,'rhythm_ready'],candidates:new Map(),
            state:{scene:'rhythm_ready',selection:performance.selection},rhythm:performance.witness};
        // A typed active MusicUnit with no closed paint yet is pending, not
        // a generic clickable tree that could abort the in-flight witness.
        if (!ordinary || rhythm?.qualifies(context(owner,hyp,thread))) return null;
        const cache = new Map(), seen = new Set(), candidates = new Map(), duplicates = new Set();
        const vector = membership(root);
        const witness = [owner, hyp, thread, window, u8(hyp + 0x2d8), root, ...vector];
        function walk(p, parent, depth, originX, originY, clip, path) {
            if (depth > 12 || seen.size >= 192 || seen.has(p) || !data(p, 0x78)) fail();
            seen.add(p);
            const type = u32(p), enabled = yes(p + 0x24), visible = yes(p + 0x25);
            if (!types.has(type) || u32(p + 0x2c) !== parent) fail();
            if (!enabled || !visible) return;
            if (u32(p + 0x54)) fail();
            const mouse = yes(p + 0x27);
            flag(p + 0x28);  // Still validate actual routing metadata.
            const [ox,oy,l,t,r,b] = clipped(p,originX,originY,clip,!depth);
            if (l >= r || t >= b) return;
            const chain = [...path, p];
            if (type === BUTTON && mouse && yes(p + 0x148)) {
                const binding = bindings(p, cache);
                if (binding) {
                    const {id, identity} = binding;
                    if (candidates.has(id)) { candidates.delete(id); duplicates.add(id); }
                    if (!duplicates.has(id)) candidates.set(id, {identity, chain, chainTypes:chain.map(u32),
                        point: [Math.floor((l + r) / 2), Math.floor((t + b) / 2)]});
                }
            }
            const [begin, end] = membership(p);
            for (let i = end - 4; i >= begin; i -= 4) walk(u32(i), p, depth + 1, ox, oy, [l,t,r,b], chain);
        }
        walk(root, 0, 0, 0, 0, [0, 0, 640, 480], []);
        if (!seen.size || candidates.size > 96) return null;
        // Keep the root vector identity stable during this traversal.
        if (!sameFields(vector,membership(root))) return null;
        const view = {owner, hyp, thread, window, root, vector, witness, candidates};
        if (typeof hySrSemanticState === 'function') {
            const state = hySrSemanticState(view);
            if (state === null || typeof state?.scene !== 'string' || typeof state.selection !== 'string'
                || !Array.isArray(state.ids) || !state.ids.length || state.ids.length > candidates.size
                || new Set(state.ids).size !== state.ids.length || !state.ids.every(id => candidates.has(id))) return null;
            const ids = [...state.ids].sort();
            witness.push(state.scene, state.selection);
            view.state = {scene:state.scene, selection:state.selection};
            view.candidates = new Map(ids.map(id => [id, candidates.get(id)]));
        }
        // The lease witnesses the independently projected action catalog, not
        // decoration geometry. A blinking ornament or another button's
        // animation must not retire an otherwise identical semantic offer.
        // Every full walk still validates the live tree and clips candidates.
        for (const [id,target] of [...view.candidates].sort(([a],[b])=>a<b?-1:a>b?1:0)) {
            witness.push(id,...target.identity,target.chain.length);
            for (let i=0; i<target.chain.length; i++) witness.push(target.chain[i],target.chainTypes[i]);
        }
        return view;
    }
    function fresh(view, thread, privatePending=false) {
        const current = read(view.owner, view.hyp, thread, false, privatePending);
        return current && sameFields(current.witness, view.witness) ? current : null;
    }
    function armSample(w, previous, thread, phase) {
        const current=read(previous.owner,previous.hyp,thread);
        if (!current) return {refused:phase+'_view'};
        const target=current.candidates.get(w.id);
        if (!target) return {refused:phase+'_candidate'};
        if (!sameFields(current.witness,previous.witness)) return {refused:phase+'_changed'};
        return {view:current,target};
    }
    function freshWatch(w,thread) {
        // On the same owned worker, a pending normal GUI record does
        // not change this privately rechecked menu catalog/binding.
        // No public view or initial move certificate is obtained here.
        const current=fresh(w.view,thread,!w.target.story), selected=current?.candidates.get(w.id);
        // Only the selected pointer must keep its exact clipped point;
        // other controls can move. Story still requires its full private
        // VM/marker witness via fresh(), not this menu projection.
        return !!selected && sameFields(selected.point,w.target.point);
    }
    function bindingCurrent(expected, ctx, sender) {
        if (u32(ctx.hyp + 0x14c) !== ctx.window || expected.identity[0] !== sender
            || !typed(sender, BUTTON, 0x170) || !yes(sender + 0x148)) return false;
        // The arm's closed samples already established the published slot
        // and method. Recheck the live binding, not the whole static RTTI
        // table, on each hovered or release pump.
        const [, formVmt, receiver, offset, callback, tag] = expected.identity;
        if (!typed(receiver, formVmt, offset + 4) || u32(receiver + offset) !== sender
            || u32(sender + 0xb0) !== callback || u32(sender + 0xb4) !== receiver
            || u32(sender + 0xc) !== tag) return false;
        // This form's completion method is mutable independently of the
        // selected button. Keep its profile safety proof at callback entry.
        if (ctx.state?.scene === 'load'
            && (typeof hySrLocalLoadCloseCurrent !== 'function' || !hySrLocalLoadCloseCurrent(expected.identity)))
            return false;
        const chain = expected.chain;
        if (u32(ctx.hyp + 0x4d8) !== chain[0]) return false;
        let ox=0,oy=0,l=0,t=0,r=640,b=480;
        for (let i=0; i<chain.length; i++) {
            const node=chain[i];
            if (!data(node, 0x78) || u32(node)!==expected.chainTypes[i] || !active(node)
                || u32(node + 0x2c) !== (chain[i - 1] || 0)) return false;
            [ox,oy,l,t,r,b]=clipped(node,ox,oy,[l,t,r,b],!i);
            if (l>=r || t>=b) return false;
            if (i===chain.length-1) {
                if (!yes(node+0x27)) return false;
            } else {
                const [begin,end]=membership(node);
                let found=0;
                for (let slot=begin; slot<end; slot+=4) if (u32(slot)===chain[i+1]) found++;
                if (found!==1) return false;
            }
        }
        // A previously armed candidate must not inherit a new center.
        return sameFields(expected.point,[Math.floor((l+r)/2),Math.floor((t+b)/2)]);
    }
    function route(w,closed=true,selected=true) {
        const {view, target} = w;
        const chain = target.chain;
        if (!scope(view.owner,view.hyp,view.thread) || u32(view.hyp+0x14c)!==view.window
            || u32(view.hyp+0x4d8)!==chain[0]) return false;
        if (target.story) {
            if (chain.some(p=>u32(p+0x54)!==0)) return null;
            const ctx=context(view.owner,view.hyp,view.thread);
            const seen=closed ? story?.readWait(ctx) : story?.readMoveWait(ctx);
            if (!seen || !sameFields(seen.witness,target.story.witness)) return false;
            if (selected && u32(seen.panel+0x58)!==0) return false;
        } else {
            if (!bindingCurrent(target, view, target.identity[0])) return false;
            if (chain.some(p => u32(p + 0x54) !== 0)) return null;  // A real hold is neither an idle hit nor a miss.
        }
        return !selected || chain.slice(0,-1).every((p, i) => u32(p + 0x58) === chain[i+1]);
    }
    // The normal down can close several pumps before the ordinary up.
    // Preserve only a previously certified hit on its complete unchanged
    // capture path; the two whole layouts are also checked by the pinned
    // title producer. A held capture is never a new hover or public hit.
    function heldShape(w) {
        const {view,target}=w, chain=target.chain, leaf=chain[chain.length-1];
        // The separate story WAIT has an ordinary MouseDown/VM receipt,
        // not this button-release ABI. Its established qualification is
        // unchanged; do not infer a new story gesture from held fields.
        // Capture/pressed and selected route are the native hold witness.
        // A GUI Up may already be queued at the owned pump's close.
        if (target.story || u8(leaf+0x51)!==1
            || !chain.slice(0,-1).every((p,i)=>u32(p+0x58)===chain[i+1])) return null;
        if (chain.every((p,i)=>u32(p+0x54)===(chain[i+1]||0))) return 'chain';
        if (chain.every(p=>u32(p+0x54)===leaf)) return 'flat';
        return null;
    }
    function pointNow(generation) {
        const w=watched;
        if (pointRefusal?.generation===generation) return pointRefusal;
        if (pump || !w?.armed || !w.pointReady || w.view.generation!==generation || Date.now()>w.deadline) return null;
        w.pointDelivered=true;
        return {generation,point:w.target.point,window:w.view.window};
    }
    function hitNow(generation) {
        return !pump && watched!==null && watched.view.generation===generation && watched.hit
            && watched.idleHit && !watched.held && Date.now()<=watched.deadline;
    }
    function finishPoint(w,thread) {
        if (!w || w.pointDelivered) return;
        const waiting=pointWait.has(w.view.generation);
        if (!waiting && w.pointReady && u32(w.view.hyp+0x388)===0) return;
        // Retain the exact unissued menu grant across pending input, but
        // publish it only at a fresh idle closed pump. Changed identity,
        // geometry or catalog still refuses; story's stricter WAIT proof
        // has not changed.
        if (!freshWatch(w,thread)) { retireWatch('armed_binding_lost'); return; }
        w.pointReady=u32(w.view.hyp+0x388)===0;
        if (waiting && w.pointReady) pointWait.finish(w.view.generation,()=>pointNow(w.view.generation));
    }
    return {
        install(expectedPath) {
            // Only the common TMethod bridge is hooked for buttons. Its exact wrapper
            // wrapper never changes ESP, so the outer return is inspectable.
            if (!matches(0x4d4b20, [0x53,0x66,0x83,0xb8,0xb2,0,0,0,0,0x74,0x10])
                || !matches(0x4dc0b4, [0x8a,0x90,0x48,0x01,0,0,0x84,0xd2,0x74,0x05,0xe8,0x5d,0x8a,0xff,0xff])
                || ![0x4d88d0,0x4d8d6f].every(p => matches(p,[0xff,0x52,0x30]))) return false;
            if (!installStory(expectedPath)) return false;
            if (typeof hySrRhythmView==='function') {
                rhythm=hySrRhythmView();
                // Unsupported visual/semantic observation never fabricates
                // a successor; the ordinary control adapter remains usable.
                if (!rhythm.install()) rhythm=null;
            }
            return !!Interceptor.attach(ptr(0x4d4b20), {
                onEnter() {
                    const p = pump, w = p?.watch;
                    if (!w?.armed || this.threadId !== w.view.thread) return;
                    // Preserve the original proof gates. The only additional
                    // evidence is the phase of a real ordinary native bridge
                    // for the current generation, even when its gate refuses.
                    if (!w.hit || p.bad) {
                        if (!w.pointDelivered || w.target.story) return;
                        try {
                            const sp=this.context.esp.toUInt32();
                            if (this.returnAddress.toUInt32()===0x4dc0c3 && data(sp,8)
                                && [0x4d88d3,0x4d8d72].includes(u32(sp+4)))
                                w.trace.bridge='lease_refused';
                        } catch (_) { /* No bridge claim from unreadable stack. */ }
                        return;
                    }
                    try {
                        if (this.returnAddress.toUInt32() !== 0x4dc0c3) return;
                        if (w.target.story) { abandonStory(); return; }
                        const esp = this.context.esp.toUInt32();
                        if (!data(esp, 8) || ![0x4d88d3,0x4d8d72].includes(u32(esp + 4))) return;
                        if (p.hit || watched !== w || Date.now() > w.deadline
                            || !bindingCurrent(w.target, w.view, this.context.eax.toUInt32())) {
                            w.trace.bridge=p.hit?'multiple':'binding_refused';
                            p.bad = true; return;
                        }
                        this.proof = p;
                        w.trace.bridge='entered';
                        p.hit = true;
                    } catch (_) { p.bad = true; }
                },
                onLeave() {
                    const p = this.proof;
                    if (p && p === pump && !p.bad && this.threadId === p.watch.view.thread) {
                        p.returned = true;
                        p.watch.trace.bridge='returned';
                    }
                }
            });
        },
        enter(owner, hyp, thread) {
            if (pump) { pump.bad = true; return null; }
            if (!wanted && !watched && !snapshot && !advancing && !nextStory) return null;
            try {
                if (!scope(owner, hyp, thread)) { this.invalidate(); return null; }
                const ctx=context(owner,hyp,thread);
                if (advancing && (Date.now()>advancing.deadline || advancing.watch.view.owner!==owner
                    || advancing.watch.view.hyp!==hyp || advancing.watch.view.thread!==thread)) abandonStory();
                if (nextStory) {
                    const now=read(owner,hyp,thread);
                    if (!now?.story || !sameFields(nextStory.witness,now.witness)) abandonStory();
                }
                if (snapshot) {
                    const {root, window, vector} = snapshot;
                    if (snapshot.owner !== owner || snapshot.hyp !== hyp || snapshot.thread !== thread
                        || u32(hyp + 0x14c) !== window || u32(hyp + 0x4d8) !== root
                        || !sameFields(membership(root), vector) || yes(owner + 0x34)
                        || (snapshot.rhythm && !rhythm?.current(ctx,snapshot.rhythm))) snapshot = null;
                }
                if (!wanted && !watched && !advancing && !snapshot?.rhythm) return null;
                if (watched && (Date.now() > watched.deadline || owner !== watched.view.owner
                    || hyp !== watched.view.hyp || thread !== watched.view.thread)) {
                    retireWatch(Date.now()>watched.deadline ? 'watch_expired' : 'scope_lost');
                }
                const rhythmVisit=rhythm?.begin(ctx);
                const view = wanted ? read(owner, hyp, thread,true) : null;
                if (wanted?.prior && (!view || !sameFields(view.witness, wanted.prior.witness))) wanted = null;
                if (wanted?.successor && (!view || !sameFields(view.witness,wanted.successor.witness))) abandonStory();
                // No pointer has been delivered yet. Observe the same
                // semantic lease afresh at arm entry rather than reusing
                // the preceding view's potentially obsolete center.
                const arm=watched && !watched.armed ? armSample(watched,watched.view,thread,'arm_entry') : null;
                if (arm?.refused) retireWatch(arm.refused);
                const armView=arm?.view ?? null;
                if (watched?.armed && !watched.target.story
                    && !bindingCurrent(watched.target,watched.view,watched.target.identity[0]))
                    retireWatch('armed_binding_lost');
                // The native capture is still held when the queued up
                // enters the pump; its normal release dispatch clears it
                // before the bridge. Recheck that same prior held shape
                // here (pending input is normal), not at OnClick. A foreign
                // capture restored inside the release must not keep it.
                if (watched?.armed && watched.held && heldShape(watched)!==watched.held) {
                    watched.trace.capture='changed';
                    retireWatch('armed_binding_lost');
                }
                const storyEntry=advancing?.closed && advancing.barrier ? story?.readWait(ctx) : null;
                return pump = {ctx,view,rhythmVisit, request:wanted, watch:watched, armView, move:null,moveSeen:false,
                    advancing,storyEntry,hit:false, returned:false, bad:false};
            } catch (_) { this.invalidate(); return null; }
        },
        invalidate() {
            if (pump) pump.bad = true;
            if (watched?.armed) retireWatch(pump?'pump_unclosed':'scope_lost');
            rhythm?.invalidate();
            abandonStory();
            snapshot = null;
            if (wanted?.prior) wanted = null;
        },
        leave(p, thread) {
            if (!p || p !== pump) return;
            pump = null;
            try {
                if (p.bad) {
                    if (p.watch && p.watch === watched) retireWatch('pump_unclosed');
                    this.invalidate();
                    return;
                }
                const rhythmStable=rhythm?.close(p.rhythmVisit,thread);
                if (snapshot?.rhythm && !rhythmStable) snapshot=null;
                if (wanted?.queuedFrom===p) {
                    // The request arrived after this retained pump entered.
                    // Its own already in-flight update/paint is NOT a fresh
                    // post-request observation. A bad bracket revokes the
                    // queued lease; a stable one only permits the next pump.
                    if (!rhythmStable) wanted=null;
                    else wanted.queuedFrom=null;
                }
                if (wanted && p.request === wanted && p.view) {
                    const prior = wanted.prior, successor=wanted.successor;
                    const closed = (prior || observation < 0xfffffffe) && p.view.thread === thread
                        ? fresh(p.view, thread) : null;
                    // A normal idle pump can have no dirty paint. The parked
                    // typed candidate has no public lease yet; await one real
                    // closed update/Sheet compose within the existing bound.
                    // A wrong/failed actual witness cannot retry as that lease.
                    if (p.view.rhythm && !closed && rhythmStable) return;
                    if (prior || successor || p.view.rhythm) wanted=null;
                    if (closed) {
                        // Candidate points come from the latest closed view.
                        snapshot = {...closed, generation: prior ? prior.generation : ++observation};
                        wanted = null;
                        if (successor) nextStory=null;
                    } else if (successor) abandonStory();
                }
                if (p.watch && p.watch === watched && !watched.armed) {
                    const ending=p.armView && thread===watched.view.thread
                        ? armSample(watched,p.armView,thread,'arm_close') : {refused:'scope_lost'};
                    const closed=ending.view, selected=ending.target, first=p.armView?.candidates.get(watched.id);
                    if (first && selected && sameFields(first.point,selected.point)) {
                        // Same generation, same semantic catalog, actual new
                        // center sealed in this pump. The stale center never
                        // reaches the host; any subsequent motion still
                        // retires this now-armed pointer.
                        watched.view={...closed,generation:watched.view.generation};
                        watched.target=selected;
                        watched.armed=true;
                        watched.pointReady=true;
                        finishPoint(watched,thread);
                    } else retireWatch(ending.refused ?? 'arm_point_moved');
                    return;
                }
                if (p.watch && p.watch === watched && thread !== watched.view.thread) {
                    retireWatch('scope_lost');
                    return;
                }
                if (p.watch && p.watch === watched && !p.hit) {
                    if (!watched.target.story
                        && !bindingCurrent(watched.target,watched.view,watched.target.identity[0])) {
                        retireWatch('armed_binding_lost'); return;
                    }
                    if (p.move) { retireWatch('pump_unclosed'); return; }
                    const afterRoute = route(watched);
                    if (afterRoute===true && !freshWatch(watched,thread)) {
                        retireWatch('armed_binding_lost'); return;
                    }
                    const idle=u32(watched.view.hyp+0x388)===0;
                    // Only an idle closed pump qualifies a public hit or
                    // new candidate. Previously certified internal hit
                    // and exact held capture may survive queued input.
                    watched.idleHit=afterRoute===true && idle;
                    if (!idle || afterRoute===null) watched.pointReady=false;
                    if (afterRoute===null) {
                        const shape=heldShape(watched);
                        if (!watched.target.story) capturePhase(watched,shape);
                        if (!shape || (watched.held && watched.held!==shape)) watched.hit=false;
                        // This internal lease can survive a normal held pump
                        // until the exact release bridge; it cannot empower
                        // another press or manufacture an unobserved move.
                        watched.held=shape;
                    } else {
                        if (afterRoute!==true || watched.held) watched.hit=false;
                        watched.held=null;
                        // Only an ordinary queued root move in this generation,
                        // closed in this pump, may establish a fresh idle hit.
                        // An ended hold without its bridge cannot carry a hit.
                        if (afterRoute===true && idle && p.moveSeen) watched.hit=true;
                    }
                    finishPoint(watched,thread);
                    if (watched && hitNow(watched.view.generation)) hitWait.finish(watched.view.generation,true);
                }
                if (p.hit && p.watch === watched) {
                    const closed=p.returned && thread===p.watch.view.thread && Date.now()<=p.watch.deadline
                        && scope(p.watch.view.owner,p.watch.view.hyp,thread);
                    if (p.watch.target.story) {
                        if (closed && advancing?.watch===watched) { advancing.closed=true; watched=null; }
                        else abandonStory();
                    } else {
                        watched=null;
                        if (closed) result={id:p.watch.id,generation:p.watch.view.generation,
                            status:'native_click_observed',host_attributed:false,successor:'unobserved'};
                        else clickRefusal=clickFailure(p.watch,'pump_unclosed');
                    }
                }
                if (p.storyEntry && advancing && p.advancing===advancing) {
                    const a=advancing;
                    const successor=thread===p.ctx.thread && !a.inDispatch && Date.now()<=a.deadline
                        && story?.successor(a.first,a.barrier,p.storyEntry,p.ctx);
                    if (!successor) { abandonStory(); return; }
                    const settled=read(p.ctx.owner,p.ctx.hyp,thread);
                    if (!settled?.story || !sameFields(settled.story.witness,p.storyEntry.witness)) { abandonStory(); return; }
                    result={id:a.watch.id,generation:a.watch.view.generation,status:'native_advance_observed',
                        host_attributed:false,successor:'observed'};
                    nextStory=settled;
                    advancing=null;
                }
            } catch (_) {
                if (p.watch && p.watch===watched)
                    retireWatch(p.watch.armed ? 'armed_binding_lost' : 'arm_close_read_error');
                else if (p.watch?.target.story || p.advancing || p.request?.successor) abandonStory();
            }
        },
        request(expected = null) {
            // A retained Perform view may drive its own native pump almost
            // continuously. There is no pointer/keyboard affordance in this
            // partial view. Queue ONLY a refresh of that already declared
            // exact empty generation while its same owned passive pump is
            // active; do not read or authorize from the torn live state.
            const passiveRefresh=!!(pump && !pump.bad && !pump.request && !pump.watch && !pump.advancing
                && !nextStory && expected!==null && snapshot?.rhythm && snapshot.generation===expected
                && snapshot.candidates.size===0 && pump.rhythmVisit?.sample
                && sameFields(pump.rhythmVisit.sample.witness,snapshot.rhythm)
                && pump.ctx.owner===snapshot.owner && pump.ctx.hyp===snapshot.hyp && pump.ctx.thread===snapshot.thread);
            if ((pump && !passiveRefresh) || watched || wanted || advancing || storyRevoked
                || (expected !== null && snapshot?.generation !== expected)) return false;
            wanted = {prior:expected === null ? null : snapshot, successor:expected===null ? nextStory : null,
                ...(passiveRefresh?{queuedFrom:pump}:{})};
            rhythm?.beginRequest();
            snapshot = null; result = null; pointRefusal=clickRefusal=null;
            return true;
        },
        view(diagnose=false) {
            if (!snapshot && diagnose===true) return rhythm?.progress() ?? 'rhythm_unavailable';
            return snapshot && {generation:snapshot.generation, candidates:[...snapshot.candidates.keys()].sort(),
                catalog_complete:false, ...(snapshot.state ? {state:snapshot.state} : {})};
        },
        watch(generation, id) {
            if (pump || watched || !snapshot || snapshot.generation !== generation || !snapshot.candidates.has(id)) return false;
            const view = snapshot, target = view.candidates.get(id);
            snapshot = null; pointRefusal=clickRefusal=null;
            watched = {view, target, id, armed:false, hit:false,idleHit:false,held:null,
                pointReady:false,pointDelivered:false, deadline:Date.now() + 4000,
                trace:{down:pointerAvailable?'not_seen':'unavailable',capture:'not_seen',
                    up:pointerAvailable?'not_seen':'unavailable',bridge:'not_seen'}};
            return true;
        },
        moveEnter(event) {
            const p=pump,w=p?.watch;
            if (!w?.armed || !w.pointDelivered || w!==watched || p.bad) return null;
            w.hit=false;w.idleHit=false;p.moveSeen=false;
            if (p.move) {p.bad=true;return null;}
            try {
                if (!event || event.thread!==w.view.thread || event.root!==w.view.root
                    || !sameFields(event.point,w.target.point) || Date.now()>w.deadline
                    // A legitimate move starts before this route is
                    // selected. It must nevertheless start on the exact
                    // current typed binding, not an ABA-restored one.
                    || route(w,false,false)!==true) return null;
                return p.move={p,w};
            } catch (_) { p.bad=true; return null; }
        },
        moveLeave(proof,thread,consumed) {
            const p=proof?.p,w=proof?.w;
            if (!p || p!==pump || p.move!==proof) return;
            p.move=null;
            try {
                if (!p.bad && w===watched && thread===w.view.thread && consumed
                    && route(w,false)===true) p.moveSeen=true;
                // The queue may still contain the remaining ordinary
                // events here. Full catalog/VM idle qualification belongs
                // to the subsequent pump closure, not this handler.
            } catch (_) { p.bad=true; }
        },
        // Common root queue dispatch, not a route-specific handler.
        // Passive phases do not authorise or invalidate any click. Record
        // each ordinary root edge once, without coordinates or pointers.
        observePointers(available) { pointerAvailable=available===true; },
        pointerEnter(kind,event) {
            const p=pump,w=p?.watch;
            if (!pointerAvailable || !w?.armed || !w.pointDelivered || w.target.story || w!==watched || p.bad
                || !['down','up'].includes(kind)) return null;
            if (w.trace[kind]!=='not_seen') {w.trace[kind]='multiple';return null;}
            if (!event || event.thread!==w.view.thread || event.root!==w.view.root || event.button!==0
                || !sameFields(event.point,w.target.point)) {
                w.trace[kind]='mismatch';return null;
            }
            w.trace[kind]='entered';
            return {p,w,kind};
        },
        pointerLeave(proof,thread,consumed) {
            const {p,w,kind}=proof??{};
            if (!p || p!==pump || w!==watched || thread!==w.view.thread || w.trace[kind]!=='entered') return;
            w.trace[kind]=consumed?'consumed':'unconsumed';
            if (kind==='down') {
                try { capturePhase(w,heldShape(w)); }
                catch (_) { w.trace.capture='unverified'; }
            }
        },
        point(generation,waitMs=null) {
            const immediate=pointNow(generation);
            if (immediate!==null || waitMs===null || watched?.view.generation!==generation) return immediate;
            return pointWait.wait(generation,waitMs);
        },
        confirmedHit(generation,waitMs=null) {
            const immediate=hitNow(generation);
            if (immediate || waitMs===null || watched?.view.generation!==generation || !watched.pointDelivered) return immediate;
            return hitWait.wait(generation,waitMs);
        },
        result: diagnose => result ?? (diagnose===true ?
            clickRefusal ?? (watched && Date.now()>watched.deadline
                ? clickFailure(watched,pump?'pump_unclosed':'watch_expired') : null) : null)
    };
}
