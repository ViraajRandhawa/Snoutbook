import CoreLocation
import Flutter
import MapKit

/// What Apple calls a point (`placeParts`), for lib/features/map/data/place_namer.dart, and
/// where a place somebody types is (`findPlaces`), for place_search.dart beside it.
///
/// The geocoding package leaves out `areasOfInterest`, and that is where the words people
/// use are: at Mandi House station Apple's district is "Connaught Place", 1.5 km away, and
/// its area of interest is "Mandi House". `placeParts` takes `lat` and `lon`.
/// It answers with the parts Apple has, the names of the stops and the sights around the
/// point, nearest first, or nil when Apple has nothing there. Which of them become words is
/// decided in Dart; the whole address, with its house number, goes no further than that.
final class PlacesPlugin: NSObject, FlutterPlugin {
  static let channelName = "snoutbook/places"

  /// How far a station may be to give its name to a place.
  static let stopMetres = 300.0
  static let sightMetres = 250.0

  /// How long the stops and sights may keep the address waiting.
  static let nearbySeconds = 2.0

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
    if call.method == "findPlaces" {
      findPlaces(call.arguments as? [String: Any] ?? [:], result: result)
      return
    }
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
    Self.names(of: [.publicTransport], within: Self.stopMetres, of: here) {
      stops = $0
      all.leave()
    }
    all.enter()
    Self.names(of: Self.sights, within: Self.sightMetres, of: here) {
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

  /// Places called like `text`, best first. They are Apple's suggestions for somebody typing
  /// it around `lat` and `lon` (`metres` across; anywhere without them), each looked up for
  /// where it is. The geocoder made for addresses answers "Mandi House" with a street in
  /// another state, and gives one hit where there are several. A suggestion that can't be
  /// looked up is left out; "lookup-failed" when nothing could be asked at all.
  private func findPlaces(_ args: [String: Any], result: @escaping FlutterResult) {
    guard let text = args["text"] as? String, !text.isEmpty else {
      result(FlutterError(code: "bad-args", message: "findPlaces takes text", details: nil))
      return
    }
    var region: MKCoordinateRegion?
    if let lat = args["lat"] as? Double, let lon = args["lon"] as? Double,
      let metres = args["metres"] as? Double
    {
      region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: lat, longitude: lon),
        latitudinalMeters: metres, longitudinalMeters: metres)
    }
    Suggestions.ask(text, around: region) { suggestions, error in
      var found: [Int: [String: Any]] = [:]
      var failure = error
      let all = DispatchGroup()
      let most = args["most"] as? Int ?? 6
      for (n, suggestion) in suggestions.prefix(most).enumerated() {
        all.enter()
        let request = MKLocalSearch.Request(completion: suggestion)
        Self.look(MKLocalSearch(request: request), seconds: Self.lookSeconds) { items, error in
          defer { all.leave() }
          guard let item = items.first, let at = item.placemark.location else {
            failure = failure ?? error
            return
          }
          var place = Self.parts(of: item.placemark)
          place["name"] = item.name ?? suggestion.title
          place["number"] = item.placemark.subThoroughfare
          place["lat"] = at.coordinate.latitude
          place["lon"] = at.coordinate.longitude
          found[n] = place
        }
      }
      all.notify(queue: .main) {
        if found.isEmpty, let failure {
          let code = (failure as NSError).code
          if code != Int(MKError.placemarkNotFound.rawValue) {
            result(FlutterError(code: "lookup-failed", message: nil, details: code))
            return
          }
        }
        result(found.sorted { $0.key < $1.key }.map { $0.value })
      }
    }
  }

  /// How long one slow place may keep the others waiting.
  static let lookSeconds = 4.0

  /// Runs `search` and gives what it found, or nothing after `seconds`.
  private static func look(
    _ search: MKLocalSearch, seconds: Double, then done: @escaping ([MKMapItem], Error?) -> Void
  ) {
    // Both ways end on the main thread, and only the first one counts.
    var waiting = true
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
      guard waiting else { return }
      waiting = false
      search.cancel()
      done([], URLError(.timedOut))
    }
    search.start { answer, error in
      guard waiting else { return }
      waiting = false
      done(answer?.mapItems ?? [], error)
    }
  }

  /// The names Apple has for things of these kinds, nearest first; none when it can't be
  /// asked or takes too long: the place then goes without them.
  static func names(
    of kinds: [MKPointOfInterestCategory], within metres: Double, of here: CLLocation,
    then done: @escaping ([String]) -> Void
  ) {
    let request = MKLocalPointsOfInterestRequest(center: here.coordinate, radius: metres)
    request.pointOfInterestFilter = MKPointOfInterestFilter(including: kinds)
    look(MKLocalSearch(request: request), seconds: nearbySeconds) { items, _ in
      let near = items.compactMap { item -> (String, Double)? in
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

/// One question to Apple's suggestions. It keeps itself alive until it has answered or
/// `seconds` are over.
private final class Suggestions: NSObject, MKLocalSearchCompleterDelegate {
  private static let seconds = 4.0

  private let completer = MKLocalSearchCompleter()
  private var done: (([MKLocalSearchCompletion], Error?) -> Void)?

  static func ask(
    _ text: String, around region: MKCoordinateRegion?,
    then done: @escaping ([MKLocalSearchCompletion], Error?) -> Void
  ) {
    let question = Suggestions()
    question.done = done
    question.completer.delegate = question
    // Places only, not "Search nearby".
    question.completer.resultTypes = [.address, .pointOfInterest]
    if let region { question.completer.region = region }
    question.completer.queryFragment = text
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
      question.end([], URLError(.timedOut))
    }
  }

  private func end(_ results: [MKLocalSearchCompletion], _ error: Error?) {
    guard let done else { return }
    self.done = nil
    completer.cancel()
    done(results, error)
  }

  func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
    if completer.isSearching && completer.results.isEmpty { return }
    end(completer.results, nil)
  }

  func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
    end([], error)
  }
}
