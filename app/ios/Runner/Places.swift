import CoreLocation
import Flutter

/// What Apple calls a point, for lib/features/map/data/place_namer.dart.
///
/// The geocoding package leaves out `areasOfInterest`, and that is where the words people
/// use are: at Mandi House station Apple's district is "Connaught Place", 1.5 km away, and
/// its area of interest is "Mandi House". One method, `placeParts`, with `lat` and `lon`.
/// It answers with the parts Apple has, or nil when it has none. The house number is never
/// passed on.
final class PlacesPlugin: NSObject, FlutterPlugin {
  static let channelName = "snoutbook/places"

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(PlacesPlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "placeParts" else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard let args = call.arguments as? [String: Any],
      let lat = args["lat"] as? Double, let lon = args["lon"] as? Double
    else {
      result(FlutterError(code: "bad-args", message: "placeParts takes lat and lon", details: nil))
      return
    }
    // One geocoder per question: each takes one at a time, and Add dog can ask two at once.
    let geocoder = CLGeocoder()
    // In English on every phone: everybody reads the words this phone saves.
    geocoder.reverseGeocodeLocation(
      CLLocation(latitude: lat, longitude: lon), preferredLocale: Locale(identifier: "en_IN")
    ) { marks, error in
      guard let mark = marks?.first else {
        let code = (error as NSError?)?.code
        if code == CLError.geocodeFoundNoResult.rawValue || error == nil {
          result(nil)
        } else {
          result(FlutterError(code: "lookup-failed", message: nil, details: code))
        }
        return
      }
      var parts: [String: Any] = ["landmarks": mark.areasOfInterest ?? []]
      parts["street"] = mark.thoroughfare
      parts["subLocality"] = mark.subLocality
      parts["locality"] = mark.locality
      parts["subAdministrativeArea"] = mark.subAdministrativeArea
      parts["administrativeArea"] = mark.administrativeArea
      result(parts)
    }
  }
}
