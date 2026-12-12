# SPDX-License-Identifier: GPL-3.0-or-later
# Keep cached arc_unpacker sources pristine. Use explicitly defined signed
# byte-plane recombination and publish the shared DCT coefficients once
# in the two pinned DCT audio decoding paths.
function(yzk_prepare_arc_lossy_audio source_dir overlay_dir output_source)
  set(relpath "dec/entis/audio/lossy.cc")
  set(upstream "${source_dir}/${relpath}")
  set(patches
    "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/arc_lossy_signed_words.patch"
    "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/arc_lossy_once_tables.patch")
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${upstream}" ${patches})
  file(SHA256 "${upstream}" checksum)
  if(NOT checksum STREQUAL "77775c3ae0dbbdf0fffb86733e95755bbcbc48fe260d82c1e6e8420113657df0")
    message(FATAL_ERROR "The pinned arc_unpacker DCT audio source changed; re-audit the PCM transform overlay.")
  endif()

  find_program(YZK_PATCH_EXECUTABLE patch REQUIRED)
  set(staged "${overlay_dir}/staged")
  file(MAKE_DIRECTORY "${staged}/dec/entis/audio" "${overlay_dir}/dec/entis/audio")
  configure_file("${upstream}" "${staged}/${relpath}" COPYONLY)
  foreach(patch_file IN LISTS patches)
    execute_process(
      COMMAND "${YZK_PATCH_EXECUTABLE}" --batch --forward --fuzz=0 -p1 -i "${patch_file}"
      WORKING_DIRECTORY "${staged}"
      RESULT_VARIABLE patch_result
      OUTPUT_VARIABLE patch_output
      ERROR_VARIABLE patch_error)
    if(NOT patch_result STREQUAL "0")
      message(FATAL_ERROR "The arc_unpacker DCT audio overlay failed (${patch_file}): ${patch_output}\n${patch_error}")
    endif()
  endforeach()
  execute_process(COMMAND "${CMAKE_COMMAND}" -E copy_if_different
    "${staged}/${relpath}" "${overlay_dir}/${relpath}" RESULT_VARIABLE copy_result)
  if(NOT copy_result STREQUAL "0")
    message(FATAL_ERROR "Cannot install the build-local DCT audio overlay.")
  endif()
  set(${output_source} "${overlay_dir}/${relpath}" PARENT_SCOPE)
endfunction()
