import CryptoKit
import Darwin
import Foundation
import IOKit

/// 本地加密凭据缓存（0600 仅当前用户可读，密钥由本机 Hardware UUID + UID 经 HKDF 派生）。
/// 一次授权后缓存 Cursor Safe Storage 密钥或 OAuth 访问令牌，避免重启或更新版本后反复弹出钥匙串密码框。
public final class AIQuotaVault: @unchecked Sendable {
    public static let shared = AIQuotaVault()

    private static let magic = Data("MAQV".utf8)
    private static let hkdfSalt = Data("com.opensource.macassistant.aiquota-vault.v1".utf8)
    private static let hkdfInfo = Data("aes-256-gcm".utf8)
    private static let maxVaultBytes = 1_048_576
    private static let expiryGraceSeconds: TimeInterval = 60

    private struct CachedToken: Codable, Equatable {
        var token: String
        var expiry: Date?
        var updatedAt: Date
    }

    private struct Payload: Codable {
        var cursorSafeStorageKeys: [String: Data] = [:]
        var tokens: [String: CachedToken] = [:]

        var isEmpty: Bool {
            cursorSafeStorageKeys.isEmpty && tokens.isEmpty
        }
    }

    private let lock = NSLock()
    private let directoryURL: URL
    private let fileURL: URL
    private let machineIDOverride: String?
    private var cachedKey: SymmetricKey?
    private var loaded = false
    private var payload = Payload()

    private convenience init() {
        self.init(directoryURL: Self.defaultDirectoryURL(), machineIDOverride: nil)
    }

    internal init(directoryURL: URL, machineIDOverride: String? = nil) {
        self.directoryURL = directoryURL
        self.fileURL = directoryURL.appendingPathComponent("aiquota-vault.bin", isDirectory: false)
        self.machineIDOverride = machineIDOverride
    }

    public var hasCachedCredentials: Bool {
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        return !payload.isEmpty
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        payload = Payload()
        loaded = true
        try? FileManager.default.removeItem(at: fileURL)
    }

    internal func cursorSafeStorageKey(for account: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        return payload.cursorSafeStorageKeys[account]
    }

    internal func saveCursorSafeStorageKey(_ data: Data, for account: String) {
        guard !data.isEmpty, !account.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        if payload.cursorSafeStorageKeys[account] == data {
            return
        }
        payload.cursorSafeStorageKeys[account] = data
        persistLocked()
    }

    internal func removeCursorSafeStorageKey(for account: String) {
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        guard payload.cursorSafeStorageKeys.removeValue(forKey: account) != nil else { return }
        persistLocked()
    }

    internal func validToken(for provider: String, now: Date = Date()) -> String? {
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        guard let cached = payload.tokens[provider] else { return nil }
        if let expiry = cached.expiry, expiry.timeIntervalSince(now) < Self.expiryGraceSeconds {
            return nil
        }
        return cached.token
    }

    internal func saveToken(_ token: String, expiry: Date?, for provider: String) {
        guard !token.isEmpty, !provider.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        if let existing = payload.tokens[provider],
           existing.token == token,
           existing.expiry == expiry {
            return
        }
        payload.tokens[provider] = CachedToken(token: token, expiry: expiry, updatedAt: Date())
        persistLocked()
    }

    internal func removeToken(for provider: String) {
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        guard payload.tokens.removeValue(forKey: provider) != nil else { return }
        persistLocked()
    }

    // MARK: - Private

    private func ensureLoadedLocked() {
        guard !loaded else { return }
        loaded = true
        payload = loadPayloadLocked()
    }

    private func loadPayloadLocked() -> Payload {
        guard let data = try? Data(contentsOf: fileURL),
              data.count > Self.magic.count,
              data.count <= Self.maxVaultBytes,
              data.starts(with: Self.magic) else {
            return Payload()
        }
        let combined = data.dropFirst(Self.magic.count)
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            let plaintext = try AES.GCM.open(box, using: derivedKeyLocked())
            return try JSONDecoder().decode(Payload.self, from: plaintext)
        } catch {
            return Payload()
        }
    }

    private func persistLocked() {
        let fm = FileManager.default
        if payload.isEmpty {
            try? fm.removeItem(at: fileURL)
            return
        }
        do {
            let plaintext = try JSONEncoder().encode(payload)
            let sealed = try AES.GCM.seal(plaintext, using: derivedKeyLocked())
            guard let combined = sealed.combined else { return }
            var output = Data(capacity: Self.magic.count + combined.count)
            output.append(Self.magic)
            output.append(combined)

            if !fm.fileExists(atPath: directoryURL.path) {
                try fm.createDirectory(
                    at: directoryURL,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
            }
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directoryURL.path)

            let tempURL = directoryURL.appendingPathComponent(".aiquota-vault.\(UUID().uuidString).tmp", isDirectory: false)
            guard fm.createFile(
                atPath: tempURL.path,
                contents: output,
                attributes: [.posixPermissions: 0o600]
            ) else {
                return
            }
            do {
                if fm.fileExists(atPath: fileURL.path) {
                    _ = try fm.replaceItemAt(fileURL, withItemAt: tempURL)
                } else {
                    do {
                        try fm.moveItem(at: tempURL, to: fileURL)
                    } catch {
                        _ = try fm.replaceItemAt(fileURL, withItemAt: tempURL)
                    }
                }
            } catch {
                try? fm.removeItem(at: tempURL)
            }
        } catch {
            // 持久化失败不影响本次内存使用。
        }
    }

    private func derivedKeyLocked() -> SymmetricKey {
        if let cachedKey { return cachedKey }
        let machineID = machineIDOverride ?? Self.platformUUID() ?? ProcessInfo.processInfo.hostName
        let material = "\(machineID):\(getuid())"
        let digest = SHA256.hash(data: Data(material.utf8))
        let ikm = SymmetricKey(data: digest)
        let key = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: Self.hkdfSalt,
            info: Self.hkdfInfo,
            outputByteCount: 32
        )
        cachedKey = key
        return key
    }

    private static func defaultDirectoryURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MacAssistant", isDirectory: true)
    }

    private static func platformUUID() -> String? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOPlatformExpertDevice")
        )
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let raw = IORegistryEntryCreateCFProperty(
            service,
            kIOPlatformUUIDKey as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? String else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
