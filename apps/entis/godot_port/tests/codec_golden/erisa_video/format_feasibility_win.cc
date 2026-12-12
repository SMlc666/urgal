// SPDX-License-Identifier: GPL-3.0-or-later
// Fixed, positive SDK-authoring probes. No arbitrary input media are accepted.
#define WIN32_LEAN_AND_MEAN
#define _DISABLE_ESL_NEW
#include <windows.h>
#include <xerisa.h>

extern "C" int _fltused = 0;

struct Profile {
    const char *name;
    ERIAnimationWriter::FileIdentity kind;
    ERISAEncoder::PresetParameter preset;
    DWORD sampling_override;
    DWORD architecture_override;
    DWORD type;
    DWORD depth;
    DWORD width;
    DWORD height;
    DWORD frames;
    DWORD transformation_override = 0;
    bool with_pcm16 = false;
};

using Writer = ERIAnimationWriter;
using Encoder = ERISAEncoder;

static constexpr Profile profiles[] = {
    {"dct-rgb-411", Writer::fidMovie, Encoder::ppHighQuality, 0, 0, ERI_RGB_IMAGE, 32, 64, 48, 7},
    {"dct-rgb-444", Writer::fidMovie, Encoder::ppClearQuality, 0, 0, ERI_RGB_IMAGE, 32, 64, 48, 7},
    {"dct-rgb-444-edges", Writer::fidMovie, Encoder::ppClearQuality, 0, 0, ERI_RGB_IMAGE, 32, 61, 47, 7},
    {"dct-rgb-422", Writer::fidMovie, Encoder::ppClearQuality, ERISF_YUV_4_2_2, 0, ERI_RGB_IMAGE, 32, 64, 48, 7},
    {"lot-rgb-411", Writer::fidMovie, Encoder::ppLowQuality, 0, 0, ERI_RGB_IMAGE, 32, 64, 48, 7},
    {"lot-rgb-444", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 64, 48, 7},
    {"dct-rgba-411", Writer::fidMovie, Encoder::ppHighQuality, 0, 0, ERI_RGBA_IMAGE, 32, 64, 48, 7},
    {"dct-rgba-444", Writer::fidMovie, Encoder::ppClearQuality, 0, 0, ERI_RGBA_IMAGE, 32, 64, 48, 7},
    {"dct-rgb-huffman-header", Writer::fidMovie, Encoder::ppClearQuality, 0, ERI_RUNLENGTH_HUFFMAN, ERI_RGB_IMAGE, 32, 64, 48, 7},
    {"dct-rgb-nemesis-header", Writer::fidMovie, Encoder::ppClearQuality, 0, ERISA_NEMESIS_CODE, ERI_RGB_IMAGE, 32, 64, 48, 7},
    {"still-dct-rgb-411", Writer::fidImage, Encoder::ppHighQuality, 0, 0, ERI_RGB_IMAGE, 32, 64, 48, 1},
    {"still-dct-rgb-444", Writer::fidImage, Encoder::ppClearQuality, 0, 0, ERI_RGB_IMAGE, 32, 64, 48, 1},
    {"still-lot-rgb-411", Writer::fidImage, Encoder::ppLowQuality, 0, 0, ERI_RGB_IMAGE, 32, 64, 48, 1},
    {"dct-rgba-411-edges", Writer::fidMovie, Encoder::ppHighQuality, 0, 0, ERI_RGBA_IMAGE, 32, 61, 47, 7},
    {"dct-rgba-444-edges", Writer::fidMovie, Encoder::ppClearQuality, 0, 0, ERI_RGBA_IMAGE, 32, 61, 47, 7},
    {"lot-rgb-411-wide", Writer::fidMovie, Encoder::ppLowQuality, 0, 0, ERI_RGB_IMAGE, 32, 96, 64, 7},
    {"lot-rgb-444-wide", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 96, 64, 7},
    {"lot-rgb-411-tall", Writer::fidMovie, Encoder::ppLowQuality, 0, 0, ERI_RGB_IMAGE, 32, 48, 80, 7},
    {"lot-rgb-444-tall", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 48, 80, 7},
    {"lot-rgb-411-square", Writer::fidMovie, Encoder::ppLowQuality, 0, 0, ERI_RGB_IMAGE, 32, 256, 256, 7},
    {"lot-rgb-444-square", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 256, 256, 7},
    {"dct-rgb-411-tall", Writer::fidMovie, Encoder::ppLowQuality, 0, 0, ERI_RGB_IMAGE, 32, 48, 80, 7, CVTYPE_DCT_ERI},
    {"dct-rgb-444-tall", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 48, 80, 7, CVTYPE_DCT_ERI},
    {"dct-rgb-411-wide", Writer::fidMovie, Encoder::ppLowQuality, 0, 0, ERI_RGB_IMAGE, 32, 96, 64, 7, CVTYPE_DCT_ERI},
    {"dct-rgb-444-wide", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 96, 64, 7, CVTYPE_DCT_ERI},
    {"lot-rgb-411-pcm16", Writer::fidMovie, Encoder::ppLowQuality, 0, 0, ERI_RGB_IMAGE, 32, 96, 64, 7, 0, true},
    {"lot-411-wide320", Writer::fidMovie, Encoder::ppLowQuality, 0, 0, ERI_RGB_IMAGE, 32, 320, 192, 7},
    {"lot-411-wide512", Writer::fidMovie, Encoder::ppLowQuality, 0, 0, ERI_RGB_IMAGE, 32, 512, 288, 7},
    {"lot-411-odd-width", Writer::fidMovie, Encoder::ppLowQuality, 0, 0, ERI_RGB_IMAGE, 32, 95, 64, 7},
    {"lot-411-odd-height", Writer::fidMovie, Encoder::ppLowQuality, 0, 0, ERI_RGB_IMAGE, 32, 96, 63, 7},
    {"lot-411-both-odd", Writer::fidMovie, Encoder::ppLowQuality, 0, 0, ERI_RGB_IMAGE, 32, 97, 65, 7},
    {"lot-411-tall-odd", Writer::fidMovie, Encoder::ppLowQuality, 0, 0, ERI_RGB_IMAGE, 32, 47, 81, 7},
    {"lot-411-alpha", Writer::fidMovie, Encoder::ppLowQuality, 0, 0, ERI_RGBA_IMAGE, 32, 64, 48, 7},
    {"lot-411-alpha-both-odd", Writer::fidMovie, Encoder::ppLowQuality, 0, 0, ERI_RGBA_IMAGE, 32, 97, 65, 7},
    {"lot-411-alpha-tall-odd", Writer::fidMovie, Encoder::ppLowQuality, 0, 0, ERI_RGBA_IMAGE, 32, 47, 81, 7},
    {"lot-444-wide320", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 320, 192, 7},
    {"lot-444-wide512", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 512, 288, 7},
    {"lot-444-odd-width", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 95, 64, 7},
    {"lot-444-odd-height", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 96, 63, 7},
    {"lot-444-both-odd", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 97, 65, 7},
    {"lot-444-tall-odd", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 47, 81, 7},
    {"lot-444-alpha", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 64, 48, 7},
    {"lot-444-alpha-both-odd", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 97, 65, 7},
    {"lot-444-alpha-tall-odd", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 47, 81, 7},
    {"lot-444-95x63-0", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 95, 63, 7},
    {"lot-444-95x63-1", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 95, 63, 7},
    {"lot-444-63x47-0", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 63, 47, 7},
    {"lot-444-63x47-1", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 63, 47, 7},
    {"lot-444-65x49-0", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 65, 49, 7},
    {"lot-444-65x49-1", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 65, 49, 7},
    {"lot-444-159x95-0", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 159, 95, 7},
    {"lot-444-159x95-1", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 159, 95, 7},
    {"lot-444-49x49-0", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 49, 49, 7},
    {"lot-444-49x49-1", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 49, 49, 7},
    {"lot-444-61x47-0", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 61, 47, 7},
    {"lot-444-61x47-1", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 61, 47, 7},
    {"lot-444-15x17-0", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 15, 17, 7},
    {"lot-444-15x17-1", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 15, 17, 7},
    {"complete444-49x64-0", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 49, 64, 7},
    {"complete444-56x64-0", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 56, 64, 7},
    {"complete444-48x65-0", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 48, 65, 7},
    {"complete444-48x72-0", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 48, 72, 7},
    {"complete444-49x49-0", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 49, 49, 7},
    {"complete444-56x56-0", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 56, 56, 7},
    {"complete444-65x97-0", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 65, 97, 7},
    {"complete444-72x104-0", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 72, 104, 7},
    {"complete444-57x64-0", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 57, 64, 7},
    {"complete444-96x73-0", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 96, 73, 7},
    {"complete444-49x64-1", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 49, 64, 7},
    {"complete444-56x64-1", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 56, 64, 7},
    {"complete444-48x65-1", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 48, 65, 7},
    {"complete444-48x72-1", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 48, 72, 7},
    {"complete444-49x49-1", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 49, 49, 7},
    {"complete444-56x56-1", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 56, 56, 7},
    {"complete444-65x97-1", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 65, 97, 7},
    {"complete444-72x104-1", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 72, 104, 7},
    {"complete444-57x64-1", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 57, 64, 7},
    {"complete444-96x73-1", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 96, 73, 7},
    {"stock444-53x64-alpha", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 53, 64, 7},
    {"stock444-96x71-alpha", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 96, 71, 7},
    {"wide-800x600-444-rgb", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 800, 600, 7},
    {"wide-800x600-444-rgba", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 800, 600, 7},
    {"wide-800x600-411-rgb", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_1_1, 0, ERI_RGB_IMAGE, 32, 800, 600, 7},
    {"wide-800x600-411-rgba", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_1_1, 0, ERI_RGBA_IMAGE, 32, 800, 600, 7},
    {"wide-960x540-444-rgb", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 960, 540, 7},
    {"wide-960x540-444-rgba", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 960, 540, 7},
    {"wide-960x540-411-rgb", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_1_1, 0, ERI_RGB_IMAGE, 32, 960, 540, 7},
    {"wide-960x540-411-rgba", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_1_1, 0, ERI_RGBA_IMAGE, 32, 960, 540, 7},
    {"wide-1024x576-444-rgb", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 1024, 576, 7},
    {"wide-1024x576-444-rgba", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 1024, 576, 7},
    {"wide-1024x576-411-rgb", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_1_1, 0, ERI_RGB_IMAGE, 32, 1024, 576, 7},
    {"wide-1024x576-411-rgba", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_1_1, 0, ERI_RGBA_IMAGE, 32, 1024, 576, 7},
    {"wide-601x801-444-rgb", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 601, 801, 7},
    {"wide-601x801-444-rgba", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 601, 801, 7},
    {"wide-601x801-411-rgb", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_1_1, 0, ERI_RGB_IMAGE, 32, 601, 801, 7},
    {"wide-601x801-411-rgba", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_1_1, 0, ERI_RGBA_IMAGE, 32, 601, 801, 7},
    {"wide-513x513-444-rgb", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 513, 513, 7},
    {"wide-513x513-444-rgba", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 513, 513, 7},
    {"wide-513x513-411-rgb", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_1_1, 0, ERI_RGB_IMAGE, 32, 513, 513, 7},
    {"wide-513x513-411-rgba", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_1_1, 0, ERI_RGBA_IMAGE, 32, 513, 513, 7},
    {"wide-1024x1024-444-rgb", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGB_IMAGE, 32, 1024, 1024, 7},
    {"wide-1024x1024-444-rgba", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_4_4, 0, ERI_RGBA_IMAGE, 32, 1024, 1024, 7},
    {"wide-1024x1024-411-rgb", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_1_1, 0, ERI_RGB_IMAGE, 32, 1024, 1024, 7},
    {"wide-1024x1024-411-rgba", Writer::fidMovie, Encoder::ppLowQuality, ERISF_YUV_4_1_1, 0, ERI_RGBA_IMAGE, 32, 1024, 1024, 7},
};

