import XCTest
@testable import Osha

final class MiniGlassesConversationTests: XCTestCase {
  func testHangUpPhrasesAreCaseInsensitiveAndIgnorePunctuation() {
    XCTAssertTrue(VoiceHangUp.matches("stop"))
    XCTAssertTrue(VoiceHangUp.matches(" Stop. "))
    XCTAssertTrue(VoiceHangUp.matches("GOODBYE!"))
    XCTAssertTrue(VoiceHangUp.matches("Bye"))
    XCTAssertTrue(VoiceHangUp.matches("bye, Jarvis!"))
    XCTAssertTrue(VoiceHangUp.matches("End session."))
    XCTAssertTrue(VoiceHangUp.matches("Hang up?"))
    XCTAssertFalse(VoiceHangUp.matches("please stop"))
    XCTAssertFalse(VoiceHangUp.matches("what time is it"))
    XCTAssertFalse(VoiceHangUp.matches(""))
  }

  func testSilenceTimeoutIsAboutOnePointTwoSeconds() {
    XCTAssertEqual(MiniGlassesConversation.silenceTimeout, 1.2, accuracy: 0.001)
  }

  @MainActor
  func testLocalTokenSeedsEmptyKeychainOnce() throws {
    let store = MemoryTokenStore()
    let mini = MiniGlassesController(
      tokenStore: store,
      audio: FakeAudio(),
      dictation: FakeDictation(),
      http: ConversationHTTP(),
      localTokenSource: FakeLocalTokenSource(token: "seed-token-value")
    )
    XCTAssertTrue(mini.hasSavedToken)
    XCTAssertEqual(try store.load()?.rawValue, "seed-token-value")
  }

  @MainActor
  func testLocalTokenDoesNotOverwriteSavedKeychainToken() throws {
    let store = MemoryTokenStore()
    try store.save(try BearerToken("already-saved"))
    let mini = MiniGlassesController(
      tokenStore: store,
      audio: FakeAudio(),
      dictation: FakeDictation(),
      http: ConversationHTTP(),
      localTokenSource: FakeLocalTokenSource(token: "seed-token-value")
    )
    XCTAssertTrue(mini.hasSavedToken)
    XCTAssertEqual(try store.load()?.rawValue, "already-saved")
  }

  @MainActor
  func testMissingLocalTokenLeavesKeychainEmpty() throws {
    let store = MemoryTokenStore()
    let mini = MiniGlassesController(
      tokenStore: store,
      audio: FakeAudio(),
      dictation: FakeDictation(),
      http: ConversationHTTP(),
      localTokenSource: FakeLocalTokenSource(token: nil)
    )
    XCTAssertFalse(mini.hasSavedToken)
    XCTAssertNil(try store.load())
  }

  func testGitignoreKeepsLocalTokenOutOfGit() throws {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    let gitignore = try String(contentsOf: root.appendingPathComponent(".gitignore"), encoding: .utf8)
    XCTAssertTrue(gitignore.contains("Config/LocalToken.txt"))
  }

  @MainActor
  func testSilenceAutoSendsWithoutManualSend() async throws {
    let env = try await ConversationHarness.started(silenceTimeout: 0.08)
    env.dictation.emit("what time is it")
    try await env.waitUntil(timeout: 1.0) { env.http.sentTexts == ["what time is it"] }
    XCTAssertEqual(env.http.sentTexts, ["what time is it"])
    XCTAssertEqual(env.mini.phase, .playing)
    env.audio.finishPlayback()
    try await env.waitUntil(timeout: 1.0) { env.mini.phase == .recording }
    XCTAssertEqual(env.dictation.startCount, 2)
  }

  @MainActor
  func testSilenceTimerResetsWhenSpeechContinues() async throws {
    let env = try await ConversationHarness.started(silenceTimeout: 0.12)
    env.dictation.emit("what")
    try await Task.sleep(nanoseconds: 50_000_000)
    env.dictation.emit("what time is it")
    try await Task.sleep(nanoseconds: 50_000_000)
    XCTAssertTrue(env.http.sentTexts.isEmpty)
    try await env.waitUntil(timeout: 1.0) { env.http.sentTexts == ["what time is it"] }
    env.audio.finishPlayback()
  }

