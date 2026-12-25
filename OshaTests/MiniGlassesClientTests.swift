import XCTest
@testable import Osha

final class MiniGlassesClientTests: XCTestCase {
  func testStatusSendsBearerAndHitsGlassesStatus() async throws {
    let http = StubHTTP { request in
      XCTAssertEqual(request.url?.absoluteString, "https://grok-mini.taildcf19f.ts.net/glasses/status")
      XCTAssertEqual(request.httpMethod, "GET")
      XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
      let body = Data(#"{"enabled":true,"mode":"glasses"}"#.utf8)
      return (body, httpResponse(url: request.url!, status: 200, headers: ["Content-Type": "application/json"]))
    }
    let client = try makeClient(http: http)
    let status = try await client.status()
    XCTAssertTrue(status.enabled)
  }

  func testTriggerPostsExactJSONAndParsesSessionID() async throws {
    let http = StubHTTP { request in
      XCTAssertEqual(request.url?.path, "/glasses/trigger")
      XCTAssertEqual(request.httpMethod, "POST")
      XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
      XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
      let json = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: String])
      XCTAssertEqual(json, ["source": "ios-glasses", "bot": "jarvis"])
      let body = Data(#"{"ok":true,"session_id":"session_1","deduplicated":false}"#.utf8)
      return (body, httpResponse(url: request.url!, status: 200))
    }
    let client = try makeClient(http: http)
    let response = try await client.trigger(bot: .default)
    XCTAssertEqual(try response.parsedSessionID().rawValue, "session_1")
  }

  func testTextTurnPostsDictationJSONAndReadsReplyWAV() async throws {
    let incoming = try PlayableWAV(data: WAVCodec.encodePCM16kMono(Data(repeating: 2, count: 64)))
    let http = StubHTTP { request in
      XCTAssertEqual(request.url?.path, "/glasses/sessions/session_1/audio")
      XCTAssertEqual(request.httpMethod, "POST")
      XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
      XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "audio/wav")
      XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
      let json = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: String])
      XCTAssertEqual(json, ["text": "what time is it"])
      return (
        incoming.data,
        httpResponse(
          url: request.url!,
          status: 200,
          headers: [
            "Content-Type": "audio/wav",
            "X-Transcript": "what time is it",
            "X-Reply-Text": "noon",
          ]
        )
      )
    }
    let client = try makeClient(http: http)
    let turn = try await client.sendText(
      sessionID: try GlassesSessionID("session_1"),
      transcript: try DictationTranscript("what time is it")
    )
    XCTAssertEqual(turn.transcript, "what time is it")
    XCTAssertEqual(turn.replyText, "noon")
    XCTAssertEqual(turn.wav, incoming)
  }

  func testAudioTurnSendsWAVAndReadsTranscriptHeaders() async throws {
    let outgoing = try GlassesWAV.fromPCM16kMono(Data(repeating: 0, count: 64))
    let incoming = try PlayableWAV(data: WAVCodec.encodePCM16kMono(Data(repeating: 2, count: 64)))
    let http = StubHTTP { request in
      XCTAssertEqual(request.url?.path, "/glasses/sessions/session_1/audio")
      XCTAssertEqual(request.httpMethod, "POST")
      XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "audio/wav")
      XCTAssertEqual(request.httpBody, outgoing.data)
      return (
        incoming.data,
        httpResponse(
          url: request.url!,
          status: 200,
          headers: [
            "Content-Type": "audio/wav",
            "X-Transcript": "what time is it",
            "X-Reply-Text": "noon",
          ]
        )
      )
    }
    let client = try makeClient(http: http)
    let turn = try await client.sendAudio(sessionID: try GlassesSessionID("session_1"), wav: outgoing)
    XCTAssertEqual(turn.transcript, "what time is it")
    XCTAssertEqual(turn.replyText, "noon")
    XCTAssertEqual(turn.wav, incoming)
  }

  func testStopPostsSessionID() async throws {
    let http = StubHTTP { request in
      XCTAssertEqual(request.url?.path, "/glasses/stop")
      let json = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: String])
      XCTAssertEqual(json, ["session_id": "session_1"])
      let body = Data(#"{"ok":true,"session_id":"session_1","stopped":true}"#.utf8)
      return (body, httpResponse(url: request.url!, status: 200))
    }
    let client = try makeClient(http: http)
    let response = try await client.stop(sessionID: try GlassesSessionID("session_1"))
    XCTAssertEqual(response.stopped, true)
  }

  func testMissingTokenNeverHitsTheNetwork() async {
    let http = StubHTTP { _ in
      XCTFail("request should not be sent without a token")
      throw MiniGlassesError.transport("unexpected")
    }
    let store = MemoryTokenStore()
    let client = MiniGlassesClient(
      server: .default,
      tokenStore: store,
      http: http
    )
    do {
      _ = try await client.status()
      XCTFail("expected missing token")
    } catch {
      XCTAssertEqual(error as? MiniGlassesError, .missingToken)
    }
  }

  func testUnauthorizedMapsToTypedError() async throws {
    let http = StubHTTP { request in
      (Data(#"{"error":"unauthorized"}"#.utf8), httpResponse(url: request.url!, status: 401))
    }
    let client = try makeClient(http: http)
    do {
      _ = try await client.status()
      XCTFail("expected unauthorized")
    } catch {
      XCTAssertEqual(error as? MiniGlassesError, .unauthorized)
    }
  }

  private func makeClient(http: StubHTTP) throws -> MiniGlassesClient {
    let store = MemoryTokenStore()
    try store.save(try BearerToken("test-token"))
    return MiniGlassesClient(server: .default, tokenStore: store, http: http)
  }
}

private final class StubHTTP: GlassesHTTPPerforming, @unchecked Sendable {
  private let handler: (URLRequest) async throws -> (Data, URLResponse)

  init(_ handler: @escaping (URLRequest) async throws -> (Data, URLResponse)) {
    self.handler = handler
  }

  func data(for request: URLRequest) async throws -> (Data, URLResponse) {
    try await handler(request)
  }
}

private func httpResponse(
  url: URL,
  status: Int,
  headers: [String: String] = [:]
) -> HTTPURLResponse {
  HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
}
