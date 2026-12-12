#define WIN32_LEAN_AND_MEAN
#define _DISABLE_ESL_NEW
#include <windows.h>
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

extern "C" void mainCRTStartup() {
    HANDLE input=CreateFileA("frame-input",GENERIC_READ,FILE_SHARE_READ,0,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,0);
    if(input==INVALID_HANDLE_VALUE)die("open input failed\n",2);
    static_assert(sizeof(ERI_INFO_HEADER)==68,"legacy Win32 image ABI");
    ERI_INFO_HEADER info{};
    DWORD compressed=0,n=0;
    if(!ReadFile(input,&info,sizeof(info),&n,0)||n!=sizeof(info)||
       !ReadFile(input,&compressed,4,&n,0)||n!=4||
       compressed<4||compressed>8u<<20||
       info.nImageWidth<=0||info.nImageWidth>2048||info.nImageHeight>2048||info.nImageHeight< -2048||!info.nImageHeight)
       die("bad input bounds\n",2);
    BYTE *data=(BYTE*)VirtualAlloc(0,compressed,MEM_RESERVE|MEM_COMMIT,PAGE_READWRITE);
    if(!data||!ReadFile(input,data,compressed,&n,0)||n!=compressed)
      die("read incomplete\n",2);
    CloseHandle(input);
    DWORD width=info.nImageWidth,height=info.nImageHeight<0?-info.nImageHeight:info.nImageHeight;
    DWORD bytes=width*height*4;
    BYTE *out=(BYTE*)VirtualAlloc(0,bytes,MEM_RESERVE|MEM_COMMIT,PAGE_READWRITE);
    if(!out)die("allocate raster failed\n",2);
    EGL_IMAGE_INFO view{};
    view.dwInfoSize=sizeof(view); view.fdwFormatType=info.fdwFormatType;
    view.ptrImageArray=out; view.dwImageWidth=width; view.dwImageHeight=height;
    view.dwBitsPerPixel=32; view.dwBytesPerLine=width*4; view.dwSizeOfImage=bytes;
    view.dwClippedPixel=info.dwClippedPixel;
    eriInitializeLibrary();
    ERISADecoder decoder;
    if(decoder.Initialize(info)!=eslErrSuccess)die("decoder init failed\n",3);
    Input context(data,compressed);
    if(decoder.DecodeImage(view,context,ERISADecoder::dfTopDown|ERISADecoder::dfNoLoopFilter)!=eslErrSuccess)
        die("decode failed\n",4);
    HANDLE dest=CreateFileA("frame-bgra",GENERIC_WRITE,0,0,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,0);
    if(dest==INVALID_HANDLE_VALUE||!WriteFile(dest,out,bytes,&n,0)||n!=bytes)die("write failed\n",5);
    CloseHandle(dest);ExitProcess(0);
}
