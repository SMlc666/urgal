#!/usr/bin/env python3
"""Offline packer for the two pinned, owner-provided original ZIPs. No upload."""
import argparse
import getpass
from hashlib import sha256
import json
import os
from pathlib import Path
import shutil
import stat
import sys
from tempfile import TemporaryDirectory
import warnings
import zipfile

# Admit only this checked-in sibling even under Python's isolated mode.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import private_release_assets as v
sys.path.pop(0)

PART_BYTES = 480 << 20  # Also fits a 512 MiB desktop attachment.


def _password():
    # getpass normally falls back to echoed input if no terminal is available.
    # Refuse that fallback before accepting any password.
    try:
        with warnings.catch_warnings():
            warnings.simplefilter("error", getpass.GetPassWarning)
            password = getpass.getpass("Existing private asset password: ")
            repeated = getpass.getpass("Repeat existing password: ")
    except (getpass.GetPassWarning, EOFError, OSError):
        raise v.Refused("PASSWORD_TERMINAL_REQUIRED") from None
    v._require(password == repeated and 0 < len(password) <= 1024 and "\0" not in password,
               "PASSWORD_UNAVAILABLE")
    return password


def _verify_roundtrip(base, plain, password):
    """Hash decrypted bytes in memory as they arrive; never emit a plaintext file."""
    from multivolumefile import MultiVolume
    from py7zr import SevenZipFile
    from py7zr.exceptions import PasswordRequired
    from py7zr.io import Py7zIO, WriterFactory

    class JoinedVolume(MultiVolume):
        # The pinned MultiVolume.read(n) stops at the current volume boundary.
        # py7zr reads exact header lengths and bounded decompressor blocks.
        def read(self, size=-1):
            v._require(type(size) is int and 0 <= size <= (64 << 20), "ROUNDTRIP_NOT_STREAMING")
            chunks, remaining = [], size
            while remaining:
                chunk = super().read(remaining)
                if not chunk:
                    break
                chunks.append(chunk)
                remaining -= len(chunk)
            return b"".join(chunks)

    class HashWriter(Py7zIO):
        def __init__(self):
            self.written = 0
            self.digest = sha256()

        def write(self, data):
            v._require(self.written + len(data) <= plain["size"], "PLAINTEXT_BOUNDS")
            self.digest.update(data)
            self.written += len(data)
            return len(data)

        def read(self, size=None):
            raise v.Refused("ROUNDTRIP_NOT_STREAMING")

        def seek(self, offset, whence=0):
            raise v.Refused("ROUNDTRIP_NOT_STREAMING")

        def seekable(self):
            return False

        def flush(self):
            pass

        def size(self):
            return self.written

    class Factory(WriterFactory):
        product = None

        def create(self, name):
            v._require(name == plain["name"] and self.product is None, "ARCHIVE_LAYOUT")
            self.product = HashWriter()
            return self.product

    try:
        with JoinedVolume(base, mode="rb") as stream:
            try:
                with SevenZipFile(stream, "r") as archive:
                    archive.list()
            except PasswordRequired:
                pass
            else:
                raise v.Refused("UNENCRYPTED_HEADER")
        factory = Factory()
        with JoinedVolume(base, mode="rb") as stream, SevenZipFile(
                stream, "r", password=password, max_extract_size=plain["size"]) as archive:
            listing = archive.list()
            v._require(archive.needs_password() and "7zAES" in archive.archiveinfo().method_names
                       and len(listing) == 1, "ARCHIVE_LAYOUT")
            member = listing[0]
            v._require(member.filename == plain["name"] and member.is_file and not member.is_symlink
                       and member.uncompressed == plain["size"], "ARCHIVE_LAYOUT")
            archive.extract(targets=[plain["name"]], factory=factory)
        v._require(factory.product is not None and factory.product.size() == plain["size"]
                   and factory.product.digest.hexdigest() == plain["sha256"], "PLAINTEXT_UNVERIFIED")
    except v.Refused:
        raise
    except Exception:
        raise v.Refused("ARCHIVE_UNVERIFIED") from None


