import Foundation

/// User-facing app name. Meta matches this against “Hey Meta, start Jarvis”.
enum AppCopy {
  static let displayName = "Jarvis"
  static let heyMetaStart = "Hey Meta, start Jarvis"
  static let heyMetaOpen = "Hey Meta, open the Jarvis app"
  static let grokBotApp = "Grok Bot"
}

enum GlassesClientMode: String, Equatable, Hashable, Sendable {
  case miniRelay
  case grokBotShortcut
}

enum GlassesAudioFormat {
  static let sampleRate: Double = 16_000
  static let channelCount: UInt32 = 1
  static let bitsPerSample: UInt16 = 16
  static let bytesPerSample: UInt16 = 2
  static let maxWAVBytes = 4_194_304
  static let maxRecordSeconds: TimeInterval = 45
}

enum GlassesAPIPath {
  static let status = "/glasses/status"
  static let trigger = "/glasses/trigger"
  static let stop = "/glasses/stop"

  static func sessionAudio(_ sessionID: GlassesSessionID) -> String {
    "/glasses/sessions/\(sessionID.rawValue)/audio"
  }
}

enum MiniGlassesDefaults {
  static let serverURLString = "https://grok-mini.taildcf19f.ts.net"
  static let botName = "jarvis"
  static let triggerSource = "ios-glasses"
  static let serverURLKey = "miniGlasses.serverURL"
  static let botNameKey = "miniGlasses.botName"
  static let modeKey = "miniGlasses.mode"
  static let keychainService = "dev.lelham.osha-glasses.mini"
  static let keychainAccount = "bearer-token"
}

enum MiniGlassesError: Error, Equatable, LocalizedError {
  case invalidServerURL
  case insecureServerURL
  case invalidBotName
  case invalidSessionID
  case missingToken
  case invalidToken
  case invalidWAV
  case wavTooLarge
  case unauthorized
  case glassesDisabled
  case cooldown(remainingSeconds: Double, activeSessionID: String?)
  case httpStatus(Int, String)
  case decoding
  case transport(String)
  case recordingFailed(String)
  case playbackFailed(String)
  case microphoneDenied
  case speechDenied
  case speechUnavailable
  case emptyTranscript
  case invalidTranscript

  var errorDescription: String? {
    switch self {
    case .invalidServerURL:
      return "Server URL must be a valid HTTPS address."
    case .insecureServerURL:
      return "Server URL must use HTTPS."
    case .invalidBotName:
      return "Bot name must be 1–64 characters."
    case .invalidSessionID:
      return "The Mini returned an unusable session id."
    case .missingToken:
      return "Save a Bearer Token in Settings first."
    case .invalidToken:
      return "Bearer Token is empty."
    case .invalidWAV:
      return "Audio must be a WAV file."
    case .wavTooLarge:
      return "That recording is too large to send."
    case .unauthorized:
      return "The Mini rejected the Bearer Token."
    case .glassesDisabled:
      return "Glasses Client Mode is disabled on the Mini."
    case .cooldown(let remaining, _):
      return String(format: "Wait %.0f seconds before starting another session.", remaining.rounded(.up))
    case .httpStatus(let code, let message):
      return "Mini returned \(code): \(message)"
    case .decoding:
      return "The Mini sent a response this app could not read."
    case .transport(let message):
      return message
    case .recordingFailed(let message):
      return message
    case .playbackFailed(let message):
      return message
    case .microphoneDenied:
      return "Microphone access is required to talk through the glasses."
    case .speechDenied:
      return "Speech recognition access is required for on-device dictation."
    case .speechUnavailable:
      return "On-device speech recognition is unavailable on this iPhone."
    case .emptyTranscript:
      return "No speech was recognized."
    case .invalidTranscript:
      return "Recognized speech is empty or too long to send."
    }
  }
}

/// HTTPS origin only. Rejects http, credentials in the URL, and empty hosts.
struct HTTPSServerURL: Equatable, Sendable {
  let url: URL

  init(_ raw: String) throws {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard var components = URLComponents(string: trimmed),
          let scheme = components.scheme?.lowercased(),
          let host = components.host,
          !host.isEmpty
    else {
      throw MiniGlassesError.invalidServerURL
    }
    guard scheme == "https" else {
      throw MiniGlassesError.insecureServerURL
    }
    if components.user != nil || components.password != nil {
      throw MiniGlassesError.invalidServerURL
    }
    components.scheme = "https"
    components.fragment = nil
    guard let url = components.url else {
      throw MiniGlassesError.invalidServerURL
    }
    self.url = url
  }

  static var `default`: HTTPSServerURL {
    try! HTTPSServerURL(MiniGlassesDefaults.serverURLString)
  }

