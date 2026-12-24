// Opt-in Hy windowed software canvas, before DirectDraw presentation.
// Load alongside the owned SR.exe rhythm observer. Not a stand-alone RPC.
'use strict';
function hySrCanvas(nowUs, enabled, queue, installStage = () => {}) {
    const DRAW = 0x419eac, COPY = 0x4cd314, UNLOCK = 0x4abda8, HANDOFF = 0x4aea48;
    const COPY_RETURN = 0x41ab10, UNLOCK_RETURN = 0x41ab56, HANDOFF_RETURN = 0x41aca4;
    const FORMAT = {
        1: [2, 'rgb565le'], 2: [2, 'rgb555le'], 3: [2, 'rgb555le'],
        5: [3, 'bgr24'], 6: [4, 'bgrx32'], 7: [4, 'bgrx32']
    };
    const x = 190, y = 345, w = 118, h = 82;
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
    }
    function drawLeave() {
        if (this.draw && this.draw === draw) { draw = null; batch = null; }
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
    function pixels(target) {
        if (!locked(target)) return null;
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
        if (!locked(target) || u32(target + 0x48) !== data || i32(target + 0x4c) !== pitch) return null;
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
        if (index === 0) batch = {visit, count, n: 0, valid: batch === null};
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
    }
    function copyLeave(retval) {
        if (!this.batch || this.batch !== batch) return;
        batch.n++;
        if ((retval.toUInt32() & 255) !== 1) batch.valid = false;
    }
    function unlockEnter() {
        if (this.returnAddress.toUInt32() !== UNLOCK_RETURN) return;
        const visit = role(this);
        if (!same(visit, batch?.visit) || !batch.valid || batch.count !== batch.n) return;
        const [, , , target] = visit;
        if (reg(this.context, 'eax') !== target) { batch.valid = false; return; }
        this.batch = batch;
        batch.crop = pixels(target);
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
        queue({kind: 'frame', seq: seq++, t_us}, crop || null, this.threadId);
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
                result.push(Interceptor.attach(ptr(address), callbacks));
            }
            return result;
        } catch (error) {
            for (const listener of result) listener.detach();
            throw error;
        }
    };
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
