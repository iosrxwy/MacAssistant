import CryptoKit
import Foundation

// MARK: - Entitlements

public enum BinaryEntitlementCategory: String, CaseIterable, Hashable, Sendable {
    case sandbox
    case hardenedRuntime
    case debug
    case libraryValidation
    case privacy
    case network
    case applePrivate
    case other
}

public struct BinaryEntitlementEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let key: String
    public let valueSummary: String
    public let category: BinaryEntitlementCategory
    public let isNotable: Bool
    public let note: String?

    public init(
        key: String,
        valueSummary: String,
        category: BinaryEntitlementCategory,
        isNotable: Bool,
        note: String? = nil
    ) {
        self.id = key
        self.key = key
        self.valueSummary = valueSummary
        self.category = category
        self.isNotable = isNotable
        self.note = note
    }
}

// MARK: - Signature & Provisioning

public struct BinarySignatureSummary: Hashable, Sendable {
    public let state: DylibSignatureState
    public let identifier: String?
    public let teamIdentifier: String?
    public let authorities: [String]
    public let cdHash: String?
    public let format: String?
    public let flags: [String]
    public let isHardenedRuntime: Bool
    public let isAdhoc: Bool
    public let gatekeeperAccepted: Bool?
    public let gatekeeperDetail: String?
    public let rawOutput: String

    public init(
        state: DylibSignatureState,
        identifier: String? = nil,
        teamIdentifier: String? = nil,
        authorities: [String] = [],
        cdHash: String? = nil,
        format: String? = nil,
        flags: [String] = [],
        isHardenedRuntime: Bool = false,
        isAdhoc: Bool = false,
        gatekeeperAccepted: Bool? = nil,
        gatekeeperDetail: String? = nil,
        rawOutput: String = ""
    ) {
        self.state = state
        self.identifier = identifier
        self.teamIdentifier = teamIdentifier
        self.authorities = authorities
        self.cdHash = cdHash
        self.format = format
        self.flags = flags
        self.isHardenedRuntime = isHardenedRuntime
        self.isAdhoc = isAdhoc
        self.gatekeeperAccepted = gatekeeperAccepted
        self.gatekeeperDetail = gatekeeperDetail
        self.rawOutput = rawOutput
    }
}

public struct BinaryProvisioningSummary: Hashable, Sendable {
    public let name: String?
    public let teamName: String?
    public let teamIdentifiers: [String]
    public let appIDName: String?
    public let creationDate: Date?
    public let expirationDate: Date?
    public let provisionsAllDevices: Bool
    public let provisionedDeviceCount: Int
    public let entitlementKeys: [String]

    public var isExpired: Bool {
        guard let expirationDate else { return false }
        return expirationDate < Date()
    }
}

public struct BundlePrivacyUsage: Identifiable, Hashable, Sendable {
    public let id: String
    public let key: String
    public let label: String
    public let description: String

    public init(key: String, label: String, description: String) {
        self.id = key
        self.key = key
        self.label = label
        self.description = description
    }
}

public struct BundleAppMetadata: Hashable, Sendable {
    public let displayName: String
    public let bundleID: String?
    public let shortVersion: String?
    public let buildVersion: String?
    public let minimumSystemVersion: String?
    public let isMacOSBundle: Bool
    public let urlSchemes: [String]
    public let privacyUsages: [BundlePrivacyUsage]
    public let allowsArbitraryLoads: Bool
    public let quarantineValue: String?
    public let techStack: [String]
    public let provisioning: BinaryProvisioningSummary?

    public var hasQuarantine: Bool { quarantineValue != nil }
}

// MARK: - Dependencies & Segments

public enum BinaryDependencyCategory: String, CaseIterable, Hashable, Sendable {
    case injectedSuspect
    case missing
    case bundled
    case external
    case system
}

public struct BinaryDependencyItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let path: String
    public let compatibilityVersion: String?
    public let currentVersion: String?
    public let category: BinaryDependencyCategory
    public let note: String?

    public init(
        path: String,
        compatibilityVersion: String? = nil,
        currentVersion: String? = nil,
        category: BinaryDependencyCategory,
        note: String? = nil
    ) {
        self.id = path
        self.path = path
        self.compatibilityVersion = compatibilityVersion
        self.currentVersion = currentVersion
        self.category = category
        self.note = note
    }
}

public struct BinarySectionSummary: Identifiable, Hashable, Sendable {
    public let id: String
    public let segmentName: String
    public let sectionName: String
    public let size: UInt64
    public let offset: UInt32

    public init(segmentName: String, sectionName: String, size: UInt64, offset: UInt32) {
        self.id = "\(segmentName).\(sectionName).\(offset)"
        self.segmentName = segmentName
        self.sectionName = sectionName
        self.size = size
        self.offset = offset
    }
}

public struct BinarySegmentSummary: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let vmSize: UInt64
    public let fileSize: UInt64
    public let shareOfFile: Double
    public let sections: [BinarySectionSummary]

    public init(
        name: String,
        vmSize: UInt64,
        fileSize: UInt64,
        shareOfFile: Double,
        sections: [BinarySectionSummary]
    ) {
        self.id = name
        self.name = name
        self.vmSize = vmSize
        self.fileSize = fileSize
        self.shareOfFile = shareOfFile
        self.sections = sections
    }
}

// MARK: - Rich Analysis Report

public struct BinaryRichAnalysis: Sendable {
    public let target: BundleMachOTarget
    public let fileType: String
    public let machHeader: String
    public let rawLinkedLibraries: String
    public let sha256: String
    public let uuids: [String]
    public let installName: String?
    public let minimumOSVersions: [String]
    public let rpaths: [String]
    public let facts: MachOFacts
    public let hasARC: Bool
    public let hasStackCanary: Bool
    public let isLibraryValidationDisabled: Bool
    public let hasQuarantine: Bool
    public let signature: BinarySignatureSummary
    public let entitlementsXML: String?
    public let entitlements: [BinaryEntitlementEntry]
    public let dependencies: [BinaryDependencyItem]
    public let segments: [BinarySegmentSummary]

    public var injectedDependencyCount: Int {
        dependencies.filter { $0.category == .injectedSuspect }.count
    }

