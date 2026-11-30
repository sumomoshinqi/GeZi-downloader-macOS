// GeZi for macOS —— 多网盘下载器 (Multi-cloud downloader for macOS)
// Copyright (C) 2026 Yi Yuan (Original GeZi-downloader for Windows)
// Copyright (C) 2026 sumomoshinqi (macOS native port)
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU Affero General Public License for more details.
//
// You should have received a copy of the GNU Affero General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/agpl-3.0>.

import Foundation
import CryptoKit
import Security

/// Local credential encryption for macOS (replaces Windows DPAPI).
///
/// Uses AES-256-GCM via Apple CryptoKit with a 256-bit master key stored in
/// macOS Keychain (with a user-directory file fallback protected by POSIX `0600`
/// permissions when running in headless/CI environments without Keychain access).
public enum SecretProtector {
    private static let prefix = "gezi-mac-enc:v1:"
    private static let keychainService = "com.sumomoshinqi.gezi-downloader.masterkey"
    private static let keychainAccount = "credentials-aes256-key"
    private static let lock = NSLock()
    private static var cachedKey: SymmetricKey?

    /// Encrypts plaintext credential into an opaque prefixed base64 string.
    /// Returns empty string for empty input.
    public static func protect(_ plaintext: String) -> String {
        guard !plaintext.isEmpty else { return "" }
        if plaintext.hasPrefix(prefix) { return plaintext }
        do {
            let key = try loadOrCreateMasterKey()
            let sealed = try AES.GCM.seal(Data(plaintext.utf8), using: key)
            guard let combined = sealed.combined else { return plaintext }
            return prefix + combined.base64EncodedString()
        } catch {
            // Never lose user data if encryption unexpectedly fails
            return plaintext
        }
    }

    /// Decrypts a previously protected credential string.
    /// Plaintext strings (not carrying our prefix) are returned as-is for migration/compatibility.
    public static func unprotect(_ stored: String) -> String {
        guard !stored.isEmpty else { return "" }
        guard stored.hasPrefix(prefix) else { return stored }
        let b64 = String(stored.dropFirst(prefix.count))
        guard let raw = Data(base64Encoded: b64) else { return "" }
        do {
            let key = try loadOrCreateMasterKey()
            let box = try AES.GCM.SealedBox(combined: raw)
            let plain = try AES.GCM.open(box, using: key)
            return String(data: plain, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }

    public static func isProtected(_ value: String) -> Bool {
        value.hasPrefix(prefix)
    }

    private static func loadOrCreateMasterKey() throws -> SymmetricKey {
        lock.lock()
        defer { lock.unlock() }
        if let k = cachedKey { return k }

        // 1. Try macOS Keychain first
        if let kcData = readKeychainKey(), kcData.count == 32 {
            let key = SymmetricKey(data: kcData)
            cachedKey = key
            return key
        }

        // 2. Try 0600 keyfile fallback in ~/Library/Application Support/GeZi/.master.key
        if let fileData = readFallbackKeyFile(), fileData.count == 32 {
            let key = SymmetricKey(data: fileData)
            cachedKey = key
            return key
        }

        // 3. Generate a new 256-bit key and persist to Keychain (or 0600 keyfile if Keychain unavailable)
        let newKey = SymmetricKey(size: .bits256)
        let keyData = newKey.withUnsafeBytes { Data($0) }
        if !saveKeychainKey(keyData) {
            saveFallbackKeyFile(keyData)
        }
        cachedKey = newKey
        return newKey
    }

    private static func readKeychainKey() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return data
    }

    private static func saveKeychainKey(_ data: Data) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        SecItemDelete(query as CFDictionary)
        let status = SecItemAdd(query as CFDictionary, nil)
        return status == errSecSuccess
    }

    private static var fallbackKeyURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("GeZi", isDirectory: true).appendingPathComponent(".master.key")
    }

    private static func readFallbackKeyFile() -> Data? {
        try? Data(contentsOf: fallbackKeyURL)
    }

    private static func saveFallbackKeyFile(_ data: Data) {
        let url = fallbackKeyURL
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            // Best effort
        }
    }
}
