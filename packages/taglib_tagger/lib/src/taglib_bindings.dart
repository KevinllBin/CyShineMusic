import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:ffi/ffi.dart';

final class TaglibReadResultStruct extends ffi.Struct {
  external ffi.Pointer<Utf8> title;
  external ffi.Pointer<Utf8> artist;
  external ffi.Pointer<Utf8> album;
  external ffi.Pointer<Utf8> lyrics;
  external ffi.Pointer<ffi.Uint8> artworkData;

  @ffi.Int32()
  external int artworkLength;

  external ffi.Pointer<Utf8> error;
}

final class TaglibWriteRequestStruct extends ffi.Struct {
  external ffi.Pointer<Utf8> pathUtf8;
  external ffi.Pointer<Utf8> title;
  external ffi.Pointer<Utf8> artist;
  external ffi.Pointer<Utf8> album;
  external ffi.Pointer<Utf8> lyrics;
  external ffi.Pointer<ffi.Uint8> artworkData;

  @ffi.Int32()
  external int artworkLength;

  external ffi.Pointer<Utf8> artworkMimeType;
}

final class TaglibWriteResultStruct extends ffi.Struct {
  @ffi.Int32()
  external int lyricsLength;

  @ffi.Int32()
  external int artworkLength;

  external ffi.Pointer<Utf8> error;
}

typedef ReadTagsNative = ffi.Int32 Function(
  ffi.Pointer<Utf8> pathUtf8,
  ffi.Int32 includeLyrics,
  ffi.Int32 includeArtwork,
  ffi.Pointer<TaglibReadResultStruct> outResult,
);
typedef ReadTagsDart = int Function(
  ffi.Pointer<Utf8> pathUtf8,
  int includeLyrics,
  int includeArtwork,
  ffi.Pointer<TaglibReadResultStruct> outResult,
);

typedef FreeReadResultNative = ffi.Void Function(
  ffi.Pointer<TaglibReadResultStruct> result,
);
typedef FreeReadResultDart = void Function(
  ffi.Pointer<TaglibReadResultStruct> result,
);

typedef WriteTagsNative = ffi.Int32 Function(
  ffi.Pointer<TaglibWriteRequestStruct> request,
  ffi.Pointer<TaglibWriteResultStruct> outResult,
);
typedef WriteTagsDart = int Function(
  ffi.Pointer<TaglibWriteRequestStruct> request,
  ffi.Pointer<TaglibWriteResultStruct> outResult,
);

typedef FreeWriteResultNative = ffi.Void Function(
  ffi.Pointer<TaglibWriteResultStruct> result,
);
typedef FreeWriteResultDart = void Function(
  ffi.Pointer<TaglibWriteResultStruct> result,
);

class TaglibBindings {
  TaglibBindings(ffi.DynamicLibrary library)
      : readTags = library.lookupFunction<ReadTagsNative, ReadTagsDart>(
          'taglib_read_tags',
        ),
        freeReadResult =
            library.lookupFunction<FreeReadResultNative, FreeReadResultDart>(
          'taglib_free_read_result',
        ),
        writeTags = library.lookupFunction<WriteTagsNative, WriteTagsDart>(
          'taglib_write_tags',
        ),
        freeWriteResult = library
            .lookupFunction<FreeWriteResultNative, FreeWriteResultDart>(
          'taglib_free_write_result',
        );

  final ReadTagsDart readTags;
  final FreeReadResultDart freeReadResult;
  final WriteTagsDart writeTags;
  final FreeWriteResultDart freeWriteResult;

  static ffi.DynamicLibrary? _tryOpenLibrary() {
    try {
      if (Platform.isAndroid || Platform.isLinux) {
        return ffi.DynamicLibrary.open('libtaglib_tagger.so');
      }
      if (Platform.isWindows) {
        return ffi.DynamicLibrary.open('taglib_tagger.dll');
      }
      if (Platform.isIOS || Platform.isMacOS) {
        return ffi.DynamicLibrary.process();
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static bool _attempted = false;
  static TaglibBindings? _cached;

  static TaglibBindings? tryLoad() {
    if (_attempted) return _cached;
    _attempted = true;
    final lib = _tryOpenLibrary();
    if (lib == null) return null;
    try {
      return _cached = TaglibBindings(lib);
    } catch (_) {
      return null;
    }
  }
}
