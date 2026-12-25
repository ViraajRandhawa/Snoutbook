import CoreLocation
import Flutter
import ImageIO
import Photos
import PhotosUI
import UIKit
import Vision

/// The on-device dog check (ADR-0025), the native half of
/// `lib/core/images/dog_vision.dart`.
///
/// It only measures; every decision (primary dog, too small, too blurry, which
/// face point) is made in Dart, where it is unit-tested. Method `inspect` takes
/// `{jpeg: <normalized JPEG bytes>, pad: <crop pad fraction>}` and answers
/// `{available: true, dogs: [{x, y, w, h, confidence, lapVar}], faces: [{x, y, source}]}`,
/// coordinates as fractions of the photo with a **top-left** origin (Vision's is
/// bottom-left). A failure answers `{available: false}`, and the app carries on
/// exactly as it did before this file existed.
///
/// Method `frame` (the camera's live "Dog in frame" chip, spec 3.1) takes one
/// preview frame as the camera plugin streams it, `{width, height, format,
/// planes: [{bytes, bytesPerRow}]}`, and answers `{available: true, dogs:
/// [{area, confidence, x?, y?}], ms}`. Dart sends at most one at a time, ~5 a second.
///
/// Registering this plugin also registers [DogLibraryPlugin] (the album page's
/// photo library), so AppDelegate keeps one line for both.
final class DogVisionPlugin: NSObject, FlutterPlugin {
  static let channelName = "snoutbook/dog_vision"

  private let queue = DispatchQueue(label: "snoutbook.dog-vision", qos: .userInitiated)

  /// Live frames get their own queue, so a photo check never waits behind them.
  private let frameQueue = DispatchQueue(label: "snoutbook.dog-vision.frames", qos: .userInitiated)

  /// Touched only on [frameQueue].
  private let frames = LiveFrames()

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(DogVisionPlugin(), channel: channel)
    DogLibraryPlugin.register(with: registrar)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    if call.method == "frame" {
      guard let args = call.arguments as? [String: Any] else {
        result(["available": false])
        return
      }
      let frames = self.frames
      frameQueue.async {
        let answer = frames.dogs(args)
        DispatchQueue.main.async { result(answer) }
      }
      return
    }
    guard call.method == "inspect" else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard let args = call.arguments as? [String: Any],
          let bytes = args["jpeg"] as? FlutterStandardTypedData
    else {
      result(FlutterError(code: "BAD_ARGS", message: "inspect needs jpeg bytes", details: nil))
      return
    }
    let pad = (args["pad"] as? NSNumber)?.doubleValue ?? 0.10
    queue.async {
      let answer = DogVisionPlugin.inspect(bytes.data, pad: pad)
      DispatchQueue.main.async { result(answer) }
    }
  }

  // MARK: - Measuring

  static func inspect(_ data: Data, pad: Double) -> [String: Any] {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { return ["available": false] }

    // Normalized photos carry no EXIF (ADR-0014), so their pixels are upright.
    let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
    let animals = VNRecognizeAnimalsRequest()
    do {
      try handler.perform([animals])
    } catch {
      return ["available": false]
    }

    let width = Double(image.width)
    let height = Double(image.height)
    var luma: Luma?
    var dogs: [[String: Any]] = []
    for observation in animals.results ?? [] {
      guard let label = observation.labels.first(where: {
        $0.identifier == VNAnimalIdentifier.dog.rawValue
      }) else { continue }
      let box = observation.boundingBox  // normalized, bottom-left origin
      let x = clamp01(Double(box.minX))
      let y = clamp01(1.0 - Double(box.maxY))
      let w = min(clamp01(Double(box.width)), 1.0 - x)
      let h = min(clamp01(Double(box.height)), 1.0 - y)
      if luma == nil { luma = Luma(image) }
      let lapVar = luma?.paddedLaplacianVariance(
        x: x * width, y: y * height, w: w * width, h: h * height, pad: pad) ?? 0
      dogs.append([
        "x": x, "y": y, "w": w, "h": h,
        "confidence": Double(label.confidence),
        "lapVar": lapVar,
      ])
    }

    var faces: [[String: Any]] = []
    if !dogs.isEmpty, #available(iOS 17.0, *) {
      faces = facePoints(handler)
    }
    return ["available": true, "dogs": dogs, "faces": faces]
  }

  /// One face point per animal: the nose, else the eyes, else the ear bases.
  /// Optional: a failure here only means the Dart side estimates from the box.
  @available(iOS 17.0, *)
  static func facePoints(_ handler: VNImageRequestHandler) -> [[String: Any]] {
    let request = VNDetectAnimalBodyPoseRequest()
    do {
      try handler.perform([request])
    } catch {
      return []
    }
    var out: [[String: Any]] = []
    for observation in request.results ?? [] {
      guard let points = try? observation.recognizedPoints(.all) else { continue }
      func seen(_ joints: [VNAnimalBodyPoseObservation.JointName]) -> CGPoint? {
        let found = joints.compactMap { joint -> CGPoint? in
          guard let p = points[joint], p.confidence >= 0.3 else { return nil }
          return p.location
        }
        guard !found.isEmpty else { return nil }
        let n = CGFloat(found.count)
        return CGPoint(x: found.map(\.x).reduce(0, +) / n, y: found.map(\.y).reduce(0, +) / n)
      }
      let candidates: [(String, [VNAnimalBodyPoseObservation.JointName])] = [
        ("nose", [.nose]),
        ("eyes", [.leftEye, .rightEye]),
        ("ears", [.leftEarBottom, .rightEarBottom]),
      ]
      for (source, joints) in candidates {
        if let p = seen(joints) {
          out.append(["x": clamp01(Double(p.x)), "y": clamp01(1.0 - Double(p.y)), "source": source])
          break
        }
      }
    }
    return out
  }

  static func clamp01(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }
}

