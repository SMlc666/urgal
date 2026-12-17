// Read-only state probe for the authenticated SR.exe owned by the host.
// One dispatch entry/return; this script has no scenario or checkpoint rules.
'use strict';

const BASE = 0x400000, IMAGE_SIZE = 0x251000;
const DISPATCH = BASE + 0x24b14, RETURN = BASE + 0x24a6d;
const SNAP = BASE + 0x1dfff4, AVG_SLOT = BASE + 0x187ab8;
const AVG_TYPE = BASE + 0x188204, SUBWIN_TYPE = BASE + 0x1875ec;
const PANEL_TYPE = BASE + 0x1c9d20, BUTTON_TYPE = BASE + 0x1c9e94;
const PROLOGUE = [0x55, 0x8b, 0xec, 0x83, 0xc4, 0xd0, 0x53, 0x56, 0x57];
let listener = null;

function heap(address, size) {
    return Number.isInteger(address) && (address & 3) === 0
        && address >= 0x10000 && address <= 0x80000000 - size
        && (address + size <= BASE || address >= BASE + IMAGE_SIZE);
}

const u8 = address => ptr(address).readU8();
const u32 = address => ptr(address).readU32();
const s32 = address => ptr(address).readS32();

function typed(slot, type, size) {
    const object = u32(slot);
    return heap(object, size) && u32(object) === type ? object : 0;
}

function flag(value) {
    if (value !== 0 && value !== 1) throw new Error();
    return value === 1;
}

function alias() {
    const bytes = new Uint8Array(ptr(SNAP + 0x95c).readByteArray(16));
    const end = bytes.indexOf(0);
    if (end < 0) throw new Error();
    const name = String.fromCharCode(...bytes.subarray(0, end));
    if (name !== '' && !/^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,14}$/.test(name)) throw new Error();
    return name || 'none';
}

function vmState(prefix, fields) {
    fields[prefix + '_alias'] = alias();
    fields[prefix + '_script'] = s32(SNAP + 0xda4);
    fields[prefix + '_crc'] = u32(SNAP + 0xda8);
    fields[prefix + '_pc'] = s32(SNAP + 0xdac);
    fields[prefix + '_kind'] = u8(SNAP);
    fields[prefix + '_halted'] = flag(u8(SNAP + 0xdb0));
    fields[prefix + '_pending'] = flag(u8(SNAP + 0xdb1));
}

