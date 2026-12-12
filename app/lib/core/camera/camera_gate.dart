/// Decides whether the live camera should run. It runs only while its tab
/// (or its full-screen page) is showing, the app is in the foreground, and no page is pushed on top of
/// the shell (a dog profile opened from a scan, a sheet, a dialog). Anything
/// else releases the camera, so the camera-in-use indicator goes off.
///
/// Kept apart from the widget so the rule can be tested without a camera.
class CameraGate {
  bool tabActive = false;
  bool appResumed = true;
  bool coveredByRoute = false;

  /// True when the camera should be running.
  bool get wanted => tabActive && appResumed && !coveredByRoute;
}
