// Opt-in text compatibility for an owned, hash-pinned SR.exe. Never stock evidence.
'use strict';

const BASE = 0x400000, IMAGE_SIZE = 0x251000;
// 526e43 pushes 42; the five-byte CALL at 526e45 returns to 526e4a.
const START = 0x526e43, RETURN = 0x526e4a, METRIC_THUNK = 0x57c030;
const START_BYTES = [0x6a, 0x2a, 0xe8, 0xe6, 0x51, 0x05, 0x00, 0x85, 0xc0, 0x0f, 0x95, 0xc3, 0x88, 0x5e, 0x08];
const THUNK_BYTES = [0xff, 0x25, 0x44, 0x6d, 0x60, 0x00];
const LEADS = [0x81, 0x9f, 0xe0, 0xfc, 0, 0, 0, 0, 0, 0, 0, 0];
let listener = null;
let qualified = false, failed = false, adapted = false;

function exactBytes(address, expected) {
    const actual = new Uint8Array(ptr(address).readByteArray(expected.length));
    return actual.length === expected.length && actual.every((byte, i) => byte === expected[i]);
}

function qualifiedWindowsApis() {
    const kernel = Process.getModuleByName('kernel32.dll');
    const getAcp = new NativeFunction(kernel.getExportByName('GetACP'), 'uint', [], 'stdcall');
    const cpInfo = new NativeFunction(kernel.getExportByName('GetCPInfo'), 'int', ['uint', 'pointer'], 'stdcall');
    const decode = new NativeFunction(kernel.getExportByName('MultiByteToWideChar'), 'int',
        ['uint', 'uint', 'pointer', 'int', 'pointer', 'int'], 'stdcall');
    const info = Memory.alloc(20), input = Memory.alloc(2), output = Memory.alloc(4);
    return () => {
        // CP_ACP rather than asking about code page 932 in the abstract.
        if (getAcp() !== 932 || cpInfo(0, info) === 0 || info.readU32() !== 2)
            return false;
        const leads = new Uint8Array(info.add(6).readByteArray(LEADS.length));
        if (!leads.every((byte, i) => byte === LEADS[i])) return false;
        input.writeByteArray([0x82, 0xa0]); // Generated fixture, not game text.
        if (decode(0, 8, input, 2, output, 2) !== 1 || output.readU16() !== 0x3042)
            return false;
        input.writeByteArray([0x82, 0x20]); // Invalid CP932 trail; must be rejected.
        return decode(0, 8, input, 2, output, 2) === 0;
    };
}

rpc.exports = {
    install(expectedPath) {
        const module = Process.mainModule;
        const windowsPath = name => name.replace(/^\\\\\?\\/, '').toLowerCase();
        try {
            if (listener !== null || Process.platform !== 'windows' || Process.arch !== 'ia32'
                || module.base.toUInt32() !== BASE || module.size !== IMAGE_SIZE
                || typeof expectedPath !== 'string' || windowsPath(module.path) !== windowsPath(expectedPath)
                || !exactBytes(START, START_BYTES) || !exactBytes(METRIC_THUNK, THUNK_BYTES))
                return false;
            // The process may be suspended before the loader makes Win32
            // exports visible. Resolve them at the first authentic return.
            let verified = null;
            listener = Interceptor.attach(ptr(METRIC_THUNK), {
                onEnter(args) {
                    this.ownedMetric = this.returnAddress.toUInt32() === RETURN && args[0].toInt32() === 42;
                },
                onLeave(retval) {
                    if (!this.ownedMetric || failed) return;
                    const incomingLastError = this.lastError;
                    try {
                        verified ??= qualifiedWindowsApis();
                        if (!verified()) {
                            failed = true;
                            return;
                        }
                        qualified = true;
                        // Preserve a real positive result. A second RTL initialization
                        // follows the exact same guard and does not compound adaptation.
                        if (retval.toInt32() === 0) {
                            retval.replace(1);
                            adapted = true;
                        }
                    } catch (_) {
                        failed = true;
                    } finally {
                        // Generated invalid-decode control may set Win32 LastError.
                        this.lastError = incomingLastError;
                    }
                }
            });
            Interceptor.flush();
            return true;
        } catch (_) {
            return false;
        }
    },
    receipt() {
        return failed || !qualified ? 'unavailable' : adapted ? 'adapter_applied' : 'metric_unchanged';
    }
};
