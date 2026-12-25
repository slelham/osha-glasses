import Foundation

protocol GlassesHTTPPerforming: Sendable {
  func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: GlassesHTTPPerforming {}

/// HTTPS client for the deployed osha-bot `/glasses/*` API.
/// Uses plain URLSession. No VoIP, PushKit, or background audio session tricks.
struct MiniGlassesClient: Sendable {
  var server: HTTPSServerURL
  var tokenStore: any TokenStore
  var http: any GlassesHTTPPerforming
  var timeout: TimeInterval

  init(
    server: HTTPSServerURL,
    tokenStore: any TokenStore,
    http: any GlassesHTTPPerforming = URLSession.shared,
    timeout: TimeInterval = 90
  ) {
    self.server = server
    self.tokenStore = tokenStore
    self.http = http
    self.timeout = timeout
  }

  func status() async throws -> GlassesStatus {
    let request = try authorizedRequest(path: GlassesAPIPath.status, method: "GET")
    let (data, response) = try await perform(request)
    try throwIfNeeded(response: response, data: data)
    do {
      return try JSONDecoder().decode(GlassesStatus.self, from: data)
    } catch {
      throw MiniGlassesError.decoding
    }
  }

  func trigger(bot: BotName) async throws -> GlassesTriggerResponse {
    var request = try authorizedRequest(path: GlassesAPIPath.trigger, method: "POST")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONEncoder().encode(GlassesTriggerRequest.iosGlasses(bot: bot))
    let (data, response) = try await perform(request)
    try throwIfNeeded(response: response, data: data)
    do {
      let decoded = try JSONDecoder().decode(GlassesTriggerResponse.self, from: data)
      _ = try decoded.parsedSessionID()
      return decoded
    } catch let error as MiniGlassesError {
      throw error
    } catch {
      throw MiniGlassesError.decoding
    }
  }

  /// Default turn: on-device dictation text as JSON. Mini replies with a spoken WAV.
  func sendText(sessionID: GlassesSessionID, transcript: DictationTranscript) async throws -> GlassesAudioTurn {
    var request = try authorizedRequest(path: GlassesAPIPath.sessionAudio(sessionID), method: "POST")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("audio/wav", forHTTPHeaderField: "Accept")
    request.httpBody = try JSONEncoder().encode(GlassesTextTurnRequest(transcript: transcript))
    return try await readAudioTurn(request)
  }

  /// Optional helper: upload a canonical 16 kHz WAV instead of dictation JSON.
  func sendAudio(sessionID: GlassesSessionID, wav: GlassesWAV) async throws -> GlassesAudioTurn {
    var request = try authorizedRequest(path: GlassesAPIPath.sessionAudio(sessionID), method: "POST")
    request.setValue("audio/wav", forHTTPHeaderField: "Content-Type")
    request.setValue("audio/wav", forHTTPHeaderField: "Accept")
    request.httpBody = wav.data
    return try await readAudioTurn(request)
  }

  private func readAudioTurn(_ request: URLRequest) async throws -> GlassesAudioTurn {
    let (data, response) = try await perform(request)
    try throwIfNeeded(response: response, data: data)
    guard let httpResponse = response as? HTTPURLResponse else {
      throw MiniGlassesError.decoding
    }
    let reply = try PlayableWAV(data: data)
    return GlassesAudioTurn(
      wav: reply,
      transcript: header(GlassesHeader.transcript, from: httpResponse),
      replyText: header(GlassesHeader.replyText, from: httpResponse)
    )
  }

  func stop(sessionID: GlassesSessionID) async throws -> GlassesStopResponse {
    var request = try authorizedRequest(path: GlassesAPIPath.stop, method: "POST")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONEncoder().encode(GlassesStopRequest(sessionID: sessionID))
    let (data, response) = try await perform(request)
    try throwIfNeeded(response: response, data: data)
    do {
      return try JSONDecoder().decode(GlassesStopResponse.self, from: data)
    } catch {
      throw MiniGlassesError.decoding
    }
  }

  private func authorizedRequest(path: String, method: String) throws -> URLRequest {
    guard let token = try tokenStore.load() else {
      throw MiniGlassesError.missingToken
    }
    var request = URLRequest(url: try server.endpoint(path: path))
    request.httpMethod = method
    request.timeoutInterval = timeout
    request.setValue(token.authorizationHeaderValue, forHTTPHeaderField: "Authorization")
    request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
    return request
  }

  private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
    do {
      return try await http.data(for: request)
    } catch {
      throw MiniGlassesError.transport(error.localizedDescription)
    }
  }

  private func throwIfNeeded(response: URLResponse, data: Data) throws {
    guard let http = response as? HTTPURLResponse else {
      throw MiniGlassesError.decoding
    }
    if (200..<300).contains(http.statusCode) {
      return
    }
    let body = try? JSONDecoder().decode(GlassesErrorBody.self, from: data)
    switch http.statusCode {
    case 401:
      throw MiniGlassesError.unauthorized
    case 429:
      throw MiniGlassesError.cooldown(
        remainingSeconds: body?.cooldownRemainingSec ?? 0,
        activeSessionID: body?.activeSessionID
      )
    case 503:
      if body?.error == "glasses mode is disabled" {
        throw MiniGlassesError.glassesDisabled
      }
      throw MiniGlassesError.httpStatus(http.statusCode, body?.error ?? "unavailable")
    default:
      throw MiniGlassesError.httpStatus(http.statusCode, body?.error ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode))
    }
  }

  private func header(_ name: String, from response: HTTPURLResponse) -> String? {
    let value = response.value(forHTTPHeaderField: name)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard let value, !value.isEmpty else { return nil }
    return value
  }
}
