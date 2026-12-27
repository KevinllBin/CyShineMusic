import Flutter
import UIKit
import UniformTypeIdentifiers

/// Access to user-selected folders lasts for the process. An ordinary picker
/// path alone won't grant the next launch permission to open the same files.
final class IOSFileAccess: NSObject, UIDocumentPickerDelegate {
  static let shared = IOSFileAccess()
  private let files = FileManager.default
  private let io = DispatchQueue(label: "com.cyshine.music.files", qos: .userInitiated)
  private let bookmarkKey = "CyShineMusic.folders"
  private var scopes: [String: URL] = [:]
  private var audioChannel: FlutterMethodChannel?
  private var pickerReply: FlutterResult?
  private var pickingFolder = false
  private var pending: [Result<String, Error>] = []
  private var opening = 0
  private let extensions = [
    "mp3", "flac", "alac", "m4a", "m4b", "mp4", "aac", "ogg", "opus",
    "wav", "aif", "aiff", "ape", "wv", "dsf",
  ]
  private var documents: URL {
    files.urls(for: .documentDirectory, in: .userDomainMask)[0]
  }
  private var music: URL { documents.appendingPathComponent("Music", isDirectory: true) }

  func register(with messenger: FlutterBinaryMessenger) {
    let storage = FlutterMethodChannel(name: "cy_shine_music/ios_files", binaryMessenger: messenger)
    storage.setMethodCallHandler { [self] call, reply in
      switch call.method {
      case "restore":
        io.async {
          let paths = self.restoreFolders()
          DispatchQueue.main.async { reply(paths) }
        }
      case "pickDirectory", "importAudio":
        presentPicker(folder: call.method == "pickDirectory", initial: call.arguments as? String,
                      reply: reply)
      default: reply(FlutterMethodNotImplemented)
      }
    }
    audioChannel = FlutterMethodChannel(name: "cy_shine_music/audio_intent", binaryMessenger: messenger)
    audioChannel?.setMethodCallHandler { [self] call, reply in
      switch call.method {
      case "hasPendingAudio": reply(!pending.isEmpty || opening > 0)
      case "takePendingAudio":
        guard !pending.isEmpty else { reply(nil); return }
        switch pending.removeFirst() {
        case .success(let path): reply(path)
        case .failure(let error):
          reply(FlutterError(code: "open", message: error.localizedDescription, details: nil))
        }
      default: reply(FlutterMethodNotImplemented)
      }
    }
  }

  private func restoreFolders() -> [String: String] {
    var paths: [String: String] = [:]
    var bookmarks = UserDefaults.standard.dictionary(forKey: bookmarkKey) as? [String: Data] ?? [:]
    for (path, data) in bookmarks {
      var stale = false
      guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil,
                               bookmarkDataIsStale: &stale), access(url) else { continue }
      paths[path] = url.path
      if stale || path != url.path, let refreshed = try? url.bookmarkData(options: .minimalBookmark) {
        bookmarks[path] = refreshed
        bookmarks[url.path] = refreshed
      }
    }
    UserDefaults.standard.set(bookmarks, forKey: bookmarkKey)
    return paths
  }

  private func access(_ url: URL) -> Bool {
    if scopes[url.path] != nil { return true }
    guard url.startAccessingSecurityScopedResource() else { return false }
    scopes[url.path] = url
    return true
  }

  private func remember(_ url: URL) throws -> String {
    let location = url.standardizedFileURL.path
    let root = documents.standardizedFileURL.path
    if location == root || location.hasPrefix(root + "/") { return location }
    guard access(url) else { throw CocoaError(.fileReadNoPermission) }
    let data = try url.bookmarkData(options: .minimalBookmark)
    var bookmarks = UserDefaults.standard.dictionary(forKey: bookmarkKey) as? [String: Data] ?? [:]
    bookmarks[url.path] = data
    UserDefaults.standard.set(bookmarks, forKey: bookmarkKey)
    return url.path
  }

  private func presentPicker(folder: Bool, initial: String?, reply: @escaping FlutterResult) {
    guard pickerReply == nil,
          let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
          var presenter = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
      reply(FlutterError(code: "busy", message: "请稍后再打开文件选择器", details: nil))
      return
    }
    while let next = presenter.presentedViewController { presenter = next }
    let types: [UTType] = folder ? [.folder] :
      [.audio] + extensions.compactMap { UTType(filenameExtension: $0) }
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: false)
    picker.allowsMultipleSelection = !folder
    picker.delegate = self
    if let initial = initial { picker.directoryURL = URL(fileURLWithPath: initial, isDirectory: true) }
    pickerReply = reply
    pickingFolder = folder
    presenter.present(picker, animated: true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    pickerReply?(nil)
    pickerReply = nil
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let reply = pickerReply else { return }
    pickerReply = nil
    guard let first = urls.first else { reply(nil); return }
    let folder = pickingFolder
    io.async { [self] in
      if folder {
        do {
          let path = try remember(first)
          DispatchQueue.main.async { reply(path) }
        } catch {
          DispatchQueue.main.async {
            reply(FlutterError(code: "folder", message: "无法保留文件夹授权，请选择其他位置", details: nil))
          }
        }
      } else {
        let paths = urls.compactMap { try? importFile($0) }
        DispatchQueue.main.async { reply(["paths": paths, "failed": urls.count - paths.count]) }
      }
    }
  }

  func open(_ contexts: Set<UIOpenURLContext>) {
    for context in contexts where context.url.isFileURL {
      let url = context.url
      opening += 1
      io.async { [self] in
        let result = Result { try importFile(url) }
        DispatchQueue.main.async { [self] in
          opening -= 1
          pending.append(result)
          audioChannel?.invokeMethod("audioAvailable", arguments: nil)
        }
      }
    }
  }

  // Copy individual selections into a durable location. Coordinate provider
  // reads (including iCloud downloads) off the main thread and never overwrite.
  private func importFile(_ url: URL) throws -> String {
    guard extensions.contains(url.pathExtension.lowercased()) else {
      throw CocoaError(.fileReadUnsupportedScheme)
    }
    let granted = url.startAccessingSecurityScopedResource()
    defer { if granted { url.stopAccessingSecurityScopedResource() } }
    try files.createDirectory(at: music, withIntermediateDirectories: true)
    let sourcePath = url.standardizedFileURL.path
    if sourcePath.hasPrefix(music.standardizedFileURL.path + "/") { return sourcePath }

    var destination = music.appendingPathComponent(url.lastPathComponent)
    var coordinationError: NSError?
    var copyError: Error?
    NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { source in
      do {
        var counter = 1
        while files.fileExists(atPath: destination.path) {
          if files.contentsEqual(atPath: source.path, andPath: destination.path) { return }
          counter += 1
          destination = music.appendingPathComponent(
            "\(url.deletingPathExtension().lastPathComponent) (\(counter)).\(url.pathExtension)")
        }
        try files.copyItem(at: source, to: destination)
      } catch { copyError = error }
    }
    if let error = coordinationError { throw error }
    if let error = copyError { throw error }
    return destination.path
  }

  deinit {
    for url in scopes.values { url.stopAccessingSecurityScopedResource() }
  }
}
