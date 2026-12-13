#pragma once
#include <windows.h>
#ifdef BUILD_SR_PROBE
#define API __declspec(dllexport)
#else
#define API __declspec(dllimport)
#endif
API int __cdecl sr_observe(DWORD duration_ms, DWORD interval_ms, DWORD target_pid, int self_test);
