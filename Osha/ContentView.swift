import MWDATCore
import SwiftUI

struct ContentView: View {
  let launcher: OshaLauncher
  @Bindable var mini: MiniGlassesController

  @AppStorage(OshaLauncher.shortcutNameKey)
  private var shortcutName = OshaLauncher.defaultShortcutName

  @State private var tokenDraft = ""

  var body: some View {
    NavigationStack {
      Form {
        Section("Status") {
          LabeledContent("Meta AI", value: OshaLauncher.label(for: launcher.registration))
          LabeledContent("Glasses", value: launcher.glassesStatus)
          LabeledContent("Hey Meta", value: launcher.channelStatus)
          LabeledContent("Mini", value: mini.statusText)
        }

        if launcher.registration != .registered {
          Section {
            Button("Connect to Meta AI") { launcher.register() }
          } footer: {
            Text("Opens the Meta AI app so you can approve Jarvis. Developer Mode must be on in Meta AI.")
          }
        }

        Section {
          Picker("Mode", selection: $mini.mode) {
            Text("Mini Glasses Relay").tag(GlassesClientMode.miniRelay)
            Text("Grok Bot Shortcut").tag(GlassesClientMode.grokBotShortcut)
          }
          .pickerStyle(.inline)
        } header: {
          Text("Talk path")
        } footer: {
          Text("Mini Glasses Relay is the primary path. It uses HTTPS to Stevens-Mini. The Grok Bot Shortcut stays available as a secondary option.")
        }

        if mini.mode == .miniRelay {
          miniRelaySection
        }

        Section {
          TextField("Shortcut name", text: $shortcutName)
            .autocorrectionDisabled()
          Button("Test: call Jarvis now") { launcher.callOsha() }
        } header: {
          Text("Grok Bot Shortcut")
        } footer: {
          Text("Must match the name of your shortcut in the Shortcuts app exactly. It should run Grok Bot → Start Voice Chat → Jarvis.")
        }

        Section {
          TextField("Server URL", text: $mini.serverURLString)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
          SecureField(mini.hasSavedToken ? "Bearer Token saved" : "Bearer Token", text: $tokenDraft)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          TextField("Bot Name", text: $mini.botNameString)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          Button("Save Token") {
            do {
              try mini.saveToken(tokenDraft)
              tokenDraft = ""
            } catch {
              launcher.log(error.localizedDescription)
            }
          }
          .disabled(tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          if mini.hasSavedToken {
            Button("Clear Token", role: .destructive) {
              try? mini.clearToken()
            }
          }
          Button("Check Mini connection") {
            Task { await mini.checkStatus() }
          }
        } header: {
          Text("Mini settings")
        } footer: {
          Text("The Bearer Token is stored in the iOS Keychain. It is never written into the app bundle.")
        }

        Section("How to use") {
          Text("Put on your glasses and say “\(AppCopy.heyMetaStart).”")
          Text("“\(AppCopy.heyMetaOpen)” also works.")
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
      .navigationTitle(AppCopy.displayName)
      .onAppear { mini.refreshTokenPresence() }
    }
  }

  @ViewBuilder
  private var miniRelaySection: some View {
    Section {
      Button("Start") {
        Task { await mini.startSession() }
      }
      .disabled(mini.phase == .starting || mini.phase == .recording || mini.phase == .sending)

      Button(mini.phase == .recording ? "Send" : "Talk") {
        Task {
          if mini.phase == .recording {
            await mini.finishTalking()
          } else {
            await mini.startTalking()
          }
        }
      }
      .disabled(mini.phase == .sending || mini.phase == .starting)

      Button("Stop", role: .destructive) {
        Task { await mini.stopSession() }
      }
      .disabled(mini.sessionID == nil && mini.phase != .recording)

      if !mini.transcript.isEmpty {
        LabeledContent("Heard", value: mini.transcript)
      }
      if !mini.replyText.isEmpty {
        LabeledContent("Reply", value: mini.replyText)
      }
      if let lastError = mini.lastError {
        Text(lastError).foregroundStyle(.red)
      }
    } header: {
      Text("Mini Glasses Relay")
    } footer: {
      Text("Start opens a Mini session. Talk uses on-device dictation, sends the transcript as JSON, then plays the Mini reply WAV.")
    }
  }
}
