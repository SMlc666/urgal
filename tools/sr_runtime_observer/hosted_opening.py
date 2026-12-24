"""Standard hosted opening entry. No game content or private values in output."""
import contextlib
import errno
from enum import Enum, IntEnum
import hashlib
import hmac
import io
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import signal
import stat
import struct
import subprocess
import sys
import tempfile
import time
import zipfile
import zlib

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
FIXED_PINS = HERE / "hosted_opening_pins.json"
DRIVER = HERE / "opening_first_route.py"
WAIT_EXTRACTOR = HERE / "extract_opening_wait.gd"
REFS = {"title.png", "pause.png", "wait.png", "wait_atlas.png"}
# This exact, already pinned release has one additional outer directory.
# Do not infer allowed depth from a newly supplied pin or reference archive.
TWO_WRAPPER_ORIGINAL_SHA256 = "ce1b10491809e2fcf4a27e8cbaf798e0427d3c8344b6e9caf78ff8eceb496dc6"
ORIGINAL_WINDOW_INI = "2b982adc2d84f9a14a2632b4a68e81390a13e3268983dad0ad973d513e923a6d"
ORIGINAL_PE = "2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f"
EXPECTED_CHECKPOINTS = ["title", "loading", "rain", "letter", "visible_first_pause"]
REPORT_MAX = 4096
REPORT_MAX_DEPTH = 8
MAX_ZIP = 4 * 1024**3
MAX_TOTAL = 8 * 1024**3
MAX_REFS = 8 * 1024**2
DOWNLOAD_BUDGET = 360
MATRIX_MODE = "original-diagnostic-matrix"
FPS_MATRIX_MODE = "original-fps-matrix"
CACHE_ONLY_NAME = "SR_OPENING_CACHE_ONLY"
NOSYNC_NAME = "SR_OPENING_DIAGNOSTIC_NOSYNC"
PORTABLE_ESC_CACHE_NAME = "SR_OPENING_ESC_PORTABLE_CACHE"
PORTABLE_HY_CACHE_DIR = ".urgal-native-hy-cache"
CORE_TRACE_MODE = "present-trace-core-virtual"
WARNING_TRACE_MODE = "present-trace-warnings-virtual"
WARNING_TRACE_NO_SHM_MODE = "present-trace-warnings-no-shm-virtual"
VIRTUAL_PAIR_MODE = "real-virtual-desktop"
TITLE_MIX_MODE = "title-mix-virtual"
TITLE_MIX_WORKER = "SR_OPENING_TITLE_MIX_MONITOR"
TITLE_HOVER_MODE = "title-hover-sfx-virtual"
TITLE_HOVER_WORKER = "SR_OPENING_TITLE_HOVER"
TITLE_CLICK_MODE = "title-click-sfx-virtual"
TITLE_CLICK_WORKER = "SR_OPENING_TITLE_CLICK"
ESCAPE_PAIR_MODE = "escape-panel-virtual"
ESCAPE_PAIR_WORKER = "SR_OPENING_WORKER_ESCAPE_PANEL"
ALBUM_EXIT_MODE = "album-exit-virtual"
ALBUM_EXIT_WORKER = "SR_OPENING_WORKER_ALBUM_EXIT"
FREE_PLAY_MODE = "free-play-selector-virtual"
FREE_PLAY_FIRST_NOTE_MODE = "free-play-first-note-virtual"
FREE_PLAY_PASSIVE_L_MODE = "free-play-passive-first-l-virtual"
FREE_PLAY_MODES = (FREE_PLAY_MODE, FREE_PLAY_FIRST_NOTE_MODE, FREE_PLAY_PASSIVE_L_MODE)
FREE_PLAY_WORKER = "SR_OPENING_WORKER_FREE_PLAY_SELECTOR"
LETTER_PAIR_MODE = "letter-continuation-virtual"
LETTER_PAIR_WORKER = "SR_OPENING_WORKER_LETTER_ROUTE"
STORY_PREFIX_MODE = "story-prefix-virtual"
STORY_EXTENDED_MODE = "story-prefix-next-virtual"
STORY_CLEAR_MODE = "story-prefix-clear-virtual"
STORY_CLEAR_PAIR_MODE = "story-clear-pair-virtual"
STORY_LAST_LETTER_MODE = "story-last-letter-virtual"
STORY_CLEAR_HOLD_MODE = "story-clear-pair-hold-virtual"
STORY_ROOM_MODE = "story-room-handoff-virtual"
STORY_ROOM_PAIR_MODE = "story-room-pair-virtual"
STORY_ORDINARY_PAIR_MODE = "story-ordinary-room-pair-virtual"
STORY_ORDINARY_MODE = "story-ordinary-room-virtual"
STORY_ENV12_MODE = "story-env12-selection-virtual"
STORY_FIRST_ACTOR_MODE = "story-first-actor-virtual"
STORY_ACTOR_PAIR_MODE = "story-actor-motion-pair-virtual"
STORY_ACTOR_TAIL_MODE = "story-actor-next-line-pair-virtual"
STORY_ACTOR_COLON_MODE = "story-actor-colon-cadence-virtual"
STORY_ORIGINAL_FIVE_MODE = "story-original-five-virtual"
ORIGINAL_FIVE_WORKER = "SR_OPENING_WORKER_ORIGINAL_FIVE_SCOPED"
PORT_NATURAL_PC134_WORKER = "SR_OPENING_PORT_NATURAL_PC134_WORKER"
PORT_NATURAL_PC134_MODE = "story-port-natural-pc134-virtual"
PORT_NATURAL_ROOM_MODE = "story-port-natural-pc790-virtual"
PORT_NATURAL_MODES = (PORT_NATURAL_PC134_MODE, PORT_NATURAL_ROOM_MODE)
PORT_ACTOR_TAIL_STATE = "SR_OPENING_PORT_ACTOR_TAIL_STATE"
PORT_NATURAL_ACTOR_STATE = "SR_OPENING_PORT_NATURAL_ACTOR_STATE"
STORY_ACTOR_PAIR_BUDGET = "540s"
STORY_ENV12_MONITOR_MODE = "story-env12-monitor-virtual"
STORY_PORT_ENV12_MONITOR_MODE = "story-port-env12-monitor-virtual"
ENV12_ARM_INPUT = "SR_OPENING_ENV12_ARM"
ENV12_ARM_WORKER = "SR_OPENING_WORKER_ENV12_ARM"
ENV12_ARMS = ("enabled", "no-click", "game-muted")
STORY_PREFIX_MODES = (STORY_PREFIX_MODE, STORY_EXTENDED_MODE, STORY_CLEAR_MODE,
                      STORY_CLEAR_PAIR_MODE, STORY_LAST_LETTER_MODE, STORY_CLEAR_HOLD_MODE, STORY_ROOM_MODE, STORY_ORDINARY_MODE, STORY_ENV12_MODE, STORY_ROOM_PAIR_MODE, STORY_FIRST_ACTOR_MODE, STORY_ENV12_MONITOR_MODE, STORY_ORDINARY_PAIR_MODE, STORY_PORT_ENV12_MONITOR_MODE, STORY_ACTOR_PAIR_MODE, STORY_ACTOR_TAIL_MODE, STORY_ACTOR_COLON_MODE, STORY_ORIGINAL_FIVE_MODE)
STORY_PREFIX_WORKER = "SR_OPENING_WORKER_STORY_PREFIX"
ACTOR_EFFECTS_INPUT = "SR_OPENING_ACTOR_EFFECTS"
ACTOR_EFFECTS_WORKER = "SR_OPENING_WORKER_ACTOR_EFFECTS"
MATCHED_NOSYNC_WORKER = "SR_OPENING_WORKER_MATCHED_NOSYNC"
MATRIX_ARM_TIMEOUT = "170s"
MATRIX_REAP_GRACE = 1.5
MATRIX_REAP_POLL = .025
MATRIX_REAP_LIMIT = 256


class FetchExit(IntEnum):
    TIMEOUT = 70
    CONNECTION = 71
    INTERRUPTED_BODY = 72
    RETRIEVAL_UNCONFIRMED = 73
    TLS_OR_PROXY = 74
    LOCAL_IO = 75
    DIRECT_REDIRECT = 76
    DIRECT_DENIED = 77
    DIRECT_MISSING = 78
    DIRECT_THROTTLED = 79
    DIRECT_HTTP_STATUS = 80
    DIRECT_HTML = 81
    DIRECT_NOT_ZIP = 82
    DIRECT_QUOTA = 84
    DIRECT_CONFIRMATION = 85
    DIRECT_RANGE_INVALID = 86


FETCH_CODE = f"""
import html,os,re,sys,gdown,requests
from urllib.parse import urlencode
from gdown.exceptions import FileURLRetrievalError
from requests import exceptions as net

file_id = os.environ.pop("PRIVATE_DRIVE_FILE_ID")
# On an unresolved confirmation page, use the official byte endpoint.
# Existing ZIP and original executable pins still authenticate the result.
url = "https://drive.usercontent.google.com/download?" + urlencode(
    (("id", file_id), ("export", "download"), ("confirm", "t")))
def quota_page(message):
    return ("too many users have viewed or downloaded" in message
            or "download quota exceeded" in message)

try:
    with os.fdopen(int(sys.argv[1]), "wb", closefd=False) as out:
        try:
            try:
                result = gdown.download(id=file_id, output=out, quiet=True, use_cookies=False)
            except FileURLRetrievalError:
                # gdown labels an unresolved legacy page, not the current
                # response of the documented byte-serving path for this ID.
                # Only attempt that HTTPS endpoint before any byte was written.
                if out.tell():
                    sys.exit({FetchExit.RETRIEVAL_UNCONFIRMED.value})
            else:
                if result is not out:
                    sys.exit(1)
                sys.exit(0)
            with requests.get(url, stream=True, allow_redirects=False, timeout=(20, 30),
                              headers={{"Accept-Encoding": "identity", "Range": "bytes=0-"}}) as response:
                status = response.status_code
                if 300 <= status < 400:
                    sys.exit({FetchExit.DIRECT_REDIRECT.value})
                if status in (401, 403):
                    sys.exit({FetchExit.DIRECT_DENIED.value})
                if status in (404, 410):
                    sys.exit({FetchExit.DIRECT_MISSING.value})
                if status == 429:
                    sys.exit({FetchExit.DIRECT_THROTTLED.value})
                if status not in (200, 206):
                    sys.exit({FetchExit.DIRECT_HTTP_STATUS.value})
                if response.headers.get("Content-Type", "").split(";", 1)[0].strip().lower() == "text/html":
                    page = next(response.iter_content(chunk_size=32 * 1024), b"")[:32 * 1024]
                    page = html.unescape(page.decode("utf-8", errors="replace")).lower()
                    if quota_page(page):
                        sys.exit({FetchExit.DIRECT_QUOTA.value})
                    if "download-form" in page:
                        sys.exit({FetchExit.DIRECT_CONFIRMATION.value})
                    sys.exit({FetchExit.DIRECT_HTML.value})
                complete_range = None
                if status == 206:
                    content_range = response.headers.get("Content-Range", "")
                    part = re.fullmatch(r"bytes 0-([0-9]{{1,12}})/([0-9]{{1,12}})", content_range)
                    if not part:
                        sys.exit({FetchExit.DIRECT_RANGE_INVALID.value})
                    end, complete_range = map(int, part.groups())
                    if not 4 <= complete_range <= {MAX_ZIP} or end + 1 != complete_range:
                        sys.exit({FetchExit.DIRECT_RANGE_INVALID.value})
                payload_limit = complete_range if complete_range is not None else {MAX_ZIP}
                chunks = response.iter_content(chunk_size=1024 * 1024)
                first = next(chunks, b"")
                if not first.startswith(b"PK\\x03\\x04"):
                    sys.exit({FetchExit.DIRECT_NOT_ZIP.value})
                if len(first) > payload_limit:
                    sys.exit({FetchExit.DIRECT_RANGE_INVALID.value} if complete_range is not None else 1)
                out.write(first)
                for data in chunks:
                    if out.tell() + len(data) > payload_limit:
                        sys.exit({FetchExit.DIRECT_RANGE_INVALID.value} if complete_range is not None else 1)
                    out.write(data)
                if complete_range is not None and out.tell() != complete_range:
                    sys.exit({FetchExit.DIRECT_RANGE_INVALID.value})
            sys.exit(0)
        # These are subclasses of ConnectionError, but must never retry.
        except (net.SSLError, net.ProxyError):
            sys.exit({FetchExit.TLS_OR_PROXY.value})
        except net.ChunkedEncodingError as error:
            # Retry an interrupted transfer only after validated ZIP bytes.
            if error.response is None and out.tell() > 0:
                sys.exit({FetchExit.INTERRUPTED_BODY.value})
            sys.exit(1)
        except net.Timeout as error:
            sys.exit({FetchExit.TIMEOUT.value} if error.response is None else 1)
        except net.ConnectionError as error:
            sys.exit({FetchExit.CONNECTION.value} if error.response is None else 1)
        except net.RequestException:
            sys.exit(1)
except OSError:
    sys.exit({FetchExit.LOCAL_IO.value})
"""


class SourceStage(Enum):
    CACHE_ONLY_INVALID = "source_cache_only_invalid"
    CACHE_ONLY_UNVERIFIED = "source_cache_only_unverified"
    NOSYNC_INVALID = "source_diagnostic_nosync_invalid"
    NOSYNC_INI_UNVERIFIED = "source_diagnostic_nosync_ini_unverified"
    LOCATOR_INVALID = "source_locator_invalid"
    LOCATOR_PIN_INVALID = "source_locator_pin_invalid"
    LOCATOR_PIN_MISMATCH = "source_locator_pin_mismatch"
    DOWNLOAD_UNAVAILABLE = "source_download_unavailable"
    DOWNLOAD_TIMEOUT = "source_download_timeout"
    DOWNLOAD_CONNECTION = "source_download_connection"
    DOWNLOAD_INTERRUPTED_BODY = "source_download_interrupted_body"
    DOWNLOAD_RETRIEVAL_UNCONFIRMED = "source_download_retrieval_unconfirmed"
    DOWNLOAD_TLS_OR_PROXY = "source_download_tls_or_proxy"
    DOWNLOAD_LOCAL_IO = "source_download_local_io"
    DOWNLOAD_DIRECT_REDIRECT = "source_download_direct_redirect"
    DOWNLOAD_DIRECT_DENIED = "source_download_direct_denied"
    DOWNLOAD_DIRECT_MISSING = "source_download_direct_missing"
    DOWNLOAD_DIRECT_THROTTLED = "source_download_direct_throttled"
    DOWNLOAD_DIRECT_HTTP_STATUS = "source_download_direct_http_status"
    DOWNLOAD_DIRECT_HTML = "source_download_direct_html"
    DOWNLOAD_DIRECT_NOT_ZIP = "source_download_direct_not_zip"
    DOWNLOAD_DIRECT_QUOTA = "source_download_direct_quota"
    DOWNLOAD_DIRECT_CONFIRMATION = "source_download_direct_confirmation"
    DOWNLOAD_DIRECT_RANGE_INVALID = "source_download_direct_range_invalid"
    ARCHIVE_UNREADABLE = "source_archive_unreadable"
    ARCHIVE_LIMIT = "source_archive_limit"
    PIN_MISMATCH = "source_pin_mismatch"
    ARCHIVE_FORMAT = "source_archive_format"
    ENTRY_UNSAFE = "source_entry_unsafe"
    ENTRY_DUPLICATE = "source_entry_duplicate"
    ROOT_MISSING = "source_root_missing"
    ROOT_AMBIGUOUS = "source_root_ambiguous"
    WRAPPER_DEPTH = "source_wrapper_depth"
    REFERENCE_LAYOUT = "source_reference_layout"
    EXTRACT_FAILED = "source_extract_failed"


FETCH_FAILURES = {
    FetchExit.TIMEOUT: SourceStage.DOWNLOAD_TIMEOUT,
    FetchExit.CONNECTION: SourceStage.DOWNLOAD_CONNECTION,
    FetchExit.INTERRUPTED_BODY: SourceStage.DOWNLOAD_INTERRUPTED_BODY,
    FetchExit.RETRIEVAL_UNCONFIRMED: SourceStage.DOWNLOAD_RETRIEVAL_UNCONFIRMED,
    FetchExit.TLS_OR_PROXY: SourceStage.DOWNLOAD_TLS_OR_PROXY,
    FetchExit.LOCAL_IO: SourceStage.DOWNLOAD_LOCAL_IO,
    FetchExit.DIRECT_REDIRECT: SourceStage.DOWNLOAD_DIRECT_REDIRECT,
    FetchExit.DIRECT_DENIED: SourceStage.DOWNLOAD_DIRECT_DENIED,
    FetchExit.DIRECT_MISSING: SourceStage.DOWNLOAD_DIRECT_MISSING,
    FetchExit.DIRECT_THROTTLED: SourceStage.DOWNLOAD_DIRECT_THROTTLED,
    FetchExit.DIRECT_HTTP_STATUS: SourceStage.DOWNLOAD_DIRECT_HTTP_STATUS,
    FetchExit.DIRECT_HTML: SourceStage.DOWNLOAD_DIRECT_HTML,
    FetchExit.DIRECT_NOT_ZIP: SourceStage.DOWNLOAD_DIRECT_NOT_ZIP,
    FetchExit.DIRECT_QUOTA: SourceStage.DOWNLOAD_DIRECT_QUOTA,
    FetchExit.DIRECT_CONFIRMATION: SourceStage.DOWNLOAD_DIRECT_CONFIRMATION,
    FetchExit.DIRECT_RANGE_INVALID: SourceStage.DOWNLOAD_DIRECT_RANGE_INVALID,
}
FETCH_RETRYABLE = {FetchExit.TIMEOUT, FetchExit.CONNECTION, FetchExit.INTERRUPTED_BODY}


