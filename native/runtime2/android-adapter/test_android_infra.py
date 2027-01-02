#!/usr/bin/env python3
"""Generated host-only controls; never claims an APK/device run."""
import struct
import subprocess
import sys
import tempfile
import unittest
from types import SimpleNamespace
from pathlib import Path
from PIL import Image
from check_generated_apk import check_elf, check_jni_symbols
from observe_generated_avd import (Event, parse_log, failure_receipts_from_raw, texture_box, validate_trace, verify_avd_name,
                                   latest_live_present, matching_successor, ReceiptLedger, ReceiptCollector, parse_records, generated_color_diagnostic)


def elf(machine=183, align=16384, kind=3, ph_kind=1):
    raw = bytearray(128)
    raw[:7] = b'\x7fELF\x02\x01\x01'
    struct.pack_into('<HH', raw, 16, kind, machine)
    struct.pack_into('<Q', raw, 32, 64)
    struct.pack_into('<HHH', raw, 52, 64, 56, 1)
    struct.pack_into('<IIQQQQQQ', raw, 64, ph_kind, 5, 0, 0, 0, 128, 128, align)
    return raw


def trace():
    def e(kind, *fields):
        return Event(kind, 1, fields)
    return [e('PRESENTED', 1, 0, 320, 180), e('READY', 1, 99), e('PRESENTED', 1, 1, 320, 180),
            e('INVALIDATED', 1), e('RETIRED', 1), e('PRESENTED', 2, 0, 480, 270),
            e('INVALIDATED', 2), e('RETIRED', 2), e('PRESENTED', 3, 0, 480, 270),
            e('INVALIDATED', 3), e('RETIRED', 3), e('CLOSED', 1)]


