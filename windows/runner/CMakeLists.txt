cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

set(KOTOHA_IMAGE_TEXT_MAX_PIXELS "16000000" CACHE STRING
    "Maximum decoded pixels for one selected Windows OCR image")
if(NOT KOTOHA_IMAGE_TEXT_MAX_PIXELS MATCHES "^[1-9][0-9]*$" OR
   KOTOHA_IMAGE_TEXT_MAX_PIXELS GREATER 2147483647)
  message(FATAL_ERROR
    "KOTOHA_IMAGE_TEXT_MAX_PIXELS must be a positive 32-bit integer")
endif()

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_library(kotoha_image_text STATIC
  "image_text_language.cpp"
  "image_text_language.h"
  "image_text_recognition.cpp"
  "image_text_recognition.h"
)
# C++/WinRT uses standard coroutines in C++20; recent MSVC toolsets hard-error
# on its obsolete experimental coroutine headers.
target_compile_features(kotoha_image_text PRIVATE cxx_std_20)
target_compile_features(kotoha_image_text PUBLIC cxx_std_17)
target_compile_options(kotoha_image_text PRIVATE /W4 /WX /EHsc /wd"4100")
target_compile_definitions(kotoha_image_text PRIVATE NOMINMAX _HAS_EXCEPTIONS=1)
target_compile_definitions(kotoha_image_text PUBLIC
  "KOTOHA_IMAGE_TEXT_MAX_PIXELS=${KOTOHA_IMAGE_TEXT_MAX_PIXELS}"
)
target_link_libraries(kotoha_image_text PUBLIC windowsapp ole32)

add_executable(${BINARY_NAME} WIN32
  "flutter_window.cpp"
  "main.cpp"
  "text_import_channel.cpp"
  "text_import_channel.h"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")
target_link_libraries(${BINARY_NAME} PRIVATE kotoha_image_text)
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)

add_executable(kotoha_image_text_test EXCLUDE_FROM_ALL
  "image_text_recognition_test.cpp"
)
target_compile_features(kotoha_image_text_test PRIVATE cxx_std_20)
target_compile_options(kotoha_image_text_test PRIVATE /W4 /WX /EHsc /wd"4100")
target_compile_definitions(kotoha_image_text_test PRIVATE NOMINMAX _HAS_EXCEPTIONS=1)
target_link_libraries(kotoha_image_text_test PRIVATE kotoha_image_text gdi32 user32)
set_target_properties(kotoha_image_text_test PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/tests"
  RUNTIME_OUTPUT_DIRECTORY_DEBUG "${CMAKE_BINARY_DIR}/tests"
  RUNTIME_OUTPUT_DIRECTORY_RELEASE "${CMAKE_BINARY_DIR}/tests"
  RUNTIME_OUTPUT_DIRECTORY_PROFILE "${CMAKE_BINARY_DIR}/tests"
)
