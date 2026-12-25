import Foundation
import CryptoKit
import Security

/// 钥匙串中的一个签名身份。
public struct SigningIdentity: Identifiable, Sendable, Hashable {
    public let id: String     // 证书 SHA-1
    public let name: String   // 如 "Apple Development: Name (TEAMID)"
    public let expiration: Date?
    public init(id: String, name: String, expiration: Date? = nil) {
        self.id = id
        self.name = name
        self.expiration = expiration
    }
}

/// 从 .mobileprovision 解析出的描述文件信息。
public struct ProfileInfo: Sendable {
    public var name: String?
    public var teamID: String?
    public var appID: String?          // application-identifier(含 TeamID 前缀)
    public var expirationDate: Date?
    public var provisionedDevices: [String]
    public var entitlementsXML: String
    public var isExpired: Bool {
        guard let expirationDate else { return false }
        return expirationDate < Date()
    }
}

/// 真机重签时 entitlements 的来源。
///
/// Apple ID / 免费 7 天签必须用描述文件里的 entitlements：原 App 常带推送、iCloud
/// 等免费账号没有的能力，若仍要求「原 entitlements ⊆ profile」会把几乎所有 IPA 误判失败。
public enum SigningEntitlementsPolicy: String, Sendable, Codable {
    case requireAppSubsetOfProfile
    case replaceWithProfile
}

public enum SigningError: LocalizedError {
    case commandFailed(String)
    case noIdentitySelected
    case profileParse(String)
    case toolMissing(String)
    case profileExpired
    case teamMismatch(expected: String, actual: String)
    case bundleIDMismatch(profile: String, bundleID: String)
    case entitlementNotAllowed(String)
    case unsupportedExtensions([String])
    case missingProfileMappings([String])
    case missingEmbeddedProfile
    case emptyExportPassword
    case p12Unavailable

    public var errorDescription: String? {
        switch self {
        case let .commandFailed(o): return L("signing.error.commandFailed", o)
        case .noIdentitySelected: return L("signing.error.noIdentitySelected")
        case let .profileParse(o): return L("signing.error.profileParse", o)
        case let .toolMissing(t): return L("signing.error.toolMissing", t)
        case .profileExpired: return L("signing.error.profileExpired")
        case let .teamMismatch(expected, actual): return L("signing.error.teamMismatch", actual, expected)
        case let .bundleIDMismatch(profile, bundleID):
            return L("signing.error.bundleIDMismatch", bundleID, profile)
        case let .entitlementNotAllowed(key): return L("signing.error.entitlementNotAllowed", key)
        case let .unsupportedExtensions(items):
            return L("signing.error.unsupportedExtensions", items.joined(separator: "、"))
        case let .missingProfileMappings(bundleIDs):
            return L("signing.error.missingProfileMappings", bundleIDs.joined(separator: "、"))
        case .missingEmbeddedProfile:
            return L("signing.error.missingEmbeddedProfile")
        case .emptyExportPassword:
            return L("signing.error.emptyExportPassword")
        case .p12Unavailable:
            return L("signing.error.p12Unavailable")
        }
    }
}

/// 代码签名分两条路：
/// - 电脑软件 / 越狱伪签名：`codesign`、`ldid`
/// - 手机 IPA 真机证书：`IpaZsignSigner`（p12 + 一份描述文件）
public enum SigningService {

    // MARK: 身份

    public static func identities() -> [SigningIdentity] {
        guard let r = try? ExternalTool.security.run(["find-identity", "-v", "-p", "codesigning"]) else { return [] }
        let stored = SigningCertificateLibrary.load()
        return parseIdentities(r.stdout).map { identity in
            let expiration = stored.first {
                $0.identityID.caseInsensitiveCompare(identity.id) == .orderedSame
            }?.expiration ?? certificateExpiration(for: identity.id)
            return SigningIdentity(id: identity.id, name: identity.name, expiration: expiration)
        }
    }

