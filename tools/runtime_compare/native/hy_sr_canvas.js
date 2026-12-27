// Opt-in Hy windowed software canvas, before DirectDraw presentation.
// Load alongside the owned SR.exe rhythm observer. Not a stand-alone RPC.
'use strict';
function hySrDirtyUnionCovers(rects, bounds) {
    if (!Array.isArray(rects) || !Array.isArray(bounds) || bounds.length!==4) return false;
    const [x,y,r,b]=bounds, ordered=rects.slice().sort((a,b)=>a[0]-b[0]);
    if (![x,y,r,b].every(Number.isInteger) || x<0 || y<0 || r>640 || b>480 || r<=x || b<=y) return false;
    for (let yy=y; yy<b; yy++) {
        let edge=x;
        for (const q of ordered) {
            if (q[0]>edge) break;
            if (q[1]<=yy && yy<q[3]) edge=Math.max(edge,q[2]);
            if (edge>=r) break;
        }
        if (edge<r) return false;
    }
    return true;
}

function hySrCanvas(nowUs, enabled, queue, installStage = () => {}, rowPaint = null, dynamicRegion = null) {
    const DRAW = 0x419eac, COPY = 0x4cd314, UNLOCK = 0x4abda8, HANDOFF = 0x4aea48;
    const COPY_RETURN = 0x41ab10, UNLOCK_RETURN = 0x41ab56, HANDOFF_RETURN = 0x41aca4;
    const FORMAT = {
        1: [2, 'rgb565le'], 2: [2, 'rgb555le'], 3: [2, 'rgb555le'],
        5: [3, 'bgr24'], 6: [4, 'bgrx32'], 7: [4, 'bgrx32']
    };
    const fixedRegion = [190,345,118,82];
    if (dynamicRegion!==null && (typeof dynamicRegion!=='function' || !rowPaint)) throw new Error('hy_canvas_region');
    function regionOk(region) {
        if (!Array.isArray(region) || region.length!==4 || !region.every(Number.isInteger)) return false;
        const [x,y,w,h]=region;
        return x>=0 && y>=0 && w>0 && h>0 && x+w<=640 && y+h<=480 && (dynamicRegion===null || w<=64 && h<=64);
    }
    const u8 = p => ptr(p).readU8(), u32 = p => ptr(p).readU32(), i32 = p => ptr(p).readS32();
    const reg = (c, name) => c[name].toUInt32();
    const block = (p, n) => p >= 0x10000 && p <= 0x80000000 - n
        && (p + n <= 0x400000 || p >= 0x651000);
    const heap = (p, n) => !(p & 3) && block(p, n);
    const same = (a, b) => a && b && a.every((part, i) => part === b[i]);
    const exact = (p, expected) => {
        const data = new Uint8Array(ptr(p).readByteArray(expected.length));
        return data.length === expected.length && data.every((value, index) => value === expected[index]);
    };
    const call = (ret, callee) => u8(ret - 5) === 0xe8 && i32(ret - 4) === callee - ret;

    let draw = null, batch = null, seq = 0;
    function drawEnter() {
        if (draw || this.returnAddress.toUInt32() !== 0x4168f4 || !enabled(this.threadId)) return;
        const form = reg(this.context, 'eax'), fp = reg(this.context, 'esp') - 4;
        if (!heap(form, 0x4e4) || !heap(fp - 0x184, 0x18c) || u8(0x57dd6b) !== 1
            || u32(0x5dc740) !== 0x58155c || u32(0x58155c) !== form || u32(form) !== 0x58369c)
            return;
        this.draw = draw = {thread: this.threadId, form, fp};
        if (rowPaint) rowPaint.drawEnter(draw);
    }
    function drawLeave() {
        if (this.draw && this.draw === draw) {
            if (rowPaint) rowPaint.drawLeave(draw);
            draw = null; batch = null;
        }
    }
    function role(invocation) {
        if (!draw || invocation.threadId !== draw.thread) return null;
        const {form, fp} = draw;
        if (reg(invocation.context, 'ebp') !== fp || u32(fp - 0x98) !== form) return null;
        const driver = u32(form + 0x4d0), scratch = u32(form + 0x31c);
        if (!heap(driver, 0x98) || u32(driver) !== 0x5c23fc || u32(driver + 0x24) !== form
            || u8(driver + 0x48) !== 1 || u8(driver + 0x33) !== 1 || u8(driver + 0x6c) !== 0) return null;
        const target = u32(driver + 0x5c);
        if (target === scratch || target !== u32(driver + 0x58) || !heap(target, 0x98)
            || !heap(scratch, 0x50) || u32(target) !== 0x5c2480
            || u8(target + 0x34) !== 1 || !u32(target + 0x7c)
            || u32(target + 0x38) !== 640 || u32(target + 0x3c) !== 480
            || u32(scratch + 0x38) !== 640 || u32(scratch + 0x3c) !== 480) return null;
        return [invocation.threadId, fp, driver, target, scratch];
    }
    function locked(target) {
        return u8(target + 0x43) === 1 && u32(target + 0x44) === 1;
    }
    function pixels(target, region=fixedRegion, scratch=false) {
        if (!regionOk(region)) return null;
        const depth=u32(target+0x44);
        if (!scratch ? !locked(target) : u8(target+0x43)!==1 || depth<1 || depth>32) return null;
        const [x,y,w,h]=region;
        const [bpp, format] = FORMAT[u8(target + 0x41)] || [];
        const data = u32(target + 0x48), pitch = i32(target + 0x4c);
        if (!bpp || u8(target + 0x40) !== bpp || pitch < 640 * bpp || pitch > 16384
            || !block(data, pitch * 479 + 640 * bpp)) return null;
        const result = new Uint8Array(w * h * bpp);
        for (let row = 0; row < h; row++) {
            const bytes = ptr(data + (y + row) * pitch + x * bpp).readByteArray(w * bpp);
            if (bytes === null || bytes.byteLength !== w * bpp) return null;
            result.set(new Uint8Array(bytes), row * w * bpp);
        }
        if (u8(target+0x43)!==1 || u32(target+0x44)!==depth || u32(target + 0x48) !== data
            || i32(target + 0x4c) !== pitch || FORMAT[u8(target+0x41)]?.[1]!==format
            || u8(target+0x40)!==bpp) return null;
        return {format, bytes: result.buffer};
    }
    // Read only the current caller's copy, not every use of the shared blitter.
    function copyEnter() {
        if (this.returnAddress.toUInt32() !== COPY_RETURN) return;
        const visit = role(this);
        if (!visit) return;
        const [, fp, , target, scratch] = visit, c = this.context, index = reg(c, 'ebx');
        const start = u32(fp - 0x1c), end = u32(fp - 0x18), count = (end - start) / 16;
        if (!Number.isInteger(count) || count < 1 || count > 128 || !heap(start, count * 16)) return;
        if (index === 0) {
            batch = {visit, count, n: 0, valid: batch === null};
            if (rowPaint) batch.rects = [];
        }
        if (!batch || !same(visit, batch.visit)) return;
        const left = i32(fp - 0x184), top = i32(fp - 0x180);
        const right = i32(fp - 0x17c), bottom = i32(fp - 0x178), bp = reg(c, 'esp');
        if (!heap(bp, 24) || !locked(target) || index !== batch.n || count !== batch.count
            || left < 0 || top < 0 || right > 640 || bottom > 480 || right <= left || bottom <= top
            || reg(c, 'eax') !== target || reg(c, 'edx') !== left || reg(c, 'ecx') !== top
            || i32(bp + 4) !== bottom - top || i32(bp + 8) !== right - left
            || i32(bp + 12) !== top || i32(bp + 16) !== left || u32(bp + 20) !== scratch) {
            batch.valid = false;
            return;
        }
        this.batch = batch;
        if (rowPaint) this.rect = [left,top,right,bottom];
    }
    function copyLeave(retval) {
        if (!this.batch || this.batch !== batch) return;
        batch.n++;
        if ((retval.toUInt32() & 255) !== 1) batch.valid = false;
        else if (rowPaint) batch.rects.push(this.rect);
    }
    function unlockEnter() {
        if (this.returnAddress.toUInt32() !== UNLOCK_RETURN) return;
        const visit = role(this);
        if (!same(visit, batch?.visit) || !batch.valid || batch.count !== batch.n) return;
        const [, , , target] = visit;
        if (reg(this.context, 'eax') !== target) { batch.valid = false; return; }
        this.batch = batch;
        if (dynamicRegion===null) batch.crop=pixels(target);
        else {
            const region=dynamicRegion(draw);
            if (regionOk(region)) {
                const [x,y,w,h]=region;
                // Dynamic witnesses require a new successful dirty-copy
                // union covering the entire ROI. A retained pixel read
                // cannot qualify the actual update's paint.
                if (hySrDirtyUnionCovers(batch.rects,[x,y,x+w,y+h])) batch.crop=pixels(target,region);
            }
        }
    }
    function unlockLeave(retval) {
        if (this.batch && this.batch === batch)
            batch.unlocked = (retval.toUInt32() & 255) === 1;
    }
    function handoffEnter() {
        if (this.returnAddress.toUInt32() !== HANDOFF_RETURN) return;
        const prior = batch;
        batch = null; // Never credit the old color buffer to a later handoff.
        if (!draw || draw.thread !== this.threadId || draw.fp !== reg(this.context, 'ebp')) return;
        const visit = role(this), target = visit?.[3], t_us = nowUs();
        const crop = target && reg(this.context, 'eax') === visit[2]
            && same(visit, prior?.visit) && prior.valid && prior.unlocked
            && u8(target + 0x43) === 0 && u32(target + 0x44) === 0 ? prior.crop : null;
        const record = {kind: 'frame', seq: seq++, t_us};
        if (rowPaint && crop) {
            const witness = rowPaint.handoff(draw, visit[4], prior.rects, crop);
            if (witness && dynamicRegion===null) record.row_paint = witness;
        }
        // Dynamic paint evidence is process-local only. Existing rhythm
        // fixed-crop transport remains unchanged.
        queue(record, dynamicRegion===null ? crop || null : null, this.threadId);
    }
    const guard = f => function(arg) {
        try { f.call(this, arg); } catch (_) { batch = null; }
    };
    return () => {
        installStage('canvas_draw_site');
        if (!exact(DRAW, [0x55,0x8b,0xec,0x81,0xc4,0x4c,0xfd,0xff,0xff])
            || !call(0x4168f4, DRAW)) throw new Error('hy_canvas_site');
        installStage('canvas_copy_site');
        if (!exact(COPY, [0x55,0x8b,0xec,0x83,0xc4,0xb8,0x53,0x56,0x57])
            || !call(COPY_RETURN, COPY)) throw new Error('hy_canvas_site');
        installStage('canvas_unlock_site');
        if (!exact(UNLOCK, [0x53,0x8b,0xd8,0x8a,0x43,0x34,0x84,0xc0])
            || !exact(UNLOCK_RETURN - 3, [0xff,0x52,0x4c])
            || u32(0x5c2480 + 0x48) !== 0x4abc88 || u32(0x5c2480 + 0x4c) !== UNLOCK)
            throw new Error('hy_canvas_site');
        installStage('canvas_handoff_site');
        if (!exact(HANDOFF, [0x55,0x8b,0xec,0x83,0xc4,0xcc,0x53,0x56])
            || !call(HANDOFF_RETURN, HANDOFF)) throw new Error('hy_canvas_site');
        installStage('canvas_attach');
        const result = [];
        try {
            for (const [address, onEnter, onLeave] of [
                [DRAW, drawEnter, drawLeave], [COPY, copyEnter, copyLeave],
                [UNLOCK, unlockEnter, unlockLeave], [HANDOFF, handoffEnter]
            ]) {
                const callbacks = {onEnter: guard(onEnter)};
                if (onLeave) callbacks.onLeave = guard(onLeave);
                const listener=Interceptor.attach(ptr(address), callbacks);
                if (!listener) throw new Error('hy_canvas_attach');
                result.push(listener);
            }
            // Optional row witness: a refused site never changes the old canvas lane.
            if (rowPaint) result.push(...rowPaint.install((target,region)=>pixels(target,region,true)));
            return result;
        } catch (error) {
            for (const listener of result) {try{listener.detach();}catch(_){}}
            throw error;
        }
    };
}

