cmake_minimum_required(VERSION 3.18)
project(yzk_codec LANGUAGES CXX)

# These switches control codec algorithms, not particular CPU instructions.
# A scalar build retains the exact sparse, rolling, and borrowed-reference
# paths; Highway dispatches to the best supported target when enabled.
option(YZK_CODEC_EXPERIMENTAL_MEI_IDCT "Exact sparse/Highway MEI IDCT" ON)
option(YZK_CODEC_EXPERIMENTAL_MEI_FILTER "Rolling-row exact MEI loop filter" ON)
option(YZK_CODEC_EXPERIMENTAL_MEI_PREDICTION "Exact MEI motion and immutable borrowed references" ON)

option(YZK_BUILD_GDEXTENSION "Build the Godot C++ adapter" ON)
option(YZK_CODEC_CORE_TESTS "Build standalone codec tests and benchmark" OFF)
option(YZK_CODEC_LOT_REFERENCE "Build the evidence-only LOT codec witnesses" OFF)
option(YZK_CODEC_LOT_CORE_API "Build the explicit guarded standalone LOT codec API" OFF)
# Include qualified LOT profiles by default in the native extension.
# The parser admission is format/budget based rather than platform based.
option(YZK_CODEC_LOT_NATIVE_PREVIEW "Enable qualified LOT profiles in the Godot extension" "${YZK_BUILD_GDEXTENSION}")
option(YZK_LOT_GODOT_WITNESS "Build a fixture-only Godot LOT test extension (never yzk_codec)" OFF)
set(YZK_LOT_WORKER_TRANSPORT_DIR "" CACHE PATH "Pinned D transport headers for the test-only LOT worker witness")
if((YZK_CODEC_LOT_REFERENCE OR YZK_CODEC_LOT_CORE_API) AND YZK_BUILD_GDEXTENSION)
  message(FATAL_ERROR "The gated LOT support builds only for standalone codec consumers.")
endif()
if(YZK_CODEC_LOT_NATIVE_PREVIEW AND NOT YZK_BUILD_GDEXTENSION)
  message(FATAL_ERROR "Use the standalone LOT core API when not building the Godot extension.")
endif()
if(YZK_LOT_GODOT_WITNESS AND (YZK_BUILD_GDEXTENSION OR NOT YZK_CODEC_LOT_CORE_API OR
    NOT YZK_LOT_WORKER_TRANSPORT_DIR OR NOT CMAKE_SYSTEM_NAME STREQUAL "Linux" OR
    NOT CMAKE_SYSTEM_PROCESSOR MATCHES "^(x86_64|AMD64)$"))
  message(FATAL_ERROR "The Godot LOT witness requires a separate Linux x86-64 guarded core and pinned D transport build.")
endif()
option(YZK_CODEC_SANITIZERS "Instrument the Linux codec with AddressSanitizer and UndefinedBehaviorSanitizer" OFF)
option(YZK_CODEC_THREAD_SANITIZER "Instrument the standalone Linux codec/worker checks with ThreadSanitizer" OFF)
if(YZK_CODEC_THREAD_SANITIZER AND
    (YZK_CODEC_SANITIZERS OR YZK_BUILD_GDEXTENSION OR NOT YZK_CODEC_CORE_TESTS OR
     NOT CMAKE_SYSTEM_NAME STREQUAL "Linux" OR NOT CMAKE_CXX_COMPILER_ID STREQUAL "GNU"))
  message(FATAL_ERROR "Use ThreadSanitizer alone with Linux GCC and standalone codec tests")
endif()
if(YZK_CODEC_THREAD_SANITIZER)
  add_compile_options(-g -O1 -fno-omit-frame-pointer -fsanitize=thread)
  add_link_options(-fsanitize=thread)
