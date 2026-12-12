#define WIN32_LEAN_AND_MEAN
#define _DISABLE_ESL_NEW
#include <windows.h>
#include <xerisa.h>

extern "C" int _fltused=0;
__declspec(noreturn) static void die(const char *msg, UINT code) {
    DWORD n=0,length=0;while(msg[length]) length++;
    WriteFile(GetStdHandle(STD_ERROR_HANDLE),msg,length,&n,0);
    ExitProcess(code);
}
struct FrameHeader {
    DWORD version, index, width, height, bpp, pitch, format, play_mode, display_slot, reference_slot, cpu_features;
};

class Animation final : public ERIAnimation {
public:
#if defined(ENTIS_ORACLE_ZERO_MOTION_GUARD)
    // Numerical oracle only. Explicitly own/zero the neighboring bytes that
    // the Win32 half-pixel predictor can reach after the visible frame.
    EGL_IMAGE_INFO * CreateImageBuffer(DWORD format, SDWORD width, SDWORD height, DWORD bpp) override {
        if (width <= 0 || height <= 0 || width > 2048 || height > 2048 || bpp != 32)
            return ERIAnimation::CreateImageBuffer(format,width,height,bpp);
        auto *original = ERIAnimation::CreateImageBuffer(format,width,height,bpp);
        if (!original) return nullptr;
        const size_t guard = (width + 2) * 4;
        auto *p = (EGL_IMAGE_INFO*)eslHeapAllocate(nullptr, sizeof(EGL_IMAGE_INFO) + guard * 2 + original->dwSizeOfImage, 0);
        if (!p) { ERIAnimation::DeleteImageBuffer(original); return nullptr; }
        *p = *original;
        BYTE *space = reinterpret_cast<BYTE*>(p + 1);
        for (size_t i = 0; i < guard * 2 + p->dwSizeOfImage; ++i) space[i] = 0;
        p->ptrImageArray = space + guard;
        ERIAnimation::DeleteImageBuffer(original);
        return p;
    }
#endif
    bool RequestWaveOut(DWORD,DWORD,DWORD) override { return false; }
    int display_slot() const {
        const EGL_IMAGE_INFO *display=GetImageInfo();
        for(int i=0;i<5;i++) if(m_pDstImage[i]==display)return i;
        return -1;
    }
    int reference_slot() const {
        for(int i=0;i<3;i++) if(m_iDstFrameIndex[i]==CurrentIndex())return i;
        return -1;
    }
    const EGL_IMAGE_INFO *at(int i) const { return 0<=i && i<5?m_pDstImage[i]:NULL; }
    DWORD flags()const{return m_fdwDecFlags;}
};

static BOOL write_all(HANDLE file,const void *p,DWORD size){
    DWORD written=0;
    return WriteFile(file,p,size,&written,0)&&written==size;
}
static void write_frame(HANDLE file,const Animation& playback,DWORD request_flags){
    int d=playback.display_slot(),r=playback.reference_slot();
    const EGL_IMAGE_INFO *display=playback.at(d);
    const EGL_IMAGE_INFO *reference=playback.at(r);
    if(!display||!reference||display->dwImageWidth!=reference->dwImageWidth||
       display->dwImageHeight!=reference->dwImageHeight||display->dwBitsPerPixel!=reference->dwBitsPerPixel||
       display->dwBytesPerLine!=reference->dwBytesPerLine||
       display->dwBitsPerPixel!=32||display->dwImageWidth>2048||display->dwImageHeight>2048||
       display->dwBytesPerLine!=static_cast<SDWORD>(display->dwImageWidth*4))
      die("unexpected output raster contract\n",8);
    FrameHeader h{2,playback.CurrentIndex(),display->dwImageWidth,display->dwImageHeight,
        display->dwBitsPerPixel,static_cast<DWORD>(display->dwBytesPerLine),display->fdwFormatType,
        request_flags,static_cast<DWORD>(d),static_cast<DWORD>(r),ERI_EnabledProcessorType};
    DWORD bytes=h.height*h.pitch;
    if(!write_all(file,&h,sizeof(h))||!write_all(file,display->ptrImageArray,bytes)||
       !write_all(file,reference->ptrImageArray,bytes))
      die("cannot write full frame\n",9);
}
extern "C" void mainCRTStartup() {
    eriInitializeLibrary();
    HANDLE args=CreateFileA("frame-plan.bin",GENERIC_READ,FILE_SHARE_READ,0,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,0);
    DWORD count=0,flags=0,profile=0,frames=0,n=0;
    if(args==INVALID_HANDLE_VALUE||!ReadFile(args,&flags,4,&n,0)||n!=4||
       !ReadFile(args,&profile,4,&n,0)||n!=4||
       !ReadFile(args,&frames,4,&n,0)||n!=4||frames==0||frames>10000)
       die("invalid capture plan\n",2);
    CloseHandle(args);
    if(flags & ~(ERISADecoder::dfNoLoopFilter|ERISADecoder::dfUseLoopFilter))
       die("unsupported capture mode\n",2);
    flags|=ERISADecoder::dfTopDown;
    if(profile==1)eriDisableMMX();
    else if(profile==2)eriDisableMMX(ERI_USE_XMM_P3|ERI_USE_SSE2);
    else if(profile!=0)die("unsupported x86 profile\n",2);
    ERawFile source;
    if(source.Open("opening.mei",ESLFileObject::modeRead)!=eslErrSuccess)die("open fixture failed\n",3);
    Animation playback;
    if(playback.Open(&source,static_cast<unsigned>(-30),flags)!=eslErrSuccess)
       die("official ERIAnimation open failed\n",4);
    if(playback.GetAllFrameCount()<frames)die("invalid frame plan\n",4);
    HANDLE out=GetStdHandle(STD_OUTPUT_HANDLE);
    if(!out||out==INVALID_HANDLE_VALUE)die("no capture stream\n",5);
    for(DWORD i=0;i<frames;i++){
        if(playback.CurrentIndex()!=i){
            // Report the real cursor; do not pretend it showed this storage frame.
            const DWORD terminal[11]={3,i,0,0,0,0,0,flags,playback.CurrentIndex(),
                                     playback.GetAllFrameCount(),ERI_EnabledProcessorType};
            if(!write_all(out,terminal,sizeof(terminal)))die("write cursor marker\n",9);
            ExitProcess(0);
        }
        write_frame(out,playback,flags);
        if(i+1<frames&&playback.SeekToNextFrame()!=eslErrSuccess)
          die("advance official movie failed\n",7);
    }
    ExitProcess(0);
}