class SourceFailure(ValueError):
    def __init__(self, stage: SourceStage):
        super().__init__(stage.value)
        self.stage = stage


def pins(path=FIXED_PINS):
    data = json.loads(path.read_text(encoding="ascii"))
    if not isinstance(data, dict):
        raise ValueError("pin")
    calibration = set(data) == {"original_zip_sha256", "reference_mode"}
    if ((data.get("reference_mode") != "native-calibration" if calibration
         else set(data) != {"original_zip_sha256", "references_zip_sha256"}) or any(
        not isinstance(v, str) or not re.fullmatch("[0-9a-f]{64}", v)
        or v == "0"*64 for k, v in data.items() if k != "reference_mode"
    )):
        raise ValueError("pin")
    return data


def env_for(base):
    homes = {"HOME": base/"home", "TMPDIR": base/"tmp",
             "XDG_CACHE_HOME": base/"cache", "XDG_CONFIG_HOME": base/"config",
             "XDG_DATA_HOME": base/"data", "XDG_STATE_HOME": base/"state"}
    for path in homes.values():
        path.mkdir(exist_ok=True, mode=0o700)
    return dict({k:str(v) for k,v in homes.items()}, PATH="/usr/bin:/bin",
                LC_ALL="C.UTF-8", LIBGL_ALWAYS_SOFTWARE="1", WINEARCH="win32",
                WINEDEBUG="-all", WINEDLLOVERRIDES="mscoree,mshtml=")


def fetch(file_id, out, env, python):
    if not re.fullmatch("[A-Za-z0-9_-]{20,100}", file_id):
        raise SourceFailure(SourceStage.LOCATOR_INVALID)
    deadline = time.monotonic() + DOWNLOAD_BUDGET
    try:
        # Parent creates the sole owned destination. The child receives an open
        # file (not a path), so it cannot create or resume a named .part.
        with out.open("xb", buffering=0) as target:
            fd = target.fileno()
            for attempt in range(2):
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise SourceFailure(SourceStage.DOWNLOAD_TIMEOUT)
                try:
                    p = subprocess.run([python, "-I", "-c", FETCH_CODE, str(fd)], cwd=out.parent,
                                       timeout=remaining, env=dict(env, PRIVATE_DRIVE_FILE_ID=file_id),
                                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                       stdin=subprocess.DEVNULL, check=False, pass_fds=(fd,))
                except subprocess.TimeoutExpired as err:
                    # A wall-clock kill is not a typed request failure.
                    raise SourceFailure(SourceStage.DOWNLOAD_TIMEOUT) from err
                except (OSError, subprocess.SubprocessError) as err:
                    raise SourceFailure(SourceStage.DOWNLOAD_UNAVAILABLE) from err
                if p.returncode == 0:
                    return
                if attempt == 0 and p.returncode in FETCH_RETRYABLE:
                    target.seek(0)
                    target.truncate()
                    continue
                raise SourceFailure(FETCH_FAILURES.get(p.returncode, SourceStage.DOWNLOAD_UNAVAILABLE))
    except OSError as err:
        raise SourceFailure(SourceStage.DOWNLOAD_LOCAL_IO) from err


def member(info):
    name = info.orig_filename
    parts = name.removesuffix("/").split("/")
    if (not name or "\\" in name or name != info.filename or len(name) > 500
            or any(not p or p in {".", ".."} or ":" in p
                   or any(ord(c) < 32 for c in p) for p in parts)
            or info.flag_bits & 1):
        raise SourceFailure(SourceStage.ENTRY_UNSAFE)
    mode = stat.S_IFMT(info.external_attr >> 16)
    if mode not in (0, stat.S_IFDIR if info.is_dir() else stat.S_IFREG):
        raise SourceFailure(SourceStage.ENTRY_UNSAFE)
    return PurePosixPath(*parts)


def unpack(archive, destination, digest, references=False):
    limit = MAX_REFS if references else MAX_ZIP
    phase = SourceStage.ARCHIVE_UNREADABLE
    try:
        fd = os.open(archive, os.O_RDONLY | os.O_NOFOLLOW)
        with os.fdopen(fd, "rb") as fp:
            st = os.fstat(fp.fileno())
            if not stat.S_ISREG(st.st_mode) or st.st_uid != os.geteuid() or st.st_nlink != 1:
                raise SourceFailure(SourceStage.ARCHIVE_UNREADABLE)
            if st.st_size > limit:
                raise SourceFailure(SourceStage.ARCHIVE_LIMIT)
            if hashlib.file_digest(fp, "sha256").hexdigest() != digest:
                raise SourceFailure(SourceStage.PIN_MISMATCH)
            unpack_stream(fp, destination, digest, references)
    except SourceFailure:
        raise
    except (OSError, ValueError, RuntimeError, EOFError, zipfile.BadZipFile,
            zipfile.LargeZipFile, struct.error, zlib.error) as err:
        raise SourceFailure(phase) from err


def unpack_stream(fp, destination, digest, references=False, *, validate_parts=None):
    """Extract a pin-verified ZIP from the very same open file handle."""
    phase = SourceStage.ARCHIVE_FORMAT
    try:
        with zipfile.ZipFile(fp) as z:
            rows = [(member(i), i) for i in z.infolist()]
            if (len(rows) > (16 if references else 2000) or
                    sum(i.file_size for _, i in rows) > (MAX_REFS if references else MAX_TOTAL)):
                raise SourceFailure(SourceStage.ARCHIVE_LIMIT)
            if len({str(p).casefold() for p, _ in rows}) != len(rows):
                raise SourceFailure(SourceStage.ENTRY_DUPLICATE)
            candidates = [p.parent for p, i in rows if not i.is_dir() and
                          p.name == ("title.png" if references else "SR.exe")]
            if not candidates:
                raise SourceFailure(SourceStage.ROOT_MISSING)
            if len(candidates) > 1:
                raise SourceFailure(SourceStage.ROOT_AMBIGUOUS)
            wrapper_limit = 2 if not references and digest == TWO_WRAPPER_ORIGINAL_SHA256 else 1
            if len(candidates[0].parts) > wrapper_limit:
                raise SourceFailure(SourceStage.WRAPPER_DEPTH)
            base = candidates[0]
            wanted = {}
            for p, i in rows:
                if i.is_dir():
                    continue
                if not p.is_relative_to(base):
                    if references:
                        raise SourceFailure(SourceStage.REFERENCE_LAYOUT)
                    continue
                p = p.relative_to(base)
                if validate_parts is not None and not validate_parts(p.parts):
                    raise SourceFailure(SourceStage.ENTRY_UNSAFE)
                if references and (len(p.parts) != 1 or p.name not in REFS):
                    raise SourceFailure(SourceStage.REFERENCE_LAYOUT)
                if not references and p.suffix.casefold() in {".exe", ".msi", ".bat", ".cmd", ".ps1", ".com", ".lnk"} and p != PurePosixPath("SR.exe"):
                    continue  # never unpack installers or secondary executables
                wanted[p] = i
            if references and set(map(str, wanted)) != REFS:
                raise SourceFailure(SourceStage.REFERENCE_LAYOUT)
            phase = SourceStage.EXTRACT_FAILED
            destination.mkdir(mode=0o700, exist_ok=False)
            for p, i in wanted.items():
                out = destination.joinpath(*p.parts)
                out.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
                with z.open(i) as src, out.open("xb") as dst:
                    shutil.copyfileobj(src, dst, 1024*1024)
    except SourceFailure:
        raise
    except (OSError, ValueError, RuntimeError, EOFError, zipfile.BadZipFile,
            zipfile.LargeZipFile, struct.error, zlib.error) as err:
        raise SourceFailure(phase) from err


def unique_report_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("ambiguous report object")
        result[key] = value
    return result


def reject_report_constant(_):
    raise ValueError("invalid report constant")


def bounded_report_depth(value):
    nodes = [(value, 0)]
    while nodes:
        value, depth = nodes.pop()
        if depth > REPORT_MAX_DEPTH:
            return False
        if isinstance(value, dict):
            nodes.extend((child, depth + 1) for child in value.values())
        elif isinstance(value, list):
            nodes.extend((child, depth + 1) for child in value)
    return True


OPENING_PHASES = {"CALIBRATION", "RESTORE_AFTER_CALIBRATION", "ORIGINAL_CAPTURE",
                  "RESTORE_AFTER_ORIGINAL", "PORT_CAPTURE", "COMPARE"}
CHILD_FAILURES = {"opening_child_timeout", "opening_child_signalled", "opening_child_exit",
                  "opening_child_report_missing", "opening_child_report_invalid",
                  "opening_stage_failed"}


class ChildStop(Enum):
    TIMEOUT = "opening_child_timeout"
    SIGNALLED = "opening_child_signalled"


class EmptyReport(ValueError):
    pass


def read_report(report):
    raw = report.read(REPORT_MAX + 1)
    if not raw:
        raise EmptyReport()
    if len(raw) > REPORT_MAX:
        raise ValueError("report size")
    row = json.loads(raw, object_pairs_hook=unique_report_object, parse_constant=reject_report_constant)
    if not isinstance(row, dict) or not bounded_report_depth(row):
        raise ValueError("report shape")
    return row


def classify_report(rc, row, *, allow_pair=True, input_details=None):
    if rc not in (0, 1, 2) or (not allow_pair and rc != 2):
        return ("NOT_RUN", "unverified")
    try:
        from opening_first_route import COMPARE_EVIDENCE_CURSORS, DIFFERENCES, KNOWN
        from native_opening_calibration import TERMINALS
        from native_input_trace import TERMINALS as INPUT_TERMINALS
        from xserver_button import STATES as XBUTTON_STATES
        from wine_virtual_desktop import TERMINALS as VIRTUAL_TERMINALS
        status, cursor = row.get("status"), row.get("first")
        visual = row.get("scope") == "sampled_opening_visual_checkpoints"
        if (rc == 0 and visual and status == "OBSERVED_VISUAL_PASS" and
                row.get("checkpoints") == EXPECTED_CHECKPOINTS and
                row.get("vm_wait") == row.get("audio") == "NOT_RUN"):
            return ("PASS", "first_visual_pause")
        if (rc == 1 and visual and status == "OBSERVED_VISUAL_DIFFERENCE"
                and cursor in DIFFERENCES and ("side" not in row or row["side"] == "port")):
            return ("DIFF", cursor)
        if (rc == 2 and allow_pair and status in ("NOT_RUN", "ENVIRONMENT_BLOCKED")
                and cursor in COMPARE_EVIDENCE_CURSORS):
            return ("NOT_RUN", cursor)
        if rc == 2 and status in ("NOT_RUN", "ENVIRONMENT_BLOCKED") and cursor in KNOWN | TERMINALS | INPUT_TERMINALS | VIRTUAL_TERMINALS | {
                "capture_or_evidence_environment", "missing_capture", "missing_wait_references",
                "private_capture_not_enabled", "wrong_window_owner", "driver_startup",
                "invalid_evidence"} | CHILD_FAILURES:
            if (not allow_pair and input_details is not None and cursor in INPUT_TERMINALS
                    and status == "NOT_RUN"):
                if row.get("root_focus_fallback") is True:
                    input_details["root_focus_fallback"] = True
                xbutton = row.get("xbutton")
                if isinstance(xbutton, str) and xbutton in XBUTTON_STATES:
                    input_details["xbutton"] = xbutton
            return ("NOT_RUN", cursor)
    except (ImportError, UnicodeError, OSError, ValueError, TypeError, RecursionError):
        pass
    return ("NOT_RUN", "unverified")


def published_status(rc, path=None, *, allow_pair=True, input_details=None, opening_details=None,
                     matched_nosync=False, escape_probe=False, letter_probe=False):
    """Accept only our bounded visual report, never arbitrary child text."""
    if rc not in (0, 1, 2) or path is None or (not allow_pair and rc != 2):
        return ("NOT_RUN", "unverified")
    try:
        with path.open("rb") as report:
            row = read_report(report)
        result = classify_report(rc, row, allow_pair=allow_pair, input_details=input_details)
        phase = row.get("opening_phase")
        nosync_failure = SourceStage.NOSYNC_INI_UNVERIFIED.value
        if (matched_nosync and allow_pair and rc == 2
                and phase in ("RESTORE_AFTER_CALIBRATION", "RESTORE_AFTER_ORIGINAL")
                and row == {"status": "NOT_RUN", "first": nosync_failure, "opening_phase": phase}):
            result = ("NOT_RUN", nosync_failure)
        if (allow_pair and rc == 2 and opening_details is not None and result[1] != "unverified"
                and isinstance(phase, str) and phase in OPENING_PHASES):
            opening_details["phase"] = phase
        if matched_nosync and opening_details is not None and result == ("PASS", "first_visual_pause"):
            replay = row.get("rain_control")
            if type(replay) is dict and replay in ({"status": "NOT_RUN"}, {"status": "MISSED"}):
                opening_details["rain_replay"] = replay
            elif (type(replay) is dict and set(replay) == {"status", "first", "rain_onset_bounds_ms"}
                  and replay["status"] == "DETECTED" and replay["first"] == "rain.static"):
                bounds = replay["rain_onset_bounds_ms"]
                if (type(bounds) is list and len(bounds) == 2 and all(type(x) is int for x in bounds)
                        and 0 <= bounds[0] <= bounds[1] <= 23_000 and bounds[1] - bounds[0] <= 500):
                    opening_details["rain_replay"] = replay
            if escape_probe:
                from hosted_escape_capture import published
                panel = published(row.get("escape_panel"))
                if panel is not None:
                    opening_details["escape_panel"] = panel
            if letter_probe:
                from hosted_letter_capture import published
                letter = published(row.get("letter_continuation"))
                if letter is not None:
                    opening_details["letter_continuation"] = letter
        return result
    except (OSError, UnicodeError, ValueError, TypeError, RecursionError):
        return ("NOT_RUN", "unverified")


class RoleStartupError(RuntimeError):
    """Owned display, process or receiver did not start."""


def startup_report(report):
    report.seek(0)
    report.truncate()
    report.write(b'{"status":"NOT_RUN","first":"driver_startup"}')


def role_window(obs, process):
    deadline = time.monotonic() + 22
    while time.monotonic() < deadline and obs.leader_running(process):
        result = obs.command(["xdotool", "search", "--onlyvisible", "--pid", str(process.pid)])
        ids = {x for x in result.stdout.split() if x.isascii() and x.isdecimal()}
        matches = []
        for xid in ids:
            g = obs.command(["xdotool", "getwindowgeometry", "--shell", xid])
            if g.returncode == 0 and {"X=0", "Y=0", "WIDTH=640", "HEIGHT=480"} <= set(g.stdout.splitlines()):
                matches.append(xid)
        if len(matches) > 1:
            raise RuntimeError("ambiguous")
        if matches:
            xid = matches[0]
            owner = obs.receiver(process, xid, require_focus=False)
            obs.command(["xdotool", "windowfocus", "--sync", xid]).check_returncode()
            if owner == process.pid == obs.receiver(process, xid):
                return xid
            raise RuntimeError("wrong role owner")
        time.sleep(.1)
    raise RuntimeError("no role window")


def private_child(obs, argv, env, seconds, stdout=subprocess.DEVNULL):
    child = subprocess.Popen(argv, env=env, start_new_session=True, stdin=subprocess.DEVNULL,
                             stdout=stdout, stderr=subprocess.DEVNULL)
    try:
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline and obs.leader_running(child):
            obs.STOP.checkpoint()
            time.sleep(.10)
        obs.STOP.checkpoint()
        if obs.leader_running(child):
            return ChildStop.TIMEOUT
        result = os.waitid(os.P_PID, child.pid, os.WEXITED | os.WNOWAIT)
        return result.si_status if result.si_code == os.CLD_EXITED else ChildStop.SIGNALLED
    finally:
        obs.terminate(child)


# Linux sockaddr_un.sun_path has 108 bytes including the NUL. Both
# PulseAudio's Unix listener and client truncate to this field; never
# accept a pactl reply as proof the requested filesystem path exists.
def pulse_socket_path(sandbox):
    sock = sandbox / "pulse" / "native"
    if not sock.is_absolute() or not 0 < len(os.fsencode(sock)) <= 107:
        raise ValueError("owned Pulse socket path is out of bounds")
    return sock


def owned_pulse_socket(sock):
    try:
        node = sock.stat(follow_symlinks=False)
    except FileNotFoundError:
        return None
    return (node.st_dev, node.st_ino) if stat.S_ISSOCK(node.st_mode) and node.st_uid == os.getuid() else None


