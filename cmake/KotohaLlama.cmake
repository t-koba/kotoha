# The app consumer and standalone probe use one pinned, CPU-only llama.cpp
# source closure. The manifest is the sole source of the archive revision/hash.
macro(kotoha_add_pinned_llama fixture_manifest_path)
    if(NOT EXISTS "${fixture_manifest_path}")
        message(FATAL_ERROR "Missing llama.cpp fixture manifest: ${fixture_manifest_path}")
    endif()
    foreach(option IN ITEMS
        BUILD_SHARED_LIBS
        LLAMA_BUILD_COMMON LLAMA_BUILD_TESTS LLAMA_BUILD_TOOLS LLAMA_BUILD_EXAMPLES
        LLAMA_BUILD_SERVER LLAMA_BUILD_APP LLAMA_BUILD_UI LLAMA_BUILD_MTMD
        LLAMA_CONNECT LLAMA_OPENSSL LLAMA_SUBPROCESS LLAMA_USE_SYSTEM_GGML LLAMA_USE_PREBUILT_UI
        GGML_BUILD_TESTS GGML_BUILD_EXAMPLES
        GGML_BACKEND_DL GGML_NATIVE GGML_CPU_ALL_VARIANTS GGML_CCACHE
        GGML_BMI2 GGML_AVX_VNNI GGML_AVX512 GGML_AVX512_VBMI
        GGML_AVX512_VNNI GGML_AVX512_BF16 GGML_AMX_TILE GGML_AMX_INT8
        GGML_AMX_BF16
        GGML_OPENMP GGML_OPENMP_FETCH GGML_BLAS GGML_ACCELERATE GGML_METAL GGML_METAL_EMBED_LIBRARY
        GGML_LLAMAFILE GGML_CPU_HBM GGML_CPU_KLEIDIAI
        GGML_CUDA GGML_HIP GGML_VULKAN GGML_SYCL GGML_OPENCL
        GGML_CANN GGML_MUSA GGML_RPC GGML_ZDNN GGML_ZENDNN GGML_HEXAGON
        GGML_WEBGPU GGML_VIRTGPU GGML_VIRTGPU_BACKEND GGML_OPENVINO GGML_ET GGML_ET_SYSEMU)
        set(${option} OFF CACHE BOOL "Disabled for Kotoha's pinned CPU runtime" FORCE)
    endforeach()
    # Only the dedicated Linux x64 measurement build opts into this ISA.
    set(quality_simd OFF)
    if(CMAKE_SYSTEM_NAME STREQUAL "Linux" AND KOTOHA_QUALITY_AVX2)
        set(quality_simd ON)
    endif()
    foreach(option IN ITEMS GGML_SSE42 GGML_AVX GGML_AVX2 GGML_FMA GGML_F16C)
        set(${option} ${quality_simd} CACHE BOOL "Fixed AVX2 quality build" FORCE)
    endforeach()
    set(GGML_CPU ON CACHE BOOL "Selected Kotoha backend" FORCE)

    include(FetchContent)
    file(READ "${fixture_manifest_path}" fixture_manifest)
    string(JSON source_url GET "${fixture_manifest}" files 0 url)
    string(JSON source_sha256 GET "${fixture_manifest}" files 0 sha256)
    string(JSON source_revision_type ERROR_VARIABLE source_revision_error TYPE
        "${fixture_manifest}" files 0 revision)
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
    # GGML's lookup otherwise walks above the archive and overwrites the verified pin.
    set(GIT_EXE "")
    FetchContent_MakeAvailable(llama_cpp)
    FetchContent_GetProperties(llama_cpp SOURCE_DIR llama_cpp_SOURCE_DIR BINARY_DIR llama_cpp_BINARY_DIR)
    set(KOTOHA_LLAMA_SOURCE_DIR "${llama_cpp_SOURCE_DIR}")
    set(KOTOHA_LLAMA_BINARY_DIR "${llama_cpp_BINARY_DIR}")
endmacro()

# Android evidence and Linux quality builds consume the same native C API.
# Only the hardware transform file gets extra ISA flags; the runtime checks
# CPU support and a known-answer block before calling the transform.
function(kotoha_add_runtime target)
    set(root "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/..")
    set(runtime "${root}/android/app/src/main/cpp")
    if(ANDROID_ABI STREQUAL "arm64-v8a")
        set(transform "${runtime}/kotoha_sha256_arm.cpp")
        set(flags "-march=armv8-a+crypto")
    elseif(ANDROID_ABI STREQUAL "x86_64" OR
           (CMAKE_SYSTEM_NAME STREQUAL "Linux" AND CMAKE_SYSTEM_PROCESSOR MATCHES "^(AMD64|amd64|x86_64)$"))
        set(transform "${runtime}/kotoha_sha256_x86.cpp")
        set(flags "-msha;-msse4.1;-mssse3")
    else()
        message(FATAL_ERROR "Unsupported native runtime architecture")
    endif()
    set_source_files_properties("${transform}" PROPERTIES COMPILE_OPTIONS "${flags}")
    target_sources(${target} PRIVATE "${runtime}/kotoha_runtime.cpp" "${transform}")
    target_include_directories(${target} PRIVATE "${runtime}" "${root}/design/specs"
        "${KOTOHA_LLAMA_SOURCE_DIR}/vendor")
    target_link_libraries(${target} PRIVATE llama)
    target_compile_features(${target} PRIVATE cxx_std_17)
    target_compile_options(${target} PRIVATE -Wall -Wextra -Werror)
endfunction()
