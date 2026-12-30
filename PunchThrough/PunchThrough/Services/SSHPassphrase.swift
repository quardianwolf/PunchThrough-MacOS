import Foundation
import Security

/// Passphrases for the tunnel's private key. They live in the login keychain only and are
/// never written to disk, passed on a command line or put in an environment variable.
enum SSHPassphrase {
    /// Keychain accounts: the saved passphrase, and one typed but not saved yet ("Test connection").
    enum Account: String {
        case tunnel
        case test
    }

    private static let service = "PunchThrough SSH tunnel key"

    private static func query(_ account: Account) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account.rawValue]
    }

    /// Asks for attributes only, so it never triggers a keychain permission dialog.
    static func exists(_ account: Account) -> Bool {
        SecItemCopyMatching(query(account) as CFDictionary, nil) == errSecSuccess
    }

    static func save(_ passphrase: String, as account: Account) throws {
        // Delete + add instead of update: the new item trusts the app version that wrote it
        delete(account)
        var item = query(account)
        item[kSecValueData as String] = Data(passphrase.utf8)
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            let reason = SecCopyErrorMessageString(status, nil) as String? ?? String(status)
            throw TunnelError.message(String(localized: "Could not save the passphrase in the Keychain: \(reason)"))
        }
    }

    static func delete(_ account: Account) {
        SecItemDelete(query(account) as CFDictionary)
    }

    private static func read(_ account: Account) -> String? {
        var item = query(account)
        item[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: - Askpass

    private static let accountVariable = "PUNCHTHROUGH_ASKPASS_ACCOUNT"
    private static let keyVariable = "PUNCHTHROUGH_ASKPASS_KEY"

    /// Environment that makes ssh / ssh-keygen run this app's own binary to get the passphrase.
    static func askpassEnvironment(account: Account, keyPath: String) -> [String: String] {
        ["SSH_ASKPASS": Bundle.main.executablePath ?? "",
         "SSH_ASKPASS_REQUIRE": "force",
         accountVariable: account.rawValue,
         keyVariable: keyPath]
    }

    /// When ssh started this process as its askpass helper, answer and exit. Returns otherwise.
    static func answerIfAskpass() {
        let environment = ProcessInfo.processInfo.environment
        guard let name = environment[accountVariable] else { return }

        // Only ever answer the passphrase question for our key. Anything else (a server
        // password, a host key confirmation) must not receive the secret.
        let prompt = CommandLine.arguments.dropFirst().joined(separator: " ")
        guard let account = Account(rawValue: name),
              let keyPath = environment[keyVariable], !keyPath.isEmpty,
              prompt.contains("passphrase"), prompt.contains(keyPath),
              let passphrase = read(account) else { exit(1) }
        FileHandle.standardOutput.write(Data((passphrase + "\n").utf8))
        exit(0)
    }
}