static bool write_all(HANDLE out, const void *ptr, DWORD size) {
    DWORD written = 0;
    return WriteFile(out, ptr, size, &written, 0) && written == size;
}

static void describe(const Profile &profile) {
    const char *name = profile.name;
    DWORD len = 0;
    while (name[len]) len++;
    HANDLE out = GetStdHandle(STD_ERROR_HANDLE);
    write_all(out, name, len);
    write_all(out, "\n", 1);
}

extern "C" void mainCRTStartup() {
    HANDLE argument = CreateFileA("sdk-profile.bin", GENERIC_READ, FILE_SHARE_READ, 0,
        OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0);
    DWORD index = 0, got = 0;
    if (argument == INVALID_HANDLE_VALUE || !ReadFile(argument, &index, sizeof(index), &got, 0)
        || got != sizeof(index) || index >= sizeof(profiles) / sizeof(profiles[0]))
        ExitProcess(2);
    CloseHandle(argument);
    const Profile &profile = profiles[index];
    describe(profile);
    eriInitializeLibrary();
    const DWORD width = profile.width, height = profile.height;
    const DWORD pitch = ((width * (profile.depth / 8)) + 3) & ~3u, bytes = pitch * height;
    auto *pixels = static_cast<BYTE *>(VirtualAlloc(0, bytes, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE));
    if (!pixels) ExitProcess(2);

    ERI_INFO_HEADER info{};
    Encoder::PARAMETER parameters;
    parameters.LoadPresetParam(profile.preset, info);
    info.fdwFormatType = profile.type;
    info.nImageWidth = width;
    info.nImageHeight = -static_cast<LONG>(height);
    info.dwBitsPerPixel = profile.depth;
    if (profile.transformation_override) info.fdwTransformation = profile.transformation_override;
    if (profile.sampling_override) info.dwSamplingFlags = profile.sampling_override;
    if (profile.architecture_override) info.dwArchitecture = profile.architecture_override;
    {
        Encoder initialization_probe;
        if (initialization_probe.Initialize(info) != eslErrSuccess) ExitProcess(10);
    }
    EGL_IMAGE_INFO view{};
    view.dwInfoSize = sizeof(view);
    view.fdwFormatType = info.fdwFormatType;
    view.ptrImageArray = pixels;
    view.dwImageWidth = width;
    view.dwImageHeight = height;
    view.dwBitsPerPixel = info.dwBitsPerPixel;
    view.dwBytesPerLine = pitch;
    view.dwSizeOfImage = bytes;
    EMemoryFile file;
    Writer writer;
    if (file.Create(0) || writer.Open(&file, profile.kind) || writer.BeginFileHeader(4, profile.with_pcm16 ? 4 : 0, 2)
        || writer.WriteEriInfoHeader(info))
        ExitProcess(11);
    writer.SetImageCompressionParameter(parameters);
    constexpr DWORD kPcmRate = 32000, kPcmFramesPerPicture = 1600;
    SWORD *samples = nullptr;
    if (profile.with_pcm16) {
        samples = static_cast<SWORD *>(VirtualAlloc(0, kPcmFramesPerPicture * sizeof(SWORD),
            MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE));
        if (!samples) ExitProcess(2);
        MIO_INFO_HEADER sound{};
        sound.dwVersion = 0x00020100;
        sound.fdwTransformation = CVTYPE_LOSSLESS_ERI;
        sound.dwArchitecture = ERI_RUNLENGTH_HUFFMAN;
        sound.dwChannelCount = 1;
        sound.dwSamplesPerSec = kPcmRate;
        sound.dwBitsPerSample = 16;
        if (writer.WriteMioInfoHeader(sound)) ExitProcess(16);
        MIOEncoder::PARAMETER sound_parameters;
        writer.SetSoundCompressionParameter(sound_parameters);
    }
    writer.EndFileHeader();
    if (writer.BeginStream()) ExitProcess(12);
    for (DWORD frame = 0; frame < profile.frames; frame++) {
        if (profile.with_pcm16) {
            for (DWORD i = 0; i < kPcmFramesPerPicture; ++i)
                samples[i] = static_cast<SWORD>(
                    static_cast<int>(((i + frame*kPcmFramesPerPicture) * 197U) % 16384U) - 8192);
            if (writer.WriteWaveData(samples, kPcmFramesPerPicture)) ExitProcess(17);
        }
        for (DWORD y = 0; y < height; y++) for (DWORD x = 0; x < width; x++) {
            if (profile.depth == 8) {
                pixels[pitch*y+x] = (x*11+y*9+(x^y)*3 + frame*19) & 255;
                continue;
            }
            BYTE *out = pixels + pitch*y + x*4;
            out[0] = (x*9+y*3+frame*27) & 255;
            out[1] = (x*2+y*7+frame*13) & 255;
            out[2] = (x*5+y*2+frame*9) & 255;
            out[3] = (profile.type & ERI_WITH_ALPHA) ? ((x*7+y*3+frame*11)&255) : 0;
        }
        if (writer.WriteImageData(view, Encoder::efTopDown | Encoder::efNormalCmpr))
            ExitProcess(13);
    }
    if (writer.EndStream(profile.frames * 50)) ExitProcess(14);
    writer.Close();
    const DWORD length = file.GetPosition();
    if (!length || length > (1U << 20)) ExitProcess(15);
    HANDLE out = CreateFileA("sdk-generated-media", GENERIC_WRITE, 0, 0,
        CREATE_NEW, FILE_ATTRIBUTE_NORMAL, 0);
    if (out == INVALID_HANDLE_VALUE || !write_all(out, file.GetBuffer(), length) || !CloseHandle(out))
        ExitProcess(2);
    ExitProcess(0);
}
