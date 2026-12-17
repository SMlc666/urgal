"""Generated-only, independently observed custom Wine RGB565 comparison."""
from contextlib import redirect_stderr, redirect_stdout
from hashlib import sha256
import io
import os
from pathlib import Path
import re
import signal
import stat
import subprocess
import sys
from tempfile import TemporaryDirectory

from cold_marker import CAP, marker_rva

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import check_wine_ddraw as visual
import observe
from ddraw_cooperative_receipt import CREATION_TAG_REFUSAL, LAYOUT_FAILURES, valid_lifetime

BASE = Path("/run/urgal-ddraw-visual")
WIN = "usr/lib/i386-linux-gnu/wine/i386-windows"
UNIX = "usr/lib/i386-linux-gnu/wine/i386-unix"
MODULE = f"{WIN}/wined3d.dll"
LOADER, SERVER = "usr/lib/wine/wine", "usr/lib/wine/wineserver32"
FILES = frozenset((MODULE, f"{WIN}/ddraw.dll", f"{WIN}/ntdll.dll", f"{WIN}/wineboot.exe",
                   f"{UNIX}/winex11.so", LOADER, SERVER))
VERSION = b"9.0~repack-4build3:i386:ii \n"
RESULTS = frozenset(("next_color", "retained_black", "stage4_pixels_unverified", "stage4_worker_unverified",
                     "wrong_module", "wrong_window", "not_observed"))
SOURCE_KINDS = frozenset(("source_next_color", "source_prior_black", "source_other"))
ACTIVE_REASONS = frozenset((
    "verified", "marker_invalid", "unexpected_channel", "arm_unverified", "markers_absent", "marker_partial",
    "worker_unjoined", "phase_unjoined", "marker_unjoined", "destination_unowned", "copy_failed",
    "sysmem_invalid", "channel_unconfigured", "trace_incomplete", "backend_overflow", "trace_partial",
)) | {"layout_" + item for item in LAYOUT_FAILURES}
STAGE_REASONS = {tag: category for category, tags in (
    ("fixture_arm", ("source_probe_arm", "custom_channel_inherited", "custom_source_runtime_required",
                     "custom_disabled_detail")),
    ("fixture_receipt", ("fixture_ready_missing", "public_api_receipt_unverified", "receipt_bounds",
                         "fixture_receipt_order", "unknown_refusal")),
    ("owner", ("fixture_hwnd", "trace_wrong_window", "trace_ambiguous_window", "custom_receiver_unverified",
               "owned_receiver_changed", "exclusive_binding_unverified")),
    ("route", ("unexpected_exact_route", "expected_exact_route_unobserved")),
    ("optical", ("destination_pixels_unobserved", "custom_owned_drawables_disagree",
                 "destination_or_route_unstable")),
    ("trace_incomplete", ("trace_incomplete",)),
    ("module_identity", ("custom_module_identity",)),
) for tag in tags}
PRIVATE_ERRORS = (OSError, ValueError, RuntimeError, subprocess.SubprocessError)


def checked_file(path, *, uid, mode=None, cap=CAP):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as stream:
        item = os.fstat(stream.fileno())
        if (not stat.S_ISREG(item.st_mode) or item.st_uid != uid or item.st_nlink != 1
                or item.st_mode & 0o022 or (mode is not None and stat.S_IMODE(item.st_mode) != mode)
                or not 0 < item.st_size <= cap):
            raise ValueError("file_custody")
        data = stream.read(cap+1)
        seen = path.stat(follow_symlinks=False)
        if len(data) != item.st_size or (seen.st_dev,seen.st_ino) != (item.st_dev,item.st_ino):
            raise ValueError("file_changed")
        return data


def parse_manifest(data):
    if type(data) is not bytes or len(data)>4096 or not data.endswith(b"\n"):
        raise ValueError("manifest")
    result = {}
    for line in data.splitlines():
        row = re.fullmatch(rb"([a-f0-9]{64})  ([a-zA-Z0-9/._-]+)",line)
        if not row:
            raise ValueError("manifest")
        path = row[2].decode("ascii")
        if path not in FILES or path in result:
            raise ValueError("manifest")
        result[path] = row[1].decode("ascii")
    if set(result) != FILES:
        raise ValueError("manifest")
    return result


