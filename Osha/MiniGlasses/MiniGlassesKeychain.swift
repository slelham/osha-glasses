import Foundation
import Security

protocol TokenStore: Sendable {
  func load() throws -> BearerToken?
  func save(_ token: BearerToken) throws
  func clear() throws
}

/// iOS Keychain storage for the Mini Bearer Token. The token is never written to UserDefaults.
struct KeychainTokenStore: TokenStore {
  var service: String = MiniGlassesDefaults.keychainService
  var account: String = MiniGlassesDefaults.keychainAccount

  func load() throws -> BearerToken? {
    var query = baseQuery()
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne

    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound {
      return nil
    }
    guard status == errSecSuccess, let data = item as? Data, let raw = String(data: data, encoding: .utf8) else {
      throw MiniGlassesError.transport("Could not read the saved Bearer Token.")
    }
    return try BearerToken(raw)
  }

  func save(_ token: BearerToken) throws {
    let data = Data(token.rawValue.utf8)
    var query = baseQuery()
    let update: [String: Any] = [kSecValueData as String: data]
    let updateStatus = SecItemUpdate(query as CFDictionary, update as CFDictionary)
    if updateStatus == errSecSuccess {
      return
    }
    if updateStatus != errSecItemNotFound {
      throw MiniGlassesError.transport("Could not update the saved Bearer Token.")
    }
    query[kSecValueData as String] = data
    query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    let addStatus = SecItemAdd(query as CFDictionary, nil)
    guard addStatus == errSecSuccess else {
      throw MiniGlassesError.transport("Could not save the Bearer Token.")
    }
  }

  func clear() throws {
    let status = SecItemDelete(baseQuery() as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw MiniGlassesError.transport("Could not clear the saved Bearer Token.")
    }
  }

  private func baseQuery() -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
  }
}

/// In-memory store for tests. Never used as the production token store.
final class MemoryTokenStore: TokenStore, @unchecked Sendable {
  private let lock = NSLock()
  private var token: BearerToken?

  func load() throws -> BearerToken? {
    lock.lock()
    defer { lock.unlock() }
    return token
  }

  func save(_ token: BearerToken) throws {
    lock.lock()
    defer { lock.unlock() }
    self.token = token
  }

  func clear() throws {
    lock.lock()
    defer { lock.unlock() }
    token = nil
  }
}
