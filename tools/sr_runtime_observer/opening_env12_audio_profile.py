"""Pure disposable ENV12 profile derivation, plus typed original gain checks."""
from dataclasses import dataclass
import os
from pathlib import Path
import re
import stat
import struct

from hosted_opening import diagnostic_nosync_ini
from hosted_title_mix import Refused
from native_opening_calibration import SNAP
from native_story_trigger import _heap, _read_proof
from opening_env12_audio_audit import ARMS, Profile

FIELDS = (b"VolumeBGM",b"VolumeVoice",b"VolumeRear",b"VolumeSE")
CANONICAL = re.compile(rb"(?:0|[1-9][0-9]?|100)")
FORM_REF, FORM_SLOT = 0x5DC740,0x58155C
FORM_CLASS, FORM_VTABLE = 0x583650,0x58369C
FORM_SIZE = 0x508
# Config store pairs at 41CE87,41CF1C,41D058,41CFB7.
MASTERS = (0x4A8,0x4B0,0x4C8,0x4B8)
ENV_PCT = 0x4C0
ACTIVE, POSITION, PENDING = 0xE850,0xE858,0xE860


@dataclass(frozen=True)
class Prepared:
    kind: str
    profile: Profile
    ini: bytes


def prepare(raw_full):
    """Start with the exact authored profile; return bytes, never write files."""
    if type(raw_full) is not bytes or not 0 < len(raw_full) <= 4096 or not raw_full.endswith(b"\r\n"):
        raise Refused("env_audio_profile_unverified")
    try:
        rows = diagnostic_nosync_ini(raw_full).split(b"\r\n")
    except ValueError:
        raise Refused("env_audio_profile_unverified") from None
    section = b""
    found = {}
    canonical = {field.lower():field for field in FIELDS}
    for i,row in enumerate(rows):
        key,eq,value = row.partition(b"=")
        if key.strip().startswith(b"["):
            section = key.strip().lower()
        lower = key.strip().lower()
        if lower in canonical:
            if (lower in found or section != b"[sr]" or not eq
                    or canonical[lower] != key or not CANONICAL.fullmatch(value)):
                raise Refused("env_audio_profile_unverified")
            found[lower] = i
    if set(found) != set(canonical):
        raise Refused("env_audio_profile_unverified")
    family = object()
    out = {}
    for kind in ARMS:
        se = 0 if kind == "muted" else 100
        updated = rows.copy()
        for raw,value in zip(FIELDS,(0,0,0,se)):
            updated[found[raw.lower()]] = raw+b"="+str(value).encode("ascii")
        out[kind] = Prepared(kind,Profile(family,"original",0,0,0,se,(0,0)),b"\r\n".join(updated))
    return out


def _directory(fd):
    node = os.fstat(fd)
    return stat.S_ISDIR(node.st_mode) and node.st_uid == os.geteuid() and stat.S_IMODE(node.st_mode) == 0o700


def _file_stamp(node):
    return node.st_dev,node.st_ino,node.st_ctime_ns,node.st_mtime_ns,node.st_size


def check_private_copy(run, prepared):
    """Verify only <private role run>/game/SR.ini; no writer or user-setting path."""
    root = Path(run)
    if not root.is_absolute() or type(prepared) is not Prepared:
        raise Refused("env_audio_profile_unverified")
    of_dir = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    try:
        runfd = os.open(root,of_dir)
        try:
            if not _directory(runfd):
                raise Refused("env_audio_profile_unverified")
            gamefd = os.open("game",of_dir,dir_fd=runfd)
            try:
                if not _directory(gamefd):
                    raise Refused("env_audio_profile_unverified")
                fd = os.open("SR.ini",os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK,dir_fd=gamefd)
                with os.fdopen(fd,"rb") as f:
                    node = os.fstat(f.fileno())
                    if (not stat.S_ISREG(node.st_mode) or node.st_uid != os.geteuid() or node.st_nlink != 1
                            or node.st_mode & 0o077 or not 0 < node.st_size <= 4096):
                        raise Refused("env_audio_profile_unverified")
                    data = f.read(4097)
                    current = os.stat("SR.ini",dir_fd=gamefd,follow_symlinks=False)
                    if _file_stamp(node) != _file_stamp(current) or data != prepared.ini:
                        raise Refused("env_audio_profile_unverified")
            finally:
                os.close(gamefd)
        finally:
            os.close(runfd)
    except OSError:
        raise Refused("env_audio_profile_unverified") from None


def live_controls(read,prepared,pc):
    """Require coherent original game masters and actual zero pending/active position."""
    if type(prepared) is not Prepared or pc not in (956,994):
        raise Refused("env_audio_native_profile_unverified")
    expected = (prepared.profile.bgm,prepared.profile.voice,prepared.profile.rear,prepared.profile.se,100)

    def exact(addr,n):
        data = read(addr,n)
        if type(data) is not bytes or len(data) != n:
            raise ValueError("short native control")
        return data

    def u(addr):
        return struct.unpack("<I",exact(addr,4))[0]

    def classify(sid,cursor,next_pc,kind,halted,pending):
        if (sid,cursor,next_pc,kind,halted,pending) != (1,pc,pc,1,0,0):
            return None
        if u(FORM_REF) != FORM_SLOT or u(FORM_CLASS) != FORM_VTABLE:
            return None
        form = u(FORM_SLOT)
        if not _heap(form,FORM_SIZE) or u(form) != FORM_VTABLE:
            return None
        actual = tuple(u(form+offset) for offset in (*MASTERS,ENV_PCT))
        pair = struct.unpack("<ii",exact(SNAP+(PENDING if pc == 956 else POSITION),8))
        selected = u(SNAP+ACTIVE)==12
        if (actual != expected or pair != (0,0) or selected != (pc == 994)
                or u(FORM_SLOT) != form or u(form) != FORM_VTABLE):
            return None
        # The identity must also survive the source/code-hash lease.
        return form,actual,pair,selected

    if _read_proof(read,classify) is None:
        raise Refused("env_audio_native_profile_unverified")
