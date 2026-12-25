import Foundation
import MWDATCore
import Observation
import UIKit

/// Listens for "Hey Meta, start Jarvis" and starts Mini Glasses Relay
/// (primary) or the Grok Bot Shortcut (secondary).
///
/// The voice-channel handling follows Meta's BirdSpotter sample for DAT 1.2.0
/// (samples/BirdSpotter/BirdSpotter/Data/Dat/DatGlassesVoiceRepository.swift):
/// wait until the app is registered with Meta AI, open a VoiceInvocationsStream on
/// the best-connected glasses, answer every LaunchApp straight away, and reopen the
/// channel whenever it drops.
@MainActor
@Observable
final class OshaLauncher {
  nonisolated static let shortcutNameKey = "shortcutName"
  nonisolated static let defaultShortcutName = "Call Jarvis"

  @ObservationIgnored weak var mini: MiniGlassesController?
  @ObservationIgnored var sdkReady = true

  private(set) var registration: RegistrationState = .unavailable
  private(set) var glassesStatus = "Looking for your glasses…"
  private(set) var channelStatus = "Starting…"
  private(set) var events: [String] = []

  @ObservationIgnored private var started = false
  @ObservationIgnored private var pendingCall = false
  @ObservationIgnored private var stream: VoiceInvocationsStream?
  @ObservationIgnored private var listeningOn: DeviceIdentifier?

  /// Shortest and longest wait before reopening a dropped voice channel.
  private static let reopenFloorNanos: UInt64 = 500_000_000
  private static let reopenCeilingNanos: UInt64 = 30_000_000_000

  // MARK: - Called by the app

  func start() {
    guard !started else { return }
    started = true
    log("Jarvis started")
    guard sdkReady else {
      log("Skipping Meta SDK startup")
      return
    }
    Task { await self.watchRegistration() }
    Task { await self.runVoiceChannel() }
  }

  /// Opens Meta AI so you can approve Jarvis. Needs Developer Mode on in Meta AI.
  func register() {
    guard sdkReady else {
      log("Meta SDK is unavailable")
      return
    }
    log("Opening Meta AI to connect…")
    Task {
      do {
        try await Wearables.shared.startRegistration()
      } catch {
        self.log("Couldn't start the Meta AI connection: \(error)")
      }
    }
  }

  func handleOpenURL(_ url: URL) {
    guard sdkReady else { return }
    log("Opened by link (\(url.scheme ?? "unknown")://)")
    Task {
      do {
        _ = try await Wearables.shared.handleUrl(url)
      } catch {
        self.log("Meta AI link note: \(error)")
      }
    }
  }

  func appBecameActive() {
    guard pendingCall else { return }
    pendingCall = false
    beginPrimaryTalkPath()
  }

  /// Runs the Shortcuts shortcut that starts the Grok Bot voice chat.
  func callOsha() {
    let saved = UserDefaults.standard.string(forKey: Self.shortcutNameKey)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let name = (saved?.isEmpty ?? true) ? Self.defaultShortcutName : (saved ?? Self.defaultShortcutName)

    var components = URLComponents()
    components.scheme = "shortcuts"
    components.host = "run-shortcut"
    components.queryItems = [URLQueryItem(name: "name", value: name)]
    guard let url = components.url else {
      log("That shortcut name can't be used")
      return
    }

    log("Running shortcut “\(name)”")
    Task {
      let opened = await UIApplication.shared.open(url)
      if !opened {
        self.log("iOS wouldn't open the Shortcuts app")
      }
    }
  }

  nonisolated static func label(for state: RegistrationState) -> String {
    switch state {
    case .registered: return "Connected"
    case .registering: return "Finishing in Meta AI…"
    case .available: return "Not connected yet"
    case .unavailable: return "Unavailable (is Meta AI installed?)"
    }
  }

  func log(_ message: String) {
    let time = Date().formatted(date: .omitted, time: .standard)
    events.insert("\(time)  \(message)", at: 0)
    if events.count > 40 {
      events.removeLast(events.count - 40)
    }
    print("[Jarvis] \(message)")
  }

  // MARK: - Registration

  private func watchRegistration() async {
    registration = Wearables.shared.registrationState
    log("Meta AI: \(Self.label(for: registration))")
    for await state in Wearables.shared.registrationStateStream() {
      registration = state
      log("Meta AI: \(Self.label(for: state))")
    }
  }

  /// Meta AI only routes a launch to a registered app, so the channel waits for that.
  private func awaitRegistered() async {
    if Wearables.shared.registrationState == .registered { return }
    channelStatus = "Waiting for you to connect to Meta AI"
    for await state in Wearables.shared.registrationStateStream() where state == .registered {
      return
    }
  }

  // MARK: - Voice channel

  private func runVoiceChannel() async {
    var reopenDelay = Self.reopenFloorNanos
    while !Task.isCancelled {
      await awaitRegistered()
      if Task.isCancelled { break }

      let opened = Date()
      let dropped = await listenOnce()
      if !dropped { break }

      // A channel that stayed up for a while is healthy; start the backoff over.
      if Date().timeIntervalSince(opened) > 60 {
        reopenDelay = Self.reopenFloorNanos
      }
      channelStatus = "Reconnecting…"
      try? await Task.sleep(nanoseconds: reopenDelay)
      reopenDelay = min(reopenDelay * 2, Self.reopenCeilingNanos)
    }
  }

