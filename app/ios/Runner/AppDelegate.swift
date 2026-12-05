import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // The on-device dog check (ADR-0025, DogVision.swift).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DogVisionPlugin") {
      DogVisionPlugin.register(with: registrar)
    }
    // Notification haptics (success / warning / error), Haptics.swift.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HapticsPlugin") {
      HapticsPlugin.register(with: registrar)
    }
  }
}
