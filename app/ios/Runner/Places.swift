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
    let most = args["most"] as? Int ?? 6
    Suggestions.ask(text, around: region) { suggestions, error in
      if suggestions.isEmpty {
        Self.guess(text, around: region, most: most, result: result)
        return
      }
      var found: [Int: [String: Any]] = [:]
      var failure = error
      let all = DispatchGroup()
      for (n, suggestion) in suggestions.prefix(most).enumerated() {
        all.enter()
        let request = MKLocalSearch.Request(completion: suggestion)
        Self.look(MKLocalSearch(request: request), seconds: Self.lookSeconds) { items, error in
          defer { all.leave() }
          guard let place = items.first.flatMap(Self.place) else {
            failure = failure ?? error
            return
          }
          found[n] = place
        }
      }
      all.notify(queue: .main) {
        Self.answer(found.sorted { $0.key < $1.key }.map { $0.value }, failure, result)
      }
    }
  }

  /// Apple suggests nothing for some typing mistakes, and its plain search still finds the
  /// place ("Mandi hose"). It also answers nonsense with some place or other, so these are
  /// marked, and Dart keeps only those called nearly so.
  private static func guess(
    _ text: String, around region: MKCoordinateRegion?, most: Int, result: @escaping FlutterResult
  ) {
    let request = MKLocalSearch.Request()
    request.naturalLanguageQuery = text
    if let region { request.region = region }
    look(MKLocalSearch(request: request), seconds: lookSeconds) { items, error in
      let places = items.prefix(most).compactMap(place).map { found -> [String: Any] in
        var guess = found
        guess["guess"] = true
        return guess
      }
      answer(places, error, result)
    }
  }

  private static func answer(
    _ places: [[String: Any]], _ failure: Error?, _ result: FlutterResult
  ) {
    if places.isEmpty, let failure {
      let code = (failure as NSError).code
      if code != Int(MKError.placemarkNotFound.rawValue) {
        result(FlutterError(code: "lookup-failed", message: nil, details: code))
        return
      }
    }
    result(places)
  }

  private static func place(_ item: MKMapItem) -> [String: Any]? {
    guard let name = item.name, let at = item.placemark.location else { return nil }
    var place = parts(of: item.placemark)
    place["name"] = name
    place["number"] = item.placemark.subThoroughfare
    place["lat"] = at.coordinate.latitude
    place["lon"] = at.coordinate.longitude
    return place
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
    of kinds: [MKPointOfInterestCategory], within metres: Double, asking radius: Double,
    of here: CLLocation, then done: @escaping ([String]) -> Void
  ) {
    let request = MKLocalPointsOfInterestRequest(center: here.coordinate, radius: radius)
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
    // Nobody says a dog lives there.
    question.completer.pointOfInterestFilter = MKPointOfInterestFilter(
      excluding: [.restroom, .parking, .atm, .evCharger, .carRental])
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