  /// One lease of the voice channel. Returns true when it dropped and should reopen.
  private func listenOnce() async -> Bool {
    let stream: VoiceInvocationsStream
    do {
      stream = try VoiceInvocationsStream(wearables: Wearables.shared)
    } catch {
      log("Voice channel wouldn't open: \(error)")
      return true
    }
    self.stream = stream
    channelStatus = "Waiting for your glasses"

    let (drops, dropSignal) = AsyncStream<Void>.makeStream()
    let tokens = ListenerTokenBag()

    stream.invocationsPublisher.listen { [weak self] invocation in
      guard let self else { return }
      Task { @MainActor in
        await self.answer(invocation)
      }
    }.store(in: tokens)

    // A drop arrives here rather than by a stream ending, so it ends the lease.
    stream.errorPublisher.listen { [weak self] error in
      dropSignal.yield()
      guard let self else { return }
      let reason = String(describing: error)
      Task { @MainActor in
        self.log("Voice channel dropped: \(reason)")
      }
    }.store(in: tokens)

    ensureListening()

    let dropped = await withTaskGroup(of: Bool.self) { group in
      // Follow the glasses list and each pair's link, and (re)start the channel on
      // the best pair whenever anything changes. At a cold start the glasses show up
      // a moment before their link is ready, so a single start attempt isn't enough.
      group.addTask { @MainActor [weak self] in
        var linkTokens: [any AnyListenerToken] = []
        for await identifiers in Wearables.shared.devicesStream() {
          for token in linkTokens {
            await token.cancel()
          }
          linkTokens.removeAll()

          self?.ensureListening()

          for identifier in identifiers {
            guard let device = Wearables.shared.deviceForIdentifier(identifier) else { continue }
            let token = device.addLinkStateListener { [weak self] _ in
              guard let self else { return }
              Task { @MainActor in
                self.ensureListening()
              }
            }
            linkTokens.append(token)
          }
        }
        for token in linkTokens {
          await token.cancel()
        }
        return false
      }

      group.addTask {
        for await _ in drops {
          return true
        }
        return false
      }

      let first = await group.next() ?? false
      group.cancelAll()
      return first
    }

    if listeningOn != nil {
      stream.stop()
    }
    self.stream = nil
    listeningOn = nil
    await tokens.cancelAll()
    return dropped
  }

  /// Starts the channel on the best pair of glasses, or moves it there.
  private func ensureListening() {
    refreshGlassesStatus()
    guard let stream else { return }
    guard let preferred = preferredDevice(), preferred.identifier != listeningOn else { return }

    if listeningOn != nil {
      stream.stop()
    }
    listeningOn = nil
    do {
      try stream.start(deviceIdentifier: preferred.identifier)
      listeningOn = preferred.identifier
      channelStatus = "Listening for “Hey Meta, start Jarvis”"
      log("Listening on \(preferred.nameOrId())")
    } catch {
      // Left empty on purpose: the next glasses or link change tries again.
      channelStatus = "Glasses not ready yet"
      log("Couldn't listen on \(preferred.nameOrId()) yet: \(error)")
    }
  }

  private func answer(_ invocation: any VoiceInvocation) async {
    guard let launch = invocation as? LaunchApp else {
      log("Ignored a voice request Jarvis doesn't handle")
      return
    }

    log("“Hey Meta” launch received")
    // Meta AI waits on this reply and says the app isn't responding without it,
    // so answer first and act second.
    let delivered = await launch.responseHandle.sendSuccess(actionOutput: nil)
    if !delivered {
      log("Meta AI didn't get the reply (starting Jarvis anyway)")
    }

    // Give the hand-off from Meta AI a moment to settle before switching apps.
    try? await Task.sleep(nanoseconds: 400_000_000)
    if UIApplication.shared.applicationState == .active {
      beginPrimaryTalkPath()
    } else {
      pendingCall = true
      log("Will start Jarvis as soon as the app comes forward")
    }
  }

  /// Mini Glasses Relay is primary. The Grok Bot Shortcut stays available as a fallback.
  func beginPrimaryTalkPath() {
    if mini?.isMiniPrimary == true {
      log("Starting Mini Glasses Relay")
      Task { await self.mini?.handleVoiceLaunch() }
    } else {
      callOsha()
    }
  }

  // MARK: - Glasses

  private func preferredDevice() -> Device? {
    let devices = Wearables.shared.devices.compactMap {
      Wearables.shared.deviceForIdentifier($0)
    }
    return devices.min { Self.rank($0) < Self.rank($1) }
  }

  /// Same ranking as BirdSpotter: connected and worn first, then connected, then compatible.
  private static func rank(_ device: Device) -> Int {
    if device.linkState == .connected && device.donState == .donned { return 0 }
    if device.linkState == .connected { return 1 }
    if device.compatibility() == .compatible { return 2 }
    return 3
  }

  private func refreshGlassesStatus() {
    guard let device = preferredDevice() else {
      glassesStatus = "No glasses found in Meta AI"
      return
    }
    switch device.linkState {
    case .connected:
      glassesStatus = "\(device.nameOrId()) connected"
    case .connecting:
      glassesStatus = "\(device.nameOrId()) connecting…"
    case .disconnected:
      glassesStatus = "\(device.nameOrId()) not connected"
    }
  }
}
