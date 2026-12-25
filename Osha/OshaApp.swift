import MWDATCore
import SwiftUI

@main
struct OshaApp: App {
  @State private var launcher: OshaLauncher
  @State private var mini: MiniGlassesController
  @Environment(\.scenePhase) private var scenePhase

  init() {
    // The SDK reads the MWDAT dictionary from Info.plist here. It must run before
    // anything else touches Wearables.shared.
    let runningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    if !runningTests {
      do {
        try Wearables.configure()
      } catch {
        print("[Jarvis] Meta SDK would not configure: \(error)")
      }
    }
    let launcher = OshaLauncher()
    launcher.sdkReady = !runningTests
    let mini = MiniGlassesController(log: { [weak launcher] message in
      launcher?.log(message)
    })
    launcher.mini = mini
    _launcher = State(initialValue: launcher)
    _mini = State(initialValue: mini)
  }

  var body: some Scene {
    WindowGroup {
      ContentView(launcher: launcher, mini: mini)
        // Meta AI opens Jarvis through this link, both when you approve it during
        // registration and when you say "Hey Meta, start Jarvis".
        // onOpenURL covers custom-scheme and Universal Link callbacks.
        .onOpenURL { url in launcher.handleOpenURL(url) }
        // Universal Links can also arrive as a browsing-web user activity.
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { userActivity in
          if let url = userActivity.webpageURL {
            launcher.handleOpenURL(url)
          }
        }
        .task { launcher.start() }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { launcher.appBecameActive() }
    }
  }
}