class GeneratedControls(unittest.TestCase):
    def test_stream_keeps_all_twenty_sessions_when_finite_ring_prunes_prefix(self):
        events = [Event(e.kind, session, e.fields) for session in range(1, 21) for e in trace()]
        def line(i, e):
            if e.kind == "PRESENTED":
                r = "epoch=%d confirm=%d width=%d height=%d" % e.fields
            elif e.kind == "READY":
                r = "epoch=%d texture=%d" % e.fields
            elif e.kind == "CLOSED":
                r = "clean=%d" % e.fields
            else:
                r = "epoch=%d" % e.fields
            return f"I/UrgalGenerated( 123): seq={i} {e.kind} session={e.session} {r}\n"
        raw = [line(i, e) for i, e in enumerate(events, 1)]
        ledger = ReceiptLedger()
        records = parse_records("--------- beginning of main\n" + "".join(raw), 123, first_sequence=1)
        for record in records:
            ledger.append(record)
        self.assertEqual(ledger.fence(parse_records("".join(raw[:228]), 123)), events[:228])
        # A much shorter current ring is not a shorter actual history.
        self.assertEqual(ledger.fence(parse_records("".join(raw[200:233]), 123)), events[:233])
        self.assertEqual(ledger.fence(parse_records("".join(raw[230:]), 123)), events)
        self.assertEqual(validate_trace(ledger.fence(parse_records(raw[-1], 123)), 20), 240)
        self.assertRaisesRegex(RuntimeError, "fence regressed", ledger.fence, parse_records(raw[-2], 123))
        self.assertRaisesRegex(RuntimeError, "fence regressed", ledger.fence, [])

    def test_stream_refuses_missing_duplicate_wrong_pid_malformed_truncated_and_cap(self):
        a = "I/UrgalGenerated( 123): seq=1 PRESENTED session=1 epoch=2 confirm=0 width=320 height=180\n"
        b = "I/UrgalGenerated( 123): seq=2 READY session=1 epoch=2 texture=1\n"
        c = b.replace("seq=2", "seq=3")
        for raw in [a+c, a+a, b+a, a.replace("123", "124"), a.replace("seq=1 ", ""), a.rstrip(),
                    a.replace("width=320", "bad=320"), "unrecognized filtered output\n", "x"*1025+"\n"]:
            with self.subTest(raw=raw[:40]), self.assertRaises(RuntimeError):
                parse_log(raw, 123)
        ledger = ReceiptLedger(limit=2)
        first, second = parse_records(a+b, 123, 1)
        ledger.append(first)
        with self.assertRaisesRegex(RuntimeError, "sequence"):
            ledger.append(parse_records(c, 123)[0])
        # A ring cannot backfill a record the stream hasn't delivered.
        self.assertIsNone(ledger.fence(parse_records(a+b, 123)))
        self.assertEqual(len(ledger.records), 1)
        ledger.append(second)
        with self.assertRaisesRegex(RuntimeError, "disagrees"):
            ledger.fence(parse_records(b.replace("texture=1", "texture=2"), 123))
        with self.assertRaisesRegex(RuntimeError, "capacity"):
            ledger.append(parse_records(c, 123)[0])

    def test_owned_continuous_reader_fences_and_refuses_early_eof_or_gap(self):
        a = "I/UrgalGenerated( 123): seq=1 PRESENTED session=1 epoch=2 confirm=0 width=320 height=180\n"
        b = "I/UrgalGenerated( 123): seq=2 READY session=1 epoch=2 texture=1\n"
        def child(raw, hold):
            return SimpleNamespace(prefix=[sys.executable, "-u", "-c",
                f"import sys,time;sys.stdout.write({raw!r});sys.stdout.flush();time.sleep({hold})"])
        collector = ReceiptCollector(child(a+b, 30), 123)
        try:
            self.assertEqual(collector.snapshot(b, timeout=2), parse_log(a+b, 123))
            self.assertEqual(collector.final(b), (parse_log(a+b, 123), a+b))
        finally:
            collector.close(verified=True)
        for raw, why in [(a, "EOF|exited"), (a+b.replace("seq=2", "seq=3"), "sequence")]:
            collector = ReceiptCollector(child(raw, 0), 123)
            try:
                collector.reader.join(timeout=2)
                self.assertFalse(collector.reader.is_alive())
                with self.assertRaisesRegex(RuntimeError, why):
                    collector.snapshot(a)
            finally:
                collector.close()
        late = b.replace("seq=2", "seq=3")
        delayed = SimpleNamespace(prefix=[sys.executable, "-u", "-c",
            f"import sys,time;sys.stdout.write({(a+b)!r});sys.stdout.flush();time.sleep(.8);sys.stdout.write({late!r});sys.stdout.flush();time.sleep(30)"])
        collector = ReceiptCollector(delayed, 123)
        try:
            collector.final(b)
            collector.snapshot(late, timeout=3)
        finally:
            with self.assertRaisesRegex(RuntimeError, "unexpected native receipt after final fence"):
                collector.close(verified=True)
        # A snapshot observes a later receipt but the live stream does not.
        collector = ReceiptCollector(child(a, 30), 123)
        try:
            with self.assertRaisesRegex(RuntimeError, "did not deliver observed fence"):
                collector.snapshot(a+b, timeout=.2)
        finally:
            collector.close()

    def test_paired_native_invalidate_abi_and_platform_upgrade_source(self):
        root = Path(__file__).resolve().parents[3]
        host = root / "apps/urgal2_flutter/android_host/app/src/main/kotlin/org/urgal/player/preview/native2"
        bridge = (host / "NativeGeneratedBridge.kt").read_text()
        plugin = (host / "GeneratedNativePlugin.kt").read_text()
        native = (Path(__file__).parent / "src/lib.rs").read_text()
        self.assertIn("nativeInvalidate(session: Long, epoch: Long, platform: Boolean): Int", bridge)
        self.assertIn("nativeStartEthornell(session: Long): Int", bridge)
        self.assertIn("NativeGeneratedBridge_nativeStartEthornell(", native)
        self.assertIn("nativeStartEntis(session: Long): Int", bridge)
        self.assertIn("NativeGeneratedBridge_nativeStartEntis(", native)
        self.assertIn('record(Log.INFO, "ENTIS_STAGE session=', plugin)
        self.assertLess(native.index("self.queue.present(frame)"), native.index(".after_actual_present(&pending, confirm)"))
        self.assertIn('record(Log.INFO, "STORED session=', plugin)
        self.assertNotIn("Log.i(TAG,", plugin)
        observer = (Path(__file__).parent / "observe_generated_avd.py").read_text()
        self.assertLess(observer.index('adb.run("shell", "am", "force-stop", PACKAGE)'), observer.index('adb.receipts = ReceiptCollector(adb, pid)'))
        self.assertLess(observer.index('adb.run("logcat", "-c")'), observer.index('adb.receipts = ReceiptCollector(adb, pid)'))
        self.assertLess(observer.index('adb.receipts = ReceiptCollector(adb, pid)'), observer.index('adb.label("Demo generated")'))
        self.assertIn("nativeInvalidate(a.id, epoch, platform)", plugin)
        self.assertIn('retire(a, "cleanup")', plugin)
        self.assertIn('requestClose(a, "detach")', plugin)
        self.assertIn('if (source == "cleanup" || source == "detach") invalidate(a, a.epoch, source, a.phase)', plugin)
        self.assertIn("epoch: i64,\n    platform: u8,", native)
        self.assertIn("if platform == 0 {", native)

    def test_retirement_failure_diagnostics_preserve_strict_failure(self):
        log = "I/UrgalGenerated( 123): seq=1 PRESENTED session=1 epoch=2 confirm=0 width=320 height=180\n"
        diagnostic = "native_invalidate session=1 epoch=2 source=cleanup phase=RETIRING status=-105 reason=deadline gpu_phase=5 elapsed_ms=40"
        log += "E/UrgalGenerated( 123): seq=2 " + diagnostic + "\n"
        log += "E/UrgalGenerated( 123): arbitrary not a recognized generated receipt\n"
        with self.assertRaisesRegex(RuntimeError, "native host failure"):
            parse_log(log, 123)
        self.assertEqual(failure_receipts_from_raw(log, 123).splitlines(), [
            "seq=1 PRESENTED session=1 epoch=2 confirm=0 width=320 height=180", "seq=2 " + diagnostic])
        self.assertEqual(failure_receipts_from_raw(log, 999), "")

    def test_generated_failure_codes_are_reported_and_still_fatal(self):
        for level, payload, visible in (
            ("E", "native_draw", True),
            ("W", "reply_delivery_failed", True),
            ("I", "native_draw", False),
            ("W", "native_draw", False),
            ("E", "reply_delivery_failed", False),
            ("E", "native_draw detail=private", False),
            ("E", "unknown_code", False),
        ):
            with self.subTest(level=level, payload=payload):
                raw = f"{level}/UrgalGenerated( 123): seq=1 {payload}\n"
                message = ("unexpected native receipt kind" if level == "I" else
                           "native host failure: " + (payload if visible else "generated error receipt"))
                with self.assertRaisesRegex(RuntimeError, "^" + message + "$"):
                    parse_log(raw, 123)
                self.assertEqual(failure_receipts_from_raw(raw, 123),
                                 f"seq=1 {payload}" if visible else "")

    def test_pinned_flutter_gradle_template_and_explicit_refusals(self):
        # Exercise the precise build script implementation, not a duplicate
        # validator. Constants match Flutter framework fd84ba6d templates.
        script = Path(__file__).with_name("build_generated_apk.sh").read_text()
        validator = script.split("<<'PY_GRADLE'\n", 1)[1].split("\nPY_GRADLE\n", 1)[0]
        settings = (
            'plugins {\n'
            '    id("dev.flutter.flutter-plugin-loader") version "1.0.0"\n'
            '    id("com.android.application") version "9.3.1" apply false\n'
            '    id("org.jetbrains.kotlin.android") version "2.4.20" apply false\n'
            '}\n'
        )
        wrapper = r'distributionUrl=https\://services.gradle.org/distributions/gradle-9.5.0-all.zip' + "\n"
        checksum = "a3c4ba4aca8f0075688b9c5b18939fd28e8cb4357c227da5c1d9f38343791439"
        with tempfile.TemporaryDirectory() as tmp:
            props, plugin = Path(tmp) / "gradle-wrapper.properties", Path(tmp) / "settings.gradle.kts"

            def run(config, distribution, succeeds):
                props.write_text(distribution)
                plugin.write_text(config)
                result = subprocess.run([sys.executable, "-B", "-c", validator, str(props), str(plugin)],
                                        capture_output=True, text=True, timeout=10)
                self.assertEqual(result.returncode == 0, succeeds, result.stderr)
                return props.read_text()

            expected = wrapper + "distributionSha256Sum=" + checksum + "\n"
            self.assertEqual(run(settings, wrapper, True), expected)
            self.assertEqual(run(settings, expected, True), expected)
            for changed in (
                settings.replace("9.3.1", "9.1.1"),
                settings.replace("2.4.20", "2.4.19"),
                settings.replace('    id("com.android.application")', '    //id("com.android.application")'),
                settings + 'id("com.android.application") version "9.3.1" apply false\n',
            ):
                self.assertEqual(run(changed, wrapper, False), wrapper)
            for changed in (
                wrapper.replace("9.5.0", "9.3.1"),
                wrapper + wrapper,
                wrapper + "distributionSha256Sum=" + "0"*64 + "\n",
                expected + "distributionSha256Sum=" + checksum + "\n",
            ):
                self.assertEqual(run(settings, changed, False), changed)

    def test_exact_five_demo_or_six_direct_native_symbol_profiles(self):
        prefix = "Java_org_urgal_player_preview_native2_NativeGeneratedBridge_native"
        names = [prefix + name for name in ("Start", "Invalidate", "Retire", "Draw", "Close")]
        def nm(symbols):
            return "\n".join(f"0000000000000000 T {name}" for name in symbols)
        self.assertEqual(check_jni_symbols(nm(names), "demo"), 5)
        combined = names + [prefix + "StartEthornell"]
        self.assertEqual(check_jni_symbols(nm(combined), "ethornell-generated"), 6)
        all_engines = combined + [prefix + "StartEntis"]
        self.assertEqual(check_jni_symbols(nm(all_engines), "combined-generated"), 7)
        for profile, wrong in (("demo", combined), ("ethornell-generated", names),
                               ("combined-generated", combined),
                               ("combined-generated", all_engines + [all_engines[-1]]),
                               ("ethornell-generated", all_engines),
                               ("ethornell-generated", combined + [combined[-1]]),
                               ("ethornell-generated", combined + ["Java_unexpected"])):
            with self.assertRaises(ValueError):
                check_jni_symbols(nm(wrong), profile)

    def test_direct_new_process_sequences_actual_store_and_pruned_two_cycle_ledger(self):
        # Separate observer process after force-stop/log clear: a fresh PID
        # starts at seq=1, while any stale previous process is refused.
        one = [
            "PRESENTED session={s} epoch=1 confirm=0 width=320 height=240",
            "READY session={s} epoch=1 texture=1",
            "PRESENTED session={s} epoch=1 confirm=1 width=320 height=240",
            "STORED session={s} epoch=1",
            "INVALIDATED session={s} epoch=1", "RETIRED session={s} epoch=1",
            "PRESENTED session={s} epoch=2 confirm=0 width=480 height=360",
            "INVALIDATED session={s} epoch=2", "RETIRED session={s} epoch=2",
            "PRESENTED session={s} epoch=3 confirm=0 width=480 height=360",
            "INVALIDATED session={s} epoch=3", "RETIRED session={s} epoch=3",
            "CLOSED session={s} clean=1",
        ]
        payloads = [line.format(s=session) for session in (1,2) for line in one]
        raw = [f"I/UrgalGenerated( 456): seq={i} {line}\n" for i,line in enumerate(payloads,1)]
        expected = parse_log("".join(raw), 456)
        self.assertEqual(validate_trace(expected,2,"ethornell"),26)
        with self.assertRaisesRegex(RuntimeError,"PID mismatch"):
            parse_log("".join(raw),123)
        child = SimpleNamespace(prefix=[sys.executable, "-u", "-c",
            f"import sys,time;sys.stdout.write({''.join(raw)!r});sys.stdout.flush();time.sleep(30)"])
        collector = ReceiptCollector(child,456)
        try:
            self.assertEqual(collector.snapshot("".join(raw[:13]),timeout=2),expected[:13])
            self.assertEqual(collector.snapshot("".join(raw[17:21])),expected[:21])
            events, retained = collector.final("".join(raw[-3:]))
            self.assertEqual(retained,"".join(raw))
            self.assertEqual(validate_trace(events,2,"ethornell"),26)
        finally:
            collector.close(verified=True)
        # Missing store cannot be qualified even when all other semantic
        # events remain; original sequence gap is independently refused.
        with self.assertRaisesRegex(RuntimeError,"sequence"):
            parse_log("".join(raw[:3]+raw[4:]),456)
        with self.assertRaisesRegex(RuntimeError,"store"):
            validate_trace(expected[:3]+expected[4:],2,"ethornell")

    def test_native_entis_actual_frame_stage_and_exact_oracle_pixels(self):
        e = lambda kind, *fields: Event(kind, 1, fields)
        first = [
            e("PRESENTED", 1, 0, 320, 240), e("ENTIS_STAGE", 1, 0, 1),
            e("READY", 1, 0),
            e("PRESENTED", 1, 1, 320, 240), e("ENTIS_STAGE", 1, 1, 2),
        ]
        trace = first + [
            e("INVALIDATED", 1), e("RETIRED", 1),
            e("PRESENTED", 2, 0, 480, 360), e("ENTIS_STAGE", 2, 1, 2),
            e("PRESENTED", 2, 1, 480, 360), e("ENTIS_STAGE", 2, 2, 3),
            e("INVALIDATED", 2), e("RETIRED", 2),
            e("PRESENTED", 3, 0, 480, 360), e("ENTIS_STAGE", 3, 2, 3),
            e("INVALIDATED", 3), e("RETIRED", 3), e("CLOSED", 1),
        ]
        self.assertEqual(validate_trace(trace, 1, "entis"), len(trace))
        for wrong in (
            trace[:4] + trace[5:],  # missing adjacent actual stage
            trace[:4] + [e("ENTIS_STAGE", 1, 2, 3)] + trace[5:],  # skipped stage
            trace[:8] + [e("ENTIS_STAGE", 2, 2, 3)] + trace[9:],  # advance without input
            trace[:10] + [e("ENTIS_STAGE", 1, 2, 3)] + trace[11:],  # stale epoch
        ):
            with self.assertRaises(RuntimeError):
                validate_trace(wrong, 1, "entis")
        self.assertIsNone(latest_live_present(first[:-1], 1, 0, None, "entis", 1, False))
        self.assertEqual(latest_live_present(first, 1, 0, None, "entis", 1, False), (4, first[3]))
        for stage, color in enumerate(("#903020", "#306060", "#407060")):
            screen = Image.new("RGB", (400, 300), "white")
            screen.paste("black", (40, 30, 360, 270))
            screen.paste(color, (80, 70, 320, 230))
            self.assertEqual(texture_box(screen, stage, (320, 240), "entis"), (40, 30, 360, 270))
            self.assertIsNone(texture_box(screen, (stage + 1) % 3, (320, 240), "entis"))
            screen.putpixel((60, 50), (1, 0, 0))  # wrong retained black rim pixel
            self.assertIsNone(texture_box(screen, stage, (320, 240), "entis"))

    def test_actual_939_store_trace_needs_real_yellow_and_reports_bounded_pixel_evidence(self):
        e = lambda kind, *fields: Event(kind, 1, fields)
        actual = [e("PRESENTED",1,0,296,222), e("PRESENTED",1,0,296,222),
                  e("READY",1,0), e("PRESENTED",1,1,296,222), e("STORED",1)]
        anchor = (30,50,326,272)
        blue = Image.new("RGB",(400,500),"white")
        blue.paste("#0000ff",anchor)
        self.assertEqual(latest_live_present(actual,1,0,None,"ethornell",True,False),(4,actual[3]))
        self.assertIsNone(matching_successor(actual,actual,blue,1,0,None,None,True,"ethornell",True,False))
        self.assertIn("prior_blue_pixels=65712 prior_yellow_pixels=0",generated_color_diagnostic(blue,(296,222),anchor))
        yellow = Image.new("RGB",(400,500),"white")
        yellow.paste("#ffff00",anchor)
        self.assertEqual(matching_successor(actual,actual,yellow,1,0,None,None,True,"ethornell",True,False),(4,actual[3],anchor))
        self.assertIn("prior_blue_pixels=0 prior_yellow_pixels=65712",generated_color_diagnostic(yellow,(296,222),anchor))

    def test_direct_authored_color_requires_full_native_target_and_actual_store(self):
        blue = Image.new("RGB", (500, 400), "#e5e5e5")
        blue.paste("#0000ff", (40,60,360,300))
        self.assertEqual(texture_box(blue, False, (320,240), "ethornell"), (40,60,360,300))
        self.assertIsNone(texture_box(blue, True, (320,240), "ethornell"))
        self.assertIsNone(texture_box(blue, False, (320,180), "ethornell"))
        self.assertIsNone(texture_box(blue, False, (320,240), "demo"))
        wide_blue = Image.new("RGB", (500,400), "white")
        wide_blue.paste("#0000ff", (40,60,360,240))
        self.assertIsNone(texture_box(wide_blue, False, (320,180), "ethornell"))
        rounded_blue = Image.new("RGB", (500,400), "white")
        rounded_blue.paste("#0000ff", (40,60,359,299))
        self.assertEqual(texture_box(rounded_blue, False, (319,239), "ethornell"), (40,60,359,299))
        yellow = Image.new("RGB", (500, 400), "#e5e5e5")
        yellow.paste("#ffff00", (40,60,360,300))
        self.assertEqual(texture_box(yellow, True, (320,240), "ethornell"), (40,60,360,300))
        yellow.paste("#e5e5e5", (60,80,140,180))
        self.assertIsNone(texture_box(yellow, True, (320,240), "ethornell"))

        first = [Event("PRESENTED",1,(1,0,320,240)), Event("PRESENTED",1,(1,0,320,240)),
                 Event("READY",1,(1,99))]
        self.assertEqual(latest_live_present(first,1,0,None,"ethornell",False), (2,first[1]))
        self.assertIsNone(latest_live_present(first,1,0,None,"ethornell"))
        wrong_ratio = [Event("PRESENTED",1,(1,0,320,180)) if e.kind == "PRESENTED" else e for e in first]
        self.assertIsNone(latest_live_present(wrong_ratio,1,0,None,"ethornell",False))
        pressed = first + [Event("PRESENTED",1,(1,0,320,240)),Event("PRESENTED",1,(1,1,320,240))]
        self.assertIsNone(latest_live_present(pressed,1,0,None,"ethornell",True,False))
        stored = pressed + [Event("STORED",1,(1,))]
        self.assertEqual(latest_live_present(stored,1,0,None,"ethornell",True,False), (5,pressed[-1]))
        closed = stored + [Event("INVALIDATED",1,(1,)),Event("RETIRED",1,(1,)),
                           Event("PRESENTED",1,(2,0,400,300)),
                           Event("INVALIDATED",1,(2,)),Event("RETIRED",1,(2,)),Event("CLOSED",1,(1,))]
        self.assertEqual(validate_trace(closed,1,"ethornell"),len(closed))
        with self.assertRaises(RuntimeError):
            validate_trace(closed,1,"demo")
        with self.assertRaises(RuntimeError):
            validate_trace(closed[:5] + closed[6:],1,"ethornell")
        with self.assertRaises(RuntimeError):
            latest_live_present(first+[Event("STORED",1,(1,))],1,0,None,"ethornell")
        with self.assertRaises(RuntimeError):
            latest_live_present(stored+[Event("STORED",1,(1,))],1,0,None,"ethornell")

    def test_exact_avd_name_refuses_other_guest_or_bad_receipt(self):
        verify_avd_name("urgal2-generated-ABC123\r\nOK\r\n", "urgal2-generated-ABC123")
        for wrong in ("different\nOK\n", "urgal2-generated-ABC123\nKO\n", "urgal2-generated-ABC123\nOK\nextra\n"):
            with self.assertRaises(RuntimeError):
                verify_avd_name(wrong, "urgal2-generated-ABC123")

    def test_elf_two_explicit_abis(self):
        check_elf('arm64-v8a', elf(), 'generated header')
        check_elf('x86_64', elf(machine=62), 'generated header')

    def test_elf_refuses_wrong_geometry_abi_kind_and_interpreter(self):
        for raw in [elf(align=4096), elf(machine=62), elf(kind=2), elf(ph_kind=3), elf()[:100]]:
            with self.assertRaises(ValueError):
                check_elf('arm64-v8a', raw, 'generated rejected header')

    def test_log_and_native_trace(self):
        self.assertEqual(parse_log('I/UrgalGenerated( 123): seq=1 PRESENTED session=1 epoch=2 confirm=0 width=320 height=180\n',123),[Event('PRESENTED',1,(2,0,320,180))])
        self.assertEqual(validate_trace(trace(),1),12)
        with self.assertRaises(RuntimeError):
            parse_log('E/UrgalGenerated( 123): seq=1 failure\n',123)

    def test_refuses_stale_overlap_unretired_and_unclean(self):
        for candidate in [trace()[:5]+[Event('PRESENTED',1,(1,0,320,180))]+trace()[5:], trace()[:3]+[Event('PRESENTED',1,(2,0,480,270))]+trace()[3:], trace()[:-2]+trace()[-1:], trace()[:-1]+[Event('CLOSED',1,(0,))]]:
            with self.assertRaises(RuntimeError):
                validate_trace(candidate,1)

    def test_rotation_follows_latest_eligible_epoch_not_first_changed_size(self):
        prefix = trace()[:5]
        tiny = Event("PRESENTED", 1, (2, 0, 42, 24))
        first = prefix + [tiny]
        self.assertIsNone(latest_live_present(first, 1, 1, (320, 180)))
        retired = first + [Event("INVALIDATED", 1, (2,)), Event("RETIRED", 1, (2,))]
        self.assertIsNone(latest_live_present(retired, 1, 1, (320, 180)))
        valid = Event("PRESENTED", 1, (3, 0, 480, 270))
        newer = retired + [valid]
        self.assertEqual(latest_live_present(newer, 1, 1, (320, 180)), (len(newer), valid))
        with self.assertRaisesRegex(RuntimeError, "overlaps"):
            latest_live_present(first + [valid], 1, 1, (320, 180))
        closed = newer + [Event("INVALIDATED", 1, (3,)), Event("RETIRED", 1, (3,)), Event("CLOSED", 1, (1,))]
        self.assertEqual(validate_trace(closed, 1), len(closed))

    def test_rotation_screenshot_requires_same_live_epoch_extent_orientation_and_colors(self):
        first = trace()[:5]
        live = first + [Event("PRESENTED", 1, (2, 0, 480, 270))]
        img = Image.new("RGB", (700, 400), "#e5e5e5")
        img.paste("#ff0000", (30, 50, 270, 320))
        img.paste("#00ff00", (270, 50, 510, 320))
        self.assertEqual(matching_successor(live, live, img, 1, 1, (320, 180), True, True),
                         (len(live), live[-1], (30, 50, 510, 320)))
        # Screenshot is from the actual old epoch: a newer matching-size
        # target cannot adopt it even if the visible pixel colors are right.
        invalid = live + [Event("INVALIDATED", 1, (2,))]
        self.assertIsNone(matching_successor(live, invalid, img, 1, 1, (320, 180), True, True))
        newer = invalid + [Event("RETIRED", 1, (2,)), Event("PRESENTED", 1, (3, 0, 480, 270))]
        self.assertIsNone(matching_successor(live, newer, img, 1, 1, (320, 180), True, True))
        self.assertIsNone(matching_successor(live, live, img, 1, 1, (320, 180), False, True))
        self.assertIsNone(matching_successor(live, live, img, 1, 1, (320, 180), True, False))

    def test_observed_color_halves_independent_of_log(self):
        img=Image.new('RGB',(500,400),'#e5e5e5')
        img.paste('#00ff00',(30,90,190,270)); img.paste('#ff0000',(190,90,350,270))
        self.assertEqual(texture_box(img,False,(320,180)),(30,90,350,270))
        self.assertIsNone(texture_box(img,True,(320,180)))
        self.assertIsNone(texture_box(img,False,(200,180)))
        img.paste('#ff0000',(30,90,190,270));img.paste('#00ff00',(190,90,350,270))
        self.assertEqual(texture_box(img,True,(320,180)),(30,90,350,270))
        img.paste('#e5e5e5',(40,100,140,250))
        self.assertIsNone(texture_box(img,True,(320,180)))


if __name__=='__main__':
    unittest.main()
