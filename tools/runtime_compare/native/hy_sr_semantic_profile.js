'use strict';

// The ordinary close's completion is a writable TMethod. Retain the
// title-origin loading (not saving or slot activation) proof through the
// selected callback entry as well as the closed idle projection.
function hySrLocalLoadCloseCurrent(identity) {
    try {
        const [sender, vmt, receiver, offset, callback] = identity;
        const title = boundGlobal(0x5dc75c, 0x58a080);
        return vmt === 0x58ac94 && offset === 0xe4 && callback === 0x4447f4
            && typed(receiver, vmt, 0x10f8) && boundGlobal(0x5dc760, 0x58a8a8) === receiver
            && typed(title, 0x58a4e4, 0xd8) && u32(receiver + offset) === sender
            && u32(receiver + 0xf4) === 1 && u32(receiver + 0xf8) === 0x4438a0
            && u32(receiver + 0xfc) === title && u32(receiver + 0x10f4) === 0xffffffff;
    } catch (_) { return false; }
}

// Exact Hy build projection only. The generic RTTI catalogue supplies the
// live tree and bound Sender/receiver identities; the profile recognizes
// the currently front, independently typed form, never an action's target.
function hySrSemanticState(view) {
    const forms = {
        0x58a4e4: ['title', 0x5dc75c, 0x58a080, 0xd8],
        0x58ac94: ['load', 0x5dc760, 0x58a8a8, 0x10f8],
        0x58cbac: ['song_select', 0x5dc76c, 0x58c624, 0x88],
        0x590f9c: ['album', 0x5dc780, 0x590bc0, 0x828],
        0x58bb64: ['config', 0x5dc768, 0x58b354, 0x168],
        0x58fe7c: ['ranking', 0x5dc778, 0x58fa44, 0x1e8]
    };
    try {
        const root = u32(view.hyp + 0x4d8);
        if (!typed(root, PANEL_TYPE, 0x78) || u32(root + 0x2c) || !active(root)) return null;
        const begin = u32(root + 0x34), end = u32(root + 0x38), len = end - begin;
        if (len < 4 || len > 256 || len % 4 || !data(begin, len)) return null;
        const members = new Set();
        let front = 0;
        for (let p = end - 4; p >= begin; p -= 4) {
            const child = u32(p);
            if (!data(child, 0x30) || child === root || u32(child + 0x2c) !== root || members.has(child))
                return null;
            members.add(child);
            const enabled = u8(child + 0x24), visible = u8(child + 0x25);
            if (![0,1].includes(enabled) || ![0,1].includes(visible)) return null;
            // Same front-active native root membership as the selector
            // proof. Do not choose a background form by an offered label.
            if (!front && enabled && visible) front = child;
        }
        if (!front || !typed(front, PANEL_TYPE, 0x78)) return null;
        const current = [...view.candidates].filter(([, c]) => c.chain[0] === root && c.chain[1] === front);
        if (!current.length) return null;
        const [, formVmt, receiver] = current[0][1].identity;
        const form = forms[formVmt];
        if (!form || !typed(receiver, formVmt, form[3]) || boundGlobal(form[1], form[2]) !== receiver
            || u32(receiver + 0x50) !== front
            || current.some(([, c]) => c.identity[1] !== formVmt || c.identity[2] !== receiver)) return null;
        const scene = form[0];
        let selection = 'none';
        if (scene === 'title') {
            const menu = u32(receiver + 0x54);
            if (u8(receiver + 0xa4) !== 1 || u8(view.owner + 0x39) !== 0
                || !typed(menu, PANEL_TYPE, 0x78) || !active(menu) || u32(menu + 0x2c) !== front
                || current.some(([, c]) => c.chain[2] !== menu)) return null;
        } else if (scene === 'load') {
            // Front title-origin TSaveMenu. The generic RTTI walk discovers
            // the actual CloseButton binding. Other controls may exist, but
            // the admitted scope does not select slots or scroll their data.
            const close = current.find(([id]) => id === 'tsavemenu.closebutton');
            if (!close || !hySrLocalLoadCloseCurrent(close[1].identity)) return null;
            return {scene, selection, ids:[close[0]]};
        } else if (scene === 'song_select') {
            if (u8(receiver + 0x70) !== 1) return null;
            const list = u32(receiver + 0x78), index = u32(receiver + 0x7c);
            if (!typed(list, 0x5193f4, 0x30)) return null;
            const count = u32(list + 0x10), rows = u32(list + 0xc);
            if (count < 1 || count > 20 || index >= count || !data(rows, count * 8)) return null;
            const codes = new Set();
            for (let i = 0; i < count; i++) {
                const str = u32(rows + 8 * i);
                if (!data(str - 4, 8) || u32(str - 4) !== 4) return null;
                const code = String.fromCharCode(u8(str), u8(str + 1), u8(str + 2), u8(str + 3));
                if (!/^SR(?:0[1-9]|1[0-9]|20)$/.test(code) || codes.has(code)) return null;
                codes.add(code);
                if (i === index) selection = code;
            }
        } else if (scene === 'album') {
            // Page is the actual 452D49 setter field, not the Page callback
            // name. 2 is an unsupported third page at this port boundary;
            // overlay/transition phases cannot stand for an input-ready page.
            const page = u32(receiver + 0x6c8);
            if (page > 1 || u8(receiver + 0x818) !== 0) return null;
            selection = `page_${page + 1}`;
        } else if (scene === 'ranking') {
            // 42280F/422837 initialize before 422869 attaches +50.
            // 44F740 stores the opening rank's max page count (+11C).
            // 44F666 writes zero-based current page (+1C0); the empty
            // branch 44F6E4 explicitly writes zero. Tab callbacks update
            // +1E0, not the configured rank, and retain the opening count.
            const nativeRank = u8(receiver + 0x1e0);
            const page = u32(receiver + 0x1c0), count = u32(receiver + 0x11c);
            if (nativeRank > 2 || count > 26 || (count === 0 ? page !== 0 : page >= count))
                return null;
            // Native Normal/Hard/Easy -> port Easy/Normal/Hard.
            const rank = [1, 2, 0][nativeRank];
            selection = `rank_${rank}_page_${page}_of_${count}`;
        }
        return {scene, selection, ids: current.map(([id]) => id).sort()};
    } catch (_) {
        return null;
    }
}

