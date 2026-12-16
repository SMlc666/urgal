/* Generated Win32-ABI logic control; does not run Wine or impersonate its loader. */
#include <assert.h>
#include <stdint.h>
#include <string.h>
#include <wchar.h>

#define MAX_PATH 260
#define MEM_COMMIT 0x1000
#define MEM_IMAGE 0x1000000
#define PAGE_READONLY 0x02
#define PAGE_GUARD 0x100
#define URGAL_CUSTOM_VISUAL_MARKER_RVA 64

typedef void *HMODULE;
typedef unsigned UINT;
typedef unsigned DWORD;
typedef struct {
    void *AllocationBase, *BaseAddress;
    size_t RegionSize;
    unsigned State, Type, Protect;
} MEMORY_BASIC_INFORMATION;

static unsigned char data[192], other[192], ddraw[1];
static HMODULE loaded = data;
static int bad_path, short_image, bad_allocation, writable;

static UINT GetSystemDirectoryW(wchar_t *path, UINT n)
{
    const wchar_t *p = L"C:\\windows\\system32";
    assert(n > wcslen(p));
    wcscpy(path,p);
    return wcslen(p);
}

static HMODULE GetModuleHandleW(const wchar_t *name)
{
    if (!wcscmp(name,L"wined3d.dll"))
        return loaded;
    return wcscmp(name,L"ddraw.dll") ? NULL : ddraw;
}

static DWORD GetModuleFileNameW(HMODULE module, wchar_t *path, DWORD n)
{
    const wchar_t *p = bad_path ? L"Z:\\wined3d.dll" :
        module==ddraw ? L"C:\\windows\\system32\\ddraw.dll" : L"C:\\windows\\system32\\wined3d.dll";
    assert(n > wcslen(p));
    wcscpy(path,p);
    return wcslen(p);
}

static size_t VirtualQuery(const void *ptr, MEMORY_BASIC_INFORMATION *info, size_t n)
{
    assert(ptr == (unsigned char *)loaded + URGAL_CUSTOM_VISUAL_MARKER_RVA);
    *info=(MEMORY_BASIC_INFORMATION){
        bad_allocation ? other : loaded, loaded,
        short_image ? URGAL_CUSTOM_VISUAL_MARKER_RVA + 4 : sizeof(data),
        MEM_COMMIT, MEM_IMAGE, writable ? 0x04 : PAGE_READONLY};
    return n;
}

#define lstrcatW wcscat
#define lstrcmpiW wcscmp
#include "custom_visual_identity.h"

int main(void)
{
    const char marker[] = "generation 4 source %s sysmem_valid %u layout %s.\n";
    memcpy(data+URGAL_CUSTOM_VISUAL_MARKER_RVA,marker,sizeof(marker));
    assert(custom_visual_identity());
    loaded=other; assert(!custom_visual_identity());
    loaded=data; assert(custom_visual_identity());
    bad_path=1; assert(!custom_visual_identity()); bad_path=0;
    bad_allocation=1; assert(!custom_visual_identity()); bad_allocation=0;
    short_image=1; assert(!custom_visual_identity()); short_image=0;
    writable=1; assert(!custom_visual_identity()); writable=0;
    data[URGAL_CUSTOM_VISUAL_MARKER_RVA+sizeof(marker)-2]^=1;
    assert(!custom_visual_identity());
    return 0;
}
