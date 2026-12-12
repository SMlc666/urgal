#pragma once
// Declaration-only Win32 types for compiling the vendor's portable audio
// functions on Linux. No Windows calls are implemented or faked here.
#define _WINDOWS_ 1
#define __int64 long long
#define __declspec(x)
#define WINAPI
#define __cdecl
#define __forceinline inline
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <cstdlib>
#include <strings.h>
using BYTE=uint8_t;
using SBYTE=int8_t;
using WORD=uint16_t;
using DWORD=uint32_t;
using UINT=unsigned int;
using INT=int;
using LONG=int32_t;
using ULONG=uint32_t;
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
using WCHAR=uint16_t;
using TCHAR=char;
using LPTSTR=char*;
using LPCTSTR=const char*;
using LPVOID=void*;
using UINT_PTR=uintptr_t;
using DWORD_PTR=uintptr_t;
#define FALSE 0
#define TRUE 1
#define MAX_PATH 260
using HDC=void*;
using HFONT=void*;
using HBITMAP=void*;
using HWND=void*;
using LPINT=INT*;
struct CLSID;
struct SYSTEMTIME { WORD wYear,wMonth,wDayOfWeek,wDay,wHour,wMinute,wSecond,wMilliseconds; };
using LPSYSTEMTIME=SYSTEMTIME*;
struct CRITICAL_SECTION { void* native; };
struct BITMAPINFO;
struct GLYPHMETRICS;
using LPGLYPHMETRICS=GLYPHMETRICS*;
struct LOGFONT { LONG lfHeight,lfWidth,lfEscapement,lfOrientation,lfWeight; BYTE lfItalic,lfUnderline,lfStrikeOut,lfCharSet,lfOutPrecision,lfClipPrecision,lfQuality,lfPitchAndFamily; char lfFaceName[32]; };
#define CALLBACK
#define CONST const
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
#define __stdcall
struct MAT2;
struct ABC;
using LPABC=ABC*;

#define APIENTRY
