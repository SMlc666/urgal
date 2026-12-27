'use strict';

// One owned inline COMPOSE entry, independently subscribed by the
// ordinary rhythm view and optional clock paint. Frida/x86 rewrites the
// verified prologue when its trampoline becomes active, so a later
// observer must not re-pin its own already installed hook or install a
// competing entry. Each invocation/observer gets distinct private state.
function hySrComposeOwner() {
    const SITE=0x4db194, HEX='558bec81c404feffff5356578955908bd8';
    const subscribers=new Map();
    let ready=false,rejected=false,hook=null;
    function verify() {
        if(rejected)return false;
        if(ready)return true;
        try {
            const raw=new Uint8Array(ptr(SITE).readByteArray(HEX.length/2));
            if(raw.length===HEX.length/2&&raw.every((b,i)=>b===parseInt(HEX.slice(i*2,i*2+2),16)))return true;
        } catch (_) {}
        rejected=true;return false;
    }
    function notifyFault(entry) { try{entry.fault();}catch(_){} }
    function notify(entry,kind,scope,native,value) {
        try {
            scope.threadId=native.threadId;
            scope.returnAddress=native.returnAddress;
            scope.context=native.context;
            entry[kind].call(scope,value);
            return true;
        }catch(_){notifyFault(entry);return false;}
        finally{scope.context=null;scope.returnAddress=null;}
    }
    function install() {
        if(!verify())return false;
        if(ready)return true;
        try {
            hook=Interceptor.attach(ptr(SITE),{
                onEnter() {
                    if(!ready)return;
                    let visits=null;
                    for(const [name,entry] of [...subscribers]) {
                        if(subscribers.get(name)!==entry)continue;
                        try {if(!entry.interested())continue;}
                        catch (_) {notifyFault(entry);continue;}
                        const scope={};
                        if(notify(entry,'enter',scope,this))(visits??=[]).push({name,entry,scope});
                    }
                    this.sharedComposeVisits=visits;
                },
                onLeave(value) {
                    const visits=this.sharedComposeVisits;
                    this.sharedComposeVisits=null;
                    if(!ready||!visits)return;
                    for(const {name,entry,scope} of visits)
                        if(subscribers.get(name)===entry)notify(entry,'leave',scope,this,value);
                }
            });
            if(!hook)throw Error('optional shared compose hook unavailable');
            Interceptor.flush();
            ready=true;return true;
        }catch(_){
            rejected=true;ready=false;
            try{hook?.detach();}catch(_){/* inactive even if still patched */}
            return false;
        }
    }
    function subscribe(name,enter,leave,fault,interested=()=>true) {
        if(!['rhythm','clock'].includes(name)||subscribers.has(name)
            ||[enter,leave,fault,interested].some(f=>typeof f!=='function')||!install())return null;
        const entry={enter,leave,fault,interested};
        subscribers.set(name,entry);
        // This is only a private subscription, not a second native hook.
        // The owner lasts exactly as long as the existing owned process.
        return {detach(){if(subscribers.get(name)===entry)subscribers.delete(name);}};
    }
    return {verify,subscribe};
}

