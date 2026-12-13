cmake_minimum_required(VERSION 3.20)
project(urgal_native LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

option(URGAL_CODEC_USE_HIGHWAY "Enable Google Highway SIMD dynamic dispatch for MPEG-1/MP2 kernels" ON)

set(MPEG1_SOURCES
    codecs/mpeg1/mpeg1_kernels_hwy.cpp
    codecs/mpeg1/mpeg1_video.cpp
    codecs/mpeg1/mp2_audio.cpp
    codecs/mpeg1/mpeg1_decoder.cpp
)

add_library(urgal_native SHARED
    codecs/kogado_hy/hy_codec.cpp
    codecs/entis_gls/entis_codec.cpp
    ${MPEG1_SOURCES}
    src/urgal_gdext.cpp
)
target_include_directories(urgal_native PRIVATE include codecs/kogado_hy codecs/entis_gls codecs/mpeg1)
if(ANDROID)
    if(NOT ANDROID_ABI STREQUAL "arm64-v8a")
        message(FATAL_ERROR "Only the arm64-v8a bridge is supported")
    endif()
    set_target_properties(urgal_native PROPERTIES
        CXX_VISIBILITY_PRESET hidden VISIBILITY_INLINES_HIDDEN YES
        LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/bin/android/${ANDROID_ABI}")
    target_link_options(urgal_native PRIVATE "-Wl,--exclude-libs,ALL" "-Wl,-z,max-page-size=16384")
else()
    set_target_properties(urgal_native PROPERTIES
        LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/bin/linux")
endif()

add_executable(test_hy_codec
    codecs/kogado_hy/hy_codec.cpp
    tests/test_hy_codec.cpp
)
target_include_directories(test_hy_codec PRIVATE include codecs/kogado_hy)

add_executable(test_mpeg1_codec
    ${MPEG1_SOURCES}
    tests/test_mpeg1_codec.cpp
)
target_include_directories(test_mpeg1_codec PRIVATE include codecs/mpeg1)

if(URGAL_CODEC_USE_HIGHWAY)
    find_package(hwy QUIET)
    target_compile_definitions(urgal_native PRIVATE URGAL_CODEC_USE_HIGHWAY=1)
    target_compile_definitions(test_mpeg1_codec PRIVATE URGAL_CODEC_USE_HIGHWAY=1)
    if(TARGET hwy::hwy)
        target_link_libraries(urgal_native PRIVATE hwy::hwy)
        target_link_libraries(test_mpeg1_codec PRIVATE hwy::hwy)
    else()
        target_link_libraries(urgal_native PRIVATE hwy)
        target_link_libraries(test_mpeg1_codec PRIVATE hwy)
    endif()
endif()
