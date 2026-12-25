import Foundation
import Observation

enum MiniGlassesPhase: Equatable {
  case idle
  case checking
  case ready
  case starting
  case recording
  case sending
  case playing
  case stopping
}

/// Primary glasses path: HTTPS Mini Glasses Client Mode.
@MainActor
@Observable
final class MiniGlassesController {
  private(set) var phase: MiniGlassesPhase = .idle
  private(set) var statusText = "Not checked yet"
  private(set) var sessionID: GlassesSessionID?
  private(set) var transcript = ""
  private(set) var replyText = ""
  private(set) var lastError: String?
  private(set) var hasSavedToken = false

  var serverURLString: String {
    didSet { UserDefaults.standard.set(serverURLString, forKey: MiniGlassesDefaults.serverURLKey) }
  }

  var botNameString: String {
    didSet { UserDefaults.standard.set(botNameString, forKey: MiniGlassesDefaults.botNameKey) }
  }

  var mode: GlassesClientMode {
    didSet { UserDefaults.standard.set(mode.rawValue, forKey: MiniGlassesDefaults.modeKey) }
  }

  @ObservationIgnored private let tokenStore: any TokenStore
  @ObservationIgnored private let audio: MiniGlassesAudio
  @ObservationIgnored private let dictation: MiniGlassesDictation
  @ObservationIgnored private let log: (String) -> Void
  @ObservationIgnored private var http: any GlassesHTTPPerforming

  init(
    tokenStore: any TokenStore = KeychainTokenStore(),
    audio: MiniGlassesAudio = MiniGlassesAudio(),
    dictation: MiniGlassesDictation? = nil,
    http: any GlassesHTTPPerforming = URLSession.shared,
    log: @escaping (String) -> Void = { _ in }
  ) {
    self.tokenStore = tokenStore
    self.audio = audio
    self.dictation = dictation ?? MiniGlassesDictation(audio: audio)
    self.http = http
    self.log = log
    let defaults = UserDefaults.standard
    self.serverURLString = defaults.string(forKey: MiniGlassesDefaults.serverURLKey)
      ?? MiniGlassesDefaults.serverURLString
    self.botNameString = defaults.string(forKey: MiniGlassesDefaults.botNameKey)
      ?? MiniGlassesDefaults.botName
    if let raw = defaults.string(forKey: MiniGlassesDefaults.modeKey),
       let stored = GlassesClientMode(rawValue: raw) {
      self.mode = stored
    } else {
      self.mode = .miniRelay
    }
    self.hasSavedToken = ((try? tokenStore.load()) ?? nil) != nil
  }

  var isMiniPrimary: Bool { mode == .miniRelay }

  func refreshTokenPresence() {
    hasSavedToken = ((try? tokenStore.load()) ?? nil) != nil
  }

  func saveToken(_ raw: String) throws {
    let token = try BearerToken(raw)
    try tokenStore.save(token)
    hasSavedToken = true
    log("Saved Mini Bearer Token in Keychain")
  }

  func clearToken() throws {
    try tokenStore.clear()
    hasSavedToken = false
    log("Cleared Mini Bearer Token")
  }

  func checkStatus() async {
    lastError = nil
    phase = .checking
    do {
      let status = try await client().status()
      if status.enabled {
        statusText = "Mini ready (\(status.audioRelayBackend ?? status.mode ?? "glasses"))"
        phase = .ready
        log("Mini glasses status: enabled")
      } else {
        statusText = "Mini glasses mode is disabled"
        phase = .idle
        log("Mini glasses status: disabled")
      }
    } catch {
      phase = .idle
      statusText = "Mini unreachable"
      present(error)
    }
  }

  func startSession() async {
    lastError = nil
    phase = .starting
    do {
      let status = try await client().status()
      guard status.enabled else { throw MiniGlassesError.glassesDisabled }
      let bot = try BotName(botNameString)
      let response = try await client().trigger(bot: bot)
      sessionID = try response.parsedSessionID()
      transcript = ""
      replyText = ""
      phase = .ready
      statusText = "Session ready"
      log("Mini session started")
    } catch {
      phase = .idle
      present(error)
    }
  }

  func startTalking() async {
    lastError = nil
    if sessionID == nil {
      await startSession()
      guard sessionID != nil else { return }
    }
    let micGranted = await audio.requestMicrophoneAccess()
    guard micGranted else {
      present(MiniGlassesError.microphoneDenied)
      return
    }
    let speechGranted = await dictation.requestSpeechAccess()
    guard speechGranted else {
      present(MiniGlassesError.speechDenied)
      return
    }
    do {
      transcript = ""
      try dictation.start { [weak self] partial in
        Task { @MainActor in
          self?.transcript = partial
        }
      }
      phase = .recording
      statusText = "Listening…"
      log("On-device dictation started")
    } catch {
      dictation.cancel()
      present(error)
    }
  }

  func finishTalking() async {
    lastError = nil
    guard let sessionID else {
      present(MiniGlassesError.recordingFailed("Start a session first."))
      return
    }
    phase = .sending
    statusText = "Sending…"
    do {
      let spoken = try await dictation.stop()
      transcript = spoken.rawValue
      let turn = try await client().sendText(sessionID: sessionID, transcript: spoken)
      if let heard = turn.transcript, !heard.isEmpty {
        transcript = heard
      }
      replyText = turn.replyText ?? ""
      log("Mini reply received")
      phase = .playing
      statusText = "Playing reply"
      try audio.play(turn.wav)
      phase = .ready
      statusText = "Session ready"
    } catch {
      dictation.cancel()
      audio.stopPlayback()
      phase = sessionID == self.sessionID ? .ready : .idle
      present(error)
    }
  }

  func stopSession() async {
    lastError = nil
    dictation.cancel()
    audio.stopPlayback()
    guard let sessionID else {
      phase = .idle
      statusText = "No active session"
      return
    }
    phase = .stopping
    do {
      _ = try await client().stop(sessionID: sessionID)
      self.sessionID = nil
      phase = .idle
      statusText = "Session stopped"
      log("Mini session stopped")
    } catch {
      self.sessionID = nil
      phase = .idle
      present(error)
    }
  }

  /// Voice launch: start a Mini session and begin listening when Mini mode is primary.
  func handleVoiceLaunch() async {
    guard isMiniPrimary else { return }
    await startSession()
    guard sessionID != nil else { return }
    await startTalking()
  }

  private func client() throws -> MiniGlassesClient {
    MiniGlassesClient(
      server: try HTTPSServerURL(serverURLString),
      tokenStore: tokenStore,
      http: http
    )
  }

  private func present(_ error: Error) {
    let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    lastError = message
    statusText = message
    log(message)
  }
}