endif()
if(YZK_CODEC_SANITIZERS AND
    (NOT CMAKE_SYSTEM_NAME STREQUAL "Linux" OR NOT CMAKE_CXX_COMPILER_ID STREQUAL "GNU"))
  message(FATAL_ERROR "YZK_CODEC_SANITIZERS currently requires Linux GCC")
endif()

# Keep explicit portable builds network-independent. The pinned subproject
# builds only the static runtime and CPU-dispatch support, not upstream tests,
# examples, contrib or any benchmark/install artifacts.
set(_yzk_highway_default OFF)
if(CMAKE_SYSTEM_NAME STREQUAL "Linux" AND NOT CMAKE_CROSSCOMPILING
    AND CMAKE_SYSTEM_PROCESSOR MATCHES "^(x86_64|amd64|AMD64|aarch64|arm64|ARM64)$")
  set(_yzk_highway_default ON)
endif()
option(YZK_CODEC_USE_HIGHWAY "Use pinned Google Highway for MEI portable SIMD"
  "${_yzk_highway_default}")
if(YZK_CODEC_USE_HIGHWAY)
  include(FetchContent)
  if(POLICY CMP0135)
    cmake_policy(SET CMP0135 NEW)
  endif()
  set(HWY_FORCE_STATIC_LIBS ON CACHE BOOL "Build the private SIMD dependency statically" FORCE)
  foreach(feature IN ITEMS TESTS EXAMPLES CONTRIB INSTALL)
    set(HWY_ENABLE_${feature} OFF CACHE BOOL "Keep the private codec dependency minimal" FORCE)
  endforeach()
  FetchContent_Declare(yzk_highway
    URL "https://codeload.github.com/google/highway/tar.gz/2607d3b5b0113992fe84d3848859eae13b3b52c1"
    URL_HASH SHA256=741d705781e0b3e406beda8f1f994fbae01321237ce8023a1ad90fbaf7940c25
    SOURCE_SUBDIR no-build-system)
  FetchContent_MakeAvailable(yzk_highway)
  # EXCLUDE_FROM_ALL also omits upstream diagnostic tools on older CMake.
  add_subdirectory("${yzk_highway_SOURCE_DIR}" "${yzk_highway_BINARY_DIR}" EXCLUDE_FROM_ALL)
  # Compile each multi-target backend once for the facade, core and tests.
  add_library(yzk_codec_mei_highway OBJECT mei_byte_hwy.cc mei_idct_hwy.cc)
  target_include_directories(yzk_codec_mei_highway PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
  target_compile_features(yzk_codec_mei_highway PRIVATE cxx_std_17)
  target_compile_definitions(yzk_codec_mei_highway PRIVATE YZK_CODEC_USE_HIGHWAY)
  target_link_libraries(yzk_codec_mei_highway PRIVATE hwy)
  set_target_properties(yzk_codec_mei_highway PROPERTIES
    CXX_VISIBILITY_PRESET hidden VISIBILITY_INLINES_HIDDEN ON POSITION_INDEPENDENT_CODE ON)
endif()

# CMake copies the glob below into VerifyGlobs.cmake. Backslashes in
# Windows shell paths would become string escapes in that generated script.
if(CMAKE_HOST_WIN32 AND DEFINED AU_SOURCE_DIR)
  file(TO_CMAKE_PATH "${AU_SOURCE_DIR}" AU_SOURCE_DIR)
endif()

if(NOT DEFINED AU_SOURCE_DIR OR NOT EXISTS "${AU_SOURCE_DIR}/src/dec/entis/common/erisan_decoder.cc")
  message(FATAL_ERROR "AU_SOURCE_DIR must point to the pinned arc_unpacker source tree")
endif()

file(GLOB_RECURSE AU_ENTIS_SOURCES CONFIGURE_DEPENDS "${AU_SOURCE_DIR}/src/dec/entis/*.cc")
list(FILTER AU_ENTIS_SOURCES EXCLUDE REGEX "/noa_archive_decoder\\.cc$")
list(FILTER AU_ENTIS_SOURCES EXCLUDE REGEX "/common/erisan_decoder\\.cc$")
list(FILTER AU_ENTIS_SOURCES EXCLUDE REGEX "/audio/lossy\\.cc$")
list(FILTER AU_ENTIS_SOURCES EXCLUDE REGEX "/audio/lossless\\.cc$")
list(FILTER AU_ENTIS_SOURCES EXCLUDE REGEX "/common/huffman_decoder\\.cc$")
list(FILTER AU_ENTIS_SOURCES EXCLUDE REGEX "/common/gamma_decoder\\.cc$")
list(FILTER AU_ENTIS_SOURCES EXCLUDE REGEX "/image/lossless\\.cc$")
include("${CMAKE_CURRENT_LIST_DIR}/prepare_arc_gamma.cmake")
yzk_prepare_arc_gamma("${AU_SOURCE_DIR}/src" "${CMAKE_CURRENT_BINARY_DIR}/yzk-au-overlay"
  YZK_GAMMA_SOURCES)
include("${CMAKE_CURRENT_LIST_DIR}/prepare_arc_pcm8.cmake")
yzk_prepare_arc_pcm8("${AU_SOURCE_DIR}/src" "${CMAKE_CURRENT_BINARY_DIR}/yzk-au-overlay"
  YZK_PCM8_SOURCES)
include("${CMAKE_CURRENT_LIST_DIR}/prepare_arc_lossy_audio.cmake")
yzk_prepare_arc_lossy_audio("${AU_SOURCE_DIR}/src" "${CMAKE_CURRENT_BINARY_DIR}/yzk-au-overlay"
  YZK_LOSSY_AUDIO_SOURCE)

# Native Win32 reference PCM rounds the LOT operations separately.
# On AArch64, contracted multiply-adds otherwise change signed PCM by 1 LSB.
if(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang")
  set_property(SOURCE "${YZK_LOSSY_AUDIO_SOURCE}" APPEND PROPERTY
    COMPILE_OPTIONS "-ffp-contract=off")
endif()
include("${CMAKE_CURRENT_LIST_DIR}/prepare_arc_erisan.cmake")
yzk_prepare_arc_erisan("${AU_SOURCE_DIR}/src" "${CMAKE_CURRENT_BINARY_DIR}/yzk-au-overlay"
  YZK_ERISAN_SOURCE YZK_ERISAN_INCLUDE_DIR)

# Preserve the extension's historical explicit load of every pinned native
# translation unit (including registration-only AU objects), while allowing
# non-Godot consumers to link a regular static archive.
add_library(yzk_codec_core_objects OBJECT
  core/container.cc
  core/erisan.cc
  core/mei_audio.cc
  core/mei_pcm_stream.cc
  core/mei_frame.cc
  core/pcm_output.cc
  core/shading.cc
  core/still_audio.cc
  core/vendor/arc_memory.cc
  "${CMAKE_CURRENT_LIST_DIR}/erisan_literal_encoder.cc"
  "${YZK_ERISAN_SOURCE}"
  "${YZK_LOSSY_AUDIO_SOURCE}"
  ${YZK_PCM8_SOURCES}
  ${YZK_GAMMA_SOURCES}
  "${AU_SOURCE_DIR}/src/types.cc"
  "${AU_SOURCE_DIR}/src/err.cc"
  "${AU_SOURCE_DIR}/src/algo/format.cc"
  "${AU_SOURCE_DIR}/src/arg_parser_decorator.cc"
  "${AU_SOURCE_DIR}/src/dec/base_audio_decoder.cc"
  "${AU_SOURCE_DIR}/src/dec/base_decoder.cc"
  "${AU_SOURCE_DIR}/src/dec/base_image_decoder.cc"
  "${AU_SOURCE_DIR}/src/dec/registry.cc"
  "${AU_SOURCE_DIR}/src/io/base_bit_stream.cc"
  "${AU_SOURCE_DIR}/src/io/base_byte_stream.cc"
  "${AU_SOURCE_DIR}/src/io/base_stream.cc"
  "${AU_SOURCE_DIR}/src/io/memory_byte_stream.cc"
  "${AU_SOURCE_DIR}/src/io/msb_bit_stream.cc"
  "${AU_SOURCE_DIR}/src/logger.cc"
  "${AU_SOURCE_DIR}/src/logger_dummy.cc"
  "${AU_SOURCE_DIR}/src/res/audio.cc"
  "${AU_SOURCE_DIR}/src/res/image.cc"
  "${AU_SOURCE_DIR}/src/res/palette.cc"
  "${AU_SOURCE_DIR}/src/res/pixel_format.cc"
  ${AU_ENTIS_SOURCES}
)
target_compile_features(yzk_codec_core_objects PUBLIC cxx_std_17)
if(YZK_CODEC_USE_HIGHWAY)
  target_compile_definitions(yzk_codec_core_objects PRIVATE YZK_CODEC_USE_HIGHWAY)
endif()
target_include_directories(yzk_codec_core_objects BEFORE PRIVATE "${YZK_ERISAN_INCLUDE_DIR}")
target_include_directories(yzk_codec_core_objects PRIVATE "${CMAKE_CURRENT_LIST_DIR}" "${AU_SOURCE_DIR}/src")
if(MSVC)
  # The pinned arc_unpacker registry header uses std::string without
  # including <string>; GNU's other headers supply it transitively.
  target_compile_options(yzk_codec_core_objects PRIVATE /FIcstdint /FIstring)
  target_compile_definitions(yzk_codec_core_objects PRIVATE NOMINMAX)
else()
  target_compile_options(yzk_codec_core_objects PRIVATE -include cstdint)
endif()
foreach(kernel IN ITEMS IDCT FILTER PREDICTION)
  if(YZK_CODEC_EXPERIMENTAL_MEI_${kernel})
    target_compile_definitions(yzk_codec_core_objects PRIVATE YZK_CODEC_EXPERIMENTAL_MEI_${kernel})
  endif()
endforeach()

set_target_properties(yzk_codec_core_objects PROPERTIES
  CXX_VISIBILITY_PRESET hidden
  VISIBILITY_INLINES_HIDDEN ON
  POSITION_INDEPENDENT_CODE ON
)
add_library(yzk_codec_core STATIC $<TARGET_OBJECTS:yzk_codec_core_objects>)
target_compile_features(yzk_codec_core PUBLIC cxx_std_17)
target_include_directories(yzk_codec_core PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/core")
if(YZK_CODEC_USE_HIGHWAY)
  target_link_libraries(yzk_codec_core PRIVATE yzk_codec_mei_highway hwy)
endif()

if(YZK_CODEC_SANITIZERS)
  foreach(target IN ITEMS yzk_codec_core_objects yzk_codec_mei_highway)
    if(TARGET ${target})
      target_compile_options(${target} PRIVATE -g -O1 -fno-omit-frame-pointer
        -fsanitize=address,undefined -fno-sanitize-recover=all)
    endif()
  endforeach()
  target_link_options(yzk_codec_core INTERFACE -fsanitize=address,undefined)
endif()

if(YZK_CODEC_LOT_CORE_API OR YZK_CODEC_LOT_NATIVE_PREVIEW)
  target_sources(yzk_codec_core_objects PRIVATE core/lot_movie.cc)
  target_compile_definitions(yzk_codec_core_objects PRIVATE YZK_CODEC_LOT_CORE_API)
  target_compile_definitions(yzk_codec_core INTERFACE YZK_CODEC_LOT_CORE_API)
endif()
if(YZK_CODEC_LOT_NATIVE_PREVIEW)
  target_compile_definitions(yzk_codec_core_objects PRIVATE YZK_CODEC_LOT_NATIVE_PREVIEW)
endif()

if(YZK_CODEC_LOT_REFERENCE)
  target_compile_definitions(yzk_codec_core_objects PRIVATE YZK_CODEC_LOT_REFERENCE)
  foreach(witness IN ITEMS lot_i_witness lot_playback_witness)
    add_executable(codec_${witness} core/research/${witness}.cc)
    target_link_libraries(codec_${witness} PRIVATE yzk_codec_core)
    if(YZK_CODEC_SANITIZERS)
      target_compile_options(codec_${witness} PRIVATE
        -g -O1 -fno-omit-frame-pointer -fno-pie
        -fsanitize=address,undefined -fno-sanitize-recover=all)
      target_link_options(codec_${witness} PRIVATE -no-pie)
    endif()
  endforeach()
endif()

if(YZK_LOT_WORKER_TRANSPORT_DIR)
  if(NOT YZK_CODEC_LOT_CORE_API OR YZK_BUILD_GDEXTENSION)
    message(FATAL_ERROR "The LOT worker witness requires the guarded standalone core.")
  endif()
  # Pin the unchanged D worker/seek/lease transport from ed578e1. Changing
  # those inputs requires a deliberate requalification of this witness.
  set(pin_mei_prefetch.h e78af963fd5fbfa36ebaf2e057eee6bf0ab5e97aadbd6f3e10a165993ab3dff1)
  set(pin_decode_worker.h a8686c6f72b7fdc45d8c462e92f3b4cba179aec527c7291146d2f3e2c741694b)
  set(pin_media_budget.h 5b96c5fb558bb2c30550d250034f208f6913657f7383c6b87cb7968b8c4003b6)
  foreach(header IN ITEMS mei_prefetch.h decode_worker.h media_budget.h)
    if(NOT EXISTS "${YZK_LOT_WORKER_TRANSPORT_DIR}/${header}")
      message(FATAL_ERROR "Missing D worker header: ${header}")
    endif()
    file(SHA256 "${YZK_LOT_WORKER_TRANSPORT_DIR}/${header}" actual)
    if(NOT "${actual}" STREQUAL "${pin_${header}}")
      message(FATAL_ERROR "Unqualified D worker header: ${header}")
    endif()
  endforeach()
  find_package(Threads REQUIRED)
  find_package(OpenSSL REQUIRED COMPONENTS Crypto)
  add_executable(codec_lot_worker_witness core/research/lot_worker_witness.cc)
  target_include_directories(codec_lot_worker_witness PRIVATE "${YZK_LOT_WORKER_TRANSPORT_DIR}")
  target_link_libraries(codec_lot_worker_witness PRIVATE yzk_codec_core Threads::Threads OpenSSL::Crypto)
  if(YZK_CODEC_SANITIZERS)
    target_compile_options(codec_lot_worker_witness PRIVATE
      -g -O1 -fno-omit-frame-pointer -fno-pie
      -fsanitize=address,undefined -fno-sanitize-recover=all)
    target_link_options(codec_lot_worker_witness PRIVATE -no-pie)
  endif()
endif()

if(YZK_CODEC_CORE_TESTS OR YZK_BUILD_GDEXTENSION)
  find_package(Threads REQUIRED)
endif()

if(YZK_CODEC_CORE_TESTS)
  enable_testing()
  # This is a normal static-library client: no private include or compiler flags.
  add_executable(codec_public_consumer_test core/tests/public_consumer_test.cc)
  target_link_libraries(codec_public_consumer_test PRIVATE yzk_codec_core)
  add_test(NAME codec_public_consumer COMMAND codec_public_consumer_test)
  add_executable(codec_shading_test core/tests/shading_test.cc)
  target_link_libraries(codec_shading_test PRIVATE yzk_codec_core)
  add_test(NAME codec_shading_parity COMMAND codec_shading_test)
  add_executable(codec_container_test core/tests/container_test.cc)
  target_link_libraries(codec_container_test PRIVATE yzk_codec_core)
  add_test(NAME codec_container_metadata COMMAND codec_container_test)
  add_executable(codec_decode_test core/tests/decode_test.cc)
  target_link_libraries(codec_decode_test PRIVATE yzk_codec_core)
  add_test(NAME codec_positive_decode COMMAND codec_decode_test)
  add_executable(codec_valid_corpus_test core/tests/valid_corpus_test.cc)
  target_link_libraries(codec_valid_corpus_test PRIVATE yzk_codec_core)
  add_test(NAME codec_valid_corpus_properties COMMAND codec_valid_corpus_test)
  add_executable(codec_mei_adaptive_tiles_test core/tests/mei_adaptive_tiles_test.cc)
  target_link_libraries(codec_mei_adaptive_tiles_test PRIVATE yzk_codec_core Threads::Threads)
  add_test(NAME codec_mei_adaptive_tile_policy COMMAND codec_mei_adaptive_tiles_test)
  add_custom_target(codec_core_check_targets DEPENDS codec_public_consumer_test
    codec_shading_test codec_container_test codec_decode_test codec_valid_corpus_test)
  add_executable(codec_media_worker_test ../../tests/codec_decode_worker_test.cc)
  add_executable(codec_media_prefetch_test ../../tests/codec_mei_prefetch_test.cc)
  add_executable(codec_media_budget_test ../../tests/codec_media_budget_test.cc)
  add_executable(codec_mei_adaptive_bridge_test ../../tests/codec_mei_adaptive_bridge_test.cc)
  foreach(test IN ITEMS codec_media_worker_test codec_media_prefetch_test codec_media_budget_test
      codec_mei_adaptive_bridge_test)
    target_compile_features(${test} PRIVATE cxx_std_17)
    target_link_libraries(${test} PRIVATE Threads::Threads)
    add_test(NAME ${test} COMMAND ${test})
  endforeach()
  add_executable(codec_mei_pcm_stream_test core/tests/mei_pcm_stream_test.cc)
  target_link_libraries(codec_mei_pcm_stream_test PRIVATE yzk_codec_core)
  add_test(NAME codec_mei_pcm_stream COMMAND codec_mei_pcm_stream_test)
  add_executable(codec_mei_worker_concurrency_test core/tests/mei_worker_concurrency_test.cc)
  target_link_libraries(codec_mei_worker_concurrency_test PRIVATE yzk_codec_core Threads::Threads)
  add_test(NAME codec_mei_worker_concurrency COMMAND codec_mei_worker_concurrency_test)
  add_custom_target(codec_check_targets DEPENDS codec_core_check_targets codec_media_worker_test
    codec_media_prefetch_test codec_media_budget_test codec_mei_pcm_stream_test codec_mei_worker_concurrency_test
    codec_mei_adaptive_tiles_test codec_mei_adaptive_bridge_test)
  add_executable(codec_core_benchmark core/tests/core_benchmark.cc)
  target_link_libraries(codec_core_benchmark PRIVATE yzk_codec_core)
  foreach(kernel IN ITEMS idct filter prediction)
    add_executable(codec_mei_${kernel}_test "../../tests/codec_mei_${kernel}_test.cc")
    target_compile_features(codec_mei_${kernel}_test PRIVATE cxx_std_17)
    if(YZK_CODEC_USE_HIGHWAY)
      target_compile_definitions(codec_mei_${kernel}_test PRIVATE YZK_CODEC_USE_HIGHWAY)
      target_link_libraries(codec_mei_${kernel}_test PRIVATE yzk_codec_mei_highway hwy)
    endif()
    add_test(NAME codec_mei_${kernel}_exact COMMAND codec_mei_${kernel}_test)
    add_dependencies(codec_check_targets codec_mei_${kernel}_test)
    if(YZK_CODEC_SANITIZERS)
      target_compile_options(codec_mei_${kernel}_test PRIVATE
        -g -O1 -fno-omit-frame-pointer -fno-pie
        -fsanitize=address,undefined -fno-sanitize-recover=all)
      target_link_options(codec_mei_${kernel}_test PRIVATE -no-pie -fsanitize=address,undefined)
    endif()
  endforeach()
  add_executable(codec_mei_tile_probe core/tests/mei_tile_probe.cc)
  target_link_libraries(codec_mei_tile_probe PRIVATE yzk_codec_core Threads::Threads)
  add_executable(codec_eri_reference_base_probe core/tests/eri_reference_base_probe.cc)
  target_link_libraries(codec_eri_reference_base_probe PRIVATE yzk_codec_core)
  if(YZK_CODEC_SANITIZERS)
    foreach(test IN ITEMS codec_mei_tile_probe codec_eri_reference_base_probe codec_public_consumer_test codec_shading_test
        codec_container_test codec_decode_test codec_valid_corpus_test codec_media_worker_test
        codec_media_prefetch_test codec_media_budget_test codec_mei_pcm_stream_test
        codec_mei_worker_concurrency_test codec_mei_adaptive_tiles_test)
      target_compile_options(${test} PRIVATE
        -g -O1 -fno-omit-frame-pointer -fno-pie
        -fsanitize=address,undefined -fno-sanitize-recover=all)
      target_link_options(${test} PRIVATE -no-pie -fsanitize=address,undefined)
    endforeach()
  endif()
endif()

if(YZK_LOT_GODOT_WITNESS)
  if(NOT DEFINED GODOTCPP_SOURCE_DIR OR NOT EXISTS "${GODOTCPP_SOURCE_DIR}/CMakeLists.txt")
    message(FATAL_ERROR "GODOTCPP_SOURCE_DIR must point to the pinned godot-cpp source tree")
  endif()
  set(GODOTCPP_DEFAULT_API_VERSION "4.7" CACHE STRING "Godot GDExtension API version")
  set(GODOTCPP_API_VERSION "4.7" CACHE STRING "Godot GDExtension API version")
  set(GODOTCPP_TARGET "template_release" CACHE STRING "godot-cpp target profile")
  set(GODOTCPP_BUILD_PROFILE "${CMAKE_CURRENT_SOURCE_DIR}/godot-bindings.json"
    CACHE FILEPATH "Restricted Godot binding profile for the LOT witness")
  add_subdirectory("${GODOTCPP_SOURCE_DIR}" "${CMAKE_BINARY_DIR}/godot-cpp")
  add_library(yzk_lot_fixture_witness SHARED core/research/lot_godot_witness.cc)
  target_compile_features(yzk_lot_fixture_witness PRIVATE cxx_std_17)
  target_include_directories(yzk_lot_fixture_witness PRIVATE "${YZK_LOT_WORKER_TRANSPORT_DIR}")
  target_link_libraries(yzk_lot_fixture_witness PRIVATE yzk_codec_core godot-cpp Threads::Threads OpenSSL::Crypto)
  target_link_options(yzk_lot_fixture_witness PRIVATE -Wl,--no-undefined)
  set_target_properties(yzk_lot_fixture_witness PROPERTIES
    CXX_VISIBILITY_PRESET hidden VISIBILITY_INLINES_HIDDEN ON)
  if(YZK_CODEC_SANITIZERS)
    target_compile_definitions(godot-cpp PUBLIC ASAN_ENABLED UBSAN_ENABLED)
    foreach(target IN ITEMS godot-cpp yzk_lot_fixture_witness)
      target_compile_options(${target} PRIVATE -g -O1 -fno-omit-frame-pointer
        -fsanitize=address,undefined -fno-sanitize-recover=all)
    endforeach()
    target_link_options(yzk_lot_fixture_witness PRIVATE -fsanitize=address,undefined)
  endif()
endif()

if(NOT YZK_BUILD_GDEXTENSION)
  return()
endif()

if(NOT DEFINED GODOTCPP_SOURCE_DIR OR NOT EXISTS "${GODOTCPP_SOURCE_DIR}/CMakeLists.txt")
  message(FATAL_ERROR "GODOTCPP_SOURCE_DIR must point to the pinned godot-cpp source tree")
endif()

set(GODOTCPP_DEFAULT_API_VERSION "4.7" CACHE STRING "Godot GDExtension API version")
set(GODOTCPP_API_VERSION "4.7" CACHE STRING "Godot GDExtension API version")
set(GODOTCPP_TARGET "template_release" CACHE STRING "godot-cpp target profile")
# The codec only registers a RefCounted extension and uses Godot value types.
# Restrict wrapper generation to its direct API, not the entire engine surface.
# The codec uses RefCounted and the variant API, not the full engine class tree.
# Keep the Android build unmodified until each NDK ABI is verified.
if(CMAKE_SYSTEM_NAME STREQUAL "Linux")
  set(GODOTCPP_BUILD_PROFILE "${CMAKE_CURRENT_LIST_DIR}/godot-bindings.json"
    CACHE FILEPATH "Godot-cpp binding profile for yzk_codec (empty builds all bindings)")
endif()
add_subdirectory("${GODOTCPP_SOURCE_DIR}" "${CMAKE_BINARY_DIR}/godot-cpp")

add_library(yzk_codec SHARED
  "${CMAKE_CURRENT_LIST_DIR}/../yzk_codec.cc"

)
if(YZK_CODEC_LOT_NATIVE_PREVIEW)
  target_compile_definitions(yzk_codec PRIVATE YZK_CODEC_LOT_NATIVE_PREVIEW YZK_CODEC_LOT_CORE_API)
endif()
target_link_libraries(yzk_codec PRIVATE godot-cpp yzk_codec_core_objects Threads::Threads)
if(YZK_CODEC_USE_HIGHWAY)
  target_link_libraries(yzk_codec PRIVATE yzk_codec_mei_highway hwy)
endif()
target_compile_features(yzk_codec PRIVATE cxx_std_17)
if(MSVC)
  target_compile_options(yzk_codec PRIVATE /FIcstdint)
else()
  target_compile_options(yzk_codec PRIVATE -include cstdint)
  target_link_options(yzk_codec PRIVATE -Wl,--no-undefined)
endif()
if(CMAKE_SYSTEM_NAME STREQUAL "Linux")
  # godot-cpp links a static C++ runtime. Its GNU-unique locale facet IDs
  # must not interpose on other GDExtensions using the shared libstdc++.
  set(yzk_exports "${CMAKE_CURRENT_LIST_DIR}/yzk_codec.exports")
  target_link_options(yzk_codec PRIVATE "LINKER:--version-script=${yzk_exports}")
  set_property(TARGET yzk_codec APPEND PROPERTY LINK_DEPENDS "${yzk_exports}")
endif()
if(YZK_CODEC_SANITIZERS)
  # Keep sanitizer-dependent inline Godot C++ bindings consistent across
  # translation units. The official Godot executable is not recompiled.
  target_compile_definitions(godot-cpp PUBLIC ASAN_ENABLED UBSAN_ENABLED)
  foreach(target IN ITEMS godot-cpp yzk_codec)
    target_compile_options(${target} PRIVATE
      -g -O1 -fno-omit-frame-pointer
      -fsanitize=address,undefined -fno-sanitize-recover=all)
  endforeach()
  target_link_options(yzk_codec PRIVATE -fsanitize=address,undefined)
endif()
set_target_properties(yzk_codec PROPERTIES
  CXX_VISIBILITY_PRESET hidden
  VISIBILITY_INLINES_HIDDEN ON
  POSITION_INDEPENDENT_CODE ON
  OUTPUT_NAME "yzk_codec"
)
