import Foundation

enum MiniGlassesConversation {
  /// Pause after the last recognized speech before a turn is sent automatically.
  static let silenceTimeout: TimeInterval = 1.2
}

/// Ends a Mini session when the whole utterance is a hang-up phrase.
enum VoiceHangUp {
  static let phrases: Set<String> = [
    "stop",
    "goodbye",
    "bye",
    "bye jarvis",
    "end session",
    "hang up",
  ]

  static func matches(_ raw: String) -> Bool {
    phrases.contains(normalized(raw))
  }

  /// Lowercases, strips punctuation, and collapses whitespace.
  static func normalized(_ raw: String) -> String {
    let lowered = raw.lowercased()
    let mapped = lowered.unicodeScalars.map { scalar -> Character in
      if CharacterSet.alphanumerics.contains(scalar) {
        return Character(scalar)
      }
      return " "
    }
    return String(mapped)
      .split(whereSeparator: \.isWhitespace)
      .joined(separator: " ")
  }
}

protocol LocalTokenSourcing: Sendable {
  func loadLocalToken() -> String?
}

/// Reads a gitignored `LocalToken.txt` bundled as an optional app resource.
struct BundleLocalTokenSource: LocalTokenSourcing {
  var bundle: Bundle = .main

  func loadLocalToken() -> String? {
    guard let url = bundle.url(forResource: "LocalToken", withExtension: "txt") else {
      return nil
    }
    guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : raw
  }
}
