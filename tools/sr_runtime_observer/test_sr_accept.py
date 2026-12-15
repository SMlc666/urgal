import hashlib
import json
from pathlib import Path
import tempfile
import unittest

import sr_accept as a


def fixture(observer=True, pointer=True, dispatch=True):
    m = dict(schema=1, run=("2" if observer else "1")*24, exe_sha256=a.EXE_SHA,
             pointer=pointer, mode="instrumented" if observer else "baseline",
             complete=True, host_start_ns=1, host_end_ns=1000, game_host_pid=1000,
             up_started_ns=63, ini_sha256="0"*64, script_sha256="1"*64,
             profile_sha256="2"*64, timeout_s=50, display="640x480x16",
             first_frame_sha256="f"*64)
    rows = []
    def emit(event, **fields):
        seq = len(rows)+1
        rows.append(dict(event=event, seq=seq, ms=seq, host_ns=10*seq, run=m["run"], **fields))
        m["row_count"] = seq
    if observer:
        emit("observer_loaded", pid=12)
        emit("window_frame", pid=12, target_pid=15, hwnd=44, width=640, height=480,
             focused=True, visible=True, frame_hash=a.NEUTRAL)
    emit("verified_title", xid=33, matches=2, width=640, height=480,
         focused=True, state="neutral", frame_hash=a.NEUTRAL)
    if pointer:
        emit("verified_hover", xid=33, focused=True, state="hover", frame_hash=a.HOVER)
        emit("gesture_down", xid=33)
        if dispatch:
            emit("dispatched_down",hwnd=44)
        emit("gesture_up", xid=33)
        if dispatch:
            emit("dispatched_up",hwnd=44)
        emit("x_sample", xid=33, state="unknown", frame_hash="f"*64)
    return m, rows


def vm():
    rows = []
    for seq, (event,site) in enumerate(zip(["start_callback", "a01_request", "scene_loaded", "first_wait"],
                                        ["0x00442ea8","0x00420744","0x00435453","0x00424abd"]), 1):
        rows.append(dict(v=1,source="sr_vm",profile="opening",exe_sha256=a.EXE_SHA,seq=seq,
                         target_pid=1000,host_monotonic_ns=65+seq, event=event, site=site,
                         alias="a01",a01=True,script_id=1,script_checksum=0x306b85e3,kind=1,
                         return_byte=1,pc=134,halted=0,pending=0))
    return rows