    public static func storedDeveloperCertificateURL() -> URL? {
        let url = certificateStorageURL()
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public static func rememberedDeveloperCertificatePassword() -> String? {
        guard let data = try? keychainValue(for: passwordService),
              let value = String(data: data, encoding: .utf8)
        else { return nil }
        return value
    }

    public static func rememberedDeveloperCertificateIdentityID() -> String? {
        guard let data = try? keychainValue(for: identityService),
              let value = String(data: data, encoding: .utf8)
        else { return nil }
        return value
    }

    @discardableResult
    public static func importDeveloperCertificate(
        p12At url: URL,
        password: String
    ) throws -> SigningIdentity {
        let p12Data = try Data(contentsOf: url)
        var options: [String: Any] = [
            kSecImportExportPassphrase as String: password
        ]
        var rawItems: CFArray?
        var status = SecPKCS12Import(p12Data as CFData, options as CFDictionary, &rawItems)
        if status == errSecDuplicateItem {
            if #available(macOS 15.0, *) {
                options[kSecImportToMemoryOnly as String] = true
                status = SecPKCS12Import(p12Data as CFData, options as CFDictionary, &rawItems)
            }
        }
        guard status == errSecSuccess else {
            let reason = (SecCopyErrorMessageString(status, nil) as String?) ?? "OSStatus \(status)"
            throw SigningError.commandFailed(
                L("signing.error.stepFailed", L("signing.step.importP12"), Int32(status), reason)
            )
        }
        let items = (rawItems as? [[String: Any]]) ?? []
        guard let extracted = extractPKCS12Identity(from: items) else {
            throw SigningError.noIdentitySelected
        }

        if (try? keychainIdentity(for: extracted.sha1)) == nil {
            let addStatus = SecItemAdd([kSecValueRef as String: extracted.identity] as CFDictionary, nil)
            if addStatus != errSecSuccess && addStatus != errSecDuplicateItem {
                let certStatus = SecItemAdd([kSecValueRef as String: extracted.certificate] as CFDictionary, nil)
                if certStatus != errSecSuccess && certStatus != errSecDuplicateItem {
                    let reason = (SecCopyErrorMessageString(addStatus, nil) as String?) ?? "OSStatus \(addStatus)"
                    throw SigningError.commandFailed(
                        L("signing.error.stepFailed", L("signing.step.importP12"), Int32(addStatus), reason)
                    )
                }
            }
        }

        let matched = identities().first {
            $0.id.caseInsensitiveCompare(extracted.sha1) == .orderedSame
        }
        let imported = matched ?? SigningIdentity(
            id: extracted.sha1,
            name: extracted.name.isEmpty ? extracted.sha1 : extracted.name,
            expiration: extracted.expiration
        )

        let stored = certificateStorageURL()
        if url.standardizedFileURL.path != stored.standardizedFileURL.path {
            try writeRestrictedFile(p12Data, to: stored)
        } else {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stored.path)
        }
        try saveKeychainValue(Data(password.utf8), for: passwordService)
        try saveKeychainValue(Data(imported.id.utf8), for: identityService)
        let enriched = SigningIdentity(
            id: imported.id,
            name: imported.name,
            expiration: imported.expiration ?? certificateExpiration(for: imported.id) ?? extracted.expiration
        )
        _ = try? SigningCertificateLibrary.remember(identity: enriched, p12At: url, password: password)
        return enriched
    }

    static func certificateSHA1(_ certificate: SecCertificate) -> String {
        Insecure.SHA1.hash(data: SecCertificateCopyData(certificate) as Data)
            .map { String(format: "%02X", $0) }
            .joined()
    }

    static func extractPKCS12Identity(
        from items: [[String: Any]]
    ) -> (identity: SecIdentity, certificate: SecCertificate, sha1: String, name: String, expiration: Date?)? {
        for item in items {
            guard let raw = item[kSecImportItemIdentity as String] else { continue }
            let cfObject = raw as CFTypeRef
            guard CFGetTypeID(cfObject) == SecIdentityGetTypeID() else { continue }
            let secIdentity = cfObject as! SecIdentity
            var certificate: SecCertificate?
            guard SecIdentityCopyCertificate(secIdentity, &certificate) == errSecSuccess,
                  let certificate
            else { continue }
            let sha1 = certificateSHA1(certificate)
            let name = (SecCertificateCopySubjectSummary(certificate) as String?) ?? ""
            let expiration = notAfter(of: certificate)
            return (secIdentity, certificate, sha1, name, expiration)
        }
        return nil
    }

    static func writeRestrictedFile(_ data: Data, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let temp = dir.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        guard FileManager.default.createFile(
            atPath: temp.path,
            contents: data,
            attributes: [.posixPermissions: 0o600]
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
            } else {
                try FileManager.default.moveItem(at: temp, to: url)
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }

    public static func exportDeveloperCertificate(
        identity: SigningIdentity,
        to url: URL,
        password: String
    ) throws {
        let trimmed = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SigningError.emptyExportPassword }
        guard let reference = try keychainIdentity(for: identity.id) else {
            throw SigningError.noIdentitySelected
        }
        var parameters = SecItemImportExportKeyParameters(
            version: 0,
            flags: [],
            passphrase: Unmanaged.passUnretained(trimmed as CFString),
            alertTitle: nil,
            alertPrompt: nil,
            accessRef: nil,
            keyUsage: nil,
            keyAttributes: nil
        )
        var exported: CFData?
        let status = SecItemExport(
            reference,
            .formatPKCS12,
            [],
            &parameters,
            &exported
        )
        guard status == errSecSuccess, let exported else {
            throw SigningError.commandFailed("SecItemExport: \(status)")
        }
        try writeRestrictedFile(Data(exported as Data), to: url)
    }

    static func parseIdentities(_ output: String) -> [SigningIdentity] {
        var result: [SigningIdentity] = []
        for line in output.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard let paren = t.firstIndex(of: ")") else { continue }
            let rest = t[t.index(after: paren)...].trimmingCharacters(in: .whitespaces)
            let parts = rest.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true).map(String.init)
            guard parts.count == 2, parts[0].allSatisfy({ $0.isHexDigit }) else { continue }
            var name = parts[1].trimmingCharacters(in: .whitespaces)
            if name.hasPrefix("\"") && name.hasSuffix("\"") && name.count >= 2 {
                name = String(name.dropFirst().dropLast())
            }
            result.append(SigningIdentity(id: parts[0], name: name))
        }
        return result
    }

    private static let passwordService = "com.opensource.macassistant.signing.p12.password"
    private static let identityService = "com.opensource.macassistant.signing.p12.identity"
    private static let libraryPasswordService = "com.opensource.macassistant.signing.p12.library"

    public static func certificateDetails(for identity: SigningIdentity) -> SigningCertificateDetails {
        if let fromKeychain = certificateDetailsFromKeychain(for: identity.id) {
            let team = fromKeychain.teamID ?? teamID(fromIdentityName: identity.name)
            return SigningCertificateDetails(
                subject: fromKeychain.subject.isEmpty ? identity.name : fromKeychain.subject,
                teamID: team,
                serial: fromKeychain.serial
            )
        }
        return SigningCertificateDetails(
            subject: identity.name,
            teamID: teamID(fromIdentityName: identity.name),
            serial: nil
        )
    }

    /// 侧载 p12 常见默认密码。输入框预填，用户可改。
    public static let defaultDeveloperCertificatePassword = "1"

    /// 空密码按默认值 `1` 处理；已记住的密码原样返回。
    public static func resolvedDeveloperCertificatePassword(_ stored: String?) -> String {
        let trimmed = stored?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? defaultDeveloperCertificatePassword : trimmed
    }

    /// 描述文件 Team 与证书 Team 不一致时，返回对不上的描述文件 Team（去重）。
    public static func unmatchedProfileTeams(
        profiles: [URL],
        identity: SigningIdentity
    ) -> [String] {
        let identityTeam = (certificateDetails(for: identity).teamID
            ?? teamID(fromIdentityName: identity.name))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !identityTeam.isEmpty else { return [] }
        var unmatched: [String] = []
        var seen = Set<String>()
        for url in profiles {
            guard let team = (try? readProfile(at: url))?.teamID?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !team.isEmpty
            else { continue }
            if team.caseInsensitiveCompare(identityTeam) != .orderedSame,
               seen.insert(team.uppercased()).inserted {
                unmatched.append(team)
            }
        }
        return unmatched
    }

    /// `Apple Development: Name (TEAMID)` 末尾括号。
    public static func teamID(fromIdentityName name: String) -> String? {
        guard let open = name.lastIndex(of: "("),
              let close = name.lastIndex(of: ")"),
              open < close
        else { return nil }
        let team = String(name[name.index(after: open)..<close])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return team.isEmpty ? nil : team
    }

    static func certificateDetailsFromKeychain(for identityID: String) -> SigningCertificateDetails? {
        guard let identity = try? keychainIdentity(for: identityID) else { return nil }
        var certificate: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess,
              let certificate
        else { return nil }
        let subject = (SecCertificateCopySubjectSummary(certificate) as String?) ?? ""
        return SigningCertificateDetails(
            subject: subject,
            teamID: organizationalUnit(of: certificate),
            serial: serialNumber(of: certificate)
        )
    }

    static func serialNumber(of certificate: SecCertificate) -> String? {
        var error: Unmanaged<CFError>?
        guard let values = SecCertificateCopyValues(
            certificate,
            [kSecOIDX509V1SerialNumber] as CFArray,
            &error
        ) as? [CFString: Any],
              let entry = values[kSecOIDX509V1SerialNumber] as? [CFString: Any]
        else { return nil }
        if let text = entry[kSecPropertyKeyValue] as? String {
            let compact = text.replacingOccurrences(of: " ", with: "")
            return compact.isEmpty ? nil : compact
        }
        if let data = entry[kSecPropertyKeyValue] as? Data {
            return data.map { String(format: "%02X", $0) }.joined()
        }
        return nil
    }

    static func organizationalUnit(of certificate: SecCertificate) -> String? {
        var error: Unmanaged<CFError>?
        guard let values = SecCertificateCopyValues(
            certificate,
            [kSecOIDX509V1SubjectName] as CFArray,
            &error
        ) as? [CFString: Any],
              let entry = values[kSecOIDX509V1SubjectName] as? [CFString: Any],
              let parts = entry[kSecPropertyKeyValue] as? [[CFString: Any]]
        else { return nil }
        for part in parts {
            let label = part[kSecPropertyKeyLabel]
            let isOU = (label as? String) == "OU"
                || (label as? NSString) == (kSecOIDOrganizationalUnitName as NSString)
            guard isOU, let value = part[kSecPropertyKeyValue] as? String, !value.isEmpty else {
                continue
            }
            return value
        }
        return nil
    }

    public static func certificateExpiration(for identityID: String) -> Date? {
        guard let identity = try? keychainIdentity(for: identityID) else { return nil }
        var certificate: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess,
              let certificate
        else { return nil }
        return notAfter(of: certificate)
    }

    static func notAfter(of certificate: SecCertificate) -> Date? {
        var error: Unmanaged<CFError>?
        guard let values = SecCertificateCopyValues(
            certificate,
            [kSecOIDX509V1ValidityNotAfter] as CFArray,
            &error
        ) as? [CFString: Any],
              let entry = values[kSecOIDX509V1ValidityNotAfter] as? [CFString: Any]
        else { return nil }
        if let date = entry[kSecPropertyKeyValue] as? Date { return date }
        if let number = entry[kSecPropertyKeyValue] as? NSNumber {
            return Date(timeIntervalSinceReferenceDate: number.doubleValue)
        }
        return nil
    }

    static func rememberSelectedIdentity(_ identityID: String) {
        try? saveKeychainValue(Data(identityID.utf8), for: identityService)
    }

    static func saveCertificatePassword(_ password: String, for id: UUID) throws {
        try saveKeychainValue(Data(password.utf8), account: id.uuidString, service: libraryPasswordService)
    }

    static func certificatePassword(for id: UUID) -> String? {
        guard let data = try? keychainValue(account: id.uuidString, service: libraryPasswordService) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func deleteCertificatePassword(for id: UUID) {
        SecItemDelete(keychainQuery(account: id.uuidString, service: libraryPasswordService) as CFDictionary)
    }

    private static func certificateStorageURL() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacAssistant/SigningCertificate.p12")
    }

    private static func keychainQuery(for service: String) -> [String: Any] {
        keychainQuery(account: NSUserName(), service: service)
    }

    private static func keychainQuery(account: String, service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    private static func keychainValue(for service: String) throws -> Data {
        try keychainValue(account: NSUserName(), service: service)
    }

    private static func keychainValue(account: String, service: String) throws -> Data {
        var query = keychainQuery(account: account, service: service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            throw SigningError.commandFailed("Keychain read: \(status)")
        }
        return data
    }

    private static func saveKeychainValue(_ data: Data, for service: String) throws {
        try saveKeychainValue(data, account: NSUserName(), service: service)
    }

    private static func saveKeychainValue(_ data: Data, account: String, service: String) throws {
        let query = keychainQuery(account: account, service: service)
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw SigningError.commandFailed("Keychain write: \(status)")
        }
    }

    private static func keychainIdentity(for sha1: String) throws -> SecIdentity? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassIdentity,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnRef as String: true
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else {
            if status == errSecItemNotFound { return nil }
            throw SigningError.commandFailed("Keychain identity read: \(status)")
        }
        for item in (result as? [SecIdentity]) ?? [] {
            var certificate: SecCertificate?
            guard SecIdentityCopyCertificate(item, &certificate) == errSecSuccess,
                  let certificate
            else { continue }
            let digest = certificateSHA1(certificate)
            if digest.caseInsensitiveCompare(sha1) == .orderedSame { return item }
        }
        return nil
    }

    // MARK: 描述文件

    static func embeddedProfileURL(for bundle: URL) -> URL {
        let contentsDir = bundle.appendingPathComponent("Contents", isDirectory: true)
        let isMacOSLayout = FileSystemHelper.isDirectory(contentsDir.appendingPathComponent("MacOS", isDirectory: true))
            || FileManager.default.fileExists(atPath: contentsDir.appendingPathComponent("Info.plist").path)
        return isMacOSLayout
            ? contentsDir.appendingPathComponent("embedded.provisionprofile")
            : bundle.appendingPathComponent("embedded.mobileprovision")
    }

    public static func embeddedProfile(inApp app: URL) throws -> ProfileInfo {
        let preferred = embeddedProfileURL(for: app)
        if FileManager.default.fileExists(atPath: preferred.path) {
            return try readProfile(at: preferred)
        }
        let fallback = app.appendingPathComponent("embedded.mobileprovision")
        guard FileManager.default.fileExists(atPath: fallback.path) else {
            throw SigningError.missingEmbeddedProfile
        }
        return try readProfile(at: fallback)
    }

    public static func readProfile(at url: URL) throws -> ProfileInfo {
        guard ExternalTool.security.isAvailable else { throw SigningError.toolMissing("security") }
        let r = try ExternalTool.security.run(["cms", "-D", "-i", url.path])
        guard r.succeeded, !r.stdout.isEmpty else { throw SigningError.profileParse(r.combinedOutput) }
        return try parseProfile(plistData: Data(r.stdout.utf8))
    }

    /// Profile `application-identifier` 形如 `TEAMID.com.foo.bar` 或 `TEAMID.com.foo.*`。
    public static func profileAppID(_ appID: String, matches bundleID: String) -> Bool {
        guard let dot = appID.firstIndex(of: ".") else { return false }
        let allowed = String(appID[appID.index(after: dot)...])
        if allowed.hasSuffix(".*") { return bundleID.hasPrefix(String(allowed.dropLast())) }
        if allowed == "*" { return true }
        return bundleID == allowed
    }

    /// 按 appID（含通配）把已解析的 profile 配到最终 Bundle ID。
    public static func mapProfileAppIDs(
        _ profiles: [(url: URL, appID: String)],
        onto bundleIDs: [String]
    ) -> [String: URL] {
        var mapping: [String: URL] = [:]
        for bundleID in bundleIDs {
            if let match = profiles.first(where: { profileAppID($0.appID, matches: bundleID) }) {
                mapping[bundleID] = match.url
            }
        }
        return mapping
    }

    /// 读各 `.mobileprovision` 的 appID，再配到最终 Bundle ID。读失败的文件跳过。
    public static func mapProfiles(_ urls: [URL], onto bundleIDs: [String]) -> [String: URL] {
        let profiles = urls.compactMap { url -> (URL, String)? in
            guard let info = try? readProfile(at: url), let appID = info.appID else { return nil }
            return (url, appID)
        }
        return mapProfileAppIDs(profiles, onto: bundleIDs)
    }

    static func parseProfile(plistData: Data) throws -> ProfileInfo {
        guard let dict = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
            throw SigningError.profileParse(L("signing.profileParse.invalidPlist"))
        }
        var info = ProfileInfo(name: dict["Name"] as? String,
                               teamID: (dict["TeamIdentifier"] as? [String])?.first,
                               appID: nil,
                               expirationDate: dict["ExpirationDate"] as? Date,
                               provisionedDevices: (dict["ProvisionedDevices"] as? [String]) ?? [],
                               entitlementsXML: "")
        if let ent = dict["Entitlements"] as? [String: Any] {
            info.appID = ent["application-identifier"] as? String
            let data = try PropertyListSerialization.data(fromPropertyList: ent, format: .xml, options: 0)
            info.entitlementsXML = String(decoding: data, as: UTF8.self)
        }
        return info
    }

    public static func validateProfile(
        _ profile: ProfileInfo,
        identityName: String,
        bundleID: String,
        now: Date = Date()
    ) throws {
        guard let expiration = profile.expirationDate, expiration >= now else {
            throw SigningError.profileExpired
        }
        guard let expectedTeam = profile.teamID, !expectedTeam.isEmpty else {
            throw SigningError.profileParse(L("signing.profileParse.missingTeamIdentifier"))
        }
        let identityTeam = teamID(fromIdentityName: identityName) ?? ""
        guard identityTeam == expectedTeam else {
            throw SigningError.teamMismatch(expected: expectedTeam, actual: identityTeam)
        }
        guard let appID = profile.appID, let dot = appID.firstIndex(of: ".") else {
            throw SigningError.profileParse(L("signing.profileParse.missingApplicationIdentifier"))
        }
        let allowedBundle = String(appID[appID.index(after: dot)...])
        let matches: Bool
        if allowedBundle == "*" {
            matches = true
        } else if allowedBundle.hasSuffix(".*") {
            matches = bundleID.hasPrefix(String(allowedBundle.dropLast()))
        } else {
            matches = bundleID == allowedBundle
        }
        guard matches else {
            throw SigningError.bundleIDMismatch(profile: appID, bundleID: bundleID)
        }
    }

    public static func validateEntitlementsSubset(
        requested: [String: Any],
        allowed: [String: Any]
    ) throws {
        for (key, value) in requested {
            guard let allowedValue = allowed[key] else {
                throw SigningError.entitlementNotAllowed(key)
            }
            if ["application-identifier", "com.apple.developer.team-identifier", "keychain-access-groups"]
                .contains(key) {
                continue
            }
            guard propertyListEqual(value, allowedValue) else { throw SigningError.entitlementNotAllowed(key) }
        }
    }

    private static func propertyListEqual(_ lhs: Any, _ rhs: Any) -> Bool {
        switch (lhs, rhs) {
        case let (left as [String: Any], right as [String: Any]):
            return left.count == right.count && left.allSatisfy {
                guard let other = right[$0.key] else { return false }
                return propertyListEqual($0.value, other)
            }
        case let (left as [Any], right as [Any]):
            return left.count == right.count && zip(left, right).allSatisfy { propertyListEqual($0, $1) }
        case let (left as NSObject, right as NSObject):
            return left.isEqual(right)
        default:
            return false
        }
    }

    public static func requireSuccess(_ result: CommandResult, step: String) throws {
        guard result.succeeded else {
            throw SigningError.commandFailed(
                L("signing.error.stepFailed", step, result.exitCode, result.combinedOutput)
            )
        }
    }

    public static func rejectUnsupportedExtensions(in app: URL) throws {
        let extensions = FileSystemHelper.allFiles(in: app) {
            ["appex"].contains($0.pathExtension.lowercased())
        }
        guard extensions.isEmpty else {
            throw SigningError.unsupportedExtensions(extensions.map(\.lastPathComponent).sorted())
        }
    }

    static func parsePlistDictionary(_ text: String) throws -> [String: Any] {
        guard let start = text.range(of: "<?xml"),
              let end = text.range(of: "</plist>", options: .backwards)
        else {
            throw SigningError.profileParse(L("signing.profileParse.entitlementsPlistNotFound"))
        }
        let xml = String(text[start.lowerBound..<end.upperBound])
        let object = try PropertyListSerialization.propertyList(from: Data(xml.utf8), format: nil)
        guard let dictionary = object as? [String: Any] else {
            throw SigningError.profileParse(L("signing.profileParse.entitlementsRootNotDictionary"))
        }
        return dictionary
    }

    static func signedEntitlements(at app: URL) throws -> [String: Any] {
        let result = try ExternalTool.codesign.run(["-d", "--entitlements", ":-", app.path])
        try requireSuccess(result, step: L("signing.step.readEntitlements"))
        return try parsePlistDictionary(result.combinedOutput)
    }

    // MARK: 越狱 / 本地(伪签名),由内向外

    @discardableResult
    public static func resignJailbreak(app: URL, method: SignMethod, entitlements: URL? = nil,
                                       log: inout [String]) throws -> Bool {
        let order = signingOrder(app: app)
        for file in order {
            let r: CommandResult
            switch method {
            case .ldid:
                guard ExternalTool.ldid.isAvailable else { throw SigningError.toolMissing("ldid(brew install ldid)") }
                r = (file == app && entitlements != nil)
                    ? try BinaryService.ldidSign(fileAt: file, entitlements: entitlements)
                    : try BinaryService.ldidSign(fileAt: file)
            case .codesignAdhoc:
                r = (file == app && entitlements != nil)
                    ? try BinaryService.adhocSign(fileAt: file, entitlements: entitlements)
                    : try BinaryService.adhocSign(fileAt: file)
            case .none:
                log.append(L("signing.log.skipped", file.lastPathComponent))
                continue
            }
            try requireSuccess(r, step: L("signing.step.signFile", file.lastPathComponent))
            log.append(L("signing.log.signed", file.lastPathComponent))
        }
        if method == .codesignAdhoc {
            let verify = try ExternalTool.codesign.run(["--verify", "--strict", "--verbose=4", app.path])
            try requireSuccess(verify, step: L("signing.step.finalVerify"))
            log.append(L("signing.log.strictVerifyPassed"))
        }
        return true
    }

    // MARK: 真机(真实证书,由内向外逐层)

    public struct RealResignOptions: Sendable {
        public var identity: SigningIdentity
        public var profileURL: URL
        public var overrideBundleID: String?
        public init(identity: SigningIdentity, profileURL: URL, overrideBundleID: String? = nil) {
            self.identity = identity
            self.profileURL = profileURL
            self.overrideBundleID = overrideBundleID
        }
    }

    /// 真机重签。iOS 包走 zsign；电脑 .app 仍走下面的 codesign。
    public static func resignRealDevice(app: URL, options: RealResignOptions, log: inout [String]) throws {
        if IpaZsignSigner.isIOSAppBundle(app) {
            try resignIOSAppWithZsign(
                app: app,
                identity: options.identity,
                profilesByBundleID: [:],
                overrideBundleID: options.overrideBundleID,
                extraProfiles: [options.profileURL],
                log: &log
            )
            return
        }
        guard ExternalTool.codesign.isAvailable else { throw SigningError.toolMissing("codesign") }

        let profile = try readProfile(at: options.profileURL)
        try rejectUnsupportedExtensions(in: app)
        let originalPlist = try IpaService.infoPlist(appBundle: app)
        let originalBundleID = originalPlist["CFBundleIdentifier"] as? String ?? ""
        let targetBundleID = options.overrideBundleID ?? originalBundleID
        try validateProfile(
            profile,
            identityName: options.identity.name,
            bundleID: targetBundleID
        )
        let requestedEntitlements = try signedEntitlements(at: app)
        let allowedEntitlements = try parsePlistDictionary(profile.entitlementsXML)
        try validateEntitlementsSubset(requested: requestedEntitlements, allowed: allowedEntitlements)
        log.append(L("signing.log.profileInfo", profile.name ?? "?", profile.appID ?? "?"))

        // 写 entitlements 到临时文件
        let entDir = try FileSystemHelper.makeTemporaryDirectory(prefix: "ent")
        defer { try? FileManager.default.removeItem(at: entDir) } // 非关键清理，不覆盖主错误。
        let entURL = entDir.appendingPathComponent("entitlements.plist")
        try profile.entitlementsXML.write(to: entURL, atomically: true, encoding: .utf8)

        // 删除所有旧 _CodeSignature
        for dir in FileSystemHelper.allFiles(in: app, where: { $0.lastPathComponent == "_CodeSignature" && FileSystemHelper.isDirectory($0) }) {
            try FileManager.default.removeItem(at: dir)
        }
        let embedded = embeddedProfileURL(for: app)
        let rootSignature = embedded.deletingLastPathComponent().appendingPathComponent("_CodeSignature")
        if FileManager.default.fileExists(atPath: rootSignature.path) {
            try FileManager.default.removeItem(at: rootSignature)
        }

        // 装描述文件
        if FileManager.default.fileExists(atPath: embedded.path) {
            try FileManager.default.removeItem(at: embedded)
        }
        try FileManager.default.copyItem(at: options.profileURL, to: embedded)
        log.append(L("signing.log.embeddedWritten"))

        // 可选改 bundle id（使用进程内 PropertyListSerialization，避免 PlistBuddy 命令拼接并兼容 macOS Contents/Info.plist）
        if let bid = options.overrideBundleID {
            try updateInfoPlist(in: app, values: ["CFBundleIdentifier": bid])
            log.append(L("signing.log.bundleIDSet", bid))
        }

        // 由内向外:先内层(不带 entitlements),appex 带自身 entitlements(此处统一用 profile entitlements),最后主 App 带 entitlements
        let inner = signingOrder(app: app).filter { $0 != app }
        for file in inner {
            let isAppex = file.pathExtension == "appex"
            let r = try codesign(identity: options.identity, fileAt: file,
                                 entitlements: isAppex ? entURL : nil)
            if !r.succeeded {
                let hints = diagnose(r.combinedOutput)
                throw SigningError.commandFailed(
                    L("signing.error.signFileFailed", file.lastPathComponent, r.combinedOutput)
                        + "\n" + hints.joined(separator: "\n")
                )
            }
            log.append(L("signing.log.signed", file.lastPathComponent))
        }
        let mainResult = try codesign(identity: options.identity, fileAt: app, entitlements: entURL)
        if !mainResult.succeeded {
            let hints = diagnose(mainResult.combinedOutput)
            throw SigningError.commandFailed(
                L("signing.error.signMainAppFailed", mainResult.combinedOutput)
                    + "\n" + hints.joined(separator: "\n")
            )
        }
        log.append(L("signing.log.signedMainApp"))

        let verify = try ExternalTool.codesign.run(["--verify", "--strict", "--verbose=4", app.path])
        try requireSuccess(verify, step: L("signing.step.finalVerify"))
        log.append(L("signing.log.strictVerifyPassed"))
    }

    /// 读取主 App 自身（而非嵌套扩展）的 Bundle ID。
    public static func rootBundleID(
        of app: URL,
        overridingRootBundleID: String? = nil
    ) throws -> String {
        let override = overridingRootBundleID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !override.isEmpty { return override }
        let plist = try IpaService.infoPlist(appBundle: app)
        let bundleID = (plist["CFBundleIdentifier"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !bundleID.isEmpty else {
            throw SigningError.profileParse(
                L("signing.profileParse.missingBundleIdentifier", app.lastPathComponent)
            )
        }
        return bundleID
    }

    public static func profileBundleIDs(
        in app: URL,
        overridingRootBundleID: String? = nil,
        excludingRelativePaths: Set<String> = []
    ) throws -> [String] {
        try bundleIDEntries(in: app, overridingRootBundleID: overridingRootBundleID)
            .filter { !isExcluded($0.url, from: app, relativePaths: excludingRelativePaths) }
            .map(\.effectiveID)
    }

    public static func missingProfileBundleIDs(
        in app: URL,
        profilesByBundleID: [String: URL],
        overridingRootBundleID: String? = nil,
        excludingRelativePaths: Set<String> = []
    ) throws -> [String] {
        let entries = try bundleIDEntries(
            in: app,
            overridingRootBundleID: overridingRootBundleID,
            excludingRelativePaths: excludingRelativePaths
        )
        return entries.compactMap { entry in
            profilesByBundleID[entry.effectiveID] == nil ? entry.effectiveID : nil
        }.sorted()
    }

    /// 真机签名图。
    /// iOS / IPA：zsign，一份描述文件签整包（和 LoadController 一样）。
    /// 电脑 .app：仍按 bundle 映射走 codesign。
    public static func resignRealDeviceGraph(
        app: URL,
        recipe: RealDeviceSigningRecipe,
        overrideBundleID: String? = nil,
        entitlementsPolicy: SigningEntitlementsPolicy = .requireAppSubsetOfProfile,
        log: inout [String]
    ) throws {
        try resignRealDeviceGraph(
            app: app,
            identity: SigningIdentity(id: recipe.identityID, name: recipe.identityName),
            profilesByBundleID: recipe.profilesByBundleID,
            overrideBundleID: overrideBundleID,
            entitlementsPolicy: entitlementsPolicy,
            p12URL: recipe.p12URL,
            p12Password: recipe.p12Password,
            log: &log
        )
    }

    public static func resignRealDeviceGraph(
        app: URL,
        identity: SigningIdentity,
        profilesByBundleID: [String: URL],
        overrideBundleID: String? = nil,
        entitlementsPolicy: SigningEntitlementsPolicy = .requireAppSubsetOfProfile,
        p12URL: URL? = nil,
        p12Password: String? = nil,
        log: inout [String]
    ) throws {
        if IpaZsignSigner.isIOSAppBundle(app) {
            try resignIOSAppWithZsign(
                app: app,
                identity: identity,
                profilesByBundleID: profilesByBundleID,
                overrideBundleID: overrideBundleID,
                p12URL: p12URL,
                p12Password: p12Password,
                log: &log
            )
            return
        }
        guard ExternalTool.codesign.isAvailable else { throw SigningError.toolMissing("codesign") }
        if let overrideBundleID {
            try rewriteBundleIDGraph(in: app, rootBundleID: overrideBundleID)
        }
        let bundles = try profileBundles(in: app)
        let missing = try missingProfileBundleIDs(
            in: app,
            profilesByBundleID: profilesByBundleID,
            overridingRootBundleID: overrideBundleID
        )
        guard missing.isEmpty else { throw SigningError.missingProfileMappings(missing) }

        let bundleIDs = try bundleIDsByURL(in: app)
        var profilesByPath: [String: (bundleID: String, url: URL, info: ProfileInfo)] = [:]
        for bundle in bundles {
            let plist = try IpaService.infoPlist(appBundle: bundle)
            let bundleID = bundleIDs[bundle.standardizedFileURL] ?? (plist["CFBundleIdentifier"] as? String ?? "")
            guard let profileURL = profilesByBundleID[bundleID] else {
                throw SigningError.missingProfileMappings([bundleID])
            }
            let profile = try readProfile(at: profileURL)
            try validateProfile(profile, identityName: identity.name, bundleID: bundleID)
            if entitlementsPolicy == .requireAppSubsetOfProfile {
                let requestedEntitlements = try signedEntitlements(at: bundle)
                let allowedEntitlements = try parsePlistDictionary(profile.entitlementsXML)
                try validateEntitlementsSubset(
                    requested: requestedEntitlements,
                    allowed: allowedEntitlements
                )
            }
            profilesByPath[bundle.standardizedFileURL.path] = (bundleID, profileURL, profile)
        }

        if let overrideBundleID {
            try updateInfoPlist(
                in: app,
                values: ["CFBundleIdentifier": overrideBundleID]
            )
            log.append(L("signing.log.mainBundleIDSet", overrideBundleID))
        }

        for directory in FileSystemHelper.allFiles(in: app, where: {
            $0.lastPathComponent == "_CodeSignature" && FileSystemHelper.isDirectory($0)
        }) {
            try FileManager.default.removeItem(at: directory)
        }

        let entitlementsDirectory = try FileSystemHelper.makeTemporaryDirectory(prefix: "sign-graph")
        defer { try? FileManager.default.removeItem(at: entitlementsDirectory) }
        var entitlementsByPath: [String: URL] = [:]
        for bundle in bundles {
            guard let mapping = profilesByPath[bundle.standardizedFileURL.path] else { continue }
            let embedded = embeddedProfileURL(for: bundle)
            if FileManager.default.fileExists(atPath: embedded.path) {
                try FileManager.default.removeItem(at: embedded)
            }
            try FileManager.default.copyItem(at: mapping.url, to: embedded)
            let entitlements = entitlementsDirectory
                .appendingPathComponent("\(stableFileName(mapping.bundleID)).plist")
            try mapping.info.entitlementsXML.write(to: entitlements, atomically: true, encoding: .utf8)
            entitlementsByPath[bundle.standardizedFileURL.path] = entitlements
            log.append(L("signing.log.profileMapped", mapping.bundleID))
        }

        for node in signingOrder(app: app) {
            let entitlement = entitlementsByPath[node.standardizedFileURL.path]
            let result = try codesign(identity: identity, fileAt: node, entitlements: entitlement)
            try requireSuccess(result, step: L("signing.step.signFile", node.lastPathComponent))
            log.append(L("signing.log.signedNode", node.lastPathComponent))
        }
        let verify = try ExternalTool.codesign.run(["--verify", "--strict", "--verbose=4", app.path])
        try requireSuccess(verify, step: L("signing.step.finalVerify"))
        log.append(L("signing.log.graphVerifyPassed"))
    }

    /// 返回主 App 与嵌套 bundle 的最终 Bundle ID。改主 ID 时，沿用原主 ID 前缀的组件同步改名。
    public static func bundleIDsByURL(
        in app: URL,
        overridingRootBundleID: String? = nil
    ) throws -> [URL: String] {
        try bundleIDEntries(in: app, overridingRootBundleID: overridingRootBundleID)
            .reduce(into: [URL: String]()) { result, entry in
                result[entry.url.standardizedFileURL] = entry.effectiveID
            }
    }

    private struct BundleIDEntry {
        let url: URL
        let effectiveID: String
    }

    private static func bundleIDEntries(
        in app: URL,
        overridingRootBundleID: String?,
        excludingRelativePaths: Set<String> = []
    ) throws -> [BundleIDEntry] {
        let bundles = try profileBundles(in: app)
        let rootPlist = try IpaService.infoPlist(appBundle: app)
        let originalRootID = rootPlist["CFBundleIdentifier"] as? String ?? ""
        return try bundles.compactMap { bundle in
            guard !isExcluded(bundle, from: app, relativePaths: excludingRelativePaths) else { return nil }
            let plist = try IpaService.infoPlist(appBundle: bundle)
            guard let originalID = plist["CFBundleIdentifier"] as? String, !originalID.isEmpty else {
                throw SigningError.profileParse(
                    L("signing.profileParse.missingBundleIdentifier", bundle.lastPathComponent)
                )
            }
            return BundleIDEntry(
                url: bundle,
                effectiveID: transformedBundleID(
                    originalID,
                    rootOriginalID: originalRootID,
                    rootBundleID: overridingRootBundleID
                )
            )
        }
    }

    public static func transformedBundleID(
        _ originalID: String,
        rootOriginalID: String,
        rootBundleID: String?
    ) -> String {
        guard let rootBundleID, !rootOriginalID.isEmpty else { return originalID }
        if originalID == rootOriginalID { return rootBundleID }
        guard originalID.hasPrefix(rootOriginalID + ".") else { return originalID }
        return rootBundleID + String(originalID.dropFirst(rootOriginalID.count))
    }

    /// 同步修改主 App 及其以主 Bundle ID 为前缀的嵌套组件。
    @discardableResult
    public static func rewriteBundleIDGraph(in app: URL, rootBundleID: String) throws -> [String] {
        let rootPlist = try IpaService.infoPlist(appBundle: app)
        let originalRootID = rootPlist["CFBundleIdentifier"] as? String ?? ""
        var changed: [String] = []
        for bundle in try profileBundles(in: app) {
            guard let plist = try? IpaService.infoPlist(appBundle: bundle) else { continue }
            guard let originalID = plist["CFBundleIdentifier"] as? String else { continue }
            let finalID = transformedBundleID(
                originalID,
                rootOriginalID: originalRootID,
                rootBundleID: rootBundleID
            )
            guard finalID != originalID else { continue }
            try updateInfoPlist(in: bundle, values: ["CFBundleIdentifier": finalID])
            changed.append("\(originalID) → \(finalID)")
        }
        return changed
    }

    private static func profileBundles(in app: URL) throws -> [URL] {
        var bundles = FileSystemHelper.allFiles(in: app) {
            let ext = $0.pathExtension.lowercased()
            return FileSystemHelper.isDirectory($0) && ["appex", "app", "xpc"].contains(ext)
        }
        bundles.removeAll { $0.standardizedFileURL == app.standardizedFileURL }
        bundles.sort { $0.pathComponents.count > $1.pathComponents.count }
        bundles.append(app)
        return bundles
    }

    private static func isExcluded(
        _ bundle: URL,
        from app: URL,
        relativePaths: Set<String>
    ) -> Bool {
        guard !relativePaths.isEmpty else { return false }
        let root = app.standardizedFileURL.path + "/"
        let path = bundle.standardizedFileURL.path
        guard path.hasPrefix(root) else { return false }
        let relative = String(path.dropFirst(root.count))
        return relativePaths.contains { relative == $0 || relative.hasPrefix($0 + "/") }
    }

    private static func updateInfoPlist(in bundle: URL, values: [String: String]) throws {
        let plistURL = IpaService.infoPlistURL(appBundle: bundle)
        let data = try Data(contentsOf: plistURL)
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard var plist = try PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: &format
        ) as? [String: Any] else {
            throw SigningError.profileParse(
                L("signing.profileParse.invalidInfoPlist", bundle.lastPathComponent)
            )
        }
        for (key, value) in values { plist[key] = value }
        try PropertyListSerialization.data(
            fromPropertyList: plist,
            format: format,
            options: 0
        ).write(to: plistURL, options: .atomic)
    }

    private static func stableFileName(_ value: String) -> String {
        value.map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" ? $0 : "_" }
            .reduce(into: "") { $0.append($1) }
    }

    @discardableResult
    static func codesign(identity: SigningIdentity, fileAt url: URL, entitlements: URL?) throws -> CommandResult {
        // 优先用 SHA-1 指纹（identity.id），避免钥匙串存在同名续期证书时 codesign 报 ambiguous。
        let signer = identity.id.isEmpty ? identity.name : identity.id
        var args = ["-f", "-s", signer]
        if let entitlements { args += ["--entitlements", entitlements.path] }
        args.append(url.path)
        return try ExternalTool.codesign.run(args)
    }

    // MARK: 由内向外的签名顺序

    /// 返回签名顺序：动态库/Framework → PlugIns、Watch、AppClips 等嵌套 bundle → 主 App。
    public static func signingOrder(app: URL) -> [URL] {
        var files = FileSystemHelper.allFiles(in: app) {
            let ext = $0.pathExtension.lowercased()
            return ext == "dylib" || ["framework", "appex", "app", "xpc"].contains(ext)
        }
        // 深度倒序:路径组件多的先签
        files.sort { $0.pathComponents.count > $1.pathComponents.count }
        files.append(app)   // 主 App 最后
        return files
    }

    // MARK: IPA 级封装(解包 → 逐层重签 → 重打包)

    static func repackage(extractDir: URL, to output: URL) throws {
        guard !FileManager.default.fileExists(atPath: output.path) else {
            throw SigningError.commandFailed(L("signing.error.outputExists", output.path))
        }
        try IpaService.validatePayloadStructure(in: extractDir)
        let temporaryOutput = output.deletingLastPathComponent()
            .appendingPathComponent(".sign-\(UUID().uuidString).ipa")
        defer { try? FileManager.default.removeItem(at: temporaryOutput) } // 失败时删除未发布归档。
        let topItems = try FileManager.default.contentsOfDirectory(atPath: extractDir.path)
        try IpaService.validateZipTopLevelItems(topItems)
        let r = try ExternalTool.zip.run(
            ["-qry", "-X", temporaryOutput.path, "-nw", "--"] + topItems,
            currentDirectory: extractDir
        )
        guard r.succeeded else { throw SigningError.commandFailed(r.combinedOutput) }
        _ = try ArchiveSafety.validateZIP(at: temporaryOutput)
        try FileManager.default.moveItem(at: temporaryOutput, to: output)
    }

    public static func resignIPAJailbreak(ipaAt url: URL, method: SignMethod,
                                          entitlements: URL? = nil, output: URL? = nil) throws -> (URL, [String]) {
        var log: [String] = []
        let work = try FileSystemHelper.makeTemporaryDirectory(prefix: "sign-ipa")
        defer { try? FileManager.default.removeItem(at: work) }
        let extractDir = work.appendingPathComponent("x")
        try IpaService.unzip(url, to: extractDir)
        try IpaService.validatePayloadStructure(in: extractDir)
        let app = try IpaService.locateApp(in: extractDir)
        _ = try resignJailbreak(app: app, method: method, entitlements: entitlements, log: &log)
        let proposed = url.deletingPathExtension().appendingPathExtension("signed").appendingPathExtension("ipa")
        let out = output ?? FileSystemHelper.uniqueOutputURL(basedOn: proposed)
        try repackage(extractDir: extractDir, to: out)
        log.append(L("signing.log.repackaged", out.lastPathComponent))
        return (out, log)
    }

    public static func resignIPARealDevice(ipaAt url: URL, options: RealResignOptions,
                                           output: URL? = nil) throws -> (URL, [String]) {
        let recipe = RealDeviceSigningRecipe(
            identityID: options.identity.id,
            identityName: options.identity.name,
            profilesByBundleID: [:]
        )
        return try resignIPARealDeviceGraph(
            ipaAt: url,
            recipe: recipe,
            overrideBundleID: options.overrideBundleID,
            extraProfiles: [options.profileURL],
            output: output
        )
    }

    /// 手机 IPA 证书签名：zsign 直接签整包，不再用 codesign 按扩展逐层签。
    public static func resignIPARealDeviceGraph(
        ipaAt url: URL,
        recipe: RealDeviceSigningRecipe,
        overrideBundleID: String? = nil,
        entitlementsPolicy: SigningEntitlementsPolicy = .requireAppSubsetOfProfile,
        extraProfiles: [URL] = [],
        output: URL? = nil
    ) throws -> (URL, [String]) {
        _ = entitlementsPolicy
        var log: [String] = []
        let proposed = url.deletingPathExtension().appendingPathExtension("signed").appendingPathExtension("ipa")
        let out = output ?? FileSystemHelper.uniqueOutputURL(basedOn: proposed)
        let identity = SigningIdentity(id: recipe.identityID, name: recipe.identityName)
        try resignIOSIpaWithZsign(
            ipa: url,
            output: out,
            identity: identity,
            profilesByBundleID: recipe.profilesByBundleID,
            overrideBundleID: overrideBundleID,
            extraProfiles: extraProfiles,
            p12URL: recipe.p12URL,
            p12Password: recipe.p12Password,
            log: &log
        )
        return (out, log)
    }

    /// 已解包的 iOS .app：zsign 就地重签，调用方再打包。
    public static func resignIOSAppWithZsign(
        app: URL,
        identity: SigningIdentity,
        profilesByBundleID: [String: URL],
        overrideBundleID: String? = nil,
        extraProfiles: [URL] = [],
        p12URL: URL? = nil,
        p12Password: String? = nil,
        log: inout [String]
    ) throws {
        let effectiveBundleID = try? rootBundleID(of: app, overridingRootBundleID: overrideBundleID)
        let materials = try prepareZsignMaterials(
            identity: identity,
            profilesByBundleID: profilesByBundleID,
            effectiveBundleID: effectiveBundleID,
            extraProfiles: extraProfiles,
            p12URL: p12URL,
            p12Password: p12Password
        )
        defer { materials.cleanup() }
        try IpaZsignSigner.sign(
            input: app,
            p12URL: materials.p12URL,
            p12Password: materials.p12Password,
            provisionURL: materials.provisionURL,
            bundleIDOverride: overrideBundleID,
            log: &log
        )
    }

    static func resignIOSIpaWithZsign(
        ipa: URL,
        output: URL,
        identity: SigningIdentity,
        profilesByBundleID: [String: URL],
        overrideBundleID: String?,
        extraProfiles: [URL],
        p12URL: URL? = nil,
        p12Password: String? = nil,
        log: inout [String]
    ) throws {
        let trimmedOverride = overrideBundleID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveBundleID = (trimmedOverride?.isEmpty == false ? trimmedOverride : nil)
            ?? ipaMainBundleID(ipaAt: ipa)
        let materials = try prepareZsignMaterials(
            identity: identity,
            profilesByBundleID: profilesByBundleID,
            effectiveBundleID: effectiveBundleID,
            extraProfiles: extraProfiles,
            p12URL: p12URL,
            p12Password: p12Password
        )
        defer { materials.cleanup() }
        try IpaZsignSigner.sign(
            input: ipa,
            p12URL: materials.p12URL,
            p12Password: materials.p12Password,
            provisionURL: materials.provisionURL,
            outputIPA: output,
            bundleIDOverride: overrideBundleID,
            log: &log
        )
    }

    private static func ipaMainBundleID(ipaAt ipa: URL) -> String? {
        guard ExternalTool.unzip.isAvailable else { return nil }
        guard let list = try? ExternalTool.unzip.run(["-Z1", ipa.path]), list.succeeded else {
            return nil
        }
        let candidates = list.stdout
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .filter { entry in
                let parts = entry.split(separator: "/")
                return parts.count == 3
                    && parts[0] == "Payload"
                    && parts[1].lowercased().hasSuffix(".app")
                    && parts[2] == "Info.plist"
            }
        guard candidates.count == 1,
              let plistEntry = candidates.first,
              (try? ArchiveSafety.validatePath(plistEntry)) != nil,
              let tempDir = try? FileSystemHelper.makeTemporaryDirectory(prefix: "ipa-bundleid")
        else { return nil }
        defer { try? FileManager.default.removeItem(at: tempDir) }
        guard let extract = try? ExternalTool.unzip.run(
            ["-qq", "-o", ipa.path, plistEntry, "-d", tempDir.path]
        ), extract.succeeded else {
            return nil
        }
        let plistURL = tempDir.appendingPathComponent(plistEntry).standardizedFileURL
        let rootPrefix = tempDir.standardizedFileURL.path + "/"
        guard plistURL.path.hasPrefix(rootPrefix),
              (try? plistURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
              let data = try? Data(contentsOf: plistURL),
              let obj = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dict = obj as? [String: Any],
              let bundleID = (dict["CFBundleIdentifier"] as? String)?
                  .trimmingCharacters(in: .whitespacesAndNewlines),
              !bundleID.isEmpty
        else { return nil }
        return bundleID
    }

    private struct ZsignMaterials {
        var p12URL: URL
        var p12Password: String
        var provisionURL: URL
        var workDirectory: URL

        func cleanup() {
            try? FileManager.default.removeItem(at: workDirectory)
        }
    }

    private static func prepareZsignMaterials(
        identity: SigningIdentity,
        profilesByBundleID: [String: URL],
        effectiveBundleID: String?,
        extraProfiles: [URL],
        p12URL: URL? = nil,
        p12Password: String? = nil
    ) throws -> ZsignMaterials {
        guard ExternalTool.zsign.isAvailable else {
            throw SigningError.toolMissing(IpaZsignSigner.installHint)
        }
        let provision = IpaZsignSigner.primaryProvision(
            profilesByBundleID: profilesByBundleID,
            preferring: effectiveBundleID,
            extraProfiles: extraProfiles
        )
        guard let provision else {
            throw SigningError.missingProfileMappings(["mobileprovision"])
        }
        let profile = try readProfile(at: provision)
        try validateZsignProfile(profile, identityName: identity.name, bundleID: effectiveBundleID)
        let work = try FileSystemHelper.makeTemporaryDirectory(prefix: "ipa-zsign-cred")
        do {
            if let p12URL, FileManager.default.fileExists(atPath: p12URL.path) {
                let password = resolvedDeveloperCertificatePassword(p12Password)
                return ZsignMaterials(
                    p12URL: p12URL,
                    p12Password: password,
                    provisionURL: provision,
                    workDirectory: work
                )
            }
            let p12 = try IpaZsignSigner.resolveP12(for: identity, workDirectory: work)
            return ZsignMaterials(
                p12URL: p12.url,
                p12Password: p12.password,
                provisionURL: provision,
                workDirectory: work
            )
        } catch {
            try? FileManager.default.removeItem(at: work)
            throw error
        }
    }

    /// zsign 用描述文件覆盖 entitlements，预检过期、Team 与主 Bundle ID，不要求原包能力 ⊆ profile。
    public static func validateZsignProfile(
        _ profile: ProfileInfo,
        identityName: String,
        bundleID: String? = nil,
        now: Date = Date()
    ) throws {
        guard let expiration = profile.expirationDate, expiration >= now else {
            throw SigningError.profileExpired
        }
        guard let expectedTeam = profile.teamID, !expectedTeam.isEmpty else {
            throw SigningError.profileParse(L("signing.profileParse.missingTeamIdentifier"))
        }
        let identityTeam = teamID(fromIdentityName: identityName) ?? ""
        if !identityTeam.isEmpty, identityTeam != expectedTeam {
            throw SigningError.teamMismatch(expected: expectedTeam, actual: identityTeam)
        }
        if let trimmedBundleID = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedBundleID.isEmpty {
            guard let appID = profile.appID, appID.contains(".") else {
                throw SigningError.profileParse(L("signing.profileParse.missingApplicationIdentifier"))
            }
            guard profileAppID(appID, matches: trimmedBundleID) else {
                throw SigningError.bundleIDMismatch(profile: appID, bundleID: trimmedBundleID)
            }
        }
    }

    // MARK: 错误诊断

    /// 根据 codesign 输出给出常见失败中文提示。
    public static func diagnose(_ output: String) -> [String] {
        let o = output.lowercased()
        var hints: [String] = []
        if o.contains("entitlement") && (o.contains("not allowed") || o.contains("do not match") || o.contains("invalid")) {
            hints.append(L("signing.hint.entitlements"))
        }
        if o.contains("bundle") && o.contains("identifier") || o.contains("does not match") && o.contains("identifier") {
            hints.append(L("signing.hint.bundleID"))
        }
        if o.contains("expired") || o.contains("has expired") {
            hints.append(L("signing.hint.expired"))
        }
        if o.contains("no identity found") || o.contains("unable to find") && o.contains("identity") {
            hints.append(L("signing.hint.noIdentity"))
        }
        if o.contains("resource fork") || o.contains("resource envelope") {
            hints.append(L("signing.hint.resourceFork"))
        }
        if hints.isEmpty { hints.append(L("signing.hint.generic")) }
        return hints
    }
}
