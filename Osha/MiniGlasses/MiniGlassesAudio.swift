import AVFoundation
import Foundation

protocol MiniGlassesAudioPlaying: AnyObject, Sendable {
  func requestMicrophoneAccess() async -> Bool
  func activateSession() throws
  func play(_ wav: PlayableWAV) async throws
  func stopPlayback()
}

/// Shared glasses/iPhone audio route and WAV playback.
final class MiniGlassesAudio: MiniGlassesAudioPlaying, @unchecked Sendable {
  private let playback = PlaybackBox()

  func requestMicrophoneAccess() async -> Bool {
    await withCheckedContinuation { continuation in
      AVAudioApplication.requestRecordPermission { granted in
        continuation.resume(returning: granted)
      }
    }
  }

  func activateSession() throws {
    if Thread.isMainThread {
      var thrown: Error?
      let finished = DispatchSemaphore(value: 0)
      DispatchQueue.global(qos: .userInitiated).async {
        do {
          try Self.activateSessionOffMain()
        } catch {
          thrown = error
        }
        finished.signal()
      }
      finished.wait()
      if let thrown {
        throw thrown
      }
      return
    }
    try Self.activateSessionOffMain()
  }

  private static func activateSessionOffMain() throws {
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(
      .playAndRecord,
      mode: .default,
      options: [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker]
    )
    try session.setActive(true, options: [])
  }

  func play(_ wav: PlayableWAV) async throws {
    try await Task.detached(priority: .userInitiated) {
      try Self.activateSessionOffMain()
    }.value
    stopPlayback()

    let player: AVAudioPlayer
    do {
      player = try AVAudioPlayer(data: wav.data)
    } catch {
      throw MiniGlassesError.playbackFailed(error.localizedDescription)
    }
    player.delegate = playback
    player.prepareToPlay()

    let generation = playback.beginPlayback(player)

    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      let attached = playback.attachPlaybackContinuation(continuation, generation: generation, player: player)
      guard attached else {
        continuation.resume(throwing: CancellationError())
        return
      }
      if !player.play() {
        playback.completePlayback(
          generation: generation,
          result: .failure(MiniGlassesError.playbackFailed("The reply WAV would not play."))
        )
        return
      }
      playback.startWatchdog(player: player, generation: generation)
    }
  }

  func stopPlayback() {
    playback.stopPlayback()
  }
}

/// Holds AVAudioPlayer state off the main actor so delegate callbacks can finish playback.
private final class PlaybackBox: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
  nonisolated(unsafe) private let lock = NSLock()
  nonisolated(unsafe) private var player: AVAudioPlayer?
  nonisolated(unsafe) private var playbackContinuation: CheckedContinuation<Void, Error>?
  nonisolated(unsafe) private var playbackGeneration = 0

  nonisolated func beginPlayback(_ player: AVAudioPlayer) -> Int {
    lock.lock()
    defer { lock.unlock() }
    playbackGeneration += 1
    self.player = player
    return playbackGeneration
  }

  nonisolated func attachPlaybackContinuation(
    _ continuation: CheckedContinuation<Void, Error>,
    generation: Int,
    player: AVAudioPlayer
  ) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard playbackGeneration == generation, self.player === player else {
      return false
    }
    playbackContinuation = continuation
    return true
  }

  nonisolated func stopPlayback() {
    lock.lock()
    playbackGeneration += 1
    let currentPlayer = player
    let continuation = playbackContinuation
    player = nil
    playbackContinuation = nil
    lock.unlock()

    currentPlayer?.stop()
    continuation?.resume(throwing: CancellationError())
  }

  nonisolated func startWatchdog(player: AVAudioPlayer, generation: Int) {
    let duration = max(player.duration, 0.05)
    Task { [weak self] in
      let deadline = Date().addingTimeInterval(duration + 0.75)
      while Date() < deadline {
        try? await Task.sleep(nanoseconds: 40_000_000)
        guard let self else { return }
        if self.currentGeneration(for: player) != generation {
          return
        }
        if !player.isPlaying {
          self.completePlayback(generation: generation, result: .success(()))
          return
        }
      }
      self?.completePlayback(
        generation: generation,
        result: .failure(MiniGlassesError.playbackFailed("The reply WAV did not finish playing."))
      )
    }
  }

  nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    guard let generation = currentGeneration(for: player) else { return }
    if flag {
      completePlayback(generation: generation, result: .success(()))
    } else {
      completePlayback(
        generation: generation,
        result: .failure(MiniGlassesError.playbackFailed("The reply WAV stopped before it finished."))
      )
    }
  }

  nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
    guard let generation = currentGeneration(for: player) else { return }
    completePlayback(
      generation: generation,
      result: .failure(
        MiniGlassesError.playbackFailed(error?.localizedDescription ?? "The reply WAV could not be decoded.")
      )
    )
  }

  nonisolated private func currentGeneration(for player: AVAudioPlayer) -> Int? {
    lock.lock()
    defer { lock.unlock() }
    guard self.player === player else { return nil }
    return playbackGeneration
  }

  nonisolated func completePlayback(generation: Int, result: Result<Void, Error>) {
    lock.lock()
    guard playbackGeneration == generation else {
      lock.unlock()
      return
    }
    let continuation = playbackContinuation
    playbackContinuation = nil
    player = nil
    lock.unlock()

    switch result {
    case .success:
      continuation?.resume()
    case .failure(let error):
      continuation?.resume(throwing: error)
    }
  }
}
