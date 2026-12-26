cmake_minimum_required(VERSION 3.24)
project(kotoha_android_runtime LANGUAGES C CXX)

option(KOTOHA_EVIDENCE_RUNTIME "Build the debug-only Android model consumer" OFF)
if(NOT KOTOHA_EVIDENCE_RUNTIME)
    return()
endif()
if(NOT ANDROID OR NOT ANDROID_PLATFORM STREQUAL "android-35" OR
   NOT (ANDROID_ABI STREQUAL "arm64-v8a" OR ANDROID_ABI STREQUAL "x86_64") OR
   NOT ANDROID_STL STREQUAL "c++_static")
    message(FATAL_ERROR "Kotoha evidence runtime requires Android API 35, x86_64/arm64-v8a and c++_static")
endif()

get_filename_component(REPOSITORY_ROOT "${CMAKE_CURRENT_LIST_DIR}/../../../../.." ABSOLUTE)
include("${REPOSITORY_ROOT}/cmake/KotohaLlama.cmake")
kotoha_add_pinned_llama("${REPOSITORY_ROOT}/tools/engine_probe/fixtures.json")

add_library(kotoha_android_runtime SHARED native_runtime_jni.cpp kotoha_runtime.cpp)

# Hardware SHA-256 transform for weight verification; each TU is
# compiled with only its own ISA options and runs only after runtime
# feature detection plus a known-answer check (kotoha_sha256.h).
if(ANDROID_ABI STREQUAL "x86_64")
    target_sources(kotoha_android_runtime PRIVATE kotoha_sha256_x86.cpp)
    set_source_files_properties(kotoha_sha256_x86.cpp PROPERTIES
        COMPILE_OPTIONS "-msha;-msse4.1;-mssse3")
elseif(ANDROID_ABI STREQUAL "arm64-v8a")
    target_sources(kotoha_android_runtime PRIVATE kotoha_sha256_arm.cpp)
    set_source_files_properties(kotoha_sha256_arm.cpp PROPERTIES
        COMPILE_OPTIONS "-march=armv8-a+crypto")
endif()
target_include_directories(kotoha_android_runtime PRIVATE
    "${REPOSITORY_ROOT}/design/specs"
    "${KOTOHA_LLAMA_SOURCE_DIR}/vendor")
find_library(android-lib android)
find_library(log-lib log)
target_link_libraries(kotoha_android_runtime PRIVATE llama ${android-lib} ${log-lib})
target_compile_features(kotoha_android_runtime PRIVATE cxx_std_17)
target_compile_options(kotoha_android_runtime PRIVATE -Wall -Wextra -Werror)

# Keep raw LLD paths and symbol names local to the evidence build. The APK
# inventory joins each link to its packaged (possibly stripped) ELF by build ID.
if(DEFINED ENV{KOTOHA_LINK_EVIDENCE})
    set(evidence "$ENV{KOTOHA_LINK_EVIDENCE}/${ANDROID_ABI}")
    file(MAKE_DIRECTORY "${evidence}")
    file(GENERATE OUTPUT "${evidence}/inputs" CONTENT
        "${CMAKE_BINARY_DIR}\n${ANDROID_NDK}\n$<TARGET_FILE:kotoha_android_runtime>\n")
    target_link_options(kotoha_android_runtime PRIVATE
        "-Wl,--print-archive-stats=${evidence}/archives"
        "-Wl,--why-extract=${evidence}/extractions")
endif()
