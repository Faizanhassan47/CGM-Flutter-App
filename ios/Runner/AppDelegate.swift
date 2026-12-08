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
    let messenger = engineBridge.applicationRegistrar.messenger()
    let channel = FlutterMethodChannel(
      name: "com.aima.circle/trusted_clock",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      if call.method == "elapsedRealtimeMs" {
        // systemUptime does not jump when the user changes the wall clock.
        result(Int(ProcessInfo.processInfo.systemUptime * 1000.0))
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
