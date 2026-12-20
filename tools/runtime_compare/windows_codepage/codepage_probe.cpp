#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <limits>

static_assert(sizeof(void*) == 4, "match the original's x86 process architecture");

static bool leads(const CPINFO& info, BYTE value) {
    for (unsigned i = 0; i + 1 < sizeof(info.LeadByte) && info.LeadByte[i]; i += 2) {
        if (info.LeadByte[i] <= value && value <= info.LeadByte[i + 1])
            return true;
    }
    return false;
}

namespace {
constexpr int side = 64;
constexpr wchar_t kana = 0x3042;
constexpr char fixture[] = {char(0x82), char(0xa0)};
using Pixels = std::array<std::uint32_t, side * side>;

struct GdiResult {
    bool available = false;
    bool match = false;
};

HFONT select_japanese_font(HDC dc, HFONT& original) {
    const wchar_t* faces[] = {L"MS Gothic", L"Meiryo", L"Yu Gothic", L"MS Mincho", L"Yu Mincho"};
    for (auto face : faces) {
        HFONT font = CreateFontW(-32, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
            SHIFTJIS_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
            NONANTIALIASED_QUALITY, DEFAULT_PITCH, face);
        if (!font) continue;
        auto previous = SelectObject(dc, font);
        if (previous && previous != HGDI_ERROR) {
            wchar_t actual[LF_FACESIZE]{};
            WORD glyph = 0xffff;
            if (GetTextFaceW(dc, LF_FACESIZE, actual) > 0 &&
                CompareStringOrdinal(actual, -1, face, -1, TRUE) == CSTR_EQUAL &&
                GetGlyphIndicesW(dc, &kana, 1, &glyph, GGI_MARK_NONEXISTING_GLYPHS) == 1 &&
                glyph != 0xffff && glyph != 0) {
                original = reinterpret_cast<HFONT>(previous);
                return font;
            }
            SelectObject(dc, previous);
        }
        DeleteObject(font);
    }
    return nullptr;
}

bool sample(HDC dc, std::uint32_t* dib, wchar_t ch, bool ansi, Pixels& out) {
    // Same opaque surface, font and origin for A and W. Alpha is not ink.
    if (!GdiFlush()) return false;
    std::fill_n(dib, out.size(), 0x00ffffff);
    const BOOL drawn = ansi ? TextOutA(dc, 8, 8, fixture, 2) : TextOutW(dc, 8, 8, &ch, 1);
    if (!drawn || !GdiFlush()) return false;
    std::transform(dib, dib + out.size(), out.begin(),
        [](std::uint32_t pixel) { return pixel & 0x00ffffff; });
    return true;
}

GdiResult compare_gdi() {
    GdiResult result;
    HDC dc = CreateCompatibleDC(nullptr);
    if (!dc) return result;
    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(info.bmiHeader);
    info.bmiHeader.biWidth = side;
    info.bmiHeader.biHeight = -side;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB;
    void* bits = nullptr;
    HBITMAP dib = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
    HGDIOBJ old_bitmap = dib && bits ? SelectObject(dc, dib) : nullptr;
    if (old_bitmap && old_bitmap != HGDI_ERROR) {
        HFONT old_font = nullptr;
        HFONT font = select_japanese_font(dc, old_font);
        if (font) {
            SetBkMode(dc, OPAQUE);
            SetBkColor(dc, RGB(255, 255, 255));
            SetTextColor(dc, RGB(0, 0, 0));
            SetTextAlign(dc, TA_LEFT | TA_TOP);
            TEXTMETRICW metrics{};
            Pixels expected, control;
            auto pixels = static_cast<std::uint32_t*>(bits);
            if (GetTextMetricsW(dc, &metrics) && sample(dc, pixels, kana, false, expected) &&
                std::any_of(expected.begin(), expected.end(),
                    [](std::uint32_t pixel) { return pixel != 0x00ffffff; }) &&
                sample(dc, pixels, L'?', false, control) && control != expected &&
                sample(dc, pixels, 0xffff, false, control) && control != expected &&
                sample(dc, pixels, metrics.tmDefaultChar, false, control) && control != expected) {
                result = {true, sample(dc, pixels, 0, true, control) && control == expected};
            }
            SelectObject(dc, old_font);
            DeleteObject(font);
        }
        SelectObject(dc, old_bitmap);
    }
    if (dib) DeleteObject(dib);
    DeleteDC(dc);
    return result;
}
int compare_realtime_abi() {
    // Same system-only dynamic resolution as the x86 game observer, with no
    // game, keyboard or rendering. The legacy facade is a control only.
    const HMODULE kernel = GetModuleHandleW(L"kernel32.dll");
    const bool legacy = kernel && GetProcAddress(kernel, "QueryInterruptTimePrecise");
    const HMODULE api = LoadLibraryExW(L"api-ms-win-core-realtime-l1-1-1.dll", nullptr,
        LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!api) {
        std::printf("legacy_kernel32=%d precise_read=module_unavailable\n", legacy);
        return 2;
    }
    using Precise = void (WINAPI*)(PULONGLONG);
    const auto precise = reinterpret_cast<Precise>(GetProcAddress(api, "QueryInterruptTimePrecise"));
    ULONGLONG first = 0, second = 0;
    if (precise) {
        precise(&first);
        precise(&second);
    }
    FreeLibrary(api);
    const bool ok = first > 0 && second >= first;
    std::printf("legacy_kernel32=%d precise_read=%s\n", legacy,
        !precise ? "symbol_unavailable" : ok ? "verified" : "reading_unavailable");
    return ok ? 0 : 2;
}
int respond_clock_brackets() {
    // This generated x86 child reports raw samples only over a private pipe
    // to the x64 test parent. Refuse a non-pipe launch before any sample.
    if (GetFileType(GetStdHandle(STD_INPUT_HANDLE)) != FILE_TYPE_PIPE ||
        GetFileType(GetStdHandle(STD_OUTPUT_HANDLE)) != FILE_TYPE_PIPE)
        return 2;
    const HMODULE api = LoadLibraryExW(L"api-ms-win-core-realtime-l1-1-1.dll", nullptr,
        LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!api) return 2;
    using Precise = void (WINAPI*)(PULONGLONG);
    const auto precise = reinterpret_cast<Precise>(GetProcAddress(api, "QueryInterruptTimePrecise"));
    LARGE_INTEGER hz{};
    if (!precise || !QueryPerformanceFrequency(&hz) || hz.QuadPart <= 0 ||
        hz.QuadPart > (std::numeric_limits<LONGLONG>::max)() / 1000000) {
        FreeLibrary(api);
        return 2;
    }
    auto qpc_us = [&]() -> LONGLONG {
        LARGE_INTEGER now{};
        if (!QueryPerformanceCounter(&now) || now.QuadPart < 0 ||
            now.QuadPart / hz.QuadPart > (std::numeric_limits<LONGLONG>::max)() / 1000000 - 1)
            return -1;
        return (now.QuadPart / hz.QuadPart) * 1000000 + (now.QuadPart % hz.QuadPart) * 1000000 / hz.QuadPart;
    };
    std::puts("ready");
    std::fflush(stdout);
    char request[8]{};
    for (unsigned i = 0; i < 64; ++i) {
        if (!std::fgets(request, sizeof(request), stdin) || std::strcmp(request, "s\n") != 0) {
            FreeLibrary(api);
            return 2;
        }
        const auto begin = qpc_us();
        ULONGLONG uptime = 0;
        precise(&uptime);
        const auto end = qpc_us();
        if (begin < 0 || end < begin || uptime == 0) {
            FreeLibrary(api);
            return 2;
        }
        std::printf("%lld %lu %lld\n", begin, static_cast<DWORD>(uptime / 10000), end);
        if (std::fflush(stdout) != 0) {
            FreeLibrary(api);
            return 2;
        }
    }
    FreeLibrary(api);
    return 0;
}
} // namespace

