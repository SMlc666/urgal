'use strict';

// Independent inline-profile primitives. Read-only. Inputs are private
// samples of the existing owned pump and dispatcher, not remote requests.
// See HY_STORY_WAIT_WIRE.md for the pinned source ABI and qualifications.
function hySrStoryWaitProfile(m) {
    const {u8,u32} = m;
    const SNAP = 0x5dfff4, PANEL = 0x5c9d20, BUTTON = 0x5c9e94;
    const data = (p,n) => Number.isInteger(p) && p % 4 === 0 && p >= 0x10000
        && p <= 0x80000000 - n && (p + n <= 0x400000 || p >= 0x651000);
    const typed = (p,type,n) => data(p,n) && u32(p) === type;
    const same = (a,b) => a.length === b.length && a.every((v,i) => v === b[i]);
    const cursor = () => [u32(SNAP+0xda4),u32(SNAP+0xda8),u32(SNAP+0xdac)];
    const running = () => u8(SNAP+0xdb0) === 0 && u8(SNAP+0xdb1) === 0;
    const flag = p => { const v = u8(p); if (v !== 0 && v !== 1) throw Error('unknown_flag'); return v; };
    const active = p => flag(p+0x24) === 1 && flag(p+0x25) === 1;
    const fail = () => { throw Error('unknown_story_binding'); };

    function scope(ctx) {
        const {owner,hyp,thread,pumpCaller} = ctx, avg = u32(0x587ab8);
        if (pumpCaller !== 0x41f123 || !typed(owner,0x584824,0x3c)
            || !typed(hyp,0x58369c,0x508) || !typed(avg,0x588204,0xb8)
            || u32(0x5dc744) !== 0x583954 || u32(0x583954) !== owner
            || u32(0x5dc740) !== 0x58155c || u32(0x58155c) !== hyp
            || u32(0x5dc74c) !== 0x587ab8 || !Number.isInteger(thread) || thread <= 0 || u32(owner+8) !== thread
            || u8(owner+0xc) !== 0 || u8(owner+0x34) !== 0
            || u32(hyp+0x480) !== 0x4359b8 || u32(hyp+0x484) !== avg
            || u8(avg+0x54) !== 1 || u8(avg+0x78) !== 1 || u32(avg+0x88) !== 0) return null;
        const vm = u32(avg+0x68), sub = u32(avg+0x74), window = u32(hyp+0x14c);
        if (!data(vm,0x6c) || !typed(sub,0x5875ec,0x738) || !window
            || ![2,4].includes(u8(hyp+0x2d8))) return null;
        return {owner,hyp,thread,avg,vm,sub,window};
    }
    function members(parent, child, front, witness) {
        const begin = u32(parent+0x34), end = u32(parent+0x38), span = end-begin;
        if (span < 4 || span > 256 || span%4 || !data(begin,span)) fail();
        const seen = new Set(); let activeFront = 0;
        witness.push(begin,end);
        for (let p=end-4; p>=begin; p-=4) {
            const node = u32(p);
            if (!data(node,0x30) || node === parent || seen.has(node) || u32(node+0x2c) !== parent) fail();
            seen.add(node);
            const visible = active(node);
            witness.push(node,visible);
            if (!activeFront && visible) activeFront=node;
        }
        if (!seen.has(child) || (front && child !== activeFront)) fail();
    }
    function read(ctx, down=false, inMove=false) {
        const s = scope(ctx);
        if (!s) return null;
        const {avg,vm,sub,hyp} = s, site = cursor();
        if (u8(avg+0x55) !== 3 || u8(SNAP) !== 1 || !running() || u8(vm+0x64) !== 1
            || site[0] > 0x7fffffff || site[2] >= u32(vm+0x44) || u32(vm+0x20) > 0x7fffffff
            || [0x81,0x82,0x83,0x84].some(off => u8(avg+off) !== 0) || u8(0x5e13d9) !== 0
            || (!down && !inMove && u32(hyp+0x388) !== 0)) return null;
        const novel = flag(0x5e13d4) === 1;
        const root=u32(hyp+0x4d8), avgPanel=u32(avg+0x50), panel=u32(sub+(novel?0xa8:0x78));
        const text=u32(sub+(novel?0xac:0x58)), marker=u32(sub+(novel?0xfc:0x5c));
        const back=novel ? 0 : u32(sub+0x50), chain=[root,avgPanel,panel,...(novel?[]:[back]),text];
        const mesh=novel ? 0x4323bc : 0x431b54, notify=novel ? 0x437798 : 0x4377e8;
        const notifySlot=novel ? 0x5b8 : 0x208, markerRequest=novel ? 0x5a4 : 0x1f8;
        if (u8(sub+(novel?0x238:0x108)) !== 1 || u32(sub+markerRequest) !== 1
            || new Set([...chain,marker]).size !== chain.length+1 || !typed(marker,BUTTON,0x170) || !active(marker)
            || !typed(panel,PANEL,0x148) || !flag(panel+0x27) || u32(panel+0xe0)!==mesh || u32(panel+0xe4)!==sub
            || u32(sub+notifySlot)!==notify || u32(sub+notifySlot+4)!==avg) return null;
        const witness=[s.owner,hyp,s.thread,s.window,avg,vm,sub,...site,novel,marker,mesh,notify];
        let x=0,y=0,l=0,t=0,r=640,b=480;
        for (let i=0; i<chain.length; i++) {
            const p=chain[i];
            if (!typed(p,PANEL,0x148) || !active(p) || u32(p+0x2c)!==(chain[i-1]||0)
                || (!down && u32(p+0x54)!==0)) return null;
            if (i) members(chain[i-1],p,i===1,witness);
            const [dx,dy,w,h]=[0x68,0x6c,0x70,0x74].map(off=>u32(p+off)|0);
            if (Math.abs(dx)>4096 || Math.abs(dy)>4096 || w<=0 || h<=0 || w>4096 || h>4096
                || (!i && (dx || dy || w!==640 || h!==480))) return null;
            witness.push(p,dx,dy,w,h,flag(p+0x27),flag(p+0x28));
            x+=dx; y+=dy; l=Math.max(l,x); t=Math.max(t,y); r=Math.min(r,x+w); b=Math.min(b,y+h);
        }
        if (r<=l || b<=t || u32(marker+0x2c)!==(novel?panel:avgPanel)) return null;
        members(novel?panel:avgPanel,marker,false,witness);
        return {...s, site, novel, panel, marker, markerRequest, witness,
            point:[Math.floor((l+r)/2),Math.floor((t+b)/2)]}; // candidate, not a proven hit
    }
    const guard = fn => (...args) => { try { return fn(...args); } catch (_) { return null; } };
    function codeMatches() {
        // Short exact-build landmarks from the reviewed stock PE: no new
        // user-supplied addresses and no method calls into the game.
        const pins = [
            [0x436acc,'538bd88b4374'], [0x436a37,'e890000000'],
            [0x4377e8,'8b90880000004a7f05e8cef1ffffc3'],
            [0x437798,'8b90880000004a7f05e81ef2ffffc3'],
            [0x431b6e,'ff9308020000'], [0x4323d6,'ff93b8050000'],
            [0x4d4c19,'ff93e0000000'], [0x4d87e0,'ff5348'],
            [0x416d89,'e87a160c00'], [0x424a68,'e8a7000000'],
            [0x424b14,'558bec83c4d0535657'], [0x424c3d,'8b53688915a00d5e00']
        ];
        return pins.every(([p,hex]) => hex.match(/../g).every((b,i) => u8(p+i)===parseInt(b,16)));
    }
    function sealWait(begin,ctx) {
        const end=read(ctx);
        return end && same(begin.witness,end.witness) ? end : null;
    }
    const sameOwner = (a,b) => b && ['owner','hyp','thread','avg','vm','sub','window'].every(k=>a[k]===b[k]);
    // The optional callback reports the first existing failed predicate
    // only. It does not expose any field values or change the null result.
    const refused = (why,gate) => { if (typeof why==='function') why(gate); return null; };
    function releaseEntry(before,ctx,why,leafReturn=null) {
        const s=read(ctx,true), sp=ctx.esp;
        if (!s) return refused(why,'release_entry_wait');
        if (!same(s.witness,before.witness)) return refused(why,'release_entry_witness');
        if (ctx.receiver!==s.avg || ctx.caller!==0x436a3c) return refused(why,'release_entry_receiver');
        if (!data(sp,56) || u32(sp+4)!==s.sub || u32(sp+8)!==(s.novel?0x4377a6:0x4377f6)
            || u32(sp+12)!==(s.novel?0x4323dc:0x431b74) || u32(sp+16)!==s.panel
            || u32(sp+24)!==0x4d4c1f) return refused(why,'release_entry_stack');
        // If the existing slider Down observer also wraps this ordinary
        // panel method, Gum replaces its raw return slot after onEnter.
        // Only that same live entry's original caller, sender and exact
        // slot address can substitute for the raw caller (never its
        // current trampoline value). Its normal return is required at
        // the outer pump close by the private catalog proof.
        if (leafReturn ? leafReturn.esp!==sp+52 || leafReturn.caller!==0x4d87e3
            || leafReturn.sender!==s.panel || leafReturn.thread!==s.thread
            : u32(sp+52)!==0x4d87e3) return refused(why,'release_entry_stack');
        if (u8(s.panel+0x51)!==1) return refused(why,'release_entry_pressed');
        return {before, sample:s};
    }
    function releaseExit(entry,ctx,why) {
        const s=scope(ctx), old=entry.sample;
        // The mode-3 confirm consumes the current wait directly. Its marker
        // is cleared before it returns, but next-PC is still the old barrier.
        if (!sameOwner(old,s)) return refused(why,'release_exit_owner');
        if (![1,2,4].includes(u8(s.avg+0x55)) || u8(SNAP)!==1 || !running())
            return refused(why,'release_exit_mode');
        if (!same(cursor(),old.site)) return refused(why,'release_exit_cursor');
        if (!typed(old.marker,BUTTON,0x170) || u32(s.sub+old.markerRequest)!==0 || u8(old.marker+0x25)!==0)
            return refused(why,'release_exit_marker');
        return {entry, status:'native_advance_observed', host_attributed:false, successor:'unobserved'};
    }
    function firstDispatch(release,ctx,ordinal,why) {
        const old=release.entry.sample, s=scope(ctx);
        // Called by the existing dispatch-one onEnter, BEFORE it filters
        // out nonbarrier opcodes. Only the first such call may be supplied.
        if (!sameOwner(old,s) || ctx.receiver!==s.vm || ctx.caller!==0x424a6d)
            return refused(why,'first_dispatch_owner');
        if (u8(s.avg+0x55)!==1 || u8(SNAP)!==0 || u8(s.vm+0x64)!==0 || !running())
            return refused(why,'first_dispatch_mode');
        if (!same(cursor(),old.site)) return refused(why,'first_dispatch_cursor');
        if (!Number.isSafeInteger(ordinal) || ordinal<=0) return refused(why,'first_dispatch_ordinal');
        return {release, ordinal};
    }
    function successor(first,closedBarrier,pumpEntry,ctx,why) {
        // A fresh closed pump, after the existing typed dispatch-one normal
        // return. Read only metadata; a fresh WAIT need not contain dialogue.
        const s=sealWait(pumpEntry,ctx), old=first.release.entry.sample, f=closedBarrier.fields;
        if (!sameOwner(old,s)) return refused(why,'next_wait_changed');
        if (closedBarrier.first!==first || closedBarrier.event!=='hy.vm.dispatch'
            || !Number.isSafeInteger(closedBarrier.ordinal)
            || closedBarrier.ordinal<first.ordinal || !f || f.after_kind!==1 || f.after_halted!==false
            || f.after_pending!==false || f.avg_mode!==3 || f.yielded!==true)
            return refused(why,'next_wait_barrier');
        if (!same(s.site,[f.after_script,f.after_crc,f.after_pc])) return refused(why,'next_wait_cursor');
        return {action:'advance',state:{scene:'story_wait',selection:'none'},native_advance_observed:true,
            host_attributed:false,dialogue_emitted:'unverified'};
    }
    return {codeMatches:guard(codeMatches), readScope:guard(scope), readWait:guard(read),
        // Only the retained native hover or an exact later ordinary
        // root cleanup Up uses this private projection. Permit its
        // in-flight queue, not capture or WAIT changes. The enclosing
        // closed pump still uses readWait.
        readMoveWait:guard(ctx=>read(ctx,false,true)), sealWait:guard(sealWait), releaseEntry:guard(releaseEntry), releaseExit:guard(releaseExit),
        firstDispatch:guard(firstDispatch), successor:guard(successor)};
}
