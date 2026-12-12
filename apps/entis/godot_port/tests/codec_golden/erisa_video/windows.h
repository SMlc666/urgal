#pragma once
#define _WINDOWS_
#include <stddef.h>
#define WINAPI __stdcall
#define CALLBACK __stdcall
#define APIENTRY __stdcall
#define CONST const
using BYTE=unsigned char;
using WORD=unsigned short;
using DWORD=unsigned long;
using UINT=unsigned int;
using INT=int;
using LONG=long;
using ULONG=unsigned long;
using BOOL=int;
using PVOID=void*;
using PBYTE=BYTE*;
using PWORD=WORD*;
using PDWORD=DWORD*;
using PINT=INT*;
using PLONG=LONG*;
using LPCSTR=const char*;
using LPSTR=char*;
using HANDLE=void*;
using HMODULE=void*;
using HINSTANCE=void*;
using CHAR=char;
using WCHAR=wchar_t;
using TCHAR=char;
using LPTSTR=char*;
using LPCTSTR=const char*;
using LPVOID=void*;
using UINT_PTR=unsigned int;
using DWORD_PTR=unsigned long;
using HDC=void*;
using HFONT=void*;
using HBITMAP=void*;
using HWND=void*;
using LPINT=INT*;
struct CLSID;
struct SYSTEMTIME { WORD wYear,wMonth,wDayOfWeek,wDay,wHour,wMinute,wSecond,wMilliseconds; };
using LPSYSTEMTIME=SYSTEMTIME*;
struct CRITICAL_SECTION { void* debug; LONG lock,recursive; HANDLE owning,semaphore; DWORD_PTR spin; };
struct BITMAPINFO;
struct GLYPHMETRICS;
using LPGLYPHMETRICS=GLYPHMETRICS*;
struct LOGFONT { LONG lfHeight,lfWidth,lfEscapement,lfOrientation,lfWeight; BYTE lfItalic,lfUnderline,lfStrikeOut,lfCharSet,lfOutPrecision,lfClipPrecision,lfQuality,lfPitchAndFamily; char lfFaceName[32]; };
struct MAT2;
struct ABC;
using LPABC=ABC*;
#define FALSE 0
#define TRUE 1
#define MAX_PATH 260
#define WM_QUIT 0x12
#define WM_USER 0x400
#define FILE_BEGIN 0
#define FILE_CURRENT 1
#define FILE_END 2
#define FW_DONTCARE 0
#define DEFAULT_CHARSET 1
#define OUT_DEFAULT_PRECIS 0
#define CLIP_DEFAULT_PRECIS 0
#define DEFAULT_QUALITY 0
#define DEFAULT_PITCH 0
#define FF_DONTCARE 0
#define STD_OUTPUT_HANDLE ((DWORD)-11)
#define STD_ERROR_HANDLE ((DWORD)-12)
#define INVALID_HANDLE_VALUE ((HANDLE)-1)
#define GENERIC_READ 0x80000000
#define GENERIC_WRITE 0x40000000
#define FILE_SHARE_READ 1
#define OPEN_EXISTING 3
#define CREATE_NEW 1
#define FILE_ATTRIBUTE_NORMAL 0x80
#define MEM_RESERVE 0x2000
#define MEM_COMMIT 0x1000
#define PAGE_READWRITE 4
extern "C" {
 __declspec(dllimport) HANDLE WINAPI CreateFileA(LPCSTR,DWORD,DWORD,void*,DWORD,DWORD,HANDLE);
 __declspec(dllimport) BOOL WINAPI ReadFile(HANDLE,void*,DWORD,DWORD*,void*);
 __declspec(dllimport) BOOL WINAPI WriteFile(HANDLE,const void*,DWORD,DWORD*,void*);
 __declspec(dllimport) BOOL WINAPI CloseHandle(HANDLE);
 __declspec(dllimport) HANDLE WINAPI GetStdHandle(DWORD);
 __declspec(dllimport) void *WINAPI VirtualAlloc(void*,size_t,DWORD,DWORD);
 __declspec(dllimport) __declspec(noreturn) void WINAPI ExitProcess(UINT);
}
