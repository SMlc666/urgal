#define WIN32_LEAN_AND_MEAN
#define _DISABLE_ESL_NEW
#include <windows.h>
#include <xerisa.h>

extern "C" int _fltused=0;
class Output final : public ERISAEncodeContext {
    BYTE *buffer;
    ULONG used=0, limit;
public:
    Output(BYTE *buf,ULONG limit):ERISAEncodeContext(16384),buffer(buf),limit(limit){}
    ULONG WriteNextData(const BYTE *data,ULONG n) override {
        if (n>limit-used) return 0;
        for(ULONG i=0;i<n;i++)buffer[used+i]=data[i];
        used+=n;
        return n;
    }
    void reset_output(){used=0;}
    ULONG length()const{return used;}
};
static BOOL write_all(HANDLE out,const void *ptr,DWORD n){
    DWORD done=0;return WriteFile(out,ptr,n,&done,0)&&done==n;
}
extern "C" void mainCRTStartup(){
    eriInitializeLibrary();
    HANDLE handle=GetStdHandle(STD_OUTPUT_HANDLE);
    BYTE *bits=(BYTE*)VirtualAlloc(0,65536,MEM_RESERVE|MEM_COMMIT,PAGE_READWRITE);
    BYTE *samples=(BYTE*)VirtualAlloc(0,8192,MEM_RESERVE|MEM_COMMIT,PAGE_READWRITE);
    if(!bits||!samples||!handle)ExitProcess(2);
    const DWORD case_total=4;
    if(!write_all(handle,&case_total,4))ExitProcess(2);
    for(DWORD id=0;id<case_total;id++){
        MIO_INFO_HEADER info{};
        info.dwVersion=0x00020100;
        info.fdwTransformation=CVTYPE_LOSSLESS_ERI;
        info.dwArchitecture=ERI_RUNLENGTH_HUFFMAN;
        info.dwChannelCount=id%2+1;
        info.dwSamplesPerSec=id<2?32000:48000;
        info.dwAllSampleCount=893;
        info.dwBitsPerSample=id<2?8:16;
        MIOEncoder encoder;
        Output context(bits,65536);
        if(encoder.Initialize(info)!=eslErrSuccess)ExitProcess(3);
        const DWORD counts[3]={127,257,509};
        const DWORD chunks=3;
        if(!write_all(handle,&info,sizeof(info))||!write_all(handle,&chunks,4))ExitProcess(3);
        DWORD cursor=0;
        for(DWORD k=0;k<chunks;k++){
            const DWORD frames=counts[k], channels=info.dwChannelCount;
            const DWORD raw_size=frames*channels*(info.dwBitsPerSample/8);
            for(DWORD i=0;i<frames;i++){
                for(DWORD ch=0;ch<channels;ch++){
                    DWORD n=i*channels+ch;
                    if(info.dwBitsPerSample==8)
                        samples[n]=static_cast<BYTE>(128u+((i+cursor)*7u+ch*19u)%127u-63u);
                    else
                        reinterpret_cast<SWORD*>(samples)[n]=static_cast<SWORD>(
                            ((i+cursor)*197u+ch*1999u)%16384u-8192u);
                }
            }
            MIO_DATA_HEADER chunk{1,static_cast<BYTE>(k==1?0:MIO_LEAD_BLOCK),0,0,frames};
            context.reset_output();
            if(encoder.EncodeSound(context,chunk,samples)!=eslErrSuccess)ExitProcess(4);
            DWORD packed=context.length();
            if(packed==0 || !write_all(handle,&chunk,sizeof(chunk))||
                !write_all(handle,&packed,4)||!write_all(handle,bits,packed)||
                !write_all(handle,&raw_size,4)||!write_all(handle,samples,raw_size))ExitProcess(5);
            cursor+=frames;
        }
    }
    ExitProcess(0);
}
