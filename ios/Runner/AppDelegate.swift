import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Lets flutter_local_notifications show message notifications while the
    // app runs (BLE background mode) and report taps on them.
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // Emergency numbers in the AI assistant: open the phone app with the
    // number (the user still confirms the call).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MeshDial") {
      let channel = FlutterMethodChannel(name: "meshchat/dial", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        guard call.method == "dial",
              let args = call.arguments as? [String: Any],
              let number = args["number"] as? String,
              number.range(of: "^[0-9+*#]{1,15}$", options: .regularExpression) != nil,
              let url = URL(string: "tel://\(number)") else {
          result(FlutterMethodNotImplemented)
          return
        }
        UIApplication.shared.open(url) { ok in result(ok) }
      }
    }
  }
}
