"""Import only the selected Entis source and stage an authenticated cache ZIP."""
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

from entis_download_receipt import classify
from native_hy_cache import CacheRefused, KEY_ENV, _key_bytes, decrypt, seal
from stage_entis_original import ZIP_SHA256, ZIP_SIZE

ID_ENV = "ENTIS_YOSUGA_ALTERNATE_FILE_ID"
PORTABLE_KEY = "urgal-native-entis-yosuga-portable-gpg-mdc-v1-sha256-" + ZIP_SHA256


def fetch(source_id, target):
    """One fixed HTTPS request. The response and identifier never enter logs."""
    if not re.fullmatch(r"[A-Za-z0-9_-]{20,100}", source_id):
        raise CacheRefused("MIRROR_UNAVAILABLE")
    url = "https://drive.usercontent.google.com/download?id=" + source_id + "&export=download&confirm=t"
    done = subprocess.run(
        ["/usr/bin/curl", "--disable", "--silent", "--fail", "--proto", "=https", "--connect-timeout", "20",
         "--max-time", "680", "--max-filesize", str(ZIP_SIZE), "--write-out",
         "%{response_code} %{size_download}", "--output", str(target), url],
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=700, check=False,
    )
    m = re.fullmatch(rb"([0-9]{3}) ([0-9]{1,10})", done.stdout)
    if m is None:
        print("ENTIS_CACHE_DOWNLOAD=UNOBSERVED", flush=True)
    else:
        code, size = (int(x) for x in m.groups())
        print(f"ENTIS_CACHE_DOWNLOAD http={code} bytes={size}", flush=True)
        shape = classify(target, ZIP_SIZE)
        print("ENTIS_CACHE_DOWNLOAD_SHAPE=" + shape, flush=True)
        if done.returncode == 0 and code == 200 and size == ZIP_SIZE and shape == "zip_candidate":
            return
    raise CacheRefused("DOWNLOAD_UNVERIFIED")


def main():
    args = sys.argv[1:]
    key = os.environ.pop(KEY_ENV, "")
    source_id = os.environ.pop(ID_ENV, "")
    manifest = os.environ.pop("ENTIS_YOSUGA_SEED_MANIFEST", "")
    seed_key = os.environ.pop("ENTIS_YOSUGA_SEED_PASSPHRASE", "")
    draft_token = os.environ.pop("ENTIS_DRAFT_TOKEN", "")
    try:
        _key_bytes(key)
        if args == ["key"]:
            with open(os.environ["GITHUB_OUTPUT"], "a", encoding="ascii") as out:
                out.write(f"portable={PORTABLE_KEY}\n")
        elif len(args) == 2 and args[0] in ("seed", "seed-draft"):
            if os.name != "posix":
                raise CacheRefused("PROVIDER_UNAVAILABLE")
            with tempfile.TemporaryDirectory(prefix="entis-native-source-", dir=os.environ["RUNNER_TEMP"]) as temp:
                archive = Path(temp) / "source.zip"
                if args[0] == "seed-draft":
                    from native_entis_draft_seed import import_zip

                    _key_bytes(seed_key)
                    if seed_key == key:
                        raise CacheRefused("DRAFT_KEY_NOT_INDEPENDENT")
                    import_zip(Path(temp), archive, manifest, draft_token, seed_key)
                else:
                    fetch(source_id, archive)
                seal(archive, Path(args[1]), key, size=ZIP_SIZE, digest=ZIP_SHA256)
            print("ENTIS_CACHE_SEED=AUTHENTICATED", flush=True)
        elif len(args) == 3 and args[0] == "restore":
            decrypt(Path(args[1]), Path(args[2]), key, size=ZIP_SIZE, digest=ZIP_SHA256)
            print("ENTIS_CACHE=AUTHENTICATED", flush=True)
        else:
            return 2
    except CacheRefused as error:
        print("ENTIS_CACHE=" + str(error), flush=True)
        return 2
    except subprocess.TimeoutExpired:
        print("ENTIS_CACHE=PROVIDER_TIMEOUT", flush=True)
        return 2
    except (OSError, KeyError):
        print("ENTIS_CACHE=UNAVAILABLE", flush=True)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