    public var missingDependencyCount: Int {
        dependencies.filter { $0.category == .missing }.count
    }

    public var isSandboxed: Bool {
        entitlements.contains { $0.key == "com.apple.security.app-sandbox" && $0.valueSummary == "true" }
    }

    public var isDebuggable: Bool {
        entitlements.contains {
            ($0.key == "com.apple.security.get-task-allow" || $0.key == "get-task-allow")
                && $0.valueSummary == "true"
        }
    }
}

// MARK: - Strings & Symbols

public enum BinaryStringCategory: String, CaseIterable, Hashable, Sendable {
    case url
    case endpoint
    case path
    case clue
    case general
}

public struct BinaryStringEntry: Identifiable, Hashable, Sendable {
    public let id: Int
    public let value: String
    public let category: BinaryStringCategory
    public let section: String

    public init(id: Int, value: String, category: BinaryStringCategory, section: String) {
        self.id = id
        self.value = value
        self.category = category
        self.section = section
    }
}

public struct BinaryStringsResult: Sendable {
    public let entries: [BinaryStringEntry]
    public let truncated: Bool
    public let scannedBytes: Int

    public init(entries: [BinaryStringEntry], truncated: Bool, scannedBytes: Int) {
        self.entries = entries
        self.truncated = truncated
        self.scannedBytes = scannedBytes
    }
}

public enum BinarySymbolScope: String, CaseIterable, Hashable, Sendable {
    case exported
    case imported
}

public struct BinarySymbolEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let demangledName: String?
    public let scope: BinarySymbolScope
    public let kindCode: String

    public var displayName: String { demangledName ?? name }

    public init(name: String, demangledName: String? = nil, scope: BinarySymbolScope, kindCode: String) {
        self.id = "\(scope.rawValue):\(kindCode):\(name)"
        self.name = name
        self.demangledName = demangledName
        self.scope = scope
        self.kindCode = kindCode
    }
}

public struct BinarySymbolsResult: Sendable {
    public let symbols: [BinarySymbolEntry]
    public let truncated: Bool

    public init(symbols: [BinarySymbolEntry], truncated: Bool) {
        self.symbols = symbols
        self.truncated = truncated
    }
}

// MARK: - Diff Report

public struct BinaryDiffReport: Sendable {
    public let baselineName: String
    public let candidateName: String
    public let baselineSize: Int64
    public let candidateSize: Int64
    public let baselineArchs: [String]
    public let candidateArchs: [String]
    public let addedTargets: [String]
    public let removedTargets: [String]
    public let addedDependencies: [String]
    public let removedDependencies: [String]
    public let addedEntitlements: [String]
    public let removedEntitlements: [String]
    public let addedClasses: [String]
    public let removedClasses: [String]
    public let classDiffSkippedReason: String?

    public var sizeDelta: Int64 { candidateSize - baselineSize }
}

// MARK: - Inspector Implementation

public enum BinaryInspectorService {

    // MARK: Rich Target Analysis

    public static func analyze(
        target: BundleMachOTarget,
        bundleRoot: URL? = nil,
        isMacOSBundle: Bool = false
    ) throws -> BinaryRichAnalysis {
        let url = target.fileURL
        guard MachOIdentifier.isMachO(fileAt: url) else {
            throw BinaryWorkflowError.unsupportedInput(url.path)
        }
        let facts = MachOInspector.facts(fileAt: url) ?? MachOFacts(archs: target.architectures)
        let fileType = (try? BinaryService.fileType(fileAt: url)) ?? target.kind.displayName
        let machHeader = (try? BinaryService.machHeader(fileAt: url)) ?? ""
        let rawLinked = (try? ExternalTool.otool.run(["-L", url.path]).combinedOutput) ?? ""
        let sha256 = (try? DylibService.sha256(fileAt: url)) ?? ""
        let loadCommands = ExternalTool.otool.isAvailable
            ? (try? ExternalTool.otool.run(["-l", url.path]).stdout) ?? ""
            : ""
        let metadata = DylibService.parseLoadCommandMetadata(loadCommands)

        // Dependencies
        var rawDeps = (try? DylibService.dependencies(fileAt: url)) ?? []
        if rawDeps.isEmpty,
           let native = try? DylibInjector.inspectLoadCommands(fileAt: url) {
            var seen = Set<String>()
            rawDeps = native.flatMap(\.commands).compactMap {
                guard seen.insert($0.path).inserted else { return nil }
                return DylibDependency(path: $0.path, compatibilityVersion: nil, currentVersion: nil)
            }
        }
        let filteredDeps = rawDeps.filter { $0.path != metadata.installName }
        let categorizedDeps = filteredDeps.map {
            categorizeDependency(
                $0,
                executableURL: url,
                bundleRoot: bundleRoot,
                rpaths: metadata.rpaths,
                isMacOSHost: isMacOSBundle || bundleRoot == nil,
                isMacOSBundle: isMacOSBundle
            )
        }
        .sorted { lhs, rhs in
            let l = dependencySortRank(lhs.category)
            let r = dependencySortRank(rhs.category)
            return l == r ? lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending : l < r
        }

        // Signature & Entitlements（每次分析实时校验签名，避免重签或去签后仍沿用旧快照）
        let rawSign = (try? BinaryService.codesignInfo(fileAt: url)) ?? ""
        let spctlTarget = (target.kind == .mainExecutable && isMacOSBundle) ? (bundleRoot ?? url) : url
        let spctl = (isMacOSBundle || bundleRoot == nil) ? BinaryService.spctlAssess(at: spctlTarget) : nil
        let liveState = liveSignatureState(fileAt: url)
        let signature = parseSignatureSummary(
            rawOutput: rawSign,
            state: liveState,
            gatekeeper: spctl
        )
        let entitlementsXML = BinaryService.entitlementsXML(fileAt: url)
        let entitlements = entitlementsXML.map(parseEntitlements(xml:)) ?? []
        let libValidationDisabled = entitlements.contains {
            $0.key == "com.apple.security.cs.disable-library-validation" && $0.valueSummary == "true"
        }

        // Security hints (ARC / Stack Canary) via undefined symbols
        let hardening = inspectHardeningSymbols(fileAt: url)

        // Segments
        let segments = parseSegments(fileAt: url, fileSize: target.size)

        // Quarantine
        let hasQuarantine = BinaryService.quarantineValue(at: bundleRoot ?? url) != nil

        return BinaryRichAnalysis(
            target: target,
            fileType: fileType,
            machHeader: machHeader,
            rawLinkedLibraries: rawLinked,
            sha256: sha256,
            uuids: metadata.uuids,
            installName: metadata.installName,
            minimumOSVersions: metadata.minimumOSVersions,
            rpaths: metadata.rpaths,
            facts: facts,
            hasARC: hardening.hasARC,
            hasStackCanary: hardening.hasStackCanary,
            isLibraryValidationDisabled: libValidationDisabled,
            hasQuarantine: hasQuarantine,
            signature: signature,
            entitlementsXML: entitlementsXML,
            entitlements: entitlements,
            dependencies: categorizedDeps,
            segments: segments
        )
    }

