# SPDX-License-Identifier: GPL-3.0-or-later
# Compile an isolated, checksum-bound PCM8 overlay; never modify the cached
# arc_unpacker checkout.
function(yzk_prepare_arc_pcm8 source_dir overlay_dir output_sources)
  set(relpaths
    "dec/entis/audio/lossless.cc"
    "dec/entis/common/huffman_decoder.cc"
    "dec/entis/common/huffman_decoder.h")
  set(expected_hashes
    "efc607b28f34f8b8fbf84bd7ab1a005f50109e9694f04e169e44348ec2842fc9"
    "53d4f745c488416f215f7762dba686c6ce311472eee16fdf34f6f8c4b6a6e190"
    "8a49b8e7c65c09be0bc71e9614511d2cbae76074bcdd6dd668015b0c4447bf9d")
  set(patch_file "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/arc_pcm8_lossless.patch")
  set(staged "${overlay_dir}/pcm8-staged")
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${patch_file}")
  foreach(index RANGE 0 2)
    list(GET relpaths ${index} relpath)
    list(GET expected_hashes ${index} expected)
    set(upstream "${source_dir}/${relpath}")
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${upstream}")
    file(SHA256 "${upstream}" actual)
    if(NOT actual STREQUAL expected)
      message(FATAL_ERROR "Pinned arc_unpacker PCM8 dependency changed: ${relpath}")
    endif()
    get_filename_component(directory "${relpath}" DIRECTORY)
    file(MAKE_DIRECTORY "${staged}/${directory}" "${overlay_dir}/${directory}")
    configure_file("${upstream}" "${staged}/${relpath}" COPYONLY)
  endforeach()
  find_program(YZK_PATCH_EXECUTABLE patch REQUIRED)
  execute_process(
    COMMAND "${YZK_PATCH_EXECUTABLE}" --batch --forward --fuzz=0 -p1 -i "${patch_file}"
    WORKING_DIRECTORY "${staged}" RESULT_VARIABLE result
    OUTPUT_VARIABLE patch_output ERROR_VARIABLE patch_error)
  if(NOT result STREQUAL "0")
    message(FATAL_ERROR "PCM8 overlay failed: ${patch_output}\n${patch_error}")
  endif()
  set(compiled)
  foreach(relpath IN LISTS relpaths)
    execute_process(COMMAND "${CMAKE_COMMAND}" -E copy_if_different
      "${staged}/${relpath}" "${overlay_dir}/${relpath}" RESULT_VARIABLE copy_result)
    if(NOT copy_result STREQUAL "0")
      message(FATAL_ERROR "Cannot install build-local PCM8 source: ${relpath}")
    endif()
    if(relpath MATCHES "\\.cc$")
      list(APPEND compiled "${overlay_dir}/${relpath}")
    endif()
  endforeach()
  set(${output_sources} "${compiled}" PARENT_SCOPE)
endfunction()
