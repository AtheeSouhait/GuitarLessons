import Foundation
import Security

struct OpenAIKey {
  static let shared = OpenAIKey(service: "com.eranshir.GuitarLessons.OpenAI")
  let service: String

  private var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: "OpenAI API key",
    ]
  }

  enum Failure: LocalizedError {
    case invalid, missing
    case keychain(OSStatus)
    var errorDescription: String? {
      switch self {
      case .invalid: return "Paste one OpenAI API key without spaces."
      case .missing: return "No saved key found. Open Settings and save your key."
      case .keychain(let code): return "Cannot access the macOS Keychain (error \(code))."
      }
    }
  }

  static func cleaned(_ value: String) throws -> String {
    let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
      throw Failure.invalid
    }
    return key
  }

  func exists() throws -> Bool {
    // Check for the item without requesting its secret.
    let code = SecItemCopyMatching(query as CFDictionary, nil)
    if code == errSecItemNotFound { return false }
    guard code == errSecSuccess else { throw Failure.keychain(code) }
    return true
  }

  func read() throws -> String {
    var search = query
    search[kSecReturnData as String] = true
    var result: CFTypeRef?
    let code = SecItemCopyMatching(search as CFDictionary, &result)
    if code == errSecItemNotFound { throw Failure.missing }
    guard code == errSecSuccess else { throw Failure.keychain(code) }
    guard let data = result as? Data, let key = String(data: data, encoding: .utf8) else {
      throw Failure.invalid
    }
    return try Self.cleaned(key)
  }

  func save(_ value: String) throws {
    let data = Data(try Self.cleaned(value).utf8)
    var item = query
    item[kSecValueData as String] = data
    item[kSecAttrLabel as String] = "Guitar Lessons – OpenAI API key"
    var code = SecItemAdd(item as CFDictionary, nil)
    if code == errSecDuplicateItem {
      code = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
    }
    guard code == errSecSuccess else { throw Failure.keychain(code) }
  }

  func remove() throws {
    let code = SecItemDelete(query as CFDictionary)
    guard code == errSecSuccess || code == errSecItemNotFound else { throw Failure.keychain(code) }
  }
}
