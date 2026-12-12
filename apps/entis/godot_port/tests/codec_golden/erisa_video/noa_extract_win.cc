#define WIN32_LEAN_AND_MEAN
#define _DISABLE_ESL_NEW
#include <windows.h>
#include <xerisa.h>
extern "C" int _fltused=0;
static bool read_all(HANDLE h,void *p,DWORD bytes){
 DWORD done=0;return ReadFile(h,p,bytes,&done,0)&&done==bytes;
}
static bool write_all(HANDLE h,const void *p,DWORD bytes){
 DWORD done=0;return WriteFile(h,p,bytes,&done,0)&&done==bytes;
}
__declspec(noreturn) static void die(const char *m,UINT code){
 DWORD size=0;while(m[size])size++;
 write_all(GetStdHandle(STD_ERROR_HANDLE),m,size);
 ExitProcess(code);
}
extern "C" void mainCRTStartup(){
 eriInitializeLibrary();
 HANDLE plan=CreateFileA("extract-plan",GENERIC_READ,FILE_SHARE_READ,0,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,0);
 DWORD count=0;
 if(plan==INVALID_HANDLE_VALUE||!read_all(plan,&count,4)||count==0||count>512)die("bad extract plan\n",2);
 HANDLE out=GetStdHandle(STD_OUTPUT_HANDLE);
 ERawFile f;
 if(f.Open("resource.noa",ESLFileObject::modeRead)!=eslErrSuccess)
  die("open original NOA failed\n",3);
 ERISAArchive a;
 if(a.Open(&f)!=eslErrSuccess)die("vendor NOA open failed\n",3);
 BYTE buffer[2048];
 for(DWORD i=0;i<count;i++){
  DWORD len=0,wanted=0;char name[260];
  if(!read_all(plan,&len,4)||len==0||len>=sizeof(name)||!read_all(plan,name,len)||!read_all(plan,&wanted,4)||
     wanted==0||wanted>128u<<20)die("bad member request\n",4);
  name[len]=0;
  if(a.OpenFile(name)!=eslErrSuccess)die("vendor could not open member\n",5);
  DWORD bytes=a.GetLength();
  if(bytes!=wanted||!write_all(out,&bytes,4))die("unexpected member size\n",6);
  while(bytes){
   DWORD n=bytes>sizeof(buffer)?sizeof(buffer):bytes;
   DWORD got=a.Read(buffer,n);
   if(n!=got||!write_all(out,buffer,got))die("member read did not complete\n",7);
   bytes-=got;
  }
  if(a.AscendFile()!=eslErrSuccess)die("member close failed\n",8);
 }
 ExitProcess(0);
}