class Runtime:
    loader, server = f"/{LOADER}", f"/{SERVER}"

    def __init__(self):
        if os.geteuid() == 0:
            raise ValueError("unprivileged_fixture")
        base = BASE.stat(follow_symlinks=False)
        if not stat.S_ISDIR(base.st_mode) or base.st_uid != 0 or stat.S_IMODE(base.st_mode) != 0o755:
            raise ValueError("manifest_owner")
        self.manifest = parse_manifest(checked_file(BASE/"critical.sha256",uid=0,mode=0o444,cap=4096))
        self.verify_package()
        self.fixture = None
        self.digest = None

    def verify_package(self):
        query = subprocess.run(
            ["/usr/bin/dpkg-query","-W","-f=${Version}:${Architecture}:${db:Status-Abbrev}\\n",
             "libwine:i386","wine32:i386"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
             stderr=subprocess.DEVNULL, timeout=4, check=True)
        if query.stdout != VERSION * 2:
            raise ValueError("package_identity")
        for path,digest in self.manifest.items():
            if sha256(checked_file(Path("/")/path,uid=0)).hexdigest() != digest:
                raise ValueError("package_changed")

    def compile_fixture(self, root):
        data = checked_file(Path("/")/MODULE,uid=0)
        if sha256(data).hexdigest() != self.manifest[MODULE]:
            raise ValueError("package_changed")
        rva = marker_rva(data)
        self.fixture = root/"wine-ddraw.exe"
        subprocess.run(["/usr/bin/i686-w64-mingw32-gcc","-std=c11","-Wall","-Wextra","-Werror","-O2",
                        "-mwindows",f"-DURGAL_CUSTOM_VISUAL_MARKER_RVA={rva}","-o",self.fixture,
                        HERE.parent/"wine_ddraw_fixture.c","-lddraw","-ldxguid","-luser32"],
                       stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,
                       timeout=30,check=True)
        self.fixture.chmod(0o500)
        self.digest = sha256(checked_file(self.fixture,uid=os.geteuid(),mode=0o500)).hexdigest()
        return self.fixture

    def verify_fixture(self, fixture):
        self.verify_package()
        if (fixture != self.fixture or
                sha256(checked_file(fixture,uid=os.geteuid(),mode=0o500)).hexdigest() != self.digest):
            raise ValueError("fixture_identity")


def refusal(exc):
    reason = str(exc) if type(exc) is visual.StageError else ""
    if reason == "custom_module_identity":
        return "wrong_module"
    if reason in ("fixture_hwnd","trace_wrong_window","trace_ambiguous_window","custom_receiver_unverified"):
        return "wrong_window"
    return "not_observed"


def paired(run_profile):
    done = {}
    for name in ("positive","nosync"):
        try:
            row = run_profile(name)
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as exc:
            row = refusal(exc)
        done[name] = row if type(row) is str and row in RESULTS else "not_observed"
        observe.STOP.checkpoint()
    qualified = done == {"positive":"retained_black","nosync":"next_color"}
    return done, "REPRODUCED_DISABLED" if qualified else "NOT_COMPARABLE"


def private_environment():
    # This explicit generated-only runner is not a developer desktop runner.
    if os.environ.get("GITHUB_ACTIONS") != "true" or os.geteuid() == 0:
        raise ValueError("disposable_actions_only")
    temp = Path(os.environ["RUNNER_TEMP"])
    home = Path(os.environ["HOME"])
    for path in (temp,home):
        seen = path.stat(follow_symlinks=False)
        if (not path.is_absolute() or path.resolve(strict=True) != path
                or not stat.S_ISDIR(seen.st_mode) or seen.st_uid != os.geteuid() or seen.st_mode & 0o022):
            raise ValueError("disposable_workspace")
    os.environ.clear()
    # Do not pass TMPDIR to Noble Wine: its fallback may free a borrowed
    # secure_getenv pointer. Restrict Wine to the packaged loader/server.
    os.environ.update(PATH="/usr/bin:/bin",HOME=str(home),LC_ALL="C",WINEARCH="win32",
                      WINEDEBUG="-all",WINEDLLOVERRIDES="mscoree,mshtml=",
                      WINELOADER=Runtime.loader,WINESERVER=Runtime.server)
    return temp


def active_result(run_profile, name):
    try:
        row = run_profile(name,cooperative=True)
    except PRIVATE_ERRORS as exc:
        tag = str(exc) if type(exc) is visual.StageError else None
        if tag is not None:
            reason = STAGE_REASONS.get(tag, "fixture_api" if tag in visual.BLOCKS else "internal")
        elif type(exc) is subprocess.TimeoutExpired:
            reason = "subprocess_timeout"
        elif type(exc) is subprocess.CalledProcessError:
            reason = "subprocess_exit"
        elif type(exc) is ValueError and str(exc) in ("package_changed","package_identity","fixture_identity",
                                                       "file_custody","file_changed"):
            reason = "custody"
        elif isinstance(exc, OSError):
            reason = "io"
        else:
            reason = "internal"
        return refusal(exc), "source_unverified", reason
    if type(row) is tuple and len(row) in (3,4) and all(type(value) is str for value in row[:3]):
        optical,source,reason = row[:3]
        if len(row) == 4 and (name != "positive" or reason != CREATION_TAG_REFUSAL
                              or not valid_lifetime(row[3])):
            return "not_observed", "source_unverified", "invalid_result"
        if optical in RESULTS and ((reason == "verified" and
                (source in SOURCE_KINDS if name == "positive" else source == "channel_quiet"))
                or (reason in ACTIVE_REASONS - {"verified"} and source == "source_unverified")):
            return row
    return "not_observed", "source_unverified", "invalid_result"


def controlled_source(run_profile, report, report_lifetime):
    # Each profile is independently actionable. Do not silently discard
    # the negative arm after a positive refusal; STOP still wins.
    rows = {}
    for name in ("positive","nosync"):
        observe.STOP.checkpoint()
        rows[name] = active_result(run_profile,name)
        optical,source,reason = rows[name][:3]
        if reason == "verified" and optical != ("retained_black" if name == "positive" else "next_color"):
            # A trace witness is not an accepted source result when the
            # parallel optical control changed.
            source,reason = "source_unverified","optical"
        report(name,optical,source,reason)
        observe.STOP.checkpoint()
    positive,nosync = rows["positive"],rows["nosync"]
    if positive[0] == "next_color" or nosync[0] == "retained_black":
        return "probe_perturbation"
    if positive[0] != "retained_black" or nosync != ("next_color","channel_quiet","verified"):
        return "source_unverified"
    if len(positive) == 4:
        report_lifetime(*positive[3])
    return positive[1] if positive[1] in SOURCE_KINDS else "source_unverified"

def source_after_disabled(run_sequence):
    """One exact package, all disabled controls first, then separate prefixes."""
    sequences = ("baseline","no-withhold")
    off = {sequence:paired(lambda name: run_sequence(sequence,name)) for sequence in sequences}
    on = {sequence:"not_run_disabled_control" for sequence in sequences}
    if all(comparison == "REPRODUCED_DISABLED" for _,comparison in off.values()):
        for sequence in sequences:
            observe.STOP.checkpoint()
            on[sequence] = controlled_source(
                lambda name, *, cooperative: run_sequence(sequence,name,cooperative=cooperative),
                lambda name,pixels,source,reason: print(
                    f"SYNTH_CUSTOM_DDRAW_ACTIVE={sequence}:{name}:{pixels}:{source}:{reason}", flush=True),
                lambda birth,active: print(
                    f"SYNTH_CUSTOM_DDRAW_LIFETIME={sequence}:positive:{birth}:{active}", flush=True))
    return off,on


def main(argv):
    if argv not in ([],["--no-withhold"],["--cooperative"]):
        return 2
    cooperative = argv == ["--cooperative"]
    sequences = ("baseline","no-withhold") if cooperative else ("no-withhold" if argv else "baseline",)
    off = {sequence:({"positive":"not_observed","nosync":"not_observed"},"NOT_COMPARABLE")
           for sequence in sequences}
    on = {sequence:"not_run_disabled_control" for sequence in sequences}
    try:
        temp = private_environment()
        observe.enable_subreaper()
        signal.signal(signal.SIGTERM,observe.interrupted)
        runtime = Runtime()
        with TemporaryDirectory(prefix="urgal-custom-visual-",dir=temp) as work:
            root=Path(work)
            fixture=runtime.compile_fixture(root)

            def run_sequence(sequence,name,*,cooperative=False):
                child = root/f"{sequence}-{name}-{'on' if cooperative else 'off'}"
                child.mkdir(mode=0o700)
                with (child/"fixture.log").open("x") as log, redirect_stdout(log), redirect_stderr(log):
                    row = visual.collect(child,fixture,name,sequence,detail=True,private_runtime=runtime,
                                         cooperative=cooperative)
                    runtime.verify_fixture(fixture)
                    return row

            if cooperative:
                off,on = source_after_disabled(run_sequence)
            else:
                sequence, = sequences
                off[sequence] = paired(lambda name: run_sequence(sequence,name))
    except (KeyError, OSError, ValueError, RuntimeError, subprocess.SubprocessError):
        pass
    for sequence in sequences:
        rows,comparison = off[sequence]
        for name in ("positive","nosync"):
            print(f"SYNTH_CUSTOM_DDRAW={sequence}:{name}:{rows[name]}")
        print(f"SYNTH_CUSTOM_DDRAW_BASELINE={sequence}:{comparison}")
        if cooperative:
            print(f"SYNTH_CUSTOM_DDRAW_SOURCE={sequence}:{on[sequence]}")
    if cooperative:
        return 0 if all(row in SOURCE_KINDS for row in on.values()) else 1
    return 0 if all(comparison == "REPRODUCED_DISABLED" for _,comparison in off.values()) else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
