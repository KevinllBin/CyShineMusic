import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    IOSFileAccess.shared.open(connectionOptions.urlContexts)
  }

  override func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
    if contexts.contains(where: { $0.url.isFileURL }) {
      IOSFileAccess.shared.open(contexts)
    } else {
      super.scene(scene, openURLContexts: contexts)
    }
  }
}
