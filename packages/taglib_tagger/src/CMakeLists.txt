cmake_minimum_required(VERSION 3.16)
project(taglib_tagger_library LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

# Build TagLib as a static library without tests, examples, or C bindings.
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(BUILD_TESTING OFF CACHE BOOL "" FORCE)
set(BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(BUILD_BINDINGS OFF CACHE BOOL "" FORCE)
set(utf8cpp_INCLUDE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/third_party/taglib/3rdparty/utfcpp/source" CACHE PATH "" FORCE)
if(ANDROID OR APPLE)
  set(WITH_ZLIB ON CACHE BOOL "" FORCE)
else()
  set(WITH_ZLIB OFF CACHE BOOL "" FORCE)
endif()

add_subdirectory(third_party/taglib "${CMAKE_CURRENT_BINARY_DIR}/taglib" EXCLUDE_FROM_ALL)

add_library(taglib_tagger SHARED
  taglib_bridge.cpp
)

target_compile_definitions(taglib_tagger PRIVATE TAGLIB_STATIC)
target_include_directories(taglib_tagger PRIVATE
  "${CMAKE_CURRENT_SOURCE_DIR}"
  "${CMAKE_CURRENT_SOURCE_DIR}/third_party/taglib"
  "${CMAKE_CURRENT_SOURCE_DIR}/third_party/taglib/taglib"
  "${CMAKE_CURRENT_SOURCE_DIR}/third_party/taglib/taglib/toolkit"
  "${CMAKE_CURRENT_SOURCE_DIR}/third_party/taglib/taglib/mp4"
  "${CMAKE_CURRENT_BINARY_DIR}/taglib"
)
target_link_libraries(taglib_tagger PRIVATE tag)

set_target_properties(taglib_tagger PROPERTIES
  PUBLIC_HEADER taglib_bridge.h
  OUTPUT_NAME "taglib_tagger"
)

if(ANDROID)
  # Only the C bridge is used by Dart. Keep TagLib and libc++ symbols local
  # so the linker can discard unused code from both static archives.
  set_target_properties(taglib_tagger PROPERTIES
    CXX_VISIBILITY_PRESET hidden
    VISIBILITY_INLINES_HIDDEN ON
  )
  target_link_options(taglib_tagger PRIVATE
    "-Wl,--exclude-libs,ALL"
    "-Wl,-z,max-page-size=16384"
  )
endif()
