import Cocoa
import FlutterMacOS

/// AppKit-level key interception. Flutter never receives Escape while native
/// full screen owns it, and media keys are system-defined NSEvents.
@objc(SonoraApplication)
final class SonoraApplication: NSApplication {
  override func sendEvent(_ event: NSEvent) {
    // Focus mode owns Escape: leave focus mode but stay in full screen.
    // Swallowing here prevents AppKit from exiting native full screen.
    if event.type == .keyDown && event.keyCode == 53 && MainFlutterWindow.suppressEscape {
      _ = MainFlutterWindow.keyChannel?.invokeMethod("escapePressed", arguments: nil)
      return
    }
    // Media keys are system-defined NSEvents (not keyDown), so they must be
    // intercepted at application level. Key types: IOKit/hidsystem/ev_keymap.h.
    if event.type == .systemDefined && event.subtype == .screenChanged {
      let code = Int32((event.data1 & 0xFFFF0000) >> 16)
      let flags = Int32(event.data1 & 0x0000FFFF)
      let pressed = ((flags & 0xFF00) >> 8) == 0x0A
      if pressed {
        let actions: [Int32: String] = [
          16: "togglePlay", 17: "next", 18: "previous",
          19: "next", 20: "previous",
          0: "volumeUp", 1: "volumeDown", 7: "mute",
        ]
        if let action = actions[code] {
          _ = MainFlutterWindow.keyChannel?.invokeMethod(
            "mediaKey", arguments: ["action": action])
          return
        }
      }
    }
    super.sendEvent(event)
  }
}

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

}
