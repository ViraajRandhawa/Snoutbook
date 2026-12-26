import Flutter
import UIKit
import UserNotifications

/// iOS push without Firebase, for the Supabase build (ADR-0049 § 6): the
/// permission, the APNs device token and taps, on the `snoutbook/apns`
/// channel (lib/data/supabase/supabase_push_repository.dart). Berry sends to
/// the token straight through APNs (ai-service app/admin/supa/push.py).
///
/// Only `start` makes this the notification centre's delegate, and only the
/// Supabase build calls it, so the Firebase build's firebase_messaging is left
/// as it was.
///
/// Methods: `start`; `status` (notDetermined, denied, authorized, provisional,
/// or other for anything else iOS may say);
/// `request` (bool); `token` (hex string, or nil when the phone can't
/// register); `unregister`; `launchTap` (the data of the notification that
/// launched the app, once). Native calls `tap` with a tapped notification's data.
final class ApnsPlugin: NSObject, FlutterPlugin, FlutterSceneLifeCycleDelegate,
  UNUserNotificationCenterDelegate
{
  static let channelName = "snoutbook/apns"

  private let channel: FlutterMethodChannel

  /// The notification that launched the app, until Dart asks for it (`launchTap`).
  private var launchInfo: [AnyHashable: Any]?
  private var tokenWaiters: [FlutterResult] = []

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    super.init()
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
    let instance = ApnsPlugin(channel: channel)
    registrar.addMethodCallDelegate(instance, channel: channel)
    registrar.addApplicationDelegate(instance)
    registrar.addSceneDelegate(instance)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "start":
      UNUserNotificationCenter.current().delegate = self
      result(nil)
    case "status":
      UNUserNotificationCenter.current().getNotificationSettings { settings in
        let status = ApnsPlugin.statusName(settings.authorizationStatus)
        DispatchQueue.main.async { result(status) }
      }
    case "request":
      UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { granted, _ in
        DispatchQueue.main.async { result(granted) }
      }
    case "token":
      tokenWaiters.append(result)
      if tokenWaiters.count == 1 {
        UIApplication.shared.registerForRemoteNotifications()
      }
    case "unregister":
      UIApplication.shared.unregisterForRemoteNotifications()
      // A request iOS never answered (no network) must not hold up the next
      // one: only the first in line asks iOS.
      finishToken(nil)
      result(nil)
    case "launchTap":
      let info = launchInfo
      launchInfo = nil
      result(info.map { ApnsPlugin.data($0) })
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: the notification that launched the app

  /// The app runs in a scene, so iOS hands it over here: `didFinishLaunching` gets nothing,
  /// and nobody is the notification centre's delegate yet.
  func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions?
  ) -> Bool {
    if let response = connectionOptions?.notificationResponse,
      response.actionIdentifier == UNNotificationDefaultActionIdentifier
    {
      launchInfo = response.notification.request.content.userInfo
    }
    return false
  }

  // MARK: the device token (forwarded by FlutterAppDelegate to plugins)

  func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    finishToken(deviceToken.map { String(format: "%02x", $0) }.joined())
  }

  func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    finishToken(nil)
  }

  private func finishToken(_ token: String?) {
    let waiters = tokenWaiters
    tokenWaiters = []
    for waiter in waiters {
      waiter(token)
    }
  }

  // MARK: UNUserNotificationCenterDelegate

  /// While the app is open the notification still shows, as with firebase_messaging's
  /// foreground options (alert, badge, sound).
  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list, .badge, .sound])
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
      channel.invokeMethod("tap", arguments: ApnsPlugin.data(response.notification.request.content.userInfo))
    }
    completionHandler()
  }

  // MARK: helpers

  /// The push's own keys (`type`, `dogId`), without `aps`.
  private static func data(_ info: [AnyHashable: Any]) -> [String: String] {
    var out: [String: String] = [:]
    for (key, value) in info {
      if let name = key as? String, name != "aps", let text = value as? String {
        out[name] = text
      }
    }
    return out
  }

  private static func statusName(_ status: UNAuthorizationStatus) -> String {
    switch status {
    case .notDetermined: return "notDetermined"
    case .authorized: return "authorized"
    case .provisional: return "provisional"
    case .denied: return "denied"
    // Not a no: the app deletes this phone's row when it hears "denied".
    default: return "other"
    }
  }
}
