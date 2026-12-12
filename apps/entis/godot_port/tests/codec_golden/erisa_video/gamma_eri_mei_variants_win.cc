// SPDX-License-Identifier: GPL-3.0-or-later
// Generates ordinary positive test controls with the original SDK only.
#define WIN32_LEAN_AND_MEAN
#define _DISABLE_ESL_NEW
#include <windows.h>
#include <xerisa.h>

extern "C" int _fltused = 0;

static bool write_all(HANDLE out, const void *ptr, DWORD size) {
    DWORD written = 0;
    return WriteFile(out, ptr, size, &written, 0) && written == size;
}

static void write_file(const char *path, const void *ptr, DWORD size) {
    HANDLE out = CreateFileA(path, GENERIC_WRITE, 0, 0, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, 0);
    if (out == INVALID_HANDLE_VALUE || !write_all(out, ptr, size) || !CloseHandle(out))
        ExitProcess(2);
}

static void gamma_controls() {
    constexpr DWORD lengths[] = {32767,32768,65535,65536,131073,16385,1};
    constexpr SBYTE samples[] = {0, -128, 0, 1, 0, 127, 0};
    const DWORD count = 344065;
    auto *source = static_cast<SBYTE *>(VirtualAlloc(0,count,MEM_RESERVE|MEM_COMMIT,PAGE_READWRITE));
    auto *result = static_cast<SBYTE *>(VirtualAlloc(0,count,MEM_RESERVE|MEM_COMMIT,PAGE_READWRITE));
    if (!source || !result) ExitProcess(2);
    DWORD at = 0;
    for (unsigned i=0;i<sizeof(samples);i++)
        for(DWORD n=0;n<lengths[i];n++) source[at++] = samples[i];
    if (at != count) ExitProcess(2);
    EMemoryFile bits;
    if (bits.Create(0)) ExitProcess(2);
    ERISAEncodeContext encoder(32768);
    encoder.AttachOutputFile(&bits);
    encoder.PrepareToEncodeGammaCode();
    if (encoder.EncodeGammaCodeBytes(source,count) != count || encoder.FinishEncoding())
        ExitProcess(3);
    ERISADecodeContext decoder(32768);
    EMemoryFile reader;
    if (reader.Open(bits.GetBuffer(),bits.GetLength())) ExitProcess(2);
    decoder.AttachInputFile(&reader);
    decoder.PrepareGammaCode();
    decoder.InitGammaContext();
    for (DWORD i=0;i<count;) {
        DWORD take=count-i > 4093 ? 4093 : count-i;
        if (decoder.DecodeGammaCodeBytes(result+i,take) != take) ExitProcess(4);
        i += take;
    }
    for (DWORD i=0;i<count;i++) if (source[i]!=result[i]) ExitProcess(4);
    write_file("sdk-gamma.bits",bits.GetBuffer(),bits.GetLength());
    write_file("sdk-gamma.raw",result,count);
}

static void movie_or_still(bool movie, const char *path) {
    const DWORD width = movie ? 64 : 256, height = movie ? 48 : 256;
    const DWORD count = movie ? 7 : 1, bpp = movie ? 32 : 8;
    const DWORD pitch = width*(bpp/8), bytes = pitch*height;
    auto *pixels = static_cast<BYTE *>(VirtualAlloc(0,bytes,MEM_RESERVE|MEM_COMMIT,PAGE_READWRITE));
    if (!pixels) ExitProcess(2);
    ERI_INFO_HEADER info{};
    info.dwVersion = EFH_STANDARD_VERSION;
    info.fdwTransformation = movie ? CVTYPE_DCT_ERI : CVTYPE_LOSSLESS_ERI;
    info.dwArchitecture = ERI_RUNLENGTH_GAMMA;
    info.fdwFormatType = movie ? ERI_RGB_IMAGE : ERI_GRAY_IMAGE;
    info.nImageWidth = width;
    info.nImageHeight = -static_cast<LONG>(height);
    info.dwBitsPerPixel = bpp;
    info.dwSamplingFlags = movie ? ERISF_YUV_4_1_1 : 0;
    info.dwBlockingDegree = movie ? 3 : 8;
    EGL_IMAGE_INFO view{};
    view.dwInfoSize = sizeof(view);
    view.fdwFormatType = info.fdwFormatType;
    view.ptrImageArray = pixels;
    view.dwImageWidth = width;
    view.dwImageHeight = height;
    view.dwBitsPerPixel = bpp;
    view.dwBytesPerLine = pitch;
    view.dwSizeOfImage = bytes;
    EMemoryFile file;
    ERIAnimationWriter writer;
    if (file.Create(0) || writer.Open(&file,movie ? ERIAnimationWriter::fidMovie : ERIAnimationWriter::fidImage)
        || writer.BeginFileHeader(4,0,2) || writer.WriteEriInfoHeader(info))
        ExitProcess(5);
    writer.EndFileHeader();
    if (writer.BeginStream()) ExitProcess(6);
    for (DWORD frame=0;frame<count;frame++) {
        if (movie) {
            for (DWORD y=0;y<height;y++) for(DWORD x=0;x<width;x++) {
                BYTE *px=pixels+pitch*y+x*4;
                px[0]=(x*9+y*3+frame*27)&255;
                px[1]=(x*2+y*7+frame*13)&255;
                px[2]=(x*5+y*2+frame*9)&255;
                px[3]=0;
            }
        } else {
            for(DWORD i=0;i<bytes;i++) pixels[i]=93;
        }
        if (writer.WriteImageData(view,ERISAEncoder::efTopDown|ERISAEncoder::efNormalCmpr))
            ExitProcess(7);
    }
    if (writer.EndStream(movie ? 350 : 0)) ExitProcess(8);
    writer.Close();
    const DWORD length = file.GetPosition();
    if (!length || length > (4U<<20)) ExitProcess(9);
    write_file(path,file.GetBuffer(),length);
}

extern "C" void mainCRTStartup() {
    eriInitializeLibrary();
    gamma_controls();
    movie_or_still(false,"sdk-gray-long.eri");
    movie_or_still(true,"sdk-video-only.mei");
    ExitProcess(0);
}
