"""Stage the unmodified OFL face for Android only. No private game resources."""
import hashlib
from pathlib import Path
from time import sleep
from urllib.error import HTTPError, URLError
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parents[1]
SOURCE = "https://raw.githubusercontent.com/notofonts/noto-cjk/523d033d6cb47f4a80c58a35753646f5c3608a78/"
FILE = "assets/fonts/NotoSansCJKjp-Regular.rawfont"
LICENSE = "assets/fonts/NotoSansCJKjp-OFL.txt"
FONT_SIZE = 16467736
SHA = "68a3fc98800b2a27b371f2fb79991daf3633bd89309d4ffaa6946fd587f375b5"
LICENSE_SHA = "6a73f9541c2de74158c0e7cf6b0a58ef774f5a780bf191f2d7ec9cc53efe2bf2"
NOTICE = "Noto Sans CJK JP Regular 2.004\n© 2014-2021 Adobe (http://www.adobe.com/).\n\n".encode()


def verify(font, notice):
    if len(font) != FONT_SIZE or hashlib.sha256(font).hexdigest() != SHA:
        raise ValueError("Expected the exact original Noto Sans CJK JP Regular 2.004")
    if not notice.startswith(NOTICE) or hashlib.sha256(notice[len(NOTICE):]).hexdigest() != LICENSE_SHA:
        raise ValueError("Expected the copyright notice and unmodified upstream SIL OFL 1.1")


def download():
    url = SOURCE + "Sans/OTF/Japanese/NotoSansCJKjp-Regular.otf"
    for attempt in range(3):
        try:
            with urlopen(url, timeout=60) as response:
                return response.read(FONT_SIZE + 1)
        except (HTTPError, URLError, TimeoutError) as exc:
            # HTTPError is a subclass of URLError. Terminal HTTP and
            # non-timeout transport failures must not enter the retry path.
            if isinstance(exc, HTTPError):
                retryable = exc.code == 429 or 500 <= exc.code < 600
            elif isinstance(exc, URLError):
                retryable = isinstance(exc.reason, TimeoutError)
            else:
                retryable = True
            if not retryable or attempt == 2:
                raise
            if isinstance(exc, HTTPError):
                exc.close()
            sleep(2 * (attempt + 1))


def stage():
    dest = ROOT / FILE
    if dest.is_symlink() or dest.parent.is_symlink():
        raise ValueError("Refusing a linked font destination")
    if dest.exists():
        verify(dest.read_bytes(), (ROOT / LICENSE).read_bytes())
        return
    data = download()
    verify(data, (ROOT / LICENSE).read_bytes())
    with dest.open("xb") as out:
        out.write(data)


if __name__ == "__main__":
    stage()
    print("Verified original Noto Sans CJK JP Regular and OFL 1.1:", SHA)
