/* Generated PE32, no game or display content. Only checks this process's
 * explicitly loaded custom wined3d and a known, bounded .rdata marker. */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdint.h>
#include <stdio.h>

#ifndef EXPECTED_MARKER_RVA
#error EXPECTED_MARKER_RVA must come from the exact packaged custom Wine PE
#endif

static const unsigned char marker[] = "generation 4 source %s sysmem_valid %u layout %s.\n";

static int equal_marker(const volatile unsigned char *bytes, size_t n)
{
    unsigned char mismatch = 0;
    size_t i;
    for (i = 0; i < n; i++)
        mismatch |= bytes[i] ^ marker[i];
    return !mismatch;
}

int main(void)
{
    wchar_t path[MAX_PATH];
    MEMORY_BASIC_INFORMATION mem;
    HMODULE dll = LoadLibraryW(L"wined3d.dll");
    uintptr_t base = (uintptr_t)dll, rva = EXPECTED_MARKER_RVA, start, end, address;
    DWORD count;
    int result = 1;
    const char *failure = "path";

    if (!dll)
    {
        puts("COLD_PE_REFUSED:load");
        return 1;
    }
    count = GetModuleFileNameW(dll, path, MAX_PATH);
    if (!count || count >= MAX_PATH || lstrcmpiW(path, L"C:\\windows\\system32\\wined3d.dll")
            || !rva || rva > 16u * 1024u * 1024u || base > UINTPTR_MAX - rva)
        goto done;
    address = base + rva;
    failure = "image";
    if (VirtualQuery((const void *)address, &mem, sizeof(mem)) != sizeof(mem)
            || mem.AllocationBase != (const void *)base || mem.State != MEM_COMMIT
            || mem.Type != MEM_IMAGE || (mem.Protect & 0xffu) != PAGE_READONLY
            || (mem.Protect & PAGE_GUARD))
        goto done;
    failure = "bounds";
    start = (uintptr_t)mem.BaseAddress;
    if (start > UINTPTR_MAX - mem.RegionSize)
        goto done;
    end = start + mem.RegionSize;
    if (address < start || address > end || end - address < sizeof(marker))
        goto done;
    failure = "marker";
    if (!equal_marker((const volatile unsigned char *)address, sizeof(marker)))
        goto done;
    failure = "adjacent";
    if (equal_marker((const volatile unsigned char *)(address + 1), sizeof(marker) - 1))
        goto done;
    puts("SYNTH_WINE_NOBLE_COLD=LOADED marker=exact adjacent=rejected");
    result = 0;
done:
    if (result)
        printf("COLD_PE_REFUSED:%s\n", failure);
    FreeLibrary(dll);
    return result;
}
