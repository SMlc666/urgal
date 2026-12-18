cmake_minimum_required(VERSION 3.20)
project(urgal_native LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(Threads REQUIRED)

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
    src/urgal_core_loader.cpp
    src/urgal_gdext.cpp
)
target_include_directories(urgal_native PRIVATE include codecs/kogado_hy codecs/entis_gls codecs/mpeg1)
target_link_libraries(urgal_native PRIVATE Threads::Threads)
if(UNIX)
    target_link_libraries(urgal_native PRIVATE ${CMAKE_DL_LIBS})
endif()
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
        CXX_VISIBILITY_PRESET hidden VISIBILITY_INLINES_HIDDEN YES
        LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/bin/linux")
endif()

if(NOT ANDROID)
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

    add_executable(test_vfs_api
        tests/test_vfs_api.cpp
    )
    target_include_directories(test_vfs_api PRIVATE include)

    add_library(urgal_mock_core SHARED
        tests/mock_urgal_core.cpp
    )
    target_include_directories(urgal_mock_core PRIVATE include)
    set_target_properties(urgal_mock_core PROPERTIES
        CXX_VISIBILITY_PRESET hidden VISIBILITY_INLINES_HIDDEN YES
        LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}")

    add_executable(test_core_loader
        src/urgal_core_loader.cpp
        tests/test_core_loader.cpp
    )
    target_include_directories(test_core_loader PRIVATE include)
    target_link_libraries(test_core_loader PRIVATE Threads::Threads)
    if(UNIX)
        target_link_libraries(test_core_loader PRIVATE ${CMAKE_DL_LIBS})
    endif()
    add_dependencies(test_core_loader urgal_mock_core)
endif()

if(URGAL_CODEC_USE_HIGHWAY)
    find_package(hwy QUIET)
    target_compile_definitions(urgal_native PRIVATE URGAL_CODEC_USE_HIGHWAY=1)
    if(TARGET test_mpeg1_codec)
        target_compile_definitions(test_mpeg1_codec PRIVATE URGAL_CODEC_USE_HIGHWAY=1)
    endif()
    if(TARGET hwy::hwy)
        target_link_libraries(urgal_native PRIVATE hwy::hwy)
        if(TARGET test_mpeg1_codec)
            target_link_libraries(test_mpeg1_codec PRIVATE hwy::hwy)
        endif()
    else()
        target_link_libraries(urgal_native PRIVATE hwy)
        if(TARGET test_mpeg1_codec)
            target_link_libraries(test_mpeg1_codec PRIVATE hwy)
        endif()
    endif()
endif()
