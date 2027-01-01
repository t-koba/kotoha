cmake_minimum_required(VERSION 3.24)
project(kotoha_android_runtime LANGUAGES C CXX)

option(KOTOHA_RUNTIME_RESOURCE_PROBE
    "Build the test-only native buffer probe for evidence instrumentation" OFF)

set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
if(NOT ANDROID)
    message(FATAL_ERROR "Kotoha Android local translation requires Android")
endif()

if(NOT (ANDROID_ABI STREQUAL "arm64-v8a" OR ANDROID_ABI STREQUAL "x86_64"))
    message(STATUS "Skipping the API 35 local translation runtime for unsupported ABI ${ANDROID_ABI}")
    return()
endif()

if(NOT ANDROID_STL STREQUAL "c++_static")
    message(FATAL_ERROR "Kotoha Android local translation requires c++_static")
endif()

if(NOT ANDROID_PLATFORM STREQUAL "android-35")
    message(FATAL_ERROR "Kotoha Android local translation requires API 35")
endif()

get_filename_component(REPOSITORY_ROOT "${CMAKE_CURRENT_LIST_DIR}/../../../../.." ABSOLUTE)
include("${REPOSITORY_ROOT}/cmake/KotohaLlama.cmake")
kotoha_add_pinned_llama("${REPOSITORY_ROOT}/tools/engine_probe/fixtures.json")

# Exercise optimized CPU kernels in the Android app runtime
# without changing the ABI baseline or enabling fast math.
target_compile_options(ggml-cpu PRIVATE -O2)

add_library(kotoha_android_runtime SHARED native_runtime_jni.cpp)
kotoha_add_runtime(kotoha_android_runtime)
find_library(android-lib android)
find_library(log-lib log)
target_link_libraries(kotoha_android_runtime PRIVATE ${android-lib} ${log-lib})

# Internal buffer accounting is compiled only into instrumented test builds.
# It is not part of the app's public runtime or admission policy.
if(KOTOHA_RUNTIME_RESOURCE_PROBE)
    target_sources(kotoha_android_runtime PRIVATE kotoha_resource_probe.cpp)
    target_compile_definitions(kotoha_android_runtime PRIVATE KOTOHA_RUNTIME_RESOURCE_PROBE=1)
    target_include_directories(kotoha_android_runtime PRIVATE "${KOTOHA_LLAMA_SOURCE_DIR}/src")
endif()

# Keep raw LLD paths and symbol names local to the build. The APK
# inventory joins each link to its packaged (possibly stripped) ELF by build ID.
if(DEFINED ENV{KOTOHA_LINK_EVIDENCE})
    set(evidence "$ENV{KOTOHA_LINK_EVIDENCE}/${ANDROID_ABI}")
    set(link_map "${CMAKE_BINARY_DIR}/kotoha-runtime.map.pending")
    file(MAKE_DIRECTORY "${evidence}")
    if(NOT CMAKE_C_COMPILER_ID STREQUAL "Clang" OR NOT CMAKE_CXX_COMPILER_ID STREQUAL "Clang")
        message(FATAL_ERROR "Android link evidence requires NDK Clang for C and C++")
    endif()
    string(CONCAT link_inputs
        "${CMAKE_BINARY_DIR}\n${ANDROID_NDK}\n"
        "$<TARGET_FILE:kotoha_android_runtime>\n${CMAKE_C_COMPILER}\n${CMAKE_CXX_COMPILER}\n"
        "${link_map}\n${KOTOHA_LLAMA_SOURCE_DIR}\n${CMAKE_MAKE_PROGRAM}\n")
    file(GENERATE OUTPUT "${evidence}/inputs" CONTENT "${link_inputs}")
    get_target_property(runtime_sources kotoha_android_runtime SOURCES)
    file(WRITE "${evidence}/direct-sources" "")
    foreach(source IN LISTS runtime_sources)
        if(NOT IS_ABSOLUTE "${source}")
            get_filename_component(source "${source}" ABSOLUTE BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
        endif()
        file(APPEND "${evidence}/direct-sources" "${source}\n")
    endforeach()
    target_link_options(kotoha_android_runtime PRIVATE
        "-Wl,--print-archive-stats=${evidence}/archives"
        "-Wl,--why-extract=${evidence}/extractions"
        "-Wl,-Map=${link_map}")
endif()
