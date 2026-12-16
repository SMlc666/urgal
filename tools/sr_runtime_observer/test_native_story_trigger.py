from hashlib import sha256
import struct
import unittest
from unittest.mock import patch

import native_story_trigger as n


class NativeStoryFixture(unittest.TestCase):
    def fixture(self, sid=2, pc=7314, kind=4, pending=1, operand=217):
        avg, vm, code = 0x721000, 0x722000, 0x723000
        alias, length, _ = n.CODE_PIN[sid]
        pixels = bytes(range(256))*(length//256)+bytes(range(length%256))
        s4=lambda x:struct.pack("<I", x)
        fields = {
            n.AVG_SLOT_REF:s4(n.AVG_SLOT), n.AVG_CLASS_REF:s4(n.AVG_VTABLE), n.AVG_SLOT:s4(avg),
            n.SNAP:bytes([kind]), n.SNAP+0x95c:alias,
            n.SNAP+0xda4:struct.pack("<IIiBB",sid,n.BUILD_CRC,pc,0,pending),
            avg:s4(n.AVG_VTABLE), avg+n.AVG_READY:b"\1", avg+0x68:s4(vm),
            vm+0x20:s4(sid),vm+0x30:s4(n.BUILD_CRC),vm+0x44:s4(length),vm+0x58:s4(code),vm+0x68:s4(pc),
            n.OPERAND:s4(operand),code:pixels,
        }
        return avg,vm,code,fields,{**n.CODE_PIN,sid:(alias,length,sha256(pixels).digest())}

    def test_supported_checkpoints_and_different_pending_meanings(self):
        for state,label in n.STATE.items():
            *_, f, pins = self.fixture(*state)
            with patch.object(n,"CODE_PIN",pins):
                self.assertEqual(n.story_state(lambda addr,_:f.get(addr,b"")),label)

    def test_crc_alone_does_not_authorize_the_wrong_code_or_movie(self):
        avg,vm,code,f,pins=self.fixture()
        for addr,value in (
            (n.OPERAND,struct.pack("<I",1000)), (n.SNAP,b"\3"),
            (n.SNAP+0x95c,b"a01\0"), (vm+0x68,struct.pack("<I",7312)),
            (vm+0x58,struct.pack("<I",n.PE_BASE)),
            (code,bytes(len(f[code]))), (code,f[code][:-1]),
        ):
            with self.subTest(address=addr), patch.object(n,"CODE_PIN",pins):
                mod={**f,addr:value}
                self.assertIsNone(n.story_state(lambda a,_:mod.get(a,b"")))

    def test_snapshot_stamp_can_change_even_if_code_pointer_is_constant(self):
        _, _, code, fields, pins = self.fixture()
        def read(addr, _):
            if addr == code:
                fields[n.SNAP+0xDA4] = struct.pack(
                    "<IIiBB", 2, n.BUILD_CRC, 7314, 1, 1)
            return fields.get(addr, b"")
        with patch.object(n, "CODE_PIN", pins):
            self.assertIsNone(n.story_state(read))

    def test_script_owner_must_not_change_during_code_read(self):
        avg,vm,code,f,pins=self.fixture()
        def read(addr,_):
            if addr==code:
                f[avg+0x68]=struct.pack("<I",vm+4)
            return f.get(addr,b"")
        with patch.object(n,"CODE_PIN",pins):
            self.assertIsNone(n.story_state(read))

if __name__ == "__main__":
    unittest.main()
