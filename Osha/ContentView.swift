import MWDATCore
import SwiftUI

struct ContentView: View {
  let launcher: OshaLauncher

  @AppStorage(OshaLauncher.shortcutNameKey)
  private var shortcutName = OshaLauncher.defaultShortcutName

  var body: some View {
    NavigationStack {
      Form {
        Section("Status") {
          LabeledContent("Meta AI", value: OshaLauncher.label(for: launcher.registration))
          LabeledContent("Glasses", value: launcher.glassesStatus)
          LabeledContent("Hey Meta", value: launcher.channelStatus)
        }

        if launcher.registration != .registered {
          Section {
            Button("Connect to Meta AI") { launcher.register() }
          } footer: {
            Text("Opens the Meta AI app so you can approve Osha. Developer Mode must be on in Meta AI.")
          }
        }

        Section {
          TextField("Shortcut name", text: $shortcutName)
            .autocorrectionDisabled()
          Button("Test: call Osha now") { launcher.callOsha() }
        } header: {
          Text("Grok shortcut")
        } footer: {
          Text("Must match the name of your shortcut in the Shortcuts app exactly. It should run Grok Bot → Start Voice Chat → Osha.")
        }

        Section("How to use") {
          Text("Put on your glasses and say “Hey Meta, open the Grok Bot app.”")
        }

        Section("Recent activity") {
          if launcher.events.isEmpty {
            Text("Nothing yet").foregroundStyle(.secondary)
          }
          ForEach(Array(launcher.events.enumerated()), id: \.offset) { _, line in
            Text(line)
              .font(.caption.monospaced())
              .textSelection(.enabled)
          }
        }
      }
      .navigationTitle("Osha")
    }
  }
}
