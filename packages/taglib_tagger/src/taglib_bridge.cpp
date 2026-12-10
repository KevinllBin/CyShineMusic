#include "taglib_bridge.h"

#include <cstdlib>
#include <cstring>
#include <fstream>
#include <memory>
#include <string>

#if defined(_WIN32)
#define NOMINMAX
#include <windows.h>
#endif

#include <fileref.h>
#include <mp4file.h>
#include <tag.h>
#include <tbytevector.h>
#include <tpropertymap.h>
#include <tstring.h>
#include <tstringlist.h>
#include <tvariant.h>

namespace {

char* dupCString(const std::string& value) {
  if (value.empty()) return nullptr;
  char* copy = static_cast<char*>(std::malloc(value.size() + 1));
  if (!copy) return nullptr;
  std::memcpy(copy, value.data(), value.size());
  copy[value.size()] = '\0';
  return copy;
}

char* dupTagString(const TagLib::String& value) {
  if (value.isEmpty()) return nullptr;
  return dupCString(value.to8Bit(true));
}

#if defined(_WIN32)
std::wstring utf8ToWide(const char* utf8) {
  if (!utf8 || !*utf8) return std::wstring();
  int len = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, nullptr, 0);
  if (len <= 1) return std::wstring();
  std::wstring wide(static_cast<size_t>(len - 1), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8, -1, wide.data(), len);
  return wide;
}
#endif

bool hasMp4FtypHeader(const char* path_utf8) {
  unsigned char header[8] = {0};
#if defined(_WIN32)
  std::wstring wpath = utf8ToWide(path_utf8);
  std::ifstream in(wpath, std::ios::binary);
#else
  std::ifstream in(path_utf8, std::ios::binary);
#endif
  if (!in.is_open()) return false;
  in.read(reinterpret_cast<char*>(header), sizeof(header));
  if (in.gcount() < 8) return false;
  return header[4] == 'f' && header[5] == 't' && header[6] == 'y' && header[7] == 'p';
}

struct OpenedAudioFile {
  TagLib::FileRef ref;
  std::unique_ptr<TagLib::File> direct;

  TagLib::File* file() const {
    if (direct) return direct.get();
    return ref.file();
  }

  bool isValid() const {
    TagLib::File* f = file();
    return f != nullptr && f->isValid();
  }
};

OpenedAudioFile openAudioFile(const char* path_utf8) {
  OpenedAudioFile opened;
#if defined(_WIN32)
  std::wstring wpath = utf8ToWide(path_utf8);
  TagLib::FileName fileName(wpath.c_str());
#else
  TagLib::FileName fileName(path_utf8);
#endif
  opened.ref = TagLib::FileRef(fileName, false);
  if (!opened.ref.isNull() && opened.ref.file() && opened.ref.file()->isValid()) {
    return opened;
  }

  // Fallback for ISO BMFF containers with non-standard extensions such as .alac
  if (hasMp4FtypHeader(path_utf8)) {
    auto mp4 = std::make_unique<TagLib::MP4::File>(fileName, false);
    if (mp4->isValid()) {
      opened.direct = std::move(mp4);
      return opened;
    }
  }
  return opened;
}

TagLib::String extractLyrics(const TagLib::PropertyMap& props) {
  static const char* const kKeys[] = {"LYRICS", "UNSYNCEDLYRICS", "LYRIC"};
  for (const char* key : kKeys) {
    auto it = props.find(key);
    if (it != props.end() && !it->second.isEmpty()) {
      TagLib::String joined = it->second.toString("\n");
      if (!joined.isEmpty()) return joined;
    }
  }
  return TagLib::String();
}

TagLib::ByteVector extractFirstArtwork(const TagLib::File* file) {
  if (!file) return TagLib::ByteVector();
  const auto pictures = file->complexProperties("PICTURE");
  for (const auto& pic : pictures) {
    auto it = pic.find("data");
    if (it != pic.end()) {
      const TagLib::ByteVector data = it->second.toByteVector();
      if (!data.isEmpty()) return data;
    }
  }
  return TagLib::ByteVector();
}

}  // namespace

