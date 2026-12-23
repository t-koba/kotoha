cmake_minimum_required(VERSION 3.24)
project(kotoha_engine_probe LANGUAGES C CXX)

# Developer tooling only: no product target links this build.
option(HY_MT3_VOCAB "Build only the manual Linux vocabulary probe" OFF)
if(HY_MT3_VOCAB)
    if(NOT CMAKE_SYSTEM_NAME STREQUAL "Linux")
        message(FATAL_ERROR "Vocabulary probe requires Linux")
    endif()
elseif(ANDROID)
    if(NOT (ANDROID_ABI STREQUAL "x86_64" OR ANDROID_ABI STREQUAL "arm64-v8a") OR
       NOT ANDROID_PLATFORM STREQUAL "android-35" OR NOT ANDROID_STL STREQUAL "c++_static")
        message(FATAL_ERROR "Android probe requires API 35 x86_64/arm64-v8a and c++_static")
    endif()
elseif(CMAKE_SYSTEM_NAME STREQUAL "Linux" AND CMAKE_SIZEOF_VOID_P EQUAL 8 AND
       CMAKE_SYSTEM_PROCESSOR MATCHES "^(AMD64|amd64|x86_64)$")
    # Host developer smoke only: no product platform or device claim.
elseif(NOT WIN32 OR NOT CMAKE_SIZEOF_VOID_P EQUAL 8 OR
       NOT CMAKE_SYSTEM_PROCESSOR MATCHES "^(AMD64|amd64|x86_64)$")
    message(FATAL_ERROR "Probe selects Windows x64, Linux x64 or Android API 35 x86_64/arm64-v8a only")
endif()

# The product consumer and this probe share the same pinned CPU-only closure.
set(CMAKE_RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")

if(ANDROID)
    # Only generated diagnostic archives are thin; prebuilt NDK vendor
    # archives are untouched.
    set(CMAKE_C_ARCHIVE_CREATE "<CMAKE_AR> qcT <TARGET> <LINK_FLAGS> <OBJECTS>")
    set(CMAKE_CXX_ARCHIVE_CREATE "<CMAKE_AR> qcT <TARGET> <LINK_FLAGS> <OBJECTS>")
    set(CMAKE_C_ARCHIVE_APPEND "<CMAKE_AR> qT <TARGET> <LINK_FLAGS> <OBJECTS>")
    set(CMAKE_CXX_ARCHIVE_APPEND "<CMAKE_AR> qT <TARGET> <LINK_FLAGS> <OBJECTS>")
endif()

include("${CMAKE_CURRENT_SOURCE_DIR}/../../cmake/KotohaLlama.cmake")
kotoha_add_pinned_llama("${CMAKE_CURRENT_SOURCE_DIR}/fixtures.json")
if(HY_MT3_VOCAB)
    add_executable(hy-mt3-vocab hy_mt3_vocab.cpp)
    target_link_libraries(hy-mt3-vocab PRIVATE llama)
    return()
endif()
# Reuse the pinned API consumer; do not enable the other upstream examples.
add_subdirectory("${KOTOHA_LLAMA_SOURCE_DIR}/examples/simple"
                 "${KOTOHA_LLAMA_BINARY_DIR}/examples/simple")
if(ANDROID)
    # Android-only linker evidence; keep the map within the configured build root.
    target_link_options(llama-simple PRIVATE
        "-Wl,-Map,${CMAKE_BINARY_DIR}/llama-simple.map.pending")
endif()