class RunnerTests(unittest.TestCase):
    def test_fullscreen_candidate(self):
        from sr_accept import fullscreen_candidate
        line=b' 0xa00005 "Game": ("sr.exe" "sr.exe")  640x480+0+0  +0+0\n'
        self.assertEqual(fullscreen_candidate(line),0xa00005)
        self.assertIsNone(fullscreen_candidate(line*2))
        self.assertIsNone(fullscreen_candidate(line.replace(b"+0+0",b"+363+105")))
        self.assertIsNone(fullscreen_candidate(line.replace(b"sr.exe",b"other.exe")))

    def test_mix_summary(self):
        import struct
        from pcm_summary import MixerSummary, BLOCK_BYTES
        mixer = MixerSummary()
        self.assertEqual(list(mixer.feed(bytes(BLOCK_BYTES-1))), [])
        silent, test = list(mixer.feed(b"\0" + struct.pack("<hh",-32768,1)*4410))
        self.assertEqual((silent["peak"],silent["nonzero_samples"]), (0,0))
        self.assertEqual((test["peak"],test["nonzero_samples"]), (32768,8820))
        self.assertNotEqual(silent["sha256"],test["sha256"])

    def test_images(self):
        try:
            from PIL import Image
        except ImportError:
            self.skipTest("Pillow is only needed for live image acquisition")
        self.assertEqual(a.classify(Image.new("RGB", (373,280)))[0], "wrong_geometry")
        self.assertEqual(a.classify(Image.new("RGB", (640,480)))[0], "unknown")
        buf = b"".join(x.to_bytes(2, "little") for x in range(65536))
        self.assertEqual(a.rgb565(Image.frombytes("RGB",(256,256),buf,"raw","BGR;16",512,1)),
                         hashlib.sha256(buf).hexdigest())

    def test_modal(self):
        from unittest.mock import patch
        from types import SimpleNamespace
        tree = (b'  0xa00003 "Splash": ("sr.exe" "sr.exe")  373x280+453+340  +453+340\n'
                b'  0xa0000d "Error": ("sr.exe" "sr.exe")  250x60+515+463  +515+463\n'
                b'  0xa0000f "Error": ("not-sr.exe" "other.exe")  250x60+515+463  +515+463\n')
        self.assertEqual(list(a.sr_windows(tree)), [(0xa00003, False, 373, 280),(0xa0000d, True, 250, 60)])
        with patch.object(a.shutil, "which", return_value="xwininfo"), patch.object(a.sp, "run") as query:
            query.side_effect = [SimpleNamespace(stdout=tree, returncode=0),
                                 SimpleNamespace(stdout=b"  Map State: IsUnMapped", returncode=0)]
            self.assertIsNone(a.startup_modal({}))
            query.side_effect = [SimpleNamespace(stdout=tree, returncode=0),
                                 SimpleNamespace(stdout=b"  Map State: IsViewable", returncode=0)]
            self.assertEqual(a.startup_modal({})["xid"],0xa0000d)

    def test_windowmode(self):
        original=b'[System]\r\nWindowMode=OFF\r\nFPSMode=Full\r\n'
        self.assertEqual(a.copied_ini(original, True),original.replace(b'=OFF',b'=ON'))
        self.assertEqual(a.copied_ini(original, False), original)
        self.assertEqual(a.copied_ini(original.replace(b'=OFF',b'=ON'), True),original.replace(b'=OFF',b'=ON'))
        for malformed in (b'',original*2,original.replace(b'=OFF', b'=OFFBAD')):
            with self.assertRaises(ValueError):
                a.copied_ini(malformed, True)

    def test_filter(self):
        peek = b"0024:trace:msg:peek_message got type 7 msg 201 (WM_LBUTTONDOWN) hwnd 0x100a0 wp 1 lp 0"
        self.assertEqual(a.wine_event(peek), {"event":"queued_down","hwnd":0x100a0})
        self.assertIsNone(a.wine_event(b"0024:trace:event:call_event_handler 731 ButtonPress for hwnd/window 0x100a0/800005"))
        self.assertIsNone(a.wine_event(peek.replace(b"peek_message",b"PostMessageA")))
        self.assertEqual(a.wine_event(peek.replace(b"peek_message",b"dispatch_message"))["event"], "dispatched_down")
        loaded = dict(v=1,event="dll_loaded",pid=12,host="sr_observer.exe",module="sr_probe.dll",scope="observer_only",secret="do_not_log")
        self.assertEqual(a.source_record(json.dumps(loaded)), {"event":"observer_loaded","pid":12})
        loaded["host"] = "SR.exe"
        self.assertIsNone(a.source_record(json.dumps(loaded)))

    def test_title_only(self):
        m, rows = fixture(pointer=False)
        result = a.verdict(m,rows)
        self.assertEqual(result["status"],"TITLE_ONLY")
        self.assertFalse(result["in_game_dll_proven"])
        rows[1]["focused"] = False
        self.assertEqual(a.verdict(m,rows)["at"],"observer_title")
        rows[2]["width"] = 373
        self.assertEqual(a.verdict(m,rows)["at"],"verified_title")
        rows[2]["event"] = "startup_error_modal"
        self.assertEqual(a.verdict(m,rows)["status"],"BLOCKED")

    def test_delivery(self):
        m,rows = fixture()
        self.assertEqual(a.verdict(m,rows)["at"],"start_callback")
        rows[7]["event"] = "queued_up"
        self.assertEqual(a.verdict(m,rows)["at"],"dispatch_up")
        rows[5]["event"] = "queued_down"
        self.assertEqual(a.verdict(m,rows)["at"],"dispatch_down")
        rows[5]["event"] = "dispatched_down"
        rows[5]["hwnd"] = 999
        self.assertEqual(a.verdict(m,rows)["at"],"dispatch_down")
        rows[4]["xid"]=10
        self.assertEqual(a.verdict(m,rows)["status"],"INVALID")

    def test_vm_link(self):
        m,rows = fixture()
        for n, expected in enumerate(["start_callback","a01_request","scene_loaded","first_wait"]):
            self.assertEqual(a.verdict(m,rows,vm()[:n])["at"], expected)
        self.assertEqual(a.verdict(m,rows,vm())["status"],"OPENING_OBSERVED")
        rows[-1]["frame_hash"] = "1"*64
        self.assertEqual(a.verdict(m,rows,vm())["status"], "TIMEOUT")
        self.assertEqual(a.verdict(m,rows,vm())["at"], "first_dialogue_frame")
        wrong=vm()
        wrong[-1]["pc"] = 0x84
        self.assertEqual(a.verdict(m,rows,wrong)["at"], "first_wait")
        wrong=vm()
        wrong[-1]["target_pid"] += 1
        self.assertEqual(a.verdict(m,rows,wrong)["status"], "INVALID")
        wrong=vm()
        wrong[2]["return_byte"] = 0
        self.assertEqual(a.verdict(m,rows,wrong)["at"], "scene_loaded")

    def test_pair(self):
        a1 = fixture(False,False)
        a2 = fixture(True,False)
        self.assertEqual(a.compare(a1,a2)["status"],"PAIRED_TITLE_ONLY")
        a2[1][1]["frame_hash"] = "0"*64
        self.assertEqual(a.compare(a1,a2)["status"],"TIMEOUT")
        a2[0]["script_sha256"]="3"*64
        self.assertEqual(a.compare(a1,a2)["status"],"INVALID")
        self.assertEqual(a.compare(a1,a1)["status"],"INVALID")

    def test_caps_and_missing(self):
        m,rows = fixture()
        self.assertEqual(a.verdict(m, rows[:-1])["at"], "incomplete_capture")
        m["capped"]=True
        self.assertEqual(a.verdict(m,rows)["status"],"INVALID")
        m["capped"]=False
        rows[3]["run"] = "0"*24
        self.assertEqual(a.verdict(m, rows)["status"],"INVALID")
        with tempfile.TemporaryDirectory() as d:
            path=Path(d)/"trace.jsonl"
            for payload in (b"{}", b"a"*9000+b"\n", b"{}\n"*(a.MAX_EVENTS+1)):
                path.write_bytes(payload)
                with self.assertRaises(ValueError):
                    a.read_jsonl(path)

if __name__ == "__main__":
    unittest.main()
