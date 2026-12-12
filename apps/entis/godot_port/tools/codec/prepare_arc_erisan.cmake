# SPDX-License-Identifier: GPL-3.0-or-later
# Keep the cached arc_unpacker checkout pristine. A small overlay exposes the
# actual written count from an otherwise byte-for-byte identical pinned decoder.
function(yzk_prepare_arc_erisan source_dir overlay_dir output_source output_include)
  set(relpath "dec/entis/common")
  set(upstream_cc "${source_dir}/${relpath}/erisan_decoder.cc")
  set(upstream_h "${source_dir}/${relpath}/erisan_decoder.h")
  set(patch_file "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/arc_erisan_counted.patch")
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS
    "${upstream_cc}" "${upstream_h}" "${patch_file}")

  # A future dependency bump must explicitly re-audit every decoder exit.
  file(SHA256 "${upstream_cc}" checksum_cc)
  file(SHA256 "${upstream_h}" checksum_h)
  if(NOT checksum_cc STREQUAL "e0665d563b0e074b866e5fd39330d4c910dd5c0f73fc8e969a924afdfb983d51"
      OR NOT checksum_h STREQUAL "1da65764841f6e3321109cd3bd6acad897b805b2d5ec09dbf04ae3f821a40c8c")
    message(FATAL_ERROR "The pinned arc_unpacker ERISA-N sources changed; re-audit the completion overlay.")
  endif()

  find_program(YZK_PATCH_EXECUTABLE patch REQUIRED)
  # Generate in a staged location, then copy-if-different so an ordinary
  # reconfigure does not rebuild the codec. Both directories are build-local.
  set(staged "${overlay_dir}/staged")
  file(MAKE_DIRECTORY "${staged}/${relpath}" "${overlay_dir}/${relpath}")
  configure_file("${upstream_cc}" "${staged}/${relpath}/erisan_decoder.cc" COPYONLY)
  configure_file("${upstream_h}" "${staged}/${relpath}/erisan_decoder.h" COPYONLY)
  execute_process(
    COMMAND "${YZK_PATCH_EXECUTABLE}" --batch --forward --fuzz=0 -p1 -i "${patch_file}"
    WORKING_DIRECTORY "${staged}"
    RESULT_VARIABLE patch_result
    OUTPUT_VARIABLE patch_output
    ERROR_VARIABLE patch_error)
  if(NOT patch_result STREQUAL "0")
    message(FATAL_ERROR "The arc_unpacker ERISA-N completion overlay failed: ${patch_output}\n${patch_error}")
  endif()
  foreach(ext cc h)
    execute_process(COMMAND "${CMAKE_COMMAND}" -E copy_if_different
      "${staged}/${relpath}/erisan_decoder.${ext}" "${overlay_dir}/${relpath}/erisan_decoder.${ext}"
      RESULT_VARIABLE copy_result)
    if(NOT copy_result STREQUAL "0")
      message(FATAL_ERROR "Cannot install the build-local ERISA-N completion overlay.")
    endif()
  endforeach()
  set(${output_source} "${overlay_dir}/${relpath}/erisan_decoder.cc" PARENT_SCOPE)
  set(${output_include} "${overlay_dir}" PARENT_SCOPE)
endfunction()
