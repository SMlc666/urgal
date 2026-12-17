/* Identity check for the already loaded module of the generated visual PE. */
#include <wchar.h>

static int custom_visual_system_module(HMODULE module, const wchar_t *filename)
{
    wchar_t expected[MAX_PATH], loaded[MAX_PATH];
    UINT n = GetSystemDirectoryW(expected, MAX_PATH);
    if (!module || !n || n >= MAX_PATH || wcslen(filename) >= MAX_PATH - n)
        return 0;
    lstrcatW(expected, filename);
    DWORD count = GetModuleFileNameW(module, loaded, MAX_PATH);
    return count && count < MAX_PATH && !lstrcmpiW(expected, loaded);
}

static int custom_visual_identity(void)
{
    static const unsigned char marker[] = "generation 4 source %s sysmem_valid %u layout %s.\n";
    HMODULE dll = GetModuleHandleW(L"wined3d.dll");
    uintptr_t base = (uintptr_t)dll, rva = URGAL_CUSTOM_VISUAL_MARKER_RVA;
    MEMORY_BASIC_INFORMATION mem;
    if (!custom_visual_system_module(dll, L"\\wined3d.dll")
            || !custom_visual_system_module(GetModuleHandleW(L"ddraw.dll"), L"\\ddraw.dll")
            || !rva || rva > 16u * 1024u * 1024u || base > UINTPTR_MAX - rva)
        return 0;
    uintptr_t address = base + rva;
    if (VirtualQuery((const void *)address, &mem, sizeof(mem)) != sizeof(mem)
            || mem.AllocationBase != (const void *)base || mem.State != MEM_COMMIT
            || mem.Type != MEM_IMAGE || (mem.Protect & 0xffu) != PAGE_READONLY
            || (mem.Protect & PAGE_GUARD))
        return 0;
    uintptr_t start = (uintptr_t)mem.BaseAddress;
    if (start > UINTPTR_MAX - mem.RegionSize)
        return 0;
    uintptr_t end = start + mem.RegionSize;
    if (address < start || address > end || end - address < sizeof(marker))
        return 0;
    const volatile unsigned char *bytes = (const volatile unsigned char *)address;
    unsigned char mismatch = 0;
    for (size_t i=0; i<sizeof(marker); i++)
        mismatch |= bytes[i] ^ marker[i];
    return !mismatch;
}
