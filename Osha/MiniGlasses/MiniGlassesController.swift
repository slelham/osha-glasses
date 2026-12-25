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
  @ObservationIgnored private let audio: any MiniGlassesAudioPlaying
  @ObservationIgnored private let dictation: any MiniGlassesDictating
  @ObservationIgnored private let log: (String) -> Void
  @ObservationIgnored private var http: any GlassesHTTPPerforming
  @ObservationIgnored private let silenceTimeout: TimeInterval
  @ObservationIgnored private var silenceTask: Task<Void, Never>?
  @ObservationIgnored private var lastHeardThisTurn = ""
  @ObservationIgnored private var conversationEpoch = 0

  init(
    tokenStore: any TokenStore = KeychainTokenStore(),
    audio: (any MiniGlassesAudioPlaying)? = nil,
    dictation: (any MiniGlassesDictating)? = nil,
    http: any GlassesHTTPPerforming = URLSession.shared,
    localTokenSource: any LocalTokenSourcing = BundleLocalTokenSource(),
    silenceTimeout: TimeInterval = MiniGlassesConversation.silenceTimeout,
    log: @escaping (String) -> Void = { _ in }
  ) {
    let resolvedAudio = audio ?? MiniGlassesAudio()
    self.tokenStore = tokenStore
    self.audio = resolvedAudio
    self.dictation = dictation ?? MiniGlassesDictation(audio: resolvedAudio)
    self.http = http
    self.silenceTimeout = silenceTimeout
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
    Self.seedTokenIfNeeded(tokenStore: tokenStore, localTokenSource: localTokenSource, log: log)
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
    cancelSilenceTimer()
    dictation.cancel()
    audio.stopPlayback()
    conversationEpoch += 1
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
      await startTalking()
    } catch {
      phase = .idle
      present(error)
    }
  }

  func startTalking() async {
    lastError = nil
    if sessionID == nil {
      await startSession()
      return
    }
    if phase == .recording, dictation.isListening {
      return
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
      lastHeardThisTurn = ""
      cancelSilenceTimer()
      try dictation.start { [weak self] partial in
        Task { @MainActor in
          self?.handlePartial(partial)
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
    guard phase == .recording else { return }
    guard let sessionID else {
      present(MiniGlassesError.recordingFailed("Start a session first."))
      return
    }
    let epoch = conversationEpoch
    cancelSilenceTimer()
    phase = .sending
    statusText = "Sending…"
    do {
      let spoken = try await dictation.stop()
      guard epoch == conversationEpoch, self.sessionID == sessionID else { return }
      transcript = spoken.rawValue
      if VoiceHangUp.matches(spoken.rawValue) {
        log("Hang-up phrase heard")
        await stopSession()
        return
      }
      let turn = try await client().sendText(sessionID: sessionID, transcript: spoken)
      guard epoch == conversationEpoch, self.sessionID == sessionID else { return }
      if let heard = turn.transcript, !heard.isEmpty {
        transcript = heard
      }
      replyText = turn.replyText ?? ""
      log("Mini reply received")
      phase = .playing
      statusText = "Playing reply"
      do {
        try await audio.play(turn.wav)
      } catch is CancellationError {
        return
      }
      guard epoch == conversationEpoch, self.sessionID == sessionID else { return }
      phase = .ready
      statusText = "Session ready"
      await startTalking()
    } catch {
      dictation.cancel()
      audio.stopPlayback()
      guard epoch == conversationEpoch else { return }
      phase = sessionID == self.sessionID ? .ready : .idle
      present(error)
      if self.sessionID != nil {
        await startTalking()
      }
    }
  }

  func stopSession() async {
    lastError = nil
    conversationEpoch += 1
    cancelSilenceTimer()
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
  }

  private func handlePartial(_ partial: String) {
    transcript = partial
    let trimmed = partial.trimmingCharacters(in: .whitespacesAndNewlines)
    guard phase == .recording, !trimmed.isEmpty else { return }
    guard trimmed != lastHeardThisTurn else { return }
    lastHeardThisTurn = trimmed
    scheduleSilenceAutoSend()
  }

  private func scheduleSilenceAutoSend() {
    cancelSilenceTimer()
    let timeout = silenceTimeout
    silenceTask = Task { @MainActor [weak self] in
      let nanos = UInt64(max(timeout, 0) * 1_000_000_000)
      try? await Task.sleep(nanoseconds: nanos)
      guard !Task.isCancelled else { return }
      await self?.finishTalking()
    }
  }

  private func cancelSilenceTimer() {
    silenceTask?.cancel()
    silenceTask = nil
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

  private static func seedTokenIfNeeded(
    tokenStore: any TokenStore,
    localTokenSource: any LocalTokenSourcing,
    log: (String) -> Void
  ) {
    if ((try? tokenStore.load()) ?? nil) != nil {
      return
    }
    guard let raw = localTokenSource.loadLocalToken() else { return }
    guard let token = try? BearerToken(raw) else { return }
    do {
      try tokenStore.save(token)
      log("Loaded Mini Bearer Token from local config")
    } catch {
      log("Could not seed the Mini Bearer Token from local config")
    }
  }
}
