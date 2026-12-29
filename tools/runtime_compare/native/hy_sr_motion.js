'use strict';

// Read-only, exact-build Hy logical update projection. Private callbacks from
// the existing owned pump + one AVG update anchor; not a second explorer,
// not a paint receipt, and not a report of a hidden/unsupported effect.
function hySrMotionProfile(m, story) {
    const {u8,u32}=m, PANEL=0x5c9d20, STAGE=0x5868a0, SNAP=0x5dfff4;
    const data=(p,n=4)=>Number.isInteger(p) && p%4===0 && p>=0x10000
        && p<=0x80000000-n && (p+n<=0x400000 || p>=0x651000);
    const typed=(p,type,n)=>data(p,n) && u32(p)===type;
    const fail=()=>{throw Error('motion_unverified');};
    const flag=p=>{const v=u8(p);if(v!==0 && v!==1)fail();return v;};
    const same=(a,b)=>JSON.stringify(a)===JSON.stringify(b);
    const guard=fn=>{try{return fn();}catch(_){return null;}};
    const pins=[
        [0x4168d7,'e81c4d0000'],[0x41b69c,'8b55d48b8084040000ff9380040000'],
        [0x4359b8,'53565783c4e08bf28bf8'],[0x435a5f,'8b476ce8c16fffff'],
        [0x435a83,'8b4774e825cfffff'],[0x42ca4b,'8a1514d15f0084d20f8586000000'],
        [0x42ca95,'8bce33d28bc3e8a4fdffff8bce33d28bc3e8f9feffff'],
        [0x42c5c2,'0153108b531083fa020f8c6b02000033c0894310'],
        [0x42c618,'e897cdffff'],[0x42c876,'8b4f0c85c90f8c1c010000'],
        [0x42c998,'e86fcdffff'],[0x42c9ca,'8b4b2885c97c5233c9ff433c8b7b3c'],
        [0x42ca03,'8b4b3cd1f9790383d100894b4083f9037507c7434001000000'],
        [0x432be4,'8b14240193ec050000b91e0000008b83ec05000099f7f989'],
        [0x432c01,'8b8bec05000083f90f7d0fb2018b83d8000000e857240a00eb0d33d28b83d8000000e848'],
        [0x4d5070,'8a48253ad1740f84d27406e8700700'],[0x429044,'8a90a100000080fa010f95c0'],
        [0x42e6cb,'8b9080080000e802f3ffff'],[0x42e488,'8b83840800008bbb380100008d3440'],
        [0x42d4be,'8db31c060000'],[0x42d566,'8db360060000'],[0x42d60e,'8db3a4060000'],
        [0x434745,'e83248ffff'],[0x4348cf,'e83cdcffff'],
        [0x42e544,'8b83880800008bbb3c010000'],[0x42e600,'8b838c0800008bbb40010000'],
        [0x42d156,'8b43248945f88a531c84d2750b8b4df885c90f847e0100008b4b148b43188945f085c90f846d0100'],
        [0x42d306,'8b43408945f88a533884d2750b8b4df885c90f847e0100008b4b308b43348945f085c90f846d0100'],
        [0x42d05c,'8b42048b52088955f885c00f'],[0x43253d,'8bd68b83cc000000e802290a00'],
        [0x428f7c,'8b4050e8c8be0a00c3'],[0x435ff7,'8a8f8300000084c974248b87ac0000'],
        [0x436025,'84db750e8b97ac00000085d20f8d2c010000'],[0x429191,'c60101'],
        [0x42dd52,'8b53088a4a3484c97438']
    ];
    const pinned=guard(()=>pins.every(([p,h])=>h.match(/../g).every((b,i)=>u8(p+i)===parseInt(b,16))))===true;
    let pending=null, generation=0;

    function members(parent,child,front=false) {
        const begin=u32(parent+0x34),end=u32(parent+0x38),span=end-begin;
        if(span<4 || span>256 || span%4 || !data(begin,span))fail();
        const seen=new Set();let top=0;
        for(let p=end-4;p>=begin;p-=4) {
            const node=u32(p);
            if(!data(node,0x30)||node===parent||seen.has(node)||u32(node+0x2c)!==parent)fail();
            seen.add(node);
            if(!top && flag(node+0x24) && flag(node+0x25))top=node;
        }
        if(!seen.has(child)||(front&&top!==child))fail();
        return [begin,end];
    }
    // Membership, visibility and clipping are separate from a draw call.
    // Hidden TimeSep itself is allowed: its flag is the measured state.
    function panel(p,ancestor=0,allowHidden=false,front=false) {
        if(!typed(p,PANEL,0x148) || flag(p+0x24)!==1
            || (!allowHidden && flag(p+0x25)!==1))fail();
        const witness=[p,ancestor,...(ancestor?members(ancestor,p,front):[])];
        if(u32(p+0x2c)!==ancestor)fail();
        const geom=[0x68,0x6c,0x70,0x74].map(off=>u32(p+off)|0);
        if(Math.abs(geom[0])>4096||Math.abs(geom[1])>4096
            ||geom[2]<=0||geom[3]<=0||geom[2]>4096||geom[3]>4096)fail();
        return {witness:witness.concat(geom),geom,visible:flag(p+0x25)};
    }
    function clip(parent,child) {
        const [x,y,w,h]=child.geom,[, ,pw,ph]=parent.geom;
        if(x+w<=0||y+h<=0||x>=pw||y>=ph)fail();
    }
    function scope(ctx) {
        const s=story.readScope(ctx);
        if(!s||u8(s.avg+0x55)!==3||u8(SNAP)!==1||u8(SNAP+0xdb0)!==0||u8(SNAP+0xdb1)!==0
            ||u8(s.vm+0x64)!==1||[0x81,0x82,0x83,0x84].some(off=>u8(s.avg+off)!==0)
            ||u8(0x5e13d9)!==0||u32(s.hyp+0x388)!==0||(u32(s.avg+0xac)|0)<0)return null;
        const root=u32(s.hyp+0x4d8),avgPanel=u32(s.avg+0x50),stage=u32(s.avg+0x6c);
        const r=panel(root),a=panel(avgPanel,root,false,true);
        if(!same(r.geom,[0,0,640,480])||!same(a.geom,[0,0,640,480]))return null;
        const cursor=[u32(SNAP+0xda4),u32(SNAP+0xda8),u32(SNAP+0xdac)];
        if(cursor[2]>=u32(s.vm+0x44))return null;
        return {...s,stage,avgPanel,avgShape:a,
            id:[s.owner,s.thread,s.hyp,s.window,s.avg,s.vm,s.sub,stage,
                u32(s.avg+0xac),...cursor,...r.witness,...a.witness]};
    }

    function clock(s) {
        if(u8(s.sub+0x5d9)!==1)fail(); // settled (not TimeWin show/hide transition)
        const win=u32(s.sub+0xcc),sep=u32(s.sub+0xd8);
        const w=panel(win,s.avgPanel),c=panel(sep,win,true);
        clip(s.avgShape,w);clip(w,c);
        const ticks=u32(s.sub+0x5ec);
        if(ticks>=30||c.visible!==+(ticks<15))fail();
        return {id:[...w.witness,...c.witness],state:[ticks,c.visible]};
    }
    // A currently bound, positively enabled and already visible TimeWin
    // can be clipped during the documented normal diagonal show. This is
    // only a private retention witness, not observed motion or a guessed
    // transition-state enum. A later normal *settled* clock sample still
    // has to pass the complete existing update relation.
    function clockEnvelope(ctx) {
        const s=scope(ctx);
        if(!s||flag(0x5e13d4)!==0||flag(0x5e13d7)!==1)return null;
        const win=u32(s.sub+0xcc),sep=u32(s.sub+0xd8);
        const w=panel(win,s.avgPanel,true),c=panel(sep,win,true);
        const [x,y,ww,wh]=w.geom,[sx,sy,sw,sh]=c.geom;
        const settled=u8(s.sub+0x5d9)===1;
        if(!w.visible||ww>640||wh>480||sx<0||sy<0||sx+sw>ww||sy+sh>wh
            ||(settled?(x!==640-ww||y!==0):(x<=640-ww||x>640||y>=0||y< -wh)))return null;
        return {id:[...s.id,...w.witness.slice(0,-4),ww,wh,...c.witness],position:[x,y],settled};
    }
    function stagePanel(s) {
        // Stage owns only its weather/actors. Require its current type
        // before any dependent field read, not before the independent
        // SubWin clock delivery of the same stable AVG owner.
        if(!typed(s.stage,STAGE,0x8b8)||u8(0x5fd114)!==0||u8(s.stage+0xa1)!==1)fail();
        const p=panel(u32(s.stage+0x50),s.avgPanel);
        clip(s.avgShape,p);
        return p;
    }
    function descendant(node,parent) {
        const top=parent.witness[0],chain=[],seen=new Set([top]);
        for(let p=node;p!==top;) {
            if(chain.length>=4||seen.has(p)||!typed(p,PANEL,0x148))fail();
            seen.add(p);
            const q=u32(p+0x2c);
            chain.unshift(panel(p,q));
            p=q;
        }
        let x=0,y=0,l=0,t=0,r=parent.geom[2],b=parent.geom[3];
        for(const c of chain) {
            const [dx,dy,w,h]=c.geom;
            x+=dx;y+=dy;l=Math.max(l,x);t=Math.max(t,y);r=Math.min(r,x+w);b=Math.min(b,y+h);
        }
        if(r<=l||b<=t)fail();
        return chain.flatMap(c=>c.witness);
    }
    function painters(s,off,method,off2,method2,bank) {
        // Only bank-zero logical effects in the stable primary/secondary
        // renderer; retained bank-one data remains explicitly unverified.
        const p=stagePanel(s);
        if(u32(s.stage+bank)!==0)fail();
        const seen=new Set(),witness=[];
        for (const [o,code] of [[off,method],[off2,method2]]) {
            const node=u32(s.stage+o);
            if(!typed(node,PANEL,0x148)||seen.has(node))fail();
            seen.add(node);
            if(flag(node+0x24)!==1||!flag(node+0x25))continue;
            const chain=descendant(node,p);
            if(u32(node+0x140)!==code||u32(node+0x144)!==s.stage)fail();
            witness.push(...chain,code,s.stage);
        }
        if(!witness.length)fail();
        return p.witness.concat(witness);
    }
    function rain(s) {
        const id=painters(s,0x70,0x42e340,0x90,0x42e6b0,0x880),r=s.stage+0x1c4;
        if(flag(r)!==1||u32(r+0xc)!==5||!data(u32(r+8)))fail();
        const tick=u32(r+0x10);
        if(tick>=2)fail();
        return {id:id.concat(r,u32(r+8)),state:[tick]};
    }
    const slots=[[0x58,0x42d4a8,0x84,0x42e47c],[0x60,0x42d550,0x88,0x42e538],
        [0x5c,0x42d5f8,0x8c,0x42e5f4]];
    function actor(s,slot,eye) {
        const id=painters(s,...slots[slot],0x884+slot*4),r=s.stage+0x61c+slot*0x44;
        const start=eye?0xc:0x28,counter=eye?0x20:0x3c,frame=eye?0x24:0x40;
        const x=u32(r+start)|0,body=u32(r+4),color=u32(r+start+8),alpha=u32(r+start+12);
        const mode=flag(r+start+16),ticks=u32(r+counter),f=u32(r+frame);
        // Only pointer presence and the actual painter's independent gate;
        // never read image payloads, coordinates inside images or actor IDs.
        if(x<0||!data(body)||!data(color)||(mode&&!data(alpha))
            ||ticks>=(eye?4000:8)||f>2)fail();
        return {id:id.concat(r,body,x,u32(r+start+4),color,alpha,mode),state:[ticks,f]};
    }
    function sample(s) {
        return [guard(()=>clock(s)),guard(()=>rain(s)),...slots.flatMap((_,i)=>[
            guard(()=>actor(s,i,true)),guard(()=>actor(s,i,false))])];
    }
    function eyeStep(a,b) {
        let c=a[0],f=a[1],next=c-1,select=false;
        if(c===0)return b[0]>=1014&&b[0]<=1073&&b[1]===f;
        if(c===2000)return b[0]>=3014&&b[0]<=3073&&b[1]===f;
        if(c===1000)next=2090;
        else if(c===3000)next=90;
        else if((c>1000&&c<2000&&next<=1014)||(c>3000&&next<=3006))select=next%2===0;
        if(select)f=[0,1,2,1,0,1,2,1][Math.floor((next%1000)/2)];
        return b[0]===next&&b[1]===f;
    }
    function featherStep(a,b) {
        const n=(a[0]+1)%8;
        return b[0]===n&&b[1]===(n%2?a[1]:[0,1,2,1][n/2]);
    }
    function projection(a,b,c,ticks) {
        return a.map((v,i)=>{
            if(!v||!b[i]||!c[i]||!same(v.id,b[i].id)||!same(b[i],c[i]))return {status:'unverified'};
            const [x,y]=[v.state,b[i].state];
            const ok=i===0?y[0]===(x[0]+ticks)%30&&y[1]===+(y[0]<15):
                i===1?y[0]===(x[0]+ticks>=2?0:x[0]+ticks):i%2===0?eyeStep(x,y):featherStep(x,y);
            if(!ok)return {status:'unverified'};
            return {status:'observed',before:x,after:y,...(i===1?{regenerated:x[0]+ticks>=2}:{})};
        });
    }
    function beginPump(ctx) {
        if(generation===Number.MAX_SAFE_INTEGER){pending=null;return null;}
        const ordinal=++generation; // reserve even unknown/aborted pump entries
        if(pending){pending=null;return null;}
        const s=pinned&&guard(()=>scope(ctx));
        if(!s)return null;
        const token=Object.freeze({});
        pending={token,root:s.id,generation:ordinal};
        return token;
    }
    function enterUpdate(token,ctx) {
        if(!pending||pending.token!==token)return false;
        const s=guard(()=>scope(ctx)),t=ctx.elapsedTicks;
        if(pending.before||!s||!same(s.id,pending.root)||ctx.receiver!==s.avg||ctx.caller!==0x41b6ab
            ||!Number.isInteger(t)||t<=0||t>1000000){pending=null;return false;}
        pending.ticks=t;pending.before=sample(s);
        return true;
    }
    function leaveUpdate(token,ctx) {
        if(!pending||pending.token!==token)return false;
        const s=guard(()=>scope(ctx));
        if(!pending.before||pending.after||!s||!same(s.id,pending.root)){pending=null;return false;}
        pending.after=sample(s);return true;
    }
    // Same exact completed AVG update, still in its owning pump. The
    // supplied frame observer must independently attest actual paint.
    function paintScope(token,ctx) {
        if (!pending || pending.token!==token || !pending.after) return null;
        const s=scope(ctx),before=pending.before[0],after=pending.after[0],current=s&&clock(s);
        if (!s || !same(s.id,pending.root) || !before || !after || !current
            || !same(before.id,after.id) || !same(after,current)
            || after.state[0] !== (before.state[0]+pending.ticks)%30) return null;
        const win=u32(s.sub+0xcc),sep=u32(s.sub+0xd8),w=panel(win,s.avgPanel),c=panel(sep,win,true);
        const [wx,wy,ww,wh]=w.geom,[sx,sy,sw,sh]=c.geom;
        const roi=[wx+sx,wy+sy,sw,sh],backing=u32(sep+0x5c);
        if (sx<0 || sy<0 || sx+sw>ww || sy+sh>wh || roi[0]<0 || roi[1]<0
            || roi[0]+sw>640 || roi[1]+sh>480 || sw>64 || sh>64
            || u32(sep+0x140)!==0 || u32(sep+0x34)!==u32(sep+0x38)
            || !data(backing,0x50) || u8(backing+0x34)!==1
            || u32(backing+0x38)<sw || u32(backing+0x3c)<sh) return null;
        return {id:[...s.id,...current.id,backing,...roi],root:u32(s.hyp+0x4d8),panel:sep,
            roi,visible:!!current.state[1],phase:current.state[0]};
    }

    function closePump(token,ctx) {
        if(!pending||pending.token!==token)return null;
        const p=pending;pending=null;
        const s=guard(()=>scope(ctx));
        if(!p.after||!s||!same(s.id,p.root))return null;
        const v=projection(p.before,p.after,sample(s),p.ticks);
        // Every delivered occurrence is bound to a NEW closed pump, even
        // if all values repeat. No pointer, script cursor or asset identity
        // escapes. Pixel/timing coverage is explicitly not established.
        return {event:'hy.motion.update',generation:p.generation,elapsed_ticks:p.ticks,
            clock:v[0],rain:v[1],actors:slots.map((_,i)=>({slot:i,eye:v[2+i*2],feather:v[3+i*2]})),
            paint:'unverified'};
    }
    return {codeMatches:()=>pinned,beginPump,enterUpdate,leaveUpdate,closePump,paintScope:(token,ctx)=>guard(()=>paintScope(token,ctx)),
        clockEnvelope:ctx=>guard(()=>clockEnvelope(ctx)),
        invalidate:()=>{pending=null;}};
}