/// The live chip's half of `frame`: copies one streamed preview frame into a
/// reused pixel buffer and asks Vision for dogs. Used from one serial queue only.
final class LiveFrames {
  private var buffer: CVPixelBuffer?

  func dogs(_ args: [String: Any]) -> [String: Any] {
    let start = CACurrentMediaTime()
    guard let width = (args["width"] as? NSNumber)?.intValue,
          let height = (args["height"] as? NSNumber)?.intValue,
          let format = (args["format"] as? NSNumber)?.uint32Value,
          let planes = args["planes"] as? [Any],
          width > 0, height > 0,
          let pixels = fill(width: width, height: height, format: format, planes: planes)
    else { return ["available": false] }

    // The camera plugin turns frames with the phone, so a portrait phone sends
    // portrait frames, upright. A landscape frame from a portrait app is the
    // sensor's own, rotated a quarter turn. The box area is the same either
    // way; the orientation only helps Vision see an upright dog.
    let orientation: CGImagePropertyOrientation = height >= width ? .up : .right
    let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: orientation, options: [:])
    let request = VNRecognizeAnimalsRequest()
    do {
      try handler.perform([request])
    } catch {
      return ["available": false]
    }
    var dogs: [[String: Any]] = []
    for observation in request.results ?? [] {
      guard let label = observation.labels.first(where: {
        $0.identifier == VNAnimalIdentifier.dog.rawValue
      }) else { continue }
      let box = observation.boundingBox
      let area = DogVisionPlugin.clamp01(Double(box.width)) * DogVisionPlugin.clamp01(Double(box.height))
      var dog: [String: Any] = ["area": area, "confidence": Double(label.confidence)]
      // The middle of the dog, 0 to 1 from the left and from the top (Vision
      // counts from the bottom). Only for a phone held upright: which way a
      // landscape frame is turned is a guess, and a wrong side is worse than
      // none.
      if height >= width {
        dog["x"] = DogVisionPlugin.clamp01(Double(box.midX))
        dog["y"] = DogVisionPlugin.clamp01(1 - Double(box.midY))
      }
      dogs.append(dog)
    }
    return ["available": true, "dogs": dogs, "ms": (CACurrentMediaTime() - start) * 1000]
  }

  /// NV12 ('420v' / '420f', the plugin's yuv420 on iOS) or BGRA, row by row:
  /// the source rows may be padded differently from the buffer's.
  private func fill(width: Int, height: Int, format: OSType, planes: [Any]) -> CVPixelBuffer? {
    let biPlanar = format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
      || format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
    guard biPlanar || format == kCVPixelFormatType_32BGRA else { return nil }
    let planeCount = biPlanar ? 2 : 1
    guard planes.count >= planeCount else { return nil }

    if let old = buffer,
       CVPixelBufferGetWidth(old) != width || CVPixelBufferGetHeight(old) != height
       || CVPixelBufferGetPixelFormatType(old) != format {
      buffer = nil
    }
    if buffer == nil {
      var created: CVPixelBuffer?
      let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary
      guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, format, attributes, &created)
        == kCVReturnSuccess else { return nil }
      buffer = created
    }
    guard let pixels = buffer else { return nil }

    CVPixelBufferLockBaseAddress(pixels, [])
    defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
    for index in 0..<planeCount {
      guard let plane = planes[index] as? [String: Any],
            let data = (plane["bytes"] as? FlutterStandardTypedData)?.data,
            let sourceStride = (plane["bytesPerRow"] as? NSNumber)?.intValue,
            sourceStride > 0,
            let target = biPlanar
              ? CVPixelBufferGetBaseAddressOfPlane(pixels, index)
              : CVPixelBufferGetBaseAddress(pixels)
      else { return nil }
      let targetStride = biPlanar
        ? CVPixelBufferGetBytesPerRowOfPlane(pixels, index)
        : CVPixelBufferGetBytesPerRow(pixels)
      let rows = biPlanar ? CVPixelBufferGetHeightOfPlane(pixels, index) : height
      let rowBytes = min(sourceStride, targetStride)
      guard rows > 0, data.count >= sourceStride * (rows - 1) + rowBytes else { return nil }
      data.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
        guard let from = source.baseAddress else { return }
        for row in 0..<rows {
          memcpy(target + row * targetStride, from + row * sourceStride, rowBytes)
        }
      }
    }
    return pixels
  }
}

