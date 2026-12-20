'use strict';
// Profile-only typed state for the digest-pinned Hy SR.exe. No hooks or input.
// Bind in the existing common-wait interceptor. The owned test driver can
// re-read the selector during its bounded, one-shot hover check.
function hySrSelectorCursor(u32, hyp) {
    // 419680 stores a sprite origin from a sampled client cursor.
    const shift = (u32(hyp + 0x328) | 0) >= 4 ? 15 : 0;
    return [(u32(hyp + 0x32c) | 0) + shift, (u32(hyp + 0x330) | 0) + shift];
}

function hySrFreePlayProbe(m, ctx, surface, chartTag, evidence = null, detail = false,
                            allowHoverTransition = false, readNote = null) {
    const {u32, u8} = m;
    const {hyp, owner, ebx, returnAddress, allowEndedPreview} = ctx;
    const PANEL = 0x5c9d20, BUTTON = 0x5c9e94;
    const data = (p, n) => Number.isInteger(p) && p % 4 === 0 && p >= 0x10000
        && p <= 0x80000000 - n && (p + n <= 0x400000 || p >= 0x651000);
    const typed = (p, vmt, size) => data(p, size) && u32(p) === vmt;
    const global = (slot, address) => u32(slot) === address ? u32(address) : 0;
    // A single read returns the normal typed snapshot or the first fixed
    // failed predicate. Only the bounded pair classification is exported.
    const read = () => {
        if (returnAddress !== 0x41f123 || ebx !== owner || hyp === owner || !data(hyp, 0x4dc))
            return 'wrapper_scope';
        if (global(0x5dc740, 0x58155c) !== hyp) return 'hyp_binding';
        if (global(0x5dc744, 0x583954) !== owner) return 'owner_binding';
        if (!typed(owner, 0x584824, 0x49)) return 'owner_type';
        if (u8(owner + 0xc) !== 0) return 'owner_flag_a';
        if (u8(owner + 0x34) !== 0) return 'owner_flag_b';

        const root = u32(hyp + 0x4d8);
        let form, path, click, chart = [];
        if (surface === 'title') {
            form = global(0x5dc75c, 0x58a080);
            if (!typed(form, 0x58a4e4, 0xb0) || u8(form + 0xa4) !== 1 || u8(owner + 0x39) !== 0)
                return 'title_scope';
            // Delphi published fields: BtnFreePlay is +0x68; BtnRank is +0x6c.
            path = [root, u32(form + 0x50), u32(form + 0x54), u32(form + 0x68)];
            click = 0x443070;
        } else if (surface === 'free_play_selector') {
            form = global(0x5dc76c, 0x58c624);
            if (!typed(form, 0x58cbac, 0x85)) return 'selector_form';
            if (u8(form + 0x70) !== 1) return 'selector_active';
            // Preview playback can end without disabling the stock Play button.
            // Only the exact paired natural lane accepts a known inactive state.
            const preview = u8(form + 0x80);
            if (preview !== 1 && !(allowEndedPreview === true && preview === 0)) return 'selector_preview';
            if (u32(form + 0x7c) !== 0) return 'selector_index';
            if (u8(0x5fd120) !== 0) return 'difficulty';
            if (u8(0x5fd121) !== 0) return 'autoplay';
            if (u8(0x57dd6e) !== 0) return 'forced_autoplay';
            // BtnPlayClick resolves this TStringList row; +0x81 is still empty
            // until the click itself, so reading that field here is incorrect.
            const list = u32(form + 0x78);
            if (!typed(list, 0x5193f4, 0x30)) return 'chart_list';
            if (u32(list + 0x10) !== 1) return 'chart_count';
            const rows = u32(list + 0xc);
            if (!data(rows, 8)) return 'chart_rows';
            const str = u32(rows);
            if (!data(str - 4, 8)) return 'chart_string';
            if (u32(str - 4) !== 4) return 'chart_length';
            if (u32(str) !== chartTag) return 'chart_tag';
            chart = [list, rows, str];
            path = [root, u32(form + 0x50), u32(form + 0x64)];
            click = 0x44924c;
        } else {
            return 'surface';
        }

        if (path.includes(form) || path.includes(hyp) || path.includes(owner)
            || new Set(path).size !== path.length)
            return 'component_alias';
        let originX = 0, originY = 0, left = 1, top = 1, right = 639, bottom = 479;
        let hovered = true, hoverRoute = 'target';
        const witness = [hyp, owner, form, ...chart];
        for (let i = 0; i < path.length; i++) {
            const p = path[i], target = i + 1 === path.length;
            const component = target ? 'play' : i === 0 ? 'root' : 'panel';
            if (!typed(p, target ? BUTTON : PANEL, target ? 0x149 : 0x78)) return component + '_type';
            if (u8(p + 0x24) !== 1) return component + '_enabled';
            if (u8(p + 0x25) !== 1) return component + '_visible';
            if (u8(p + 0x27) !== 1) return component + '_hit_test';
            if (u32(p + 0x54) !== 0) return component + '_capture';
            if (u32(p + 0x2c) !== (i === 0 ? 0 : path[i - 1])) return component + '_parent';
            if (target) {
                if (u32(p + 0xb0) !== click) return 'play_callback';
                if (u32(p + 0xb4) !== form) return 'play_callback_owner';
                if (u8(p + 0x148) !== 1) return 'play_click_enabled';
            }
            const x = u32(p + 0x68) | 0, y = u32(p + 0x6c) | 0;
            const w = u32(p + 0x70) | 0, h = u32(p + 0x74) | 0;
            if (Math.abs(x) > 640 || Math.abs(y) > 480) return component + '_position';
            if (w <= 0 || h <= 0 || w > 640 || h > 480) return component + '_size';
            if (i === 0 && (x !== 0 || y !== 0 || w !== 640 || h !== 480)) return 'root_geometry';
            witness.push(p, x, y, w, h);
            originX += x;
            originY += y;
            left = Math.max(left, originX);
            top = Math.max(top, originY);
            right = Math.min(right, originX + w);
            bottom = Math.min(bottom, originY + h);
            if (!target) {
                const underCursor = u32(p + 0x58);
                if (underCursor !== path[i + 1]) {
                    if (hovered)
                        hoverRoute = (i === 0 ? 'root_' : 'selector_') + (underCursor ? 'other' : 'empty');
                    hovered = false;
                }
            }
        }
        if (right - left < 3 || bottom - top < 3) return 'clip';
        return { point: [Math.floor((left + right) / 2), Math.floor((top + bottom) / 2)],
            hovered, hoverRoute, witness, selector: surface === 'free_play_selector'
                ? {hyp, form, root, panel: path[1]} : null };
    };
    try {
        const a = read(), b = read();
        const failedA = typeof a === 'string', failedB = typeof b === 'string';
        if (failedA || failedB) {
            // A flip proves inconsistent observations, not which native
            // thread wrote. Retain the single failing predicate when known.
            if (readNote !== null) {
                readNote.reason = failedA && failedB
                    ? (a === b ? 'read_' + a : 'read_guard_changed')
                    : 'read_flip_' + (failedA ? a : b);
            }
            return null;
        }
        if (a.witness.some((v, i) => v !== b.witness[i])) {
            if (readNote !== null) readNote.reason = 'read_witness_changed';
            return null;
        }
        if (a.hovered !== b.hovered) {
            // The fully typed binding survived both reads but the hover
            // itself was changing. Do not issue a receipt for this read.
            return detail && allowHoverTransition ? {...a, hovered: false, hoverTransition: true} : null;
        }
        // Diagnostics do not affect target eligibility, and no new source
        // bytes, pointers or coordinates are sent from the child.
        if (surface === 'free_play_selector' && evidence) {
            try {
                const route = a.hoverRoute === b.hoverRoute ? a.hoverRoute : 'unknown';
                let cursor = 'unknown', queue = 'unobserved', exactSingle = false;
                const atPoint = (x, y) => x === a.point[0] && y === a.point[1];
                const [x, y] = hySrSelectorCursor(u32, hyp);
                cursor = atPoint(x, y) ? 'point' : 'elsewhere';
                // Move record at FIFO front only. A pump may acquire and drain
                // a message internally; unread/past events are not evidence.
                const mode = u8(hyp + 0x2d8), count = u32(hyp + 0x388);
                if ((mode === 2 || mode === 4) && count > 0 && count <= 64) {
                    const front = u32(hyp + 0x360);
                    if (data(front, 24) && u8(front) === 0) {
                        const qx = u32(front + 4), qy = u32(front + 8);
                        if (u8(hyp + 0x2d8) === mode && u32(hyp + 0x388) === count
                            && u32(hyp + 0x360) === front && u8(front) === 0
                            && u32(front + 4) === qx && u32(front + 8) === qy) {
                            queue = atPoint(qx | 0, qy | 0) ? 'exact' : 'other';
                            exactSingle = queue === 'exact' && count === 1;
                        }
                    }
                }
                evidence(a.point, cursor, route, queue, a.witness, mode, count, exactSingle);
            } catch (_) { /* optional diagnostic never blocks admission */ }
        }
        return detail ? a : { point: a.point, hovered: a.hovered };
    } catch (_) {
        if (readNote !== null) readNote.reason = 'read_body_exception';
        return null;
    }
}