    // MARK: Bundle Metadata

    public static func inspectBundleMetadata(
        appURL: URL,
        targets: [BundleMachOTarget]
    ) -> BundleAppMetadata {
        let isMacOS = FileManager.default.fileExists(
            atPath: appURL.appendingPathComponent("Contents/Info.plist").path
        )
        let plist = (try? IpaService.infoPlist(appBundle: appURL)) ?? [:]

        let displayName = nonEmpty(plist["CFBundleDisplayName"])
            ?? nonEmpty(plist["CFBundleName"])
            ?? appURL.deletingPathExtension().lastPathComponent
        let bundleID = nonEmpty(plist["CFBundleIdentifier"])
        let shortVersion = nonEmpty(plist["CFBundleShortVersionString"])
        let buildVersion = nonEmpty(plist["CFBundleVersion"])
        let minOS = nonEmpty(plist["LSMinimumSystemVersion"])
            ?? nonEmpty(plist["MinimumOSVersion"])

        var urlSchemes: [String] = []
        if let urlTypes = plist["CFBundleURLTypes"] as? [[String: Any]] {
            for entry in urlTypes {
                if let schemes = entry["CFBundleURLSchemes"] as? [String] {
                    urlSchemes.append(contentsOf: schemes.filter { !$0.isEmpty })
                }
            }
        }
        urlSchemes = Array(Set(urlSchemes)).sorted()

        let privacyUsages = plist.compactMap { key, value -> BundlePrivacyUsage? in
            guard key.hasPrefix("NS"), key.hasSuffix("UsageDescription"),
                  let desc = nonEmpty(value)
            else { return nil }
            return BundlePrivacyUsage(
                key: key,
                label: friendlyPrivacyLabel(for: key),
                description: desc
            )
        }
        .sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }

        let ats = plist["NSAppTransportSecurity"] as? [String: Any]
        let allowsArbitraryLoads = (ats?["NSAllowsArbitraryLoads"] as? Bool) ?? false
        let quarantine = BinaryService.quarantineValue(at: appURL)

        let provisionURL = isMacOS
            ? appURL.appendingPathComponent("Contents/embedded.provisionprofile")
            : appURL.appendingPathComponent("embedded.mobileprovision")
        let provisioning = parseProvisioningProfile(at: provisionURL)

        let techStack = detectTechStack(appURL: appURL, isMacOS: isMacOS, targets: targets)

