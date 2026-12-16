import Foundation
import Security

struct StoredLogin: Codable, Equatable, Sendable {
  let serverURL: String
  let username: String
  let password: String

  init(serverURL: String, username: String, password: String) {
    self.serverURL = serverURL
    self.username = username
    self.password = password
  }

  init(configuration: NavidromeConfiguration) {
    serverURL = configuration.serverURL.absoluteString
    username = configuration.username
    password = configuration.password
  }

  var configuration: NavidromeConfiguration {
    get throws {
      try NavidromeConfiguration(
        server: serverURL,
        username: username,
        password: password
      )
    }
  }
}

enum CredentialStore {
  private static let service = "io.github.iamtoolino.coda.macos.navidrome"
  private static let account = "default"

  static func load() throws -> StoredLogin? {
    #if DEBUG
      if let login = try loadDevelopmentLogin() {
        return login
      }
      let login = try loadFromKeychain()
      if let login {
        try saveDevelopmentLogin(login)
      }
      return login
    #else
      return try loadFromKeychain()
    #endif
  }

  static func save(_ login: StoredLogin) throws {
    #if DEBUG
      try saveDevelopmentLogin(login)
    #else
      try saveToKeychain(login)
    #endif
  }

  static func delete() throws {
    #if DEBUG
      try deleteDevelopmentLogin()
      try deleteFromKeychain()
    #else
      try deleteFromKeychain()
    #endif
  }

  private static func loadFromKeychain() throws -> StoredLogin? {
    var query = baseQuery
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    query[kSecReturnData as String] = true

    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess else {
      throw CredentialStoreError.keychain(status)
    }
    guard let data = result as? Data else {
      throw CredentialStoreError.invalidStoredLogin
    }

    let login: StoredLogin
    do {
      login = try JSONDecoder().decode(StoredLogin.self, from: data)
    } catch {
      throw CredentialStoreError.invalidStoredLogin
    }
    return login
  }

  private static func saveToKeychain(_ login: StoredLogin) throws {
    let data: Data
    do {
      data = try JSONEncoder().encode(login)
    } catch {
      throw CredentialStoreError.encoding(error.localizedDescription)
    }

    let updatedValues: [String: Any] = [
      kSecValueData as String: data,
    ]
    let updateStatus = SecItemUpdate(baseQuery as CFDictionary, updatedValues as CFDictionary)
    if updateStatus == errSecSuccess {
      return
    }
    guard updateStatus == errSecItemNotFound else {
      throw CredentialStoreError.keychain(updateStatus)
    }

    var item = baseQuery
    item.merge(updatedValues) { _, new in new }
    item[kSecAttrLabel as String] = "Coda Navidrome Login"
    let addStatus = SecItemAdd(item as CFDictionary, nil)
    guard addStatus == errSecSuccess else {
      throw CredentialStoreError.keychain(addStatus)
    }
  }

  private static func deleteFromKeychain() throws {
    let status = SecItemDelete(baseQuery as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw CredentialStoreError.keychain(status)
    }
  }

  private static var baseQuery: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
  }

  #if DEBUG
    private static var developmentLoginURL: URL {
      .codaSupportDirectory.appending(path: "DevelopmentLogin.json")
    }

    private static func loadDevelopmentLogin() throws -> StoredLogin? {
      let url = developmentLoginURL
      guard FileManager.default.fileExists(atPath: url.path) else { return nil }
      do {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(StoredLogin.self, from: data)
      } catch {
        throw CredentialStoreError.developmentStorage(error.localizedDescription)
      }
    }

    private static func saveDevelopmentLogin(_ login: StoredLogin) throws {
      do {
        try JSONEncoder().encode(login).writePrivately(to: developmentLoginURL)
      } catch {
        throw CredentialStoreError.developmentStorage(error.localizedDescription)
      }
    }

    private static func deleteDevelopmentLogin() throws {
      let url = developmentLoginURL
      guard FileManager.default.fileExists(atPath: url.path) else { return }
      do {
        try FileManager.default.removeItem(at: url)
      } catch {
        throw CredentialStoreError.developmentStorage(error.localizedDescription)
      }
    }
  #endif
}

enum CredentialStoreError: LocalizedError {
  case keychain(OSStatus)
  case invalidStoredLogin
  case encoding(String)
  case developmentStorage(String)
  case notConnected

  var errorDescription: String? {
    switch self {
    case .keychain(let status):
      let detail = SecCopyErrorMessageString(status, nil) as String? ?? "status \(status)"
      return "Coda could not access the login Keychain: \(detail)."
    case .invalidStoredLogin:
      return "The saved Coda login in Keychain is invalid. Sign in again."
    case .encoding(let message):
      return "Coda could not prepare the login for Keychain: \(message)"
    case .developmentStorage(let message):
      return "Coda could not access its local development login: \(message)"
    case .notConnected:
      return "Sign in to Navidrome first."
    }
  }
}
