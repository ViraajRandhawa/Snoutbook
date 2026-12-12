import Flutter
import UIKit

/// Notification haptics for lib/core/motion/haptics.dart (round 8 spec §4).
///
/// Flutter's HapticFeedback covers selection and impacts only; success, warning
/// and error need UINotificationFeedbackGenerator. One method, `notify`, whose
/// argument is "success", "warning" or "error".
final class HapticsPlugin: NSObject, FlutterPlugin {
  static let channelName = "snoutbook/haptics"

  private let generator = UINotificationFeedbackGenerator()

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(HapticsPlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "notify" else {
      result(FlutterMethodNotImplemented)
      return
    }
    let type: UINotificationFeedbackGenerator.FeedbackType
    switch call.arguments as? String {
    case "success": type = .success
    case "warning": type = .warning
    case "error": type = .error
    default:
      result(FlutterError(code: "bad-args", message: "notify takes success, warning or error", details: nil))
      return
    }
    generator.prepare()
    generator.notificationOccurred(type)
    result(nil)
  }
}
