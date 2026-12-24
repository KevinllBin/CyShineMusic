import 'dart:ffi' as ffi;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'src/taglib_bindings.dart';

class TaglibReadData {
  const TaglibReadData({
    this.title,
    this.artist,
    this.album,
    this.lyrics,
    this.artworkBytes,
  });

  final String? title;
  final String? artist;
  final String? album;
  final String? lyrics;
  final Uint8List? artworkBytes;

  bool get isEmpty =>
      (title == null || title!.trim().isEmpty) &&
      (artist == null || artist!.trim().isEmpty) &&
      (album == null || album!.trim().isEmpty) &&
      (lyrics == null || lyrics!.trim().isEmpty) &&
      (artworkBytes == null || artworkBytes!.isEmpty);
}

class TaglibWriteData {
  const TaglibWriteData({
    required this.lyricsLength,
    required this.artworkLength,
  });

  final int lyricsLength;
  final int artworkLength;
}

class TaglibTagger {
  const TaglibTagger._();

  static bool? _isolateAvailable;

  static bool get isAvailable => TaglibBindings.tryLoad() != null;

  static Future<TaglibReadData?> read(
    String path, {
    bool includeLyrics = true,
    bool includeArtwork = true,
  }) async {
    if (_isolateAvailable == false) return null;
    final result = await Isolate.run(
      () => _readSync(
        path,
        includeLyrics: includeLyrics,
        includeArtwork: includeArtwork,
      ),
    );
    _isolateAvailable = result.available;
    return result.data;
  }

  static Future<TaglibWriteData> write(
    String path, {
    String? title,
    String? artist,
    String? album,
    String? lyrics,
    Uint8List? artworkBytes,
    String? artworkMimeType,
  }) {
    return Isolate.run(
      () => _writeSync(
        path,
        title: title,
        artist: artist,
        album: album,
        lyrics: lyrics,
        artworkBytes: artworkBytes,
        artworkMimeType: artworkMimeType,
      ),
    );
  }

  static ({bool available, TaglibReadData? data}) _readSync(
    String path, {
    required bool includeLyrics,
    required bool includeArtwork,
  }) {
    final bindings = TaglibBindings.tryLoad();
    if (bindings == null) return (available: false, data: null);

    final pathPtr = path.toNativeUtf8();
    final resultPtr = calloc<TaglibReadResultStruct>();
    try {
      final rc = bindings.readTags(
        pathPtr,
        includeLyrics ? 1 : 0,
        includeArtwork ? 1 : 0,
        resultPtr,
      );
      if (rc != 0) {
        return (available: true, data: null);
      }

      final ref = resultPtr.ref;
      Uint8List? artwork;
      if (includeArtwork &&
          ref.artworkData != ffi.nullptr &&
          ref.artworkLength > 0) {
        artwork = Uint8List.fromList(
          ref.artworkData.asTypedList(ref.artworkLength),
        );
      }

      return (
        available: true,
        data: TaglibReadData(
          title: _readNullableString(ref.title),
          artist: _readNullableString(ref.artist),
          album: _readNullableString(ref.album),
          lyrics: includeLyrics ? _readNullableString(ref.lyrics) : null,
          artworkBytes: artwork,
        ),
      );
    } finally {
      bindings.freeReadResult(resultPtr);
      calloc.free(resultPtr);
      calloc.free(pathPtr);
    }
  }

  static TaglibWriteData _writeSync(
    String path, {
    String? title,
    String? artist,
    String? album,
    String? lyrics,
    Uint8List? artworkBytes,
    String? artworkMimeType,
  }) {
    final bindings = TaglibBindings.tryLoad();
    if (bindings == null) {
      throw StateError('taglib native library is not available');
    }

    final pathPtr = path.toNativeUtf8();
    final titlePtr = _toNullableNativeUtf8(title);
    final artistPtr = _toNullableNativeUtf8(artist);
    final albumPtr = _toNullableNativeUtf8(album);
    final lyricsPtr = _toNullableNativeUtf8(lyrics);
    final mimePtr = _toNullableNativeUtf8(artworkMimeType);
    ffi.Pointer<ffi.Uint8> artPtr = ffi.nullptr;
    if (artworkBytes != null && artworkBytes.isNotEmpty) {
      artPtr = calloc<ffi.Uint8>(artworkBytes.length);
      artPtr.asTypedList(artworkBytes.length).setAll(0, artworkBytes);
    }

    final reqPtr = calloc<TaglibWriteRequestStruct>();
    final resPtr = calloc<TaglibWriteResultStruct>();
    try {
      reqPtr.ref
        ..pathUtf8 = pathPtr
        ..title = titlePtr
        ..artist = artistPtr
        ..album = albumPtr
        ..lyrics = lyricsPtr
        ..artworkData = artPtr
        ..artworkLength = artworkBytes?.length ?? 0
        ..artworkMimeType = mimePtr;

      final rc = bindings.writeTags(reqPtr, resPtr);
      if (rc != 0) {
        final err = _readNullableString(resPtr.ref.error) ?? 'code=$rc';
        throw StateError('taglib write failed: $err');
      }

      return TaglibWriteData(
        lyricsLength: resPtr.ref.lyricsLength,
        artworkLength: resPtr.ref.artworkLength,
      );
    } finally {
      bindings.freeWriteResult(resPtr);
      calloc.free(resPtr);
      calloc.free(reqPtr);
      if (artPtr != ffi.nullptr) calloc.free(artPtr);
      if (mimePtr != ffi.nullptr) calloc.free(mimePtr);
      if (lyricsPtr != ffi.nullptr) calloc.free(lyricsPtr);
      if (albumPtr != ffi.nullptr) calloc.free(albumPtr);
      if (artistPtr != ffi.nullptr) calloc.free(artistPtr);
      if (titlePtr != ffi.nullptr) calloc.free(titlePtr);
      calloc.free(pathPtr);
    }
  }

  static String? _readNullableString(ffi.Pointer<Utf8> ptr) {
    if (ptr == ffi.nullptr) return null;
    final value = ptr.toDartString().trim();
    return value.isEmpty ? null : value;
  }

  static ffi.Pointer<Utf8> _toNullableNativeUtf8(String? value) {
    if (value == null || value.isEmpty) return ffi.nullptr;
    return value.toNativeUtf8();
  }
}