extern "C" {

int32_t taglib_read_tags(
    const char* path_utf8,
    int32_t include_lyrics,
    int32_t include_artwork,
    TaglibReadResult* out_result) {
  if (!out_result) return -1;
  std::memset(out_result, 0, sizeof(TaglibReadResult));
  if (!path_utf8 || !*path_utf8) {
    out_result->error = dupCString("path is empty");
    return -1;
  }

  try {
    OpenedAudioFile opened = openAudioFile(path_utf8);
    if (!opened.isValid()) {
      out_result->error = dupCString("unsupported or unreadable audio file");
      return -2;
    }

    TagLib::File* file = opened.file();
    TagLib::Tag* tag = file->tag();
    if (tag) {
      out_result->title = dupTagString(tag->title());
      out_result->artist = dupTagString(tag->artist());
      out_result->album = dupTagString(tag->album());
    }

    if (include_lyrics) {
      const TagLib::PropertyMap props = file->properties();
      out_result->lyrics = dupTagString(extractLyrics(props));
    }

    if (include_artwork) {
      const TagLib::ByteVector art = extractFirstArtwork(file);
      if (!art.isEmpty()) {
        uint8_t* buf = static_cast<uint8_t*>(std::malloc(art.size()));
        if (buf) {
          std::memcpy(buf, art.data(), art.size());
          out_result->artwork_data = buf;
          out_result->artwork_length = static_cast<int32_t>(art.size());
        }
      }
    }

    return 0;
  } catch (const std::exception& e) {
    out_result->error = dupCString(e.what());
    return -3;
  } catch (...) {
    out_result->error = dupCString("unknown native exception in taglib_read_tags");
    return -4;
  }
}

void taglib_free_read_result(TaglibReadResult* result) {
  if (!result) return;
  std::free(result->title);
  std::free(result->artist);
  std::free(result->album);
  std::free(result->lyrics);
  std::free(result->artwork_data);
  std::free(result->error);
  std::memset(result, 0, sizeof(TaglibReadResult));
}

int32_t taglib_write_tags(
    const TaglibWriteRequest* request,
    TaglibWriteResult* out_result) {
  if (!out_result) return -1;
  std::memset(out_result, 0, sizeof(TaglibWriteResult));
  if (!request || !request->path_utf8 || !*request->path_utf8) {
    out_result->error = dupCString("path is empty");
    return -1;
  }

  try {
    {
      OpenedAudioFile opened = openAudioFile(request->path_utf8);
      if (!opened.isValid()) {
        out_result->error = dupCString("unsupported or unreadable audio file");
        return -2;
      }

      TagLib::File* file = opened.file();
      TagLib::PropertyMap props = file->properties();

      if (request->title && *request->title) {
        props.replace("TITLE", TagLib::StringList(TagLib::String(request->title, TagLib::String::UTF8)));
      }
      if (request->artist && *request->artist) {
        props.replace("ARTIST", TagLib::StringList(TagLib::String(request->artist, TagLib::String::UTF8)));
      }
      if (request->album && *request->album) {
        props.replace("ALBUM", TagLib::StringList(TagLib::String(request->album, TagLib::String::UTF8)));
      }
      if (request->lyrics && *request->lyrics) {
        props.replace("LYRICS", TagLib::StringList(TagLib::String(request->lyrics, TagLib::String::UTF8)));
      }

      file->setProperties(props);

      if (request->artwork_data && request->artwork_length > 0) {
        const char* mime = (request->artwork_mime_type && *request->artwork_mime_type)
                               ? request->artwork_mime_type
                               : "image/jpeg";
        TagLib::VariantMap picture;
        picture["data"] = TagLib::ByteVector(
            reinterpret_cast<const char*>(request->artwork_data),
            static_cast<unsigned int>(request->artwork_length));
        picture["mimeType"] = TagLib::String(mime, TagLib::String::UTF8);
        picture["pictureType"] = TagLib::String("Front Cover");
        picture["description"] = TagLib::String();
        file->setComplexProperties("PICTURE", {picture});
      }

      if (!file->save()) {
        out_result->error = dupCString("taglib failed to save audio file");
        return -3;
      }
    }

    // Read back to verify written lyrics and artwork sizes.
    OpenedAudioFile verify = openAudioFile(request->path_utf8);
    if (verify.isValid()) {
      TagLib::File* file = verify.file();
      const TagLib::String lyrics = extractLyrics(file->properties());
      out_result->lyrics_length = static_cast<int32_t>(lyrics.size());
      const TagLib::ByteVector art = extractFirstArtwork(file);
      out_result->artwork_length = static_cast<int32_t>(art.size());
    }

    return 0;
  } catch (const std::exception& e) {
    out_result->error = dupCString(e.what());
    return -4;
  } catch (...) {
    out_result->error = dupCString("unknown native exception in taglib_write_tags");
    return -5;
  }
}

void taglib_free_write_result(TaglibWriteResult* result) {
  if (!result) return;
  std::free(result->error);
  std::memset(result, 0, sizeof(TaglibWriteResult));
}

}  // extern "C"