int wmain(int argc, wchar_t** argv) {
    // Fail rather than silently test an executable with an embedded process manifest.
    if (FindResourceW(nullptr, MAKEINTRESOURCEW(1), MAKEINTRESOURCEW(24)))
        return 2;
    if (argc == 2 && lstrcmpW(argv[1], L"--first-l-clock") == 0)
        return compare_realtime_abi();
    if (argc == 2 && lstrcmpW(argv[1], L"--private-clock-brackets") == 0)
        return respond_clock_brackets();
    if (argc != 1) return 2;
    CPINFO info{};
    const bool cpinfo = GetCPInfo(CP_ACP, &info) != FALSE;
    // A generated CP932 hiragana pair, not game text. Only emit the equality.
    wchar_t result[2]{};
    const int decoded = MultiByteToWideChar(
        CP_ACP, MB_ERR_INVALID_CHARS, fixture, static_cast<int>(sizeof(fixture)), result, 2);
    const auto gdi = compare_gdi();
    std::printf("acp=%u dbcs=%d cpinfo=%d max_char_size=%u lead82=%d leade0=%d fixture=%d gdi_available=%d gdi_match=%d\n",
        GetACP(), GetSystemMetrics(SM_DBCSENABLED) != 0, cpinfo,
        info.MaxCharSize, leads(info, 0x82), leads(info, 0xe0),
        decoded == 1 && result[0] == kana, gdi.available, gdi.match);
    return 0;
}
