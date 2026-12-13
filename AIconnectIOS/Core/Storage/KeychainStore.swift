//
//  KeychainStore.swift
//  AIconnectIOS
//
//  Created by Lazar Andonov on 13. 12. 2026..
//

import Foundation
import Security

nonisolated enum KeychainStoreError: LocalizedError {
    case encodingFailed
    case unexpectedStatus(OSStatus)

    var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "Could not encode API key as UTF-8."
        case .unexpectedStatus(let status):
            return SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error (\(status))."
        }
    }
}

nonisolated struct KeychainStore: Sendable {
    private let service: String

    init(service: String = "rs.AIconnectIOS.wallet") {
        self.service = service
    }

    func saveAPIKey(_ key: String, for provider: KeychainProviderKind) throws {
        guard let data = key.data(using: .utf8) else {
            throw KeychainStoreError.encodingFailed
        }

        let query = baseQuery(for: provider)
        SecItemDelete(query as CFDictionary)

        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainStoreError.unexpectedStatus(status)
        }
    }

    func loadAPIKey(for provider: KeychainProviderKind) -> String? {
        var query = baseQuery(for: provider)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    func deleteAPIKey(for provider: KeychainProviderKind) {
        SecItemDelete(baseQuery(for: provider) as CFDictionary)
    }

    func hasAPIKey(for provider: KeychainProviderKind) -> Bool {
        loadAPIKey(for: provider) != nil
    }

    private func baseQuery(for provider: KeychainProviderKind) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue,
        ]
    }
}
