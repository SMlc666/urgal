'use strict';

// Pinned Hy adapter. No game method invocation or input. See HY_UI_PUMP_WIRE.md.
function hySrControlCatalog(dragEnabled = false, audioStarts = false, audioRoles = false, audioBgmCurrent = false) {
    const PANEL = 0x5c9d20, BUTTON = 0x5c9e94;
    const types = new Set([PANEL, BUTTON, 0x5ca008, 0x5ca484]);
    const code = (p, n = 1) => p >= 0x401000 && p + n <= 0x57c400;
    const image = (p, n) => code(p, n) || (p >= 0x57d000 && p + n <= 0x5dcc00);
    const read16 = p => u8(p) | (u8(p + 1) << 8);
    let wanted = null, snapshot = null, observation = 0, watched = null, result = null, pump = null;
    let pointRefusal = null, clickRefusal = null, storyRefusal = null;
    let pointerAvailable=false;
    const pointWait=hySrClosedWait(null),hitWait=hySrClosedWait(false);
    const dragWait={pressed:hySrClosedWait(false),moved:hySrClosedWait(false)};
    let sliderReadable=false, dragAvailable=false, dragHoverAvailable=false, audioAvailable=false;
    let rhythm = null;
    const composeOwner=typeof hySrComposeOwner==='function'?hySrComposeOwner():null;
    let story = null, advancing = null, nextStory = null, nextStoryUp = null, storyRevoked = false;
    let motion=null, motionRequest=null, motionPump=null, motionResult=null, motionCanvasReady=false;
    const context = (owner,hyp,thread) => ({owner,hyp,thread,pumpCaller:0x41f123});
    // Bounded START-only projection of this ordinary action. Coverage
    // can fail independently; it never changes the semantic lease.
    let audio = null, audioReceipt = null, bgmBoundary = 0;
    // Rebind the already discovered *current room* using the existing
    // semantic profile's actual active/front typed form and selection.
    // This is a read-only optional pre-action status witness, not another
    // GUI tree traversal, a title-specific route, or a request to play.
    function currentBgmRoom(thread) {
        const w=audio?.watch;
        // A fresh closed menu snapshot may be parked before the host
        // requests its click. Keep that exact typed generation's private
        // observation authority until the ordinary arm or invalidation.
        // No existing START/role request ownership is broadened.
        const parked=!audio && !watched && !wanted ? snapshot : null;
        const v=w?.view ?? parked;
        if (!audioBgmCurrent || !v || v.story || v.rhythm
            || (audio && (w!==watched || audio.consumed || audio.scopeBad || w.pointDelivered))
            || typeof hySrSemanticState!=='function' || thread!==v.thread
            || !Number.isInteger(v.generation) || !Number.isInteger(v.bgmBoundary) || v.bgmBoundary<=0
            || !scope(v.owner,v.hyp,thread)
            || yes(v.owner+0x34) || u32(v.hyp+0x388)!==0
            || u32(v.hyp+0x14c)!==v.window || u32(v.hyp+0x4d8)!==v.root
            || !sameFields(v.vector,membership(v.root))) return null;
        const state=hySrSemanticState(v);
        if (!state || state.scene!==v.state?.scene || state.selection!==v.state?.selection
            || !Array.isArray(state.ids) || !state.ids.length) return null;
        const target=v.candidates.get(state.ids[0]);
        if (!target || target.chain[0]!==v.root || target.chain.length<2) return null;
        return {form:v.hyp,room:[v.generation,v.bgmBoundary,v.owner,v.hyp,thread,v.window,v.root,...v.vector,
            target.chain[1],target.identity[1],target.identity[2],state.scene,state.selection]};
    }
    const transport = audioStarts && typeof hySrAudioTransport==='function'
        ? hySrAudioTransport(thread=>{
            if (!audio) return 0;
            const v=audio.watch.view;
            try {
                if (thread===v.thread && scope(v.owner,v.hyp,thread)) {
                    // Manager identity is private native evidence at each
                    // admitted request/Play or closed arm/successor sample.
                    const manager=u32(v.hyp+0x4d4);
                    if (audio.seenManager===null) audio.seenManager=manager;
                    else if (audio.seenManager!==manager) audio.bad=audio.roleBad=true;
                    return v.hyp;
                }
            } catch (_) {}
            audio.bad=audio.roleBad=true; return 0;
        },row=>{
            if (!audio) return;
            if (audioRoles && row.channel==='unmapped' && row.kind!=='stop') audio.roleBad=true;
            if (audioRoles && ['voice','se'].includes(row.channel)) {
                if (row.kind==='stop') return;
                // Only the actual owned role's successful Play wrapper is
                // known. No loader/source identity or audio samples.
                if (audio.roleBad) return;
                if (row.kind!=='play' || (!audio.bad ? audio.rows.length : 0)+audio.roleRows.length>=96) audio.roleBad=true;
                else audio.roleRows.push({channel:row.channel,phase:audio.consumed?'after':'before'});
                return;
            }
            if (row.channel==='unmapped' || ['ui_se','bgm'].includes(row.channel)) {
                if (row.kind==='stop' || audio.bad) return; // STOP is outside the common domain.
                if (row.kind!=='play' || !/^(sysse[a-z0-9_]{1,19}|track(?:[0-9]{2}|1[0-9]{2}|2[0-4][0-9]|25[0-5]))$/.test(row.source)
                    || (row.channel==='ui_se')!==row.source.startsWith('sysse') || audio.rows.length+(audio.roleBad?0:audio.roleRows.length)>=96) {
                    audio.bad=true; return;
                }
                audio.rows.push({channel:row.channel,source:row.source,phase:audio.consumed?'after':'before'});
            }
        },true,audioRoles,audioBgmCurrent?currentBgmRoom:null) : null;
    function armAudio(w) {
        if (!audio || audio.watch!==w) return;
        // The actual arm closes on the owned native pump; use that
        // independent boundary, not an arbitrary host-time manager read.
        audio.manager=audioAvailable?transport.ownerProof(w.view.thread):null;
        if (!audio.manager || !transport.idle()) audio.bad=audio.roleBad=true;
        if (audioRoles && (!audioAvailable || !transport.rolesCurrent(w.view.thread,audio.manager))) audio.roleBad=true;
        if (audioBgmCurrent && audioAvailable && audio.manager && transport.idle())
            audio.bgmBefore=transport.bgmPresence(w.view.thread,audio.bgmMark);
    }
    function consumeAudio(w) {
        if (!audio) return;
        if (audio.watch!==w || audio.consumed) audio.scopeBad=true;
        else audio.consumed=true;
    }
    function closeAudio(p, closed, generation) {
        if (!audio || p.request.prior) return;
        const w=audio.watch, v=w.view;
        const elapsed=Date.now()-audio.start;
        // Only actual, uniquely consumed action plus its fresh closed
        // successor authorizes a coverage marker. A missing media sample
        // with those exact boundaries is distinct from an unclosed scope.
        const qualified=audio.consumed && audio.successorRequested && !audio.scopeBad
            && elapsed>=0 && elapsed<=60000
            && p.ctx.owner===v.owner && p.ctx.hyp===v.hyp && p.ctx.thread===v.thread
            && closed.owner===v.owner && closed.hyp===v.hyp && closed.thread===v.thread
            && generation>v.generation;
        const common=qualified && audioAvailable && transport.idle()
            && transport.ownerCurrent(v.thread,audio.manager)
            && (audio.seenManager===null || audio.seenManager===audio.manager.sound);
        const rolesBound=audioRoles && common && !audio.roleBad && transport.rolesCurrent(v.thread,audio.manager);
        const roleObserved=rolesBound && !audio.roleBad;
        const observed=common && !audio.bad;
        audioReceipt={generation:v.generation, successor_generation:generation,
            ...(observed?{status:'observed',starts:audio.rows}:{status:qualified?'unverified':'incomplete'}),
            ...(qualified && audioRoles ? {roles:roleObserved?{status:'observed',starts:audio.roleRows}:{status:'unverified'}} : {}),
            ...(qualified && audioBgmCurrent ? {bgm_current:v.story || v.rhythm ? {status:'not_applicable'}
                : common && audio.bgmBefore ? {status:'observed',playing:audio.bgmBefore.playing}:{status:'unverified'}} : {})};
        audio=null;
    }
    function storyFailure(gate) {
        const w=advancing?.watch ?? watched;
        if (w?.target.story && w.pointDelivered)
            return {generation:w.view.generation,id:w.id,refused:'story_'+gate};
        // A previously closed advance can still be revoked by its exact
        // post-Down owner/cleanup checks before the host takes the result.
        if (nextStory && result?.status==='native_advance_observed')
            return {generation:result.generation,id:result.id,refused:'story_'+gate};
        return null;
    }
    function waitingStoryPhase(a) {
        return !a.closed ? 'await_release_pump' : a.inDispatch ? 'await_dispatch_return'
            : !a.first ? 'await_first_dispatch' : !a.barrier ? 'await_next_barrier' : 'await_next_wait';
    }
    function terminalStoryFailure() {
        if (!storyRefusal && advancing && Date.now()>advancing.deadline)
            storyRefusal=storyFailure(waitingStoryPhase(advancing));
        if (!storyRefusal && watched?.target.story && Date.now()>watched.deadline)
            storyRefusal=storyFailure('await_release');
        return storyRefusal;
    }
    function abandonStory(gate) {
        // This is the existing terminal refusal, tied to a delivered
        // generation, not a new observation or a later successful retry.
        storyRefusal ??= storyFailure(gate);
        if (advancing || nextStory || watched?.target.story) { storyRevoked = true; result = null; }
        advancing = nextStory = nextStoryUp = null;
        if (watched?.target.story) watched = null;
        if (snapshot?.story) snapshot = null;
        if (wanted?.prior?.story || wanted?.successor) wanted = null;
        if (pump?.watch?.target.story || pump?.advancing) pump.bad = true;
    }
    // Once the genuine Down and VM barrier have independently closed a
    // new WAIT, the host may still be about to release its physical mouse.
    // Only that single exact ordinary queued Up can pass the already
    // closed occurrence through a private pump; never grant a new action
    // or public view from a non-idle queue.
    function sameCleanupWait(lease,ctx) {
        try {
            const next=nextStory;
            if (!lease || lease!==nextStoryUp || lease.used || lease.view!==next || !story
                || Date.now()>lease.deadline) return false;
            const prior=lease.prior;
            if (ctx.owner!==next.owner || ctx.hyp!==next.hyp || ctx.thread!==next.thread
                || prior.owner!==next.owner || prior.hyp!==next.hyp || prior.thread!==next.thread
                || prior.window!==next.window || prior.root!==next.root
                || u32(ctx.hyp+0x14c)!==next.window || u32(ctx.hyp+0x4d8)!==next.root
                || !sameFields(membership(next.root),next.vector)) return false;
            const wait=story.readMoveWait(ctx);
            return !!wait && sameFields(wait.witness,next.story.witness)
                && sameFields(membership(next.root),next.vector);
        } catch (_) {return false;}
    }
    function cleanupQueue(c,ctx,allowDrained=false) {
        // Same known 24-byte front record used by the ordinary original
        // release worker: type 2 and the actual preceding client point.
        // The root worker may already have popped that record on entry
        // or return. Never allow a different remaining queue.
        try {
            const count=u32(ctx.hyp+0x388);
            if (count===0 && allowDrained) return u32(ctx.hyp+0x388)===0;
            return count===1 && data(c.front,24) && u32(ctx.hyp+0x360)===c.front
                && u8(c.front)===2 && sameFields([u32(c.front+4)|0,u32(c.front+8)|0],c.lease.point)
                && u32(ctx.hyp+0x388)===count && u32(ctx.hyp+0x360)===c.front;
        } catch (_) {return false;}
    }
    function pendingStoryCleanup(ctx) {
        const lease=nextStoryUp;
        if (!pointerAvailable || !sameCleanupWait(lease,ctx)) return null;
        const c={lease,front:u32(ctx.hyp+0x360),entered:false,returned:false};
        if (!cleanupQueue(c,ctx) || !sameCleanupWait(lease,ctx) || !cleanupQueue(c,ctx)) return null;
        return c;
    }
    function clickFailure(w,reason) {
        if (!w?.pointDelivered || w.target.story) return null;
        return {generation:w.view.generation,id:w.id,refused:reason,...w.trace,
            ...(w.drag?{drag_refusal:w.drag.refusal??'unclassified'}:{})};
    }
    // A finite reason on the existing failed receipt, not a native log or
    // raw state export. Keep the first actually refused drag gate.
    function dragFailure(w,gate) { if (w?.drag && !w.drag.refusal) w.drag.refusal=gate; }
    function badDrag(p,w,gate) { dragFailure(w,gate);p.bad=true; }
    function refuseDrag(w,reason,gate) { dragFailure(w,gate);retireWatch(reason); }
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
            for (const wait of Object.values(dragWait)) wait.finish(generation,false);
        }
        if (audio && audio.watch===watched) audio.scopeBad=true;
        if (watched?.target.story)
            abandonStory(reason==='watch_expired'?'await_release':'watch_'+reason);
        else watched=null;
    }
    function storyView(s, discovered=null) {
        const root=u32(s.hyp+0x4d8), avgPanel=u32(s.avg+0x50);
        const id=s.novel ? 'tsubwinunit.novelwinmousedown' : 'tsubwinunit.meswinmousedown';
        const target={story:s, chain:[root,avgPanel,s.panel], point:s.point};
        const candidates=new Map([[id,target]]), hudWitness=[discovered===null?'unknown':'observed'];
        if (discovered) {
            // The ordinary generic RTTI walk found these real visible
            // enabled button bindings. Only the actual front SubWin of
            // this strict manual WAIT may enter its read-only catalog.
            // They do not yet have independent action/successor proof.
            for (const [name,button] of [...discovered].sort(([a],[b])=>a<b?-1:a>b?1:0)) {
                if (name==='tsubwinunit.meswinmousedown' || name==='tsubwinunit.novelwinmousedown'
                    || !name.startsWith('tsubwinunit.') || button.identity[1]!==0x5875ec || button.identity[2]!==s.sub
                    || button.chainTypes[button.chainTypes.length-1]!==BUTTON || button.slider
                    || button.chain[0]!==root || button.chain[1]!==avgPanel) continue;
                candidates.set(name,{...button,observeOnly:true});
                hudWitness.push(name,...button.identity,button.chain.length);
                for (let i=0;i<button.chain.length;i++) hudWitness.push(button.chain[i],button.chainTypes[i]);
            }
        }
        if (candidates.size>96) return storyView(s); // Keep the proved manual offer only.
        return {owner:s.owner,hyp:s.hyp,thread:s.thread,window:s.window,root,vector:membership(root),
            witness:[...s.witness,'story_wait','none',id], hudWitness, candidates,
            state:{scene:'story_wait',selection:'none'}, story:s};
    }
    function sameHud(a,b) {
        return sameFields(a.hudWitness??[],b.hudWitness??[]);
    }
    // The private dispatcher path has one occurrence lease; it cannot
    // skip an unclosed or competing dispatch to find a convenient successor.
    const dispatchHooks = {
        interested: () => !!story && !!(advancing || nextStory || watched?.target.story || snapshot?.story
                                         || wanted?.prior?.story || wanted?.successor),
        fault: () => { abandonStory('dispatch_provider'); story=null; },
        enter(o) {
            const a=advancing, p=pump;
            const refused=!a?'dispatch_entry_unowned':!p||p.bad?'dispatch_entry_pump'
                :a.inDispatch?'dispatch_entry_overlap':a.barrier?'dispatch_after_barrier'
                :Date.now()>a.deadline?waitingStoryPhase(a)
                :o.thread!==a.watch.view.thread || o.receiver!==a.release.entry.sample.vm
                    || o.avg!==a.release.entry.sample.avg ? 'dispatch_entry_owner' : null;
            if (refused) { abandonStory(refused); return; }
            if (!a.first) {
                let gate='first_dispatch_unknown';
                a.first=story.firstDispatch(a.release,{...p.ctx,receiver:o.receiver,caller:o.caller},
                    o.ordinal,why=>gate=why);
                if (!a.first) { abandonStory(gate); return; }
            }
            a.inDispatch=o.ordinal;
        },
        returned(o) {
            const a=advancing;
            if (!a || a.inDispatch!==o.ordinal || o.thread!==a.watch.view.thread || !pump || pump.bad) {
                abandonStory('dispatch_return_scope'); return;
            }
            a.inDispatch=null;
            if (!o.barrier) return;
            const f=o.barrier.fields;
            if (f.after_halted || f.after_pending || f.after_kind>1) { abandonStory('dispatch_terminal_other'); return; }
            if (f.after_kind===1) {
                if (f.avg_mode!==3 || !f.yielded) { abandonStory('dispatch_wait_unready'); return; }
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
                if (advancing || nextStory) { abandonStory('release_competing'); return; }
                if (!w?.target.story) {
                    if (watched?.target.story || snapshot?.story || wanted?.prior?.story) abandonStory('release_unowned');
                    return;
                }
                const refused=!w.armed?'release_unarmed':!w.hit?'release_hit_lost':p.bad||p.hit?'release_pump'
                    :watched!==w||this.threadId!==p.ctx.thread?'release_owner'
                    :Date.now()>w.deadline?'await_release':null;
                if (refused) { abandonStory(refused); return; }
                try {
                    let gate='release_entry_unknown';
                    const leaf=p.storyLeaf;
                    if (dragAvailable && (!leaf || leaf.w!==w || leaf.returned || leaf.used
                        || leaf.thread!==this.threadId)) {abandonStory('release_entry_stack');return;}
                    const entry=story.releaseEntry(w.target.story,{...p.ctx,receiver:this.context.eax.toUInt32(),
                        caller:this.returnAddress.toUInt32(),esp:this.context.esp.toUInt32()},why=>gate=why,
                        dragAvailable?leaf:null);
                    if (!entry) { abandonStory(gate); return; }
                    if (dragAvailable) leaf.used=true;
                    this.advanceEntry={p,entry};
                    p.hit=true;
                    consumeAudio(w);
                } catch (_) { abandonStory('release_entry_unknown'); }
            },
            onLeave() {
                const proof=this.advanceEntry;
                if (!proof) return;
                const {p,entry}=proof;
                if (!story || p!==pump || p.bad || this.threadId!==p.ctx.thread || !watched || watched!==p.watch) {
                    abandonStory('release_return_scope'); return;
                }
                let gate='release_exit_unknown';
                const release=story.releaseExit(entry,p.ctx,why=>gate=why);
                if (!release) { abandonStory(gate); return; }
                p.returned=true;
                // The first VM dispatch may occur in THIS pump, before the
                // host has released the physical mouse. Track now, publish later.
                advancing={watch:watched,release,first:null,inDispatch:null,barrier:null,closed:false,
                    deadline:Date.now()+100000};
            }
        });
    }
    function clearMotion() {
        motion?.invalidate(); motionRequest=motionPump=motionResult=null; rhythm?.cancelNatural();
    }
    function finishMotion(r) {
        motionRequest=null;
        if (r.sample)motionResult={generation:r.generation,view:r.view,sample:r.sample};
    }
    function observeMotionCalendar(r,ctx,closedDelivery=false) {
        if(!r.calendarChecked) {
            r.calendarChecked=true;
            const first=motion.clockEnvelope(ctx);
            r.calendar=first&&!first.settled?first:null;
        } else if(r.calendar) {
            const prior=r.calendar,current=motion.clockEnvelope(ctx);
            if(!current||!sameFields(current.id,prior.id)
                ||(closedDelivery?(current.position[0]>prior.position[0]||current.position[1]<prior.position[1]
                   ||prior.settled&&!current.settled):!sameFields(current.position,prior.position)
                   ||current.settled!==prior.settled)) {
                r.calendar=null;
                if(r.deferredClock){finishMotion(r);return false;}
            } else r.calendar=current;
        }
        return true;
    }
    function anyMotion(sample) {
        return sample.clock.status==='observed'||sample.rain.status==='observed'
            ||sample.actors.some(a=>a.eye.status==='observed'||a.feather.status==='observed');
    }
    function installMotionPaint() {
        if (typeof hySrCanvas!=='function' || typeof hySrClockPaint!=='function') return;
        let observer=null, hooks=[];
        try {
            const scopeFor=draw=>{
                const p=motionPump;
                if (!motionCanvasReady || !p || draw.form!==p.ctx.hyp || draw.thread!==p.ctx.thread)return null;
                return motion.paintScope(p.token,p.ctx);
            };
            observer=hySrClockPaint({u8,u32,data},scopeFor,(scope,frame)=>{
                const p=motionPump, now=p&&motion.paintScope(p.token,p.ctx);
                if (p&&now&&sameFields(now.id,scope.id)&&now.phase===scope.phase&&now.visible===scope.visible)
                    p.paintFrame=frame;
            },composeOwner);
            // Existing dirty-render/complete-copy/last-unlock/handoff only.
            // The dynamic ROI is owned by the clock probe, not by a route,
            // and the queue deliberately has no remote transport.
            hooks=hySrCanvas(()=>0,thread=>motionCanvasReady&&motionPump?.ctx.thread===thread,
                ()=>{},()=>{},observer,observer.region)();
            Interceptor.flush();
            if (!observer.ready()) throw new Error();
            motionCanvasReady=true;
        } catch (_) {
            motionCanvasReady=false;observer?.disable();
            for (const h of hooks) {try{h.detach();}catch(_){}}
        }
    }
    function installMotion() {
        if (motion || !story || typeof hySrMotionProfile!=='function') return false;
        let candidate=null, listener=null, armed=false;
        try {
            candidate=hySrMotionProfile({u8,u32},story);
            if (!candidate.codeMatches()) return false;
            listener=Interceptor.attach(ptr(0x4359b8), {
                onEnter() {
                    if (!armed) return;
                    const p=motionPump;
                    if (!p || this.threadId!==p.ctx.thread) return;
                    try {
                        const ticks=this.context.edx.toUInt32();
                        if(ticks>0)p.positiveMotionAttempt=true;
                        if (candidate.enterUpdate(p.token,{...p.ctx,receiver:this.context.eax.toUInt32(),
                            elapsedTicks:ticks,caller:this.returnAddress.toUInt32()}))this.motionProof=p;
                    } catch (_) { clearMotion(); }
                },
                onLeave() {
                    if (!armed) return;
                    const p=this.motionProof;
                    if (p && p===motionPump && this.threadId===p.ctx.thread) candidate.leaveUpdate(p.token,p.ctx);
                    else if(p)clearMotion();
                }
            });
            if (!listener) throw Error();
            Interceptor.flush();
            motion=candidate; armed=true;
            installMotionPaint();
            return true;
        } catch (_) {
            // Optional motion must not block the already-proven native
            // semantic catalog, even if a late callback cannot detach.
            armed=false; candidate?.invalidate();
            try { listener?.detach(); } catch (_) { /* disabled */ }
            return false;
        }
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
    function bindings(sender, cache, hyp) {
        const kind=u32(sender), panel=sliderReadable && kind===PANEL;
        if (!typed(sender,kind,panel ? 0x148 : 0x170)) return null;
        const callback = u32(sender + (panel ? 0xe0 : 0xb0)), receiver = u32(sender + (panel ? 0xe4 : 0xb4));
        const move=panel ? u32(sender+0xd8) : 0;
        if (!code(callback) || !data(receiver, 4) || panel && (!code(move) || u32(sender+0xdc)!==receiver
            || u32(sender+0xe8)!==0 || u32(sender+0xec)!==0 || u32(sender+0xb0)!==0)) return null;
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
                    if (pointers[typeIndex] === BUTTON || sliderReadable && pointers[typeIndex] === PANEL)
                        fields.set(offset, [field,pointers[typeIndex]]);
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
        const matches = [...cls.fields].filter(([offset,[,type]]) => type===kind && u32(receiver + offset) === sender);
        if (matches.length !== 1) return null;
        const [[offset, [field]]] = matches, id = `${cls.form}.${field}`;
        if (id.length > 64) return null;
        let slider=null;
        if (panel) {
            if (!cls.methods.has(move) || typeof hySrSliderBinding!=='function') return null;
            slider=hySrSliderBinding(ownerVmt,offset,callback,move);
            if (!slider) return null;
            const value=hySrSliderValue(slider,hyp,sender);
            if (value===null) return null;
            slider={...slider,value};
        }
        return {id, identity: [sender, ownerVmt, receiver, offset, callback, u32(sender + 0xc)], slider};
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
        const ctx=context(owner,hyp,thread), storyWait=ordinary && story?.readWait(ctx);
        if (!storyWait) {
            const performance=rhythm?.read(ctx,pendingRhythm);
            if (performance) return {owner,hyp,thread,window,root,vector:membership(root),
                witness:[...performance.witness,'rhythm_ready'],candidates:new Map(),
                state:{scene:'rhythm_ready',selection:performance.selection},rhythm:performance.witness};
            // A typed active MusicUnit with no closed paint yet is pending,
            // not a generic clickable tree that could abort its witness.
            if (!ordinary || rhythm?.qualifies(ctx)) return null;
        }
        // Recheck the same true manual WAIT after optional generic walking;
        // a failed/unknown tree cannot fabricate a HUD identity or veto an
        // otherwise independently valid manual advance.
        function storyFinish(discovered=null) {
            const current=story?.readWait(ctx);
            return current && sameFields(current.witness,storyWait.witness) ? storyView(current,discovered) : null;
        }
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
            if (mouse && (type === BUTTON && yes(p + 0x148) || sliderReadable && type===PANEL)) {
                const binding = bindings(p, cache, hyp);
                if (binding) {
                    const {id, identity, slider} = binding;
                    let point=[Math.floor((l+r)/2),Math.floor((t+b)/2)], finish=null;
                    if (slider) {
                        // Native projection has fixed 108px travel and 9px knob.
                        const x=ox+4+Math.floor(slider.travel/4), end=ox+4+Math.floor(slider.travel*3/4);
                        if (u32(p+0x70)===slider.travel+slider.knob && x>=l && end<r) {
                            point=[x,point[1]]; finish=[end,point[1]];
                        }
                    }
                    if (!slider || finish) {
                        if (candidates.has(id)) { candidates.delete(id); duplicates.add(id); }
                        if (!duplicates.has(id)) candidates.set(id, {identity, chain, chainTypes:chain.map(u32), point,
                            ...(slider ? {slider,finish,origin:[ox,oy]} : {})});
                    }
                }
            }
            const [begin, end] = membership(p);
            for (let i = end - 4; i >= begin; i -= 4) walk(u32(i), p, depth + 1, ox, oy, [l,t,r,b], chain);
        }
        try {
            walk(root, 0, 0, 0, 0, [0, 0, 640, 480], []);
        } catch (error) {
            if (storyWait) return storyFinish();
            throw error;
        }
        if (!seen.size || candidates.size > 96) return storyWait ? storyFinish() : null;
        // Keep the root vector identity stable during this traversal.
        if (!sameFields(vector,membership(root))) return null;
        if (storyWait) return storyFinish(candidates);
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
            if (target.slider) witness.push(target.slider.move,target.slider.store,target.slider.maximum,
                target.slider.inverse,target.slider.value);
            for (let i=0; i<target.chain.length; i++) witness.push(target.chain[i],target.chainTypes[i]);
        }
        return view;
    }
    function fresh(view, thread, privatePending=false, catalog=true) {
        const current = read(view.owner, view.hyp, thread, false, privatePending);
        return current && sameFields(current.witness, view.witness) && (!catalog || sameHud(current,view)) ? current : null;
    }
    function armSample(w, previous, thread, phase) {
        const current=read(previous.owner,previous.hyp,thread);
        if (!current) return {refused:phase+'_view'};
        const target=current.candidates.get(w.id);
        if (!target) return {refused:phase+'_candidate'};
        if (!sameFields(current.witness,previous.witness)) return {refused:phase+'_changed'};
        return {view:current,target};
    }
    function sameStoryWait(w,s) {
        return !!s && sameFields(s.witness,w.target.story.witness)
            && sameFields(s.point,w.target.point);
    }
    function retainedStoryRoute(w,thread,s) {
        const chain=w.target.chain;
        return w.armed && w.pointDelivered && w.hit && w.view.thread===thread
            && sameStoryWait(w,s) && u32(s.panel+0x58)===0
            && chain.slice(0,-1).every((p,i)=>u32(p+0x58)===chain[i+1]);
    }
    function retainedStoryWait(w,thread) {
        // Story's normal queued MouseDown is not the button release ABI.
        // A previously closed real hover may survive an intervening pending
        // record only in the exact same manual WAIT and clipped route.
        // readMoveWait retains every native WAIT/owner/marker/cursor check
        // except the in-flight queue count, and still forbids capture.
        if (!w.target.story || !w.armed || !w.pointDelivered || !w.hit
            || w.view.thread!==thread || u32(w.view.hyp+0x388)===0) return null;
        const s=story?.readMoveWait(context(w.view.owner,w.view.hyp,thread));
        return retainedStoryRoute(w,thread,s) ? s : null;
    }
    function freshStoryWatch(w,thread) {
        const {owner,hyp,root,vector}=w.view;
        if (w.view.thread!==thread || !scope(owner,hyp,thread)) return false;
        if (u32(hyp+0x388)!==0) return retainedStoryWait(w,thread)!==null;
        const ctx=context(owner,hyp,thread);
        const matches=s=>sameStoryWait(w,s) && u32(hyp+0x4d8)===root
            && sameFields(membership(root),vector);
        // The ordinary input producer can enqueue between these two
        // exact native WAIT samples. Sample the queue separately, not via
        // a failed strict read that cannot distinguish input from a torn
        // binding. Both full identities must agree, without a retry.
        const first=story?.readMoveWait(ctx);
        if (!matches(first)) return false;
        const firstRoute=retainedStoryRoute(w,thread,first);
        const pending=u32(hyp+0x388)!==0;
        const second=story?.readMoveWait(ctx);
        if (!matches(second)) return false;
        const secondRoute=retainedStoryRoute(w,thread,second);
        const stillPending=u32(hyp+0x388)!==0;
        // A newly queued record only preserves an already closed hover on
        // both unchanged selected routes. It cannot qualify a fresh point
        // or hit, and a torn queue (pending then idle) refuses here.
        // The later real Down/dispatcher closure remains independent.
        return (!pending && !stillPending) || (stillPending && firstRoute && secondRoute);
    }
    function freshWatch(w,thread) {
        if (w.target.story) return freshStoryWatch(w,thread);
        // On the same owned worker, a pending normal GUI record does
        // not change this privately rechecked menu catalog/binding.
        // No public view or initial move certificate is obtained here.
        const current=fresh(w.view,thread,true), selected=current?.candidates.get(w.id);
        // Only the selected pointer must keep its exact clipped point;
        // other controls can move.
        return !!selected && sameFields(selected.point,w.target.point)
            && (!w.target.slider || sameFields(selected.finish,w.target.finish));
    }
    function bindingCurrent(expected, ctx, sender, held=false) {
        const slider=expected.slider;
        if (u32(ctx.hyp + 0x14c) !== ctx.window || expected.identity[0] !== sender
            || !typed(sender, slider ? PANEL : BUTTON, slider ? 0x148 : 0x170)
            || !slider && !yes(sender + 0x148)) return false;
        // The arm's closed samples already established the published slot
        // and method. Recheck the live binding, not the whole static RTTI
        // table, on each hovered or release pump.
        const [, formVmt, receiver, offset, callback, tag] = expected.identity;
        if (!typed(receiver, formVmt, offset + 4) || u32(receiver + offset) !== sender) return false;
        if (slider) {
            if (u32(sender+0xe0)!==callback || u32(sender+0xe4)!==receiver
                || u32(sender+0xd8)!==slider.move || u32(sender+0xdc)!==receiver
                || u32(sender+0xe8)!==0 || u32(sender+0xec)!==0 || u32(sender+0xb0)!==0) return false;
            const value=hySrSliderValue(slider,ctx.hyp,sender);
            if (value===null || !held && (u32(sender+0xc)!==tag || value!==slider.value)) return false;
        } else if (u32(sender + 0xb0) !== callback || u32(sender + 0xb4) !== receiver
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
        const y=Math.floor((t+b)/2);
        if (slider) {
            const x=ox+4+Math.floor(slider.travel/4), end=ox+4+Math.floor(slider.travel*3/4);
            return u32(sender+0x70)===slider.travel+slider.knob && x>=l && end<r
                && sameFields(expected.point,[x,y]) && sameFields(expected.finish,[end,y])
                && sameFields(expected.origin,[ox,oy]);
        }
        return sameFields(expected.point,[Math.floor((l+r)/2),y]);
    }
    function route(w,closed=true,selected=true) {
        const {view, target} = w;
        const chain = target.chain;
        if (!scope(view.owner,view.hyp,view.thread) || u32(view.hyp+0x14c)!==view.window
            || u32(view.hyp+0x4d8)!==chain[0]) return false;
        if (target.story) {
            if (chain.some(p=>u32(p+0x54)!==0)) return null;
            const ctx=context(view.owner,view.hyp,view.thread);
            const seen=closed ? (story?.readWait(ctx) || retainedStoryWait(w,view.thread))
                : story?.readMoveWait(ctx);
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
        return {generation,point:w.target.point,window:w.view.window,...(w.drag?{drag_point:w.target.finish}:{})};
    }
    function hitNow(generation) {
        return !pump && watched!==null && watched.view.generation===generation && watched.hit
            && watched.idleHit && !watched.held && (!watched.drag || watched.drag.stage==='idle')
            && Date.now()<=watched.deadline;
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
    // The existing pump owns the complete gesture. A panel has no
    // OnMouseUp binding here; its ordinary captured release wrapper and
    // cleared state are the terminal, not an invented Click.
    function dragCapture(w, held) {
        const sender=w.target.identity[0];
        return bindingCurrent(w.target,w.view,sender,true)
            && w.target.chain.every(node=>u32(node+0x54)===(held ? sender : 0))
            && u8(sender+0x51)===(held ? 1 : 0);
    }
    function dragValue(w) { return hySrSliderValue(w.target.slider,w.view.hyp,w.target.identity[0]); }
    function dragPoint(w, phase) {
        const point=phase==='down' ? w.target.point : w.target.finish;
        return [point[0]-w.target.origin[0],point[1]-w.target.origin[1]];
    }
    function terminalMovePhase(p,w) {
        const proof=p.dragProof;
        // Already observed code-owned join only; no extra native read or
        // pointer acceptance. An unrelated or duplicated root cannot
        // promote an earlier leaf to a consumed terminal root.
        if (!p.dragRootUp || proof?.phase!=='up' || proof.rootUp!==p.dragRootUp) return null;
        if (w.trace.up==='entered') return proof.returned?'after_leaf_up':'during_leaf_up';
        if (w.trace.up==='consumed' && proof.returned && p.dragRootUpClosed) return 'after_root_up';
        return 'up_unqualified';
    }
    function terminalHoverScope(p,w,thread) {
        const v=w.view,root=p.dragRootUp;
        return p===pump && p.watch===w && w===watched && !p.bad && w.armed && w.pointDelivered
            && w.hit && w.drag.stage==='moved' && !p.move && !p.dragRootUpClosed
            && thread===v.thread && p.ctx.owner===v.owner && p.ctx.hyp===v.hyp && p.ctx.thread===thread
            && root?.p===p && root.w===w && root.kind==='up' && terminalMovePhase(p,w)==='after_leaf_up'
            && Date.now()<=w.deadline && scope(v.owner,v.hyp,thread);
    }
    function enterTerminalHover(p,w,invocation,sender,esp) {
        if (p.dragHoverProof || !terminalHoverScope(p,w,invocation.threadId)) {
            badDrag(p,w,'terminal_hover_entry_scope');return;
        }
        const shift=invocation.context.edx.toUInt32()&0xff;
        const x=invocation.context.ecx.toUInt32()|0;
        // The proven idle bridge is a separate ordinary callback inside
        // the already returned Up, not a new captured Move or Click.
        if (!data(esp,8) || (shift&8)!==0 || !sameFields([x,u32(esp+4)|0],dragPoint(w,'move'))) {
            badDrag(p,w,'terminal_hover_entry_input');return;
        }
        if (!dragCapture(w,false)) {badDrag(p,w,'terminal_hover_entry_capture');return;}
        const up=p.dragProof, value=up.value;
        if (value!==w.drag.move || dragValue(w)!==value) {badDrag(p,w,'terminal_hover_entry_value');return;}
        invocation.dragHover=p.dragHoverProof={p,w,up,root:p.dragRootUp,sender,value,returned:false};
    }
    function leaveTerminalHover(joined,thread) {
        const {p,w,up,root,sender,value}=joined;
        try {
            if (p.dragHoverProof!==joined || joined.returned || p.dragProof!==up || p.dragRootUp!==root
                || sender!==w.target.identity[0] || !terminalHoverScope(p,w,thread)) {
                badDrag(p,w,'terminal_hover_return_scope');return;
            }
            if (!dragCapture(w,false)) {badDrag(p,w,'terminal_hover_return_capture');return;}
            if (value!==up.value || value!==w.drag.move || dragValue(w)!==value) {
                badDrag(p,w,'terminal_hover_return_value');return;
            }
            joined.returned=true;
        } catch (_) {badDrag(p,w,'terminal_hover_return_read');}
    }
    function enterStoryLeaf(p,w,invocation,caller) {
        try {
            const sender=invocation.context.eax.toUInt32(), esp=invocation.context.esp.toUInt32();
            // The actual ordinary left Down enters the shared panel
            // method before Gum changes its own return slot. The private
            // watched generation, original caller and exact stack slot
            // stay joined until this same invocation returns normally.
            if (watched!==w || !w.armed || !w.pointDelivered || !w.hit || p.bad || p.hit || p.storyLeaf
                || advancing || nextStory || invocation.threadId!==p.ctx.thread
                || caller!==0x4d87e3 || sender!==w.target.story.panel
                || (invocation.context.edx.toUInt32()&0xff)!==0 || !data(esp,12)
                || u32(esp)!==caller || !story?.readScope(p.ctx)
                || u8(sender+0x51)!==1) {
                abandonStory('release_entry_stack');return;
            }
            invocation.storyLeaf=p.storyLeaf={p,w,sender,esp,caller,thread:invocation.threadId,
                used:false,returned:false};
        } catch (_) {abandonStory('release_entry_stack');}
    }
    function leaveStoryLeaf(leaf,invocation) {
        const {p,w}=leaf;
        // A correct raw-address observation alone is insufficient. Keep
        // the nested qualified release and its actual native return joined
        // to the same containing bridge's own normal return.
        if (p!==pump || p.storyLeaf!==leaf || watched!==w || p.bad || leaf.returned || !leaf.used
            || !p.hit || !p.returned || advancing?.watch!==w || invocation.threadId!==leaf.thread
            || invocation.returnAddress.toUInt32()!==leaf.caller || !story?.readScope(p.ctx)) {
            abandonStory('release_return_scope');return;
        }
        leaf.returned=true;
    }
    function dragHook(site, caller, phase) {
        return Interceptor.attach(ptr(site), {
            onEnter() {
                if (!dragAvailable) return;
                const p=pump,w=p?.watch;
                if (phase==='down' && w?.target.story) {
                    enterStoryLeaf(p,w,this,this.returnAddress.toUInt32());return;
                }
                if (!w?.drag || !w.armed || p.bad) return;
                const actualCaller=this.returnAddress.toUInt32();
                // An idle move through the same bridge establishes hover,
                // not a captured drag receipt.
                if (phase==='move' && actualCaller===0x4d83f8 && w.drag.stage==='idle') return;
                try {
                    const sender=this.context.eax.toUInt32(), esp=this.context.esp.toUInt32();
                    // Real #753: all nine tracks reach this exact selected
                    // idle Move after the leaf Up returned, while that same
                    // original root Up remains entered. Qualify only this
                    // supplemental callback and never consume a new action.
                    if (phase==='move' && dragHoverAvailable && actualCaller===0x4d83f8
                        && this.threadId===w.view.thread && sender===w.target.identity[0]
                        && terminalMovePhase(p,w)==='after_leaf_up') {
                        enterTerminalHover(p,w,this,sender,esp);return;
                    }
                    // Preserve the exact old rejection order. The existing
                    // terminal failure receipt can distinguish the pinned idle
                    // hover caller and an earlier code-owned proof from the
                    // remaining scope checks without exporting raw registers.
                    const senderScope=sender===w.target.identity[0]?'':'_other_sender';
                    const callerGate=()=>actualCaller===0x4d83f8
                        ? 'hover_'+(terminalMovePhase(p,w)??'caller')+senderScope : 'caller';
                    const priorGate=()=>{
                        const terminal=terminalMovePhase(p,w);
                        if (terminal) return 'prior_'+terminal+senderScope;
                        return ['down','move','up'].includes(p.dragProof.phase)
                            ? 'prior_'+p.dragProof.phase+(p.dragProof.returned?'_returned':'_active') : 'prior_unknown';
                    };
                    const gate=this.threadId!==w.view.thread ? 'thread'
                        : actualCaller!==caller ? callerGate()
                        : watched!==w ? 'watch'
                        : Date.now()>w.deadline ? 'deadline'
                        : p.dragProof ? priorGate()
                        : sender!==w.target.identity[0] ? 'sender'
                        : !data(esp,phase==='move' ? 8 : 12) ? 'stack' : null;
                    if (gate) {badDrag(p,w,phase==='move'?'move_entry_'+gate:phase+'_entry_scope');return;}
                    const shift=phase==='move' ? this.context.edx.toUInt32()&0xff : this.context.ecx.toUInt32()&0xff;
                    const button=this.context.edx.toUInt32()&0xff;
                    const x=phase==='move' ? this.context.ecx.toUInt32()|0 : u32(esp+8)|0;
                    const y=u32(esp+4)|0;
                    const prior=phase==='down' ? 'idle' : phase==='move' ? 'pressed' : 'moved';
                    const previous=phase==='down' ? w.drag.before : phase==='move' ? w.drag.down : w.drag.move;
                    if (w.drag.stage!==prior || !w.hit) {badDrag(p,w,phase+'_entry_lease');return;}
                    // The held callback must belong to the independently
                    // observed ordinary queued root motion in this pump.
                    if (!sameFields([x,y],dragPoint(w,phase))
                        || (phase==='move' ? !(shift&8) || p.move?.drag!==true : button!==0)) {
                        badDrag(p,w,phase+'_entry_input');return;
                    }
                    if (!dragCapture(w,phase!=='up')) {badDrag(p,w,phase+'_entry_capture');return;}
                    if (dragValue(w)!==previous) {badDrag(p,w,phase+'_entry_value');return;}
                    const proof={phase,returned:false,value:null,
                        ...(phase==='up'?{rootUp:p.dragRootUp}: {})};
                    // The independently qualified captured Down is the
                    // ordinary slider consume anchor; held Move/Up do not
                    // manufacture another action or audio phase.
                    if (phase==='down') consumeAudio(w);
                    p.dragProof=proof;
                    this.dragProof={p,w,proof};
                } catch (_) { badDrag(p,w,phase+'_entry_read'); }
            },
            onLeave() {
                if (this.storyLeaf) {
                    const leaf=this.storyLeaf;
                    this.storyLeaf=null;
                    leaveStoryLeaf(leaf,this);return;
                }
                if (this.dragHover) {
                    const joined=this.dragHover;
                    this.dragHover=null;
                    leaveTerminalHover(joined,this.threadId);return;
                }
                const joined=this.dragProof;
                if (!joined) return;
                const {p,w,proof}=joined,phase=proof.phase;
                try {
                    if (p!==pump || w!==watched || p.bad || this.threadId!==w.view.thread) {
                        badDrag(p,w,phase+'_return_scope');return;
                    }
                    if (!dragCapture(w,phase!=='up')) {badDrag(p,w,phase+'_return_capture');return;}
                    const value=dragValue(w);
                    if (value===null) {badDrag(p,w,phase+'_return_value');return;}
                    proof.returned=true; proof.value=value;
                } catch (_) {badDrag(p,w,phase+'_return_read');}
            }
        });
    }
    function closeDrag(p,w,thread) {
        if (thread!==w.view.thread || Date.now()>w.deadline || !scope(w.view.owner,w.view.hyp,thread)) {
            refuseDrag(w,Date.now()>w.deadline?'watch_expired':'scope_lost','close_scope'); return;
        }
        const proof=p.dragProof, pending=u32(w.view.hyp+0x388)!==0;
        if (p.move) {refuseDrag(w,'pump_unclosed','close_move_unclosed');return;}
        if (!proof) {
            if (pending) {refuseDrag(w,'pump_unclosed','close_pending_input');return;}
            if (!dragCapture(w,true)) refuseDrag(w,'armed_binding_lost','hold_capture');
            else if (dragValue(w)!==(w.drag.stage==='pressed' ? w.drag.down : w.drag.move))
                refuseDrag(w,'armed_binding_lost','hold_value');
            else dragWait[w.drag.stage]?.finish(w.view.generation,true);
            return;
        }
        const phase=proof.phase;
        if (!proof.returned) {refuseDrag(w,'pump_unclosed',phase+'_unclosed');return;}
        if (phase==='move' && !p.dragMoveClosed) {refuseDrag(w,'pump_unclosed','root_move_unclosed');return;}
        // An allowed supplemental idle callback still requires its own
        // genuine return AND the exact containing root Up's later return,
        // even when the FIFO happens to be empty. Never infer either.
        const hover=p.dragHoverProof;
        if (hover && (!hover.returned || phase!=='up' || hover.up!==proof || hover.root!==p.dragRootUp
            || !p.dragRootUpClosed || w.trace.up!=='consumed')) {
            refuseDrag(w,'pump_unclosed','terminal_hover_unclosed');return;
        }
        if (!dragCapture(w,phase!=='up')) {refuseDrag(w,'pump_unclosed',phase+'_close_capture');return;}
        if (dragValue(w)!==proof.value) {refuseDrag(w,'pump_unclosed',phase+'_close_value');return;}
        // A pending record does not change an independently returned
        // terminal release. Only the exact same owned ordinary root Up
        // (with the actual endpoint), nested selected leaf return and
        // cleared capture can qualify here. Down/Move still need idle;
        // the fresh successor's public view independently needs idle too.
        if (pending && !(phase==='up' && p.dragRootUpClosed && w.trace.up==='consumed')) {
            refuseDrag(w,'pump_unclosed','close_pending_input');return;
        }
        if (phase==='down') {
            w.drag.stage='pressed'; w.drag.down=proof.value;
            dragWait.pressed.finish(w.view.generation,true);
        } else if (phase==='move') {
            w.drag.stage='moved'; w.drag.move=proof.value;
            dragWait.moved.finish(w.view.generation,true);
        } else {
            if (proof.value!==w.drag.move) {refuseDrag(w,'armed_binding_lost','up_changed_value');return;}
            watched=null;
            result={id:w.id,generation:w.view.generation,status:'native_drag_observed',
                host_attributed:false,successor:'unobserved',values:{kind:'drag',before:w.drag.before,
                    down:w.drag.down,move:w.drag.move,maximum:w.target.slider.maximum,inverse:w.target.slider.inverse}};
        }
    }
    // Retained empty Perform has no ordinary input offer. The entry
    // sample only establishes ownership of an already closed generation;
    // do not use its in-flight update or compose as a fresh observation.
    function sameRetainedPassivePump() {
        return !!(pump && !pump.bad && !pump.request && !pump.watch && !pump.advancing
            && !nextStory && snapshot?.rhythm && snapshot.candidates.size===0 && pump.rhythmVisit?.sample
            && sameFields(pump.rhythmVisit.sample.witness,snapshot.rhythm)
            && pump.ctx.owner===snapshot.owner && pump.ctx.hyp===snapshot.hyp && pump.ctx.thread===snapshot.thread);
    }
    return {
        enableMotion() {
            const storyReady=installMotion();
            rhythm?.enableNatural();
            return storyReady; // The optional rhythm evidence has its own admission.
        },
        requestMotion(generation) {
            if(snapshot?.rhythm&&snapshot.generation===generation) {
                if ((pump&&!sameRetainedPassivePump())||wanted||watched||advancing||audio||storyRevoked)return false;
                return rhythm?.requestNatural(generation,snapshot.rhythm,context(snapshot.owner,snapshot.hyp,snapshot.thread))===true;
            }
            if(!motion || motionRequest || motionPump || motionResult || pump || wanted || watched || advancing
                || !snapshot?.story || snapshot.generation!==generation)return false;
            motionRequest={generation,view:snapshot,deadline:Date.now()+(motionCanvasReady?1200:1500),
                sample:null,previousFrame:null};
            return true;
        },
        motionResult(generation) {
            if(snapshot?.rhythm&&snapshot.generation===generation) {
                if ((pump&&(!sameRetainedPassivePump()||pump.rhythmVisit.bad))
                    || wanted||watched||advancing||audio||storyRevoked)return null;
                return rhythm?.naturalResult(generation,snapshot.rhythm,context(snapshot.owner,snapshot.hyp,snapshot.thread))??null;
            }
            // A closed valid logical update need not disappear just because
            // no further paint-producing pump arrives before the deadline.
            const pending=motionRequest;
            if(motionCanvasReady&&pending?.generation===generation&&pending.view===snapshot
                && !motionPump && !pump && Date.now()>=pending.deadline)finishMotion(pending);
            if(motionResult?.generation!==generation)return null;
            const r=motionResult; motionResult=null;
            return snapshot?.generation===generation && snapshot===r.view ? {generation,sample:r.sample}:null;
        },
        enterMotion(owner,hyp,thread) {
            const r=motionRequest;
            if(!r)return null;
            if(motionPump || r.view!==snapshot || owner!==r.view.owner || hyp!==r.view.hyp
                || thread!==r.view.thread) {clearMotion();return null;}
            const ctx=context(owner,hyp,thread),current=story.readWait(ctx);
            if(!current || !sameFields(current.witness,r.view.story.witness)){clearMotion();return null;}
            if(Date.now()>=r.deadline){finishMotion(r);return null;}
            if(!observeMotionCalendar(r,ctx))return null;
            const token=motion.beginPump(ctx);
            if(!token){r.previousFrame=null;return null;}
            return motionPump={r,ctx,token};
        },
        leaveMotion(p,thread) {
            if(!p)return;
            if(p!==motionPump || p.ctx.thread!==thread || p.r!==motionRequest
                || p.r.view!==snapshot){clearMotion();return;}
            motionPump=null;
            const paintScope=motionCanvasReady&&motion.paintScope(p.token,p.ctx);
            const sample=motion.closePump(p.token,p.ctx);
            const r=p.r;
            if(!sample) {
                r.previousFrame=null;
                // Without a genuine closed delivery, even an otherwise
                // owned envelope cannot account a calendar position change.
                if(r.calendar) {
                    if(p.positiveMotionAttempt) {
                        r.calendar=null;
                        if(r.deferredClock)finishMotion(r);
                    } else observeMotionCalendar(r,p.ctx);
                }
                return;
            }
            const current=story.readWait(p.ctx);
            if(!current||!sameFields(current.witness,r.view.story.witness)){clearMotion();return;}
            if(!observeMotionCalendar(r,p.ctx,true))return;
            if(!r.sample) {
                r.sample=sample;
                // The first complete owned delivery can precede this same
                // visible calendar's ordinary settle. Only an entirely
                // unknown sample may be replaced; no earlier evidence or
                // unrelated late-arriving object can be borrowed.
                r.deferredClock=!!r.calendar&&!anyMotion(sample);
            }
            if(r.deferredClock) {
                if(Date.now()>=r.deadline){finishMotion(r);return;}
                if(!r.calendar?.settled||sample.clock.status!=='observed')return;
                r.sample={...sample,rain:{status:'unverified'},actors:sample.actors.map(a=>
                    ({slot:a.slot,eye:{status:'unverified'},feather:{status:'unverified'}}))};
                r.deferredClock=false;
            }
            const frame=p.paintFrame;
            if (paintScope&&frame&&sameFields(frame.id,paintScope.id)&&frame.visible===paintScope.visible
                &&sample.clock.status==='observed'&&sample.clock.after[1]===+frame.visible) {
                frame.generation=sample.generation;
                const change=hySrClockPaintPair(r.previousFrame,frame);
                if(change==='changed')r.sample={...r.sample,paint:change};
                r.previousFrame=frame;
            }
            // No current proved clock painter, unavailable optional native
            // canvas, or exhausted window: keep the independently closed
            // logical result; do not invent an absent paint.
            if(r.sample.paint!=='changed'&&paintScope&&sample.clock.status==='observed'&&Date.now()<r.deadline)return;
            finishMotion(r);
        },
        cancelMotion(generation) {
            rhythm?.cancelNatural(generation);
            if(motionRequest?.generation===generation || motionResult?.generation===generation)clearMotion();
        },
        install(expectedPath) {
            // Only the common TMethod bridge is hooked for buttons. Its exact wrapper
            // wrapper never changes ESP, so the outer return is inspectable.
            if (!matches(0x4d4b20, [0x53,0x66,0x83,0xb8,0xb2,0,0,0,0,0x74,0x10])
                || !matches(0x4dc0b4, [0x8a,0x90,0x48,0x01,0,0,0x84,0xd2,0x74,0x05,0xe8,0x5d,0x8a,0xff,0xff])
                || ![0x4d88d0,0x4d8d6f].every(p => matches(p,[0xff,0x52,0x30]))) return false;
            if (!installStory(expectedPath)) return false;
            if (typeof hySrRhythmView==='function') {
                rhythm=hySrRhythmView(composeOwner);
                // Unsupported visual/semantic observation never fabricates
                // a successor; the ordinary control adapter remains usable.
                if (!rhythm.install()) rhythm=null;
            }
            sliderReadable=dragEnabled && typeof hySrSliderBinding==='function' && typeof hySrSliderValue==='function';
            if (sliderReadable) {
                // Typed readback is independent of executable drag hooks.
                // Failed optional attachment must not veto ordinary buttons.
                const attached=[];
                try {
                    if (![[0x4d87e0,0x48,0x4d4bf0],[0x4d8330,0x44,0x4d4bc0],
                           [0x4d8899,0x4c,0x4d4c28]].every(([site,slot,bridge])=>
                         matches(site,[0xff,0x53,slot]) && u32(PANEL+slot)===bridge))
                        throw new Error('optional drag anchor unavailable');
                    // The independently documented idle return is three
                    // bytes after its virtual call [reg+44h]. Check that
                    // exact encoding shape in the pinned native image,
                    // without guessing which base register or changing
                    // admission of the original ordinary drag routes.
                    try {
                        const op=u8(0x4d83f6);
                        dragHoverAvailable=u8(0x4d83f5)===0xff && (op&0xf8)===0x50
                            && (op&7)!==4 && u8(0x4d83f7)===0x44;
                    } catch (_) {dragHoverAvailable=false;}
                    for (const [site,caller,phase] of [[0x4d4bf0,0x4d87e3,'down'],
                         [0x4d4bc0,0x4d8333,'move'],[0x4d4c28,0x4d889c,'up']]) {
                        const listener=dragHook(site,caller,phase);
                        if (!listener) throw new Error('optional drag observer unavailable');
                        attached.push(listener);
                    }
                    Interceptor.flush();
                    dragAvailable=true;
                } catch (_) {
                    for (const listener of attached) {try {listener.detach();} catch (_) {}}
                }
            }
            if (audioStarts && transport) audioAvailable=!!transport.install(expectedPath);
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
                        if (w.drag) { badDrag(p,w,'unexpected_click'); return; }
                        if (w.target.story) { abandonStory('ordinary_click_bridge'); return; }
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
                        consumeAudio(w);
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
                if (advancing) {
                    const refused=Date.now()>advancing.deadline?waitingStoryPhase(advancing)
                        :advancing.watch.view.owner!==owner || advancing.watch.view.hyp!==hyp
                            || advancing.watch.view.thread!==thread ? 'advance_owner' : null;
                    if (refused) abandonStory(refused);
                }
                let storyCleanup=null;
                if (nextStory) {
                    const now=read(owner,hyp,thread);
                    if (!now?.story || !sameFields(nextStory.witness,now.witness)) {
                        storyCleanup=pendingStoryCleanup(ctx);
                        if (!storyCleanup) abandonStory('cleanup_entry');
                    }
                }
                if (snapshot) {
                    const {root, window, vector} = snapshot;
                    if (snapshot.owner !== owner || snapshot.hyp !== hyp || snapshot.thread !== thread
                        || u32(hyp + 0x14c) !== window || u32(hyp + 0x4d8) !== root
                        || !sameFields(membership(root), vector) || yes(owner + 0x34)
                        || (snapshot.rhythm && !rhythm?.current(ctx,snapshot.rhythm))) snapshot = null;
                }
                if (!wanted && !watched && !advancing && !snapshot?.rhythm && !storyCleanup) return null;
                if (watched && (Date.now() > watched.deadline || owner !== watched.view.owner
                    || hyp !== watched.view.hyp || thread !== watched.view.thread)) {
                    retireWatch(Date.now()>watched.deadline ? 'watch_expired' : 'scope_lost');
                }
                const rhythmVisit=rhythm?.begin(ctx);
                const view = wanted && !storyCleanup ? read(owner, hyp, thread,true) : null;
                if (wanted?.prior && (!view || !sameFields(view.witness, wanted.prior.witness) || !sameHud(view,wanted.prior))) wanted = null;
                if (wanted?.successor && !storyCleanup && (!view || !sameFields(view.witness,wanted.successor.witness)))
                    abandonStory('successor_entry');
                // No pointer has been delivered yet. Observe the same
                // semantic lease afresh at arm entry rather than reusing
                // the preceding view's potentially obsolete center.
                const arm=watched && !watched.armed ? armSample(watched,watched.view,thread,'arm_entry') : null;
                if (arm?.refused) retireWatch(arm.refused);
                const armView=arm?.view ?? null;
                if (watched?.armed && !watched.target.story
                    && !bindingCurrent(watched.target,watched.view,watched.target.identity[0],
                        !!watched.drag && watched.drag.stage!=='idle'))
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
                // The exact panel capture/value must still be current
                // before a held move or release pump clears/closes it.
                if (watched?.armed && watched.drag && watched.drag.stage!=='idle'
                    && (!dragCapture(watched,true) || dragValue(watched)!==(watched.drag.stage==='pressed'
                        ? watched.drag.down : watched.drag.move))) {
                    watched.trace.capture='changed';
                    refuseDrag(watched,'armed_binding_lost','hold_entry');
                }
                const storyEntry=advancing?.closed && advancing.barrier ? story?.readWait(ctx) : null;
                return pump = {ctx,view,rhythmVisit, request:wanted, watch:watched, armView, move:null,moveSeen:false,
                    advancing,storyEntry,storyCleanup,hit:false, returned:false, dragProof:null,dragMoveClosed:false,
                    dragRootUp:null,dragRootUpClosed:false,dragHoverProof:null,bad:false};
            } catch (_) { this.invalidate(); return null; }
        },
        invalidate(storyGate='scope_invalidated') {
            clearMotion();
            if (pump) pump.bad = true;
            if (watched?.armed) retireWatch(pump?'pump_unclosed':'scope_lost');
            rhythm?.invalidate();
            abandonStory(storyGate);
            if (watched?.drag) watched=null;
            snapshot = null;
            if (wanted?.prior) wanted = null;
        },
        leave(p, thread) {
            if (!p || p !== pump) return;
            pump = null;
            try {
                if (p.bad) {
                    if (p.watch && p.watch === watched) {
                        dragFailure(watched,'pump_invalid');retireWatch('pump_unclosed');
                    }
                    this.invalidate(p.storyCleanup?'cleanup_return':'pump_unclosed');
                    return;
                }
                if (p.storyCleanup) {
                    const c=p.storyCleanup, lease=c.lease, next=nextStory;
                    // The native Up was a normal returned cleanup of the
                    // preceding native Down. Its boolean consumption does
                    // not manufacture another semantic action. Require an
                    // independent closed idle WAIT after it. Any already
                    // requested fresh successor is left for its own pump.
                    const closed=c.entered && c.returned && thread===p.ctx.thread
                        && sameCleanupWait(lease,p.ctx) ? read(p.ctx.owner,p.ctx.hyp,thread) : null;
                    if (!closed?.story || !sameFields(closed.witness,next.witness)
                        || !sameFields(closed.vector,next.vector)) {abandonStory('cleanup_return');return;}
                    lease.used=true;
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
                        snapshot = {...closed, generation: prior ? prior.generation : ++observation,
                            // Fresh even on an ordinary same-generation refresh.
                            // Never borrow a sample from boot, a former closed
                            // view, or a prior action's pending status query.
                            ...(audioBgmCurrent && audioAvailable && bgmBoundary<0x7fffffff
                                ? {bgmMark:transport.revision(),bgmBoundary:++bgmBoundary}:{})};
                        closeAudio(p, closed, snapshot.generation);
                        wanted = null;
                        if (successor) nextStory=nextStoryUp=null;
                    } else if (successor) abandonStory('successor_close');
                }
                if (p.watch && p.watch === watched && !watched.armed) {
                    const ending=p.armView && thread===watched.view.thread
                        ? armSample(watched,p.armView,thread,'arm_close') : {refused:'scope_lost'};
                    const closed=ending.view, selected=ending.target, first=p.armView?.candidates.get(watched.id);
                    if (first && selected && sameFields(first.point,selected.point)
                        && (!first.slider || sameFields(first.finish,selected.finish))) {
                        // Same generation, same semantic catalog, actual new
                        // center sealed in this pump. The stale center never
                        // reaches the host; any subsequent motion still
                        // retires this now-armed pointer.
                        watched.view={...closed,generation:watched.view.generation,
                            // Arm revalidates this very closed view rather
                            // than publishing another parked authority.
                            ...(Number.isInteger(watched.view.bgmBoundary)
                                ? {bgmBoundary:watched.view.bgmBoundary}:{})};
                        watched.target=selected;
                        watched.armed=true;
                        watched.pointReady=true;
                        armAudio(watched);
                        finishPoint(watched,thread);
                    } else retireWatch(ending.refused ?? 'arm_point_moved');
                    return;
                }
                if (p.watch && p.watch === watched && thread !== watched.view.thread) {
                    retireWatch('scope_lost');
                    return;
                }
                if (p.watch && p.watch===watched && watched.drag
                    && (p.dragProof || watched.drag.stage!=='idle')) {
                    closeDrag(p,watched,thread);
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
                        // A panel hold needs its own ordinary Down receipt;
                        // no generic button-held lease may substitute for it.
                        if (watched.drag) {retireWatch('armed_binding_lost');return;}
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
                        if (closed && advancing?.watch===watched && (!dragAvailable || p.storyLeaf?.returned)) {
                            advancing.closed=true; watched=null;
                        }
                        else abandonStory('release_pump_close');
                    } else {
                        watched=null;
                        if (closed) result={id:p.watch.id,generation:p.watch.view.generation,
                            status:'native_click_observed',host_attributed:false,successor:'unobserved'};
                        else clickRefusal=clickFailure(p.watch,'pump_unclosed');
                    }
                }
                if (p.storyEntry && advancing && p.advancing===advancing) {
                    const a=advancing;
                    if (thread!==p.ctx.thread || a.inDispatch || Date.now()>a.deadline) {
                        abandonStory('next_wait_scope'); return;
                    }
                    let gate='next_wait_unknown';
                    const successor=story?.successor(a.first,a.barrier,p.storyEntry,p.ctx,why=>gate=why);
                    if (!successor) { abandonStory(gate); return; }
                    const settled=read(p.ctx.owner,p.ctx.hyp,thread);
                    if (!settled?.story || !sameFields(settled.story.witness,p.storyEntry.witness)) {
                        abandonStory('next_wait_projection'); return;
                    }
                    result={id:a.watch.id,generation:a.watch.view.generation,status:'native_advance_observed',
                        host_attributed:false,successor:'observed'};
                    nextStory=settled;
                    // The exact preceding root/point stays private. Any
                    // observed root Up during the Down/dispatch episode
                    // already spent this optional cleanup opportunity.
                    nextStoryUp={view:settled,prior:a.watch.view,point:a.watch.target.point.slice(),
                        deadline:a.deadline,used:!pointerAvailable || a.watch.storyUpSeen===true};
                    advancing=null;
                }
            } catch (_) {
                if (p.watch && p.watch===watched)
                    retireWatch(p.watch.armed ? 'armed_binding_lost' : 'arm_close_read_error');
                else if (p.watch?.target.story || p.advancing || p.request?.successor) abandonStory('pump_read_error');
            }
        },
        request(expected = null) {
            // A retained Perform view may drive its own native pump almost
            // continuously. There is no pointer/keyboard affordance in this
            // partial view. Queue ONLY a refresh of that already declared
            // exact empty generation while its same owned passive pump is
            // active; do not read or authorize from the torn live state.
            const passiveRefresh=expected!==null && snapshot?.generation===expected && sameRetainedPassivePump();
            if ((pump && !passiveRefresh) || watched || wanted || advancing || storyRevoked
                || (expected !== null && snapshot?.generation !== expected)) return false;
            if (audio && expected===null) {
                audio.successorRequested=result?.generation===audio.watch.view.generation && result.id===audio.watch.id
                    && ['native_click_observed','native_drag_observed','native_advance_observed'].includes(result.status);
                if (!audio.successorRequested) audio.scopeBad=true;
            }
            clearMotion();
            wanted = {prior:expected === null ? null : snapshot, successor:expected===null ? nextStory : null,
                ...(passiveRefresh?{queuedFrom:pump}:{})};
            rhythm?.beginRequest();
            snapshot = null; result = null; pointRefusal=clickRefusal=storyRefusal=null;
            return true;
        },
        view(diagnose=false) {
            if (!snapshot) return diagnose===true ? rhythm?.progress() ?? 'rhythm_unavailable' : null;
            const tracks=[...snapshot.candidates].filter(([,c])=>!!c.slider).map(([id])=>id).sort();
            const drags=dragAvailable?tracks:[];
            const configValues=dragEnabled && snapshot.state?.scene==='config' ? tracks.map(name=>{
                const {value,maximum,inverse}=snapshot.candidates.get(name).slider;
                return {name,value,maximum,inverse};
            }) : null;
            return {generation:snapshot.generation, candidates:[...snapshot.candidates.keys()].sort(),
                catalog_complete:false, ...(snapshot.state ? {state:snapshot.state} : {}),
                ...(drags.length ? {drags} : {}), ...(configValues!==null ? {config_values:configValues} : {})};
        },
        watch(generation, id) {
            if (pump || watched || !snapshot || snapshot.generation !== generation || !snapshot.candidates.has(id)) return false;
            const view = snapshot, target = view.candidates.get(id);
            if (target.slider && !dragAvailable) return false;
            if (target.observeOnly) return false; // Never arm or revoke motion for a merely discovered story HUD.
            clearMotion();
            snapshot = null; pointRefusal=clickRefusal=storyRefusal=null;
            watched = {view, target, id, armed:false, hit:false,idleHit:false,held:null,
                pointReady:false,pointDelivered:false, deadline:Date.now()+(target.slider ? 6000 : 4000),
                trace:{down:pointerAvailable?'not_seen':'unavailable',capture:'not_seen',
                    up:pointerAvailable?'not_seen':'unavailable',bridge:target.slider?'not_applicable':'not_seen'},
                ...(target.slider ? {drag:{stage:'idle',before:target.slider.value}} : {})};
            if (audioStarts) {
                audioReceipt=null;
                audio={watch:watched,consumed:false,successorRequested:false,scopeBad:false,rows:[],
                    roleRows:[],roleBad:!audioAvailable || !transport.idle(),
                    bgmMark: audioBgmCurrent && audioAvailable
                        ? (Number.isInteger(view.bgmMark) ? view.bgmMark : transport.revision()) : -1,bgmBefore:null,
                    bad:!audioAvailable || !transport.idle(),manager:null,seenManager:null,start:Date.now()};
            }
            return true;
        },
        moveEnter(event) {
            const p=pump,w=p?.watch;
            if (p?.storyCleanup) {p.bad=true;return null;}
            if (nextStoryUp?.view===nextStory && nextStoryUp) nextStoryUp.used=true;
            if (!w?.armed || !w.pointDelivered || w!==watched || p.bad) return null;
            w.idleHit=false;p.moveSeen=false;
            if (p.move) {p.bad=true;return null;}
            try {
                if (w.drag && w.drag.stage!=='idle') {
                    if (w.drag.stage!=='pressed' || !w.hit || !event || event.thread!==w.view.thread
                        || event.root!==w.view.root || !sameFields(event.point,w.target.finish)
                        || Date.now()>w.deadline || !dragCapture(w,true) || dragValue(w)!==w.drag.down) {
                        w.hit=false;badDrag(p,w,'root_move_entry');return null;
                    }
                    return p.move={p,w,drag:true};
                }
                // An ordinary same-point root Move can be delivered
                // while a previously certified button press remains
                // held. It is not a new hover. Spend the private hit
                // first and restore it only after the exact held path
                // independently returns unchanged in this invocation.
                const priorHeld=!w.drag && !w.target.story && w.hit ? w.held : null;
                w.hit=false;
                if (!event || event.thread!==w.view.thread || event.root!==w.view.root
                    || !sameFields(event.point,w.target.point) || Date.now()>w.deadline) return null;
                // Every legitimate move starts on the exact current
                // typed binding, not an ABA-restored one.
                const before=route(w,false,false);
                if (priorHeld && before===null && heldShape(w)===priorHeld)
                    return p.move={p,w,held:priorHeld};
                if (before!==true) return null;
                return p.move={p,w};
            } catch (_) { p.bad=true; return null; }
        },
        moveLeave(proof,thread,consumed) {
            const p=proof?.p,w=proof?.w;
            if (!p || p!==pump || p.move!==proof) return;
            p.move=null;
            try {
                if (proof.drag) {
                    if (!p.bad && w===watched && thread===w.view.thread && consumed
                        && p.dragProof?.phase==='move' && p.dragProof.returned
                        && dragCapture(w,true) && dragValue(w)===p.dragProof.value)
                        p.dragMoveClosed=true;
                    else badDrag(p,w,'root_move_return');
                } else if (proof.held) {
                    // Not an idle move certificate. Restore only the
                    // earlier closed private hit, with the same capture,
                    // route, typed binding, owner and ordinary return.
                    if (!p.bad && w===watched && thread===w.view.thread && consumed
                        && Date.now()<=w.deadline && w.held===proof.held
                        && route(w,false)===null && heldShape(w)===proof.held) w.hit=true;
                } else if (!p.bad && w===watched && thread===w.view.thread && consumed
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
            if (p?.storyCleanup) {
                const c=p.storyCleanup, lease=c.lease, next=lease.view;
                if (p.bad || lease!==nextStoryUp || next!==nextStory || lease.used || c.entered
                    || kind!=='up' || !event || event.thread!==next.thread || event.root!==next.root
                    || event.button!==0 || !sameFields(event.point,lease.point)
                    || !sameCleanupWait(lease,p.ctx) || !cleanupQueue(c,p.ctx,true)) {p.bad=true;return null;}
                c.entered=true;
                return {p,storyCleanup:c};
            }
            if (pointerAvailable) {
                // Passive prior evidence only: never use unrelated or
                // duplicated input to permit a later cleanup exception.
                const prior=advancing?.watch ?? w;
                if (kind==='up' && prior?.target.story) prior.storyUpSeen=true;
                else if (nextStoryUp?.view===nextStory && nextStoryUp) nextStoryUp.used=true;
            }
            if (!pointerAvailable || !w?.armed || !w.pointDelivered || w.target.story || w!==watched || p.bad
                || !['down','up'].includes(kind)) return null;
            if (w.trace[kind]!=='not_seen') {w.trace[kind]='multiple';return null;}
            if (!event || event.thread!==w.view.thread || event.root!==w.view.root || event.button!==0
                || !sameFields(event.point,w.drag&&kind==='up'?w.target.finish:w.target.point)) {
                w.trace[kind]='mismatch';return null;
            }
            w.trace[kind]='entered';
            const proof={p,w,kind};
            if (w.drag && kind==='up') p.dragRootUp=proof;
            return proof;
        },
        pointerLeave(proof,thread,consumed) {
            const {p,w,kind}=proof??{};
            if (proof?.storyCleanup) {
                const c=proof.storyCleanup;
                if (!p || p!==pump || c!==p.storyCleanup || c.lease!==nextStoryUp || c.lease.view!==nextStory
                    || p.bad || !c.entered || c.returned || thread!==p.ctx.thread
                    || !sameCleanupWait(c.lease,p.ctx) || !cleanupQueue(c,p.ctx,true)) {
                    if(p)p.bad=true;
                    return;
                }
                c.returned=true;
                return;
            }
            if (!p || p!==pump || w!==watched || thread!==w.view.thread || w.trace[kind]!=='entered') return;
            w.trace[kind]=consumed?'consumed':'unconsumed';
            if (kind==='down') {
                try { capturePhase(w,heldShape(w)); }
                catch (_) { w.trace.capture='unverified'; }
            } else if (w.drag && consumed && p.dragRootUp===proof && p.dragProof?.phase==='up'
                && p.dragProof.rootUp===proof && p.dragProof.returned) p.dragRootUpClosed=true;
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
        dragPhase(generation,phase,waitMs=null) {
            const w=watched;
            if (!['pressed','moved'].includes(phase) || !w?.drag || w.view.generation!==generation || Date.now()>w.deadline)
                return false;
            if (!pump && w.drag.stage===phase) return true;
            return waitMs===null ? false : dragWait[phase].wait(generation,waitMs);
        },
        audioResult(generation, successor) {
            // Already closed START/coverage belongs to the prior action and
            // fresh successor, not this passive update. Permit reading that
            // immutable single-use packet while the same retained empty
            // Perform pump runs; never credit its in-flight media or paint.
            const passiveRead=sameRetainedPassivePump() && !pump.rhythmVisit.bad && !wanted && !watched
                && !advancing && !audio && !storyRevoked && ['observed','unverified'].includes(audioReceipt?.status);
            if ((pump && !passiveRead) || !snapshot || snapshot.generation!==successor || audioReceipt?.generation!==generation
                || audioReceipt.successor_generation!==successor) return null;
            const packet=audioReceipt;
            audioReceipt=null; // Never reuse a prior completed media window.
            return packet;
        },
        result: diagnose => pump?.storyCleanup ? null : result ?? (diagnose===true ?
            clickRefusal ?? terminalStoryFailure() ?? (watched && Date.now()>watched.deadline
                ? clickFailure(watched,pump?'pump_unclosed':'watch_expired') : null) : null)
    };
}
