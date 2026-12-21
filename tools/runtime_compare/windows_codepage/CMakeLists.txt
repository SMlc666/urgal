cmake_minimum_required(VERSION 3.20)
project(urgal_windows_codepage LANGUAGES CXX)

if(NOT WIN32 OR NOT MSVC OR NOT CMAKE_SIZEOF_VOID_P EQUAL 4)
    message(FATAL_ERROR "The code-page canary requires Windows/MSVC x86")
endif()

add_executable(codepage_probe codepage_probe.cpp)
target_compile_features(codepage_probe PRIVATE cxx_std_17)
target_link_libraries(codepage_probe PRIVATE user32 gdi32)
# The two runs must differ only in the external manifest loaded by Windows.
target_link_options(codepage_probe PRIVATE /MANIFEST:NO)

# Interactive and opt-in; the ordinary no-input code-page build never runs it.
add_executable(first_l_buffered_fixture EXCLUDE_FROM_ALL first_l_buffered_fixture.cpp)
target_compile_features(first_l_buffered_fixture PRIVATE cxx_std_17)
target_link_libraries(first_l_buffered_fixture PRIVATE user32 dinput8 dxguid winmm)

# Asset-free same-thread HWND and class/instance procedure canary. No game or input.
add_executable(owned_hwnd_fixture EXCLUDE_FROM_ALL owned_hwnd_fixture.cpp)
target_compile_features(owned_hwnd_fixture PRIVATE cxx_std_17)
target_link_libraries(owned_hwnd_fixture PRIVATE user32 psapi)

# Generated creator-thread dispatch versus thread-local observer; no game/input.
add_executable(owned_creator_dispatch_fixture EXCLUDE_FROM_ALL owned_creator_dispatch_fixture.cpp)
target_compile_features(owned_creator_dispatch_fixture PRIVATE cxx_std_17)
target_link_libraries(owned_creator_dispatch_fixture PRIVATE user32)
