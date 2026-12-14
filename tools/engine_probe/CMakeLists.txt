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
elseif(NOT WIN32 OR NOT CMAKE_SIZEOF_VOID_P EQUAL 8 OR
       NOT CMAKE_SYSTEM_PROCESSOR MATCHES "^(AMD64|amd64|x86_64)$")
    message(FATAL_ERROR "Probe selects Windows x64 or Android API 35 x86_64/arm64-v8a only")
endif()

# Keep the selected closure CPU-only, static and independent of host ISA.
foreach(option IN ITEMS
    BUILD_SHARED_LIBS
    LLAMA_BUILD_COMMON LLAMA_BUILD_TESTS LLAMA_BUILD_TOOLS LLAMA_BUILD_EXAMPLES
    LLAMA_BUILD_SERVER LLAMA_BUILD_APP LLAMA_BUILD_UI LLAMA_BUILD_MTMD
    LLAMA_CONNECT LLAMA_OPENSSL LLAMA_SUBPROCESS LLAMA_USE_SYSTEM_GGML LLAMA_USE_PREBUILT_UI
    GGML_BUILD_TESTS GGML_BUILD_EXAMPLES
    GGML_BACKEND_DL GGML_NATIVE GGML_CPU_ALL_VARIANTS GGML_CCACHE
    GGML_SSE42 GGML_BMI2 GGML_AVX GGML_AVX_VNNI GGML_AVX2 GGML_AVX512 GGML_AVX512_VBMI
    GGML_AVX512_VNNI GGML_AVX512_BF16 GGML_AMX_TILE GGML_AMX_INT8
    GGML_AMX_BF16 GGML_FMA GGML_F16C
    GGML_OPENMP GGML_OPENMP_FETCH GGML_BLAS GGML_ACCELERATE GGML_METAL GGML_METAL_EMBED_LIBRARY
    GGML_LLAMAFILE GGML_CPU_HBM GGML_CPU_KLEIDIAI
    GGML_CUDA GGML_HIP GGML_VULKAN GGML_SYCL GGML_OPENCL
    GGML_CANN GGML_MUSA GGML_RPC GGML_ZDNN GGML_ZENDNN GGML_HEXAGON
    GGML_WEBGPU GGML_VIRTGPU GGML_VIRTGPU_BACKEND GGML_OPENVINO GGML_ET GGML_ET_SYSEMU)
    set(${option} OFF CACHE BOOL "Disabled for the static CPU probe" FORCE)
endforeach()
set(GGML_CPU ON CACHE BOOL "Selected probe backend" FORCE)

# The separately added example does not inherit upstream directory variables.
set(CMAKE_RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")

if(ANDROID)
    # Only generated diagnostic archives are thin; prebuilt NDK vendor
    # archives are untouched. The synthetic pinned-NDK self-test runs before
    # configure and must prove linker-map path normalization and exact Ninja
    # object joins; otherwise the Android probe stops before its main build.
    set(CMAKE_C_ARCHIVE_CREATE "<CMAKE_AR> qcT <TARGET> <LINK_FLAGS> <OBJECTS>")
    set(CMAKE_CXX_ARCHIVE_CREATE "<CMAKE_AR> qcT <TARGET> <LINK_FLAGS> <OBJECTS>")
    set(CMAKE_C_ARCHIVE_APPEND "<CMAKE_AR> qT <TARGET> <LINK_FLAGS> <OBJECTS>")
    set(CMAKE_CXX_ARCHIVE_APPEND "<CMAKE_AR> qT <TARGET> <LINK_FLAGS> <OBJECTS>")
endif()

include(FetchContent)
file(READ "${CMAKE_CURRENT_SOURCE_DIR}/fixtures.json" fixture_manifest)
string(JSON source_url GET "${fixture_manifest}" files 0 url)
string(JSON source_sha256 GET "${fixture_manifest}" files 0 sha256)
string(JSON source_revision_type ERROR_VARIABLE source_revision_error TYPE "${fixture_manifest}" files 0 revision)
if(NOT source_revision_error STREQUAL "NOTFOUND")
    message(FATAL_ERROR "fixtures.json: llama.cpp revision is required")
endif()
string(JSON source_revision GET "${fixture_manifest}" files 0 revision)
string(LENGTH "${source_revision}" source_revision_length)
if(NOT source_revision_type STREQUAL "STRING" OR NOT source_revision_length EQUAL 40 OR
   NOT source_revision MATCHES "^[0-9a-f]+$")
    message(FATAL_ERROR "fixtures.json: llama.cpp revision must be 40 lowercase hexadecimal characters")
endif()
if(NOT source_url STREQUAL "https://github.com/ggml-org/llama.cpp/archive/${source_revision}.tar.gz")
    message(FATAL_ERROR "fixtures.json: llama.cpp revision does not match the archive URL")
endif()
# Upstream's Git lookup can find Kotoha's checkout when the archive has no .git.
set(LLAMA_BUILD_COMMIT "${source_revision}")
FetchContent_Declare(llama_cpp
    URL "${source_url}"
    URL_HASH "SHA256=${source_sha256}"
    DOWNLOAD_EXTRACT_TIMESTAMP FALSE)
# GGML's own Git lookup walks above its extracted source archive and can
# overwrite the pin that llama.cpp passes through LLAMA_BUILD_COMMIT.
# Disable that lookup so generated GGML metadata retains the verified archive pin.
set(GIT_EXE "")
FetchContent_MakeAvailable(llama_cpp)
if(HY_MT3_VOCAB)
    add_executable(hy-mt3-vocab hy_mt3_vocab.cpp)
    target_link_libraries(hy-mt3-vocab PRIVATE llama)
    return()
endif()
# Reuse the pinned API consumer; do not enable the other upstream examples.
add_subdirectory("${llama_cpp_SOURCE_DIR}/examples/simple"
                 "${llama_cpp_BINARY_DIR}/examples/simple")
if(ANDROID)
    # Android-only linker evidence; keep the map within the configured build root.
    target_link_options(llama-simple PRIVATE
        "-Wl,-Map,${CMAKE_BINARY_DIR}/llama-simple.map.pending")
endif()
