cmake_minimum_required(VERSION 3.20)
project(urgal_native LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
include(CTest)

find_package(Threads REQUIRED)

option(URGAL_CODEC_USE_HIGHWAY "Enable Google Highway SIMD dynamic dispatch for MPEG-1/MP2 kernels" OFF)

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
    src/gdext/hy_codec_bindings.cpp
    src/gdext/entis_codec_bindings.cpp
    src/gdext/mpeg1_decoder_bindings.cpp
    src/gdext/core_host_bindings.cpp
    src/gdext/core_host_state.cpp
    src/gdext/core_host_vfs.cpp
)
target_include_directories(urgal_native PRIVATE include codecs/kogado_hy codecs/entis_gls codecs/mpeg1)
target_link_libraries(urgal_native PRIVATE Threads::Threads)
set_target_properties(urgal_native PROPERTIES CXX_VISIBILITY_PRESET hidden VISIBILITY_INLINES_HIDDEN YES)
if(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang")
    target_compile_options(urgal_native PRIVATE -Wall -Wextra)
endif()
if(UNIX)
    target_link_libraries(urgal_native PRIVATE ${CMAKE_DL_LIBS})
endif()
if(ANDROID)
    if(NOT ANDROID_ABI STREQUAL "arm64-v8a")
        message(FATAL_ERROR "Only the arm64-v8a bridge is supported")
    endif()
    set_target_properties(urgal_native PROPERTIES
        LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/bin/android/${ANDROID_ABI}")
    target_link_options(urgal_native PRIVATE "-Wl,--exclude-libs,ALL" "-Wl,-z,max-page-size=16384")
elseif(APPLE)
    set_target_properties(urgal_native PROPERTIES
        LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/bin/macos")
elseif(UNIX)
    set_target_properties(urgal_native PROPERTIES
        LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/bin/linux")
endif()

if(BUILD_TESTING AND NOT ANDROID)
    add_executable(test_hy_codec
        codecs/kogado_hy/hy_codec.cpp
        tests/test_hy_codec.cpp
    )
    target_include_directories(test_hy_codec PRIVATE include codecs/kogado_hy)

    # Opt-in first-L reference bridge, never part of a normal build/package.
    add_library(urgal_hy_first_l_refs SHARED EXCLUDE_FROM_ALL
        codecs/kogado_hy/hy_codec.cpp
        ../tools/runtime_compare/native/hy_first_l_refs.cpp
    )
    target_include_directories(urgal_hy_first_l_refs PRIVATE include codecs/kogado_hy)
    set_target_properties(urgal_hy_first_l_refs PROPERTIES
        CXX_VISIBILITY_PRESET hidden VISIBILITY_INLINES_HIDDEN YES)
    if(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang")
        target_compile_options(urgal_hy_first_l_refs PRIVATE -Wall -Wextra -Werror)
    endif()

    add_executable(test_mpeg1_codec
        ${MPEG1_SOURCES}
        tests/test_mpeg1_codec.cpp
    )
    target_include_directories(test_mpeg1_codec PRIVATE include codecs/mpeg1)

    add_executable(test_entis_codec
        codecs/entis_gls/entis_codec.cpp
        tests/test_entis_codec.cpp
    )
    target_include_directories(test_entis_codec PRIVATE include codecs/entis_gls)

    add_executable(test_render_texture_provenance tests/test_render_texture_provenance.cpp)
    target_include_directories(test_render_texture_provenance PRIVATE include src/gdext)

    add_executable(test_vfs_api
        tests/test_vfs_api.cpp
    )
    target_include_directories(test_vfs_api PRIVATE include)

    add_executable(test_owned_read
        src/gdext/core_host_state.cpp
        src/gdext/core_host_vfs.cpp
        tests/test_owned_read.cpp
    )
    target_include_directories(test_owned_read PRIVATE include src/gdext)
    target_link_libraries(test_owned_read PRIVATE Threads::Threads)

    add_library(urgal_mock_core SHARED
        tests/mock_urgal_core.cpp
    )
    target_include_directories(urgal_mock_core PRIVATE include)
    target_link_libraries(urgal_mock_core PRIVATE Threads::Threads)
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

    # The real Rust core is built independently. This target supplies an
    # ordinary C ABI/production VFS test and the same authored launcher fixture.
    add_executable(test_ethornell_core_bridge EXCLUDE_FROM_ALL
        src/urgal_core_loader.cpp src/gdext/core_host_state.cpp src/gdext/core_host_vfs.cpp
        tests/test_ethornell_core_bridge.cpp)
    target_include_directories(test_ethornell_core_bridge PRIVATE include src/gdext)
    target_link_libraries(test_ethornell_core_bridge PRIVATE Threads::Threads)
    if(UNIX)
        target_link_libraries(test_ethornell_core_bridge PRIVATE ${CMAKE_DL_LIBS})
    endif()

    # Release optimizations must not erase the generated coverage: these
    # fixture executables intentionally use C/C++ assertions as their oracle.
    foreach(test_name test_hy_codec test_entis_codec test_mpeg1_codec test_vfs_api test_owned_read test_core_loader test_ethornell_core_bridge test_render_texture_provenance)
        if(MSVC)
            target_compile_options(${test_name} PRIVATE /UNDEBUG)
        else()
            target_compile_options(${test_name} PRIVATE -UNDEBUG)
        endif()
    endforeach()
    add_test(NAME hy_codec COMMAND test_hy_codec)
    add_test(NAME entis_codec COMMAND test_entis_codec)
    add_test(NAME mpeg1_codec COMMAND test_mpeg1_codec)
    add_test(NAME vfs_api COMMAND test_vfs_api)
    add_test(NAME owned_read COMMAND test_owned_read)
    add_test(NAME render_texture_provenance COMMAND test_render_texture_provenance)
    add_test(NAME core_loader COMMAND
        "${CMAKE_COMMAND}"
        "-DTEST_CORE_LOADER=$<TARGET_FILE:test_core_loader>"
        "-DTEST_MOCK_CORE=$<TARGET_FILE:urgal_mock_core>"
        -P "${CMAKE_CURRENT_SOURCE_DIR}/tests/run_core_loader.cmake"
    )
    if(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang")
        foreach(test_name test_hy_codec test_entis_codec test_mpeg1_codec test_vfs_api test_owned_read)
            target_compile_options(${test_name} PRIVATE -Wall -Wextra)
        endforeach()
        target_compile_options(urgal_mock_core PRIVATE -Wall -Wextra -Wpedantic -Werror)
        target_compile_options(test_core_loader PRIVATE -Wall -Wextra -Wpedantic -Werror)
        target_compile_options(test_render_texture_provenance PRIVATE -Wall -Wextra -Wpedantic -Werror)
        target_compile_options(test_ethornell_core_bridge PRIVATE -Wall -Wextra -Wpedantic -Werror)
    endif()
endif()

if(URGAL_CODEC_USE_HIGHWAY)
    # No implicit fallback when an explicit Highway build was requested.
    find_package(hwy CONFIG REQUIRED)
    foreach(mpeg_target urgal_native test_mpeg1_codec)
        if(TARGET ${mpeg_target})
            target_compile_definitions(${mpeg_target} PRIVATE URGAL_CODEC_USE_HIGHWAY=1)
            target_link_libraries(${mpeg_target} PRIVATE hwy::hwy)
        endif()
    endforeach()
endif()