/// The album page's photo library (spec 3.3, opener B), channel
/// `snoutbook/dog_library`. PhotoKit straight, no plugin: thumbnails come from
/// the phone's own cache (never the network), Vision marks the ones with a dog,
/// and only a photo the person picks is loaded full size.
///
/// - `status` / `request`: "notDetermined" | "restricted" | "denied" |
///   "authorized" | "limited". `request` asks once; iOS answers from memory after.
/// - `recent {scan, edge}`: the newest `scan` photos, newest first,
///   `[{id, thumb, dog?}]`, at once: no Vision here, `dog` only when it is
///   already known from an earlier `dogs` call.
/// - `dogs {ids, minConfidence}`: `{id: Bool}`, Vision on each photo's local
///   thumbnail, remembered per photo (id + edit date) for the app's lifetime so
///   a reopened album or a resume is instant.
/// - `load {id, edge}`: `{jpeg, taken?, lat?, lng?, accuracy?}`, the photo upright
///   with its longest edge at most `edge`; iCloud is allowed here. Place and date
///   come from PhotoKit and stay on the phone (the Dart side keeps only the cell).
/// - `latest {edge}`: the newest photo's thumbnail for the camera's gallery
///   button, or nil. Never asks for access.
/// - `manage`: the limited-access picker (iOS's "Select More Photos").
final class DogLibraryPlugin: NSObject, FlutterPlugin {
  static let channelName = "snoutbook/dog_library"