// Optional row identity observation inside the existing owned rhythm/canvas scope.
// Instruction hooks are the exact count-clear MOV / pre-INC in the pinned PE.
// 441798 is ALSO a capacity-skip target; no hook there can prove a slot commit.
function hySrRowPaint(scopeFor, sameLive) {
    const CLEAR = 0x441661, COMMIT = 0x441792, COMPOSE = 0x4db194;
    const STAFF = 0x43f17c, STEM = 0x4ccb54, LETTER = 0x4cc9a8;
    const BASE_Y = [86,75,65,54,66,55,45,34,54,66];
    const SPRITE = [0,1,2,3,8,7,6,5,3,8];
    const ROI = [190,345,308,427], SHEET = [9,0,486,180];
    const u8 = p => ptr(p).readU8(), u32 = p => ptr(p).readU32(), s32 = p => ptr(p).readS32();
    const reg = (c, n) => c[n].toUInt32();
    const integer = (n, lo, hi) => Number.isInteger(n) && lo <= n && n <= hi;
    const heap = (p, n) => !(p & 3) && p >= 0x10000 && p <= 0x80000000 - n
        && (p + n <= 0x400000 || p >= 0x651000);
    const equal = (a, b) => a.length === b.length && a.every((v,i) => v === b[i]);
    const get = (p, n) => Array.from({length:n}, (_,i) => s32(p + 4*i));
    const intersects = (a,b) => a[0] < b[2] && b[0] < a[2] && a[1] < b[3] && b[1] < a[3];
    const contains = (a,b) => a[0] <= b[0] && a[1] <= b[1] && a[2] >= b[2] && a[3] >= b[3];
    const rect = (x,y,w,h) => [x,y,x+w,y+h];
    const extent = (a,b) => [Math.max(a[0],b[0]),Math.max(a[1],b[1]),Math.min(a[2],b[2]),Math.min(a[3],b[3])];
    const exact = (p, hex) => {
        const bytes = new Uint8Array(ptr(p).readByteArray(hex.length/2));
        return bytes.length === hex.length/2 && bytes.every((b,i) => b === parseInt(hex.slice(i*2,i*2+2),16));
    };
    const call = (ret,target) => u8(ret-5) === 0xe8 && s32(ret-4) === target-ret;
    const need = ok => { if (!ok) throw new Error(); };
    let ready = false, pending = null, sealed = null, painting = null, compose = null, staff = null;
    const reset = () => { pending = sealed = painting = compose = staff = null; };
    const guard = f => function(arg) { try { return f.call(this,arg); } catch (_) { reset(); } };
    function scope(invocation) {
        const s = scopeFor(invocation.threadId);
        if (!s) return null;
        const c = invocation.context;
        need(sameLive(s) && reg(c,'ebx') === s.unit && reg(c,'ebp') === s.ebp
            && heap(s.chart,s.count*28) && integer(s.count,2,65536)
            && integer(s.ordinal,0,63) && s32(s.ebp-0x2c) === s.ticks);
        return s;
    }
    function clear() {
        const s = scope(this);
        if (!s) return;
        need(!pending && integer(s32(s.unit+0x1c00),0,256)
            && reg(this.context,'edi') === s.unit+0xc00 && reg(this.context,'ecx') === 0);
        pending = {s, rows:[]};
    }
    function commit() {
        const s = scope(this);
        if (!s) return;
        need(pending && pending.s.token === s.token);
        const c = this.context, rows = pending.rows, n = s32(s.unit+0x1c00);
        const i = s32(s.ebp-0x3c), row = s.chart+28*i, slot = s.unit+0xc00+16*n;
        need(n === rows.length && integer(n,0,255) && integer(i,0,s.count-1)
            && (!n || i > rows[n-1].i) && reg(c,'esi') === row && reg(c,'edi') === slot+16);
        const values = get(slot,4), [x,y,sprite,lane] = values;
        const state = s32(row+0x18), laneSlot = lane%10, tick = u32(s.ebp-0x30);
        need(integer(lane,0,29) && lane === s32(row+0xc) && s32(row+8) >= 0
            && integer(state,0,5) && u32(s.ebp-0x38) === Math.floor(tick/441)
            && integer(x,-17,485) && x === Math.floor(u32(row)/441)-Math.floor(tick/441)+84
            && y === BASE_Y[laneSlot]+Math.max(0,state-1)*4
            && sprite === (u8(row+0x14) ? (SPRITE[laneSlot] < 5 ? 4 : 9) : SPRITE[laneSlot]));
        rows.push({i,slot,state,values});
    }
    const slotsMatch = p => sameLive(p.s) && s32(p.s.unit+0x1c00) === p.rows.length
        && p.rows.every(r => equal(r.values,get(r.slot,4)));
    function finish(s, after) {
        const p = pending;
        pending = sealed = null;
        if (!ready || !p || !s || p.s.token !== s.token) return;
        try {
            need(slotsMatch(p));
            const target = p.rows.find(r => r.i === s.index);
            if (!target) return;
            const before = s.ordinal === 0 ? 5 : s.before;
            need(target.state === before && integer(before,1,5) && integer(s.ticks,0,0x7fffffff)
                && after === Math.max(1,before-s.ticks) && s32(s.chart+28*s.index+0x18) === after);
            const [x,y] = target.values, bounds = rect(x,y,27,66);
            if (p.rows.some(r => r !== target && intersects(bounds,rect(r.values[0],r.values[1],27,66)))) return;
            sealed = {...p,target,bounds,after};
        } catch (_) { sealed = null; }
    }
    function validSeal(p, full = false) {
        return p && p === sealed && sameLive(p.s) && s32(p.s.unit+0x1c00) === p.rows.length
            && equal(p.target.values,get(p.target.slot,4)) && s32(p.s.chart+28*p.s.index+0x18) === p.after
            && (!full || slotsMatch(p));
    }
    function drawEnter(draw) {
        painting = compose = staff = null;
        if (ready && sealed && draw.thread === sealed.s.thread) {
            try { if (validSeal(sealed)) painting = {draw,seal:sealed,done:false}; }
            catch (_) { painting = null; }
        }
    }
    function drawLeave(draw) {
        if (painting?.draw === draw) painting = compose = staff = null;
    }
    function composeEnter() {
        if (!painting || this.threadId !== painting.draw.thread || this.returnAddress.toUInt32() !== 0x41a223) return;
        const {draw} = painting, c = this.context, scratch = u32(draw.form+0x31c);
        need(!compose && !painting.done && validSeal(painting.seal)
            && reg(c,'ebp') === draw.fp && u32(draw.fp-0x98) === draw.form
            && u32(draw.fp-0xa4) === scratch && reg(c,'eax') === u32(draw.form+0x4d8)
            && reg(c,'edx') === scratch && heap(scratch,0x50) && u8(scratch+0x34) === 1
            && u8(scratch+0x42) !== 1 && u8(scratch+0x43) === 1 && u32(scratch+0x44) > 0
            && u32(scratch+0x38) === 640 && u32(scratch+0x3c) === 480);
        this.compose = compose = {painting,scratch};
    }
    function composeLeave(rv) {
        if (!this.compose || this.compose !== compose) return;
        need(!staff && (rv.toUInt32() & 255) === 1 && validSeal(painting.seal));
        painting.done = true;
        compose = null;
    }
    function staffEnter() {
        if (!compose || this.threadId !== painting.draw.thread) return;
        const p = painting.seal, c = this.context, unit = p.s.unit, panel = reg(c,'edx'), sp = reg(c,'esp');
        need(!staff && validSeal(p,true) && this.returnAddress.toUInt32() === 0x4d4dfa
            && reg(c,'eax') === unit && panel === u32(unit+0xa8) && heap(panel,0x148)
            && u32(panel) === 0x5c9d20 && u8(panel+0x24) !== 0 && u8(panel+0x25) !== 0
            && u32(panel+0x140) === STAFF && u32(panel+0x144) === unit
            && reg(c,'ecx') === compose.scratch && heap(sp,28));
        const [h,w,sy,sx,dy,dx] = get(sp+4,6);
        need(integer(w,1,640) && integer(h,1,480) && [sx,sy,dx,dy].every(v => integer(v,-640,640)));
        const clip = extent(SHEET,rect(sx,sy,w,h));
        if (!intersects(clip,p.bounds)) return; // Other dirty regions are not a target paint.
        const dest = rect(p.bounds[0]-sx+dx,p.bounds[1]-sy+dy,27,66);
        need(!painting.candidate && contains(clip,p.bounds) && contains(ROI,dest));
        this.staff = staff = {compose,fp:sp-4,dest,stem:false,letter:false};
    }
    function staffLeave(rv) {
        if (!this.staff || this.staff !== staff) return;
        need(!staff.pending && staff.stem && staff.letter && (rv.toUInt32() & 255) === 1 && validSeal(painting.seal));
        painting.candidate = staff.dest;
        staff = null;
    }
    function blitEnter(letter) {
        const ret = this.returnAddress.toUInt32();
        if (!staff || this.threadId !== painting.draw.thread
            || (letter ? ![0x43f456,0x43f542].includes(ret) : ret !== 0x43f32a)) return;
        const p = painting.seal, c = this.context, unit = p.s.unit;
        const n = s32(staff.fp-(letter ? 0x24 : 0x20)), sp = reg(c,'esp');
        need(integer(n,0,p.rows.length-1) && reg(c,'ebp') === staff.fp
            && reg(c,'ebx') === p.rows[n].slot && equal(p.rows[n].values,get(p.rows[n].slot,4)));
        if (p.rows[n] !== p.target) return;
        const [x,y,sprite,lane] = p.target.values, dy = letter && sprite < 5 ? 43 : 0;
        const h = letter ? 23 : 66, sy = letter ? Math.floor(lane/10)*23 : (sprite >= 5 ? 66 : 0);
        const sx = letter ? lane%10*27 : sprite%5*27, src = u32(unit+(letter ? 0x198 : 0x194));
        need(!staff.pending && heap(sp,letter ? 28 : 24) && heap(src,0x50) && u8(src+0x34) === 1
            && u32(src+0x38) >= sx+27 && u32(src+0x3c) >= sy+h
            && (!letter ? !staff.stem : staff.stem && !staff.letter && ret === (sprite < 5 ? 0x43f456 : 0x43f542))
            && reg(c,'eax') === compose.scratch && reg(c,'edx') === staff.dest[0]
            && reg(c,'ecx') === staff.dest[1]+dy
            && equal(get(sp+(letter ? 8 : 4),5),[h,27,sy,sx,src])
            && equal(get(staff.fp-0x74,4),rect(x,y+dy,27,h)));
        this.blit = staff.pending = {staff,letter};
    }
    function blitLeave(rv) {
        if (!this.blit || this.blit.staff !== staff) return;
        need(this.blit === staff.pending && (rv.toUInt32() & 255) === 1);
        staff[this.blit.letter ? 'letter' : 'stem'] = true;
        staff.pending = null;
    }
    // Existing final-canvas COPY checks every rectangle/result; a read of
    // retained pixels from an adjacent update is not a fresh row composition.
    function handoff(draw, scratch, rects) {
        if (!painting || painting.draw !== draw || !painting.done || !painting.candidate || compose || staff) return null;
        try {
            need(validSeal(painting.seal,true) && scratch === u32(draw.form+0x31c) && Array.isArray(rects));
            if (!hySrDirtyUnionCovers(rects,painting.candidate)) return null;
            return [painting.seal.s.ordinal,painting.seal.target.state];
        } catch (_) { return null; }
    }
    function install() {
        const result = [];
        try {
            need(exact(0x44165f,'33c9898b001c0000e94b010000')
                && exact(0x441746,'e8f94b09008b55b489178b4db0894f048b460cb90a00000099f7f98b0495ccdc57008947088a561484d274178b4f0883f9057d07b804000000eb05b8090000008947088b560c89570c83c710ff83001c0000')
                && exact(0x44178f,'83c710ff83001c00008b4e18497e13')
                && exact(0x44179e,'8b45d42946188b56184a7d07c7461801000000')
                && equal(get(0x57dca4,10),BASE_Y) && equal(get(0x57dccc,10),SPRITE)
                && exact(COMPOSE,'558bec81c404feffff5356578955908bd8')
                && exact(0x419fa1,'8b8568ffffff8b901c03000089955cffffff')
                && exact(0x41a20c,'8b8d68ffffff8b955cffffff8b81d8040000e8710f0c00')
                && exact(0x4da5e0,'8b30ff5678') && u32(0x5c9d20+0x78) === 0x4d4dc4
                && exact(0x4d4df4,'ff93400100008bd8')
                && exact(STAFF,'558bec81c45cffffff535657894df48955f88945fc')
                && exact(STEM,'558bec83c4c4535657894dd08955d48bd88b7d108b7514')
                && exact(LETTER,'558bec83c4c4535657894dd08955d48bd88b7d148b7518')
                && call(0x43f32a,STEM) && call(0x43f456,LETTER) && call(0x43f542,LETTER));
            for (const [at, callback] of [[CLEAR,clear],[COMMIT,commit]])
                result.push(Interceptor.attach(ptr(at),guard(callback)));
            for (const [at,enter,leave] of [[COMPOSE,composeEnter,composeLeave],[STAFF,staffEnter,staffLeave],
                    [STEM,function(){blitEnter.call(this,false);},blitLeave],
                    [LETTER,function(){blitEnter.call(this,true);},blitLeave]])
                result.push(Interceptor.attach(ptr(at),{onEnter:guard(enter),onLeave:guard(leave)}));
            ready = true;
            return result;
        } catch (_) {
            for (const listener of result) listener.detach();
            ready = false; reset();
            return [];
        }
    }
    return {install,begin:reset,finish,drawEnter,drawLeave,handoff};
}

