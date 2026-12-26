import Flutter
import UIKit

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
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    // Before every other plugin: they get a notification in this order.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "FirstForNotifications") {
      FirstForNotifications.register(with: registrar)
    }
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
    // After every other plugin: they get a link in this order.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "LastForLinks") {
      LastForLinks.register(with: registrar)
    }
  }
}

/// The last to get a link the app is opened with. What app_links and google_sign_in leave,
/// Flutter hands to the plugins of the old kind, and one of them, firebase_auth, stops the
/// app when Firebase isn't started. Release builds never start it, so there a link ends
/// here (integration_test/open_link_test.dart). Goes when firebase_auth goes.
final class LastForLinks: NSObject, FlutterPlugin, FlutterSceneLifeCycleDelegate {
  // Flutter doesn't keep its scene delegates alive.
  private static let shared = LastForLinks()

  static func register(with registrar: FlutterPluginRegistrar) {
    registrar.addSceneDelegate(shared)
  }

  func scene(_ scene: UIScene, openURLContexts urlContexts: Set<UIOpenURLContext>) -> Bool {
    return !firebaseStarted()
  }
}

/// The first to get a notification that iOS hands to the plugins: it does that until
/// ApnsPlugin's `start` listens. firebase_auth stops the app for one of those too when
/// Firebase isn't started, so there it ends here: not shown, as iOS shows an open app's
/// notifications only to who listens (integration_test/open_push_test.dart). Goes when
/// firebase_auth goes.
final class FirstForNotifications: NSObject, FlutterPlugin {
  // Flutter doesn't keep its application delegates alive.
  private static let shared = FirstForNotifications()

  static func register(with registrar: FlutterPluginRegistrar) {
    registrar.addApplicationDelegate(shared)
  }

  func application(
    _ application: UIApplication,
    didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) -> Bool {
    if firebaseStarted() { return false }
    NSLog("Notification before the app listens")
    completionHandler(.noData)
    return true
  }
}

/// Asked by name: Runner itself doesn't link Firebase.
private func firebaseStarted() -> Bool {
  let app = NSClassFromString("FIRApp") as? NSObject.Type
  return app?.perform(NSSelectorFromString("defaultApp"))?.takeUnretainedValue() != nil
}
