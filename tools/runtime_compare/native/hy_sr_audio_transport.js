'use strict';

// Passive exact-build source for the existing owned Hy action window. The
// caller supplies the independently scoped owner and bounded row sink. No
// game calls, PCM access, resource loads, or process-wide audio hooks.
function hySrAudioTransport(owned, emit, strictStarts = false, roleAware = false, bgmScope = null) {
    const FORM=0x58369c, SOUND=0x5c33a4, UI=0x419280, BGM=0x4173b4;
    const BP=0x4b1d6c, BS=0x4b1df8, SP=0x4b2d24, SS=0x4b2e80;
    const STATUS=0x4b1438, STATUS_RETURN=0x4b144e;
    const types=new Map([[0x5c3618,[0x70,BP,BS]],[0x5c36bc,[0x78,BP,BS]],
                         [0x5c34d0,[0x250,SP,SS]],[0x5c3574,[0x258,SP,SS]]]);
    const slots=[[0x3a4,'bgm',0],[0x3a8,'bgm',1],[0x3c8,'voice',0],
                 [0x3d8,'se',0],[0x3e8,'environment',0],[0x400,'rain',0],
                 [0x404,'rain',1],[0x408,'rain',2],[0x41c,'ui_se',0]];
    const u8=p=>ptr(p).readU8(), u32=p=>ptr(p).readU32(), reg=(c,n)=>c[n].toUInt32();
    const data=(p,n)=>p>=0x10000&&p<=0x80000000-n&&(p+n<=0x400000||p>=0x651000);
    const object=(p,n)=>!(p&3)&&data(p,n);
    const exact=(p,bytes)=>{
        const actual=new Uint8Array(ptr(p).readByteArray(bytes.length));
        return actual.length===bytes.length&&bytes.every((x,i)=>x===actual[i]);
    };
    const requests=new Map(), playing=new Map(), statusPending=new Map();
    const tracks=[null,null], statuses=[null,null];
    let serial=0, installed=false, inFlight=0, retainedStatusReady=false;

    function form(thread, retained=false) {
        // The optional current-slot observer has its own exact, current
        // room authority supplied by the existing native control profile;
        // it must never broaden ordinary START/role request ownership.
        const scope=retained && typeof bgmScope==='function' ? bgmScope(thread) : null;
        if (retained && (!scope || !Number.isInteger(scope.form) || !Array.isArray(scope.room) || !scope.room.length
            || scope.room.length>256 || !scope.room.every(v=>Number.isInteger(v)||(typeof v==='string'&&v.length<=64)))) return null;
        const p=retained?scope.form:owned(thread);
        if (!object(p,0x508)||u32(p)!==FORM||u32(0x5dc740)!==0x58155c||u32(0x58155c)!==p) return null;
        const sound=u32(p+0x4d4);
        return object(sound,0x60)&&u32(sound)===SOUND?{p,sound,...(retained?{room:[...scope.room]}:{})}:null;
    }
    function binding(thread, receiver, method=null, retained=false) {
        const f=form(thread,retained);
        if (!f||!object(receiver,0x68)) return null;
        const vmt=u32(receiver), type=types.get(vmt);
        if (!type||!object(receiver,type[0])||u32(receiver+0x38)!==f.sound||u8(receiver+0x24)!==1
            ||(method!==null&&!type.slice(1).includes(method))) return null;
        const com=u32(receiver+0x3c);
        if (!object(com,4)) return null;
        // This special control buffer is played while releasing real slots;
        // it never represents a UI cue or BGM start.
        const matches=slots.filter(([off])=>u32(f.p+off)===receiver);
        if (u32(f.p+0x3a0)===receiver&&!matches.length) return null;
        if (matches.length!==1||u32(f.p+0x3a0)===receiver)
            return {f:f.p,sound:f.sound,receiver,vmt,com,channel:'unmapped',index:-1,...(retained?{room:f.room}:{})};
        const [,channel,index]=matches[0];
        return {f:f.p,sound:f.sound,receiver,vmt,com,channel,index,...(retained?{room:f.room}:{})};
    }
    function same(a,b) {
        return a&&b&&['f','sound','receiver','vmt','com','channel','index'].every(k=>a[k]===b[k])
            && JSON.stringify(a.room)===JSON.stringify(b.room);
    }
    function uiKey(p) {
        // Only Delphi AnsiString metadata matching a symbolic system-SE ID;
        // never a pathname, stream, sample bytes, or actual song data.
        if (!(data(p-4,4)||(p>=0x57d004&&p<0x5dcc00))) return 'unverified';
        const n=u32(p-4);
        if (n<10||n>28||!(data(p,n)||(p>=0x57d004&&p+n<=0x5dcc00))) return 'unverified';
        let id=''; for(let i=0;i<n;i++) id+=String.fromCharCode(u8(p+i));
        const matched=/^(sysse[a-z0-9_]{1,19})\.adp$/i.exec(id);
        return matched?matched[1].toLowerCase():'unverified';
    }
    function requestEnter(channel) {
        const f=form(this.threadId), c=this.context;
        if (!f||reg(c,'eax')!==f.p) {
            // A request may succeed without the actual sound manager.
            // That source is unavailable, not an observed silent action.
            if (strictStarts && owned(this.threadId)===reg(c,'eax'))
                emit({kind:'unverified',channel,reason:'request_scope'});
            return;
        }
        let source='unverified', index=-1, track=null;
        if (channel==='ui_se') {try {source=uiKey(reg(c,'edx'));} catch (_) {source='unverified';}}
        else {
            index=reg(c,'edx'); track=reg(c,'ecx');
            if (![0,1].includes(index)||track>255||this.returnAddress.toUInt32()!==0x4177be) return;
            source=`track${String(track).padStart(2,'0')}`;
        }
        const stack=requests.get(this.threadId)||[];
        if (stack.length>=4||(requests.size>=8&&!requests.has(this.threadId))) {
            requests.delete(this.threadId);
            emit({kind:'unverified',channel,reason:'request_scope'});return;
        }
        this.request={f:f.p,sound:f.sound,channel,index,track,source};
        stack.push(this.request);requests.set(this.threadId,stack);
    }
    function requestLeave() {
        if (!this.request) return;
        const stack=requests.get(this.threadId);
        if (!stack||stack.pop()!==this.request||!stack.length) requests.delete(this.threadId);
    }
    function source(p,thread,caller) {
        const stack=requests.get(thread), q=stack?.[stack.length-1];
        if (!q||q.f!==p.f||q.sound!==p.sound||q.channel!==p.channel) return 'unverified';
        if (q.channel==='ui_se'&&[0x41932f,0x4193c6].includes(caller)) return q.source;
        if (q.channel==='bgm'&&q.index===p.index&&caller===0x4174df) return q.source;
        return 'unverified';
    }
    function invalidateRetained(receiver=null) {
        if (!retainedStatusReady) return;
        for (let i=0;i<statuses.length;i++)
            if (receiver===null||statuses[i]?.proof.receiver===receiver) statuses[i]=null;
        for (const s of statusPending.values())
            if (receiver===null||s.p.receiver===receiver) s.bad=true;
    }
    function wrapperEnter(method,kind) {
        const receiver=reg(this.context,'eax');
        // A real subsequent Play on this buffer invalidates earlier status
        // even when the ordinary START scope does not own that callback.
        invalidateRetained(receiver);
        const p=binding(this.threadId,receiver,method);
        if (!p) {
            // Missing binding cannot certify an empty START sequence.
            // The separately proved disjoint control buffer is maintenance.
            if (strictStarts && owned(this.threadId)) {
                const f=form(this.threadId);
                if (!f || !object(receiver,0x68) || u32(receiver+0x38)!==f.sound
                    || u32(f.p+0x3a0)!==receiver || slots.some(([off])=>u32(f.p+off)===receiver))
                    emit({kind:'unverified',channel:'unmapped',reason:'binding_unverified'});
            }
            return;
        }
        const caller=this.returnAddress.toUInt32();
        this.proof={...p,kind,source:source(p,this.threadId,caller)};
        if (kind==='play') {
            if (playing.has(this.threadId)||playing.size>=8) {
                const previous=playing.get(this.threadId);if(previous)previous.bad=true;
                this.proof=null;
                emit({kind:'unverified',channel:p.channel,reason:'nested_play'});return;
            }
            playing.set(this.threadId,this.proof);
        } else if ([0x4b1db8,0x4b2d4f].includes(caller)) {
            // Play calls Stop internally before restarting the same object.
            this.proof.internal=same(this.proof,playing.get(this.threadId));
            if (!this.proof.internal) {
                this.proof=null;emit({kind:'unverified',channel:p.channel,reason:'reset_scope'});
            }
        }
    }
    function wrapperLeave(method,retval) {
        const p=this.proof;
        if (!p) return;
        if (p.kind==='play'&&playing.get(this.threadId)===p) playing.delete(this.threadId);
        if (p.internal) return; // A restart is not a second semantic Stop.
        if (p.channel==='bgm') {tracks[p.index]=null;statuses[p.index]=null;}
        const current=(!p.bad || roleAware)?binding(this.threadId,p.receiver,method):null;
        if (p.bad||!same(p,current)) {
            // A return torn across independent role and symbolic channel
            // ownership cannot certify either as observed empty. A stable
            // same-domain tear still invalidates only that known domain.
            const domain=channel=>['voice','se'].includes(channel)?'role':
                ['ui_se','bgm'].includes(channel)?'symbol':channel;
            const channel=roleAware&&(!current||domain(current.channel)!==domain(p.channel))?'unmapped':p.channel;
            emit({kind:'unverified',channel,reason:'binding_changed'});return;
        }
        if ((retval.toUInt32()&255)!==1) {
            emit({kind:'unverified',channel:p.channel,reason:p.kind==='play'?'play_refused':'stop_refused'});return;
        }
        if (p.kind==='play'&&p.channel==='bgm'&&p.source!=='unverified')
            tracks[p.index]={proof:p,source:p.source};
        emit({kind:p.kind,channel:p.channel,source:p.kind==='play'?p.source:'unverified'});
    }
    function statusEnter() {
        const retained=strictStarts && retainedStatusReady;
        if (strictStarts && !retained) return;
        const receiver=reg(this.context,'eax');
        // A later query for this same buffer supersedes the old witness
        // before checking its room authority. A rejected foreign/torn query
        // cannot restore an earlier playing status when the room returns.
        if (retained) invalidateRetained(receiver);
        if (statusPending.has(this.threadId)||statusPending.size>=8) {
            if (retained) invalidateRetained();
            return;
        }
        const p=binding(this.threadId,receiver,null,retained);
        if (!p||p.channel!=='bgm') return;
        this.status={p,retained,sp:reg(this.context,'esp'),playing:null,seen:0};statusPending.set(this.threadId,this.status);
    }
    function statusResult() {
        const s=statusPending.get(this.threadId);
        if (!s||s.bad) return;
        if (s.retained && ++s.seen!==1) {s.bad=true;return;}
        if (reg(this.context,'esp')!==s.sp-4||!same(s.p,binding(this.threadId,s.p.receiver,null,s.retained))) return;
        const hr=reg(this.context,'eax')|0;
        if (hr<0) return;
        const bits=u32(reg(this.context,'esp'));
        if (!(bits&2)) s.playing=!!(bits&1); // BUFFERLOST is not stopped.
    }
    function statusLeave(retval) {
        const s=this.status;
        if (!s||statusPending.get(this.threadId)!==s) return;
        statusPending.delete(this.threadId);
        const p=s.p;
        statuses[p.index]=null;
        if (s.bad||!same(p,binding(this.threadId,p.receiver,null,s.retained))||s.playing===null
            ||(retval.toUInt32()&255)!==Number(s.playing)||serial>=0x7fffffff) return;
        statuses[p.index]={proof:p,playing:s.playing,revision:++serial};
    }
    function bgmSlot(phase,thread,after) {
        // Caller uses only in its already validated owned action boundary.
        // Never poll/ask the game for GetStatus. Missing naturally sampled
        // status is unknown, not stopped. Null is current slot, not silence.
        if (!['before','after'].includes(phase)||!Number.isInteger(after)||after<0||after>serial) return null;
        const f=form(thread);if (!f) return null;
        const index=u32(f.p+0x3bc); if (![0,1].includes(index)) return null;
        const receiver=u32(f.p+0x3a4+4*index), track=u32(f.p+0x3b4);
        if (!receiver) return track===0?{phase,source:'none'}:null;
        const p=binding(thread,receiver), status=statuses[index], known=tracks[index];
        if (!p||p.channel!=='bgm'||!status||status.revision<=after||!same(p,status.proof)) return null;
        if (!status.playing) return {phase,source:'none'};
        if (!known||!same(p,known.proof)||track>255||known.source!==`track${String(track).padStart(2,'0')}`) return null;
        return {phase,source:known.source};
    }
    function bgmPresence(thread,after) {
        if (!retainedStatusReady||!Number.isInteger(after)||after<0||after>serial||statusPending.has(thread)) return null;
        const f=form(thread,true);if (!f) {invalidateRetained();return null;}
        const index=u32(f.p+0x3bc);if (![0,1].includes(index)) {invalidateRetained();return null;}
        const receiver=u32(f.p+0x3a4+4*index);
        // An independently verified unallocated, zero-track current slot
        // is not playing. This says nothing about the outgoing slot or PCM.
        if (!receiver) {statuses[index]=null;return u32(f.p+0x3b4)===0?{playing:false}:null;}
        const p=binding(thread,receiver,null,true), status=statuses[index];
        if (!p||p.channel!=='bgm'||!status||!same(p,status.proof)) {statuses[index]=null;return null;}
        if (status.revision<=after) return null;
        return {playing:status.playing};
    }
    const retainedGuard=fn=>function(...args) {
        if (!retainedStatusReady) return null;
        try {return fn.apply(this,args);} catch (_) {invalidateRetained();statusPending.clear();return null;}
    };
    const guarded=fn=>function(...args){
        if (!installed) return null; // A partial optional install never supplies a row.
        try {return fn.apply(this,args);} catch (_) {
            // A read fault during a source-owned observation is a coverage
            // gap, never silence. Do not export the exception or its values.
            try {if (owned(this.threadId)) emit({kind:'unverified',channel:'unmapped',reason:'read_unavailable'});} catch (_) {}
            return null;
        }
    };
    // Track outstanding calls even when no action is active: a partial
    // request or pre-window Play cannot masquerade as no event.
    const enter=fn=>guarded(function(...args){++inFlight;return fn.apply(this,args);});
    const leave=fn=>guarded(function(...args){try{return fn.apply(this,args);}finally{--inFlight;}});
    function install(path) {
        const windowsPath = name => name.replace(/^\\\\\?\\/, '').toLowerCase();
        if (installed||Process.platform!=='windows'||Process.arch!=='ia32'||Process.mainModule.base.toUInt32()!==0x400000
            ||Process.mainModule.size!==0x251000||typeof path!=='string'
            ||windowsPath(Process.mainModule.path)!==windowsPath(path)) return false;
        const anchors=[[UI,[0x55,0x8b,0xec,0x83,0xc4,0xcc,0x53,0x56,0x57]],
            [BGM,[0x55,0x8b,0xec,0x83,0xc4,0xd0,0x53,0x56,0x57]],
            [BP,[0x53,0x8b,0xd8,0x51,0x88,0x14,0x24]],[BS,[0x53,0x8b,0xd8,0x8a,0x43,0x24,0x84]],
            [SP,[0x53,0x8b,0xd8,0x56,0x51,0x88,0x14,0x24,0x8a]],
            [SS,[0x55,0x8b,0xec,0x83,0xc4,0xd8,0x53,0x56,0x57]],
            [STATUS,[0x51,0x8a,0x50,0x24,0x84,0xd2,0x75]],
            [0x4b144b,[0xff,0x50,0x24,0x85,0xc0,0x7d,0x04,0x33,0xc0,0x5a,0xc3]],
            [0x4b0cd2,[0x89,0x58,0x38,0x85,0xdb,0x74]],
            [0x4b1d99,[0xff,0x51,0x30,0x85,0xc0,0x7d,0x05,0x33,0xc0]],
            [0x4b1de7,[0xff,0x51,0x30,0x85,0xc0,0x7d,0x05,0x33,0xc0]],
            [0x4b2e21,[0xff,0x51,0x30,0x85,0xc0,0x7d,0x04,0x33,0xc0]],
            [0x4b1e1a,[0xff,0x51,0x48,0x85,0xc0,0x7d,0x04,0x33,0xc0]],
            [0x4b1e3a,[0xff,0x51,0x48,0x85,0xc0,0x7d,0x04,0x33,0xc0]],
            [0x4b2ef0,[0xff,0x51,0x48,0x85,0xc0,0x7d,0x15,0x33,0xc0]],
            [0x41932c,[0xff,0x51,0x3c,0x88,0x45,0xd3]],[0x4193c3,[0xff,0x51,0x3c,0x88,0x45,0xd3]],
            [0x4174dc,[0xff,0x51,0x3c,0x88,0x45,0xd3]],
            [0x4b1db5,[0xff,0x52,0x40,0x8b,0xc3,0xe8]],[0x4b2d4c,[0xff,0x52,0x40,0x8b,0xc3,0xe8]]];
        // START coverage never depends on a separate Stop/Status source.
        // The full passive primitive still pins those when explicitly used.
        const outsideStarts=new Set([BS,SS,STATUS,0x4b144b,0x4b1e1a,0x4b1e3a,0x4b2ef0,0x4b1db5,0x4b2d4c]);
        const required=strictStarts?anchors.filter(([p])=>!outsideStarts.has(p)):anchors;
        const hooks=[];
        const attach=(addr,callbacks)=>{
            const hook=Interceptor.attach(ptr(addr),callbacks);
            if (!hook) throw new Error('optional native audio observer unavailable');
            hooks.push(hook);
        };
        try {
            if (!required.every(([p,bytes])=>exact(p,bytes))||![...types].every(([v,[n,p,s]])=>
                u32(v-0x4c)===v&&u32(v-0x28)===n&&u32(v+0x3c)===p&&(strictStarts||u32(v+0x40)===s))) return false;
            for (const [addr,channel] of [[UI,'ui_se'],[BGM,'bgm']])
                attach(addr,{onEnter:enter(function(){requestEnter.call(this,channel);}),onLeave:leave(requestLeave)});
            const commands=strictStarts?[[BP,'play'],[SP,'play']]:[[BP,'play'],[BS,'stop'],[SP,'play'],[SS,'stop']];
            for (const [addr,kind] of commands)
                attach(addr,{onEnter:enter(function(){wrapperEnter.call(this,addr,kind);}),
                    onLeave:leave(function(retval){wrapperLeave.call(this,addr,retval);})});
            if (!strictStarts) {
                attach(STATUS,{onEnter:guarded(statusEnter),onLeave:guarded(statusLeave)});
                attach(STATUS_RETURN,{onEnter:guarded(statusResult)});
            }
            Interceptor.flush();
            installed=true;
            // In strict START mode, passive current-slot status is an
            // independent optional capability. A denied Stop/Status pin or
            // attach must not revoke the already installed START observer.
            if (strictStarts && typeof bgmScope==='function') {
                const optional=[];
                const opt=(addr,callbacks)=>{
                    const hook=Interceptor.attach(ptr(addr),callbacks);
                    if (!hook) throw Error('optional current BGM unavailable');
                    optional.push(hook);
                };
                try {
                    const statusPins=new Set([BS,SS,STATUS,0x4b144b,0x4b1e1a,0x4b1e3a,0x4b2ef0]);
                    if (!anchors.filter(([p])=>statusPins.has(p)).every(([p,b])=>exact(p,b))
                        || ![...types].every(([v,[n,p,s]])=>u32(v+0x40)===s)) throw Error('optional status pins');
                    for (const stop of [BS,SS]) opt(stop,{onEnter:retainedGuard(function(){
                        invalidateRetained(reg(this.context,'eax'));
                    })});
                    opt(STATUS,{onEnter:retainedGuard(statusEnter),onLeave:retainedGuard(statusLeave)});
                    opt(STATUS_RETURN,{onEnter:retainedGuard(statusResult)});
                    Interceptor.flush();
                    retainedStatusReady=true;
                    hooks.push(...optional);
                } catch (_) {
                    for (const hook of optional) {try {hook.detach();} catch (_) {}}
                }
            }
            return hooks;
        } catch (_) {
            // A failed optional source leaves independent control admission
            // intact. Disable every callback even if detachment itself fails.
            for (const h of hooks) {try {h.detach();} catch (_) {}}
            return false;
        }
    }
    // A closed observer can qualify an empty START window only while
    // the same actual typed manager remains bound. Internal proof, not RPC.
    function ownerProof(thread) {
        if (!installed) return null;
        try {return form(thread);} catch (_) {return null;}
    }
    function ownerCurrent(thread,prior) {
        const current=ownerProof(thread);
        return !!prior && !!current && current.p===prior.p && current.sound===prior.sound;
    }
    function rolesCurrent(thread,prior) {
        if (!roleAware || !ownerCurrent(thread,prior)) return false;
        try {
            // A null role means no allocated buffer; a nonnull unknown
            // class/owner/slot cannot certify complete wrapper coverage.
            for (const offset of [0x3c8,0x3d8]) {
                const p=u32(prior.p+offset);
                if (!p) continue;
                if (!object(p,0x68)) return false;
                const type=types.get(u32(p)), active=u8(p+0x24);
                if (!type||!object(p,type[0])||u32(p+0x38)!==prior.sound||![0,1].includes(active)
                    ||(active===1&&!object(u32(p+0x3c),4))
                    ||u32(prior.p+0x3a0)===p||slots.filter(([off])=>u32(prior.p+off)===p).length!==1) return false;
            }
            return true;
        } catch (_) {return false;}
    }
    return {install,idle:()=>inFlight===0,ownerProof,ownerCurrent,rolesCurrent,revision:()=>serial,bgmPresence:(...args)=>{try{return bgmPresence(...args);}catch(_){invalidateRetained();statusPending.clear();return null;}},
        bgmPresenceAvailable:()=>retainedStatusReady,bgmSlot:(...args)=>{try{return bgmSlot(...args);}catch(_){return null;}}};
}
