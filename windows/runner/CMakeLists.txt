cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "desktop_lyrics_renderer.cpp"
  "desktop_lyrics_toolbar.cpp"
  "desktop_lyrics_window.cpp"
  "flutter_window.cpp"
  "main.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "windows_shell_integration.cpp"
  "windows_smtc.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Override Flutter's pubspec version when windows/version.txt is present so
# Windows releases maintain an independent version without touching pubspec.yaml.
set(WINDOWS_VERSION_FILE "${CMAKE_CURRENT_SOURCE_DIR}/../version.txt")
if(EXISTS "${WINDOWS_VERSION_FILE}")
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${WINDOWS_VERSION_FILE}")
  file(READ "${WINDOWS_VERSION_FILE}" WINDOWS_VERSION_RAW)
  string(STRIP "${WINDOWS_VERSION_RAW}" WINDOWS_VERSION_RAW)
  if(WINDOWS_VERSION_RAW MATCHES "^([0-9]+)\\.([0-9]+)\\.([0-9]+)\\+([0-9]+)$")
    set(FLUTTER_VERSION "${CMAKE_MATCH_1}.${CMAKE_MATCH_2}.${CMAKE_MATCH_3}+${CMAKE_MATCH_4}")
    set(FLUTTER_VERSION_MAJOR "${CMAKE_MATCH_1}")
    set(FLUTTER_VERSION_MINOR "${CMAKE_MATCH_2}")
    set(FLUTTER_VERSION_PATCH "${CMAKE_MATCH_3}")
    set(FLUTTER_VERSION_BUILD "${CMAKE_MATCH_4}")
  else()
    message(FATAL_ERROR "Invalid Windows version in ${WINDOWS_VERSION_FILE}: '${WINDOWS_VERSION_RAW}'. Expected MAJOR.MINOR.PATCH+BUILD.")
  endif()
endif()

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
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib" "dwrite.lib" "d2d1.lib" "runtimeobject.lib")
# Reserve an 8 MiB default thread stack (matching Linux/macOS/Android) so
# QuickJS can safely run obfuscated music source scripts with a 4 MiB JS stack.
target_link_options(${BINARY_NAME} PRIVATE "/STACK:8388608")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
