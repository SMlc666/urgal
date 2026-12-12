// SPDX-License-Identifier: GPL-3.0-or-later
// Fixed positive still controls, authored and independently decoded by ERISA 1.07e.
#define WIN32_LEAN_AND_MEAN
#define _DISABLE_ESL_NEW
#include <windows.h>
#include <xerisa.h>

extern "C" int _fltused = 0;
extern "C" __declspec(dllimport) BOOL WINAPI VirtualFree(void *, size_t, DWORD);

namespace {
constexpr DWORD width = 17, height = 13, max_bytes = 80 * height;
constexpr DWORD max_eri_size = 1U << 16;
constexpr DWORD mem_release = 0x8000;
constexpr wchar_t rgb_reference_tag[] = L"\xfeff#reference-file\r\nrgb-base.eri\r\n";
constexpr wchar_t rgba_reference_tag[] = L"\xfeff#reference-file\r\nrgba-base.eri\r\n";

[[noreturn]] void fail(const char *step, unsigned code) {
    DWORD length = 0, written = 0;
    while (step[length]) ++length;
    WriteFile(GetStdHandle(STD_ERROR_HANDLE), step, length, &written, nullptr);
    ExitProcess(code);
}

void write_file(const char *path, const void *data, DWORD size) {
    HANDLE handle = CreateFileA(path, GENERIC_WRITE, 0, nullptr, CREATE_NEW,
        FILE_ATTRIBUTE_NORMAL, nullptr);
    DWORD wrote = 0;
    if (handle == INVALID_HANDLE_VALUE || !WriteFile(handle, data, size, &wrote, nullptr)
        || wrote != size || !CloseHandle(handle))
        fail("write fixed witness output\n", 2);
}

EGL_IMAGE_INFO view_of(const ERI_INFO_HEADER &info, BYTE *data, DWORD pitch) {
    EGL_IMAGE_INFO view{};
    view.dwInfoSize = sizeof(view);
    view.fdwFormatType = info.fdwFormatType;
    view.ptrImageArray = data;
    view.dwImageWidth = width;
    view.dwImageHeight = height;
    view.dwBitsPerPixel = info.dwBitsPerPixel;
    view.dwBytesPerLine = pitch;
    view.dwSizeOfImage = pitch * height;
    return view;
}

DWORD author_still(EMemoryFile &bytes, const ERI_INFO_HEADER &info,
    const EGL_IMAGE_INFO &source, bool with_reference) {
    ERIAnimationWriter writer;
    if (bytes.Create(0) || writer.Open(&bytes, ERIAnimationWriter::fidImage)
        || writer.BeginFileHeader(1, 0, 1) || writer.WriteEriInfoHeader(info))
        fail("SDK still header\n", 3);
    if (with_reference) {
        const bool rgba = source.dwBitsPerPixel == 32;
        const auto *tag = rgba ? rgba_reference_tag : rgb_reference_tag;
        const auto length = rgba ? sizeof(rgba_reference_tag) : sizeof(rgb_reference_tag);
        if (writer.WriteDescription(tag, length - sizeof(*tag)))
            fail("SDK write description\n", 3);
    }
    writer.EndFileHeader();
    if (writer.BeginStream()
        || writer.WriteImageData(source, ERISAEncoder::efTopDown | ERISAEncoder::efNormalCmpr)
        || writer.EndStream(0))
        fail("SDK write still picture\n", 3);
    writer.Close();
    const DWORD size = bytes.GetPosition();
    if (!size || size > max_eri_size)
        fail("SDK still length\n", 3);
    return size;
}

void decode_still(EMemoryFile &bytes, DWORD size, EGL_IMAGE_INFO &view,
    EGL_IMAGE_INFO *reference) {
    EMemoryFile read;
    ERIFile still;
    if (read.Open(bytes.GetBuffer(), size) || still.Open(&read, ERIFile::otOpenImageData)
        || still.m_FileHeader.dwFrameCount != 1
        || still.m_InfoHeader.nImageWidth != static_cast<LONG>(width)
        || still.m_InfoHeader.nImageHeight != -static_cast<LONG>(height)
        || still.m_InfoHeader.dwBitsPerPixel != view.dwBitsPerPixel)
        fail("SDK open one-picture still\n", 4);
    ERISADecoder decoder;
    if (decoder.Initialize(still.m_InfoHeader))
        fail("SDK initialize still decoder\n", 4);
    ERISADecodeContext input(32768);
    input.AttachInputFile(&still);
    const DWORD flags = ERISADecoder::dfTopDown | ERISADecoder::dfNoLoopFilter;
    if (reference)
        decoder.SetRefPreviousFrame(reference);
    if (decoder.DecodeImage(view, input, flags | (reference ? ERISADecoder::dfDifferential : 0)))
        fail("SDK decode still picture\n", 4);
}

void write_packed(const char *path, BYTE *pixels, DWORD pitch, DWORD pixel_bytes) {
    BYTE packed[max_bytes];
    const DWORD row_size = width * pixel_bytes;
    for (DWORD y = 0; y < height; ++y)
        for (DWORD i = 0; i < row_size; ++i)
            packed[y * row_size + i] = pixels[y * pitch + i];
    write_file(path, packed, row_size * height);
}

void run_case(DWORD pixel_bytes) {
    ERI_INFO_HEADER info{};
    info.dwVersion = EFH_STANDARD_VERSION;
    info.fdwTransformation = CVTYPE_LOSSLESS_ERI;
    info.dwArchitecture = ERI_RUNLENGTH_GAMMA;
    info.fdwFormatType = pixel_bytes == 4 ? ERI_RGBA_IMAGE : ERI_RGB_IMAGE;
    info.nImageWidth = width;
    info.nImageHeight = -static_cast<LONG>(height);
    info.dwBitsPerPixel = pixel_bytes * 8;
    info.dwBlockingDegree = 3;
    const DWORD pitch = (width * pixel_bytes + 3) & ~3U;
    const DWORD reference_pitch = pitch + 12;
    auto *memory = static_cast<BYTE *>(VirtualAlloc(
        nullptr, 6 * max_bytes, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE));
    if (!memory)
        fail("allocate fixed raster controls\n", 2);
    auto *base = memory;
    auto *delta = memory + max_bytes;
    auto *expected = memory + 2 * max_bytes;
    auto *decoded_base = memory + 3 * max_bytes;
    auto *decoded_delta = memory + 4 * max_bytes;
    auto *composed = memory + 5 * max_bytes;
    for (DWORD y = 0; y < height; ++y)
        for (DWORD x = 0; x < width; ++x)
            for (DWORD c = 0; c < pixel_bytes; ++c) {
                // The SDK writer consumes a DIB-style row layout even when
                // the negative file height denotes top-down packet rows.
                const auto p = (height - 1 - y) * pitch + x * pixel_bytes + c;
                base[p] = static_cast<BYTE>(x * 19 + y * 5 + c * 53 + 211);
                delta[p] = expected[p] = static_cast<BYTE>(x * 7 + y * 13 + c * 37 + 17);
            }
    auto base_view = view_of(info, base, pitch);
    auto delta_view = view_of(info, delta, pitch);
    if (eriLLSubtractionOfFrame(delta_view, base_view))
        fail("SDK author difference from known positive images\n", 3);
    EMemoryFile base_file, delta_file;
    const auto base_size = author_still(base_file, info, base_view, false);
    const auto delta_size = author_still(delta_file, info, delta_view, true);

    auto base_output = view_of(info, decoded_base, reference_pitch);
    auto delta_output = view_of(info, decoded_delta, pitch);
    auto compose_output = view_of(info, composed, pitch);
    decode_still(base_file, base_size, base_output, nullptr);
    decode_still(delta_file, delta_size, delta_output, nullptr);
    decode_still(delta_file, delta_size, compose_output, &base_output);

    unsigned wrapped_rgb = 0, changed_alpha = 0;
    for (DWORD y = 0; y < height; ++y)
        for (DWORD i = 0; i < width * pixel_bytes; ++i) {
            const auto p = y * pitch + i;
            const auto src = (height - 1 - y) * pitch + i;
            const auto b = decoded_base[y * reference_pitch + i];
            const unsigned sum = b + decoded_delta[p];
            if (b != base[src] || decoded_delta[p] != delta[src] || composed[p] != expected[src]
                || composed[p] != static_cast<BYTE>(sum))
                fail("pixel mismatch in SDK-authored still controls\n", 5);
            if (pixel_bytes == 4 && i % pixel_bytes == 3)
                changed_alpha += composed[p] != b;
            else
                wrapped_rgb += sum > 255;
        }
    if (!wrapped_rgb || (pixel_bytes == 4 && !changed_alpha))
        fail("positive controls did not distinguish wrap or alpha contracts\n", 5);

    const bool rgba = pixel_bytes == 4;
    write_file(rgba ? "rgba-base.eri" : "rgb-base.eri", base_file.GetBuffer(), base_size);
    write_file(rgba ? "rgba-delta.eri" : "rgb-delta.eri", delta_file.GetBuffer(), delta_size);
    write_packed(rgba ? "rgba-base.bgra" : "rgb-base.bgr", decoded_base, reference_pitch, pixel_bytes);
    write_packed(rgba ? "rgba-delta.bgra" : "rgb-delta.bgr", decoded_delta, pitch, pixel_bytes);
    write_packed(rgba ? "rgba-composed.bgra" : "rgb-composed.bgr", composed, pitch, pixel_bytes);
    if (!VirtualFree(memory, 0, mem_release))
        fail("release raster controls\n", 2);
}

// Positive vendor animation-in-a-still-container witness. Key at #0 and #3
// with two following differential frames per key. The SDK selects each record.
void run_chain_case(DWORD pixel_bytes, bool top_down, const char *eri_path, const char *raster_path) {
    constexpr DWORD frame_count = 6;
    ERI_INFO_HEADER info{};
    info.dwVersion = EFH_STANDARD_VERSION;
    info.fdwTransformation = CVTYPE_LOSSLESS_ERI;
    info.dwArchitecture = ERI_RUNLENGTH_GAMMA;
    info.fdwFormatType = pixel_bytes == 4 ? ERI_RGBA_IMAGE : ERI_RGB_IMAGE;
    info.nImageWidth = width;
    info.nImageHeight = top_down ? -static_cast<LONG>(height) : static_cast<LONG>(height);
    info.dwBitsPerPixel = pixel_bytes * 8;
    info.dwBlockingDegree = 3;
    const DWORD row = width * pixel_bytes, pitch = (row + 3) & ~3U;
    auto *memory = static_cast<BYTE *>(VirtualAlloc(nullptr,
        (frame_count + 1) * max_bytes, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE));
    if (!memory)
        fail("allocate fixed animation rasters\n", 2);
    auto *packed = memory + max_bytes;
    const auto expected = [](DWORD x, DWORD y, DWORD c, DWORD frame) {
        const DWORD group = frame / 3, step = frame % 3;
        return static_cast<BYTE>(211 + x * (19 + group * 3) + y * (5 + group * 9)
            + c * 53 + group * 41 + step * (c + 2));
    };
    auto source = view_of(info, memory, pitch);
    EMemoryFile file;
    ERIAnimationWriter writer;
    if (file.Create(0) || writer.Open(&file, ERIAnimationWriter::fidImage)
        || writer.BeginFileHeader(3, 0, 1) || writer.WriteEriInfoHeader(info))
        fail("SDK chain header\n", 6);
    writer.EndFileHeader();
    if (writer.BeginStream())
        fail("SDK chain stream\n", 6);
    for (DWORD f = 0; f < frame_count; ++f) {
        for (DWORD y = 0; y < height; ++y)
            for (DWORD x = 0; x < width; ++x)
                for (DWORD c = 0; c < pixel_bytes; ++c)
                    memory[(height - 1 - y) * pitch + x * pixel_bytes + c] = expected(x, y, c, f);
        if (writer.WriteImageData(source, ERISAEncoder::efTopDown | ERISAEncoder::efNormalCmpr))
            fail("SDK chain author picture\n", 6);
    }
    if (writer.EndStream(300))
        fail("SDK chain end\n", 6);
    writer.Close();
    const auto size = file.GetPosition();
    EMemoryFile input;
    ERIAnimation animation;
    if (!size || size > max_eri_size || input.Open(file.GetBuffer(), size)
        || animation.Open(&input, static_cast<unsigned>(-30),
            ERISADecoder::dfTopDown | ERISADecoder::dfNoLoopFilter)
        || animation.GetAllFrameCount() != frame_count)
        fail("SDK chain playback open\n", 7);
    for (DWORD f = 0; f < frame_count; ++f) {
        const auto *display = animation.GetImageInfo();
        if (!display || animation.CurrentIndex() != f
            || display->dwImageWidth != width || display->dwImageHeight != height
            || display->dwBitsPerPixel != 32 || display->dwBytesPerLine < width * 4)
            fail("SDK chain playback shape\n", 7);
        const auto *pixels = static_cast<const BYTE *>(display->ptrImageArray);
        for (DWORD y = 0; y < height; ++y)
            for (DWORD x = 0; x < width; ++x)
                for (DWORD c = 0; c < pixel_bytes; ++c) {
                    const auto byte = pixels[y * display->dwBytesPerLine + x * 4 + c];
                    if (byte != expected(x, y, c, f))
                        fail("SDK previous-frame chain raster mismatch\n", 7);
                    packed[(f * height + y) * row + x * pixel_bytes + c] = byte;
                }
        if (f + 1 < frame_count && animation.SeekToNextFrame())
            fail("SDK chain advance\n", 7);
    }
    write_file(eri_path, file.GetBuffer(), size);
    write_file(raster_path, packed, row * height * frame_count);
    if (!VirtualFree(memory, 0, mem_release))
        fail("release chain rasters\n", 2);
}

} // namespace

extern "C" void mainCRTStartup() {
    static_assert(sizeof(ERI_INFO_HEADER) == 68 && sizeof(wchar_t) == 2, "original Win32 SDK ABI");
    eriInitializeLibrary();
    run_case(3);
    run_case(4);
    run_chain_case(3, true, "rgb-top-chain.eri", "rgb-top-chain.bgr");
    run_chain_case(4, true, "rgba-top-chain.eri", "rgba-top-chain.bgra");
    run_chain_case(3, false, "rgb-bottom-chain.eri", "rgb-bottom-chain.bgr");
    run_chain_case(4, false, "rgba-bottom-chain.eri", "rgba-bottom-chain.bgra");
    ExitProcess(0);
}