@contextlib.contextmanager
def native_null_sink(obs, sandbox):
    """Match the existing original's DirectSound startup on headless hosts."""
    sock = pulse_socket_path(sandbox)
    folder = sock.parent
    folder.mkdir(mode=0o700)
    os.environ.update(PULSE_RUNTIME_PATH=str(folder), PULSE_SERVER="unix:" + str(sock))
    process = subprocess.Popen([
        "pulseaudio", "-n", "--daemonize=no", "--exit-idle-time=-1",
        "--disable-shm=true", "--log-target=stderr",
        "--load=module-native-protocol-unix socket=" + str(sock) + " auth-anonymous=1",
        "--load=module-null-sink sink_name=sr_probe rate=44100 channels=2",
    ], start_new_session=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
       stderr=subprocess.DEVNULL)
    try:
        token = None
        for _ in range(30):
            obs.STOP.checkpoint()
            token = owned_pulse_socket(sock)
            if token is not None or not obs.leader_running(process):
                break
            time.sleep(.2)
        if token is None:
            raise RuntimeError("owned Pulse socket unavailable")
        check = obs.command(["pactl", "list", "short", "sinks"])
        if (check.returncode != 0 or token != owned_pulse_socket(sock)
                or not any(len(row.split()) >= 2 and row.split()[1] == "sr_probe"
                           for row in check.stdout.splitlines())):
            raise RuntimeError("original null sink unavailable")
        yield
    finally:
        obs.terminate(process)


def check_game(game):
    with (game/"SR.exe").open("rb") as source:
        if hashlib.file_digest(source, "sha256").hexdigest() != ORIGINAL_PE:
            raise ValueError("original executable")


