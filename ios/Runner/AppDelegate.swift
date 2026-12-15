import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var originalBrightness: CGFloat?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // Same channel as Android: player brightness swipe. -1 restores
    // the brightness from before the player first changed it.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CineFinderSystem") {
      let channel = FlutterMethodChannel(
        name: "cinefinder/system", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { [weak self] call, result in
        guard let self = self else { result(nil); return }
        switch call.method {
        case "setBrightness":
          let value = (call.arguments as? NSNumber)?.doubleValue ?? -1
          if value < 0 {
            if let original = self.originalBrightness {
              UIScreen.main.brightness = original
              self.originalBrightness = nil
            }
          } else {
            if self.originalBrightness == nil {
              self.originalBrightness = UIScreen.main.brightness
            }
            UIScreen.main.brightness = CGFloat(min(max(value, 0.02), 1.0))
          }
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }
}
