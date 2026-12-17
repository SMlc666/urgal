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
