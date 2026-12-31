import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    IOSFileAccess.shared.register(with: messenger)
    let fonts = FlutterMethodChannel(name: "cy_shine_music/ios_fonts", binaryMessenger: messenger)
    fonts.setMethodCallHandler { call, reply in
      guard call.method == "list" else { reply(FlutterMethodNotImplemented); return }
      reply(UIFont.familyNames.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
    }
    let icons = FlutterMethodChannel(name: "cy_shine_music/app_icon", binaryMessenger: messenger)
    icons.setMethodCallHandler { call, reply in
      let app = UIApplication.shared
      switch call.method {
      case "getCurrentIcon": reply(app.alternateIconName ?? "classic")
      case "setIcon":
        guard app.supportsAlternateIcons, let args = call.arguments as? [String: String],
              let name = args["icon"] else {
          reply(FlutterError(code: "unsupported", message: "设备无法更换图标", details: nil))
          return
        }
        app.setAlternateIconName(name == "classic" ? nil : name) { error in
          DispatchQueue.main.async {
            if let error = error {
              reply(FlutterError(code: "icon", message: error.localizedDescription, details: nil))
            } else {
              reply(app.alternateIconName ?? "classic")
            }
          }
        }
      default: reply(FlutterMethodNotImplemented)
      }
    }
  }
}
