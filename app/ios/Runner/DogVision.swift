import Flutter
import ImageIO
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
final class DogVisionPlugin: NSObject, FlutterPlugin {
  static let channelName = "snoutbook/dog_vision"

  private let queue = DispatchQueue(label: "snoutbook.dog-vision", qos: .userInitiated)

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(DogVisionPlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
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