// Same native clock domain for frame handoff and independently verified input/score.
// Raw crops travel only in the owned local session; never put them into logs.
function hySrCanvasTrace() {
    const kernel = Process.getModuleByName('kernel32.dll'), slot = Memory.alloc(8);
    const bind = name => new NativeFunction(kernel.getExportByName(name), 'int', ['pointer'],
        {abi: 'stdcall', scheduling: 'exclusive', traps: 'none'});
    const qpc = bind('QueryPerformanceCounter'), freq = bind('QueryPerformanceFrequency');
    const read = fn => {
        if (fn(slot) === 0) throw new Error('hy_canvas_clock');
        return BigInt(slot.readS64().toString());
    };
    const hz = read(freq);
    if (hz <= 0n) throw new Error('hy_canvas_clock');
    const now = () => {
        const t = Number(read(qpc) * 1000000n / hz);
        if (!Number.isSafeInteger(t) || t < 0) throw new Error('hy_canvas_clock');
        return t;
    };

    const queue = [];
    let scheduled = false, judgment = null, ended = false, count = 0;
    const drain = () => {
        scheduled = false;
        for (const [record, crop, cursor] of queue.splice(0)) {
            const message = {schema: 1, event: 'hy.canvas.record', record,
                layout: crop ? crop.format : null};
            if (cursor !== undefined) message.pcm_cursor = cursor; // local only, never the public trace
            if (crop) send(message, crop.bytes);
            else send(message);
        }
    };
    function enqueue(record, crop = null, cursor = undefined) {
        if (queue.length === 32) {
            queue.length = 0;
            queue.push([{kind: 'capture_gap', t_us: record.t_us}, null]);
            ended = true;
        } else queue.push([record, crop, cursor]);
        if (!scheduled) { scheduled = true; setImmediate(drain); }
    }
    function anchor(name, t_us, score_delta) {
        const record = {kind: 'anchor', name, t_us, action_id: 'first_l'};
        if (score_delta !== undefined) record.score_delta = score_delta;
        enqueue(record);
    }
    return {
        now,
        active: () => !ended,
        judgment(inputUs, timeUs, scoreDelta) {
            if (ended) return;
            if (inputUs !== undefined) anchor('input_received', inputUs);
            if (!ended) {
                judgment = timeUs;
                anchor('judgment', timeUs, scoreDelta);
            }
        },
        frame(record, crop, cursor) {
            if (ended) return;
            if (++count > 256) {
                ended = true;
                enqueue({kind: 'capture_gap', t_us: record.t_us});
                return;
            }
            enqueue(record, crop, cursor);
            if (!ended && judgment !== null && record.t_us >= judgment + 200000) {
                anchor('window_end', record.t_us);
                ended = true;
            }
        }
    };
}
