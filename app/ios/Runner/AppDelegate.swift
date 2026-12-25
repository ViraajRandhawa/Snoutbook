import Flutter
import UIKit
import app_links

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // A notification that launched the app (Supabase build, ApnsPlugin.swift).
    if let info = launchOptions?[.remoteNotification] as? [AnyHashable: Any] {
      ApnsPlugin.launchInfo = info
    }
    // Our own links (sign-in, confirmation, password) stop at app_links, which has the
    // app read them. Passed on, they reach firebase_auth, which stops the app when
    // Firebase isn't started, and release builds never start it (open_link_test.dart).
    AppLinks.shared.urlHandledCallBack = { $0.scheme == "com.snoutbook.app" }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // The on-device dog check (ADR-0025, DogVision.swift).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DogVisionPlugin") {
      DogVisionPlugin.register(with: registrar)
    }
    // Notification haptics (success / warning / error), Haptics.swift.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HapticsPlugin") {
      HapticsPlugin.register(with: registrar)
    }
    // APNs without Firebase, used only by the Supabase build (ApnsPlugin.swift).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ApnsPlugin") {
      ApnsPlugin.register(with: registrar)
    }
  }
}