  @MainActor
  func testEmptySpeechDoesNotAutoSend() async throws {
    let env = try await ConversationHarness.started(silenceTimeout: 0.08)
    env.dictation.emit("   ")
    try await Task.sleep(nanoseconds: 200_000_000)
    XCTAssertTrue(env.http.sentTexts.isEmpty)
    XCTAssertEqual(env.mini.phase, .recording)
  }

  @MainActor
  func testHangUpPhraseStopsSessionWithoutSending() async throws {
    let env = try await ConversationHarness.started(silenceTimeout: 0.08)
    env.dictation.emit("Goodbye!")
    try await env.waitUntil(timeout: 1.0) { env.mini.sessionID == nil }
    XCTAssertTrue(env.http.sentTexts.isEmpty)
    XCTAssertEqual(env.http.stopCount, 1)
    XCTAssertEqual(env.mini.phase, .idle)
    XCTAssertEqual(env.dictation.startCount, 1)
  }

  @MainActor
  func testMultiTurnLoopListensAgainAfterPlayback() async throws {
    let env = try await ConversationHarness.started(silenceTimeout: 0.08)
    env.dictation.emit("first turn")
    try await env.waitUntil(timeout: 1.0) { env.http.sentTexts == ["first turn"] }
    XCTAssertEqual(env.mini.phase, .playing)
    XCTAssertFalse(env.dictation.isListening)
    env.audio.finishPlayback()
    try await env.waitUntil(timeout: 1.0) { env.mini.phase == .recording }

    env.dictation.emit("second turn")
    try await env.waitUntil(timeout: 1.0) { env.http.sentTexts == ["first turn", "second turn"] }
    env.audio.finishPlayback()
    try await env.waitUntil(timeout: 1.0) { env.mini.phase == .recording }
    XCTAssertEqual(env.dictation.startCount, 3)
    XCTAssertEqual(env.mini.sessionID?.rawValue, "session_1")
  }

  @MainActor
  func testStopDuringPlaybackDoesNotListenAgain() async throws {
    let env = try await ConversationHarness.started(silenceTimeout: 0.08)
    env.dictation.emit("hello there")
    try await env.waitUntil(timeout: 1.0) { env.mini.phase == .playing }
    await env.mini.stopSession()
    try await Task.sleep(nanoseconds: 150_000_000)
    XCTAssertNil(env.mini.sessionID)
    XCTAssertEqual(env.mini.phase, .idle)
    XCTAssertEqual(env.dictation.startCount, 1)
    XCTAssertEqual(env.http.stopCount, 1)
  }

}

@MainActor
private struct ConversationHarness {
  let mini: MiniGlassesController
  let dictation: FakeDictation
  let audio: FakeAudio
  let http: ConversationHTTP

  static func started(silenceTimeout: TimeInterval) async throws -> ConversationHarness {
    let store = MemoryTokenStore()
    try store.save(try BearerToken("test-token"))
    let dictation = FakeDictation()
    let audio = FakeAudio()
    let http = ConversationHTTP()
    let mini = MiniGlassesController(
      tokenStore: store,
      audio: audio,
      dictation: dictation,
      http: http,
      localTokenSource: FakeLocalTokenSource(token: nil),
      silenceTimeout: silenceTimeout
    )
    await mini.startSession()
    XCTAssertEqual(mini.phase, .recording)
    XCTAssertEqual(mini.sessionID?.rawValue, "session_1")
    return ConversationHarness(mini: mini, dictation: dictation, audio: audio, http: http)
  }

  func waitUntil(timeout: TimeInterval, predicate: @escaping () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if predicate() { return }
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    XCTFail("timed out waiting for condition; phase=\(mini.phase) texts=\(http.sentTexts)")
  }
}