        return BundleAppMetadata(
            displayName: displayName,
            bundleID: bundleID,
            shortVersion: shortVersion,
            buildVersion: buildVersion,
            minimumSystemVersion: minOS,
            isMacOSBundle: isMacOS,
            urlSchemes: urlSchemes,
            privacyUsages: privacyUsages,
            allowsArbitraryLoads: allowsArbitraryLoads,
            quarantineValue: quarantine,
            techStack: techStack,
            provisioning: provisioning
        )
    }

    // MARK: Signature Parsing

    public static func parseSignatureSummary(
        rawOutput: String,
        state: DylibSignatureState,
        gatekeeper: (accepted: Bool, detail: String)? = nil
    ) -> BinarySignatureSummary {
        var identifier: String?
        var teamID: String?
        var authorities: [String] = []
        var cdHash: String?
        var format: String?
        var flags: [String] = []
        var isAdhoc = false
        var isHardenedRuntime = false

        for rawLine in rawOutput.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if let value = valueAfterPrefix(line, "Identifier=") {
                identifier = value
            } else if let value = valueAfterPrefix(line, "TeamIdentifier=") {
                if value != "not set" { teamID = value }
            } else if let value = valueAfterPrefix(line, "Authority=") {
                authorities.append(value)
            } else if let value = valueAfterPrefix(line, "CDHash=") {
                cdHash = value
            } else if let value = valueAfterPrefix(line, "Format=") {
                format = value
            } else if let value = valueAfterPrefix(line, "Signature=") {
                if value.lowercased().contains("adhoc") { isAdhoc = true }
            } else if let value = valueAfterPrefix(line, "CodeDirectory") {
                if let open = value.firstIndex(of: "("), let close = value.lastIndex(of: ")"), open < close {
                    let inner = value[value.index(after: open)..<close]
                    let parsed = inner.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                    flags.append(contentsOf: parsed)
                    if parsed.contains("runtime") { isHardenedRuntime = true }
                    if parsed.contains("adhoc") { isAdhoc = true }
                }
            }
        }

        return BinarySignatureSummary(
            state: state,
            identifier: identifier,
            teamIdentifier: teamID,
            authorities: authorities,
            cdHash: cdHash,
            format: format,
            flags: Array(Set(flags)).sorted(),
            isHardenedRuntime: isHardenedRuntime,
            isAdhoc: isAdhoc,
            gatekeeperAccepted: gatekeeper?.accepted,
            gatekeeperDetail: gatekeeper?.detail,
            rawOutput: rawOutput
        )
    }

    // MARK: Entitlements Parsing

    public static func parseEntitlements(xml: String) -> [BinaryEntitlementEntry] {
        guard let start = xml.range(of: "<?xml") ?? xml.range(of: "<plist"),
              let end = xml.range(of: "</plist>", options: .backwards),
              start.lowerBound < end.upperBound
        else { return [] }
        let slice = String(xml[start.lowerBound..<end.upperBound])
        guard let data = slice.data(using: .utf8),
              let dict = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        else { return [] }

        return dict.map { key, value in
            let summary = summarizePlistValue(value)
            let (category, notable, note) = classifyEntitlement(key: key, valueSummary: summary)
            return BinaryEntitlementEntry(
                key: key,
                valueSummary: summary,
                category: category,
                isNotable: notable,
                note: note
            )
        }
        .sorted { lhs, rhs in
            if lhs.isNotable != rhs.isNotable { return lhs.isNotable }
            return lhs.key.localizedStandardCompare(rhs.key) == .orderedAscending
        }
    }

    // MARK: Provisioning Profile Parsing

    public static func parseProvisioningProfile(at url: URL) -> BinaryProvisioningSummary? {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let startRange = data.range(of: Data("<?xml".utf8)) ?? data.range(of: Data("<plist".utf8)),
              let endRange = data.range(of: Data("</plist>".utf8), options: .backwards),
              startRange.lowerBound < endRange.upperBound
        else { return nil }

        let plistData = data[startRange.lowerBound..<endRange.upperBound]
        guard let dict = (try? PropertyListSerialization.propertyList(from: plistData, format: nil)) as? [String: Any]
        else { return nil }

        let entitlements = (dict["Entitlements"] as? [String: Any])?.keys.sorted() ?? []
        let devices = (dict["ProvisionedDevices"] as? [String]) ?? []

        return BinaryProvisioningSummary(
            name: nonEmpty(dict["Name"]),
            teamName: nonEmpty(dict["TeamName"]),
            teamIdentifiers: (dict["TeamIdentifier"] as? [String]) ?? [],
            appIDName: nonEmpty(dict["AppIDName"]),
            creationDate: dict["CreationDate"] as? Date,
            expirationDate: dict["ExpirationDate"] as? Date,
            provisionsAllDevices: (dict["ProvisionsAllDevices"] as? Bool) ?? false,
            provisionedDeviceCount: devices.count,
            entitlementKeys: entitlements
        )
    }

    // MARK: Segments Parsing

    public static func parseSegments(fileAt url: URL, fileSize: Int64) -> [BinarySegmentSummary] {
        guard let parsed = MachOInspector.segments(fileAt: url, sliceIndex: 0) else { return [] }
        let total = max(UInt64(max(fileSize, 1)), parsed.segments.reduce(0) { $0 + $1.filesize })

        return parsed.segments.map { seg in
            let share = total > 0 ? Double(seg.filesize) / Double(total) : 0
            let sections = seg.sections.map {
                BinarySectionSummary(
                    segmentName: $0.segname,
                    sectionName: $0.sectname,
                    size: $0.size,
                    offset: $0.offset
                )
            }
            .sorted { $0.size > $1.size }
            return BinarySegmentSummary(
                name: seg.name,
                vmSize: seg.vmsize,
                fileSize: seg.filesize,
                shareOfFile: min(1.0, share),
                sections: sections
            )
        }
        .sorted { $0.fileSize > $1.fileSize }
    }

    // MARK: Strings Extraction (Pure Swift)

    public static func extractStrings(
        fileAt url: URL,
        arch: String? = nil,
        minLength: Int = 5,
        maxCount: Int = 3_000
    ) throws -> BinaryStringsResult {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        let rawFileSize = try fh.seekToEnd()
        let fileSize = Int(min(rawFileSize, UInt64(Int.max)))

        var ranges: [(section: String, start: Int, end: Int)] = []
        if let parsed = MachOInspector.segments(fileAt: url, arch: arch) {
            let interestingSections = Set([
                "__cstring", "__const", "__oslogstring", "__objc_methname", "__objc_classname", "__ustring"
            ])
            for seg in parsed.segments where seg.name == "__TEXT" || seg.name == "__DATA_CONST" || seg.name == "__DATA" {
                for sect in seg.sections where interestingSections.contains(sect.sectname) && sect.size > 0 {
                    let (start, startOverflow) = parsed.sliceOffset.addingReportingOverflow(Int(sect.offset))
                    guard !startOverflow, start >= 0, start < fileSize else { continue }
                    let cappedSize = Int(min(sect.size, UInt64(16 * 1_024 * 1_024)))
                    let end = min(fileSize, start + min(cappedSize, fileSize - start))
                    if start < end {
                        ranges.append(("\(seg.name),\(sect.sectname)", start, end))
                    }
                }
            }
        }

        // 回退：扫描前 8MB
        if ranges.isEmpty {
            let cap = min(fileSize, 8 * 1_024 * 1_024)
            if cap > 0 { ranges.append(("raw", 0, cap)) }
        }

        var entries: [BinaryStringEntry] = []
        var seen = Set<String>()
        var scannedBytes = 0
        var truncated = false
        let maxByteBudget = 24 * 1_024 * 1_024
        let chunkSize = 256 * 1_024

        // 先扫高价值段 (__cstring / __const)
        let ordered = ranges.sorted { lhs, rhs in
            let lPriority = lhs.section.contains("__cstring") ? 0 : (lhs.section.contains("__const") ? 1 : 2)
            let rPriority = rhs.section.contains("__cstring") ? 0 : (rhs.section.contains("__const") ? 1 : 2)
            return lPriority < rPriority
        }

        var nextID = 0
        outer: for range in ordered {
            var remaining = min(range.end - range.start, max(0, maxByteBudget - scannedBytes))
            guard remaining > 0 else { break }
            try fh.seek(toOffset: UInt64(range.start))
            var buffer: [UInt8] = []
            buffer.reserveCapacity(128)

            func flushBuffer() -> Bool {
                defer { buffer.removeAll(keepingCapacity: true) }
                guard buffer.count >= minLength, buffer.count <= 512 else { return true }
                guard let text = String(bytes: buffer, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                    text.count >= minLength
                else { return true }
                guard seen.insert(text).inserted else { return true }
                let category = classifyString(text)
                entries.append(BinaryStringEntry(
                    id: nextID,
                    value: text,
                    category: category,
                    section: range.section
                ))
                nextID += 1
                if entries.count >= maxCount {
                    truncated = true
                    return false
                }
                return true
            }

            while remaining > 0 {
                let toRead = min(chunkSize, remaining)
                guard let chunk = try fh.read(upToCount: toRead), !chunk.isEmpty else { break }
                remaining -= chunk.count
                for byte in chunk {
                    scannedBytes += 1
                    if byte >= 0x20 && byte <= 0x7E {
                        buffer.append(byte)
                    } else {
                        if !flushBuffer() { break outer }
                    }
                }
            }
            if !flushBuffer() { break outer }
            if scannedBytes >= maxByteBudget {
                truncated = true
                break
            }
        }

        // 高价值线索排前面
        entries.sort { lhs, rhs in
            let lRank = stringCategoryRank(lhs.category)
            let rRank = stringCategoryRank(rhs.category)
            if lRank != rRank { return lRank < rRank }
            return lhs.id < rhs.id
        }

        return BinaryStringsResult(entries: entries, truncated: truncated, scannedBytes: scannedBytes)
    }

    // MARK: Symbols Extraction

    public static func extractSymbols(
        fileAt url: URL,
        arch: String? = nil,
        demangleSwift: Bool = true,
        maxPerScope: Int = 1_500
    ) -> BinarySymbolsResult {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/nm") else {
            return BinarySymbolsResult(symbols: [], truncated: false)
        }
        var results: [BinarySymbolEntry] = []
        var truncated = false

        func runNM(flags: [String], scope: BinarySymbolScope) {
            var args = flags
            if let arch, !arch.isEmpty {
                args.append(contentsOf: ["-arch", arch])
            }
            args.append(url.path)
            guard let res = try? Shell.run("/usr/bin/nm", args), res.succeeded else { return }
            var count = 0
            var seen = Set<String>()
            for line in res.stdout.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty, !trimmed.hasSuffix(":") else { continue }
                let parts = trimmed.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
                let kind: String
                let name: String
                if parts.count == 3 {
                    kind = String(parts[1])
                    name = String(parts[2])
                } else if parts.count == 2 {
                    kind = String(parts[0])
                    name = String(parts[1])
                } else {
                    kind = scope == .imported ? "U" : "T"
                    name = String(parts[0])
                }
                guard seen.insert(name).inserted else { continue }
                results.append(BinarySymbolEntry(name: name, scope: scope, kindCode: kind))
                count += 1
                if count >= maxPerScope {
                    truncated = true
                    break
                }
            }
        }

        runNM(flags: ["-gU"], scope: .exported)
        runNM(flags: ["-u"], scope: .imported)

        if demangleSwift {
            results = batchDemangleSwift(results)
        }

        return BinarySymbolsResult(symbols: results, truncated: truncated)
    }

    // MARK: Hook Snippet Generator

    public static func fridaSnippet(for header: ClassHeader) -> String {
        let cls = header.name
        let methods = extractObjCSelectors(from: header.contents)
        let previewMethods = methods.prefix(12).map { "    // \($0)" }.joined(separator: "\n")
        let methodBlock = previewMethods.isEmpty
            ? "    // 未解析到显式方法，将在运行时自动遍历 $ownMethods"
            : previewMethods

        return """
        // Frida Hook Script for \(cls)
        // Usage: frida -U -l hook_\(cls).js -f <bundle_id>
        if (ObjC.available) {
            const cls = ObjC.classes[\(TweakDraftService.jsStringLiteral(cls))];
            if (!cls) {
                console.log("[-] Class not found: \(cls)");
            } else {
                console.log("[+] Hooking \(cls) (" + cls.$ownMethods.length + " methods)");
        \(methodBlock)
                cls.$ownMethods.forEach(function(m) {
                    try {
                        Interceptor.attach(cls[m].implementation, {
                            onEnter: function(args) {
                                console.log("[+] \(cls) " + m);
                            },
                            onLeave: function(retval) {
                                console.log("[-] \(cls) " + m + " -> " + retval);
                            }
                        });
                    } catch (e) {}
                });
            }
        }
        """
    }

    public static func logosSnippet(for header: ClassHeader) -> String {
        let cls = header.name
        let declarations = extractObjCMethodDeclarations(from: header.contents).prefix(12)
        var lines: [String] = [
            "// Logos Tweak Snippet for \(cls)",
            "%hook \(cls)",
            ""
        ]
        if declarations.isEmpty {
            lines.append("// - (void)someMethod {")
            lines.append("//     %orig;")
            lines.append("// }")
        } else {
            for decl in declarations {
                let body = decl.hasPrefix("- (void)") || decl.hasPrefix("+ (void)")
                    ? "    %orig;"
                    : "    return %orig;"
                lines.append("\(decl) {")
                lines.append("    NSLog(@\"[Hook] \(cls) %s\", __PRETTY_FUNCTION__);")
                lines.append(body)
                lines.append("}")
                lines.append("")
            }
        }
        lines.append("%end")
        return lines.joined(separator: "\n")
    }

    public static func extractObjCSelectors(from headerText: String) -> [String] {
        extractObjCMethodDeclarations(from: headerText)
    }

    private static func extractObjCMethodDeclarations(from headerText: String) -> [String] {
        var result: [String] = []
        for raw in headerText.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard (line.hasPrefix("- (") || line.hasPrefix("+ (")), line.hasSuffix(";") else { continue }
            result.append(String(line.dropLast()))
        }
        return result
    }

    // MARK: Binary Diff

    public static func diff(
        baseline: BinaryAnalysisSession,
        baselineTarget: BundleMachOTarget,
        candidateURL: URL
    ) throws -> BinaryDiffReport {
        let candidateSession = try BinaryAnalysisSession.open(candidateURL)
        guard let candidateTarget = candidateSession.selectedTarget else {
            throw BinaryWorkflowError.unsupportedInput(candidateURL.path)
        }

        let baseTargetPaths = Set(baseline.targets.map(\.relativePath))
        let candTargetPaths = Set(candidateSession.targets.map(\.relativePath))

        let baseDeps = Set(((try? DylibService.dependencies(fileAt: baselineTarget.fileURL)) ?? []).map(\.path))
        let candDeps = Set(((try? DylibService.dependencies(fileAt: candidateTarget.fileURL)) ?? []).map(\.path))

        let baseEnts = Set((BinaryService.entitlementsXML(fileAt: baselineTarget.fileURL).map(parseEntitlements(xml:)) ?? []).map(\.key))
        let candEnts = Set((BinaryService.entitlementsXML(fileAt: candidateTarget.fileURL).map(parseEntitlements(xml:)) ?? []).map(\.key))

        var addedClasses: [String] = []
        var removedClasses: [String] = []
        var classSkipReason: String?

        if baselineTarget.cryptid != 0 || candidateTarget.cryptid != 0 {
            classSkipReason = L("binary.diff.encryptedSkip")
        } else if let baseDump = try? ClassDumpService.dump(fileAt: baselineTarget.fileURL),
                  let candDump = try? ClassDumpService.dump(fileAt: candidateTarget.fileURL) {
            let baseSet = Set(baseDump.classNames)
            let candSet = Set(candDump.classNames)
            addedClasses = Array(candSet.subtracting(baseSet)).sorted()
            removedClasses = Array(baseSet.subtracting(candSet)).sorted()
        } else {
            classSkipReason = L("binary.diff.noObjCSkip")
        }

        return BinaryDiffReport(
            baselineName: baselineTarget.name,
            candidateName: candidateTarget.name,
            baselineSize: baselineTarget.size,
            candidateSize: candidateTarget.size,
            baselineArchs: baselineTarget.architectures,
            candidateArchs: candidateTarget.architectures,
            addedTargets: Array(candTargetPaths.subtracting(baseTargetPaths)).sorted(),
            removedTargets: Array(baseTargetPaths.subtracting(candTargetPaths)).sorted(),
            addedDependencies: Array(candDeps.subtracting(baseDeps)).sorted(),
            removedDependencies: Array(baseDeps.subtracting(candDeps)).sorted(),
            addedEntitlements: Array(candEnts.subtracting(baseEnts)).sorted(),
            removedEntitlements: Array(baseEnts.subtracting(candEnts)).sorted(),
            addedClasses: addedClasses,
            removedClasses: removedClasses,
            classDiffSkippedReason: classSkipReason
        )
    }

    // MARK: Private Helpers

    private static func liveSignatureState(fileAt url: URL) -> DylibSignatureState {
        guard ExternalTool.codesign.isAvailable,
              let result = try? BinaryService.codesignVerify(fileAt: url)
        else { return .unavailable }
        if result.succeeded { return .valid }
        let output = result.combinedOutput.lowercased()
        return output.contains("not signed") || output.contains("code object is not signed")
            ? .unsigned
            : .invalid
    }

    static func categorizeDependency(
        _ dep: DylibDependency,
        executableURL: URL,
        bundleRoot: URL?,
        rpaths: [String],
        isMacOSHost: Bool,
        isMacOSBundle: Bool = false
    ) -> BinaryDependencyItem {
        let path = dep.path
        let lower = path.lowercased()

        // 1. 系统库（优先于通用关键字，避免系统私有框架含 hook/inject 字样被误判为注入）
        if path.hasPrefix("/System/Library/") || path.hasPrefix("/usr/lib/") {
            return BinaryDependencyItem(
                path: path,
                compatibilityVersion: dep.compatibilityVersion,
                currentVersion: dep.currentVersion,
                category: .system
            )
        }

        // 2. 常见注入框架 / 越狱插件特征
        let injectionSignals = [
            "mobilesubstrate", "cydiasubstrate", "libsubstitute", "libhooker",
            "ellekit", "fridagadget", "cycript", "/var/jb/", "tweak", "inject", "hook", "wechatplugin"
        ]
        if injectionSignals.contains(where: { lower.contains($0) }) {
            return BinaryDependencyItem(
                path: path,
                compatibilityVersion: dep.compatibilityVersion,
                currentVersion: dep.currentVersion,
                category: .injectedSuspect,
                note: L("binary.dep.note.injected")
            )
        }

        // 3. Bundle 内相对路径 (@rpath / @executable_path / @loader_path)
        if path.hasPrefix("@") {
            let exists = resolveRelativeDependency(
                path,
                executableURL: executableURL,
                bundleRoot: bundleRoot,
                rpaths: rpaths,
                isMacOSBundle: isMacOSBundle
            )
            // 非标准 Swift 运行时的松散 dylib 放在 @executable_path 下（且不在标准 Frameworks 等目录）做温和提示
            let last = (path as NSString).lastPathComponent.lowercased()
            let isSwiftRuntime = last.hasPrefix("libswift") || last.hasPrefix("libclang")
            if let exists, !exists, !isSwiftRuntime {
                return BinaryDependencyItem(
                    path: path,
                    compatibilityVersion: dep.compatibilityVersion,
                    currentVersion: dep.currentVersion,
                    category: .missing,
                    note: L("binary.dep.note.missing")
                )
            }
            if path.hasPrefix("@executable_path/") && last.hasSuffix(".dylib") && !isSwiftRuntime {
                let rest = String(path.dropFirst("@executable_path/".count))
                let normalized = URL(fileURLWithPath: "/Contents/MacOS")
                    .appendingPathComponent(rest)
                    .standardizedFileURL.path
                    .lowercased()
                let inStandardAppDir = normalized.hasPrefix("/contents/frameworks/")
                    || normalized.hasPrefix("/contents/plugins/")
                    || normalized.hasPrefix("/contents/library/")
                    || normalized.hasPrefix("/contents/helpers/")
                    || normalized.hasPrefix("/contents/sharedframeworks/")
                if !inStandardAppDir {
                    return BinaryDependencyItem(
                        path: path,
                        compatibilityVersion: dep.compatibilityVersion,
                        currentVersion: dep.currentVersion,
                        category: .injectedSuspect,
                        note: L("binary.dep.note.looseDylib")
                    )
                }
            }
            return BinaryDependencyItem(
                path: path,
                compatibilityVersion: dep.compatibilityVersion,
                currentVersion: dep.currentVersion,
                category: .bundled
            )
        }

        // 4. 其它绝对路径（如 Homebrew / /Library/Frameworks / 开发者本机路径）
        if isMacOSHost && path.hasPrefix("/") && !FileManager.default.fileExists(atPath: path) {
            return BinaryDependencyItem(
                path: path,
                compatibilityVersion: dep.compatibilityVersion,
                currentVersion: dep.currentVersion,
                category: .missing,
                note: L("binary.dep.note.missingHost")
            )
        }
        return BinaryDependencyItem(
            path: path,
            compatibilityVersion: dep.compatibilityVersion,
            currentVersion: dep.currentVersion,
            category: .external
        )
    }

    private static func mainExecutableDirectory(
        bundleRoot: URL?,
        isMacOSBundle: Bool,
        fallbackLoaderURL: URL
    ) -> URL {
        guard let bundleRoot, bundleRoot.pathExtension.lowercased() == "app" else {
            return fallbackLoaderURL.deletingLastPathComponent()
        }
        let macOS = isMacOSBundle
            || FileManager.default.fileExists(atPath: bundleRoot.appendingPathComponent("Contents/Info.plist").path)
            || FileSystemHelper.isDirectory(bundleRoot.appendingPathComponent("Contents/MacOS"))
        let plist = (try? IpaService.infoPlist(appBundle: bundleRoot)) ?? [:]
        let exec = nonEmpty(plist["CFBundleExecutable"])
        if macOS {
            let macOSDir = bundleRoot.appendingPathComponent("Contents/MacOS", isDirectory: true)
            if let exec {
                return macOSDir.appendingPathComponent(exec).deletingLastPathComponent()
            }
            return macOSDir
        }
        if let exec {
            return bundleRoot.appendingPathComponent(exec).deletingLastPathComponent()
        }
        return bundleRoot
    }

    private static func resolveRelativeDependency(
        _ depPath: String,
        executableURL: URL,
        bundleRoot: URL?,
        rpaths: [String],
        isMacOSBundle: Bool
    ) -> Bool? {
        let loaderDir = executableURL.deletingLastPathComponent()
        let mainExecDir = mainExecutableDirectory(
            bundleRoot: bundleRoot,
            isMacOSBundle: isMacOSBundle,
            fallbackLoaderURL: executableURL
        )
        func expandToken(_ raw: String) -> URL? {
            if raw.hasPrefix("@executable_path/") {
                return mainExecDir.appendingPathComponent(String(raw.dropFirst("@executable_path/".count)))
            }
            if raw.hasPrefix("@loader_path/") {
                return loaderDir.appendingPathComponent(String(raw.dropFirst("@loader_path/".count)))
            }
            return nil
        }

        if let direct = expandToken(depPath) {
            return FileManager.default.fileExists(atPath: direct.standardizedFileURL.path)
        }
        if depPath.hasPrefix("@rpath/") {
            let suffix = String(depPath.dropFirst("@rpath/".count))
            var searchDirs: [URL] = []
            for rpath in rpaths {
                if let dir = expandToken(rpath) {
                    searchDirs.append(dir)
                } else if rpath == "@executable_path" {
                    searchDirs.append(mainExecDir)
                } else if rpath == "@loader_path" {
                    searchDirs.append(loaderDir)
                } else if rpath.hasPrefix("/") {
                    searchDirs.append(URL(fileURLWithPath: rpath))
                }
            }
            if let bundleRoot {
                searchDirs.append(bundleRoot.appendingPathComponent("Contents/Frameworks"))
                searchDirs.append(bundleRoot.appendingPathComponent("Frameworks"))
            }
            guard !searchDirs.isEmpty else { return nil }
            return searchDirs.contains {
                FileManager.default.fileExists(atPath: $0.appendingPathComponent(suffix).standardizedFileURL.path)
            }
        }
        return nil
    }

    private static func dependencySortRank(_ category: BinaryDependencyCategory) -> Int {
        switch category {
        case .injectedSuspect: return 0
        case .missing: return 1
        case .bundled: return 2
        case .external: return 3
        case .system: return 4
        }
    }

    private static func inspectHardeningSymbols(fileAt url: URL) -> (hasARC: Bool, hasStackCanary: Bool) {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/nm"),
              let res = try? Shell.run("/usr/bin/nm", ["-u", url.path]),
              res.succeeded
        else { return (false, false) }
        let out = res.stdout
        let hasARC = out.contains("_objc_release") || out.contains("_objc_retain") || out.contains("_swift_release")
        let hasCanary = out.contains("___stack_chk_fail") || out.contains("___stack_chk_guard")
        return (hasARC, hasCanary)
    }

    private static func batchDemangleSwift(_ entries: [BinarySymbolEntry]) -> [BinarySymbolEntry] {
        let swiftIndices = entries.indices.filter { idx in
            let n = entries[idx].name
            return n.hasPrefix("_$s") || n.hasPrefix("$s") || n.hasPrefix("__T") || n.hasPrefix("_$S")
        }
        guard !swiftIndices.isEmpty, ExternalTool.xcrun.isAvailable else { return entries }

        let batch = swiftIndices.prefix(400)
        let inputText = batch.map { entries[$0].name }.joined(separator: "\n") + "\n"
        guard let result = try? Shell.run(
            "/usr/bin/xcrun",
            ["swift-demangle", "--compact"],
            input: Data(inputText.utf8)
        ), result.succeeded else {
            return entries
        }

        let lines = result.stdout.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var updated = entries
        for (offset, idx) in batch.enumerated() where offset < lines.count {
            let demangled = lines[offset].trimmingCharacters(in: .whitespacesAndNewlines)
            if !demangled.isEmpty && demangled != updated[idx].name {
                let item = updated[idx]
                updated[idx] = BinarySymbolEntry(
                    name: item.name,
                    demangledName: demangled,
                    scope: item.scope,
                    kindCode: item.kindCode
                )
            }
        }
        return updated
    }

    private static func detectTechStack(
        appURL: URL,
        isMacOS: Bool,
        targets: [BundleMachOTarget]
    ) -> [String] {
        var tags: [String] = []
        let names = Set(targets.map { $0.name.lowercased() })
        let paths = targets.map { $0.relativePath.lowercased() }

        if names.contains(where: { $0.contains("electron") })
            || paths.contains(where: { $0.contains("electron framework") }) {
            tags.append("Electron")
        }
        if names.contains("flutter") || paths.contains(where: { $0.contains("flutter.framework") || $0.contains("app.framework") }) {
            tags.append("Flutter")
        }
        if paths.contains(where: { $0.contains("unityframework") }) {
            tags.append("Unity")
        }
        if FileManager.default.fileExists(atPath: appURL.appendingPathComponent("Contents/Resources/main.jsbundle").path)
            || FileManager.default.fileExists(atPath: appURL.appendingPathComponent("main.jsbundle").path) {
            tags.append("React Native")
        }
        if isMacOS && FileManager.default.fileExists(atPath: appURL.appendingPathComponent("Wrapper").path) {
            tags.append("iOS App on Mac")
        }
        if let main = targets.first(where: { $0.kind == .mainExecutable }) {
            if let facts = MachOInspector.facts(fileAt: main.fileURL) {
                if facts.hasSwift { tags.append("Swift") }
                if facts.hasObjC { tags.append("ObjC") }
            }
            let archs = Set(main.architectures)
            if archs.contains("arm64") && archs.contains("x86_64") {
                tags.append("Universal")
            } else if archs == ["x86_64"] {
                tags.append("Intel (Rosetta 2)")
            } else if archs.contains("arm64") || archs.contains("arm64e") {
                tags.append("Apple Silicon / ARM64")
            }
        }
        return tags
    }

    private static func classifyEntitlement(
        key: String,
        valueSummary: String
    ) -> (BinaryEntitlementCategory, Bool, String?) {
        let enabled = valueSummary == "true"
        if key == "com.apple.security.app-sandbox" {
            return (.sandbox, true, enabled ? L("binary.ent.note.sandboxOn") : L("binary.ent.note.sandboxOff"))
        }
        if key == "com.apple.security.get-task-allow" || key == "get-task-allow" {
            return (.debug, enabled, enabled ? L("binary.ent.note.debuggable") : nil)
        }
        if key == "com.apple.security.cs.disable-library-validation" {
            return (.libraryValidation, enabled, enabled ? L("binary.ent.note.disableLibVal") : nil)
        }
        if key.hasPrefix("com.apple.security.cs.") {
            return (.hardenedRuntime, enabled, enabled ? L("binary.ent.note.hardenedException") : nil)
        }
        if key.hasPrefix("com.apple.security.network.") {
            return (.network, false, nil)
        }
        if key.hasPrefix("com.apple.security.device.") || key.hasPrefix("com.apple.security.personal-information.") || key.hasPrefix("com.apple.security.automation.") {
            return (.privacy, enabled, nil)
        }
        if key.hasPrefix("com.apple.private.") {
            return (.applePrivate, true, L("binary.ent.note.applePrivate"))
        }
        return (.other, false, nil)
    }

    private static func summarizePlistValue(_ value: Any) -> String {
        switch value {
        case let bool as Bool: return bool ? "true" : "false"
        case let num as NSNumber: return num.stringValue
        case let str as String: return str
        case let arr as [Any]:
            let items = arr.prefix(5).map { summarizePlistValue($0) }
            let suffix = arr.count > 5 ? " …(+\(arr.count - 5))" : ""
            return "[\(items.joined(separator: ", "))\(suffix)]"
        case let dict as [String: Any]:
            return "{\(dict.count) keys}"
        default:
            return String(describing: value)
        }
    }

    private static func classifyString(_ text: String) -> BinaryStringCategory {
        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://")
            || lower.hasPrefix("ws://") || lower.hasPrefix("wss://") {
            return .url
        }
        if lower.contains("akia") && text.count >= 16 && text.count <= 32
            || lower.hasPrefix("aiza")
            || lower.hasPrefix("sk-")
            || lower.contains("bearer ")
            || lower.contains("api_key")
            || lower.contains("apikey")
            || lower.contains("app_secret")
            || lower.contains("client_secret")
            || lower.contains("private_key") {
            return .clue
        }
        if text.hasPrefix("/api/") || text.hasPrefix("/v1/") || text.hasPrefix("/v2/")
            || (text.contains("://") && text.count < 140) {
            return .endpoint
        }
        if text.hasPrefix("/Library/") || text.hasPrefix("/System/") || text.hasPrefix("/Applications/")
            || text.hasPrefix("/var/") || text.hasPrefix("/usr/") || text.hasPrefix("~/")
            || lower.hasSuffix(".plist") || lower.hasSuffix(".dylib") || lower.hasSuffix(".sqlite") {
            return .path
        }
        return .general
    }

    private static func stringCategoryRank(_ category: BinaryStringCategory) -> Int {
        switch category {
        case .clue: return 0
        case .url: return 1
        case .endpoint: return 2
        case .path: return 3
        case .general: return 4
        }
    }

    private static func friendlyPrivacyLabel(for key: String) -> String {
        let map: [String: String] = [
            "NSCameraUsageDescription": "相机",
            "NSMicrophoneUsageDescription": "麦克风",
            "NSPhotoLibraryUsageDescription": "相册读取",
            "NSPhotoLibraryAddUsageDescription": "相册写入",
            "NSLocationWhenInUseUsageDescription": "定位（使用时）",
            "NSLocationAlwaysUsageDescription": "定位（始终）",
            "NSLocationAlwaysAndWhenInUseUsageDescription": "定位（始终/使用时）",
            "NSContactsUsageDescription": "通讯录",
            "NSCalendarsUsageDescription": "日历",
            "NSRemindersUsageDescription": "提醒事项",
            "NSBluetoothAlwaysUsageDescription": "蓝牙",
            "NSLocalNetworkUsageDescription": "本地网络",
            "NSFaceIDUsageDescription": "Face ID",
            "NSAppleEventsUsageDescription": "AppleEvents 自动化",
            "NSSystemAdministrationUsageDescription": "系统管理",
            "NSDesktopFolderUsageDescription": "桌面文件夹",
            "NSDocumentsFolderUsageDescription": "文稿文件夹",
            "NSDownloadsFolderUsageDescription": "下载文件夹",
            "NSUserTrackingUsageDescription": "跨应用跟踪 (IDFA)"
        ]
        if let mapped = map[key] { return mapped }
        return key
            .replacingOccurrences(of: "NS", with: "")
            .replacingOccurrences(of: "UsageDescription", with: "")
    }

    private static func valueAfterPrefix(_ line: String, _ prefix: String) -> String? {
        guard line.hasPrefix(prefix) else { return nil }
        return String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let str = value as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
