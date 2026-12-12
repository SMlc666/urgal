// SPDX-License-Identifier: GPL-3.0-or-later
// Win32 SDK evidence wrapper; no vendor decoder source is incorporated.
#define WIN32_LEAN_AND_MEAN
#define _DISABLE_ESL_NEW
#include <windows.h>
#define MEM_RELEASE 0x8000
extern "C" __declspec(dllimport) BOOL WINAPI VirtualFree(void*, size_t, DWORD);
#include <xerisa.h>

extern "C" int _fltused=0;

class Input final : public ERISADecodeContext {
    const BYTE *data;
    DWORD size, offset;
public:
    Input(const BYTE *bytes, DWORD count):ERISADecodeContext(32768),data(bytes),size(count),offset(0){}
    ULONG ReadNextData(PBYTE dst, ULONG limit) override {
        DWORD count=limit < size-offset ? limit : size-offset;
        for(DWORD i=0;i<count;i++) dst[i]=data[offset+i];
        offset+=count;
        return count;
    }
};

__declspec(noreturn) static void die(const char *msg, UINT code) {
    DWORD n=0,length=0;while(msg[length]) length++;
    WriteFile(GetStdHandle(STD_ERROR_HANDLE),msg,length,&n,0);
    ExitProcess(code);
}

static bool read_all(HANDLE in,void *p,DWORD n){
    DWORD got=0;
    return ReadFile(in,p,n,&got,0)&&n==got;
}
static bool write_all(HANDLE out,const void *p,DWORD n){
    DWORD got=0;
    return WriteFile(out,p,n,&got,0)&&n==got;
}

// Dedicated regular LOT block probe. No writes to the decoder's state.
static HANDLE trace_file;
class LotTraceDecoder final : public ERISADecoder {
protected:
    ESLError OnDecodedBlock(LONG y, LONG x, const EGL_IMAGE_RECT &) override {
        if (m_nBlockArea != 64 || (m_nBlocksetCount != 6 && m_nBlocksetCount != 12))
            return eslErrGeneral;
        const DWORD header[7] = {static_cast<DWORD>(x),static_cast<DWORD>(y),m_nWidthBlocks,
            m_nHeightBlocks,m_nBlockArea,m_nBlocksetCount,ERI_EnabledProcessorType};
        if (!write_all(trace_file,header,sizeof(header))) return eslErrGeneral;
        for (DWORD i=0;i<m_nBlocksetCount;i++)
            if (!write_all(trace_file,m_ptrBlocksetBuf[i],64*sizeof(SWORD))) return eslErrGeneral;
        return eslErrSuccess;
    }
};

extern "C" void mainCRTStartup() {
    HANDLE input=CreateFileA("image-input",GENERIC_READ,FILE_SHARE_READ,0,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,0);
    if(input==INVALID_HANDLE_VALUE)die("open input failed\n",2);
    static_assert(sizeof(ERI_INFO_HEADER)==68,"legacy Win32 image ABI");
    ERI_INFO_HEADER info{};
    DWORD frames=0;
    if(!read_all(input,&info,sizeof(info))||!read_all(input,&frames,4)||
       frames==0||frames>256||info.nImageWidth<=0||info.nImageWidth>2048||
       info.nImageHeight>2048||info.nImageHeight< -2048||!info.nImageHeight||
       (info.fdwFormatType!=ERI_RGB_IMAGE && info.fdwFormatType!=ERI_RGBA_IMAGE &&
        info.fdwFormatType!=ERI_GRAY_IMAGE)||
       (info.dwBitsPerPixel!=8 && info.dwBitsPerPixel!=24 && info.dwBitsPerPixel!=32))
       die("bad original image bounds\n",2);
    DWORD width=info.nImageWidth,height=info.nImageHeight<0?-info.nImageHeight:info.nImageHeight;
    DWORD depth=info.dwBitsPerPixel==8?8:32;
    DWORD pitch=((width*(depth/8)+3)&~3u), bytes=pitch*height;
    BYTE *out=(BYTE*)VirtualAlloc(0,bytes,MEM_RESERVE|MEM_COMMIT,PAGE_READWRITE);
    if(!out)die("allocate raster failed\n",2);
    EGL_IMAGE_INFO view{};
    view.dwInfoSize=sizeof(view);view.fdwFormatType=info.fdwFormatType;
    view.ptrImageArray=out;view.dwImageWidth=width;view.dwImageHeight=height;
    view.dwBitsPerPixel=depth;view.dwBytesPerLine=pitch;view.dwSizeOfImage=bytes;
    view.dwClippedPixel=info.dwClippedPixel;
    eriInitializeLibrary();
    if(info.fdwTransformation!=CVTYPE_LOT_ERI || info.fdwFormatType!=ERI_RGB_IMAGE ||
       info.nImageWidth!=64 || info.nImageHeight!=-48 || frames!=1)
        die("unsupported witness",3);
    trace_file=CreateFileA("lot-block-state.bin",GENERIC_WRITE,0,0,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,0);
    if(trace_file==INVALID_HANDLE_VALUE)die("trace create failed",3);
    LotTraceDecoder decoder;
    if(decoder.Initialize(info)!=eslErrSuccess)die("decoder init failed\n",3);
    HANDLE dest=GetStdHandle(STD_OUTPUT_HANDLE);
    DWORD result_header[6]={width,height,depth,pitch,info.fdwFormatType,frames};
    if(!write_all(dest,result_header,sizeof(result_header)))die("failed raster metadata write\n",5);

    for(DWORD frame=0;frame<frames;frame++){
        DWORD compressed=0;
        if(!read_all(input,&compressed,4)||compressed<4||compressed>8u<<20)
            die("bad original image size\n",2);
        BYTE *data=(BYTE*)VirtualAlloc(0,compressed,MEM_RESERVE|MEM_COMMIT,PAGE_READWRITE);
        if(!data||!read_all(input,data,compressed))die("read incomplete\n",2);
        for(DWORD i=0;i<bytes;i++)out[i]=0;
        {
            Input context(data,compressed);
            if(decoder.DecodeImage(view,context,ERISADecoder::dfTopDown|ERISADecoder::dfNoLoopFilter)!=eslErrSuccess)
                die("decode failed\n",4);
        }
        if(!write_all(dest,out,bytes))die("write failed\n",5);
        if(!VirtualFree(data,0,MEM_RELEASE))die("release input failed\n",5);
    }
    CloseHandle(trace_file);
    CloseHandle(input);
    ExitProcess(0);
}
