import AVFoundation
import Foundation
import Speech

protocol MiniGlassesDictating: AnyObject, Sendable {
  var isListening: Bool { get }
  func requestSpeechAccess() async -> Bool
  func start(onPartial: @escaping (String) -> Void) throws
  func stop() async throws -> DictationTranscript
  func cancel()
}

/// On-device dictation from the glasses Bluetooth mic (or iPhone mic).
/// Audio stays on the phone; only the transcript is sent to Stevens-Mini.
final class MiniGlassesDictation: NSObject, MiniGlassesDictating, @unchecked Sendable {
  private let lock = NSLock()
  private let audio: any MiniGlassesAudioPlaying
  private var recognizer: SFSpeechRecognizer?
  private var engine: AVAudioEngine?
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var latestText = ""
  private var lastError: Error?
  private var partialHandler: ((String) -> Void)?

  init(audio: any MiniGlassesAudioPlaying) {
    self.audio = audio
  }

  var isListening: Bool {
    lock.lock()
    defer { lock.unlock() }
    return engine != nil
  }

  func requestSpeechAccess() async -> Bool {
    await withCheckedContinuation { continuation in
      SFSpeechRecognizer.requestAuthorization { status in
        continuation.resume(returning: status == .authorized)
      }
    }
  }

  func start(onPartial: @escaping (String) -> Void) throws {
    try audio.activateSession()
    audio.stopPlayback()
    cancel()

    guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")) ?? SFSpeechRecognizer(),
          recognizer.isAvailable
    else {
      throw MiniGlassesError.speechUnavailable
    }
    guard recognizer.supportsOnDeviceRecognition else {
      throw MiniGlassesError.speechUnavailable
    }

    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.requiresOnDeviceRecognition = true

    let engine = AVAudioEngine()
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else {
      throw MiniGlassesError.recordingFailed("No microphone input is available.")
    }

    input.removeTap(onBus: 0)
    input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
      request.append(buffer)
    }

    lock.lock()
    latestText = ""
    lastError = nil
    partialHandler = onPartial
    self.recognizer = recognizer
    self.request = request
    self.engine = engine
    lock.unlock()

    task = recognizer.recognitionTask(with: request) { [weak self] result, error in
      self?.handleRecognition(result: result, error: error)
    }

    do {
      engine.prepare()
      try engine.start()
    } catch {
      cancel()
      throw MiniGlassesError.recordingFailed(error.localizedDescription)
    }
  }

  func stop() async throws -> DictationTranscript {
    let capture = captureSnapshot()
    capture.engine?.inputNode.removeTap(onBus: 0)
    capture.engine?.stop()
    capture.request?.endAudio()

    let deadline = Date().addingTimeInterval(2.5)
    while Date() < deadline {
      let snapshot = recognitionSnapshot()
      if snapshot.finished {
        if snapshot.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let error = snapshot.error {
          cancel()
          throw MiniGlassesError.recordingFailed(error.localizedDescription)
        }
        break
      }
      try await Task.sleep(nanoseconds: 80_000_000)
    }

    let text = recognitionSnapshot().text
    cancel()
    return try DictationTranscript(text)
  }

  private func captureSnapshot() -> (engine: AVAudioEngine?, request: SFSpeechAudioBufferRecognitionRequest?) {
    lock.lock()
    defer { lock.unlock() }
    return (engine, request)
  }

  private func recognitionSnapshot() -> (text: String, error: Error?, finished: Bool) {
    lock.lock()
    defer { lock.unlock() }
    let finished = task == nil || task?.state == .completed || task?.state == .canceling
    return (latestText, lastError, finished)
  }

  func cancel() {
    lock.lock()
    let currentEngine = engine
    let currentTask = task
    engine = nil
    request = nil
    task = nil
    recognizer = nil
    partialHandler = nil
    lock.unlock()

    currentEngine?.inputNode.removeTap(onBus: 0)
    currentEngine?.stop()
    currentTask?.cancel()
  }

  private func handleRecognition(result: SFSpeechRecognitionResult?, error: Error?) {
    if let result {
      let text = result.bestTranscription.formattedString
      lock.lock()
      latestText = text
      let handler = partialHandler
      lock.unlock()
      handler?(text)
      return
    }
    if let error {
      lock.lock()
      lastError = error
      lock.unlock()
    }
  }
}
