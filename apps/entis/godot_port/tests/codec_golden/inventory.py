#!/usr/bin/env python3
"""Private, read-only census of codec inputs, not a compatibility result."""
import argparse
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import struct

MAGIC = b"Entis\x1a\0\0"
ACTIVE = ("data1.noa", "data2.noa", "sound.noa", "voice.noa",
          "system/frame.noa", "system/option.noa", "system/title.noa", "opening.mei")
MEDIA = {"eri", "mio", "mei"}
MAX_ASSET = 128 << 20
MAX_RECORDS = 200_000


class Span:
    """An offset-bounded view that never materializes an archive entry implicitly."""

    def __init__(self, stream, start, size):
        self.stream = stream
        self.start = start
        self.size = size

    def sub(self, offset, size):
        if not 0 <= offset <= self.size or not 0 <= size <= self.size - offset:
            raise ValueError(f"bytes outside section at {self.start}+{offset}")
        return Span(self.stream, self.start + offset, size)

    def read(self, offset, size):
        where = self.sub(offset, size)
        self.stream.seek(where.start)
        data = self.stream.read(size)
        if len(data) != size:
            raise ValueError(f"short read at {where.start}")
        return data

    def unpack(self, fmt, offset=0):
        return struct.unpack(fmt, self.read(offset, struct.calcsize(fmt)))

    def sha256(self):
        h = hashlib.sha256()
        for i in range(0, self.size, 1 << 20):
            h.update(self.read(i, min(self.size - i, 1 << 20)))
        return h.hexdigest()

    def dump(self, out):
        for i in range(0, self.size, 1 << 20):
            out.write(self.read(i, min(self.size - i, 1 << 20)))


def sections(span, offset=0):
    count = 0
    while offset < span.size:
        count += 1
        if count > MAX_RECORDS:
            raise ValueError("excessive section count")
        tag, length = span.unpack("<8sQ", offset)
        value = span.sub(offset + 16, length)
        yield tag.split(b"\0", 1)[0].rstrip(b" ").decode("ascii"), value
        offset += 16 + length


def unique_table(span, offset=0):
    table = {}
    for key, value in sections(span, offset):
        if key in table:
            raise ValueError(f"duplicate header section {key!r}")
        table[key] = value
    return table


def section_required(table, name, minimum):
    if name not in table or table[name].size < minimum:
        raise ValueError(f"missing or short {name}")
    return table[name]


def noa_entries(blob):
    if blob.read(0, 12) != MAGIC + b"\0\x04\0\x02" or blob.read(16, 18) != b"ERISA-Archive file":
        raise ValueError("wrong NOA header")
    indices = []
    for tag, sec in sections(blob, 64):
        if tag != "DirEntry":
            continue
        count, = sec.unpack("<I")
        if count > MAX_RECORDS:
            raise ValueError("excessive archive entry count")
        start = 4
        for _ in range(count):
            unpacked, flags, encoding, relative, _, extra = sec.unpack("<QIIQ8sI", start)
            start += 36
            if flags & 0x70:
                start += extra
            size, = sec.unpack("<I", start)
            if size > 1 << 20:
                raise ValueError("oversized archive name")
            start += 4
            name = sec.read(start, size).split(b"\0", 1)[0].decode("cp932", "backslashreplace")
            start += size
            if flags in (0x10, 0x20, 0x40):  # directory/control
                continue
            extension = name.replace("\\", "/").rpartition(".")[2].lower()
            if extension not in MEDIA:
                continue
            payload = sec.start - blob.start - 16 + relative
            marker, stored = blob.unpack("<8sQ", payload)
            if marker != b"filedata" or stored > MAX_ASSET or unpacked > MAX_ASSET:
                raise ValueError("inaccessible media entry")
            if encoding == 0 and stored < unpacked:
                raise ValueError("short raw media entry")
            indices.append((name, extension, blob.sub(payload + 16, stored), encoding, unpacked))
    return indices


