import XCTest

/// Taps notifications as a person does. ios-tap.sh sends them and looks at what
/// the app was told (app/integration_test/tapped_push_app.dart).
final class TapTests: XCTestCase {
  private let app = XCUIApplication(bundleIdentifier: "com.snoutbook.app")
  private let phone = XCUIApplication(bundleIdentifier: "com.apple.springboard")

  func testAllow() {
    app.launch()
    let allow = phone.buttons["Allow"]
    XCTAssertTrue(allow.waitForExistence(timeout: 60))
    allow.tap()
    sleep(3)
  }

  func testBackground() {
    app.activate()
    sleep(5)
    XCUIDevice.shared.press(.home)
    tapBanner()
  }

  func testClosed() {
    app.terminate()
    XCTAssertTrue(app.wait(for: .notRunning, timeout: 20))
    tapBanner()
  }

  /// A banner leaves after some seconds, maybe just before the tap: then the next one.
  private func tapBanner() {
    for _ in 1...5 {
      let banner = phone.staticTexts["Someone met Bruno"].firstMatch
      if banner.waitForExistence(timeout: 40), let at = (try? banner.snapshot())?.frame {
        phone.coordinate(withNormalizedOffset: .zero)
          .withOffset(CGVector(dx: at.midX, dy: at.midY)).tap()
        if app.wait(for: .runningForeground, timeout: 10) {
          sleep(10)
          return
        }
      }
      XCUIDevice.shared.press(.home)
    }
    XCTFail("no notification opened the app")
  }
}
