cmake_minimum_required(VERSION 3.24)
project(kotoha_engine_probe LANGUAGES C CXX)

# Developer tooling only: no product target links this build.
if(ANDROID)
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
# Reuse the pinned API consumer; do not enable the other upstream examples.
add_subdirectory("${KOTOHA_LLAMA_SOURCE_DIR}/examples/simple"
                 "${KOTOHA_LLAMA_BINARY_DIR}/examples/simple")
if(ANDROID)
    # Android-only linker evidence; keep the map within the configured build root.
    target_link_options(llama-simple PRIVATE
        "-Wl,-Map,${CMAKE_BINARY_DIR}/llama-simple.map.pending")
elseif(CMAKE_SYSTEM_NAME STREQUAL "Linux")
    # Run the same Kotoha native C API as the app, with the pinned CPU llama
    # closure. This developer-only target is an offline quality-measurement tool.
    find_package(Threads REQUIRED)
    add_executable(plamo-quality-runner
        plamo_quality_runner.cpp
        "${CMAKE_CURRENT_SOURCE_DIR}/../../android/app/src/main/cpp/kotoha_runtime.cpp")
    target_include_directories(plamo-quality-runner PRIVATE
        "${CMAKE_CURRENT_SOURCE_DIR}/../../design/specs"
        "${CMAKE_CURRENT_SOURCE_DIR}/../../android/app/src/main/cpp"
        "${KOTOHA_LLAMA_SOURCE_DIR}/vendor")
    target_link_libraries(plamo-quality-runner PRIVATE llama Threads::Threads)
    target_compile_features(plamo-quality-runner PRIVATE cxx_std_17)
    target_compile_options(plamo-quality-runner PRIVATE -Wall -Wextra -Werror)
endif()
