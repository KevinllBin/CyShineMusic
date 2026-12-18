cmake_minimum_required(VERSION 3.16)
set(PROJECT_NAME "taglib_tagger")
project(${PROJECT_NAME} LANGUAGES CXX)

add_subdirectory("${CMAKE_CURRENT_SOURCE_DIR}/../src" "${CMAKE_CURRENT_BINARY_DIR}/taglib_tagger_src")

set(taglib_tagger_bundled_libraries
  $<TARGET_FILE:taglib_tagger>
  PARENT_SCOPE
)