def media_info(blob, kind, *, detail=True):
    if blob.read(0, 8) != MAGIC:
        raise ValueError("wrong Entis media signature")
    expected = {"eri": b"Entis Rasterized Image", "mio": b"Music Interleaved and Orthogonal",
                "mei": b"Moving Entis Image"}[kind]
    if blob.read(16, len(expected)) != expected:
        raise ValueError(f"expected {kind} container description")
    if blob.unpack("<I", 8) != (0x03000100,):
        raise ValueError("unrecognized Entis media container identifier")
    outer = unique_table(blob, 64)
    header = unique_table(section_required(outer, "Header", 16))
    stream = section_required(outer, "Stream", 16)
    report = {}
    if kind in {"eri", "mei"}:
        image = section_required(header, "ImageInf", 68)
        version, transform, arch, fmt, width, height, bits = image.unpack("<IIIIiiI")
        if width <= 0 or not height:
            raise ValueError("invalid image dimensions")
        file_hdr = header.get("FileHdr")
        declared = dict(zip(("file_header_version", "contained_flags", "key_frame_interval",
                             "declared_frames", "duration_ms"), file_hdr.unpack("<IIIII"))) if file_hdr and file_hdr.size >= 20 else {}
        report["video"] = dict(version=version, transformation=transform, architecture=arch, format=fmt,
                               width=width, signed_height=height, bits=bits, **declared)
        description = header.get("descript")
        reference = b"#reference-file"
        report["video"]["external_reference_marker"] = (
            description is not None and any(x in description.read(0, min(1 << 20, description.size))
                for x in (reference, b"".join(bytes((x, 0)) for x in reference))))
        report["video"]["blocking_degree"], = image.unpack("<I", 52)
        report["video"]["sampling"], = image.unpack("<I", 32)
    if kind in {"mio", "mei"}:
        audio = section_required(header, "SoundInf", 40)
        report["audio"] = dict(zip(
            ("version", "transformation", "architecture", "channels", "sample_rate", "blockset_count",
             "subband_degree", "declared_samples", "lapped_degree", "bits"), audio.unpack("<10I")))
    video, chunks, synopsis = [], [], Counter()
    for index, (tag, sec) in enumerate(sections(stream)):
        synopsis[tag] += 1
        if tag in {"ImageFrm", "DiffeFrm"}:
            version, flags, encode_type, bit_count = sec.unpack("<4B")
            picture = "I" if tag == "ImageFrm" else ("B" if flags & 2 else "P")
            row = dict(stream_section=index, picture=picture, version=version, flags=flags,
                       encode_type=encode_type, bit_count=bit_count, compressed_bytes=sec.size)
            video.append(row)
        elif tag == "SoundStm":
            version, flags, reserved, samples = sec.unpack("<BBHI")
            chunks.append(dict(stream_section=index, version=version, flags=flags, reserved=reserved,
                               samples=samples, compressed_bytes=sec.size - 8))
    report["stream_sections"] = dict(synopsis)
    if "video" in report:
        report["video"]["stored_picture_kinds"] = dict(Counter(x["picture"] for x in video))
        report["video"]["frame_coding"] = [
            dict(version=k[0], flags=k[1], encode_type=k[2], bit_count=k[3], occurrences=v)
            for k, v in sorted(Counter((x["version"], x["flags"], x["encode_type"], x["bit_count"])
                                      for x in video).items())]
        if detail:
            report["stored_frames"] = video
    if "audio" in report:
        report["audio"]["chunk_count"] = len(chunks)
        report["audio"]["chunk_samples_sum"] = sum(x["samples"] for x in chunks)
        report["audio"]["chunk_coding"] = [
            dict(version=k[0], flags=k[1], reserved=k[2], occurrences=v)
            for k, v in sorted(Counter((x["version"], x["flags"], x["reserved"]) for x in chunks).items())]
        if detail:
            report["sound_chunks"] = chunks
    return report


