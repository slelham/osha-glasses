import AVFoundation
import Foundation

/// Shared glasses/iPhone audio route and WAV playback.
final class MiniGlassesAudio: @unchecked Sendable {
  private let lock = NSLock()
  private var player: AVAudioPlayer?

  func requestMicrophoneAccess() async -> Bool {
    await withCheckedContinuation { continuation in
      AVAudioApplication.requestRecordPermission { granted in
        continuation.resume(returning: granted)
      }
    }
  }

  func activateSession() throws {
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(
      .playAndRecord,
      mode: .default,
      options: [.allowBluetooth, .allowBluetoothA2DP, .defaultToSpeaker]
    )
    try session.setActive(true, options: [])
  }

  func play(_ wav: PlayableWAV) throws {
    try activateSession()
    stopPlayback()
    do {
      let player = try AVAudioPlayer(data: wav.data)
      player.prepareToPlay()
      guard player.play() else {
        throw MiniGlassesError.playbackFailed("The reply WAV would not play.")
      }
      lock.lock()
      self.player = player
      lock.unlock()
    } catch let error as MiniGlassesError {
      throw error
    } catch {
      throw MiniGlassesError.playbackFailed(error.localizedDescription)
    }
  }

  func stopPlayback() {
    lock.lock()
    player?.stop()
    player = nil
    lock.unlock()
  }
}