private final class FakeDictation: MiniGlassesDictating, @unchecked Sendable {
  private let lock = NSLock()
  private var handler: ((String) -> Void)?
  private var latest = ""
  private(set) var startCount = 0
  private var listening = false

  var isListening: Bool {
    lock.lock()
    defer { lock.unlock() }
    return listening
  }

  func requestSpeechAccess() async -> Bool { true }

  func start(onPartial: @escaping (String) -> Void) throws {
    lock.lock()
    handler = onPartial
    latest = ""
    listening = true
    startCount += 1
    lock.unlock()
  }

  func emit(_ text: String) {
    lock.lock()
    latest = text
    let handler = self.handler
    lock.unlock()
    handler?(text)
  }

  func stop() async throws -> DictationTranscript {
    try DictationTranscript(takeLatestAndStop())
  }

  private func takeLatestAndStop() -> String {
    lock.lock()
    listening = false
    handler = nil
    let text = latest
    lock.unlock()
    return text
  }

  func cancel() {
    lock.lock()
    listening = false
    handler = nil
    lock.unlock()
  }
}

private final class FakeAudio: MiniGlassesAudioPlaying, @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<Void, Error>?

  func requestMicrophoneAccess() async -> Bool { true }
  func activateSession() throws {}

  func play(_ wav: PlayableWAV) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      storeContinuation(continuation)
    }
  }

  private func storeContinuation(_ continuation: CheckedContinuation<Void, Error>) {
    lock.lock()
    self.continuation = continuation
    lock.unlock()
  }

  func finishPlayback() {
    lock.lock()
    let continuation = self.continuation
    self.continuation = nil
    lock.unlock()
    continuation?.resume()
  }

  func stopPlayback() {
    lock.lock()
    let continuation = self.continuation
    self.continuation = nil
    lock.unlock()
    continuation?.resume(throwing: CancellationError())
  }
}

private struct FakeLocalTokenSource: LocalTokenSourcing {
  var token: String?
  func loadLocalToken() -> String? { token }
}

private final class ConversationHTTP: GlassesHTTPPerforming, @unchecked Sendable {
  private let lock = NSLock()
  private(set) var sentTexts: [String] = []
  private(set) var stopCount = 0

  private func appendSentText(_ text: String) {
    lock.lock()
    sentTexts.append(text)
    lock.unlock()
  }

  private func incrementStopCount() {
    lock.lock()
    stopCount += 1
    lock.unlock()
  }

  func data(for request: URLRequest) async throws -> (Data, URLResponse) {
    let path = request.url?.path ?? ""
    switch path {
    case "/glasses/status":
      let body = Data(#"{"enabled":true,"mode":"glasses"}"#.utf8)
      return (body, conversationResponse(url: request.url!, status: 200))
    case "/glasses/trigger":
      let body = Data(#"{"ok":true,"session_id":"session_1","deduplicated":false}"#.utf8)
      return (body, conversationResponse(url: request.url!, status: 200))
    case "/glasses/sessions/session_1/audio":
      let json = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: String]) ?? [:]
      let text = json["text"] ?? ""
      appendSentText(text)
      let wav = WAVCodec.encodePCM16kMono(Data(repeating: 1, count: 64))
      return (
        wav,
        conversationResponse(
          url: request.url!,
          status: 200,
          headers: [
            "Content-Type": "audio/wav",
            "X-Transcript": text,
            "X-Reply-Text": "ok",
          ]
        )
      )
    case "/glasses/stop":
      incrementStopCount()
      let body = Data(#"{"ok":true,"session_id":"session_1","stopped":true}"#.utf8)
      return (body, conversationResponse(url: request.url!, status: 200))
    default:
      throw MiniGlassesError.transport("unexpected path \(path)")
    }
  }
}

private func conversationResponse(
  url: URL,
  status: Int,
  headers: [String: String] = [:]
) -> HTTPURLResponse {
  HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
}
