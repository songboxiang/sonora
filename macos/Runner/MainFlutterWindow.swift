import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  /// AppKit consumes Escape in native full screen and all media keys before
  /// Flutter's key framework sees them. This channel carries those actions.
  static var keyChannel: FlutterMethodChannel?
  static var suppressEscape = false

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let windowChannel = FlutterMethodChannel(
      name: "sonora/window",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    windowChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(nil); return }
      if call.method == "setFullScreen" {
        let args = call.arguments as? [String: Any]
        let enabled = args?["enabled"] as? Bool ?? true
        if self.styleMask.contains(.fullScreen) != enabled {
          self.toggleFullScreen(nil)
        }
        result(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    let keyChannel = FlutterMethodChannel(
      name: "sonora/keys",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    keyChannel.setMethodCallHandler { call, result in
      if call.method == "setEscapeSuppressed" {
        let args = call.arguments as? [String: Any]
        MainFlutterWindow.suppressEscape = args?["enabled"] as? Bool ?? true
        result(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    MainFlutterWindow.keyChannel = keyChannel

    super.awakeFromNib()
  }
}
