import XCTest
@testable import Osha

final class MiniGlassesTypesTests: XCTestCase {
  func testDisplayCopyIsJarvis() {
    XCTAssertEqual(AppCopy.displayName, "Jarvis")
    XCTAssertEqual(AppCopy.heyMetaStart, "Hey Meta, start Jarvis")
    XCTAssertEqual(AppCopy.heyMetaOpen, "Hey Meta, open the Jarvis app")
    XCTAssertEqual(AppCopy.grokBotApp, "Grok Bot")
  }

  func testDefaultServerURLIsHTTPSMini() throws {
    let url = try HTTPSServerURL(MiniGlassesDefaults.serverURLString)
    XCTAssertEqual(url.url.absoluteString, "https://grok-mini.taildcf19f.ts.net")
    XCTAssertEqual(HTTPSServerURL.default.url.scheme, "https")
  }

  func testRejectsHTTPAndCredentialURLs() {
    XCTAssertThrowsError(try HTTPSServerURL("http://grok-mini.taildcf19f.ts.net")) { error in
      XCTAssertEqual(error as? MiniGlassesError, .insecureServerURL)
    }
    XCTAssertThrowsError(try HTTPSServerURL("https://user:pass@example.com")) { error in
      XCTAssertEqual(error as? MiniGlassesError, .invalidServerURL)
    }
    XCTAssertThrowsError(try HTTPSServerURL("not a url")) { error in
      XCTAssertEqual(error as? MiniGlassesError, .invalidServerURL)
    }
  }

  func testBotNameBounds() throws {
    XCTAssertEqual(try BotName("jarvis").rawValue, "jarvis")
    XCTAssertEqual(BotName.default.rawValue, "jarvis")
    XCTAssertThrowsError(try BotName("   "))
    XCTAssertThrowsError(try BotName(String(repeating: "a", count: 65)))
  }

  func testSessionIDAlphabet() throws {
    XCTAssertEqual(try GlassesSessionID("abc_DEF-09").rawValue, "abc_DEF-09")
    XCTAssertThrowsError(try GlassesSessionID(""))
    XCTAssertThrowsError(try GlassesSessionID("bad/id"))
    XCTAssertThrowsError(try GlassesSessionID(String(repeating: "a", count: 65)))
  }

  func testBearerTokenIsRedactedAndRejectsEmpty() throws {
    let token = try BearerToken("  secret-value  ")
    XCTAssertEqual(token.authorizationHeaderValue, "Bearer secret-value")
    XCTAssertEqual(token.description, "BearerToken(<redacted>)")
    XCTAssertFalse(token.description.contains("secret-value"))
    XCTAssertThrowsError(try BearerToken("  "))
  }

  func testCanonicalWAVRoundTrip() throws {
    let pcm = Data(repeating: 0, count: 320)
    let wav = try GlassesWAV.fromPCM16kMono(pcm)
    XCTAssertTrue(WAVCodec.isCanonicalGlassesWAV(wav.data))
    XCTAssertEqual(WAVCodec.parseFormat(wav.data)?.sampleRate, 16_000)
    XCTAssertEqual(WAVCodec.parseFormat(wav.data)?.channels, 1)
    XCTAssertEqual(WAVCodec.parseFormat(wav.data)?.bitsPerSample, 16)
  }

  func testRejectsNonWAVAndWrongFormat() {
    XCTAssertThrowsError(try GlassesWAV(data: Data("not a wav file!!".utf8)))
    var wrongRate = WAVCodec.encodePCM16kMono(Data(repeating: 1, count: 32))
    // Sample rate lives at byte 24 in a canonical PCM WAV. 22.05 kHz is not 16 kHz.
    wrongRate[24] = 0x22
    wrongRate[25] = 0x56
    XCTAssertThrowsError(try GlassesWAV(data: wrongRate))
  }

  func testDictationTranscriptBounds() throws {
    XCTAssertEqual(try DictationTranscript("  hello  ").rawValue, "hello")
    XCTAssertThrowsError(try DictationTranscript("   "))
    XCTAssertThrowsError(try DictationTranscript(String(repeating: "a", count: 1001)))
    let body = GlassesTextTurnRequest(transcript: try DictationTranscript("hello"))
    let data = try JSONEncoder().encode(body)
    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])
    XCTAssertEqual(json, ["text": "hello"])
  }

  func testPlayableWAVAcceptsRIFFWAVE() throws {
    let wav = try PlayableWAV(data: WAVCodec.encodePCM16kMono(Data(repeating: 0, count: 32)))
    XCTAssertTrue(WAVCodec.isRIFFWAVE(wav.data))
    XCTAssertThrowsError(try PlayableWAV(data: Data("not wav".utf8)))

    var danielRate = WAVCodec.encodePCM16kMono(Data(repeating: 0, count: 32))
    // 22.05 kHz little-endian at the canonical sample-rate offset.
    danielRate[24] = 0x22
    danielRate[25] = 0x56
    XCTAssertThrowsError(try GlassesWAV(data: danielRate))
    XCTAssertNoThrow(try PlayableWAV(data: danielRate))
  }

  func testTriggerRequestUsesExactContractKeys() throws {
    let body = GlassesTriggerRequest.iosGlasses(bot: try BotName("jarvis"))
    let data = try JSONEncoder().encode(body)
    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])
    XCTAssertEqual(json, ["source": "ios-glasses", "bot": "jarvis"])
  }

  func testStopRequestUsesSessionID() throws {
    let body = GlassesStopRequest(sessionID: try GlassesSessionID("abcd1234"))
    let data = try JSONEncoder().encode(body)
    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])
    XCTAssertEqual(json, ["session_id": "abcd1234"])
  }

  func testStatusAndTriggerDecoding() throws {
    let statusJSON = """
    {"enabled":true,"mode":"glasses","trigger_backend":"dry_run","audio_relay_backend":"http_relay","cooldown_sec":5,"cooldown_remaining_sec":0}
    """.data(using: .utf8)!
    let status = try JSONDecoder().decode(GlassesStatus.self, from: statusJSON)
    XCTAssertTrue(status.enabled)
    XCTAssertEqual(status.audioRelayBackend, "http_relay")

    let triggerJSON = """
    {"ok":true,"session_id":"aabbccddeeff00112233445566778899","deduplicated":false,"bot":"jarvis","source":"ios-glasses"}
    """.data(using: .utf8)!
    let trigger = try JSONDecoder().decode(GlassesTriggerResponse.self, from: triggerJSON)
    XCTAssertEqual(try trigger.parsedSessionID().rawValue, "aabbccddeeff00112233445566778899")
  }
}