function controls(avg, fields) {
    // Delphi RTL initializes this flag and its GetCPInfo(CP_ACP) lead-byte
    // bitset at 0x526e43..0x526e94. The game's byte classifier consults both.
    fields.dbcs_enabled = flag(u8(BASE + 0x1ff65c));
    const actual = new Uint8Array(ptr(BASE + 0x1cd398).readByteArray(32));
    const cp932 = new Uint8Array(32);
    for (const [first, last] of [[0x81, 0x9f], [0xe0, 0xfc]])
        for (let b = first; b <= last; ++b) cp932[b >> 3] |= 1 << (b & 7);
    fields.cp932_lead_table = actual.every((byte, i) => byte === cp932[i]);
    fields.avg_mode = u8(avg + 0x55);
    const sub = typed(avg + 0x74, SUBWIN_TYPE, 0x239);
    fields.message_finished = sub !== 0 && u8(sub + 0x108) === 1;
    fields.novel_finished = sub !== 0 && u8(sub + 0x238) === 1;

    const panel = sub && typed(sub + 0xa8, PANEL_TYPE, 0x30);
    const text = sub && typed(sub + 0xac, PANEL_TYPE, 0x30);
    const marker = sub && typed(sub + 0xfc, BUTTON_TYPE, 0x30);
    const known = !!(panel && text && marker && panel !== text
        && u32(text + 0x2c) === panel && u32(marker + 0x2c) === panel);
    const shown = object => u8(object + 0x24) === 1 && u8(object + 0x25) === 1;
    fields.novel_controls_known = known;
    fields.novel_panel_visible = known && shown(panel);
    fields.novel_text_visible = known && shown(text);
    fields.novel_wait_visible = known && shown(marker);

    // Published TSubWinUnit fields. The regular wait marker is a root sibling,
    // while the text belongs to MesBack inside MesWin.
    const mesPanel = sub && typed(sub + 0x78, PANEL_TYPE, 0x30);
    const mesBack = sub && typed(sub + 0x50, PANEL_TYPE, 0x30);
    const mesText = sub && typed(sub + 0x58, PANEL_TYPE, 0x30);
    const mesWait = sub && typed(sub + 0x5c, BUTTON_TYPE, 0x30);
    const mesKnown = !!(mesPanel && mesBack && mesText && mesWait
        && mesPanel !== mesBack && mesPanel !== mesText && mesBack !== mesText
        && u32(mesBack + 0x2c) === mesPanel && u32(mesText + 0x2c) === mesBack);
    fields.message_controls_known = mesKnown;
    fields.message_panel_visible = mesKnown && shown(mesPanel) && shown(mesBack);
    fields.message_text_visible = mesKnown && shown(mesText);
    fields.message_wait_visible = mesKnown && shown(mesWait);
    // Retained Mes interval after the generic authored print. These are
    // scalar timings/flags, not pointers, text, or presentation timestamps.
    const interval = mesKnown ? s32(sub + 0x1f0) : -1;
    const configured = s32(BASE + 0x1fd10c);
    const firstCell = mesKnown ? s32(sub + 0x1e8) : -1;
    const endCell = mesKnown ? s32(sub + 0x1ec) : -1;
    fields.message_added_cells = firstCell >= 0 && endCell >= firstCell && endCell <= 512
        ? endCell - firstCell : -1;
    fields.message_cell_delay_units = interval >= 0 && interval <= 30000 ? interval : -1;
    fields.user_delay_percent = configured >= 0 && configured <= 100 ? configured : -1;
    fields.message_skip_at_observation = u8(avg + 0x82) !== 0 || u8(avg + 0x84) !== 0;
}

function liveAvg(receiver) {
    const avg = typed(AVG_SLOT, AVG_TYPE, 0x78);
    return avg && heap(receiver, 0x68) && avg !== receiver && u8(avg + 0x54) === 1
        && u32(avg + 0x68) === receiver ? avg : 0;
}

rpc.exports = {
    install(expectedPath) {
        const module = Process.mainModule;
        const windowsPath = name => name.replace(/^\\\\\?\\/, '').toLowerCase();
        if (listener !== null || Process.platform !== 'windows' || Process.arch !== 'ia32'
            || module.base.toUInt32() !== BASE || module.size !== IMAGE_SIZE
            || typeof expectedPath !== 'string' || windowsPath(module.path) !== windowsPath(expectedPath))
            return false;
        const bytes = new Uint8Array(ptr(DISPATCH).readByteArray(PROLOGUE.length));
        if (bytes.length !== PROLOGUE.length || !bytes.every((byte, i) => byte === PROLOGUE[i]))
            return false;

        let fault = false;
        function refuse() {
            if (!fault) send('context_unavailable');
            fault = true;
        }
        listener = Interceptor.attach(ptr(DISPATCH), {
            onEnter() {
                if (fault || this.returnAddress.toUInt32() !== RETURN) return;
                try {
                    const receiver = this.context.eax.toUInt32(), avg = liveAvg(receiver);
                    if (!avg) return;
                    const fields = {avg_before_mode: u8(avg + 0x55)};
                    vmState('before', fields);
                    this.probe = {receiver, avg, fields};
                } catch (_) {
                    refuse();
                }
            },
            onLeave() {
                if (fault || this.probe === undefined) return;
                try {
                    const {receiver, avg, fields} = this.probe;
                    if (liveAvg(receiver) !== avg) return;
                    fields.yielded = flag(u8(receiver + 0x64));
                    // Emit dispatch barriers only: normal opcode traffic is not a test event.
                    if (!fields.yielded && u8(SNAP) === 0
                        && u8(SNAP + 0xdb0) === 0 && u8(SNAP + 0xdb1) === 0)
                        return;
                    vmState('after', fields);
                    controls(avg, fields);
                    send({schema: 5, event: 'hy.vm.dispatch', fields});
                } catch (_) {
                    refuse();
                }
            }
        });
        Interceptor.flush();
        return true;
    }
};
