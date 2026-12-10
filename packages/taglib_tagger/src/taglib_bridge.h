#ifndef TAGLIB_BRIDGE_H
#define TAGLIB_BRIDGE_H

#include <stdint.h>

#if defined(_WIN32)
  #define TAGLIB_BRIDGE_EXPORT __declspec(dllexport)
#elif defined(__GNUC__) || defined(__clang__)
  #define TAGLIB_BRIDGE_EXPORT __attribute__((visibility("default"))) __attribute__((used))
#else
  #define TAGLIB_BRIDGE_EXPORT
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
  char* title;
  char* artist;
  char* album;
  char* lyrics;
  uint8_t* artwork_data;
  int32_t artwork_length;
  char* error;
} TaglibReadResult;

typedef struct {
  const char* path_utf8;
  const char* title;
  const char* artist;
  const char* album;
  const char* lyrics;
  const uint8_t* artwork_data;
  int32_t artwork_length;
  const char* artwork_mime_type;
} TaglibWriteRequest;

typedef struct {
  int32_t lyrics_length;
  int32_t artwork_length;
  char* error;
} TaglibWriteResult;

TAGLIB_BRIDGE_EXPORT int32_t taglib_read_tags(
    const char* path_utf8,
    int32_t include_lyrics,
    int32_t include_artwork,
    TaglibReadResult* out_result);

TAGLIB_BRIDGE_EXPORT void taglib_free_read_result(TaglibReadResult* result);

TAGLIB_BRIDGE_EXPORT int32_t taglib_write_tags(
    const TaglibWriteRequest* request,
    TaglibWriteResult* out_result);

TAGLIB_BRIDGE_EXPORT void taglib_free_write_result(TaglibWriteResult* result);

#ifdef __cplusplus
}
#endif

#endif  // TAGLIB_BRIDGE_H
