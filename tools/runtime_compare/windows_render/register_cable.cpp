#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <setupapi.h>
#include <newdev.h>
#include <cwchar>
#include <cstdio>

namespace {
const GUID media = {0x4d36e96c,0xe325,0x11ce,{0xbf,0xc1,0x08,0x00,0x2b,0xe1,0x03,0x18}};
const wchar_t hardware[] = L"VBAudioVACWDM\0";
int fail(const char* step, DWORD code) {
    std::printf("WINDOWS_RENDER_DEVICE=%s win32=%08lx\n", step, static_cast<unsigned long>(code));
    return 2;
}
}

int wmain(int argc, wchar_t** argv) {
    if (argc != 2) return fail("invalid_request", ERROR_INVALID_PARAMETER);
    const wchar_t* base = std::wcsrchr(argv[1], L'\\');
    if (!base || _wcsicmp(base + 1, L"vbMmeCable64_win10.inf") != 0)
        return fail("unexpected_inf", ERROR_INVALID_NAME);

    // The caller verifies the official, pinned catalog and its payload
    // before this program runs, on a fresh CI VM only.
    HDEVINFO set = SetupDiCreateDeviceInfoList(&media, nullptr);
    if (set == INVALID_HANDLE_VALUE) return fail("device_list", GetLastError());
    SP_DEVINFO_DATA data{};
    data.cbSize = sizeof(data);
    BOOL ok = SetupDiCreateDeviceInfoW(set, L"MEDIA", &media, nullptr, nullptr, DICD_GENERATE_ID, &data)
        && SetupDiSetDeviceRegistryPropertyW(set, &data, SPDRP_HARDWAREID,
            reinterpret_cast<const BYTE*>(hardware), static_cast<DWORD>(sizeof(hardware)))
        && SetupDiCallClassInstaller(DIF_REGISTERDEVICE, set, &data);
    DWORD code = ok ? ERROR_SUCCESS : GetLastError();
    if (!ok) {
        SetupDiDestroyDeviceInfoList(set);
        return fail("register_device", code);
    }

    BOOL reboot = FALSE;
    ok = UpdateDriverForPlugAndPlayDevicesW(nullptr, hardware, argv[1], INSTALLFLAG_NONINTERACTIVE, &reboot);
    code = ok ? ERROR_SUCCESS : GetLastError();
    if (!ok || reboot) {
        SetupDiCallClassInstaller(DIF_REMOVE, set, &data);
        SetupDiDestroyDeviceInfoList(set);
        return fail(reboot ? "reboot_required" : "driver_not_started", code);
    }
    SetupDiDestroyDeviceInfoList(set);
    std::puts("WINDOWS_RENDER_DEVICE=registered");
    return 0;
}
