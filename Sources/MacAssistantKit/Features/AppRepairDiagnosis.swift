import Darwin
import Foundation

public enum AppSignatureHealth: String, Sendable, Equatable {
    case valid
    case adhoc
    case broken
    case unknown
}

public enum AppGatekeeperHealth: String, Sendable, Equatable {
    case allowed
    case blocked
    case unknown
}

public enum AppRepairRecommendation: String, Sendable, Equatable {
    case healthy
    case removeQuarantine
    case removeQuarantineAndResign
    case resignOnly
    case openPrivacySettings
}

public struct AppRepairDiagnosis: Sendable, Equatable {
    public let appURL: URL
    public let displayName: String
    public let bundleVersion: String?
    public let bundleIdentifier: String?
    public let hasQuarantine: Bool
    public let hasProvenance: Bool
    public let signatureHealth: AppSignatureHealth
    public let gatekeeperHealth: AppGatekeeperHealth
    public let signatureDetail: String
    public let gatekeeperDetail: String

    public init(
        appURL: URL,
        displayName: String,
        bundleVersion: String?,
        bundleIdentifier: String?,
        hasQuarantine: Bool,
        hasProvenance: Bool,
        signatureHealth: AppSignatureHealth,
        gatekeeperHealth: AppGatekeeperHealth,
        signatureDetail: String,
        gatekeeperDetail: String
    ) {
        self.appURL = appURL
        self.displayName = displayName
        self.bundleVersion = bundleVersion
        self.bundleIdentifier = bundleIdentifier
        self.hasQuarantine = hasQuarantine
        self.hasProvenance = hasProvenance
        self.signatureHealth = signatureHealth
        self.gatekeeperHealth = gatekeeperHealth
        self.signatureDetail = signatureDetail
        self.gatekeeperDetail = gatekeeperDetail
    }

    public var hasIsolationAttributes: Bool {
        hasQuarantine
    }

    public var recommendation: AppRepairRecommendation {
        if hasIsolationAttributes && signatureHealth == .broken {
            return .removeQuarantineAndResign
        }
        if hasIsolationAttributes {
            return .removeQuarantine
        }
        if signatureHealth == .broken {
            return .resignOnly
        }
        if gatekeeperHealth == .blocked {
            return .openPrivacySettings
        }
        return .healthy
    }

    public var canOneClickRepair: Bool {
        switch recommendation {
        case .removeQuarantine, .removeQuarantineAndResign, .resignOnly:
            return true
        case .healthy, .openPrivacySettings:
            return false
        }
    }
}

public struct SmartRepairResult: Sendable, Equatable {
    public let removedQuarantine: Bool
    public let resigned: Bool
    public let log: String
    public let updatedDiagnosis: AppRepairDiagnosis
}

public extension RepairService {

    /// 只读读取文件或目录的扩展属性名称（不跟随符号链接）。
    static func extendedAttributeNames(at url: URL) -> Set<String> {
        let path = url.path
        let size = listxattr(path, nil, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return [] }
        var buffer = [CChar](repeating: 0, count: size)
        let read = listxattr(path, &buffer, size, XATTR_NOFOLLOW)
        guard read > 0 else { return [] }

        var names: Set<String> = []
        var start = 0
        for index in 0..<read {
            if buffer[index] == 0 {
                if index > start {
                    let slice = Array(buffer[start..<index]) + [0]
                    if let name = String(validatingUTF8: slice) {
                        names.insert(name)
                    }
                }
                start = index + 1
            }
        }
        return names
    }

