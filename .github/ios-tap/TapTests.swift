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

  private func tapBanner() {
    let banner = phone.staticTexts["Someone met Bruno"].firstMatch
    XCTAssertTrue(banner.waitForExistence(timeout: 60), "no notification came")
    banner.tap()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 40))
    sleep(10)
  }
}
