cmake_minimum_required(VERSION 3.20)
project(urgal_native LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

add_library(urgal_native SHARED
    codecs/kogado_hy/hy_codec.cpp
    src/urgal_gdext.cpp
)
target_include_directories(urgal_native PRIVATE include codecs/kogado_hy)
set_target_properties(urgal_native PROPERTIES
    LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/bin/linux"
)

add_executable(test_hy_codec
    codecs/kogado_hy/hy_codec.cpp
    tests/test_hy_codec.cpp
)
target_include_directories(test_hy_codec PRIVATE include codecs/kogado_hy)