def set_diagnostic_windowed(game):
    """Change one reviewed byte field in the throwaway original fixture only."""
    path = game / "SR.ini"
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as source:
        info = os.fstat(source.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or info.st_size > 4096:
            raise ValueError("unverified diagnostic settings")
        raw = source.read(4097)
    old, new = b"\r\nWindowMode=OFF\r\n", b"\r\nWindowMode=ON\r\n"
    if hashlib.sha256(raw).hexdigest() != ORIGINAL_WINDOW_INI or raw.count(old) != 1:
        raise ValueError("unverified diagnostic settings")
    with tempfile.NamedTemporaryFile(dir=game, prefix=".diagnostic-", delete=False) as stage:
        tmp = Path(stage.name)
        try:
            stage.write(raw.replace(old, new, 1))
            stage.flush()
            os.replace(tmp, path)
        finally:
            tmp.unlink(missing_ok=True)


def diagnostic_nosync_ini(raw):
    """Return the reviewed single-field edit of the exact authored config."""
    if hashlib.sha256(raw).hexdigest() != ORIGINAL_WINDOW_INI:
        raise SourceFailure(SourceStage.NOSYNC_INI_UNVERIFIED)
    lines = raw.split(b"\r\n")
    section = b""
    sr_sections, fps_records, target = 0, 0, None
    for i, line in enumerate(lines):
        if b"\r" in line or b"\n" in line:
            raise SourceFailure(SourceStage.NOSYNC_INI_UNVERIFIED)
        stripped = line.strip()
        if stripped.startswith(b"["):
            section = stripped.lower()
            sr_sections += section == b"[sr]"
        elif stripped.partition(b"=")[0].rstrip().lower() == b"fpsmode":
            fps_records += 1
            if section == b"[sr]" and line == b"FPSMode=Full" and i < len(lines) - 1:
                target = i
    if sr_sections != 1 or fps_records != 1 or target is None:
        raise SourceFailure(SourceStage.NOSYNC_INI_UNVERIFIED)
    lines[target] = b"FPSMode=NoSync"
    return b"\r\n".join(lines)


@contextlib.contextmanager
def diagnostic_nosync_target(game):
    """Authenticate the authored Full profile and hold its private directory."""
    try:
        directory = os.open(game, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            parent = os.fstat(directory)
            if parent.st_uid != os.geteuid() or stat.S_IMODE(parent.st_mode) != 0o700:
                raise SourceFailure(SourceStage.NOSYNC_INI_UNVERIFIED)
            fd = os.open("SR.ini", os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK,
                         dir_fd=directory)
            with os.fdopen(fd, "rb") as source:
                info = os.fstat(source.fileno())
                if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid()
                        or info.st_nlink != 1 or info.st_size > 4096):
                    raise SourceFailure(SourceStage.NOSYNC_INI_UNVERIFIED)
                updated = diagnostic_nosync_ini(source.read(4097))
            yield directory, updated
        finally:
            os.close(directory)
    except OSError as err:
        raise SourceFailure(SourceStage.NOSYNC_INI_UNVERIFIED) from err


def verify_diagnostic_full(game):
    with diagnostic_nosync_target(game):
        pass


def set_diagnostic_nosync(game):
    """Edit only the fresh extraction, before any worker can open it."""
    with diagnostic_nosync_target(game) as (directory, updated):
        stage = ".diagnostic-nosync"
        fd = os.open(stage, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                     0o600, dir_fd=directory)
        try:
            with os.fdopen(fd, "wb") as output:
                output.write(updated)
            os.replace(stage, "SR.ini", src_dir_fd=directory, dst_dir_fd=directory)
        finally:
            try:
                os.unlink(stage, dir_fd=directory)
            except FileNotFoundError:
                pass


def restore_game(run, game, digest, *, nosync=False):
    # Re-extract from the same approved pinned ZIP after the preceding owned
    # role exits. Do not trust the prior instance's writable game directory.
    shutil.rmtree(game)
    unpack(run/"original_zip_sha256.zip", game, digest)
    check_game(game)
    if nosync:
        set_diagnostic_nosync(game)


def prepare_actor_pair_game(run):
    """Authenticate and freshly extract before either actor pair worker starts a child."""
    from hosted_story_env12_monitor import PRIVATE as MONITOR
    game, monitor = run/"game", run/MONITOR
    node = run.stat(follow_symlinks=False)
    if (not stat.S_ISDIR(node.st_mode) or stat.S_IMODE(node.st_mode) != 0o700
            or node.st_uid != os.geteuid() or game.exists() or game.is_symlink()
            or monitor.exists() or monitor.is_symlink()):
        raise ValueError("missing fresh actor motion pair sandbox")
    unpack(run/"original_zip_sha256.zip", game, pins()["original_zip_sha256"])
    check_game(game)
    set_diagnostic_nosync(game)


def inner(run, godot):
    free_play_choice = os.environ.pop(FREE_PLAY_WORKER, "0")
    if free_play_choice not in ("0", "1", "2", "3"):
        raise ValueError("invalid Free Play worker")
    free_play = free_play_choice != "0"
    free_play_first_note = free_play_choice == "2"
    free_play_passive = free_play_choice == "3"
    album_choice = os.environ.pop(ALBUM_EXIT_WORKER, "0")
    if album_choice not in ("0", "1"):
        raise ValueError("invalid album exit worker")
    album_exit = album_choice == "1"
    title_monitor = os.environ.pop(TITLE_MIX_WORKER, "")
    hover_choice = os.environ.pop(TITLE_HOVER_WORKER, "0")
    title_hover = hover_choice == "1"
    if hover_choice not in ("0", "1") or (title_hover and not title_monitor):
        raise ValueError("invalid title hover worker")
    click_choice = os.environ.pop(TITLE_CLICK_WORKER, "0")
    title_click = click_choice == "1"
    if click_choice not in ("0", "1") or (title_click and (not title_monitor or title_hover)):
        raise ValueError("invalid title click worker")
    matched_choice = os.environ.pop(MATCHED_NOSYNC_WORKER, "0")
    matched_nosync = matched_choice == "1"
    escape_choice = os.environ.pop(ESCAPE_PAIR_WORKER, "0")
    escape_probe = escape_choice == "1"
    if escape_choice not in ("0", "1") or (escape_probe and not matched_nosync):
        raise ValueError("invalid escape probe worker")
    letter_choice = os.environ.pop(LETTER_PAIR_WORKER, "0")
    letter_probe = letter_choice == "1"
    if letter_choice not in ("0", "1") or (letter_probe and (not matched_nosync or escape_probe)):
        raise ValueError("invalid letter probe worker")
    story_choice = os.environ.pop(STORY_PREFIX_WORKER, "0")
    story_prefix = story_choice in ("1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13", "14", "15", "16", "17", "18")
    story_ordinary_pair = story_choice == "13"
    story_port_env12 = story_choice == "14"
    story_room_pair = story_choice in ("10", "13")
    story_env12 = story_choice == "9"
    story_first_actor = story_choice == "11"
    story_actor_pair = story_choice in ("15","16","17")
    story_actor_tail = story_choice == "16"
    story_actor_colon = story_choice == "17"
    story_original_five = story_choice == "18"
    five_scope = os.environ.pop(ORIGINAL_FIVE_WORKER, "")
    if five_scope != ("1" if story_original_five else ""):
        raise ValueError("invalid original five worker scope")
    port_pause_choice = os.environ.pop(PORT_NATURAL_PC134_WORKER, "")
    port_natural_pc134 = port_pause_choice in ("1", "room")
    port_natural_room = port_pause_choice == "room"
    if port_pause_choice not in ("", "1", "room"):
        raise ValueError("invalid port first pause worker flag")
    if port_natural_pc134:
        from hosted_port_natural_pc134 import authorized_worker
        if (not authorized_worker(os.environ) or not matched_nosync or
                any((story_prefix, escape_probe, letter_probe, free_play, title_monitor, album_exit)) or
                os.path.lexists(run/".seal-enabled") or pins().get("reference_mode") != "native-calibration"):
            raise ValueError("invalid port first pause worker")
    worker_effects = os.environ.pop(ACTOR_EFFECTS_WORKER,"0")
    if worker_effects not in ("0","1") or (worker_effects == "1" and not story_first_actor):
        raise ValueError("invalid scoped actor effects worker")
    actor_effects = worker_effects == "1"
    story_env12_monitor = story_choice == "12"
    audio_control = os.environ.pop(ENV12_ARM_WORKER, "")
    if audio_control and (not story_env12_monitor or audio_control not in ENV12_ARMS[1:]):
        raise ValueError("invalid original monitor control worker")
    story_env12_arm = audio_control or "enabled"
    story_ordinary = story_choice == "8"
    story_room = story_choice == "7"
    story_late = story_choice == "5"
    story_clear_hold = story_choice == "6"
    story_clear_pair = story_choice in ("4", "6")
    story_extension = story_choice == "2"
    story_clear = story_choice == "3"
    if (story_choice != "0" and not story_prefix) or (story_prefix and (
            not matched_nosync or letter_probe or escape_probe or album_exit or title_monitor)):
        raise ValueError("invalid story prefix worker")
    if matched_choice not in ("0", "1") or (
            matched_nosync and (not godot or os.environ.get("SR_OPENING_REAL_VIRTUAL") != "1"
                                or any(os.environ.get(key) for key in (
                                    "SR_OPENING_NATIVE_INPUT_DIAGNOSTIC",
                                    "SR_OPENING_NATIVE_SURFACE_DIAGNOSTIC",
                                    "SR_OPENING_NATIVE_PRESENT_TRACE",
                                    "SR_OPENING_NATIVE_WINDOWED_LARGE"))
                                or (run/".seal-enabled").exists()
                                or pins().get("reference_mode") != "native-calibration")):
        raise ValueError("invalid matched profile worker")
    room_admission = None
    if port_natural_room:
        from hosted_port_natural_pc134 import admit_room
        room_admission = admit_room(os.environ,run,godot,actor=True)
    if title_monitor and (
            not godot or matched_nosync or pins().get("reference_mode") != "native-calibration"
            or (run/".seal-enabled").exists()
            or any(os.environ.get(key) for key in (
                "SR_OPENING_REAL_VIRTUAL", "SR_OPENING_NATIVE_INPUT_DIAGNOSTIC",
                "SR_OPENING_NATIVE_SURFACE_DIAGNOSTIC", "SR_OPENING_NATIVE_PRESENT_TRACE",
                "SR_OPENING_NATIVE_WINDOWED_LARGE"))):
        raise ValueError("invalid title mix worker")
    if album_exit and (not godot or title_monitor or matched_nosync or letter_probe or escape_probe
            or (run/".seal-enabled").exists() or pins().get("reference_mode") != "native-calibration"
            or any(os.environ.get(key) for key in (
                "SR_OPENING_REAL_VIRTUAL", "SR_OPENING_NATIVE_INPUT_DIAGNOSTIC",
                "SR_OPENING_NATIVE_SURFACE_DIAGNOSTIC", "SR_OPENING_NATIVE_PRESENT_TRACE",
                "SR_OPENING_NATIVE_WINDOWED_LARGE"))):
        raise ValueError("invalid album exit fixture")
    if free_play and (not godot or album_exit or title_monitor or matched_nosync
            or letter_probe or escape_probe or story_prefix
            or (run/".seal-enabled").exists() or (run/".seal-enabled").is_symlink()
            or pins().get("reference_mode") != "native-calibration"
            or any(os.environ.get(key) for key in (
                CACHE_ONLY_NAME, NOSYNC_NAME, "SR_OPENING_EVIDENCE_PASSPHRASE", "SR_FREE_PLAY_CONTINUATION",
                "SR_OPENING_DRIVE_FILE_ID", "SR_OPENING_EXPECTED_DRIVE_ID_SHA256", "SR_OPENING_REFS_DRIVE_FILE_ID",
                "SR_OPENING_REAL_VIRTUAL", "SR_OPENING_NATIVE_INPUT_DIAGNOSTIC",
                "SR_OPENING_NATIVE_SURFACE_DIAGNOSTIC", "SR_OPENING_NATIVE_PRESENT_TRACE",
                "SR_OPENING_NATIVE_WINDOWED_LARGE"))):
        raise ValueError("invalid Free Play fixture")
    if free_play_passive and any(key in os.environ for key in (
            "SR_FREE_PLAY_PASSIVE_PROBE", "SR_FREE_PLAY_HIT_PROBE", "DISPLAY", "XAUTHORITY", "WINEPREFIX",
            "PULSE_SERVER", "PULSE_SINK", "PULSE_SOURCE")):
        raise ValueError("invalid passive Free Play fixture")
    if story_actor_pair and ((run/".seal-enabled").is_symlink() or ((story_actor_tail or story_actor_colon) and PORT_ACTOR_TAIL_STATE in os.environ)
                            or any(os.environ.get(key) for key in (
            CACHE_ONLY_NAME, NOSYNC_NAME, ACTOR_EFFECTS_INPUT, ENV12_ARM_INPUT,
            "SR_OPENING_EVIDENCE_PASSPHRASE", "SR_OPENING_DRIVE_FILE_ID",
            "SR_OPENING_EXPECTED_DRIVE_ID_SHA256", "SR_OPENING_REFS_DRIVE_FILE_ID",
            "PULSE_SERVER", "PULSE_SINK", "PULSE_SOURCE"))):
        raise ValueError("invalid actor motion pair worker")
    if story_original_five and (os.path.lexists(run/".seal-enabled") or any(key in os.environ for key in (
            CACHE_ONLY_NAME, NOSYNC_NAME, ACTOR_EFFECTS_INPUT, ENV12_ARM_INPUT,
            "SR_OPENING_EVIDENCE_PASSPHRASE", "SR_OPENING_DRIVE_FILE_ID",
            "SR_OPENING_EXPECTED_DRIVE_ID_SHA256", "SR_OPENING_REFS_DRIVE_FILE_ID",
            "DISPLAY", "XAUTHORITY", "WINEPREFIX", "PULSE_SERVER", "PULSE_SINK", "PULSE_SOURCE",
            PORT_ACTOR_TAIL_STATE, "SR_OPENING_PORT_ACTOR_STATE", "SR_OPENING_PORT_ROOM_STATE",
            "SR_OPENING_PORT_ENV12_STATE"))):
        raise ValueError("invalid original five worker environment")
    if story_actor_pair or story_original_five:
        prepare_actor_pair_game(run)
    if story_ordinary_pair and any(os.environ.get(key) for key in (
            "SR_OPENING_DRIVE_FILE_ID", "SR_OPENING_EXPECTED_DRIVE_ID_SHA256",
            "SR_OPENING_REFS_DRIVE_FILE_ID", CACHE_ONLY_NAME, NOSYNC_NAME)):
        raise ValueError("invalid ordinary pair worker")
    if story_env12_monitor or story_port_env12:
        from opening_env12_audio_capture import _monitor
        from hosted_story_env12_monitor import PRIVATE
        if ((run/".seal-enabled").is_symlink() or any(os.environ.get(key) for key in (
                CACHE_ONLY_NAME, NOSYNC_NAME, ENV12_ARM_INPUT, "SR_OPENING_DRIVE_FILE_ID",
                "SR_OPENING_EXPECTED_DRIVE_ID_SHA256", "SR_OPENING_REFS_DRIVE_FILE_ID",
                "PULSE_SERVER", "PULSE_SINK", "PULSE_SOURCE"))):
            raise ValueError("invalid original monitor worker")
        _monitor(run/PRIVATE, run)
    # Stdout/stderr of this process are discarded by its parent.
    sys.path.insert(0, str(ROOT/"tools/hosted_synthetic"))
    import observe as obs
    obs.enable_subreaper()
    game, pair = run/"game", run/"pair"
    common = env_for(run)
    common.update(LC_ALL="ja_JP.UTF-8", SR_PRIVATE_PAIR_ROOT=str(pair), SR_PRIVATE_OPENING_APPROVED="1")
    diagnostic = os.environ.get("SR_OPENING_NATIVE_INPUT_DIAGNOSTIC")
    surface_mode = os.environ.get("SR_OPENING_NATIVE_SURFACE_DIAGNOSTIC")
    if os.environ.get("SR_OPENING_NATIVE_WINDOWED_LARGE") == "1":
        from hosted_windowed_large import diagnose
        check_game(game)
        with (run/"report.json").open("xb") as report:
            return diagnose(owned_role, set_diagnostic_windowed, obs, run, godot, game, common, report)
    present_mode = os.environ.get("SR_OPENING_NATIVE_PRESENT_TRACE")
    if present_mode in ("full", "core", "warnings", "warnings-no-shm"):
        from hosted_present_trace import diagnose
        check_game(game)
        no_mit_shm = present_mode == "warnings-no-shm"
        if no_mit_shm:
            if (godot or (run/".seal-enabled").exists() or diagnostic or surface_mode
                    or os.environ.get("SR_OPENING_REAL_VIRTUAL") or
                    pins().get("reference_mode") != "native-calibration"):
                raise ValueError("invalid MIT-SHM-off diagnostic")
            verify_diagnostic_full(game)  # Authenticated original bytes; never write SR.ini.
        with (run/"report.json").open("xb") as report:
            return diagnose(owned_role, obs, run, godot, game, common, report,
                            core=present_mode == "core", warnings=present_mode in ("warnings", "warnings-no-shm"),
                            **({"no_mit_shm": True} if no_mit_shm else {}))
    if surface_mode in ("virtual", "virtual-gdi", "virtual-windowed"):
        check_game(game)
        with (run/"report.json").open("xb") as report:
            return diagnose_surface(obs, run, godot, game, common, report,
                                    gdi=surface_mode == "virtual-gdi",
                                    windowed=surface_mode == "virtual-windowed")
    if diagnostic in ("1", "virtual"):
        check_game(game)
        with (run/"report.json").open("xb") as report:
            if diagnostic == "virtual":
                return diagnose_input(obs, run, godot, game, common, report, virtual=True)
            return diagnose_input(obs, run, godot, game, common, report)
    try:
        editor_ok = private_child(obs, [godot, "--path", str(ROOT), "--headless", "--audio-driver",
                                        "Dummy", "--editor", "--quit"], common, 55) == 0
    except (OSError, RuntimeError, subprocess.SubprocessError):
        editor_ok = False
    if not editor_ok:
        with (run/"report.json").open("xb") as report:
            if free_play:
                from hosted_free_play_pair import editor_failed
                if free_play_passive:
                    if matrix_drain_adopted_children() == "confirmed":
                        editor_failed(report, passive=True)
                elif free_play_first_note:
                    editor_failed(report, continuation=True)
                else:
                    editor_failed(report)
            elif album_exit:
                from hosted_album_exit import editor_failed
                editor_failed(report)
            elif title_click:
                report.write(b'{"status":"NOT_RUN","stage":"click_anchor_editor_import"}')
            else:
                startup_report(report)
        return 2
    check_game(game)
    expected = pins()
    calibration = expected.get("reference_mode") == "native-calibration"
    virtual = os.environ.get("SR_OPENING_REAL_VIRTUAL") == "1"
    if virtual and not calibration:
        raise ValueError("virtual comparison requires native calibration")
    with (run/"report.json").open("x+b") as report:
        if free_play:
            from hosted_free_play_pair import diagnose
            return diagnose(owned_role, restore_game, private_child, diagnostic_nosync_ini, matrix_drain_adopted_children,
                            obs, run, godot, game, common, report, expected["original_zip_sha256"], MAX_ZIP,
                            **({"passive": True} if free_play_passive else {"continuation": True} if free_play_first_note else {}))
        if album_exit:
            # The private anchor script references imported global classes
            # and resources. A cold checkout must pass the same editor
            # bootstrap as every other authored port-backed observer first.
            from hosted_album_exit import diagnose
            return diagnose(owned_role,restore_game,private_child,obs,run,godot,game,common,report,
                            expected["original_zip_sha256"])
        if title_monitor:
            sys.path.insert(0, str(ROOT/"tools/hosted_audio_fixture"))
            import check as fixture
            if title_click:
                from hosted_title_click import diagnose
                return diagnose(owned_role,restore_game,private_child,obs,fixture,run,godot,game,
                                common,report,Path(title_monitor),expected["original_zip_sha256"])
            if title_hover:
                from hosted_title_hover import diagnose
                return diagnose(owned_role,restore_game,private_child,obs,fixture,run,godot,game,
                                common,report,Path(title_monitor),expected["original_zip_sha256"])
            from hosted_title_mix import diagnose
            return diagnose(owned_role, restore_game, obs, fixture, run, godot,
                            game, common, report, Path(title_monitor), expected["original_zip_sha256"])
        if calibration:
            atlas = run/"native-wait.png"
            env = dict(common, SR_OPENING_WAIT_PAK=str(game/"SR.pak"),
                       SR_OPENING_WAIT_OUTPUT=str(atlas))
            try:
                result = private_child(obs, [godot, "--path", str(ROOT), "--headless",
                                       "--audio-driver", "Dummy", "--script",
                                       str(WAIT_EXTRACTOR)], env, 25)
            except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
                return opening_failure(report, "CALIBRATION", "opening_stage_failed")
            if result != 0:
                reason = result.value if isinstance(result, ChildStop) else "native_wait_invalid"
                return opening_failure(report, "CALIBRATION", reason)
        else:
            atlas = None
        return capture_roles(obs, run, godot, game, common, report,
                             atlas=atlas, original_digest=expected["original_zip_sha256"],
                             **({"virtual": True} if virtual else {}),
                             **({"matched_nosync": True} if matched_nosync else {}),
                             **({"escape_probe": True} if escape_probe else {}),
                             **({"letter_probe": True} if letter_probe else {}),
                             **({"story_prefix": True} if story_prefix else {}),
                             **({"story_extension": True} if story_extension else {}),
                             **({"story_clear": True} if story_clear else {}),
                             **({"story_clear_pair": True} if story_clear_pair else {}),
                             **({"story_late": True} if story_late else {}),

                             **({"story_clear_hold": True} if story_clear_hold else {}),

                             **({"story_room": True} if story_room else {}),
                             **({"story_ordinary": True} if story_ordinary else {}),
                             **({"story_env12": True} if story_env12 else {}),
                             **({"story_first_actor": True} if story_first_actor else {}),
                             **({"actor_effects": True} if actor_effects else {}),
                             **({"story_env12_monitor": True} if story_env12_monitor else {}),
                             **({"story_env12_arm": story_env12_arm} if audio_control else {}),
                             **({"story_room_pair": True} if story_room_pair else {}),
                             **({"story_ordinary_pair": True} if story_ordinary_pair else {}),
                             **({"story_port_env12": True} if story_port_env12 else {}),
                             **({"story_actor_pair": True} if story_actor_pair else {}),
                             **({"story_actor_tail": True} if story_actor_tail else {}),
                             **({"story_actor_colon": True} if story_actor_colon else {}),
                             **({"story_original_five": True} if story_original_five else {}),
                             **({"port_natural_pc134": True} if port_natural_pc134 else {}),
                             **({"port_natural_room": True, "room_admission": room_admission} if port_natural_room else {}))


@contextlib.contextmanager
def owned_role(obs, run, name, role, godot, game, common, *, witness=None, virtual=False,
               present_trace=None, windowed_geometry=None, title_audio=False, letter_state=False,
               no_mit_shm=False, clear_pair_nonce=None, port_room_state=False, port_env12_state=False,
               port_actor_state=False, port_actor_tail_state=False, private_display_lease=None,
               port_prefix_lease=None, port_natural_actor_state=False):
    if type(port_natural_actor_state) is not bool or (port_natural_actor_state and (
            port_prefix_lease is None or port_actor_state is not True or port_actor_tail_state)):
        raise ValueError("wrong private natural actor plan")
    if port_prefix_lease is not None and (
            not callable(port_prefix_lease) or (name,role,virtual) != ("port","port",False)
            or letter_state is not True or port_room_state is not True
            or not re.fullmatch("[0-9a-f]{32}",clear_pair_nonce or "")
            or any(x is not None for x in (private_display_lease,witness,present_trace,windowed_geometry))
            or port_actor_state is not port_natural_actor_state
            or any((no_mit_shm,title_audio,port_env12_state,port_actor_tail_state))):
        raise ValueError("wrong private port first-pause display role")
    if private_display_lease is not None and (
            not callable(private_display_lease) or (name,role,virtual) != ("original","original",True)
            or any(x is not None for x in (witness,present_trace,windowed_geometry,clear_pair_nonce))
            or any((title_audio,letter_state,no_mit_shm,port_room_state,port_env12_state,
                    port_actor_state,port_actor_tail_state))):
        raise ValueError("wrong private original display role")
    if type(port_actor_tail_state) is not bool or (port_actor_tail_state and port_actor_state is not True):
        raise ValueError("wrong port actor tail role")
    if type(port_actor_state) is not bool or (port_actor_state and (
            (name, role, virtual) != ("port", "port", False) or port_env12_state
            or not port_room_state or not letter_state or clear_pair_nonce is None or title_audio
            or witness is not None or present_trace is not None or windowed_geometry is not None
            or no_mit_shm)):
        raise ValueError("wrong port actor motion role")
    if type(port_env12_state) is not bool or (port_env12_state and (
            (name, role, virtual) != ("port", "port", False)
            or not port_room_state or not letter_state or clear_pair_nonce is None or title_audio
            or witness is not None or present_trace is not None or windowed_geometry is not None
            or no_mit_shm)):
        raise ValueError("wrong port environment monitor role")
    if type(port_room_state) is not bool or (port_room_state and clear_pair_nonce is None):
        raise ValueError("missing scoped port room projection")
    if clear_pair_nonce is not None and (not letter_state or not re.fullmatch("[0-9a-f]{32}", clear_pair_nonce)):
        raise ValueError("invalid clear projection")
    if letter_state and ((name, role, virtual) != ("port", "port", False)
                         or title_audio or any(x is not None for x in (witness, present_trace, windowed_geometry))):
        raise ValueError("wrong letter state role")
    if title_audio:
        if ((name, role, virtual) not in (("title-audio-original", "original", True),
                                          ("title-audio-port", "port", False))
                or any(x is not None for x in (witness, present_trace, windowed_geometry))):
            raise ValueError("wrong title audio role")
    elif name.startswith("title-audio-"):
        raise ValueError("unapproved title audio")
    if windowed_geometry is not None:
        from windowed_crop import DEBUG as WINDOWED_DEBUG, LiveGeometry, WideStartupError, discover
        if ((name, role, virtual) != ("windowed-large-diagnostic", "original", True)
                or witness is not None or present_trace is not None
                or not isinstance(windowed_geometry, LiveGeometry)):
            raise ValueError("wrong large windowed role")
    elif name == "windowed-large-diagnostic":
        raise ValueError("missing window geometry collector")
    if present_trace is not None:
        from wine_present_trace import DEBUG_WARNINGS, LiveTrace
        if ((name, role, virtual) != ("present-diagnostic", "original", True)
                or witness is not None or not isinstance(present_trace, LiveTrace)):
            raise ValueError("wrong presentation diagnostic role")
    elif name == "present-diagnostic":
        raise ValueError("missing presentation collector")
    if type(no_mit_shm) is not bool or (no_mit_shm and (
            present_trace is None or present_trace.debug != DEBUG_WARNINGS or windowed_geometry is not None
            or witness is not None or title_audio or letter_state)):
        raise ValueError("wrong MIT-SHM-off diagnostic display")
    if witness is not None and (name, role) != ("input-diagnostic", "original"):
        raise ValueError("wrong diagnostic role")
    if virtual and (role != "original" or name not in (
            "calibration", "original", "input-diagnostic", "present-diagnostic", "windowed-large-diagnostic",
            "title-audio-original")):
        raise ValueError("wrong virtual original role")
    sandbox = run/name
    sandbox.mkdir(mode=0o700)
    os.environ.clear()
    os.environ.update(common)
    os.environ.update(env_for(sandbox))
    # This opt-in cannot be enabled by a caller's incidental environment.
    os.environ.pop("SR_OPENING_PORT_ROOM_STATE", None)
    os.environ.pop("SR_OPENING_PORT_ENV12_STATE", None)
    os.environ.pop("SR_OPENING_PORT_ACTOR_STATE", None)
    os.environ.pop(PORT_ACTOR_TAIL_STATE, None)
    os.environ.pop(PORT_NATURAL_ACTOR_STATE, None)
    os.environ["LC_ALL"] = "ja_JP.UTF-8"
    started = False
    try:
        sound = native_null_sink(obs, sandbox) if role == "original" or title_audio or port_env12_state else contextlib.nullcontext()
        large = windowed_geometry is not None
        dimensions = {"size": (800, 600)} if large else {"no_mit_shm": True} if no_mit_shm else {}
        if private_display_lease is not None:
            dimensions["private_lease"] = private_display_lease
        if port_prefix_lease is not None:
            dimensions["port_private_lease"] = port_prefix_lease
        with sound, obs.isolated_display(sandbox, 16 if role == "original" else 24, **dimensions):
            if title_audio or port_env12_state:
                os.environ.update(PULSE_SINK="sr_probe", PULSE_SOURCE="sr_probe.monitor")
            if virtual:
                import wine_virtual_desktop as vd
                try:
                    vd.configure(sandbox, obs, **({"large": True} if large else {}))
                except (OSError, ValueError, subprocess.SubprocessError):
                    if large:
                        raise WideStartupError("desktop_config_failed") from None
                    raise RoleStartupError(vd.UNAVAILABLE) from None
            argv = (["/usr/bin/wine", str(game/"SR.exe")] if role == "original" else
                    [godot, "--path", str(ROOT), "--display-driver", "x11", "--audio-driver",
                     "PulseAudio" if title_audio or port_env12_state else "Dummy",
                     "--rendering-method", "gl_compatibility", "--position", "0,0",
                     "--resolution", "640x480", "res://scenes/main.tscn", "--",
                     f"--game-dir={game}"])
            if letter_state:
                # Run the same scene through a read-only fixed state projection.
                idx = argv.index("res://scenes/main.tscn")
                argv[idx:idx+1] = ["--script", "res://tools/sr_runtime_observer/observe_letter_state.gd"]
                os.environ["SR_OPENING_LETTER_STATE_FILE"] = str(sandbox/"letter-state")
                if clear_pair_nonce is not None:
                    from hosted_story_clear_pair import NONCE_ENV
                    os.environ[NONCE_ENV] = clear_pair_nonce
                if port_room_state:
                    os.environ["SR_OPENING_PORT_ROOM_STATE"] = "1"
                if port_env12_state:
                    os.environ["SR_OPENING_PORT_ENV12_STATE"] = "1"
                if port_actor_state:
                    os.environ["SR_OPENING_PORT_ACTOR_STATE"] = "1"
                if port_actor_tail_state:
                    os.environ[PORT_ACTOR_TAIL_STATE] = "1"
                if port_natural_actor_state:
                    os.environ[PORT_NATURAL_ACTOR_STATE] = "1"
            collector = windowed_geometry if large else present_trace if present_trace is not None else witness
            env = (dict(os.environ, WINEDEBUG=WINDOWED_DEBUG) if large else
                   dict(os.environ, WINEDEBUG=present_trace.debug)
                   if present_trace is not None else
                   dict(os.environ, WINEDEBUG="-all,+x11drv,+cursor,+message")
                   if witness is not None else None)
            process = subprocess.Popen(argv, cwd=game if role == "original" else ROOT,
                                       start_new_session=True, stdin=subprocess.DEVNULL,
                                       env=env, stderr=subprocess.PIPE if collector is not None else None)
            try:
                with collector.reading(process.stderr) if collector is not None else contextlib.nullcontext():
                    try:
                        xid = discover(obs, process, windowed_geometry) if large else role_window(obs, process)
                    except (OSError, RuntimeError, ValueError, subprocess.SubprocessError):
                        if virtual and not large:
                            raise RoleStartupError(vd.NO_CHILD) from None
                        raise
                    started = True
                    yield process, xid
            finally:
                obs.terminate(process)
    except RoleStartupError:
        raise
    except (OSError, RuntimeError, ValueError, subprocess.SubprocessError) as err:
        if started:
            raise
        if windowed_geometry is not None:
            if isinstance(err, WideStartupError):
                raise
            raise WideStartupError("startup_io") from None
        raise RoleStartupError("driver_startup") from err


def diagnose_input(obs, run, godot, game, common, report, *, virtual=False):
    import native_opening_calibration as cal
    from native_input_trace import LiveInputWitness, UNAVAILABLE, owned_root_xid
    from opening_first_route import OwnedOpeningWindow
    from xserver_button import XButtonWitness
    import wine_virtual_desktop as vd

    witness = LiveInputWitness()
    xbutton = None
    checkpoint = obs.STOP.checkpoint
    try:
        options = {"virtual": True} if virtual else {}
        with owned_role(obs, run, "input-diagnostic", "original", godot, game, common,
                        witness=witness, **options) as (process, xid):
            window = OwnedOpeningWindow(os.environ["DISPLAY"], int(xid), 16, "original", process.pid,
                                        **({"exact_focus": True} if virtual else {}))
            window.check()
            root = owned_root_xid(window.env)
            parent = vd.verify_parent(int(xid), root, window.env) if virtual else None
            window.command("mousemove", "639", "479")
            with cal.owned_wait(process.pid, game/"SR.exe") as vm_wait:
                if vm_wait is None:
                    raise cal.CalibrationError("native_vm_reader_unavailable")
                cal.observe_title(window, checkpoint)
                if virtual and vd.verify_parent(int(xid), root, window.env) != parent:
                    raise vd.UnverifiedDesktop(vd.NO_CHILD)
                with XButtonWitness(window.env, root, int(xid), cal.opening_pair.START,
                                    **({"parent": parent} if virtual else {})) as xbutton:
                    cal.start_verified(window, checkpoint, witness=witness,
                                       root_xid=root, xbutton=xbutton)
                deadline = time.monotonic() + 2
                while time.monotonic() < deadline:
                    checkpoint()
                    window.check()
                    time.sleep(.10)
                if virtual and vd.verify_parent(int(xid), root, window.env) != parent:
                    raise vd.UnverifiedDesktop(vd.NO_CHILD)
                result = witness.result()
    except RoleStartupError as err:
        if not virtual:
            startup_report(report)
            return 2
        result = str(err) if str(err) in vd.TERMINALS else vd.NO_CHILD
    except vd.UnverifiedDesktop:
        result = vd.NO_CHILD
    except cal.CalibrationError as err:
        result = str(err)
    except (OSError, ValueError, subprocess.SubprocessError):
        result = vd.NO_CHILD if virtual else UNAVAILABLE
    row = {"status": "NOT_RUN", "first": result}
    if witness.root_focus_fallback:
        row["root_focus_fallback"] = True
    if xbutton is not None:
        row["xbutton"] = xbutton.result()
    report.write(json.dumps(row).encode("ascii"))
    return 2


def diagnose_surface(obs, run, godot, game, common, report, *, gdi=False, windowed=False):
    """Separate original-only run; video verdicts and capture are never called."""
    import native_opening_calibration as cal
    from opening_first_route import VirtualOpeningWindow
    from opening_x11_diagnostic import BLACK, probe

    results = {"exact_wait": {}, "other": {}}
    budget = {"exact_wait": 8, "other": 4}
    report_status = "surface_no_black_observed"
    exact_frames = exact_black = valid_streak = 0
    stable_valid = False
    anchor = None
    anchor_time = 0.
    # Only this original-only diagnostic requests a different Wine renderer.
    # Wine 9 reads WINE_D3D_CONFIG in wined3d_main.c; do not propagate it to
    # the downloader, the port, or any normal scoring run.
    if gdi:
        common = dict(common, WINE_D3D_CONFIG="renderer=gdi")
    try:
        if windowed:
            if gdi:
                raise ValueError("confounded surface diagnostic")
            set_diagnostic_windowed(game)
        with owned_role(obs, run, "input-diagnostic", "original", godot, game,
                        common, virtual=True) as (process, xid):
            window = VirtualOpeningWindow(os.environ["DISPLAY"], int(xid), 16,
                                          "original", process.pid)
            checkpoint = obs.STOP.checkpoint
            window.command("mousemove", "639", "479")
            with cal.owned_wait(process.pid, game/"SR.exe") as vm:
                if vm is None:
                    raise cal.CalibrationError("native_vm_reader_unavailable")
                title = cal.observe_title(window, checkpoint)
                cal.start_verified(window, checkpoint)
                deadline = time.monotonic() + 24
                while time.monotonic() < deadline and budget["exact_wait"]:
                    checkpoint()
                    first = vm()
                    window.check()
                    frame = window.grab()
                    second = vm()
                    stamp = time.monotonic()
                    exact = first is second is cal.WaitSample.EXACT_WAIT
                    usable = frame.size == cal.SIZE and frame.mode == "RGB"
                    black = usable and frame.getbbox() is None
                    if exact:
                        exact_frames += 1
                        exact_black += int(black)
                    if not stable_valid:
                        if exact and usable and not black and cal.calibrated_pause(title, frame):
                            pixels = cal.grid(frame)
                            if anchor is None or not cal.scene_close(anchor, pixels):
                                anchor, anchor_time, valid_streak = pixels, stamp, 1
                            else:
                                valid_streak += 1
                                stable_valid = valid_streak >= 4 and stamp - anchor_time >= .50
                        else:
                            anchor, valid_streak = None, 0
                    if black:
                        phase = "exact_wait" if exact else "other"
                        if budget[phase]:
                            budget[phase] -= 1
                            result = probe(window, expected_black=BLACK)
                            if phase == "exact_wait" and vm() is not cal.WaitSample.EXACT_WAIT:
                                # Do not label a probe as an exact-wait observation
                                # when the native bracket broke during probing.
                                report_status = "surface_partial"
                            else:
                                dst = results[phase]
                                dst[result.value] = dst.get(result.value, 0) + 1
                                report_status = "surface_observed"
                    time.sleep(.10)
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
        report_status = "surface_partial"
    report.write(json.dumps({"status": "NOT_RUN", "first": report_status,
                             "surface": results, "exact_frames": exact_frames,
                             "exact_black": exact_black, "stable_valid": stable_valid}).encode("ascii"))
    return 2


def published_surface(rc, path):
    """Only a typed, bounded summary may leave private runner temp."""
    from opening_x11_diagnostic import Result

    if rc != 2:
        return None
    try:
        with path.open("rb") as report:
            row = read_report(report)
        if (set(row) != {"status", "first", "surface", "exact_frames", "exact_black",
                         "stable_valid"} or row["status"] != "NOT_RUN"
                or row["first"] not in ("surface_no_black_observed", "surface_partial",
                                        "surface_observed")):
            return None
        phases = row["surface"]
        if not isinstance(phases, dict) or set(phases) != {"exact_wait", "other"}:
            return None
        allowed = {x.value for x in Result}
        fields = []
        for phase, limit in (("exact_wait", 8), ("other", 4)):
            counts = phases[phase]
            if (not isinstance(counts, dict) or set(counts) - allowed or
                    any(type(x) is not int or not 1 <= x <= limit for x in counts.values())
                    or sum(counts.values()) > limit):
                return None
            fields.extend(f"{phase}:{name}:{count}" for name, count in sorted(counts.items()))
        if (row["first"] == "surface_no_black_observed" and fields or
                row["first"] == "surface_observed" and not fields):
            return None
        exact_frames, exact_black, stable = row["exact_frames"], row["exact_black"], row["stable_valid"]
        if (type(exact_frames) is not int or type(exact_black) is not int or type(stable) is not bool
                or not 0 <= exact_black <= exact_frames <= 240 or (stable and exact_frames < 4)
                or sum(phases["exact_wait"].values()) > exact_black):
            return None
        health = f"exact={exact_frames} black={exact_black} stable={int(stable)}"
        return row["first"], ",".join(fields) or "none", health
    except (OSError, ValueError, TypeError, RecursionError):
        return None


def reset_report(report):
    report.seek(0)
    report.truncate()
    report.flush()


def opening_failure(report, phase, reason):
    if phase not in OPENING_PHASES:
        raise ValueError("unknown opening phase")
    reset_report(report)
    report.write(json.dumps({"status": "NOT_RUN", "first": reason,
                             "opening_phase": phase}).encode("ascii"))
    return 2


def role_receipt(report, rc, phase, *, capture_side=None):
    # Read only the trusted driver child's bounded output. Envelope phase
    # is derived here, never copied from the child's row.
    def fail(reason):
        return opening_failure(report, phase, reason)

    if isinstance(rc, ChildStop):
        return fail(rc.value)
    if rc not in ((0, 2) if capture_side is not None else (0, 1, 2)):
        return fail("opening_child_exit")
    try:
        report.seek(0)
        row = read_report(report)
    except EmptyReport:
        return fail("opening_child_report_missing")
    except (OSError, UnicodeError, ValueError, TypeError, RecursionError):
        return fail("opening_child_report_invalid")
    if capture_side is not None and rc == 0:
        if row == {"status": "RECORDED_PRIVATE_VISUAL", "side": capture_side}:
            return 0
        return fail("opening_child_report_invalid")
    status, reason = classify_report(rc, row, allow_pair=capture_side is None)
    from opening_first_route import COMPARE_EVIDENCE_CURSORS
    if reason == "unverified" or (phase != "COMPARE" and reason in COMPARE_EVIDENCE_CURSORS):
        return fail("opening_child_report_invalid")
    if status == "NOT_RUN":
        # Do not forward arbitrary text, untrusted phase, or unread bytes.
        return fail(reason)
    return rc


def capture_roles(obs, run, godot, game, common, report, *,
                  atlas=None, original_digest=None, virtual=False, matched_nosync=False,
                  escape_probe=False, letter_probe=False, story_prefix=False, story_extension=False,
                  story_clear=False, story_clear_pair=False, story_late=False, story_clear_hold=False, story_room=False, story_ordinary=False, story_env12=False, story_room_pair=False, story_first_actor=False,
                  story_env12_monitor=False, story_env12_arm="enabled", actor_effects=False,
                  story_ordinary_pair=False, story_port_env12=False, story_actor_pair=False, story_actor_tail=False,
                  story_actor_colon=False, story_original_five=False, port_natural_pc134=False, port_natural_room=False,
                  room_admission=None):
    if type(port_natural_room) is not bool or (port_natural_room and port_natural_pc134 is not True):
        raise ValueError("wrong natural port room capture role")
    if port_natural_room:
        from hosted_port_natural_pc134 import valid_room_admission
        if not valid_room_admission(room_admission,run,godot):
            raise ValueError("wrong natural port room admission")
    elif room_admission is not None:
        raise ValueError("unexpected natural port room admission")
    if type(port_natural_pc134) is not bool or (port_natural_pc134 and (
            not (matched_nosync and virtual) or atlas is None or
            game != run/"game" or not original_digest or os.path.lexists(run/".seal-enabled")
            or any((escape_probe,letter_probe,story_prefix,story_extension,story_clear,story_clear_pair,
                    story_late,story_clear_hold,story_room,story_ordinary,story_env12,story_room_pair,
                    story_first_actor,story_env12_monitor,actor_effects,story_ordinary_pair,story_port_env12,
                    story_actor_pair,story_actor_tail,story_actor_colon,story_original_five)))):
        raise ValueError("wrong port first pause capture role")
    if type(story_original_five) is not bool or (story_original_five and (
            not (story_prefix and matched_nosync and virtual) or atlas is None
            or game != run/"game" or not original_digest or os.path.lexists(run/".seal-enabled")
            or any((escape_probe,letter_probe,story_extension,story_clear,story_clear_pair,story_late,
                    story_clear_hold,story_room,story_ordinary,story_env12,story_room_pair,story_first_actor,
                    story_env12_monitor,actor_effects,story_ordinary_pair,story_port_env12,story_actor_pair,
                    story_actor_tail,story_actor_colon)))):
        raise ValueError("wrong original five capture role")
    if type(story_actor_colon) is not bool or (story_actor_colon and (
            story_actor_pair is not True or story_actor_tail is not False)):
        raise ValueError("colon cadence requires a passive actor pair without tail")
    if type(story_actor_tail) is not bool or (story_actor_tail and story_actor_pair is not True):
        raise ValueError("next-line mode requires the paired actor worker")
    if type(story_actor_pair) is not bool or (story_actor_pair and (
            atlas is None or game != run/"game" or not original_digest or (run/".seal-enabled").is_symlink())):
        raise ValueError("actor motion pair requires an independent calibrated copy")
    if type(story_port_env12) is not bool:
        raise ValueError("invalid port monitor mode")
    if type(story_ordinary_pair) is not bool or (story_ordinary_pair and not story_room_pair):
        raise ValueError("ordinary pair requires the same paired role plan")
    if type(actor_effects) is not bool or (actor_effects and not story_first_actor):
        raise ValueError("invalid scoped actor effects capture")
    if story_env12_arm not in ENV12_ARMS or (not story_env12_monitor and story_env12_arm != "enabled"):
        raise ValueError("invalid scoped story monitor arm")
    import wine_virtual_desktop as vd
    if virtual and atlas is None:
        raise ValueError("virtual comparison needs native calibration")
    if matched_nosync and not virtual:
        raise ValueError("matched NoSync requires a virtual pair")
    if escape_probe and (not matched_nosync or (run/".seal-enabled").exists()):
        raise ValueError("escape probe requires a non-exporting matched NoSync pair")
    if letter_probe and (escape_probe or not matched_nosync or (run/".seal-enabled").exists()):
        raise ValueError("letter probe requires a non-exporting matched NoSync pair")
    if ((story_clear_hold and not story_clear_pair) or sum((story_clear, story_extension, story_clear_pair, story_late, story_room, story_ordinary, story_env12, story_room_pair, story_first_actor, story_env12_monitor, story_port_env12, story_actor_pair)) > 1
            or ((story_clear or story_extension or story_clear_pair or story_late or story_room or story_ordinary or story_env12 or story_room_pair or story_first_actor or story_env12_monitor or story_port_env12 or story_actor_pair) and not story_prefix)):
        raise ValueError("one story extension requires the original prefix")
    if story_prefix and (escape_probe or letter_probe or not matched_nosync
                         or (run/".seal-enabled").exists()
                         or ((story_room_pair or story_first_actor) and (run/".seal-enabled").is_symlink())):
        raise ValueError("story prefix requires non-exporting original NoSync calibration")
    if (story_env12_monitor or story_port_env12) and (
            atlas is None or game != run/"game" or (run/".seal-enabled").is_symlink()):
        raise ValueError("original monitor requires an independent calibrated copy")
    actor_sides, actor_scope = {}, object() if story_actor_pair else None
    if story_actor_pair:
        import hosted_story_actor_pair as actor_pair
    tail_sides = {}
    if story_actor_tail:
        import hosted_story_next_line_pair as tail_pair
    if story_actor_colon:
        import hosted_story_actor_colon as colon_pair
        from opening_live_actor_cadence import ColonSession, MODE
        colon_session=ColonSession(mode=MODE)

    def save_actor_pair():
        reset_report(report)
        row = (colon_pair.worker_row(actor_sides,actor_scope,colon_session) if story_actor_colon else
               tail_pair.worker_row(tail_sides,actor_scope) if story_actor_tail else
               actor_pair.worker_row(actor_sides,actor_scope))
        report.write(json.dumps(row, allow_nan=False).encode("ascii"))
        return 2  # Scoped side differences only; no overall parity or coverage credit.

    monitor_profile = None
    escape_rows, letter_rows, clear_rows, room_rows = {}, {}, {}, {}
    room_pair = None
    if story_room_pair:
        import hosted_story_room_pair as room_pair

    def save_room_pair():
        reset_report(report)
        report.write(json.dumps(room_pair.paired(room_rows, through_956=story_ordinary_pair),
                                allow_nan=False).encode("ascii"))
        return 2  # Endpoint receipt only; never claim generic paired visual parity.

    def role_failure(phase, reason, pair_stage):
        if story_actor_pair:
            raise actor_pair.RoleRefusal("actor_pair_role_scope")
        if story_room_pair:
            raise room_pair.RoleRefusal(pair_stage)
        return opening_failure(report, phase, reason)

    virtual_options = {"virtual": True} if virtual else {}
    restore_options = {"nosync": True} if matched_nosync else {}

    def restore_failure(phase, err):
        reason = (err.stage.value if matched_nosync and isinstance(err, SourceFailure)
                  and err.stage is SourceStage.NOSYNC_INI_UNVERIFIED else "opening_stage_failed")
        return opening_failure(report, phase, reason)

    if atlas is not None:
        import native_opening_calibration as cal
        from opening_first_route import OwnedOpeningWindow, VirtualOpeningWindow
        factory = VirtualOpeningWindow if virtual else OwnedOpeningWindow
        frames = None
        if (run/".seal-enabled").is_file():
            from opening_evidence import CalibrationFrames
            frames = CalibrationFrames(run/"calibration-evidence")
        try:
            with owned_role(obs, run, "calibration", "original", godot, game, common,
                            **virtual_options) as (process, xid):
                window = factory(os.environ["DISPLAY"], int(xid), 16, "original", process.pid)
                cal.calibrate(window, process, game/"SR.exe", atlas, run/"pair"/"refs",
                              obs.STOP.checkpoint, **({"frames": frames} if frames is not None else {}))
        except RoleStartupError as err:
            reason = str(err) if virtual and str(err) in vd.TERMINALS else "driver_startup"
            return opening_failure(report, "CALIBRATION", reason)
        except cal.CalibrationError as err:
            code = str(err)
            if virtual and code == "native_start_hover_unverified":
                code = "native_calibration_start_hover_unverified"
            elif code not in cal.TERMINALS:
                code = "opening_stage_failed"
            return opening_failure(report, "CALIBRATION", code)
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
            return opening_failure(report, "CALIBRATION", vd.NO_CHILD if virtual else "opening_stage_failed")
        finally:
            if frames is not None:
                try:
                    frames.finish()
                except (OSError, ValueError):
                    pass  # Diagnostic capture must not change calibration status.
        # There is no measurement manifest from the calibration instance.
        # Starts below have distinct profiles and fresh pristine resources.
        try:
            if story_port_env12:
                from hosted_port_env12_monitor import prepare_port_enabled
                restore_game(run, game, original_digest)
                monitor_profile = prepare_port_enabled(run)
            elif story_env12_monitor:
                from hosted_story_env12_monitor import prepare_arm, prepare_enabled
                restore_game(run, game, original_digest)
                monitor_profile = (prepare_enabled(run) if story_env12_arm == "enabled"
                                   else prepare_arm(run, story_env12_arm))
            else:
                restore_game(run, game, original_digest, **restore_options)
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as err:
            return restore_failure("RESTORE_AFTER_CALIBRATION", err)

    if story_original_five:
        from hosted_original_five import capture
        return capture(sys.modules[__name__],obs,run,godot,game,common,report)
    if port_natural_pc134:
        from hosted_port_natural_pc134 import capture, capture_room
        args = (sys.modules[__name__],obs,run,godot,game,common,report)
        return capture_room(*args,admission=room_admission) if port_natural_room else capture(*args)

    clear_nonce = None
    if story_clear_pair or story_room_pair or story_port_env12 or story_actor_pair:
        import secrets
        clear_nonce = secrets.token_hex(16)
    roles = (("port",) if story_port_env12 else
             ("original",) if story_prefix and not (story_clear_pair or story_room_pair or story_actor_pair) else
             ("original", "port"))
    for role in roles:
        phase = "ORIGINAL_CAPTURE" if role == "original" else "PORT_CAPTURE"
        virtual_original = virtual and role == "original"
        launched_driver = False
        actor_route = tail_attempt = colon_slot = None
        role_exited = False
        try:
            with owned_role(obs, run, role, role, godot, game, common,
                            **(virtual_options if virtual_original else {}),
                            **({"letter_state": True} if (letter_probe or story_clear_pair or story_room_pair or story_port_env12 or story_actor_pair)
                               and role == "port" else {}),
                            **({"clear_pair_nonce": clear_nonce} if clear_nonce is not None and role == "port" else {}),
                            **({"port_room_state": True} if (story_room_pair or story_port_env12 or story_actor_pair) and role == "port" else {}),
                            **({"port_env12_state": True} if story_port_env12 and role == "port" else {}),
                            **({"port_actor_state": True} if story_actor_pair and role == "port" else {}),
                            **({"port_actor_tail_state": True} if story_actor_tail and role == "port" else {})) as (process, xid):
                env = dict(os.environ, SR_OPENING_WINDOW=xid, SR_OPENING_OWNER_PID=str(process.pid))
                if virtual:
                    env["SR_OPENING_VIRTUAL_PAIR"] = "1"
                if virtual_original:
                    window = VirtualOpeningWindow(env["DISPLAY"], int(xid), 16, role, process.pid)
                    with cal.owned_wait(process.pid, game/"SR.exe") as vm_wait:
                        if vm_wait is None:
                            return role_failure(phase, "native_vm_reader_unavailable", "room_pair_role_scope")
                    root_xid, parent_xid = window.desktop_binding
                    env.update(SR_OPENING_VIRTUAL_ROOT=str(root_xid),
                               SR_OPENING_VIRTUAL_PARENT=str(parent_xid))
                if role == "port":
                    env["SR_OPENING_PORT_PROJECT"] = str(ROOT)
                reset_report(report)
                launched_driver = True
                result = private_child(obs, [sys.executable, "-B", str(DRIVER), "capture", role],
                                       env, 70, stdout=report)
                receipt = role_receipt(report, result, phase, capture_side=role)
                if receipt != 0:
                    if story_actor_pair:
                        raise actor_pair.RoleRefusal("actor_pair_opening_prefix")
                    if story_room_pair:
                        raise room_pair.RoleRefusal("room_pair_opening_prefix")
                    return receipt
                if story_actor_colon:
                    with colon_session.role(role) as colon_slot:
                        if role == "original":
                            from opening_a01_first_actor import capture
                            actor_route = capture(obs,run,game,process,xid,effects=True,cadence=colon_slot)
                        else:
                            from opening_port_actor_route import capture_port
                            actor_route = capture_port(obs,run,process,xid,nonce=clear_nonce,cadence=colon_slot)
                elif story_actor_pair:
                    tail_options = {}
                    if story_actor_tail:
                        tail_attempt = tail_pair.Attempt(role,process,xid)
                        tail_options["tail"] = tail_attempt
                    if role == "original":
                        from opening_a01_first_actor import capture
                        actor_route = capture(obs,run,game,process,xid,effects=True,**tail_options)
                    else:
                        from opening_port_actor_passive import capture_motion
                        from opening_port_actor_route import capture_port
                        actor_route = capture_port(obs,run,process,xid,nonce=clear_nonce,passive=capture_motion,**tail_options)
                elif story_room_pair:
                    if role == "original":
                        room_rows[role] = room_pair.capture_original(
                            obs, run, game, process, xid, **({"through_956": True} if story_ordinary_pair else {}))
                    else:
                        from hosted_port_room_route import capture_port
                        room_rows[role] = capture_port(
                            obs, run, role, process, xid, nonce=clear_nonce,
                            **({"through_956": True} if story_ordinary_pair else {}))
                elif story_clear_pair:
                    from hosted_story_clear_pair import capture as capture_pc444
                    clear_rows[role] = capture_pc444(obs, run, game, role, process, xid,
                                                     nonce=clear_nonce if role == "port" else None,
                                                     **({"long_hold":True} if story_clear_hold else {}))
                elif story_prefix:
                    if story_port_env12:
                        sys.path.insert(0, str(ROOT/"tools/hosted_audio_fixture"))
                        import check as fixture
                        from hosted_story_env12_monitor import PRIVATE
                        from hosted_port_env12_monitor import capture_port
                        row = capture_port(obs,fixture,run,process,xid,nonce=clear_nonce,
                                           monitor=run/PRIVATE,prepared=monitor_profile)
                    elif story_env12_monitor:
                        sys.path.insert(0, str(ROOT/"tools/hosted_audio_fixture"))
                        import check as fixture
                        from hosted_story_env12_monitor import capture
                        row = capture(obs, fixture, run, game, process, xid, monitor_profile,
                                      **({"arm": story_env12_arm} if story_env12_arm != "enabled" else {}))
                    elif story_first_actor:
                        from opening_a01_first_actor import capture
                        row = capture(obs, run, game, process, xid,
                                      **({"effects": True} if actor_effects else {}))
                    elif story_env12:
                        from opening_a01_env12 import capture
                        row = capture(obs, run, game, process, xid)
                    elif story_ordinary:
                        from opening_a01_room_ordinary import capture
                        row = capture(obs, run, game, process, xid)
                    elif story_room:
                        from opening_a01_room_handoff import capture
                        row = capture(obs, run, game, process, xid)
                    elif story_late:
                        from opening_a01_last_letter import capture
                        row = capture(obs, run, game, process, xid)
                    else:
                        from opening_story_prefix import receipt as capture_story
                        row = capture_story(obs, run, game, process, xid,
                                            **({"extend": True} if story_extension else {}),
                                            **({"clear": True} if story_clear else {}))
                    reset_report(report)
                    report.write(json.dumps(row, allow_nan=False).encode("ascii"))
                    return 2  # Original-only; never compare or claim paired parity.
                if escape_probe:
                    from hosted_escape_capture import receipt as capture_escape_panel
                    escape_rows[role] = capture_escape_panel(obs, run, game, role, process, xid)
                if letter_probe:
                    from hosted_letter_capture import receipt as capture_letter
                    letter_rows[role] = capture_letter(obs, run, game, role, process, xid)
            role_exited = True
        except RoleStartupError as err:
            if story_actor_pair:
                actor_route = actor_pair.refusal("actor_pair_role_startup")
            elif story_room_pair:
                room_rows[role] = {"status": "NOT_RUN", "stage": "room_pair_role_startup"}
            else:
                reason = str(err) if virtual_original and str(err) in vd.TERMINALS else "driver_startup"
                return opening_failure(report, phase, reason)
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as err:
            if story_actor_pair:
                actor_route = actor_pair.refusal(err.stage if type(err) is actor_pair.RoleRefusal else "actor_pair_role_scope")
            elif story_room_pair:
                stage = str(err) if isinstance(err, room_pair.RoleRefusal) else "room_pair_role_scope"
                room_rows[role] = {"status": "NOT_RUN", "stage": stage}
            else:
                reason = "opening_stage_failed"
                if virtual_original and not launched_driver:
                    reason = str(err) if isinstance(err, cal.CalibrationError) and str(err) in cal.TERMINALS else vd.NO_CHILD
                return opening_failure(report, phase, reason)
        if story_actor_pair:
            # Only an exited owned role may yield a side for this in-process pair.
            obs.STOP.checkpoint()
            if story_actor_colon:
                admitted = (colon_slot is not None and
                            colon_session.complete(colon_slot,actor_route,exited=role_exited))
                actor_sides[role] = actor_pair.owned(actor_scope,role,actor_route)
                if not admitted:
                    if actor_sides[role].route["status"] == "OBSERVED":
                        actor_sides[role] = actor_pair.owned(actor_scope,role,actor_pair.refusal("actor_pair_role_scope"))
                    if role == "original":
                        actor_sides["port"] = actor_pair.owned(actor_scope,"port",actor_pair.refusal())
                        return save_actor_pair()
            elif story_actor_tail:
                if role_exited and tail_attempt is not None:
                    tail_sides[role] = tail_attempt.after_teardown(actor_scope,actor_route)
                else:
                    tail_sides[role] = tail_pair.Side(actor_scope,role,tail_pair.refusal(role,"role_teardown_unverified"))
                    if role == "original":
                        tail_sides["port"] = tail_pair.Side(actor_scope,"port",
                            tail_pair.refusal("port","prior_role_teardown_unverified"))
                        return save_actor_pair()
            else:
                actor_sides[role] = actor_pair.owned(actor_scope,role,actor_route)
        if story_room_pair:
            # Cancellation must not launch or prepare a second role.
            obs.STOP.checkpoint()
        if role == "original" and atlas is not None:
            try:
                restore_game(run, game, original_digest, **restore_options)
                (run/"original_zip_sha256.zip").unlink()
            except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as err:
                if story_actor_pair:
                    if story_actor_tail:
                        tail_sides["port"] = tail_pair.Side(actor_scope,"port",tail_pair.refusal("port","restore_before_port"))
                    else:
                        actor_sides["port"] = actor_pair.owned(actor_scope,"port",actor_pair.refusal("actor_pair_restore_before_port"))
                    return save_actor_pair()
                if story_room_pair:
                    room_rows["port"] = {"status": "NOT_RUN", "stage": "room_pair_restore_before_port"}
                    return save_room_pair()
                return restore_failure("RESTORE_AFTER_ORIGINAL", err)
    if story_actor_pair:
        return save_actor_pair()
    if story_room_pair:
        return save_room_pair()
    reset_report(report)
    if story_clear_pair:
        from hosted_story_clear_pair import paired
        report.write(json.dumps(paired(clear_rows, long_hold=story_clear_hold), allow_nan=False).encode("ascii"))
        return 2  # A specific paired acquisition report, not opening/gameplay parity.
    compare_env = dict(common, SR_OPENING_VIRTUAL_PAIR="1") if virtual else common
    if matched_nosync:
        compare_env["SR_OPENING_RAIN_REPLAY"] = "1"
    try:
        result = private_child(obs, [sys.executable, "-B", str(DRIVER), "compare"], compare_env, 35,
                               stdout=report)
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
        return opening_failure(report, "COMPARE", "opening_stage_failed")
    receipt = role_receipt(report, result, "COMPARE")
    if escape_probe and receipt == 0:
        # An Escape sidecar cannot change the ordinary game-opening verdict.
        report.seek(0)
        row = read_report(report)
        reset_report(report)
        report.write(json.dumps(dict(row, escape_panel=escape_rows), allow_nan=False).encode("ascii"))
    if letter_probe and receipt == 0:
        report.seek(0)
        row = read_report(report)
        reset_report(report)
        report.write(json.dumps(dict(row, letter_continuation=letter_rows), allow_nan=False).encode("ascii"))
    return receipt


def matrix_has_no_children():
    """Accept only kernel ECHILD; preflight never adopts/reaps by assumption."""
    try:
        os.waitid(os.P_ALL, 0, os.WEXITED | os.WNOHANG | os.WNOWAIT)
    except OSError as err:
        return err.errno == errno.ECHILD
    return False


def matrix_drain_adopted_children(*, grace=MATRIX_REAP_GRACE, now=time.monotonic, sleep=time.sleep):
    """Only after a normal worker was joined in this isolated subreaper."""
    deadline = now() + grace
    for _ in range(MATRIX_REAP_LIMIT):
        try:
            # WEXITED without WNOWAIT consumes exited children only. Live
            # adopted children are never signalled or polled by numeric PID.
            exited = os.waitid(os.P_ALL, 0, os.WEXITED | os.WNOHANG)
        except OSError as err:
            return "confirmed" if err.errno == errno.ECHILD else "wait_error"
        if exited is not None:
            if now() >= deadline:
                break
            continue
        left = deadline - now()
        if left <= 0:
            return "children_still_live"
        sleep(min(MATRIX_REAP_POLL, left))
    return "reap_budget"


class _MatrixReceiptSnapshot:
    """Adapt a bounded in-memory snapshot to the existing strict publishers."""
    def __init__(self, raw):
        self._raw = raw

    def open(self, mode):
        if mode != "rb":
            raise ValueError("unexpected matrix receipt mode")
        return io.BytesIO(self._raw)


def matrix_published(publish, rc, path):
    # The joined worker normally owns this receipt. If its cleanup failed,
    # only preserve an immutable typed snapshot, not a mutable path or pipe.
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
        with os.fdopen(fd, "rb") as report:
            before = os.fstat(report.fileno())
            if (not stat.S_ISREG(before.st_mode) or before.st_uid != os.geteuid() or
                    before.st_nlink != 1 or not 0 < before.st_size <= REPORT_MAX):
                return None
            raw = report.read(REPORT_MAX + 1)
            after = os.fstat(report.fileno())
            if (len(raw) != before.st_size or after.st_size != before.st_size or
                    after.st_mtime_ns != before.st_mtime_ns or after.st_ctime_ns != before.st_ctime_ns):
                return None
        return publish(rc, _MatrixReceiptSnapshot(raw), read_report)
    except OSError:
        return None


def run_original_diagnostic_matrix(parent, archive, digest, *, fps_profiles=False):
    """Reuse only the pinned archive, not a mutable extraction or fixture."""
    # The parent is isolated to this opt-in matrix. Adopt any leaked worker
    # descendants even if they started a new session. We never signal them here.
    sys.path.insert(0, str(ROOT/"tools/hosted_synthetic"))
    from observe import enable_subreaper
    from hosted_present_trace import published as present_report
    from hosted_windowed_large import published as wide_report

    if fps_profiles:
        arms = tuple((name, "SR_OPENING_NATIVE_PRESENT_TRACE", "core", present_report, nosync)
                     for name, nosync in (("full_before", False), ("nosync", True), ("full_after", False)))
    else:
        arms = (("windowed_large", "SR_OPENING_NATIVE_WINDOWED_LARGE", "1", wide_report, False),
                ("present_core", "SR_OPENING_NATIVE_PRESENT_TRACE", "core", present_report, False))
    enable_subreaper()
    continue_arms = matrix_has_no_children()
    for name, setting, value, publish, nosync in arms:
        if not continue_arms:
            print(f"OPENING_MATRIX_ARM={name} CURSOR=prior_arm_cleanup_unverified SUMMARY=none",
                  flush=True)
            continue
        # Sequential extraction and cleanup cap peak disk use to one archive,
        # one game directory and one Wine fixture. unpack revalidates the
        # pinned SHA on the same open file it extracts, for each arm.
        with tempfile.TemporaryDirectory(prefix=name + "-", dir=parent) as raw:
            run = Path(raw)
            env = dict(env_for(run), **{setting: value})
            (run/"pair").mkdir(mode=0o700)
            unpack(archive, run/"game", digest)
            if fps_profiles:
                try:
                    if nosync:
                        set_diagnostic_nosync(run/"game")
                    else:
                        verify_diagnostic_full(run/"game")
                except SourceFailure as err:
                    print(f"OPENING_MATRIX_ARM={name} CURSOR={err.stage.value} SUMMARY=none", flush=True)
                    raise
            details = None
            cleanup = None
            try:
                child = subprocess.Popen(
                    ["/usr/bin/timeout", "--foreground", "--kill-after=35s", MATRIX_ARM_TIMEOUT,
                     sys.executable, "-B", __file__, "_worker", raw, ""],
                    cwd=ROOT, env=env, stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            except OSError:
                # Failed launch: there is no running worker to overlap.
                stage = "opening_worker_spawn_unavailable"
            else:
                # timeout --foreground watches the worker, not the independent
                # process groups it owns. After any abnormal exit, do not start
                # another arm without the worker's normal cleanup contract.
                try:
                    rc = child.wait()
                except (OSError, subprocess.SubprocessError):
                    continue_arms = False
                    stage = "opening_worker_exception"
                else:
                    if rc != 2:
                        continue_arms = False
                        stage = "opening_worker_timeout" if rc == 124 else "opening_worker_exit"
                    else:
                        cleanup = matrix_drain_adopted_children()
                        if cleanup != "confirmed":
                            continue_arms = False
                            stage = "opening_worker_cleanup_unverified"
                        else:
                            cleanup = None
                            stage = "opening_worker_report_unverified"
                        details = matrix_published(publish, rc, run/"report.json")
        telemetry = ""
        if details is not None:
            detail_stage, summary = details
            if cleanup is None:
                stage = detail_stage
            else:
                telemetry = f" DIAGNOSTIC_CURSOR={detail_stage}"
        else:
            summary = "none"
        if cleanup is not None:
            telemetry = f" CLEANUP={cleanup}" + telemetry
        print(f"OPENING_MATRIX_ARM={name} CURSOR={stage}{telemetry} SUMMARY={summary}", flush=True)


def main():
    if len(sys.argv) > 1 and sys.argv[1] == "_worker":
        return inner(Path(sys.argv[2]), sys.argv[3])
    cursor = "preflight"
    status, stage = "NOT_RUN", "unverified"
    input_details, opening_details = {}, {}
    surface_details = present_details = large_details = title_mix_details = title_hover_details = title_click_details = album_exit_details = None
    story_prefix = story_clear_pair = story_late = story_clear_hold = story_room = story_ordinary = story_env12 = story_room_pair = story_ordinary_pair = story_first_actor = story_env12_monitor = story_port_env12 = story_actor_pair = False
    story_details = free_play_details = None
    story_actor_tail = story_actor_colon = story_original_five = port_natural_pc134 = port_natural_room = False
    free_play_first_note = free_play_passive = False
    story_env12_arm = "enabled"
    try:
        mode = sys.argv[1]
        port_natural_pc134 = mode in PORT_NATURAL_MODES
        port_natural_room = mode == PORT_NATURAL_ROOM_MODE
        if port_natural_pc134:
            from hosted_port_natural_pc134 import authorize_outer
            authorize_outer(os.environ,sys.argv[1:], **({"room": True} if port_natural_room else {}))
        story_port_env12 = mode == STORY_PORT_ENV12_MONITOR_MODE
        free_play = mode in FREE_PLAY_MODES
        free_play_first_note = mode == FREE_PLAY_FIRST_NOTE_MODE
        free_play_passive = mode == FREE_PLAY_PASSIVE_L_MODE
        if free_play_passive:
            from hosted_free_play_passive_l import authorized_ci
            if not authorized_ci(os.environ):
                raise ValueError("invalid owner-only passive Free Play dispatch")
        story_prefix = mode in STORY_PREFIX_MODES
        story_extension = mode == STORY_EXTENDED_MODE
        story_clear = mode == STORY_CLEAR_MODE
        story_clear_pair = mode in (STORY_CLEAR_PAIR_MODE, STORY_CLEAR_HOLD_MODE)
        story_clear_hold = mode == STORY_CLEAR_HOLD_MODE
        story_late = mode == STORY_LAST_LETTER_MODE
        story_room = mode == STORY_ROOM_MODE
        story_ordinary = mode == STORY_ORDINARY_MODE
        story_env12 = mode == STORY_ENV12_MODE
        story_first_actor = mode == STORY_FIRST_ACTOR_MODE
        story_actor_tail = mode == STORY_ACTOR_TAIL_MODE
        story_actor_colon = mode == STORY_ACTOR_COLON_MODE
        story_original_five = mode == STORY_ORIGINAL_FIVE_MODE
        if story_original_five:
            from hosted_original_five import authorized_ci
            if not authorized_ci(os.environ):
                raise ValueError("invalid owner-only original five dispatch")
        story_actor_pair = mode in (STORY_ACTOR_PAIR_MODE, STORY_ACTOR_TAIL_MODE, STORY_ACTOR_COLON_MODE)
        requested_effects = os.environ.pop(ACTOR_EFFECTS_INPUT,"0")
        if requested_effects not in ("0","1") or (requested_effects == "1" and not story_first_actor):
            raise ValueError("invalid scoped actor effects request")
        actor_effects = requested_effects == "1"
        story_env12_monitor = mode == STORY_ENV12_MONITOR_MODE
        requested_arm = os.environ.pop(ENV12_ARM_INPUT, "")
        if requested_arm and (not story_env12_monitor or requested_arm not in ENV12_ARMS):
            raise ValueError("invalid story monitor arm")
        story_env12_arm = requested_arm or "enabled"
        story_ordinary_pair = mode == STORY_ORDINARY_PAIR_MODE
        story_room_pair = mode in (STORY_ROOM_PAIR_MODE, STORY_ORDINARY_PAIR_MODE)
        cache_choice = os.environ.pop(CACHE_ONLY_NAME, "0")
        if cache_choice not in ("0", "1"):
            raise SourceFailure(SourceStage.CACHE_ONLY_INVALID)
        cache_only = cache_choice == "1"
        nosync_choice = os.environ.pop(NOSYNC_NAME, "0")
        if nosync_choice not in ("0", "1"):
            raise SourceFailure(SourceStage.NOSYNC_INVALID)
        nosync = nosync_choice == "1"
        escape_probe = mode == ESCAPE_PAIR_MODE
        portable_choice = os.environ.pop(PORTABLE_ESC_CACHE_NAME, "0")
        portable_esc = portable_choice == "1"
        if portable_choice not in ("0", "1") or (portable_esc and not (escape_probe and cache_only and nosync)):
            raise SourceFailure(SourceStage.CACHE_ONLY_INVALID)
        letter_probe = mode == LETTER_PAIR_MODE
        matched_nosync = nosync and mode in (VIRTUAL_PAIR_MODE, ESCAPE_PAIR_MODE, LETTER_PAIR_MODE, *STORY_PREFIX_MODES, *PORT_NATURAL_MODES)
        title_mix = mode == TITLE_MIX_MODE
        title_hover = mode == TITLE_HOVER_MODE
        album_exit = mode == ALBUM_EXIT_MODE
        title_click = mode == TITLE_CLICK_MODE
        audio_scope = title_mix or title_hover or title_click
        if (nosync and (mode not in (CORE_TRACE_MODE, VIRTUAL_PAIR_MODE, TITLE_MIX_MODE, TITLE_HOVER_MODE, TITLE_CLICK_MODE, ESCAPE_PAIR_MODE, LETTER_PAIR_MODE, ALBUM_EXIT_MODE, *FREE_PLAY_MODES, *STORY_PREFIX_MODES, *PORT_NATURAL_MODES)
                        or not cache_only)
                or ((audio_scope or escape_probe or letter_probe or album_exit or free_play or story_prefix or port_natural_pc134) and (not nosync or not cache_only))):
            raise SourceFailure(SourceStage.NOSYNC_INVALID)
        if mode == "rehearse":
            if cache_only:
                raise SourceFailure(SourceStage.CACHE_ONLY_INVALID)
            import opening_first_route
            import sr_accept
            print("PREFLIGHT=PASS ORIGINAL_PAIR=NOT_RUN")
            return 0
        if (mode not in ("real", VIRTUAL_PAIR_MODE, TITLE_MIX_MODE, TITLE_HOVER_MODE, TITLE_CLICK_MODE, ESCAPE_PAIR_MODE, LETTER_PAIR_MODE, ALBUM_EXIT_MODE, *FREE_PLAY_MODES, *STORY_PREFIX_MODES, *PORT_NATURAL_MODES, "input-diagnostic",
                         "input-virtual-desktop", "surface-virtual-desktop",
                         "surface-virtual-gdi", "surface-virtual-windowed", "present-trace-virtual",
                         CORE_TRACE_MODE, WARNING_TRACE_MODE, WARNING_TRACE_NO_SHM_MODE, "surface-virtual-windowed-large", MATRIX_MODE, FPS_MATRIX_MODE, "check-source")
                or not DRIVER.is_file() or not FIXED_PINS.is_file()):
            raise ValueError("not configured")
        expected = pins()
        a = os.environ.pop("SR_OPENING_DRIVE_FILE_ID", "")
        a_pin = os.environ.pop("SR_OPENING_EXPECTED_DRIVE_ID_SHA256", "")
        b = os.environ.pop("SR_OPENING_REFS_DRIVE_FILE_ID", "")
        if (portable_esc or story_env12_monitor or free_play or story_ordinary_pair or story_port_env12 or story_actor_pair or story_original_five or port_natural_pc134) and (a or a_pin or b):
            raise ValueError("cache-only scope has no locator")
        calibration = expected.get("reference_mode") == "native-calibration"
        diagnostic = mode in ("input-diagnostic", "input-virtual-desktop")
        virtual = mode in (VIRTUAL_PAIR_MODE, ESCAPE_PAIR_MODE, LETTER_PAIR_MODE, *STORY_PREFIX_MODES, *PORT_NATURAL_MODES)
        surface_modes = {"surface-virtual-desktop": "virtual", "surface-virtual-gdi": "virtual-gdi",
                         "surface-virtual-windowed": "virtual-windowed"}
        surface_only = mode in surface_modes
        trace_modes = {"present-trace-virtual": "full", CORE_TRACE_MODE: "core", WARNING_TRACE_MODE: "warnings",
                       WARNING_TRACE_NO_SHM_MODE: "warnings-no-shm"}
        trace_only = mode in trace_modes
        wide_only = mode == "surface-virtual-windowed-large"
        fps_profiles = mode == FPS_MATRIX_MODE
        if (fps_profiles or mode in (WARNING_TRACE_MODE, WARNING_TRACE_NO_SHM_MODE)) and not cache_only:
            raise SourceFailure(SourceStage.CACHE_ONLY_INVALID)
        matrix_only = mode in (MATRIX_MODE, FPS_MATRIX_MODE)
        native_only = trace_only or wide_only or matrix_only
        if cache_only and not ((native_only or matched_nosync or audio_scope or album_exit or free_play) and calibration):
            raise SourceFailure(SourceStage.CACHE_ONLY_INVALID)
        if (diagnostic or virtual or surface_only or native_only or album_exit or free_play) and not calibration:
            raise ValueError("mode requires native calibration")
        cursor = "source_missing"
        if not (portable_esc or story_prefix or free_play or port_natural_pc134) and (not a or (not calibration and not b)):
            raise ValueError("missing private source")
        if a_pin and not story_prefix:
            if not re.fullmatch("[0-9a-f]{64}", a_pin):
                raise SourceFailure(SourceStage.LOCATOR_PIN_INVALID)
            if not hmac.compare_digest(hashlib.sha256(a.encode("utf-8")).hexdigest(), a_pin):
                raise SourceFailure(SourceStage.LOCATOR_PIN_MISMATCH)
        if mode == "check-source":
            print("SOURCE_GATE=PASS ORIGINAL_PAIR=NOT_RUN")
            return 0
        cursor = "runtime_preflight"
        os.umask(0o077)
        temp = Path(os.environ["RUNNER_TEMP"]).resolve(strict=True)
        if not temp.is_dir() or temp.is_relative_to(ROOT):
            raise ValueError("private directory")
        from opening_evidence import ARCHIVE_NAME, KEY_NAME, publish
        from opening_zip_cache import MODE_NAME, OriginalCache, output as cache_output
        evidence_key = os.environ.pop(KEY_NAME, "")
        original_digest = expected["original_zip_sha256"]
        cache_mode = os.environ.pop(MODE_NAME, "")
        cache_dir = ROOT / PORTABLE_HY_CACHE_DIR if portable_esc else temp
        if portable_esc and (cache_mode != "restore" or cache_dir.is_symlink()):
            raise SourceFailure(SourceStage.CACHE_ONLY_UNVERIFIED)
        archive_cache = OriginalCache(cache_dir, original_digest, evidence_key, cache_mode, MAX_ZIP)
        if (story_original_five or free_play_passive or port_natural_pc134) and archive_cache.mode != "restore":
            raise SourceFailure(SourceStage.CACHE_ONLY_UNVERIFIED)
        evidence_path = temp / ARCHIVE_NAME
        evidence_ready = bool(evidence_key and not (cache_only or diagnostic or surface_only or native_only) and
                              re.fullmatch(r"[A-Za-z0-9_-]{16}", evidence_key) and
                              not (evidence_path.exists() or evidence_path.is_symlink()))
        if evidence_key and not (cache_only or diagnostic or surface_only or native_only or evidence_ready):
            print("OPENING_EVIDENCE=INVALID_CONFIGURATION")
        godot = None if native_only else Path(os.environ["GODOT_BIN"]).resolve(strict=True)
        python = temp/"urgal-gdown"/"bin"/"python"
        # Keep the venv interpreter's original path so its package resolution
        # still uses that venv. Check both local executables before any fetch.
        if port_natural_pc134:
            from hosted_opening_port_seed import GODOT_NAME
            expected_godot = temp/"yzk2godot-godot-4.7"/GODOT_NAME
            if godot != expected_godot or os.environ["GODOT_BIN"] != str(expected_godot):
                raise ValueError("unpinned port first pause Godot")
        if any(not p.is_file() or not os.access(p, os.X_OK)
               for p in (godot, None if portable_esc or story_prefix or free_play or port_natural_pc134 else python) if p is not None):
            raise ValueError("runner executables")
        with tempfile.TemporaryDirectory(prefix="urgal-opening-", dir=temp) as d:
            run = Path(d)
            env = env_for(run)
            if audio_scope:
                monitor = temp/"urgal-opening-audio-monitor"
                node = monitor.stat(follow_symlinks=False)
                if (not stat.S_ISREG(node.st_mode) or node.st_uid != os.getuid()
                        or stat.S_IMODE(node.st_mode) != 0o700):
                    raise ValueError("title monitor unavailable")
                env[TITLE_MIX_WORKER] = str(monitor)
                if title_hover:
                    env[TITLE_HOVER_WORKER] = "1"
                if title_click:
                    env[TITLE_CLICK_WORKER] = "1"

            def original_bundle(bundle):
                if archive_cache.restore(bundle):
                    return
                if cache_only:
                    raise SourceFailure(SourceStage.CACHE_ONLY_UNVERIFIED)
                fetch(a, bundle, env, str(python))

            def cache_verified_bundle(bundle):
                if not cache_only and archive_cache.seal(bundle):
                    try:
                        cache_output("cache_sealed", "true")
                    except (KeyError, OSError):  # Cache save remains an optimization only.
                        pass

            if matrix_only:
                cursor = "source"
                archive = run/"original_zip_sha256.zip"
                original_bundle(archive)
                cursor = "opening"
                if fps_profiles:
                    run_original_diagnostic_matrix(run, archive, original_digest, fps_profiles=True)
                    print("ORIGINAL_PAIR=NOT_RUN CURSOR=original_fps_matrix")
                    return 2
                run_original_diagnostic_matrix(run, archive, original_digest)
                # Seal only after the isolated worker has finished. This
                # also rechecks the current ZIP on its private held file.
                cache_verified_bundle(archive)
                print("ORIGINAL_PAIR=NOT_RUN CURSOR=original_diagnostic_matrix")
                return 2
            if evidence_ready:
                (run/".seal-enabled").touch(mode=0o600, exist_ok=False)
            if album_exit:
                env[ALBUM_EXIT_WORKER] = "1"
            if free_play:
                env[FREE_PLAY_WORKER] = "3" if free_play_passive else "2" if free_play_first_note else "1"
            if diagnostic:
                env["SR_OPENING_NATIVE_INPUT_DIAGNOSTIC"] = ("virtual" if mode == "input-virtual-desktop" else "1")
            if virtual:
                env["SR_OPENING_REAL_VIRTUAL"] = "1"
            if surface_only:
                env["SR_OPENING_NATIVE_SURFACE_DIAGNOSTIC"] = surface_modes[mode]
            if trace_only:
                env["SR_OPENING_NATIVE_PRESENT_TRACE"] = trace_modes[mode]
            if wide_only:
                env["SR_OPENING_NATIVE_WINDOWED_LARGE"] = "1"
            cursor = "source"
            bundles = [(a, "original_zip_sha256", run/"game")]
            (run/"pair").mkdir(mode=0o700)
            if not calibration:
                bundles.append((b, "references_zip_sha256", run/"pair"/"refs"))
            for file_id, key, dest in bundles:
                bundle = run/(key+".zip")
                original = key == "original_zip_sha256"
                if original:
                    original_bundle(bundle)
                    if story_actor_pair or story_original_five:
                        # The protected worker authenticates and extracts the cached ZIP before boot.
                        continue
                else:
                    fetch(file_id, bundle, env, str(python))
                dest.parent.mkdir(mode=0o700, exist_ok=True)
                unpack(bundle, dest, expected[key], references=not original)
                if not calibration and (not original or archive_cache.mode != "populate"):
                    bundle.unlink()
            if story_env12_monitor or story_port_env12:
                from hosted_story_env12_monitor import stage_monitor
                stage_monitor(temp, run)
                if story_env12_arm != "enabled":
                    env[ENV12_ARM_WORKER] = story_env12_arm
            if nosync and not (title_hover or story_actor_pair or story_original_five):
                set_diagnostic_nosync(run/"game")
            if matched_nosync:
                env[MATCHED_NOSYNC_WORKER] = "1"
                if port_natural_pc134:
                    from hosted_opening_port_seed import GITHUB_SCOPE
                    env.update(GITHUB_SCOPE)  # Already validated; no secrets or input capabilities.
                    env[PORT_NATURAL_PC134_WORKER] = "room" if port_natural_room else "1"
                if story_original_five:
                    env[ORIGINAL_FIVE_WORKER] = "1"
                if escape_probe:
                    env[ESCAPE_PAIR_WORKER] = "1"
                if letter_probe:
                    env[LETTER_PAIR_WORKER] = "1"
                if actor_effects:
                    env[ACTOR_EFFECTS_WORKER] = "1"
                if story_prefix:
                    env[STORY_PREFIX_WORKER] = ("18" if story_original_five else "17" if story_actor_colon else "16" if story_actor_tail else "15" if story_actor_pair else "14" if story_port_env12 else "13" if story_ordinary_pair else "12" if story_env12_monitor else "11" if story_first_actor else "10" if story_room_pair else "9" if story_env12 else "8" if story_ordinary
                                                else "7" if story_room else "6" if story_clear_hold
                                                else "5" if story_late else "4" if story_clear_pair else "3" if story_clear
                                                else "2" if story_extension else "1")
                profile = ("port_natural_pc1162_nosync" if port_natural_room else
                           "port_natural_pc134_nosync" if port_natural_pc134 else
                           "story_original_five_nosync" if story_original_five else
                           "story_actor_colon_cadence_nosync" if story_actor_colon else
                           "story_actor_next_line_pair_nosync" if story_actor_tail else
                           "story_actor_motion_pair_nosync" if story_actor_pair else
                           "story_port_env12_monitor_nosync" if story_port_env12 else
                           "story_env12_monitor_nosync" if story_env12_monitor else
                           "story_actor_effects_nosync" if actor_effects else
                           "story_first_actor_nosync" if story_first_actor else
                           "story_ordinary_pair_nosync" if story_ordinary_pair else "story_room_pair_nosync" if story_room_pair else "story_env12_selection_nosync" if story_env12 else "story_ordinary_room_nosync" if story_ordinary
                           else "story_room_handoff_nosync" if story_room
                           else "story_clear_pair_hold_nosync" if story_clear_hold
                           else "story_last_letter_nosync" if story_late else "story_clear_pair_nosync" if story_clear_pair
                           else "story_prefix_clear_nosync" if story_clear
                           else "story_prefix_next_nosync" if story_extension
                           else "story_prefix_nosync" if story_prefix else "matched_nosync")
                print("OPENING_FPS_PROFILE=" + profile)
            elif album_exit:
                print("OPENING_FPS_PROFILE=album_exit_nosync")
            elif free_play:
                profile = ("free_play_passive_first_l_nosync" if free_play_passive else
                           "free_play_first_note_nosync" if free_play_first_note else "free_play_selector_nosync")
                print("OPENING_FPS_PROFILE=" + profile)
            elif title_mix:
                print("OPENING_FPS_PROFILE=title_mix_nosync")
            elif title_hover:
                print("OPENING_FPS_PROFILE=title_hover_nosync")
            elif trace_only:
                print("OPENING_FPS_PROFILE=" + ("nosync" if nosync else "authored"))
                if mode in (WARNING_TRACE_MODE, WARNING_TRACE_NO_SHM_MODE):
                    print("OPENING_PRESENT_LOG_PROFILE=core_with_d3d_warnings")
            cursor = "opening"
            # GNU timeout sends a bounded TERM to the worker, which uses the
            # same deferred cleanup and owned fixture rules as #107.
            child = subprocess.run(["/usr/bin/timeout", "--foreground", "--kill-after=35s",
                                    STORY_ACTOR_PAIR_BUDGET if story_actor_pair else "420s" if calibration else "240s",
                                    sys.executable, "-B", __file__, "_worker", d, str(godot) if godot is not None else ""],
                                   cwd=ROOT, env=env, check=False, stdin=subprocess.DEVNULL,
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if port_natural_room:
                from hosted_port_natural_pc134 import room_worker_result
                story_details = room_worker_result(child.returncode,run/"report.json",read_report,limit=REPORT_MAX,actor=True)
                stage = "port_natural_pc1162"
            elif port_natural_pc134:
                from hosted_port_natural_pc134 import published
                story_details = published(child.returncode,run/"report.json",read_report)
                if story_details is not None:
                    stage = "port_natural_pc134"
                elif child.returncode == 2:
                    _, stage = published_status(child.returncode,run/"report.json",
                                                opening_details=opening_details,matched_nosync=True)
            elif story_port_env12:
                from hosted_port_env12_monitor import observed, published
                story_details = published(child.returncode, run/"report.json", read_report)
                if observed(story_details):
                    stage = "story_port_env12_monitor"
            elif story_env12_monitor:
                from hosted_story_env12_monitor import observed, published
                story_details = published(child.returncode, run/"report.json", read_report, arm=story_env12_arm)
                if observed(story_details, arm=story_env12_arm):
                    stage = "story_env12_monitor"
            elif story_room_pair:
                from hosted_story_room_pair import published
                story_details = published(child.returncode, run/"report.json", read_report,
                                          through_956=story_ordinary_pair)
                if story_details is not None:
                    stage = "story_ordinary_pair" if story_ordinary_pair else "story_room_pair"
                elif child.returncode == 2:
                    _, stage = published_status(child.returncode, run/"report.json",
                                                opening_details=opening_details, matched_nosync=True)
            elif story_actor_pair:
                if story_actor_colon:
                    from hosted_story_actor_colon import published
                elif story_actor_tail:
                    from hosted_story_next_line_pair import published
                else:
                    from hosted_story_actor_pair import published
                story_details = published(child.returncode,run/"report.json",read_report)
                if story_details is not None:
                    stage = ("story_actor_colon_cadence" if story_actor_colon else
                             "story_actor_next_line_pair" if story_actor_tail else "story_actor_motion_pair")
                elif child.returncode == 2:
                    _, stage = published_status(child.returncode,run/"report.json",
                                                opening_details=opening_details,matched_nosync=True)
            elif story_original_five:
                from hosted_original_five import published
                story_details = published(child.returncode,run/"report.json",read_report)
                if story_details is not None:
                    stage = "story_original_five"
                elif child.returncode == 2:
                    _,stage = published_status(child.returncode,run/"report.json",
                                               opening_details=opening_details,matched_nosync=True)
            elif story_first_actor:
                from opening_a01_first_actor import published
                story_details = published(child.returncode, run/"report.json", read_report,
                                          **({"effects": True} if actor_effects else {}))
                if story_details is not None:
                    stage = "story_first_actor"
                elif child.returncode == 2:
                    _, stage = published_status(child.returncode, run/"report.json",
                                                opening_details=opening_details, matched_nosync=True)
            elif story_env12:
                from opening_a01_env12 import published
                story_details = published(child.returncode, run/"report.json", read_report)
                if story_details is not None:
                    stage = "story_env12_selection"
                elif child.returncode == 2:
                    _, stage = published_status(child.returncode, run/"report.json",
                                                opening_details=opening_details, matched_nosync=True)
            elif story_ordinary:
                from opening_a01_room_ordinary import published
                story_details = published(child.returncode, run/"report.json", read_report)
                if story_details is not None:
                    stage = "story_ordinary_room"
                elif child.returncode == 2:
                    _, stage = published_status(child.returncode, run/"report.json",
                                                opening_details=opening_details, matched_nosync=True)
            elif story_room:
                from opening_a01_room_handoff import published
                story_details = published(child.returncode, run/"report.json", read_report)
                if story_details is not None:
                    stage = "story_room_handoff"
                elif child.returncode == 2:
                    _, stage = published_status(child.returncode, run/"report.json",
                                                opening_details=opening_details, matched_nosync=True)
            elif story_late:
                from opening_a01_last_letter import published
                story_details = published(child.returncode, run/"report.json", read_report)
                if story_details is not None:
                    stage = "story_last_letter"
                elif child.returncode == 2:
                    _, stage = published_status(child.returncode, run/"report.json",
                                                opening_details=opening_details, matched_nosync=True)
            elif story_clear_pair:
                from hosted_story_clear_pair import published
                story_details = published(child.returncode, run/"report.json", read_report, long_hold=story_clear_hold)
                if story_details is not None:
                    stage = "story_clear_pair_hold" if story_clear_hold else "story_clear_pair"
                elif child.returncode == 2:
                    _, stage = published_status(child.returncode, run/"report.json",
                                                opening_details=opening_details, matched_nosync=True)
            elif story_prefix:
                from opening_story_prefix import published
                story_details = published(child.returncode, run/"report.json", read_report,
                                          extend=story_extension, clear=story_clear)
                if story_details is not None:
                    stage = ("story_prefix_clear" if story_clear else
                             "story_prefix_next" if story_extension else "story_prefix")
                elif child.returncode == 2:
                    # Existing strict, fixed opening failure labels only. No
                    # success table or port role is eligible in this mode.
                    _, stage = published_status(child.returncode, run/"report.json",
                                                opening_details=opening_details, matched_nosync=True)
            elif free_play:
                from hosted_free_play_pair import published
                free_play_details = published(child.returncode, run/"report.json", read_report,
                                              **({"passive": True} if free_play_passive else {"continuation": True} if free_play_first_note else {}))
                if free_play_details is not None:
                    stage = ("free_play_passive_first_l" if free_play_passive else
                             "free_play_first_note" if free_play_first_note else "free_play_selector")
            elif album_exit:
                from hosted_album_exit import published
                album_exit_details = published(child.returncode, run/"report.json", read_report)
                if album_exit_details is not None:
                    stage = "album_exit"
            elif title_click:
                from hosted_title_click import published
                title_click_details = published(child.returncode, run/"report.json", read_report)
                if title_click_details is not None:
                    stage = "title_click"
            elif title_hover:
                from hosted_title_hover import published
                title_hover_details = published(child.returncode, run/"report.json", read_report)
                if title_hover_details is not None:
                    stage = "title_hover"
            elif title_mix:
                from hosted_title_mix import published
                title_mix_details = published(child.returncode, run/"report.json", read_report)
                if title_mix_details is not None:
                    stage = "title_mix"
            elif wide_only:
                from hosted_windowed_large import published
                diagnostic_result = published(child.returncode, run/"report.json", read_report)
                if diagnostic_result is not None:
                    stage, large_details = diagnostic_result
            elif trace_only:
                from hosted_present_trace import published
                diagnostic_result = published(child.returncode, run/"report.json", read_report,
                                              **({"no_mit_shm": True} if mode == WARNING_TRACE_NO_SHM_MODE else {}))
                if diagnostic_result is not None:
                    stage, present_details = diagnostic_result
            elif surface_only:
                diagnostic_result = published_surface(child.returncode, run/"report.json")
                if diagnostic_result is not None:
                    stage, surface_details, surface_health = diagnostic_result
            else:
                status, stage = published_status(child.returncode, run/"report.json",
                                                 allow_pair=not diagnostic, input_details=input_details,
                                                 opening_details=opening_details, matched_nosync=matched_nosync,
                                                 **({"escape_probe": True} if escape_probe else {}),
                                                 **({"letter_probe": True} if letter_probe else {}))
            if evidence_ready:
                try:
                    sealed = publish(run, evidence_path, evidence_key)
                    print("OPENING_EVIDENCE=SEALED" if sealed else "OPENING_EVIDENCE=NO_FRAMES")
                except (OSError, ValueError, subprocess.SubprocessError):
                    print("OPENING_EVIDENCE=SEAL_FAILED")
            cache_verified_bundle(run/"original_zip_sha256.zip")
            if stage == "unverified":
                if child.returncode == 124:
                    stage = "opening_worker_timeout"
                elif child.returncode not in (0, 1, 2):
                    stage = "opening_worker_exit"
                else:
                    stage = "opening_worker_report_unverified"
    except SourceFailure as err:
        status, stage = "NOT_RUN", err.stage.value
    except Exception:
        status, stage = "NOT_RUN", "opening_worker_exception" if cursor == "opening" else "unverified"
    focus = " NATIVE_START_XFOCUS=ROOT_FALLBACK" if input_details.get("root_focus_fallback") else ""
    xbutton = f" NATIVE_START_XBUTTON={input_details['xbutton']}" if "xbutton" in input_details else ""
    opening_phase = f" OPENING_STAGE={opening_details['phase']}" if "phase" in opening_details else ""
    if present_details is not None:
        print(f"OPENING_PRESENT_TRACE={present_details}")
    if large_details is not None:
        print(f"OPENING_WINDOWED_LARGE={large_details}")
    if surface_details is not None:
        print(f"OPENING_SURFACE={surface_details}")
        print(f"OPENING_SURFACE_HEALTH={surface_health}")
    if "rain_replay" in opening_details:
        print("OPENING_RAIN_REPLAY=" + json.dumps(opening_details["rain_replay"], separators=(",", ":")))
    if title_mix_details is not None:
        print("OPENING_TITLE_MIX=" + json.dumps(title_mix_details, separators=(",", ":")))
    if free_play_details is not None:
        channel = ("OPENING_FREE_PLAY_PASSIVE_FIRST_L" if free_play_passive else
                   "OPENING_FREE_PLAY_FIRST_NOTE" if free_play_first_note else "OPENING_FREE_PLAY_SELECTOR")
        print(channel + "=" + json.dumps(free_play_details, separators=(",", ":")))
    if album_exit_details is not None:
        print("OPENING_ALBUM_EXIT=" + json.dumps(album_exit_details, separators=(",", ":")))
        if stage == "album_exit":
            from opening_album_exit import sampled_advisory
            advisory = sampled_advisory(album_exit_details, run_id=os.environ.get("GITHUB_RUN_ID"))
            if advisory is not None:
                print("OPENING_SAMPLED_INTERVAL_ADVISORY=" + json.dumps(advisory, separators=(",", ":")))
    if title_click_details is not None:
        print("OPENING_TITLE_CLICK=" + json.dumps(title_click_details, separators=(",", ":")))
    if title_hover_details is not None:
        print("OPENING_TITLE_HOVER=" + json.dumps(title_hover_details, separators=(",", ":")))
    if "escape_panel" in opening_details:
        print("OPENING_ESCAPE_PANEL=" + json.dumps(opening_details["escape_panel"], separators=(",", ":")))
    if "letter_continuation" in opening_details:
        print("OPENING_LETTER_CONTINUATION=" + json.dumps(opening_details["letter_continuation"], separators=(",", ":")))
        if (status, stage) == ("PASS", "first_visual_pause"):
            from hosted_letter_capture import sampled_advisory
            advisory = sampled_advisory(opening_details["letter_continuation"],
                                        run_id=os.environ.get("GITHUB_RUN_ID"))
            if advisory is not None:
                print("OPENING_SAMPLED_INTERVAL_ADVISORY=" + json.dumps(advisory, separators=(",", ":")))
    if port_natural_pc134 and story_details is None:
        from hosted_port_natural_pc134 import actor_result, result
        story_details = actor_result("worker_not_run") if port_natural_room else result("worker_not_run")
    if story_original_five and story_details is None:
        from hosted_original_five import result
        story_details = result("worker_not_run")
    if story_actor_pair and story_details is None:
        if story_actor_colon:
            from hosted_story_actor_colon import fallback
        elif story_actor_tail:
            from hosted_story_next_line_pair import fallback
        else:
            from hosted_story_actor_pair import fallback
        story_details = fallback()
    if story_port_env12 and story_details is None:
        from hosted_port_env12_monitor import REFUSAL
        story_details = REFUSAL.copy()
    if story_env12_monitor and story_details is None:
        from hosted_story_env12_monitor import refusal
        story_details = refusal(story_env12_arm)
    if story_details is not None:
        key = ("OPENING_STORY_PORT_NATURAL_ROUTE" if port_natural_room else
               "OPENING_STORY_PORT_NATURAL_PC134" if port_natural_pc134 else
               "OPENING_STORY_PORT_ENV12_MONITOR" if story_port_env12 else
               "OPENING_STORY_ENV12_MONITOR" if story_env12_monitor else
               "OPENING_STORY_ORIGINAL_FIVE" if story_original_five else
               "OPENING_STORY_FIRST_ACTOR" if story_first_actor else
               "OPENING_STORY_ACTOR_COLON_CADENCE" if story_actor_colon else
               "OPENING_STORY_ACTOR_NEXT_LINE_PAIR" if story_actor_tail else
               "OPENING_STORY_ACTOR_MOTION_PAIR" if story_actor_pair else
               "OPENING_STORY_ORDINARY_PAIR" if story_ordinary_pair else
               "OPENING_STORY_ROOM_PAIR" if story_room_pair else
               "OPENING_STORY_ENV12_SELECTION" if story_env12 else
               "OPENING_STORY_ORDINARY_ROOM" if story_ordinary else
               "OPENING_STORY_ROOM_HANDOFF" if story_room else
               "OPENING_STORY_LAST_LETTER" if story_late else
               "OPENING_STORY_CLEAR_PAIR" if story_clear_pair else "OPENING_STORY_PREFIX")
        print(key + "=" + json.dumps(story_details, separators=(",", ":")))
    print(f"ORIGINAL_PAIR={status} CURSOR={cursor if stage == 'unverified' else stage}{focus}{xbutton}{opening_phase}")
    if port_natural_pc134:
        from hosted_port_natural_pc134 import ACTOR_LANDMARKS, ACTOR_OBSERVED, OBSERVED, actor_result, result
        expected = actor_result(ACTOR_OBSERVED,ACTOR_LANDMARKS) if port_natural_room else result(OBSERVED)
        return 0 if story_details == expected else 2
    if story_original_five:
        from hosted_original_five import result
        # Diagnostic success does not promote the independent original-only
        # row to a paired result. The worker still uses private receipt rc=2.
        return 0 if story_details == result("five_edges_observed") else 2
    return {"PASS": 0, "DIFF": 1}.get(status, 2)


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "_worker":
        sys.path.insert(0, str(ROOT/"tools/hosted_synthetic"))
        import observe
        signal.signal(signal.SIGTERM, observe.interrupted)
    raise SystemExit(main())