// 4D91BC -> 4D66D0 selects the last eligible child, independent of the
// pointer cache. A descendant with KeyControl consumes even without a handler.
function hySrSelectorKeyWitness({u32,u8}, hyp, form, root, panel, refuse) {
    const data = (p,n) => Number.isInteger(p) && p % 4 === 0 && p >= 0x10000
        && p <= 0x80000000 - n && (p + n <= 0x400000 || p >= 0x651000);
    const mode = u8(hyp + 0x2d8);
    if (mode !== 2 && mode !== 4) return refuse('keyboard_mode');
    if (u32(hyp + 0x388) !== 0) return refuse('queue_nonempty');
    if (!data(panel, 0x110) || u8(panel + 0x26) !== 1 || u32(panel + 0x108) !== 0x449390
        || u32(panel + 0x10c) !== form) return refuse('keyboard_handler');
    const witness = [mode, root, panel];
    const seen = new Set([root]);
    let p = root;
    // Stock DFM uses only THyRGBPanel and THyRGBBtn. Unknown or cyclic live
    // descendants are not admitted, even if their callback appears absent.
    for (let depth = 0; depth < 8; depth++) {
        const begin = u32(p + 0x34), end = u32(p + 0x38), len = end - begin;
        if (len < 0 || len > 64 * 4 || len % 4 || (len > 0 && !data(begin, len))) return refuse('descendant_route');
        witness.push(begin, end);
        let child = 0;
        for (let slot = end - 4; slot >= begin; slot -= 4) {
            const candidate = u32(slot);
            if (!data(candidate, 0x2c)) return refuse('descendant_route');
            const enabled = u8(candidate + 0x24), visible = u8(candidate + 0x25);
            witness.push(candidate, enabled, visible);
            if (enabled && visible) { child = candidate; break; }
        }
        if (!depth && child !== panel) return refuse('root_route');
        if (!child) return witness;
        if (seen.has(child) || !data(child, 0x58) || u32(child + 0x2c) !== p
            || u32(child + 0x54) !== 0) return refuse('descendant_route');
        const type = u32(child), keyControl = u8(child + 0x26);
        if ((type !== 0x5c9d20 && type !== 0x5c9e94) || keyControl !== (depth ? 0 : 1)) return refuse('descendant_route');
        witness.push(type, keyControl);
        seen.add(child);
        p = child;
    }
    return refuse('descendant_route');
}