// A partial semantic successor, not a score, chart, input, or pixel oracle.
// Only the ordinary owned pump can close a live TMusicUnit update/compose.
function hySrRhythmView(composeOwner=hySrComposeOwner()) {
    const UNIT = 0x589a78, PANEL = 0x5c9d20;
    const UPDATE = 0x43e6c4, COMPOSE = 0x4db194, SHEET = 0x43f17c;
    let visit = null, last = null, ready = false, progress = 0;
    // Strongest actually closed stage within the current view request. This
    // is only a bounded pending receipt, never a semantic success or offer.
    const stages=['rhythm_no_pump','rhythm_perform_not_observed','rhythm_perform_active',
        'rhythm_owned','rhythm_update_closed','rhythm_sheet_closed','rhythm_compose_closed','rhythm_pump_closed'];
    const note=n=>{progress=Math.max(progress,n);};
    const s32 = p => u32(p) | 0;
    const reg = (inv, name) => inv.context[name].toUInt32();
    const ret = inv => inv.returnAddress.toUInt32();
    const equal = (a,b) => !!a && !!b && a.length === b.length && a.every((x,i)=>x===b[i]);
    const exact = (p,hex) => {
        const v = new Uint8Array(ptr(p).readByteArray(hex.length/2));
        return v.length === hex.length/2 && v.every((b,i)=>b===parseInt(hex.slice(i*2,i*2+2),16));
    };
    function children(parent) {
        const begin=u32(parent+0x34), end=u32(parent+0x38), n=end-begin;
        if (n<0 || n>768 || n%4 || (n && !data(begin,n))) return null;
        const result=[];
        for (let p=begin;p<end;p+=4) {
            const child=u32(p);
            if (!data(child,0x30) || u32(child+0x2c)!==parent || child===parent || result.includes(child)) return null;
            result.push(child);
        }
        return result;
    }
    function activeUnit(ctx) {
        const {owner,hyp,thread}=ctx;
        if (!typed(owner,OWNER_TYPE,0x3c) || owner!==boundGlobal(OWNER_SLOT,OWNER_GLOBAL)
            || !typed(hyp,0x58369c,0x508) || hyp!==boundGlobal(HYP_SLOT,HYP_GLOBAL)
            || !Number.isInteger(thread) || thread<=0 || u32(owner+8)!==thread || u8(owner+0xc)!==0
            || u8(owner+0x34)!==0) return 0;
        const unit=boundGlobal(0x5dc750,0x5882d0);
        return typed(unit,UNIT,0x4d10) && u8(unit+0x135)===3 && u32(unit+0x238)===0 ? unit : 0;
    }
    function sample(ctx) {
        try {
            const {owner,hyp,thread}=ctx;
            const unit=activeUnit(ctx), root=u32(hyp+0x4d8), window=u32(hyp+0x14c);
            if (!window || !unit || u32(hyp+0x480)!==UPDATE || u32(hyp+0x484)!==unit
                || !typed(root,PANEL,0x148) || !active(root) || u32(root+0x2c)) return null;
            // The selected four-byte public song ID is the same selection
            // namespace as the ordinary selector. Never inspect the chart.
            const selection=String.fromCharCode(...Array.from({length:4},(_,i)=>u8(unit+0x229+i)));
            if (!/^SR(?:0[1-9]|1[0-9]|20)$/.test(selection)) return null;
            const members=children(root), panel=u32(unit+0x50), sheet=u32(unit+0xa8);
            if (!members || !typed(panel,PANEL,0x148) || !active(panel) || !members.includes(panel)
                || members.slice(members.indexOf(panel)+1).some(p=>u8(p+0x24)!==0 && u8(p+0x25)!==0)
                || !typed(sheet,PANEL,0x148) || sheet===panel || u32(sheet+0x140)!==SHEET || u32(sheet+0x144)!==unit) return null;
            // Validate active membership up the actual live parent chain;
            // a detached/stale SheetP with the right RTTI is not a view.
            const chain=[];
            for (let p=sheet;p!==panel;) {
                if (chain.length>=12 || !data(p,0x78) || !active(p) || chain.includes(p)) return null;
                chain.push(p);
                const parent=u32(p+0x2c);
                if (!data(parent,0x78) || !children(parent)?.includes(p)) return null;
                p=parent;
            }
            // This is the custom OnDraw TMethod (4D4DF4), not a plain
            // panel's +5C backing blit. The independently closed callback
            // must target the actual owned compose scratch. Neither an idle
            // mouse queue nor a conventional backing establishes that.
            const scratch=u32(hyp+0x31c);
            if (!data(scratch,0x50) || !u32(sheet+0x70) || !u32(sheet+0x74)) return null;
            return {root,window,unit,panel,sheet,scratch,selection,
                witness:[owner,hyp,thread,window,root,panel,unit,sheet,scratch,selection,...chain]};
        } catch (_) { return null; }
    }
    const live = p => !!p && equal(p.sample?.witness,sample(p.ctx)?.witness);
    const invalidate = () => { visit=null; last=null; };
    function guard(f) { return function(value) {
        if (!ready) return;
        try { f.call(this,value); } catch (_) { if (visit) visit.bad=true; }
    }; }
    function updateEnter() {
        const p=visit;
        if (!p?.sample) return;
        if (p.bad || p.update || p.updating || ret(this)!==0x41b6ab || this.threadId!==p.ctx.thread
            || reg(this,'eax')!==p.sample.unit || reg(this,'edx')>0x7fffffff || !live(p)) { p.bad=true; return; }
        this.proof=p; p.updating=true;
    }
    function updateLeave() {
        const p=this.proof;
        if (!p || p!==visit) return;
        p.updating=false;
        if (p.bad || this.threadId!==p.ctx.thread || !live(p)) { p.bad=true; return; }
        p.update=true; note(4);
    }
    function composeEnter() {
        const p=visit;
        if (!p?.sample || ret(this)!==0x41a223 || !p.update) return;
        const {hyp,thread}=p.ctx, {root,scratch}=p.sample, fp=reg(this,'ebp');
        if (p.bad || p.compose || this.threadId!==thread || !live(p) || reg(this,'eax')!==root
            || reg(this,'edx')!==scratch || !data(fp-0xa4,0xa8) || u32(fp-0x98)!==hyp
            || u32(fp-0xa4)!==scratch || u8(scratch+0x34)!==1 || u8(scratch+0x42)===1
            || u8(scratch+0x43)!==1 || !u32(scratch+0x44)
            || u32(scratch+0x38)!==640 || u32(scratch+0x3c)!==480) { p.bad=true; return; }
        this.proof={p,done:false}; p.compose=this.proof;
    }
    function composeLeave(rv) {
        const proof=this.proof, p=proof?.p;
        if (!p || p!==visit) return;
        if (p.compose!==proof || p.bad || proof.staff || this.threadId!==p.ctx.thread
            || (rv.toUInt32()&255)!==1 || !live(p)) { p.bad=true; return; }
        p.compose=null;
        if (proof.done) { p.draw=true; note(6); }
    }
    function sheetEnter() {
        const p=visit, c=p?.compose;
        if (!c) return;
        const {unit,sheet,scratch}=p.sample, sp=reg(this,'esp');
        if (p.bad || c.staff || this.threadId!==p.ctx.thread || ret(this)!==0x4d4dfa
            || reg(this,'eax')!==unit || reg(this,'edx')!==sheet || reg(this,'ecx')!==scratch
            || !live(p) || !data(sp,28)) { p.bad=true; return; }
        const [h,w,sy,sx,dy,dx]=Array.from({length:6},(_,i)=>s32(sp+4+4*i));
        if (w<1 || w>640 || h<1 || h>480 || [sx,sy,dx,dy].some(v=>Math.abs(v)>640)
            || sx>=u32(sheet+0x70) || sy>=u32(sheet+0x74) || sx+w<=0 || sy+h<=0) { p.bad=true; return; }
        this.proof=c; c.staff=true;
    }
    function sheetLeave(rv) {
        const c=this.proof;
        if (!c || visit?.compose!==c) return;
        c.staff=false;
        if (c.p.bad || this.threadId!==c.p.ctx.thread || (rv.toUInt32()&255)!==1 || !live(c.p)) { c.p.bad=true; return; }
        c.done=true; note(5);
    }
    return {
        install() {
            if (ready) return false;
            const hooks=[];
            try {
                if (!exact(UPDATE,'558bec83c4c45356578bfa8bd8')
                    || !composeOwner?.verify()
                    || !exact(SHEET,'558bec81c45cffffff535657894df48955f8')
                    || !exact(0x41b6a5,'ff9380040000') || !exact(0x41a21e,'e8710f0c00')
                    || !exact(0x4d4df4,'ff9340010000') || u32(PANEL+0x78)!==0x4d4dc4) return false;
                for (const [address,enter,leave] of [[UPDATE,updateEnter,updateLeave],[COMPOSE,composeEnter,composeLeave],[SHEET,sheetEnter,sheetLeave]]) {
                    const listener=address===COMPOSE
                        ? composeOwner.subscribe('rhythm',guard(enter),guard(leave),()=>{if(visit)visit.bad=true;},
                            ()=>ready&&!!visit?.sample)
                        : Interceptor.attach(ptr(address),{onEnter:guard(enter),onLeave:guard(leave)});
                    if (!listener) throw Error();
                    hooks.push(listener);
                }
                Interceptor.flush();
                ready=true;
                return true;
            } catch (_) {
                // Optional observation never blocks the previously working
                // menu catalog. A partially installed callback remains
                // inert even if its cleanup itself cannot detach.
                ready=false; invalidate();
                for (const hook of hooks) {
                    try { hook.detach(); } catch (_) { /* disabled */ }
                }
                return false;
            }
        },
        beginRequest() { progress=0; },
        progress() { return ready ? stages[progress] : 'rhythm_unavailable'; },
        begin(ctx) {
            if (!ready) return null;
            if (visit) invalidate();
            last=null;  // No preceding pump's paint can satisfy a new view.
            note(1);
            try { if (activeUnit(ctx)) note(2); } catch (_) { /* unobserved */ }
            const s=sample(ctx);
            if (!s) return null;
            note(3);
            return visit={ctx,sample:s,bad:false,update:false,updating:false,compose:null,draw:false};
        },
        close(p,thread) {
            if (!ready || !p || p!==visit) { invalidate(); return false; }
            visit=null;
            const current=sample(p.ctx), stable=!p.bad && p.ctx.thread===thread && !p.updating
                && !p.compose && equal(p.sample.witness,current?.witness);
            last=stable && p.update && p.draw ? current : null;
            if (last) note(7);
            return stable; // Missing dirty paint is pending; a failed actual receipt is not.
        },
        invalidate,
        qualifies(ctx) { return ready && !!sample(ctx); },
        current(ctx,witness) {
            const s=ready && sample(ctx);
            return !!s && equal(s.witness,witness);
        },
        read(ctx, pending=false) {
            if (!ready) return null;
            const s=sample(ctx), proof=pending && visit && !visit.bad ? visit.sample : last;
            if (!equal(proof?.witness,s?.witness)) return null;
            return s;
        }
    };
}
