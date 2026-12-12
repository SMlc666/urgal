#!/usr/bin/env python3
"""Verify original writer-authored LOT+PCM16 without a game asset or audio device."""
import argparse
import hashlib
import json
from pathlib import Path
import struct
import tempfile

from build_mio_oracle import ARCHIVE_SHA256, ORACLE_ID
from compare import WIBO_BIN, check_pin
from compare_audio import extract_case
from witness_sdk_lot_playback import compare_port, verify_packets
from witness_sdk_formats import FILTERS, playback, run

HERE = Path(__file__).resolve().parent


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("wibo", "generator", "oracle-player", "oracle-pcm", "oracle-pcm-metadata",
                 "candidate", "work-root"):
        parser.add_argument(f"--{name}", type=lambda s: Path(s).resolve(strict=True), required=True)
    parser.add_argument("--guarded-core", action="store_true",
                        help="exercise the explicitly enabled standalone core API")
    args = parser.parse_args()
    check_pin(args.wibo, WIBO_BIN)
    pin = json.loads(args.oracle_pcm_metadata.read_text())
    if (pin["id"], pin["package_sha256"]) != (ORACLE_ID, ARCHIVE_SHA256):
        raise ValueError("Expected the pinned independent MIO SDK oracle")
    check_pin(args.oracle_pcm, pin["executable_sha256"])
    witness = json.loads((HERE / "reference_sdk_lot_soundtrack_v1.json").read_text())
    with tempfile.TemporaryDirectory(dir=args.work_root, prefix="entis-lot-soundtrack-") as tmp:
        work = Path(tmp)
        (work / "sdk-profile.bin").write_bytes(struct.pack("<I", witness["id"]))
        authored = run((args.wibo, args.generator), work, check=True, capture_output=True)
        if authored.stderr.decode().strip() != witness["name"]:
            raise ValueError("Original SDK author selected the wrong control")
        media = (work / "sdk-generated-media").rename(work / "authored-lot.mei")
        check_pin(media, witness["sha256"])
        verify_packets(media, witness)

        record, chunks, plan, pcm, _, _ = extract_case(work, media.name, work, 0)
        audio = record["audio"]
        if (audio["channels"], audio["sample_rate"], audio["bits"], audio["declared_samples"])                 != (1, 32000, 16, 11200):
            raise ValueError("Original SDK audio declaration changed")
        if [dict(version=c["version"], flags=c["flags"], samples=c["samples"],
                 bytes=c["compressed_bytes"]) for c in chunks] != witness["sound"]:
            raise ValueError("Original SDK audio packet timing/layout changed")
        run((args.oracle_pcm, plan, pcm), work, check=True, capture_output=True)
        original_pcm = pcm.read_bytes()
        author_pcm = b"".join(struct.pack("<h", i * 197 % 16384 - 8192) for i in range(11200))
        if original_pcm != author_pcm or hashlib.sha256(original_pcm).hexdigest() != witness["pcm_sha256"]:
            raise ValueError("Lossless original SDK PCM no longer matches the authored samples")
        route = ("--guarded-core",) if args.guarded_core else ()
        port_pcm = run((args.candidate, media, "0", "--pcm16") + route, work,
                       check=True, capture_output=True).stdout
        if port_pcm != original_pcm:
            raise ValueError("Original vs candidate PCM mismatch")
        print("LOT RGB 411, mono 32000 Hz PCM16: 4/4 chunks, 11200 samples exact")

        for flags in FILTERS:
            golden = playback(witness, flags, media, args, work)
            if golden != witness["profiles"][str(flags)]:
                raise ValueError("Original sequential SDK RGB capture changed")
            fail = compare_port(args.candidate, media, flags, witness["info"], golden, work,
                                guard=args.guarded_core)
            if fail:
                raise ValueError(f"Original vs candidate RGB mismatch (mode {flags}): {fail}")
            print(f"LOT soundtrack movie flags={flags}: 7/7 display and reference RGB exact")


if __name__ == "__main__":
    main()