  func endpoint(path: String) throws -> URL {
    guard path.hasPrefix("/"), !path.contains("..") else {
      throw MiniGlassesError.invalidServerURL
    }
    guard let resolved = URL(string: path, relativeTo: url)?.absoluteURL else {
      throw MiniGlassesError.invalidServerURL
    }
    guard resolved.scheme?.lowercased() == "https" else {
      throw MiniGlassesError.insecureServerURL
    }
    return resolved
  }
}

/// Bot name sent as `bot` on `/glasses/trigger`. Server limit is 64 characters.
struct BotName: Equatable, Sendable {
  static let maxLength = 64
  let rawValue: String

  init(_ raw: String) throws {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.count <= Self.maxLength else {
      throw MiniGlassesError.invalidBotName
    }
    if trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
      throw MiniGlassesError.invalidBotName
    }
    self.rawValue = trimmed
  }

  static var `default`: BotName {
    try! BotName(MiniGlassesDefaults.botName)
  }
}

/// Session ids from the Mini match `[A-Za-z0-9_-]{1,64}`.
struct GlassesSessionID: Equatable, Hashable, Sendable {
  let rawValue: String

  init(_ raw: String) throws {
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
    guard (1...64).contains(raw.count),
          raw.unicodeScalars.allSatisfy({ allowed.contains($0) })
    else {
      throw MiniGlassesError.invalidSessionID
    }
    self.rawValue = raw
  }
}

/// Bearer token kept in memory only after a Keychain read. Never logs its value.
struct BearerToken: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
  let rawValue: String

  init(_ raw: String) throws {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw MiniGlassesError.invalidToken
    }
    if trimmed.contains(where: { $0.isNewline }) {
      throw MiniGlassesError.invalidToken
    }
    self.rawValue = trimmed
  }

  var authorizationHeaderValue: String { "Bearer \(rawValue)" }
  var description: String { "BearerToken(<redacted>)" }
  var debugDescription: String { description }
}

/// Canonical 16 kHz mono 16-bit PCM WAV kept as an optional upload helper.
struct GlassesWAV: Equatable, Sendable {
  let data: Data

  init(data: Data) throws {
    guard data.count <= GlassesAudioFormat.maxWAVBytes else {
      throw MiniGlassesError.wavTooLarge
    }
    guard WAVCodec.isCanonicalGlassesWAV(data) else {
      throw MiniGlassesError.invalidWAV
    }
    self.data = data
  }

  static func fromPCM16kMono(_ pcm: Data) throws -> GlassesWAV {
    try GlassesWAV(data: WAVCodec.encodePCM16kMono(pcm))
  }
}

/// Reply WAV from the Mini. Playback accepts any RIFF/WAVE the Daniel voice returns.
struct PlayableWAV: Equatable, Sendable {
  let data: Data

  init(data: Data) throws {
    guard data.count <= GlassesAudioFormat.maxWAVBytes else {
      throw MiniGlassesError.wavTooLarge
    }
    guard WAVCodec.isRIFFWAVE(data) else {
      throw MiniGlassesError.invalidWAV
    }
    self.data = data
  }
}

/// On-device dictation text posted as JSON to `/glasses/sessions/<id>/audio`.
struct DictationTranscript: Equatable, Sendable {
  static let maxLength = 1000
  let rawValue: String

  init(_ raw: String) throws {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw MiniGlassesError.emptyTranscript
    }
    guard trimmed.count <= Self.maxLength else {
      throw MiniGlassesError.invalidTranscript
    }
    self.rawValue = trimmed
  }
}

enum WAVCodec {
  static func isRIFFWAVE(_ data: Data) -> Bool {
    guard data.count >= 12 else { return false }
    return data.starts(with: Data("RIFF".utf8)) && data.subdata(in: 8..<12) == Data("WAVE".utf8)
  }

  static func isCanonicalGlassesWAV(_ data: Data) -> Bool {
    guard isRIFFWAVE(data), data.count >= 44 else { return false }
    guard let format = parseFormat(data) else { return false }
    return format.audioFormat == 1
      && format.channels == 1
      && format.sampleRate == 16_000
      && format.bitsPerSample == 16
  }

  static func encodePCM16kMono(_ pcm: Data) -> Data {
    let dataSize = UInt32(pcm.count)
    let riffSize = 36 + dataSize
    var out = Data()
    out.append(contentsOf: "RIFF".utf8)
    out.append(littleEndian: riffSize)
    out.append(contentsOf: "WAVE".utf8)
    out.append(contentsOf: "fmt ".utf8)
    out.append(littleEndian: UInt32(16))
    out.append(littleEndian: UInt16(1))
    out.append(littleEndian: UInt16(1))
    out.append(littleEndian: UInt32(16_000))
    out.append(littleEndian: UInt32(16_000 * 2))
    out.append(littleEndian: UInt16(2))
    out.append(littleEndian: UInt16(16))
    out.append(contentsOf: "data".utf8)
    out.append(littleEndian: dataSize)
    out.append(pcm)
    return out
  }

