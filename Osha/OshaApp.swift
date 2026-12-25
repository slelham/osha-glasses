import MWDATCore
import SwiftUI

@main
struct OshaApp: App {
  @State private var launcher: OshaLauncher
  @Environment(\.scenePhase) private var scenePhase

  init() {
    // The SDK reads the MWDAT dictionary from Info.plist here. It must run before
    // anything else touches Wearables.shared.
    do {
      try Wearables.configure()
    } catch {
      print("[Osha] Meta SDK would not configure: \(error)")
    }
    _launcher = State(initialValue: OshaLauncher())
  }

  var body: some Scene {
    WindowGroup {
      ContentView(launcher: launcher)
        // Meta AI opens Osha through this link, both when you approve it during
        // registration and when you say "Hey Meta, open the Grok app".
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
