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
    def test_diagnoses_272_route_without_granting_new_states(self):
        for pc, next_pc, kind, halted, expected in (
            (230,230,1,0,"previous_click_wait"), (230,230,0,0,"previous_other_mode"),
            (248,248,0,0,"between_waits"), (250,250,0,0,"after_text_248"),
            (260,260,0,0,"after_text_258"), (270,270,0,0,"after_text_268"),
            (272,272,0,0,"target_other_mode"),
            (272,272,1,0,"target_wait"), (272,270,1,0,"vm_cursors_disagree"),
            (272,272,1,1,"vm_halted"), (304,304,1,0,"later_cursor"),
        ):
            with self.subTest(pc=pc,next_pc=next_pc,kind=kind,halted=halted):
                _,vm,_,fields,pins=self.fixture(1,pc,kind,0)
                fields[vm+0x68]=struct.pack("<I",next_pc)
                fields[n.SNAP+0xDA4]=struct.pack("<IIiBB",1,n.BUILD_CRC,pc,halted,0)
                with patch.object(n,"CODE_PIN",pins):
                    read=lambda a,_: fields.get(a,b"")
                    self.assertEqual(n.inspect_272(read),expected)
                    strict=n.story_state(read)
                    if expected in ("previous_click_wait","target_wait"):
                        self.assertEqual(strict,n.PREFIX_LABELS[pc])
                    else:
                        self.assertIsNone(strict)

    def test_unknown_script_or_torn_diagnostic_never_infers_progress(self):
        _,vm,code,fields,pins=self.fixture(1,250,0,0)
        def read(addr,_):
            if addr==code:
                fields[vm+0x68]=struct.pack("<I",251)
            return fields.get(addr,b"")
        with patch.object(n,"CODE_PIN",pins):
            self.assertEqual(n.inspect_272(read),"vm_unverified")

    def test_272_geometry_failure_remains_separate_from_pinned_wait(self):
        from native_opening_calibration import OwnedVmReader
        native=OwnedVmReader(lambda *_: b"")
        for stamps, flags, expected in (
            (["previous_click_wait"],None,"previous_click_wait"),
            (["target_wait","target_wait"],None,"target_geometry_unverified"),
            (["target_wait","target_wait"],(1,1,0,1),"target_marker_hidden"),
            (["target_wait","between_waits"],(1,1,1,1),"target_unbracketed"),
        ):
            geometry=(*([0]*9), flags, "fixed") if flags else None
            with patch.object(n,"inspect_272",side_effect=stamps), \
                 patch.object(native,"novel_wait_geometry",return_value=geometry):
                self.assertEqual(native.a01_story_prefix_272_diagnostic(),expected)

    def test_extended_waits_never_authorize_default_scope_or_other_modal_states(self):
        for pc in (372,402,424,444):
            with self.subTest(pc=pc):
                _,_,_,fields,pins=self.fixture(1,pc,1,0)
                with patch.object(n,"CODE_PIN",pins):
                    read=lambda a,_: fields.get(a,b"")
                    self.assertIsNone(n.story_state(read))
                    self.assertEqual(n.story_state(read,extend=True),n.EXTENDED_LABELS[pc])
                    fields[n.SNAP]=b"\3"
                    self.assertIsNone(n.story_state(read,extend=True))

    def test_clear_witness_separates_immediate_clear_from_later_wait(self):
        for pc, pending, clear_cursor, allowed_wait in (
            (444,0,None,False),(446,0,"clear_script_window",False),
            (462,0,"clear_script_window",False),(462,1,None,False),
            (464,0,None,False),(484,0,None,True),(536,0,None,True),
        ):
            with self.subTest(pc=pc,pending=pending):
                _,_,_,fields,pins=self.fixture(1,pc,1,pending)
                with patch.object(n,"CODE_PIN",pins):
                    read=lambda a,_: fields.get(a,b"")
                    self.assertEqual(n.inspect_444_clear(read),clear_cursor)
                    if allowed_wait:
                        self.assertIsNone(n.story_state(read,extend=True))
                        self.assertEqual(n.story_state(read,clear=True),n.CLEAR_LABELS[pc])


if __name__ == "__main__":
    unittest.main()
