#!/usr/bin/env python3
"""Check actual generated APK/native ELF bytes; no APK or game is synthesized."""
import argparse
from hashlib import sha256
from pathlib import Path, PurePosixPath
import re
import struct
import subprocess
import sys
from zipfile import ZipFile

MACHINES = {"arm64-v8a": 183, "x86_64": 62}
ADAPTER = "liburgal_android_adapter.so"
PAGE = 16384
PACKAGE = "org.urgal.player.preview.native2"


def require(value, message):
    if not value:
        raise ValueError(message)


def check_elf(abi, raw, name):
    require(abi in MACHINES, f"unsupported ELF ABI {abi}")
    require(len(raw) >= 64 and raw[:7] == b"\x7fELF\x02\x01\x01", f"not ELF64 little-endian: {name}")
    kind, machine = struct.unpack_from("<HH", raw, 16)
    require(kind == 3 and machine == MACHINES[abi], f"wrong shared-object type/ABI: {name}")
    phoff = struct.unpack_from("<Q", raw, 32)[0]
    ehsize, stride, count = struct.unpack_from("<HHH", raw, 52)
    require(ehsize == 64 and stride == 56 and count > 0 and phoff >= 64 and phoff + stride * count <= len(raw), f"invalid program headers: {name}")
    loads = 0
    for i in range(count):
        kind, _, offset, address, _, size, memsz, alignment = struct.unpack_from("<IIQQQQQQ", raw, phoff + i * stride)
        require(kind != 3, f"unexpected ELF interpreter: {name}")
        if kind == 1:
            require(alignment >= PAGE and alignment & (alignment - 1) == 0 and (address - offset) % PAGE == 0 and size <= memsz and offset + size <= len(raw), f"invalid 16 KiB PT_LOAD: {name}")
            loads += 1
    require(loads > 0, f"missing PT_LOAD: {name}")
    print(f"{name}: abi={abi} PT_LOAD={loads} sha256={sha256(raw).hexdigest()}")


def command(args):
    return subprocess.run([str(a) for a in args], check=True, timeout=45, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True).stdout


def check_jni_symbols(nm_output, profile):
    require(profile in {"demo", "ethornell-generated", "combined-generated"}, "unknown JNI build profile")
    methods = ["Close", "Draw", "Invalidate", "Retire", "Start"]
    if profile in {"ethornell-generated", "combined-generated"}:
        methods.append("StartEthornell")
    if profile == "combined-generated":
        methods.append("StartEntis")
    prefix = "Java_org_urgal_player_preview_native2_NativeGeneratedBridge_native"
    expected = sorted(prefix + method for method in methods)
    actual = sorted(line.split()[-1] for line in nm_output.splitlines()
                    if line.split() and line.split()[-1].startswith("Java_"))
    require(actual == expected, f"unexpected defined JNI symbol set: profile={profile}")
    return len(expected)


def check_apk(apk, libs, sdk, profile="demo"):
    build = sdk / "build-tools/36.0.0"
    signer = command([build / "apksigner", "verify", "--verbose", "--print-certs", apk])
    require("Verified using v2 scheme (APK Signature Scheme v2): true" in signer or "Verified using v3 scheme (APK Signature Scheme v3): true" in signer, "APK lacks verified v2/v3 signing")
    print(signer.strip())
    print(command([build / "zipalign", "-c", "-P", "16", "-v", "4", apk]).strip())
    analyzer = sdk / "cmdline-tools/latest/bin/apkanalyzer"
    require(command([analyzer, "manifest", "application-id", apk]).strip() == PACKAGE, "unexpected APK package")
    perms = command([analyzer, "manifest", "permissions", apk]).splitlines()
    # Generated release requires no storage/media capability. Flutter's
    # standard non-storage internal permissions are reported, not hidden.
    require(not any(re.search(r"EXTERNAL_STORAGE|READ_MEDIA_|MANAGE_MEDIA|MANAGE_DOCUMENTS", p) for p in perms), f"unexpected storage/media permissions: {perms}")
    print("manifest_permissions=" + repr(perms))
    ndk_nm = sdk / "ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-nm"
    require(ndk_nm.is_file(), "missing exact NDK symbol checker")
    with ZipFile(apk) as archive:
        names = archive.namelist()
        require(len(names) == len(set(names)), "duplicate APK entries")
        require(archive.testzip() is None, "APK entry CRC failure")
        selected = set()
        for name in names:
            path = PurePosixPath(name)
            require(not path.is_absolute() and ".." not in path.parts, f"unsafe APK path {name}")
            require(path.suffix.lower() not in {".pck", ".csx", ".exe", ".arc", ".noa", ".eri", ".wav", ".mp3", ".ogg", ".mid"}, f"unexpected game/media asset {name}")
            if path.suffix == ".so":
                require(len(path.parts) == 3 and path.parts[0] == "lib" and path.parts[1] in MACHINES, f"unexpected native library path {name}")
                abi = path.parts[1]
                raw = archive.read(name)
                check_elf(abi, raw, name)
                if path.name == ADAPTER:
                    require(raw == (libs / abi / ADAPTER).read_bytes(), f"APK adapter differs from exact built binary for {abi}")
                    # These exact bytes were already cross-built. Verify
                    # the actual exported JNI methods at APK acceptance too.
                    check_jni_symbols(command([ndk_nm, "-D", "--defined-only", libs / abi / ADAPTER]), profile)
                    selected.add(abi)
        require(selected == set(MACHINES), "missing native adapter ABI")
        for abi in MACHINES:
            require(f"lib/{abi}/libflutter.so" in names and f"lib/{abi}/libapp.so" in names, f"missing release Flutter libraries for {abi}")
    print(f"ANDROID_GENERATED_APK_JNI=PASS profile={profile} abis=2 symbols={ {'demo': 5, 'ethornell-generated': 6, 'combined-generated': 7}[profile] }")
    print(f"ANDROID_GENERATED_APK=PASS abis=2 sha256={sha256(apk.read_bytes()).hexdigest()}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--jni", choices=("demo", "ethornell-generated", "combined-generated"))
    parser.add_argument("--profile", choices=("demo", "ethornell-generated", "combined-generated"), default="demo")
    parser.add_argument("--elf", nargs=2, metavar=("ABI", "PATH"))
    parser.add_argument("--apk", type=Path)
    parser.add_argument("--libs", type=Path)
    parser.add_argument("--sdk", type=Path)
    args = parser.parse_args()
    if args.jni:
        require(not any((args.elf, args.apk, args.libs, args.sdk)), "--jni is exclusive")
        count = check_jni_symbols(sys.stdin.read(), args.jni)
        print(f"ANDROID_ADAPTER_JNI=PASS profile={args.jni} symbols={count}")
    elif args.elf:
        require(not any((args.apk, args.libs, args.sdk)), "--elf is exclusive")
        abi, name = args.elf
        check_elf(abi, Path(name).read_bytes(), name)
    else:
        require(args.apk and args.libs and args.sdk, "expected actual APK, exact built lib directory and SDK")
        check_apk(args.apk, args.libs, args.sdk, args.profile)


if __name__ == "__main__":
    main()
