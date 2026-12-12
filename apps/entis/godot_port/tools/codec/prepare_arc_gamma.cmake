# SPDX-License-Identifier: GPL-3.0-or-later
# Compile an isolated, checksum-bound Gamma overlay; never modify the cached
# arc_unpacker checkout.
function(yzk_prepare_arc_gamma source_dir overlay_dir output_sources)
  set(relpaths
    "dec/entis/common/gamma_decoder.cc"
    "dec/entis/common/gamma_decoder.h"
    "dec/entis/image/lossless.cc")
  set(expected_hashes
    "ae2c670b5befa0260bca56b4b467bd14816eeb1ca4925148f9fd6f9b81b87274"
    "70e1082ca4a29a75184df0358ac30a1a8793573e2eda647de62f531e138a26b5"
    "b18976a4002e227b470eabf001288405dccf73044cca9ab469ca4c5f5527e3a8")
  set(patch_file "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/arc_gamma_bounds.patch")
  set(staged "${overlay_dir}/gamma-staged")
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${patch_file}")
  foreach(index RANGE 0 2)
    list(GET relpaths ${index} relpath)
    list(GET expected_hashes ${index} expected)
    set(upstream "${source_dir}/${relpath}")
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${upstream}")
    file(SHA256 "${upstream}" actual)
    if(NOT actual STREQUAL expected)
      message(FATAL_ERROR "Pinned arc_unpacker Gamma dependency changed: ${relpath}")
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
    message(FATAL_ERROR "Gamma overlay failed: ${patch_output}\n${patch_error}")
  endif()
  set(compiled)
  foreach(relpath IN LISTS relpaths)
    execute_process(COMMAND "${CMAKE_COMMAND}" -E copy_if_different
      "${staged}/${relpath}" "${overlay_dir}/${relpath}" RESULT_VARIABLE copy_result)
    if(NOT copy_result STREQUAL "0")
      message(FATAL_ERROR "Cannot install build-local Gamma source: ${relpath}")
    endif()
    if(relpath MATCHES "\\.cc$")
      list(APPEND compiled "${overlay_dir}/${relpath}")
    endif()
  endforeach()
  set(${output_sources} "${compiled}" PARENT_SCOPE)
endfunction()