def _manifest(stage, base, bundle, plain):
    parts = sorted(stage.iterdir())
    v._require(0 < len(parts) <= v.MAX_PARTS and 0 < PART_BYTES <= v.LIMIT_PART, "MANIFEST_PARTS")
    total, whole, rows = 0, sha256(), []
    for i, part in enumerate(parts, 1):
        v._require(part.name == f"{base.name}.{i:04d}" and part.is_file() and not part.is_symlink(),
                   "MANIFEST_PARTS")
        size, digest = 0, sha256()
        with part.open("rb") as stream:
            while chunk := stream.read(v.BLOCK):
                size += len(chunk)
                digest.update(chunk)
                whole.update(chunk)
                v._require(size <= PART_BYTES, "MANIFEST_PARTS")
        v._require(size == part.stat().st_size and size > 0, "MANIFEST_PARTS")
        total += size
        rows.append({"name": f"{bundle.part_prefix}.part{i:02d}", "size": size, "sha256": digest.hexdigest()})
    doc = {"schema": 1, "repository": v.REPOSITORY, "tag": bundle.tag,
           "ciphertext": {"size": total, "sha256": whole.hexdigest(), "parts": rows},
           "plaintext": plain}
    raw = (json.dumps(doc, separators=(",", ":")) + "\n").encode("ascii")
    v._require(len(raw) <= v.MANIFEST_LIMIT, "MANIFEST_BOUNDS")
    v._parse_manifest(raw, bundle)
    return parts, rows, raw


def pack(bundle, source, output, ask=_password):
    from multivolumefile import MultiVolume
    from py7zr import SevenZipFile, FILTER_COPY, FILTER_CRYPTO_AES256_SHA256

    v._require(bundle in (v.HY_BUNDLE, v.ENTIS_BUNDLE), "BUNDLE_UNVERIFIED")
    source, output = Path(source), Path(output)
    # Do not touch remote Windows UNC locations or any output already present.
    v._require(not source.drive.startswith("\\\\") and not output.drive.startswith("\\\\"),
               "LOCAL_PATH_REQUIRED")
    v._require(not os.path.lexists(output) and output.parent.is_dir(), "OUTPUT_UNAVAILABLE")
    owned_output = False
    try:
        with source.open("rb") as raw:
            info = os.fstat(raw.fileno())
            v._require(stat.S_ISREG(info.st_mode) and info.st_size == bundle.plain_size
                       and zipfile.is_zipfile(raw), "PLAINTEXT_PIN_UNVERIFIED")
            raw.seek(0)
            v._require(v.sha256_file(raw) == bundle.plain_sha256, "PLAINTEXT_PIN_UNVERIFIED")
            raw.seek(0)
            v._require(shutil.disk_usage(output.parent).free >= info.st_size + (64 << 20),
                       "PRIVATE_WORKSPACE_SPACE")
            password = ask()
            v._require(type(password) is str and 0 < len(password) <= 1024 and "\0" not in password,
                       "PASSWORD_UNAVAILABLE")
            plain = {"name": "payload.zip", "size": bundle.plain_size, "sha256": bundle.plain_sha256}
            with TemporaryDirectory(prefix=".urgal-pack-", dir=output.parent) as temporary:
                stage = Path(temporary)
                base = stage / "ciphertext.7z"
                # Already-compressed ZIP: store+AES directly into seekable volumes.
                # No plaintext copy, shell process, password argument or password file.
                with MultiVolume(base, mode="wb", volume=PART_BYTES) as stream, SevenZipFile(
                        stream, "w", password=password, header_encryption=True,
                        filters=[{"id": FILTER_COPY}, {"id": FILTER_CRYPTO_AES256_SHA256}]) as archive:
                    archive.writef(raw, plain["name"])
                parts, rows, manifest = _manifest(stage, base, bundle, plain)
                _verify_roundtrip(base, plain, password)
                # Reserve the final directory exclusively only after verification.
                output.mkdir(mode=0o700)
                owned_output = True
                for part, row in zip(parts, rows, strict=True):
                    part.chmod(0o600)
                    part.rename(output / row["name"])
                with v._private_file(output / "manifest.json") as writer:
                    v._require(writer.write(manifest) == len(manifest), "PRIVATE_WORKSPACE")
    except BaseException:
        if owned_output:
            shutil.rmtree(output)
        raise
    return len(rows), sha256(manifest).hexdigest()


def main(argv=None):
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("bundle", choices=("hy", "entis"))
    cli.add_argument("source", type=Path, help="owner-provided exact local ZIP")
    cli.add_argument("output", type=Path, help="new local output directory")
    args = cli.parse_args(argv)
    bundle = v.HY_BUNDLE if args.bundle == "hy" else v.ENTIS_BUNDLE
    try:
        count, pin = pack(bundle, args.source, args.output)
    except v.Refused as exc:
        print(f"PRIVATE_BUNDLE=REFUSED reason={exc}", file=sys.stderr)
        return 2
    except KeyboardInterrupt:
        print("PRIVATE_BUNDLE=REFUSED reason=CANCELLED", file=sys.stderr)
        return 2
    except Exception:
        # Filesystem and dependency errors can contain private paths/details.
        print("PRIVATE_BUNDLE=REFUSED reason=PACK_UNAVAILABLE", file=sys.stderr)
        return 2
    print(f"PRIVATE_BUNDLE=VERIFIED tag={bundle.tag} parts={count} manifest_sha256={pin}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
