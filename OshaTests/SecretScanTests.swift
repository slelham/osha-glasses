import XCTest

final class SecretScanTests: XCTestCase {
  func testSourcesDoNotHardcodeBearerTokens() throws {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    let sources = root.appendingPathComponent("Osha")
    let enumerator = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)!
    let forbidden = [
      "STATUS_TOKEN",
      "GROK_GLASSES_TOKEN",
    ]
    let hardcodedBearer = try NSRegularExpression(pattern: #"Bearer [A-Za-z0-9_\-\.]{16,}"#)
    while let url = enumerator.nextObject() as? URL {
      guard url.pathExtension == "swift" else { continue }
      let text = try String(contentsOf: url, encoding: .utf8)
      for needle in forbidden {
        XCTAssertFalse(
          text.contains(needle),
          "\(url.lastPathComponent) contains forbidden secret marker \(needle)"
        )
      }
      let range = NSRange(text.startIndex..<text.endIndex, in: text)
      XCTAssertEqual(
        hardcodedBearer.numberOfMatches(in: text, range: range),
        0,
        "\(url.lastPathComponent) looks like it hardcodes a Bearer Token"
      )
    }
  }
}