  private let queue = DispatchQueue(label: "snoutbook.dog-library", qos: .userInitiated)
  private let visionQueue = DispatchQueue(label: "snoutbook.dog-library.vision", qos: .utility)

  /// Vision's answer per photo, keyed by id + edit date: written on
  /// `visionQueue`, read on both queues, always under `cacheLock`.
  private static var dogCache: [String: Bool] = [:]
  private static let cacheLock = NSLock()

  static func cacheKey(_ asset: PHAsset) -> String {
    "\(asset.localIdentifier)|\(asset.modificationDate?.timeIntervalSince1970 ?? 0)"
  }

  static func cached(_ asset: PHAsset) -> Bool? {
    cacheLock.lock()
    defer { cacheLock.unlock() }
    return dogCache[cacheKey(asset)]
  }

  static func remember(_ asset: PHAsset, _ dog: Bool) {
    cacheLock.lock()
    defer { cacheLock.unlock() }
    dogCache[cacheKey(asset)] = dog
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(DogLibraryPlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    func number(_ key: String, _ fallback: Double) -> Double {
      (args[key] as? NSNumber)?.doubleValue ?? fallback
    }
    switch call.method {
    case "status":
      result(Self.name(PHPhotoLibrary.authorizationStatus(for: .readWrite)))
    case "request":
      PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
        DispatchQueue.main.async { result(Self.name(status)) }
      }
    case "recent":
      guard Self.canRead else {
        result([[String: Any]]())
        return
      }
      let scan = Int(number("scan", 60))
      let edge = CGFloat(number("edge", 400))
      queue.async {
        let answer = Self.recent(scan: scan, edge: edge)
        DispatchQueue.main.async { result(answer) }
      }
    case "dogs":
      guard Self.canRead else {
        result([String: Bool]())
        return
      }
      let ids = (args["ids"] as? [Any] ?? []).compactMap { $0 as? String }
      let minConfidence = Float(number("minConfidence", 0.3))
      // Its own queue: thumbnails and full-size loads never wait behind Vision.
      visionQueue.async {
        let answer = Self.dogs(ids: ids, minConfidence: minConfidence)
        DispatchQueue.main.async { result(answer) }
      }
    case "load":
      guard Self.canRead, let id = args["id"] as? String else {
        result(nil)
        return
      }
      let edge = CGFloat(number("edge", 2048))
      queue.async {
        let answer = Self.load(id: id, edge: edge)
        DispatchQueue.main.async { result(answer) }
      }
    case "latest":
      guard Self.canRead else {
        result(nil)
        return
      }
      let edge = CGFloat(number("edge", 132))
      queue.async {
        let answer = Self.latest(edge: edge)
        DispatchQueue.main.async { result(answer) }
      }
    case "manage":
      guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited,
            let top = Self.topController()
      else {
        result(false)
        return
      }
      PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top) { _ in
        DispatchQueue.main.async { result(true) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  static var canRead: Bool {
    let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    return status == .authorized || status == .limited
  }

  static func name(_ status: PHAuthorizationStatus) -> String {
    switch status {
    case .authorized: return "authorized"
    case .limited: return "limited"
    case .denied: return "denied"
    case .restricted: return "restricted"
    case .notDetermined: return "notDetermined"
    @unknown default: return "denied"
    }
  }

  static func newest(_ limit: Int) -> PHFetchResult<PHAsset> {
    let options = PHFetchOptions()
    options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
    options.fetchLimit = max(1, limit)
    return PHAsset.fetchAssets(with: .image, options: options)
  }

  /// Small, local and quick: whatever the phone already holds, a degraded
  /// copy included, so an "Optimise iPhone Storage" library still gets tiles.
  /// Nil only when there is nothing local at all.
  static func thumbOptions() -> PHImageRequestOptions {
    let options = PHImageRequestOptions()
    options.isSynchronous = true
    options.deliveryMode = .fastFormat
    options.resizeMode = .fast
    options.isNetworkAccessAllowed = false
    return options
  }

  static func recent(scan: Int, edge: CGFloat) -> [[String: Any]] {
    let options = thumbOptions()
    var out: [[String: Any]] = []
    newest(scan).enumerateObjects { asset, _, _ in
      autoreleasepool {
        guard let image = request(asset, size: CGSize(width: edge, height: edge),
                                  mode: .aspectFill, options: options),
              let jpeg = image.jpegData(compressionQuality: 0.8)
        else { return }
        var item: [String: Any] = [
          "id": asset.localIdentifier,
          "thumb": FlutterStandardTypedData(bytes: jpeg),
        ]
        if let dog = cached(asset) { item["dog"] = dog }
        out.append(item)
      }
    }
    return out
  }

  /// Vision on each photo's local thumbnail; a photo with nothing local is
  /// left out (unknown), not called "no dog".
  static func dogs(ids: [String], minConfidence: Float) -> [String: Bool] {
    guard !ids.isEmpty else { return [:] }
    let options = thumbOptions()
    var out: [String: Bool] = [:]
    PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { asset, _, _ in
      autoreleasepool {
        if let known = cached(asset) {
          out[asset.localIdentifier] = known
          return
        }
        guard let image = request(asset, size: CGSize(width: 300, height: 300),
                                  mode: .aspectFit, options: options),
              let cg = image.cgImage
        else { return }
        let dog = hasDog(cg, minConfidence: minConfidence)
        remember(asset, dog)
        out[asset.localIdentifier] = dog
      }
    }
    return out
  }

  static func latest(edge: CGFloat) -> FlutterStandardTypedData? {
    guard let asset = newest(1).firstObject,
          let image = request(asset, size: CGSize(width: edge, height: edge),
                              mode: .aspectFill, options: thumbOptions()),
          let jpeg = image.jpegData(compressionQuality: 0.8)
    else { return nil }
    return FlutterStandardTypedData(bytes: jpeg)
  }

  static func load(id: String, edge: CGFloat) -> [String: Any]? {
    guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    else { return nil }
    let options = PHImageRequestOptions()
    options.isSynchronous = true
    options.deliveryMode = .highQualityFormat
    options.resizeMode = .fast
    options.isNetworkAccessAllowed = true
    options.version = .current
    guard let image = request(asset, size: CGSize(width: edge, height: edge),
                              mode: .aspectFit, options: options),
          let jpeg = image.jpegData(compressionQuality: 0.92)
    else { return nil }
    var out: [String: Any] = ["jpeg": FlutterStandardTypedData(bytes: jpeg)]
    if let date = asset.creationDate {
      out["taken"] = date.timeIntervalSince1970 * 1000
    }
    // A negative accuracy means the coordinate itself is invalid (Core
    // Location): no place then, rather than a place claiming to be exact.
    if let location = asset.location, CLLocationCoordinate2DIsValid(location.coordinate),
       location.horizontalAccuracy >= 0 {
      out["lat"] = location.coordinate.latitude
      out["lng"] = location.coordinate.longitude
      out["accuracy"] = location.horizontalAccuracy
    }
    return out
  }

  /// The asset as an upright bitmap (no EXIF orientation left to apply), its
  /// longest edge capped at `size`'s larger side for `.aspectFit`, or its
  /// shorter edge at least `size` for `.aspectFill`.
  static func request(
    _ asset: PHAsset, size: CGSize, mode: PHImageContentMode, options: PHImageRequestOptions
  ) -> UIImage? {
    var delivered: UIImage?
    PHImageManager.default().requestImage(
      for: asset, targetSize: size, contentMode: mode, options: options
    ) { image, _ in
      delivered = image
    }
    guard let image = delivered else { return nil }
    let pixelWidth = image.size.width * image.scale
    let pixelHeight = image.size.height * image.scale
    guard pixelWidth >= 1, pixelHeight >= 1 else { return nil }
    let limit = mode == .aspectFit
      ? max(size.width, size.height)
      : max(size.width, size.height) * max(pixelWidth, pixelHeight) / min(pixelWidth, pixelHeight)
    let scale = min(1, limit / max(pixelWidth, pixelHeight))
    if image.imageOrientation == .up, scale >= 1, image.cgImage != nil { return image }
    let target = CGSize(width: (pixelWidth * scale).rounded(), height: (pixelHeight * scale).rounded())
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    return UIGraphicsImageRenderer(size: target, format: format).image { _ in
      image.draw(in: CGRect(origin: .zero, size: target))
    }
  }

  static func hasDog(_ image: CGImage, minConfidence: Float) -> Bool {
    let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
    let request = VNRecognizeAnimalsRequest()
    guard (try? handler.perform([request])) != nil else { return false }
    return (request.results ?? []).contains { observation in
      observation.labels.contains {
        $0.identifier == VNAnimalIdentifier.dog.rawValue && $0.confidence >= minConfidence
      }
    }
  }

  static func topController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let windows = scenes.flatMap { $0.windows }
    var top = (windows.first(where: { $0.isKeyWindow }) ?? windows.first)?.rootViewController
    while let presented = top?.presentedViewController { top = presented }
    return top
  }
}

/// The photo as 8-bit luma, computed the way the AI service's PIL `convert("L")`
/// does it, so the blur number matches the server's gate
/// (`ai-service/app/pipeline/gate.py`, `_laplacian_variance` on `_pad_and_crop`).
struct Luma {
  let width: Int
  let height: Int
  private let pixels: [UInt8]

  init?(_ image: CGImage) {
    // Locals, not self.width/height: a closure below may not capture self
    // before every stored property is set.
    let width = image.width
    let height = image.height
    self.width = width
    self.height = height
    guard width > 0, height > 0,
          let space = CGColorSpace(name: CGColorSpace.sRGB)
    else { return nil }
    var rgba = [UInt8](repeating: 0, count: width * height * 4)
    let drawn: Bool = rgba.withUnsafeMutableBytes { raw in
      guard let context = CGContext(
        data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: width * 4, space: space,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
      else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard drawn else { return nil }
    var gray = [UInt8](repeating: 0, count: width * height)
    for i in 0..<(width * height) {
      let r = UInt32(rgba[i * 4]), g = UInt32(rgba[i * 4 + 1]), b = UInt32(rgba[i * 4 + 2])
      // PIL's ITU-R 601-2 luma in 16-bit fixed point, rounded.
      gray[i] = UInt8((r * 19595 + g * 38470 + b * 7471 + 0x8000) >> 16)
    }
    self.pixels = gray
  }

  /// Variance of the 3×3 Laplacian over the box padded by `pad` of its size on
  /// each side and clamped to the frame, truncating like Python's `int()`.
  func paddedLaplacianVariance(x: Double, y: Double, w: Double, h: Double, pad: Double) -> Double {
    let dx = w * pad, dy = h * pad
    let left = max(0, Int(x - dx))
    let top = max(0, Int(y - dy))
    let right = min(width, Int(x + w + dx))
    let bottom = min(height, Int(y + h + dy))
    guard right - left >= 3, bottom - top >= 3 else { return 0 }

    var sum = 0.0, sumSq = 0.0, count = 0.0
    for row in (top + 1)..<(bottom - 1) {
      let base = row * width
      for col in (left + 1)..<(right - 1) {
        let i = base + col
        let lap = -4.0 * Double(pixels[i])
          + Double(pixels[i - width]) + Double(pixels[i + width])
          + Double(pixels[i - 1]) + Double(pixels[i + 1])
        sum += lap
        sumSq += lap * lap
        count += 1
      }
    }
    guard count > 0 else { return 0 }
    let mean = sum / count
    return max(0, sumSq / count - mean * mean)
  }
}
