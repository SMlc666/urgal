if(NOT EXISTS "${TEST_CORE_LOADER}" OR NOT EXISTS "${TEST_MOCK_CORE}")
    message(FATAL_ERROR "Missing loader test executable or generated mock core")
endif()

get_filename_component(test_bin_dir "${TEST_CORE_LOADER}" DIRECTORY)
string(RANDOM LENGTH 16 ALPHABET 0123456789abcdef nonce)
set(fixtures "${test_bin_dir}/urgal-loader-fixtures-${nonce}")
if(EXISTS "${fixtures}")
    message(FATAL_ERROR "Temporary loader fixture directory collision")
endif()
file(MAKE_DIRECTORY "${fixtures}")

execute_process(
    COMMAND "${TEST_CORE_LOADER}" "${TEST_MOCK_CORE}" "${fixtures}"
    RESULT_VARIABLE status
    TIMEOUT 60
)
# The test process has exited, so even retained Windows DLLs are removable.
file(REMOVE_RECURSE "${fixtures}")
if(NOT "${status}" STREQUAL "0")
    message(FATAL_ERROR "Loader test failed: ${status}")
endif()
