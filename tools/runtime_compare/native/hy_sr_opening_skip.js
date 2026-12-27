// Opt-in ordinary startup-only movie dismissal. Never invoke or patch the game.
'use strict';
function hySrOpeningSkip() {
    let pump=null, snapshot=null, watch=null, receipt=null, spent=false;
    const hitWait=hySrClosedWait(false);
    const movieVmt=0x589fd8;
    function same(a,b) { return !!a && !!b && sameFields(a.witness,b.witness); }
    function read(ctx,held=false) {
        const {hyp,thread,owner}=ctx;
        if (boundGlobal(HYP_SLOT,HYP_GLOBAL)!==hyp || !typed(hyp,0x58369c,0x508)
            || boundGlobal(OWNER_SLOT,OWNER_GLOBAL)!==owner || !typed(owner,OWNER_TYPE,0x3c)
            || !Number.isInteger(thread) || thread<=0 || u32(owner+8)!==thread || u8(owner+0xc)!==0 || u32(owner+0x30)!==0
            || ![2,4].includes(u8(hyp+0x2d8))) return null;
        const movie=boundGlobal(0x5dc758,0x589ea4);
        if (!typed(movie,movieVmt,0x90) || u32(movie+0x5c)!==0
            || u8(movie+0x60)!==1 || u8(movie+0x8c)!==1) return null;
        const root=u32(hyp+0x4d8),panel=u32(movie+0x50),window=u32(hyp+0x14c);
        if (!window || root===panel || !typed(root,PANEL_TYPE,0x78) || !active(root)
            || u32(root+0x2c)!==0 || !typed(panel,PANEL_TYPE,0x148) || !active(panel)
            || u32(panel+0x2c)!==root || u8(panel+0x27)!==1 || u8(panel+0x28)!==0
            || u32(panel+0xe0)!==0x442b28 || u32(panel+0xe4)!==movie
            || u32(panel+0xe8)!==0 || u32(panel+0xec)!==0 || u32(panel+0xb0)!==0 || u32(panel+0xb4)!==0
            || u32(root+0x54)!==(held?panel:0) || u32(panel+0x54)!==(held?panel:0)
            || u8(panel+0x51)!==(held?1:0)) return null;
        const begin=u32(root+0x34),end=u32(root+0x38),length=end-begin;
        if (length<4 || length>256 || length%4 || !data(begin,length)) return null;
        const members=[],seen=new Set();let front=0;
        for (let p=end-4;p>=begin;p-=4) {
            const child=u32(p);
            if (seen.has(child)||!data(child,0x30)||u32(child+0x2c)!==root) return null;
            seen.add(child);members.push(child);
            const a=u8(child+0x24),v=u8(child+0x25);
            if (![0,1].includes(a)||![0,1].includes(v)) return null;
            if (!front&&a&&v) front=child;
        }
        if (front!==panel || [0x68,0x6c].some(a=>u32(root+a)!==0)
            || u32(root+0x70)!==640 || u32(root+0x74)!==480) return null;
        const [x,y,width,height]=[0x68,0x6c,0x70,0x74].map(a=>u32(panel+a)|0);
        if ([x,y,width,height].some(v=>Math.abs(v)>4096)||width<1||height<1) return null;
        const l=Math.max(0,x),t=Math.max(0,y),r=Math.min(640,x+width),b=Math.min(480,y+height);
        if (r-l<3||b-t<3) return null;
        const point=[Math.floor((l+r)/2),Math.floor((t+b)/2)];
        if (point[0]<=0||point[0]>=639||point[1]<=0||point[1]>=479) return null;
        const hit=u32(root+0x58)===panel;
        return {ctx,movie,root,panel,window,point,origin:[x,y],hit,
            witness:[hyp,thread,owner,movie,root,panel,window,x,y,width,height,begin,end,...members]};
    }
    function contextFor(frame,caller,thread,hyp) {
        // 416B80 <- 41B614 <- 421590 <- 41FBE0 (startup, not AVG).
        if (caller!==0x41b619 || !data(frame,8) || u32(frame+4)!==0x421595) return null;
        const movieFrame=u32(frame);
        if (!data(movieFrame,8) || movieFrame<=frame || u32(movieFrame+4)!==0x41fbe5) return null;
        return {hyp,thread,owner:boundGlobal(OWNER_SLOT,OWNER_GLOBAL)};
    }
    function revoke(){snapshot=null;watch=null;spent=true;hitWait.finish(1,false);}
    function queueEnter(call) {
        if (spent) return null;
        if (pump) {revoke();return null;}
        try {
            const ctx=contextFor(call.context.ebp.toUInt32(),call.returnAddress.toUInt32(),
                                 call.threadId,call.context.eax.toUInt32());
            const a=ctx&&read(ctx);
            if (!a) {snapshot=null;if(watch)revoke();return null;}
            if(watch&&!same(a,watch)) {revoke();return null;}
            return pump={ctx,a,watch,returned:false,entered:false,move:null,moveSeen:false,bad:false};
        } catch (_) {snapshot=null;if(watch)revoke();return null;}
    }
    function queueLeave(q) {
        if (!q||q!==pump) return;
        pump=null;
        try {
            if(q.bad) {revoke();return;}
            if(q.entered) {
                if(q.returned&&q.watch===watch && boundGlobal(OWNER_SLOT,OWNER_GLOBAL)===q.ctx.owner
                    && boundGlobal(HYP_SLOT,HYP_GLOBAL)===q.ctx.hyp
                    && boundGlobal(0x5dc758,0x589ea4)===watch.movie
                    && typed(watch.movie,movieVmt,0x90) && u8(watch.movie+0x8c)===0)
                    receipt={generation:1,status:'dismissed'};
                revoke();return;
            }
            if(spent)return;
            const b=read(q.ctx);
            if (!same(q.a,b)||watch&&!same(watch,b)) {snapshot=null;if(watch)revoke();return;}
            if(q.move){revoke();return;}
            snapshot={...b,closed:Date.now()};
            if(watch){
                if(!b.hit)watch.hit=false;
                else if(q.moveSeen)watch.hit=true;
                if(watch.hit)hitWait.finish(1,true);
            }
        } catch (_) {snapshot=null;if(watch)revoke();}
    }
    return {
        install() {
            if (!matches(0x416b80,[0x55,0x8b,0xec,0x81,0xc4,0x50,0xff,0xff,0xff,0x53,0x56,0x57])
                || !matches(0x41b614,[0xe8,0x67,0xb5,0xff,0xff])
                || !matches(0x421590,[0xe8,0x63,0xa0,0xff,0xff])
                || !matches(0x41fbe0,[0xe8,0x3f,0x18,0,0])
                || !matches(0x442b28,[0x55,0x8b,0xec,0x8a,0x90,0x8c,0,0,0,0x84,0xd2,0x74,5,0xe8])
                || !matches(0x4d4c19,[0xff,0x93,0xe0,0,0,0])
                || u32(PANEL_TYPE+0x48)!==0x4d4bf0) return false;
            const queue=Interceptor.attach(ptr(0x416b80),{
                onEnter(){this.q=queueEnter(this);},
                onLeave(){queueLeave(this.q);}
            });
            if(!queue)return false;
            return !!Interceptor.attach(ptr(0x442b28),{
                onEnter(){
                    const q=pump,w=watch;
                    if(!q||!w||!w.hit||q.watch!==w||spent)return;
                    try {
                        const a=read(q.ctx,true),esp=this.context.esp.toUInt32();
                        if(q.entered||this.threadId!==w.ctx.thread||this.returnAddress.toUInt32()!==0x4d4c1f
                            || this.context.eax.toUInt32()!==w.movie||this.context.edx.toUInt32()!==w.panel
                            || (this.context.ecx.toUInt32()&0xff)!==0 || !data(esp,12)||!same(a,w)
                            || (u32(esp+4)|0)!==w.point[1]-w.origin[1]
                            || (u32(esp+8)|0)!==w.point[0]-w.origin[0]) {q.bad=true;return;}
                        q.entered=true;this.q=q;
                    } catch (_) {q.bad=true;}
                },
                onLeave(){
                    const q=this.q;
                    if(!q||q!==pump)return;
                    try {
                        if(this.threadId===q.ctx.thread&&u8(q.watch.movie+0x8c)===0)q.returned=true;
                        else q.bad=true;
                    } catch (_) {q.bad=true;}
                }
            });
        },
        offer() {
            if(spent||pump||watch||!snapshot||Date.now()-snapshot.closed>500)return null;
            watch={...snapshot,hit:false};return {generation:1,point:watch.point,window:watch.window};
        },
        moveEnter(event) {
            const q=pump,w=watch;
            if(!q||!w||q.watch!==w||spent||q.bad)return null;
            w.hit=false;q.moveSeen=false;
            if(q.move){q.bad=true;return null;}
            if(!event||event.thread!==w.ctx.thread||event.root!==w.root||!sameFields(event.point,w.point))return null;
            try {
                if(!same(read(q.ctx),w))return null;
                return q.move={q,w};
            }catch(_){q.bad=true;return null;}
        },
        moveLeave(proof,thread,consumed) {
            const q=proof?.q,w=proof?.w;
            if(!q||q!==pump||q.move!==proof)return;
            q.move=null;
            try {
                const a=read(q.ctx);
                if(!q.bad&&w===watch&&thread===w.ctx.thread&&consumed&&same(a,w)&&a.hit)q.moveSeen=true;
            }catch(_){q.bad=true;}
        },
        hit(generation,waitMs=null){
            const immediate=generation===1&&!pump&&!spent&&!!watch?.hit&&!!snapshot&&Date.now()-snapshot.closed<=500;
            if(immediate||waitMs===null||generation!==1||spent||!watch)return immediate;
            return hitWait.wait(generation,waitMs);
        },
        result(generation){return generation===1&&!pump?receipt:null;}
    };
}
