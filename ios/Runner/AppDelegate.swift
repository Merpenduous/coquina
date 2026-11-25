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
    // Phase 7: the app's own channels (diagnostics, screen, battery, notifications, intake), the iOS halves of the
    // Android ones. Registered as an in-app plugin so it gets scene URL events like any plugin.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CoquinaNative") {
      CoquinaNative.register(with: registrar)
    }
  }
}
