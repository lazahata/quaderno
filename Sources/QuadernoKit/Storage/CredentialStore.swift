import Foundation
import Security

/// Stores and retrieves Quaderno pairing credentials securely in the macOS Keychain,
/// and supports importing existing `dpt-rp1-py` / Sony Digital Paper App credentials.
public struct CredentialStore: Sendable {
    public let serviceName: String

    public init(serviceName: String = "com.quaderno.manager.credentials") {
        self.serviceName = serviceName
    }

    /// Saves or updates credentials for a device in the macOS Keychain.
    public func save(_ credentials: QuadernoCredentials) throws {
        let data = try JSONEncoder().encode(credentials)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: credentials.id,
        ]

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrLabel as String: credentials.displayName,
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus != errSecItemNotFound {
            throw QuadernoError.keychainError("Failed to update Keychain item (OSStatus \(updateStatus))")
        }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrLabel as String] = credentials.displayName
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw QuadernoError.keychainError("Failed to store Keychain item (OSStatus \(addStatus))")
        }
    }

    /// Loads all saved Quaderno device credentials from the Keychain.
    public func loadAll() throws -> [QuadernoCredentials] {
        // On macOS's file-based Keychain, combining kSecMatchLimitAll with kSecReturnData
        // returns errSecParam (-50). List matching item attributes first, then fetch each
        // account's secret data individually.
        let listQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true,
        ]

        var listResult: AnyObject?
        let listStatus = SecItemCopyMatching(listQuery as CFDictionary, &listResult)
        if listStatus == errSecItemNotFound {
            return []
        }
        guard listStatus == errSecSuccess else {
            throw QuadernoError.keychainError("Failed to list Keychain items (OSStatus \(listStatus))")
        }

        let attributeDictionaries: [[String: Any]]
        if let items = listResult as? [[String: Any]] {
            attributeDictionaries = items
        } else if let single = listResult as? [String: Any] {
            attributeDictionaries = [single]
        } else {
            return []
        }

        let decoder = JSONDecoder()
        var loaded: [QuadernoCredentials] = []
        var seenAccounts = Set<String>()

        for attributes in attributeDictionaries {
            guard let account = attributes[kSecAttrAccount as String] as? String,
                  seenAccounts.insert(account).inserted else {
                continue
            }

            let dataQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: serviceName,
                kSecAttrAccount as String: account,
                kSecMatchLimit as String: kSecMatchLimitOne,
                kSecReturnData as String: true,
            ]

            var dataResult: AnyObject?
            let dataStatus = SecItemCopyMatching(dataQuery as CFDictionary, &dataResult)
            if dataStatus == errSecItemNotFound {
                continue
            }
            guard dataStatus == errSecSuccess else {
                throw QuadernoError.keychainError("Failed to read Keychain item \"\(account)\" (OSStatus \(dataStatus))")
            }

            if let data = dataResult as? Data,
               let decoded = try? decoder.decode(QuadernoCredentials.self, from: data) {
                loaded.append(decoded)
            }
        }

        return loaded.sorted { $0.createdAt > $1.createdAt }
    }

    /// Deletes stored credentials by device ID.
    public func delete(id: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: id,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw QuadernoError.keychainError("Failed to delete Keychain item (OSStatus \(status))")
        }
    }

    /// Imports credentials from `dpt-rp1-py` / Digital Paper App files (`deviceid.dat` + `privatekey.dat`).
    public static func importFromFiles(
        clientIDURL: URL,
        privateKeyURL: URL,
        address: String,
        displayName: String = "Quaderno A4"
    ) throws -> QuadernoCredentials {
        let rawClientID: String
        do {
            rawClientID = try String(contentsOf: clientIDURL, encoding: .utf8)
        } catch {
            throw QuadernoError.invalidFile("Could not read client ID file: \(error.localizedDescription)")
        }
        let clientID = rawClientID
            .components(separatedBy: .newlines)
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !clientID.isEmpty else {
            throw QuadernoError.invalidFile("Client ID file is empty")
        }

        let privateKeyPEM: String
        do {
            privateKeyPEM = try String(contentsOf: privateKeyURL, encoding: .utf8)
        } catch {
            throw QuadernoError.invalidFile("Could not read private key file: \(error.localizedDescription)")
        }
        // Validate that the private key parses cleanly into a SecKey
        _ = try RegistrationCrypto.importRSAPrivateKey(pem: privateKeyPEM)

        return QuadernoCredentials(
            displayName: displayName,
            lastKnownAddress: address,
            clientID: clientID,
            privateKeyPEM: privateKeyPEM,
            caCertificatePEM: nil
        )
    }

    /// Checks standard `dpt-rp1-py` location (`~/.config/dpt/`) for existing credential files.
    public static func detectDefaultDPTRP1Files() -> (clientIDURL: URL, privateKeyURL: URL)? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let dptDir = home.appendingPathComponent(".config/dpt", isDirectory: true)
        let idFile = dptDir.appendingPathComponent("deviceid.dat")
        let keyFile = dptDir.appendingPathComponent("privatekey.dat")
        if FileManager.default.fileExists(atPath: idFile.path),
           FileManager.default.fileExists(atPath: keyFile.path) {
            return (idFile, keyFile)
        }
        return nil
    }
}
