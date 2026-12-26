import CoreLocation
import Flutter
import MapKit

/// What Apple calls a point, for lib/features/map/data/place_namer.dart.
///
/// The geocoding package leaves out `areasOfInterest`, and that is where the words people
/// use are: at Mandi House station Apple's district is "Connaught Place", 1.5 km away, and
/// its area of interest is "Mandi House". One method, `placeParts`, with `lat` and `lon`.
/// It answers with the parts Apple has, the names of the stops and the sights around the
/// point, nearest first, or nil when Apple has nothing there. Which of them become words is
/// decided in Dart; the whole address, with its house number, goes no further than that.
final class PlacesPlugin: NSObject, FlutterPlugin {
  static let channelName = "snoutbook/places"

  /// How far a station may be to give its name to a place.
  static let stopMetres = 300.0

  /// Asked for in a wider circle than counts: within 300 m of the west side of Mandi House,
  /// Apple named four bus stops and left out the station 180 m away.
  static let askStopMetres = 500.0
  static let sightMetres = 250.0

  /// How long the stops and sights may keep the address waiting. The first question after the
  /// app starts took Apple 3 s.
  static let nearbySeconds = 4.0


  /// What people know a place by. Apple files more of them since iOS 18.
  static var sights: [MKPointOfInterestCategory] {
    let always: [MKPointOfInterestCategory] = [
      .beach, .museum, .university, .stadium, .zoo, .nationalPark,
    ]
    if #available(iOS 18.0, *) {
      return always + [.landmark, .nationalMonument, .castle, .fortress]
    }
    return always
  }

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
    let here = CLLocation(latitude: lat, longitude: lon)
    let all = DispatchGroup()
    var parts: [String: Any]?
    var failure: FlutterError?
    var stops: [String] = []
    var sights: [String] = []

    // One geocoder per question: each takes one at a time, and Add dog can ask two at once.
    let geocoder = CLGeocoder()
    all.enter()
    // In English on every phone: everybody reads the words this phone saves.
    geocoder.reverseGeocodeLocation(here, preferredLocale: Locale(identifier: "en_IN")) {
      marks, error in
      defer { all.leave() }
      guard let mark = marks?.first else {
        let code = (error as NSError?)?.code
        if let code, code != CLError.geocodeFoundNoResult.rawValue {
          failure = FlutterError(code: "lookup-failed", message: nil, details: code)
        }
        return
      }
      parts = Self.parts(of: mark)
    }

    all.enter()
    Self.names(
      of: [.publicTransport], within: Self.stopMetres, asking: Self.askStopMetres, of: here
    ) {
      stops = $0
      all.leave()
    }
    all.enter()
    Self.names(
      of: Self.sights, within: Self.sightMetres, asking: Self.sightMetres, of: here
    ) {
      sights = $0
      all.leave()
    }

    all.notify(queue: .main) {
      _ = geocoder  // kept until it has answered
      if let failure {
        result(failure)
        return
      }
      parts?["stops"] = stops
      parts?["sights"] = sights
      result(parts)
    }
  }

  /// The names Apple has for things of these kinds, nearest first; none when it can't be
  /// asked or takes too long: the place then goes without them.
  static func names(
    of kinds: [MKPointOfInterestCategory], within metres: Double, asking radius: Double,
    of here: CLLocation, then done: @escaping ([String]) -> Void
  ) {
    let request = MKLocalPointsOfInterestRequest(center: here.coordinate, radius: radius)
    request.pointOfInterestFilter = MKPointOfInterestFilter(including: kinds)
    let search = MKLocalSearch(request: request)
    // Both ways end on the main thread, and only the first one counts.
    var waiting = true
    DispatchQueue.main.asyncAfter(deadline: .now() + nearbySeconds) {
      guard waiting else { return }
      waiting = false
      search.cancel()
      done([])
    }
    search.start { answer, _ in
      guard waiting else { return }
      waiting = false
      let near = (answer?.mapItems ?? []).compactMap { item -> (String, Double)? in
        guard let name = item.name, let at = item.placemark.location else { return nil }
        return (name, at.distance(from: here))
      }
      done(near.filter { $0.1 <= metres }.sorted { $0.1 < $1.1 }.map { $0.0 })
    }
  }

  static func parts(of mark: CLPlacemark) -> [String: Any] {
    var parts: [String: Any] = ["landmarks": mark.areasOfInterest ?? []]
    parts["address"] = MKPlacemark(placemark: mark).title
    parts["street"] = mark.thoroughfare
    parts["subLocality"] = mark.subLocality
    parts["locality"] = mark.locality
    parts["subAdministrativeArea"] = mark.subAdministrativeArea
    parts["administrativeArea"] = mark.administrativeArea
    return parts
  }
}