  struct Format: Equatable {
    var audioFormat: UInt16
    var channels: UInt16
    var sampleRate: UInt32
    var bitsPerSample: UInt16
  }

  static func parseFormat(_ data: Data) -> Format? {
    var offset = 12
    while offset + 8 <= data.count {
      let chunkID = data.subdata(in: offset..<(offset + 4))
      let chunkSize = Int(readUInt32(data, offset + 4))
      let body = offset + 8
      if chunkID == Data("fmt ".utf8), body + 16 <= data.count {
        return Format(
          audioFormat: readUInt16(data, body),
          channels: readUInt16(data, body + 2),
          sampleRate: readUInt32(data, body + 4),
          bitsPerSample: readUInt16(data, body + 14)
        )
      }
      let advance = 8 + chunkSize + (chunkSize % 2)
      if advance <= 0 { return nil }
      offset += advance
    }
    return nil
  }

  private static func readUInt16(_ data: Data, _ offset: Int) -> UInt16 {
    UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
  }

  private static func readUInt32(_ data: Data, _ offset: Int) -> UInt32 {
    UInt32(data[offset])
      | (UInt32(data[offset + 1]) << 8)
      | (UInt32(data[offset + 2]) << 16)
      | (UInt32(data[offset + 3]) << 24)
  }
}

private extension Data {
  mutating func append(littleEndian value: UInt16) {
    var value = value.littleEndian
    Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) }
  }

  mutating func append(littleEndian value: UInt32) {
    var value = value.littleEndian
    Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) }
  }
}

struct GlassesStatus: Equatable, Sendable, Decodable {
  var enabled: Bool
  var mode: String?
  var triggerBackend: String?
  var audioRelayBackend: String?
  var cooldownSec: Double?
  var cooldownRemainingSec: Double?

  enum CodingKeys: String, CodingKey {
    case enabled
    case mode
    case triggerBackend = "trigger_backend"
    case audioRelayBackend = "audio_relay_backend"
    case cooldownSec = "cooldown_sec"
    case cooldownRemainingSec = "cooldown_remaining_sec"
  }
}

struct GlassesTriggerRequest: Equatable, Sendable, Encodable {
  var source: String
  var bot: String

  static func iosGlasses(bot: BotName) -> GlassesTriggerRequest {
    GlassesTriggerRequest(source: MiniGlassesDefaults.triggerSource, bot: bot.rawValue)
  }
}

struct GlassesTriggerResponse: Equatable, Sendable, Decodable {
  var ok: Bool?
  var sessionID: String
  var deduplicated: Bool?
  var bot: String?
  var source: String?

  enum CodingKeys: String, CodingKey {
    case ok
    case sessionID = "session_id"
    case deduplicated
    case bot
    case source
  }

  func parsedSessionID() throws -> GlassesSessionID {
    try GlassesSessionID(sessionID)
  }
}

struct GlassesStopRequest: Equatable, Sendable, Encodable {
  var sessionID: String

  enum CodingKeys: String, CodingKey {
    case sessionID = "session_id"
  }

  init(sessionID: GlassesSessionID) {
    self.sessionID = sessionID.rawValue
  }
}

struct GlassesStopResponse: Equatable, Sendable, Decodable {
  var ok: Bool?
  var sessionID: String?
  var stopped: Bool?

  enum CodingKeys: String, CodingKey {
    case ok
    case sessionID = "session_id"
    case stopped
  }
}

struct GlassesTextTurnRequest: Equatable, Sendable, Encodable {
  var text: String

  init(transcript: DictationTranscript) {
    self.text = transcript.rawValue
  }
}

struct GlassesAudioTurn: Equatable, Sendable {
  var wav: PlayableWAV
  var transcript: String?
  var replyText: String?
}

struct GlassesErrorBody: Equatable, Sendable, Decodable {
  var error: String?
  var detail: String?
  var cooldownRemainingSec: Double?
  var activeSessionID: String?

  enum CodingKeys: String, CodingKey {
    case error
    case detail
    case cooldownRemainingSec = "cooldown_remaining_sec"
    case activeSessionID = "active_session_id"
  }
}

enum GlassesHeader {
  static let transcript = "X-Transcript"
  static let replyText = "X-Reply-Text"
  static let sessionID = "X-Session-Id"
  static let audioSeq = "X-Audio-Seq"
}