    /// 根据 `codesign --verify` 和 `codesign -dv` 的输出判断签名健康度。
    static func classifySignature(
        verifySucceeded: Bool,
        verifyOutput: String,
        detailsOutput: String
    ) -> AppSignatureHealth {
        let detailsLower = detailsOutput.lowercased()
        let verifyLower = verifyOutput.lowercased()
        if verifySucceeded {
            let isAdhoc = detailsOutput
                .split(whereSeparator: \.isNewline)
                .contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == "signature=adhoc" }
            if isAdhoc {
                return .adhoc
            }
            return .valid
        }
        if verifyLower.contains("not signed")
            || verifyLower.contains("invalid signature")
            || verifyLower.contains("code object is not signed")
            || verifyLower.contains("sealed resource")
            || verifyLower.contains("modified")
            || verifyLower.contains("unsealed")
            || verifyLower.contains("broken")
            || detailsLower.contains("not signed")
        {
            return .broken
        }
        return verifyOutput.isEmpty && detailsOutput.isEmpty ? .unknown : .broken
    }

    /// 根据 `spctl --assess --type execute` 的输出判断 Gatekeeper 状态。
    static func classifyGatekeeper(
        assessSucceeded: Bool,
        assessOutput: String
    ) -> AppGatekeeperHealth {
        if assessSucceeded { return .allowed }
        let lower = assessOutput.lowercased()
        if lower.contains("rejected") || lower.contains("unnotarized") || lower.contains("no usable signature") {
            return .blocked
        }
        return assessOutput.isEmpty ? .unknown : .blocked
    }

    /// 对选中的 `.app` 做快速只读体检：检查隔离属性、签名有效性和 Gatekeeper 状态。
    static func diagnose(app: URL) -> AppRepairDiagnosis {
        let displayName = MacAppLibrary.displayName(of: app)
        let plist = try? IpaService.infoPlist(appBundle: app)
        let bundleVersion = (plist?["CFBundleShortVersionString"] as? String)
            ?? (plist?["CFBundleVersion"] as? String)
        let bundleIdentifier = plist?["CFBundleIdentifier"] as? String

        var attrs = extendedAttributeNames(at: app)
        if let executableName = plist?["CFBundleExecutable"] as? String, !executableName.isEmpty {
            let execURL = app.appendingPathComponent("Contents/MacOS/\(executableName)")
            if FileManager.default.fileExists(atPath: execURL.path) {
                attrs.formUnion(extendedAttributeNames(at: execURL))
            }
        }
        let hasQuarantine = attrs.contains("com.apple.quarantine")
        let hasProvenance = attrs.contains("com.apple.provenance")

        let verifyResult = try? Shell.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "--verbose=2", app.path])
        let detailsResult = try? Shell.run("/usr/bin/codesign", ["-dv", app.path])
        let verifyOutput = verifyResult?.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let detailsOutput = detailsResult?.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let signatureHealth = classifySignature(
            verifySucceeded: verifyResult?.succeeded ?? false,
            verifyOutput: verifyOutput,
            detailsOutput: detailsOutput
        )

        let assessResult = try? Shell.run("/usr/sbin/spctl", ["--assess", "--type", "execute", "--verbose=2", app.path])
        let assessOutput = assessResult?.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let gatekeeperHealth = classifyGatekeeper(
            assessSucceeded: assessResult?.succeeded ?? false,
            assessOutput: assessOutput
        )

        return AppRepairDiagnosis(
            appURL: app,
            displayName: displayName,
            bundleVersion: bundleVersion,
            bundleIdentifier: bundleIdentifier,
            hasQuarantine: hasQuarantine,
            hasProvenance: hasProvenance,
            signatureHealth: signatureHealth,
            gatekeeperHealth: gatekeeperHealth,
            signatureDetail: verifyOutput.isEmpty ? detailsOutput : verifyOutput,
            gatekeeperDetail: assessOutput
        )
    }

    /// 根据体检结果执行一键智能修复（去隔离，按需逐层本地重签），并在结束后重新体检。
    static func smartRepair(app: URL, diagnosis: AppRepairDiagnosis? = nil) throws -> SmartRepairResult {
        let initial = diagnosis ?? diagnose(app: app)
        var logs: [String] = []
        var didRemoveQuarantine = false
        var didResign = false

        if initial.hasIsolationAttributes {
            let result = try removeQuarantine(app: app, fullReset: false)
            let out = result.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            if !result.succeeded {
                throw NSError(
                    domain: "RepairService",
                    code: Int(result.exitCode),
                    userInfo: [NSLocalizedDescriptionKey: out.isEmpty ? "xattr exit \(result.exitCode)" : out]
                )
            }
            didRemoveQuarantine = true
            logs.append("[1] xattr: " + (out.isEmpty ? "OK" : out))
        }

        if initial.signatureHealth == .broken {
            do {
                let (verify, _) = try adhocResign(app: app, removeSignatureFirst: false)
                didResign = true
                let out = verify.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                logs.append("[2] codesign: " + (out.isEmpty ? "OK" : out))
            } catch {
                // 部分损坏签名需先移除旧签名再重签
                let (verify, _) = try adhocResign(app: app, removeSignatureFirst: true)
                didResign = true
                let out = verify.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                logs.append("[2] codesign (clean): " + (out.isEmpty ? "OK" : out))
            }
        }

        let updated = diagnose(app: app)
        return SmartRepairResult(
            removedQuarantine: didRemoveQuarantine,
            resigned: didResign,
            log: logs.joined(separator: "\n"),
            updatedDiagnosis: updated
        )
    }
}