// Process-local scalar paint witness. The existing final-canvas observer
// owns the draw/copy/last-unlock/final handoff; only the exact ordinary
// composition and selected TimeSep panel's own recursive renderer are new
// boundaries here. No raw dynamic ROI ever leaves this script.
function hySrClockPaint(m,scopeFor,acceptFrame,composeOwner) {
    const {u8,u32,data}=m;
    const COMPOSE=0x4db194, PANEL_DRAW=0x4da13c;
    let draw=null,compose=null,ready=false,read=null;
    const reg=(i,name)=>i.context[name].toUInt32(), ret=i=>i.returnAddress.toUInt32();
    const same=(a,b)=>!!a&&!!b&&a.length===b.length&&a.every((v,i)=>v===b[i]);
    const sameBytes=(a,b)=>{
        if(!a||!b||a.format!==b.format||a.bytes.byteLength!==b.bytes.byteLength)return false;
        const x=new Uint8Array(a.bytes),y=new Uint8Array(b.bytes);
        return x.every((v,i)=>v===y[i]);
    };
    const call=(r,callee)=>u8(r-5)===0xe8&&(u32(r-4)|0)===callee-r;
    const clear=()=>{draw=compose=null;};
    const guard=f=>function(rv) {
        if(!ready)return;
        try {f.call(this,rv);} catch (_) {if(draw)draw.bad=true;}
    };
    function current(p) {
        const s=p&&scopeFor(p.owner);
        return !!s&&same(s.id,p.scope.id)&&s.visible===p.scope.visible&&s.phase===p.scope.phase
            &&s.panel===p.scope.panel&&s.root===p.scope.root;
    }
    function drawEnter(owner) {
        clear();
        if(!ready)return;
        const s=scopeFor(owner);
        if(s) draw={owner,scope:{...s,id:[...s.id],roi:[...s.roi]},bad:false,started:false,finished:false,
            panel:null,composed:null};
    }
    function composeEnter() {
        const p=draw;
        if(!p||ret(this)!==0x41a223)return;
        const {form,fp,thread}=p.owner,scratch=u32(form+0x31c);
        if(!current(p)||p.bad||p.started||compose||this.threadId!==thread||reg(this,'ebp')!==fp
            ||u32(fp-0x98)!==form||u32(fp-0xa4)!==scratch||reg(this,'eax')!==p.scope.root
            ||reg(this,'edx')!==scratch||!data(scratch,0x50)||u8(scratch+0x34)!==1
            ||u8(scratch+0x42)===1||u8(scratch+0x43)!==1||u32(scratch+0x44)<1
            ||u32(scratch+0x38)!==640||u32(scratch+0x3c)!==480){p.bad=true;return;}
        p.started=true;
        this.proof=compose={p,scratch,layer:null};
    }
    function panelEnter() {
        const c=compose,p=c?.p;
        if(!c||![0x4db118,0x4db50c].includes(ret(this))||reg(this,'eax')!==p.scope.panel)return;
        if(p.bad||!current(p)||this.threadId!==p.owner.thread||reg(this,'edx')!==c.scratch
            ||c.layer||p.panel){p.bad=true;return;}
        const before=read(c.scratch,p.scope.roi);
        if(!before){p.bad=true;return;}
        this.layer=c.layer={c,before};
    }
    function panelLeave() {
        const layer=this.layer,c=layer?.c,p=c?.p;
        if(!layer||compose!==c||draw!==p)return;
        if(p.bad||c.layer!==layer||!current(p)||this.threadId!==p.owner.thread){p.bad=true;return;}
        const after=read(c.scratch,p.scope.roi);
        if(!after){p.bad=true;return;}
        p.panel={before:layer.before,after};
        c.layer=null;
    }
    function composeLeave(rv) {
        const c=this.proof,p=c?.p;
        if(!c||c!==compose||p!==draw)return;
        compose=null;
        if(p.bad||c.layer||!current(p)||this.threadId!==p.owner.thread||(rv.toUInt32()&255)!==1){p.bad=true;return;}
        const final=read(c.scratch,p.scope.roi);
        if(!final){p.bad=true;return;}
        if(p.scope.visible) {
            // An actual visible panel changed its own ROI, and the rest of
            // composition did not occlude that exact result.
            if(!p.panel||sameBytes(p.panel.before,p.panel.after)||!sameBytes(p.panel.after,final)){p.bad=true;return;}
        } else if(p.panel&&(!sameBytes(p.panel.before,p.panel.after)||!sameBytes(p.panel.after,final))){
            p.bad=true;return;
        }
        p.composed=final;p.finished=true;
    }
    function region(owner) {
        const p=draw;
        return p&&p.owner===owner&&p.finished&&!p.bad&&!compose&&current(p)?p.scope.roi:null;
    }
    function handoff(owner,scratch,rects,crop) {
        const p=draw;
        if(!p||p.owner!==owner||!p.finished||p.bad||compose||!current(p)||scratch!==u32(owner.form+0x31c)
            ||!sameBytes(p.composed,crop))return null;  // no later cursor/overlay mutation
        const [x,y,w,h]=p.scope.roi;
        if(!hySrDirtyUnionCovers(rects,[x,y,x+w,y+h]))return null;
        acceptFrame(p.scope,{id:p.scope.id,visible:p.scope.visible,before:p.scope.visible?p.panel.before:null,final:crop});
        p.finished=false;return null;
    }
    function drawLeave(owner){if(draw?.owner===owner)clear();}
    function disable(){ready=false;read=null;clear();}
    function install(readScratch) {
        const listeners=[];
        try {
            if(typeof readScratch!=='function'||!composeOwner?.verify()
                ||!call(0x41a223,COMPOSE)||!call(0x4db118,PANEL_DRAW)||!call(0x4db50c,PANEL_DRAW))return [];
            for(const [at,enter,leave] of [[COMPOSE,composeEnter,composeLeave],[PANEL_DRAW,panelEnter,panelLeave]]) {
                const h=at===COMPOSE
                    ? composeOwner.subscribe('clock',guard(enter),guard(leave),()=>{if(draw)draw.bad=true;},()=>ready&&!!draw)
                    : Interceptor.attach(ptr(at),{onEnter:guard(enter),onLeave:guard(leave)});
                if(!h)throw new Error();listeners.push(h);
            }
            read=readScratch;ready=true;return listeners;
        } catch (_) {
            disable();for(const h of listeners){try{h.detach();}catch (_){}}
            return [];
        }
    }
    return {install,ready:()=>ready,disable,drawEnter,drawLeave,region,handoff};
}

// The original's visible paint has to change the underlay, and the
// independently composed opposite hidden frame must restore exactly that
// underlay. If it does not, background/occlusion is unknown, not missing.
function hySrClockPaintPair(first,current) {
    if(!first||!current||!Number.isSafeInteger(first.generation)||!Number.isSafeInteger(current.generation)
        ||current.generation<=first.generation||first.visible===current.visible
        ||first.id.length!==current.id.length||!first.id.every((v,i)=>v===current.id[i]))return 'unverified';
    const shown=first.visible?first:current,hidden=first.visible?current:first;
    const same=(a,b)=>{
        if(!a||!b||a.format!==b.format||a.bytes.byteLength!==b.bytes.byteLength)return false;
        const x=new Uint8Array(a.bytes),y=new Uint8Array(b.bytes);
        return x.every((v,i)=>v===y[i]);
    };
    return same(shown.before,hidden.final)&&!same(shown.before,shown.final)?'changed':'unverified';
}