// Exact writer/readback evidence, not an action name table. The catalog
// still discovers the live published field and both actual TMethods.
function hySrSliderBinding(formVmt, offset, down, move) {
    if (formVmt !== 0x58bb64) return null;
    const pairs = [
        [0x60,0x44776c,0x44778c,0x4a8,true,100,false],
        [0x70,0x447808,0x447828,0x4b0,true,100,false],
        [0x80,0x4478a4,0x4478c4,0x4b8,true,100,false],
        [0x90,0x447940,0x447960,0x4c8,true,100,false],
        [0xb8,0x447ab8,0x447adc,0x5fd10c,false,100,true],
        [0xc8,0x447c10,0x447c30,0x5fd104,false,100,false],
        [0xd8,0x447cd0,0x447cf0,0x5fd110,false,5000,false],
        [0xfc,0x447e28,0x447e48,0x5fd118,false,100,false],
        [0x10c,0x447ec4,0x447ee4,0x5fd11c,false,100,false]
    ];
    const row=pairs.find(p=>p[0]===offset && p[1]===down && p[2]===move);
    if (!row) return null;
    return {move,store:row[3],hyp:row[4],maximum:row[5],inverse:row[6],travel:108,knob:9};
}

function hySrSliderValue(binding, hyp, sender) {
    const address=binding.hyp ? hyp+binding.store : binding.store;
    if ((binding.hyp ? !data(address,4) : ![0x5fd10c,0x5fd104,0x5fd110,0x5fd118,0x5fd11c].includes(address))
        || !typed(sender,0x5c9d20,0x148)) return null;
    const value=u32(address), tag=u32(sender+0xc);
    if (value>binding.maximum || tag!==(binding.inverse ? binding.maximum-value : value)) return null;
    return value;
}