def scan(root, media_files, label):
    files, rows, gaps = [], [], []
    for relative in media_files:
        path = (root / relative).resolve(strict=True)
        if not path.is_relative_to(root) or not path.is_file():
            raise ValueError("input must stay inside the selected resource root")
        with path.open("rb") as stream:
            blob = Span(stream, 0, os.fstat(stream.fileno()).st_size)
            files.append(dict(file=relative, bytes=blob.size, sha256=blob.sha256()))
            if path.suffix.lower() == ".noa":
                entries = noa_entries(blob)
            else:
                entries = [(None, path.suffix.lower()[1:], blob, 0, blob.size)]
            for index, (name, kind, stored, encoding, unpacked) in enumerate(entries):
                row = dict(container=relative, media_index=index, entry=name, format=kind,
                           stored_bytes=stored.size, stored_sha256=stored.sha256(),
                           archive_encoding=encoding, unpacked_bytes=unpacked)
                rows.append(row)
                if encoding != 0:
                    gaps.append(dict(container=relative, media_index=index, reason="compressed archive member; inner scan not performed"))
                    continue
                payload = stored.sub(0, unpacked)
                row["input_sha256"] = row["stored_sha256"] if stored.size == unpacked else payload.sha256()
                try:
                    row["metadata"] = media_info(payload, kind, detail=kind == "mei")
                except (ValueError, struct.error) as e:
                    gaps.append(dict(container=relative, media_index=index, reason=str(e)))
    return dict(schema="entis.codec.input-inventory.v1", scope=label, inputs=files, media=rows, metadata_gaps=gaps)


def summarize(inventory):
    variants = {}
    gaps = Counter()
    gap_labels = {(x["container"], x["media_index"]): x["reason"] for x in inventory["metadata_gaps"]}
    eri_fields = ("version", "transformation", "architecture", "format", "bits", "blocking_degree", "sampling")
    mio_fields = ("version", "transformation", "architecture", "channels", "sample_rate", "bits")
    variant_fields = {"eri": eri_fields, "mio": mio_fields}
    counts = {"eri": Counter(), "mio": Counter()}
    for row in inventory["media"]:
        kind = row["format"]
        if "metadata" not in row:
            gaps[(kind, gap_labels[(row["container"], row["media_index"])])] += 1
            continue
        meta = row["metadata"]
        if kind == "mei":
            variants.setdefault("mei", []).append(dict(file=row["container"], video=meta["video"],
                                                      audio=meta["audio"], stream_sections=meta["stream_sections"]))
        else:
            header = meta["video" if kind == "eri" else "audio"]
            counts[kind][tuple(header[key] for key in variant_fields[kind])] += 1
    for kind, count in counts.items():
        variants[kind] = [dict(zip(variant_fields[kind], key), inputs=n) for key, n in sorted(count.items())]
    return dict(schema="entis.codec.input-census.v1", scope=inventory["scope"], inputs=inventory["inputs"],
                media=dict(sorted(Counter(x["format"] for x in inventory["media"]).items())), variants=variants,
                metadata_gaps=[dict(format=kind, reason=reason, inputs=n) for (kind, reason), n in sorted(gaps.items())],
                full_media_parity=False)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("game_root", type=Path)
    p.add_argument("--output", type=Path, required=True, help="new file in private scratch")
    p.add_argument("--input", action="append", help="relative input override (repeatable)")
    p.add_argument("--scope", default="active-mount", help="provenance label; not a decoder result")
    p.add_argument("--summary", action="store_true", help="only write provenance, counts, and format variants")
    args = p.parse_args()
    root = args.game_root.resolve(strict=True)
    if args.output.resolve().is_relative_to(root):
        p.error("output cannot be inside original resource root")
    inventory = scan(root, args.input or ACTIVE, args.scope)
    with args.output.open("x", encoding="utf-8") as out:
        json.dump(summarize(inventory) if args.summary else inventory, out, indent=2, ensure_ascii=True)
        out.write("\n")
    print(json.dumps(dict(media=dict(Counter(x["format"] for x in inventory["media"])),
                         metadata_gaps=len(inventory["metadata_gaps"]), full_media_parity=False), sort_keys=True))


if __name__ == "__main__":
    main()
