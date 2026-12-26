// Loaded beside entis_yosuga_title.js, reusing its pinned native VM poll decoder.
// Only this profile owns the compiled Entis ESprite layout. No route coordinates,
// invoking guest methods, command injection, or raw memory in public receipts.
'use strict';
(() => {
    const QVT = BASE + 0x12ac08, WVT = BASE + 0x12ae60;
    const BUTTON = BASE + 0x12daa8, MSGVT = BASE + 0x12abbc;
    const ALIASES = new Map(TITLE_COMMANDS.map(([name, size, hex]) => [hex.slice(0, size*4), name]));
    const MAX_NODES = 384, MAX_DEPTH = 16, FRESH_MS = 1000;
    const byte = a => new Uint8Array(ptr(a).readByteArray(1))[0];
    const i32 = a => u32(a) | 0;
    const f32 = a => ptr(a).readFloat();
    const signed32 = n => Number.isSafeInteger(n) && n >= -0x80000000 && n <= 0x7fffffff;
    const reg = (invocation, name) => invocation.context[name].toUInt32();
    const tid = invocation => invocation.threadId;
    const native = (address, rva) => address === BASE + rva;
    const hex = data => Array.from(data, b => b.toString(16).padStart(2, '0')).join('');
    const validTime = row => row && Date.now() - row.time >= 0 && Date.now() - row.time <= FRESH_MS;

    function qOwner(q) {
        if (!bounded(q, 0x1c4) || u32(q) !== QVT || u32(q + 0x16c) !== MSGVT)
            throw Error();
        const w = u32(q + 0x1b8);
        if (!bounded(w, 0x560) || u32(w) !== WVT || u32(w + 0x55c) !== q)
            throw Error();
        return w;
    }
    function descriptor(address, required = false) {
        // Read only the bounded Sprite command identifier or typed queue ID.
        const count = u32(address + 8), cap = u32(address + 12), data = u32(address + 4);
        if (count > 128 || count > cap || (required && !count) ||
            (count && !bounded(data, count * 2))) throw Error();
        return count ? hex(new Uint8Array(ptr(data).readByteArray(count * 2))) : '';
    }
    function command(address) {
        if (!bounded(address, 0x2c) || !native(u32(address), 0x12af20)) throw Error();
        const leaf = descriptor(address + 4, true), full = descriptor(address + 0x14, true);
        return {alias: ALIASES.get(leaf) ?? null,
                signature: [leaf, full, u32(address + 0x24), u32(address + 0x28)].join(':')};
    }
    function successorRefusal(ctx, reason) {
        if (attempt?.consumed && !attempt.completed && !attempt.failed && attempt.ctx===ctx)
            attempt.successorProblem=reason;
        throw Error();
    }
    function typedState(ctx, q, callback) {
        let scene=null, key, titleKey, w, modalFrame=null;
        // 0x484a0 receives the actual native W in ECX and the interpreter
        // as its first stack argument (saved in EDI). Its two helper
        // callers load W+0x55c; bind the reciprocal Q to that receiver,
        // not to a guessed or previously focused window.
        try { w=qOwner(q); }
        catch (_) { successorRefusal(ctx,'successor_callback_unverified'); }
        if (callback.w!==w || callback.ctx!==ctx)
            successorRefusal(ctx,'successor_callback_unverified');
        if (windowPoll(ctx, {continuation: TITLE_POLL})) {
            scene = {scene:'title', modal_depth:0, modal_kind:'none'};
            titleKey=titleFrameKey(ctx);
            key=titleOwner(ctx,q);
        } else {
            // The immediate typed modal caller must retain the accepted
            // persistent Title frame. Its *own* actual native W/Q is
            // separately proved above. A script modal need not reuse the
            // title's native Window; neither identity implies the other.
            if (!attempt?.consumed || attempt.failed || attempt.titleFrameRetired || attempt.ctx!==ctx)
                successorRefusal(ctx,'successor_lineage_unverified');
            titleKey=attempt.titleKey;
            let modal;
            try { modal=titleModalPoll(ctx,titleKey); }
            catch (error) {
                const reason=['successor_modal_poll_unverified','successor_modal_frame_unverified'].includes(error.message)
                    ?error.message:'successor_lineage_unverified';
                successorRefusal(ctx,reason);
            }
            modalFrame=modal.frame;
            const same=w===attempt.w && q===attempt.q;
            const distinct=w!==attempt.w && q!==attempt.q;
            // A genuinely distinct modal pair has its own reciprocal and
            // active callback proof. Neither a half-recycled pair nor the
            // retired title's same numeric W/Q qualifies without creation.
            if (same && attempt.ownerRetired)
                successorRefusal(ctx,'successor_owner_retired');
            if (!same && !distinct)
                successorRefusal(ctx,'successor_owner_unverified');
            scene={scene:'front_modal',modal_depth:1,modal_kind:modal.scene};
            key=[titleKey,modal.owner,w,q].join(':');
            const prior=attempt.modal;
            if (prior && (prior.retired || prior.q!==q || prior.w!==w || prior.key!==key))
                successorRefusal(ctx,'successor_owner_unverified');
        }
        return {q,w,ctx,key,titleKey,modalFrame,state:scene};
    }
    function baseSprite(node) {
        const vt = u32(node);
        // Even a derived/unknown container is traversable only when these
        // exact inherited functions prove the base facet and child ABI.
        return bounded(node, 0x150) && vt >= BASE && vt < BASE + 0x1d0000 &&
            native(u32(vt + 0x10), 0xb4310) && native(u32(vt + 0x60), 0x58780) &&
            native(u32(vt + 0xe8), 0x59650);
    }
    // 0x4b46b0 converts parent-space integer points to Sprite-local
    // coordinates using both the affine matrix and the origin. Invert
    // that exact relation for a candidate, one ancestor at a time; do
    // not call a guest method or inspect the hit image's pixel contents.
    function transform(node) {
        const tx=i32(node+0x20), ty=i32(node+0x24),
              ox=i32(node+0x28), oy=i32(node+0x2c),
              a=f32(node+0xa0), b=f32(node+0xa4),
              c=f32(node+0xa8), d=f32(node+0xac);
        const det=a*d-b*c;
        if (![a,b,c,d,det].every(Number.isFinite) || det===0) throw Error();
        const ia=Math.fround(d/det), ib=Math.fround(-b/det),
              ic=Math.fround(-c/det), id=Math.fround(a/det);
        if (![ia,ib,ic,id].every(Number.isFinite)) throw Error();
        return {tx,ty,ox,oy,a,b,c,d,ia,ib,ic,id};
    }
    // The native conversion calls x87 FISTP (default nearest/even).
    // The math only nominates an interior integer candidate; actual
    // callback/hit proof remains authoritative, including abnormal FP modes.
    function roundPoint(n) {
        if (!Number.isFinite(n)) throw Error();
        const floor=Math.floor(n);
        const rounded=n-floor===.5 ? floor+(Math.abs(floor)%2) : Math.round(n);
        if (!signed32(rounded)) throw Error();
        return rounded;
    }
    function forward(frame, point) {
        const x=point.x-frame.ox, y=point.y-frame.oy;
        if (!signed32(x) || !signed32(y)) throw Error();
        const result={x:frame.tx+roundPoint(frame.a*x+frame.c*y),
                      y:frame.ty+roundPoint(frame.b*x+frame.d*y)};
        if (!signed32(result.x) || !signed32(result.y)) throw Error();
        return result;
    }
    function inverse(frame, point) {
        const dx=point.x-frame.tx, dy=point.y-frame.ty;
        if (!signed32(dx) || !signed32(dy)) throw Error();
        // 0x4b46b0 stores both inverse coefficients and pixel deltas as f32.
        const x=Math.fround(dx), y=Math.fround(dy);
        const result={x:frame.ox+roundPoint(frame.ia*x+frame.ic*y),
                      y:frame.oy+roundPoint(frame.ib*x+frame.id*y)};
        if (!signed32(result.x) || !signed32(result.y)) throw Error();
        return result;
    }
    function buttonPoint(node,chain) {
        try {
            // The real EButton +0x70 (0xc6920) chooses the hit image or
            // ordinary image, then tests its local width and height. Its
            // optional alternate hit texture is valid only for the
            // native fallback styles/flag. Only dimensions are read.
            let image=u32(node+0x228) || u32(node+0x20c);
            if (!image && ([3,4].includes(u32(node+0x22c)) || (byte(node+0x230)&1)))
                image=u32(node+0x14);
            if (!image || !bounded(image,0x20)) return null;
            const width=u32(image+0x18), height=u32(image+0x1c);
            if (!width || !height || width>0x7fffffff || height>0x7fffffff) return null;
            const frames=chain.map(transform);
            let point={x:Math.floor(width/2),y:Math.floor(height/2)};
            for (let i=frames.length-1;i>=0;--i) point=forward(frames[i],point);
            if (point.x<=0 || point.x>=799 || point.y<=0 || point.y>=599) return null;
            // An unlucky narrow/rotated integer point may quantize outside
            // the source extent. Do not publish it as an enabled offer.
            let local=point;
            for (const frame of frames) local=inverse(frame,local);
            if (local.x<0 || local.x>=width || local.y<0 || local.y>=height) return null;
            return point;
        } catch (_) { return null; }
    }
    function tree(q, state) {
        const seen = new Set(), found = new Map();
        const coverage = {unmapped_buttons:0, unverified_subtrees:0, other_leaves:0};
        function visit(node, parent, depth, ancestors) {
            if (depth > MAX_DEPTH || seen.size >= MAX_NODES || seen.has(node))
                throw Error();
            seen.add(node);
            if (!baseSprite(node)) { ++coverage.unverified_subtrees; return; }
            if (parent && u32(node + 8) !== parent) throw Error();
            if (!byte(node + 0x140) || parent && (!byte(node + 0x0c) || u32(node + 0x48) >= 256)) return;
            const chain = [...ancestors, node];
            const button = u32(node) === BUTTON;
            if (button) {
                const units=u32(node+0x134);
                // Unknown ID lengths do not need a memory read. All values
                // remain internal, and an unmapped button is not a route.
                const alias = state.scene==='title' && [9,11].includes(units)
                    ? ALIASES.get(descriptor(node+0x12c)) : null;
                if (alias) {
                    // Actual native hit extent and full parent transforms
                    // nominate the click point. Only a real hit/dispatch
                    // can grant input; no opaque pixels are read here.
                    const point=buttonPoint(node,chain);
                    const candidate=point ? {name:alias,node,chain,...point} : null;
                    if (found.has(alias)) {
                        if (found.get(alias)) ++coverage.unmapped_buttons;
                        found.set(alias,null);
                        ++coverage.unmapped_buttons;
                    } else {
                        found.set(alias,candidate);
                        if (!candidate) ++coverage.unmapped_buttons;
                    }
                } else ++coverage.unmapped_buttons;
            }
            const count = u32(node+0xdc), array = u32(node+0xd8);
            if (count > MAX_NODES || count && !bounded(array, count*4)) throw Error();
            if (!count && !button) ++coverage.other_leaves;
            for (let i=0; i<count; ++i) {
                const entry = u32(array+i*4);
                if (!bounded(entry, 8)) throw Error();
                const child = u32(entry+4);
                if (!bounded(child, 4)) throw Error();
                visit(child,node,depth+1,chain);
            }
        }
        visit(q,0,0,[]);
        return {offers:[...found.values()].filter(Boolean).sort((a,b)=>a.name.localeCompare(b.name)),coverage};
    }

    let installed = [], lastPoll = null, snapshot = null, generation = 0, attempt = null, retired = false;
    const messages = new Map(), callbacks = new Map(), polls = new Map(), waits = new Map();
    // The actual installer returns its own closed, fixed failure stage. No
    // exception strings, process paths, memory bytes or addresses leave it.
    const HOOK_STAGE = {
        0x5b050:'message', 0x5c040:'mutex',
        0x5c071:'wait_entry', 0x5c077:'wait_return',
        0x5c09f:'wait_other_entry', 0x5c0a5:'wait_other_return',
        0x5b0d8:'post_lock', 0xc6920:'hit',
        0xc6a30:'hover', 0xc6b70:'down', 0xc6c00:'up',
        0x5b718:'produce', 0x484a0:'callback', 0x5bcc0:'poll',
        0x5bebb:'pop', 0x48663:'copyback', 0x46c10:'owner_retire', 0xa31a0:'frame_retire',
        0xb62b0:'tree_attach', 0xb6320:'tree_detach',
        0x586c0:'id_change', 0x58740:'enable_change'
    };
    let installStage = 'module';
    const attach = (rva, handler) => {
        installStage=HOOK_STAGE[rva] ?? 'unexpected_site';
        installed.push(Interceptor.attach(ptr(BASE+rva), handler));
    };
    function invalidate() { snapshot = null; ++generation; }
    function refuse() { invalidate(); if (attempt) attempt.failed = true; }
    function noteIdle(state) {
        if (state.state.scene==='front_modal') {
            // This is the first *closed* typed idle helper, not merely a
            // candidate on entry. Lease its exact modal Window and frame.
            if (!attempt.modal)
                attempt.modal={q:state.q,w:state.w,key:state.key,frame:state.modalFrame,retired:false};
            attempt.successorProblem=null;
        }
        if (lastPoll && (state.q!==lastPoll.q || state.w!==lastPoll.w ||
            state.ctx!==lastPoll.ctx || state.key!==lastPoll.key)) invalidate();
        lastPoll={...state,time:Date.now()};
    }
    function retireWindow(w) {
        // The complete Window teardown enters with ECX=W, before releasing
        // Q or clearing W+0x55c. Never retain a poll or a lease across that
        // lifetime, even if an allocator subsequently recycles both pointers.
        const observed = snapshot?.w === w || lastPoll?.w === w;
        if (lastPoll?.w === w) lastPoll = null;
        for (const [thread,p] of polls)
            if (p.state?.w === w) polls.delete(thread);
        if (attempt?.modal?.w===w) attempt.modal.retired=true;
        if (attempt?.w === w && !attempt.completed) {
            attempt.ownerRetired=true;
            if (!attempt.consumed) refuse();
            else if (observed) invalidate();
        } else if (observed) invalidate();
    }
    function retiringScriptFrame(stack) {
        // a31a0 operates on the actual interpreter stack at ctx+0x10,
        // and decreases the live frame count before disposing the top.
        // An exact accepted Title/modal frame cannot reappear at a reused
        // address after this native lifetime boundary.
        const ctx=stack-0x10;
        if(attempt?.ctx!==ctx&&lastPoll?.ctx!==ctx&&snapshot?.ctx!==ctx&&
            !Array.from(polls.values()).some(p=>p.state?.ctx===ctx))return;
        try {
            const count=u32(ctx+0x64), frames=u32(ctx+0x60);
            if(!count||count>128||!bounded(frames,count*4))return;
            const frame=u32(frames+(count-1)*4);
            const namesFrame=state=>state?.ctx===ctx &&
                (Number(state.titleKey.split(':')[1])===frame||state.modalFrame===frame);
            const observed=namesFrame(snapshot)||namesFrame(lastPoll);
            if(namesFrame(lastPoll))lastPoll=null;
            for(const [thread,p] of polls)if(namesFrame(p.state))polls.delete(thread);
            if(attempt?.ctx===ctx&&!attempt.completed) {
                if(Number(attempt.titleKey.split(':')[1])===frame) {
                    attempt.titleFrameRetired=true;
                    if(!attempt.consumed)refuse();
                    else {attempt.successorProblem='successor_lineage_unverified';invalidate();}
                }
                if(attempt.modal?.frame===frame) {attempt.modal.retired=true;invalidate();}
            }
            if(observed)invalidate();
        } catch (_) {refuse();}
    }
    function current() {
        return !retired && validTime(lastPoll) && validTime(snapshot) &&
            snapshot.key === lastPoll.key && snapshot.q === lastPoll.q &&
            snapshot.w === lastPoll.w && snapshot.ctx === lastPoll.ctx ? snapshot : null;
    }
    function bindings(offers) {
        return JSON.stringify(offers.map(o => [o.name,o.node,o.chain,o.x,o.y]));
    }
    function lockedSnapshot(message) {
        if (!validTime(lastPoll) || lastPoll.q !== message.q || lastPoll.w !== qOwner(message.q)) return;
        const {offers,coverage} = tree(message.q,lastPoll.state);
        const signature = bindings(offers) + JSON.stringify(coverage);
        if (!snapshot || snapshot.key !== lastPoll.key || snapshot.q !== message.q ||
            snapshot.hwnd !== message.hwnd || snapshot.signature !== signature) ++generation;
        snapshot = {...lastPoll, hwnd:message.hwnd, offers, coverage, signature, generation,
                    empty:u32(message.q+0x1a8) === 0, time:Date.now()};
        if (attempt && !attempt.produced && attempt.generation !== generation) refuse();
    }
    function active(invocation, msg) {
        const m = messages.get(tid(invocation));
        return m?.locked && m.msg === msg && attempt && !attempt.failed && !attempt.completed &&
            m.q === attempt.q && m.hwnd === attempt.hwnd && m.x===attempt.x && m.y===attempt.y ? m : null;
    }

    function install(path) {
        installStage = 'module';
        try {
            const mod = Process.mainModule;
            const norm = value => value.replace(/^\\\\\?\\/, '').toLowerCase();
            if (installed.length || Process.platform !== 'windows' || Process.arch !== 'ia32' ||
                mod.base.toUInt32() !== BASE || norm(mod.path) !== norm(path)) return 'refused:module';
            installStage='module_extent';
            if (mod.size <= 0x12daa8+0xe8) return 'refused:module_extent';
            installStage='module_sites';
            if (!SITES.every(([a,h])=>matches(a,h))) return 'refused:module_sites';
            for (const [stage,address,target] of [
                ['message_vtable',MSGVT+0x1c,0x46240], ['mutex_vtable',QVT+0xf4,0x5c040],
                ['picker_vtable',QVT+0xe8,0x59650], ['button_hit_vtable',BUTTON+0x70,0xc6920],
                ['button_down_vtable',BUTTON+0x84,0xc6b70], ['button_up_vtable',BUTTON+0x88,0xc6c00]
            ]) {
                installStage=stage;
                if (!native(u32(address),target)) return 'refused:'+stage;
            }
            attach(0x5b050, {
                onEnter(args) {
                    try {
                        const q = reg(this,'ecx') - 0x16c;
                        qOwner(q);
                        const packed=args[3].toUInt32();
                        const m = {q, hwnd:u32(args[0].toUInt32()+4), msg:args[1].toUInt32(),
                            x:packed<<16>>16, y:packed>>16, locked:false, hit:false, previous:messages.get(tid(this))};
                        this.message = m; messages.set(tid(this),m);
                    } catch (_) { this.message = null; }
                },
                onLeave() {
                    if (this.message && messages.get(tid(this)) === this.message) {
                        if (this.message.previous) messages.set(tid(this),this.message.previous);
                        else messages.delete(tid(this));
                    }
                }
            });
            // The lock wrapper's return code is insufficient. Capture the
            // actual checked mutex argument and WAIT_OBJECT_0 at the two
            // native Win32 wait sites within this matching invocation.
            attach(0x5c040, {
                onEnter() {
                    const m = messages.get(tid(this));
                    if (m && this.returnAddress.toUInt32() === BASE+0x5b0d8 && reg(this,'ecx') === m.q) {
                        this.lock = {m, mutex:u32(m.q+0x180), called:false, ok:false};
                        waits.set(tid(this),this.lock);
                    }
                },
                onLeave() {
                    if (this.lock && waits.get(tid(this)) === this.lock) {
                        this.lock.m.waited = this.lock.called && this.lock.ok;
                        waits.delete(tid(this));
                    }
                }
            });
            for (const [before,after] of [[0x5c071,0x5c077],[0x5c09f,0x5c0a5]]) {
                attach(before,function () {
                    const w=waits.get(tid(this));
                    if (w) w.called = !!w.mutex && u32(reg(this,'esp')) === w.mutex &&
                        reg(this,'esi') === w.m.q;
                });
                attach(after,function () {
                    const w=waits.get(tid(this));
                    if (w) w.ok = w.called && reg(this,'eax') === 0 &&
                        u32(w.m.q+0x180) === w.mutex && reg(this,'esi') === w.m.q;
                });
            }
            attach(0x5b0d8,function () {
                const m=messages.get(tid(this));
                if (!m || !m.waited || reg(this,'esi') !== m.q || reg(this,'ebx') !== m.q+0x16c ||
                    reg(this,'ebp') !== m.msg) return;
                try {
                    m.locked=true;
                    lockedSnapshot(m);
                    if (attempt && !attempt.failed && !attempt.completed &&
                        [0x200,0x201,0x202].includes(m.msg)) {
                        const s=current();
                        if (!s || s.generation!==attempt.generation || m.q!==attempt.q ||
                            m.hwnd!==attempt.hwnd || !s.empty) refuse();
                    }
                } catch (_) { refuse(); }
            });
            attach(0xc6920,{
                onEnter() {
                    const m=messages.get(tid(this));
                    if (m?.locked && attempt && m.q===attempt.q && m.hwnd===attempt.hwnd &&
                        reg(this,'ecx')===attempt.node) this.hitMessage=m;
                },
                onLeave(result) {
                    if (this.hitMessage && (result.toUInt32() & 255) !== 0)
                        this.hitMessage.hit=true;
                }
            });
            for (const [rva,msg,phase,next,needHit] of [
                [0xc6a30,0x200,'moving','hover',true],
                [0xc6b70,0x201,'press_allowed','down_entered',true],
                [0xc6c00,0x202,'release_allowed','released',false]]) {
                attach(rva,{
                    onEnter() {
                        const m=active(this,msg);
                        if (!m) return;
                        if (reg(this,'ecx')!==attempt.node) { if (msg!==0x200) refuse(); return; }
                        if (msg===0x200 && ['hover','press_allowed'].includes(attempt.phase) && m.hit) return;
                        if (attempt.phase!==phase || needHit&&!m.hit) { refuse(); return; }
                        // An ordinary native release checks the committed
                        // enabled button state +0x238==6 before sending its
                        // command. A stale or interrupted hold is not a click.
                        if (msg===0x202) {
                            try {
                                if (!byte(attempt.node+0x140) || u32(attempt.node+0x238)!==6 ||
                                    qOwner(attempt.q)!==attempt.w) throw Error();
                            } catch (_) { refuse(); return; }
                        }
                        this.controlAttempt=attempt;
                        this.controlMessage=m;
                        this.controlNode=reg(this,'ecx');
                        attempt.phase=next;
                    },
                    onLeave(result) {
                        const a=this.controlAttempt;
                        if (!a || a!==attempt || a.failed || msg===0x200) return;
                        try {
                            // c6b70 does not enter state six until its call
                            // to c76e0 commits the actual state at c779b.
                            // RPC polling can occur during the native call:
                            // expose held only on its successful same-owner
                            // return, inside the still-locked mouse message.
                            if (active(this,msg)!==this.controlMessage ||
                                this.controlNode!==a.node || !(result.toUInt32()&255)) throw Error();
                            if (msg===0x201) {
                                if (a.phase!=='down_entered' || !byte(a.node+0x140) ||
                                    u32(a.node+0x238)!==6 || qOwner(a.q)!==a.w ||
                                    current()?.generation!==a.generation) throw Error();
                                a.phase='held';
                            } else {
                                if (a.phase!=='released') throw Error();
                                a.releaseClosed=true;
                            }
                        } catch (_) { refuse(); }
                    }
                });
            }
            // At the real append continuation ESI is the producer record and
            // EDI is Q. Its complete (including full ID) typed signature
            // stays in the process and must match the consumed result.
            attach(0x5b718,function () {
                const m=active(this,0x202);
                if (!m || reg(this,'edi')!==attempt.q) return;
                try {
                    const row=command(reg(this,'esi'));
                    if (attempt.phase!=='released' || attempt.produced || row.alias!==attempt.name ||
                        !row.signature.endsWith(':0:0') || u32(attempt.q+0x1a8)!==1) throw Error();
                    attempt.produced=row.signature;
                } catch (_) { refuse(); }
            });
            // Scope native output and copyback to one actual Window.GetCommand
            // invocation, including its true consuming queue removal.
            attach(0x484a0,{
                onEnter(args) {
                    this.callback={previous:callbacks.get(tid(this))};
                    try {
                        // Native Window receiver and interpreter argument;
                        // both are retained locally for this exact call.
                        this.callback.w=reg(this,'ecx');
                        this.callback.ctx=args[0].toUInt32();
                    } catch (_) {}
                    callbacks.set(tid(this),this.callback);
                },
                onLeave() {
                    const c=this.callback;
                    if (!c || callbacks.get(tid(this))!==c) { refuse(); return; }
                    if (c.previous) callbacks.set(tid(this),c.previous); else callbacks.delete(tid(this));
                    if (c.receipt && c.receipt===attempt && c.copyback && !attempt.failed &&
                        !attempt.ownerRetired && c.w===attempt.w && c.ctx===attempt.ctx) {
                        attempt.consumed=true;
                        invalidate(); lastPoll=null;
                    } else if (c.receipt) refuse();
                    // Never refresh an idle helper's old observation on
                    // this outer callback's potentially much later close.
                }
            });
            attach(0x5bcc0,{
                onEnter(args) {
                    const c=callbacks.get(tid(this));
                    if (!c || ![BASE+0x485d5,BASE+0x48615].includes(this.returnAddress.toUInt32())) return;
                    try {
                        this.poll={c, q:reg(this,'ecx'), ctx:reg(this,'edi'),
                            output:args[0].toUInt32(),
                            // Original callers SETNE DL then push EDX;
                            // the queue reads AL, not its upper 24 bits.
                            consume:(args[2].toUInt32()&255)!==0, popped:false};
                        this.poll.state=typedState(this.poll.ctx,this.poll.q,c);
                        polls.set(tid(this),this.poll);
                    } catch (_) {
                        if (lastPoll?.ctx===reg(this,'edi')) { lastPoll=null; invalidate(); }
                        this.poll=null;
                    }
                },
                onLeave(result) {
                    const p=this.poll;
                    if (!p || polls.get(tid(this))!==p) return;
                    polls.delete(tid(this));
                    try {
                        const after=typedState(p.ctx,p.q,p.c);
                        if (callbacks.get(tid(this))!==p.c || after.key!==p.state.key ||
                            after.titleKey!==p.state.titleKey || after.w!==p.state.w) throw Error();
                        // Native Window.GetCommand loops around this helper
                        // on its >=1000ms timeout path; a closed empty wait
                        // result4 is independently observable before that
                        // outer callback returns. A matching later locked
                        // message is still required to admit a live view.
                        if (result.toInt32()===4 && !p.popped && !p.c.receipt) {
                            noteIdle(after); return;
                        }
                        if (result.toInt32()!==0 || !attempt || attempt.failed || attempt.ownerRetired ||
                            attempt.q!==p.q || attempt.w!==after.w || attempt.ctx!==p.ctx ||
                            after.state.scene!=='title' || attempt.titleKey!==after.titleKey ||
                            !p.consume || !p.popped ||
                            !attempt.produced || command(p.output).signature!==attempt.produced)
                            throw Error();
                        if (attempt.consumed || p.c.receipt) throw Error();
                        p.c.receipt=attempt;
                        // The successful queue result retires any older
                        // idle observation, but consumption is not closed
                        // until the outer copyback and callback return.
                        invalidate(); lastPoll=null;
                    } catch (_) { refuse(); lastPoll=null; }
                }
            });
            attach(0x5bebb,function () {
                const p=polls.get(tid(this));
                if (p && reg(this,'ebx')===p.q) p.popped=true;
            });
            attach(0x48663,function () {
                const c=callbacks.get(tid(this));
                if (c?.receipt && c.receipt===attempt && reg(this,'edi')===attempt.ctx &&
                    c.w===attempt.w && c.ctx===attempt.ctx)
                    c.copyback=true;
            });
            // Real Window teardown entry (vtable +0xb4), not the two-byte
            // indirect CALL at 0x46c7c that Frida could not relocate in run
            // #650. The prologue has six ordinary position-independent bytes
            // and ECX is the complete W, before its Q is released.
            installStage='owner_retire';
            if (!native(u32(WVT+0xb4),0x46c10) ||
                !matches(BASE+0x46c10,'53568bf133db')) throw Error();
            attach(0x46c10,function () { retireWindow(reg(this,'ecx')); });
            installStage='frame_retire';
            if(!matches(BASE+0xa31a0,'51568bf18b4654'))throw Error();
            attach(0xa31a0,function(){retiringScriptFrame(reg(this,'ecx'));});
            // These four native Sprite function entries receive the parent
            // or the subject Sprite in ECX before a relevant tree mutation.
            for (const rva of [0xb62b0,0xb6320,0x586c0,0x58740])
                attach(rva,function () {
                    const subject=reg(this,'ecx'), s=snapshot;
                    if (s && (subject===s.q || subject===s.w ||
                        s.offers.some(o=>o.chain.includes(subject)))) {
                        if (attempt && !attempt.produced) refuse(); else invalidate();
                    }
                });
            installStage='flush';
            Interceptor.flush();
            return 'ready';
        } catch (_) {
            let stage=installStage;
            for (const hook of installed) {
                try { hook.detach(); } catch (_) { stage='cleanup'; }
            }
            installed=[]; retired=true; return 'refused:'+stage;
        }
    }
    Object.assign(rpc.exports,{
        controlsinstall: install,
        controlssnapshot() {
            const s=current();
            if (!s || !s.empty || attempt && !attempt.failed && !attempt.completed) return null;
            return {generation:s.generation, hwnd:s.hwnd, state:s.state, coverage:s.coverage,
                offers:s.offers.map(({name,x,y})=>({name,x,y}))};
        },
        controlsbegin(gen,name,hwnd) {
            const s=current(), o=s?.offers.find(o=>o.name===name);
            if (!s || !s.empty || !o || gen!==s.generation || hwnd!==s.hwnd ||
                s.state.scene!=='title' || attempt && !attempt.completed) return false;
            attempt={...o,q:s.q,w:s.w,ctx:s.ctx,titleKey:s.titleKey,titleViewKey:s.key,
                hwnd,generation:gen,phase:'moving',failed:false,completed:false,
                consumed:false,produced:null,releaseClosed:false,ownerRetired:false,titleFrameRetired:false,
                modal:null,successorProblem:null};
            return true;
        },
        controlspermit(gen,phase) {
            if (!attempt || attempt.failed || attempt.generation!==gen || current()?.generation!==gen ||
                attempt.phase!==phase || !['hover','held'].includes(phase)) return false;
            attempt.phase=phase==='hover'?'press_allowed':'release_allowed'; return true;
        },
        controlsresult(gen) {
            if (!attempt || attempt.generation!==gen || attempt.failed) return 'refused';
            const s=current();
            const modal=attempt.modal;
            if (!attempt.completed && attempt.consumed && attempt.releaseClosed && !attempt.titleFrameRetired &&
                modal && !modal.retired && s && s.empty && s.ctx===attempt.ctx &&
                s.q===modal.q && s.w===modal.w && s.key===modal.key &&
                s.titleKey===attempt.titleKey && s.state.scene==='front_modal' &&
                s.key!==attempt.titleViewKey && s.generation!==gen) attempt.completed=true;
            if (attempt.completed) return 'accepted';
            // Existing receipt progression, not separate observations.
            // Remain in a closed vocabulary even when the 45s wait expires.
            if (attempt.phase!=='released') return attempt.phase;
            if (!attempt.releaseClosed) return 'release_open';
            if (!attempt.produced) return 'release_closed';
            if (!attempt.consumed) return 'produced';
            // Finite distinctions of the same native receipt: a logical
            // modal poll is not yet an independently locked empty view.
            if (modal?.retired) return 'successor_owner_retired';
            if (validTime(lastPoll) && lastPoll.ctx===attempt.ctx && lastPoll.titleKey===attempt.titleKey) {
                if (lastPoll.state.scene==='title' && lastPoll.q===attempt.q &&
                    lastPoll.w===attempt.w && !attempt.ownerRetired) return 'successor_title_poll';
                if (modal && lastPoll.q===modal.q && lastPoll.w===modal.w && lastPoll.key===modal.key) {
                    if (!s) return 'successor_poll_only';
                    if (!s.empty) return 'successor_queue_busy';
                }
            }
            if (attempt.successorProblem) return attempt.successorProblem;
            if (attempt.ownerRetired && !modal) return 'successor_owner_retired';
            return 'consumed';
        }
    });
})();
