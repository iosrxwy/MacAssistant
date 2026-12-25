import Foundation

public struct ArchiveLimits: Sendable, Equatable {
    public var maxEntries: Int
    public var maxSingleFileBytes: UInt64
    public var maxTotalBytes: UInt64
    public var maxArchiveBytes: UInt64

    public init(
        maxEntries: Int = 20_000,
        maxSingleFileBytes: UInt64 = 2 * 1_024 * 1_024 * 1_024,
        maxTotalBytes: UInt64 = 8 * 1_024 * 1_024 * 1_024,
        maxArchiveBytes: UInt64 = 4 * 1_024 * 1_024 * 1_024
    ) {
        self.maxEntries = maxEntries
        self.maxSingleFileBytes = maxSingleFileBytes
        self.maxTotalBytes = maxTotalBytes
        self.maxArchiveBytes = maxArchiveBytes
    }

    public static let `default` = ArchiveLimits()
}

public struct ArchiveValidationReport: Sendable, Equatable {
    public let entryCount: Int
    public let totalUncompressedBytes: UInt64
}

public enum ArchiveSafetyError: LocalizedError, Equatable {
    case malformed(String)
    case unsafePath(String)
    case symbolicLink(String)
    case entryLimit(Int)
    case singleFileLimit(path: String, size: UInt64)
    case totalSizeLimit(UInt64)

    public var errorDescription: String? {
        switch self {
        case let .malformed(reason): return L("archive.error.malformed", reason)
        case let .unsafePath(path): return L("archive.error.unsafePath", path)
        case let .symbolicLink(path): return L("archive.error.symbolicLink", path)
        case let .entryLimit(count): return L("archive.error.entryLimit", count)
        case let .singleFileLimit(path, size): return L("archive.error.singleFileLimit", path, String(size))
        case let .totalSizeLimit(size): return L("archive.error.totalSizeLimit", String(size))
        }
    }
}

public enum ArchiveSafety {
    public static func validatePath(_ path: String) throws {
        var normalized = path.replacingOccurrences(of: "\\", with: "/")
        while normalized.hasPrefix("./") { normalized.removeFirst(2) }
        if normalized == "." { normalized = "" }
        guard !normalized.isEmpty,
              !normalized.contains("\0"),
              !normalized.hasPrefix("/"),
              path.range(of: #"^[A-Za-z]:[/\\]"#, options: .regularExpression) == nil
        else {
            throw ArchiveSafetyError.unsafePath(path)
        }
        let components = normalized.split(separator: "/", omittingEmptySubsequences: false)
        for (index, component) in components.enumerated() {
            if component == ".." || component == "." {
                throw ArchiveSafetyError.unsafePath(path)
            }
            let isAllowedDirectoryTerminator = component.isEmpty
                && index == components.count - 1
                && normalized.hasSuffix("/")
            if component.isEmpty && !isAllowedDirectoryTerminator {
                throw ArchiveSafetyError.unsafePath(path)
            }
        }
    }

    public static func validateEntries(
        _ entries: [(path: String, size: Int64, link: String?)],
        limits: ArchiveLimits = .default
    ) throws -> ArchiveValidationReport {
        guard entries.count <= limits.maxEntries else {
            throw ArchiveSafetyError.entryLimit(entries.count)
        }
        var total: UInt64 = 0
        for entry in entries {
            if entry.path == "." || entry.path == "./" { continue }
            try validatePath(entry.path)
            if entry.link != nil { throw ArchiveSafetyError.symbolicLink(entry.path) }
            let size = UInt64(max(0, entry.size))
            guard size <= limits.maxSingleFileBytes else {
                throw ArchiveSafetyError.singleFileLimit(path: entry.path, size: size)
            }
            guard total <= UInt64.max - size else {
                throw ArchiveSafetyError.totalSizeLimit(UInt64.max)
            }
            total += size
            guard total <= limits.maxTotalBytes else { throw ArchiveSafetyError.totalSizeLimit(total) }
        }
        return ArchiveValidationReport(entryCount: entries.count, totalUncompressedBytes: total)
    }

    public static func validateZIP(
        _ data: Data,
        limits: ArchiveLimits = .default
    ) throws -> ArchiveValidationReport {
        guard UInt64(data.count) <= limits.maxArchiveBytes else {
            throw ArchiveSafetyError.totalSizeLimit(UInt64(data.count))
        }
        guard data.count >= 22 else { throw ArchiveSafetyError.malformed(L("archive.malformed.missingEndRecord")) }
        let searchStart = max(0, data.count - 22 - 65_535)
        var eocd: Int?
        var cursor = data.count - 22
        while cursor >= searchStart {
            if readU32(data, cursor) == 0x0605_4b50 {
                eocd = cursor
                break
            }
            cursor -= 1
        }
        guard let eocd else { throw ArchiveSafetyError.malformed(L("archive.malformed.noCentralDirectory")) }
        let commentLength = Int(readU16(data, eocd + 20))
        guard eocd + 22 + commentLength == data.count else {
            throw ArchiveSafetyError.malformed(L("archive.malformed.missingEndRecord"))
        }
        let disk = readU16(data, eocd + 4)
        let centralDisk = readU16(data, eocd + 6)
        let entriesOnDiskRaw = readU16(data, eocd + 8)
        let entriesRaw = readU16(data, eocd + 10)
        let centralSizeRaw = readU32(data, eocd + 12)
        let centralOffsetRaw = readU32(data, eocd + 16)
        guard disk == 0,
              centralDisk == 0,
              entriesOnDiskRaw == entriesRaw,
              entriesRaw != 0xFFFF,
              centralSizeRaw != 0xFFFF_FFFF,
              centralOffsetRaw != 0xFFFF_FFFF
        else {
            throw ArchiveSafetyError.malformed(L("archive.malformed.centralDirectoryOutOfRange"))
        }
        let entries = Int(entriesRaw)
        let centralSize = Int(centralSizeRaw)
        let centralOffset = Int(centralOffsetRaw)
        guard entries <= limits.maxEntries else { throw ArchiveSafetyError.entryLimit(entries) }
        guard centralOffset <= data.count,
              centralSize <= data.count - centralOffset,
              centralOffset + centralSize <= eocd
        else {
            throw ArchiveSafetyError.malformed(L("archive.malformed.centralDirectoryOutOfRange"))
        }

        let centralEnd = centralOffset + centralSize
        var pointer = centralOffset
        var total: UInt64 = 0
        for _ in 0..<entries {
            guard pointer <= centralEnd - 46, readU32(data, pointer) == 0x0201_4b50 else {
                throw ArchiveSafetyError.malformed(L("archive.malformed.centralEntryTruncated"))
            }
            let cdFlags = readU16(data, pointer + 8)
            guard cdFlags & 0x1 == 0 else { throw ArchiveSafetyError.malformed(L("archive.malformed.encryptedZIP")) }
            let cdMethod = readU16(data, pointer + 10)
            let compressedSizeRaw = readU32(data, pointer + 20)
            let uncompressedSizeRaw = readU32(data, pointer + 24)
            let nameLength = Int(readU16(data, pointer + 28))
            let extraLength = Int(readU16(data, pointer + 30))
            let entryCommentLength = Int(readU16(data, pointer + 32))
            let diskNumberStart = readU16(data, pointer + 34)
            let externalAttributes = readU32(data, pointer + 38)
            let localOffsetRaw = readU32(data, pointer + 42)
            guard compressedSizeRaw != 0xFFFF_FFFF,
                  uncompressedSizeRaw != 0xFFFF_FFFF,
                  localOffsetRaw != 0xFFFF_FFFF,
                  diskNumberStart == 0
            else {
                throw ArchiveSafetyError.malformed(L("archive.malformed.localEntryOutOfRange"))
            }
            let compressedSize = UInt64(compressedSizeRaw)
            let uncompressedSize = UInt64(uncompressedSizeRaw)
            let localOffset = Int(localOffsetRaw)
            let recordLength = 46 + nameLength + extraLength + entryCommentLength
            guard nameLength > 0, recordLength <= centralEnd - pointer else {
                throw ArchiveSafetyError.malformed(L("archive.malformed.nameOrExtraOutOfRange"))
            }
            let nameData = slice(data, offset: pointer + 46, length: nameLength)
            guard let name = String(data: nameData, encoding: .utf8) else {
                throw ArchiveSafetyError.malformed(L("archive.malformed.nameNotUTF8"))
            }
            try validatePath(name)
            try validateExtraFields(
                in: data,
                offset: pointer + 46 + nameLength,
                length: extraLength,
                expectedName: name
            )
            let unixMode = (externalAttributes >> 16) & 0xFFFF
            let unixType = unixMode & 0o170000
            if unixType == 0o120000 {
                throw ArchiveSafetyError.symbolicLink(name)
            }
            guard unixType == 0 || unixType == 0o100000 || unixType == 0o040000 else {
                throw ArchiveSafetyError.malformed("Unsupported file type: \(name)")
            }
            guard (unixMode & 0o6000) == 0 else {
                throw ArchiveSafetyError.malformed("Setuid/setgid permissions not allowed: \(name)")
            }
            guard uncompressedSize <= limits.maxSingleFileBytes else {
                throw ArchiveSafetyError.singleFileLimit(path: name, size: uncompressedSize)
            }
            guard total <= UInt64.max - uncompressedSize else {
                throw ArchiveSafetyError.totalSizeLimit(UInt64.max)
            }
            total += uncompressedSize
            guard total <= limits.maxTotalBytes else { throw ArchiveSafetyError.totalSizeLimit(total) }
            guard compressedSize <= limits.maxArchiveBytes,
                  centralOffset >= 30,
                  localOffset <= centralOffset - 30,
                  readU32(data, localOffset) == 0x0403_4b50
            else {
                throw ArchiveSafetyError.malformed(L("archive.malformed.localEntryOutOfRange"))
            }
            let lfhFlags = readU16(data, localOffset + 6)
            guard lfhFlags & 0x1 == 0 else {
                throw ArchiveSafetyError.malformed(L("archive.malformed.encryptedZIP"))
            }
            let lfhMethod = readU16(data, localOffset + 8)
            guard lfhMethod == cdMethod else {
                throw ArchiveSafetyError.malformed(L("archive.malformed.localEntryOutOfRange"))
            }
            let lfhCompressedSizeRaw = readU32(data, localOffset + 18)
            let lfhUncompressedSizeRaw = readU32(data, localOffset + 22)
            guard lfhCompressedSizeRaw != 0xFFFF_FFFF, lfhUncompressedSizeRaw != 0xFFFF_FFFF else {
                throw ArchiveSafetyError.malformed(L("archive.malformed.localEntryOutOfRange"))
            }
            if (lfhFlags & 0x8) == 0 {
                guard UInt64(lfhCompressedSizeRaw) == compressedSize,
                      UInt64(lfhUncompressedSizeRaw) == uncompressedSize
                else {
                    throw ArchiveSafetyError.malformed(L("archive.malformed.localEntryOutOfRange"))
                }
            }
            let lfhNameLength = Int(readU16(data, localOffset + 26))
            let lfhExtraLength = Int(readU16(data, localOffset + 28))
            let lfhHeaderSize = 30 + lfhNameLength + lfhExtraLength
            guard lfhHeaderSize <= centralOffset - localOffset else {
                throw ArchiveSafetyError.malformed(L("archive.malformed.localEntryOutOfRange"))
            }
            let lfhNameData = slice(data, offset: localOffset + 30, length: lfhNameLength)
            guard lfhNameData == nameData else {
                throw ArchiveSafetyError.malformed(L("archive.malformed.localEntryOutOfRange"))
            }
            try validateExtraFields(
                in: data,
                offset: localOffset + 30 + lfhNameLength,
                length: lfhExtraLength,
                expectedName: name
            )
            let availablePayload = UInt64(centralOffset - localOffset - lfhHeaderSize)
            guard compressedSize <= availablePayload else {
                throw ArchiveSafetyError.malformed(L("archive.malformed.localEntryOutOfRange"))
            }
            pointer += recordLength
        }
        guard pointer == centralEnd else {
            throw ArchiveSafetyError.malformed(L("archive.malformed.centralDirectorySizeMismatch"))
        }
        return ArchiveValidationReport(entryCount: entries, totalUncompressedBytes: total)
    }

    private static func validateExtraFields(
        in data: Data,
        offset: Int,
        length: Int,
        expectedName: String
    ) throws {
        guard length > 0 else { return }
        let end = offset + length
        var cursor = offset
        while cursor < end {
            guard cursor <= end - 4 else {
                throw ArchiveSafetyError.malformed(L("archive.malformed.nameOrExtraOutOfRange"))
            }
            let headerID = readU16(data, cursor)
            let dataSize = Int(readU16(data, cursor + 2))
            let blockStart = cursor + 4
            guard dataSize <= end - blockStart else {
                throw ArchiveSafetyError.malformed(L("archive.malformed.nameOrExtraOutOfRange"))
            }
            if headerID == 0x7075 {
                // Info-ZIP Unicode Path Extra Field: 1 byte version + 4 bytes NameCRC32 + UTF-8 name.
                guard dataSize >= 5 else {
                    throw ArchiveSafetyError.malformed(L("archive.malformed.nameOrExtraOutOfRange"))
                }
                let unicodeData = slice(data, offset: blockStart + 5, length: dataSize - 5)
                guard let unicodeName = String(data: unicodeData, encoding: .utf8) else {
                    throw ArchiveSafetyError.malformed(L("archive.malformed.nameNotUTF8"))
                }
                try validatePath(unicodeName)
                guard unicodeName == expectedName else {
                    throw ArchiveSafetyError.malformed(L("archive.malformed.nameOrExtraOutOfRange"))
                }
            }
            cursor = blockStart + dataSize
        }
    }

    public static func validateZIP(
        at url: URL,
        limits: ArchiveLimits = .default
    ) throws -> ArchiveValidationReport {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard UInt64(max(0, size)) <= limits.maxArchiveBytes else {
            throw ArchiveSafetyError.totalSizeLimit(UInt64(max(0, size)))
        }
        return try validateZIP(Data(contentsOf: url, options: .mappedIfSafe), limits: limits)
    }

    private static func slice(_ data: Data, offset: Int, length: Int) -> Data {
        let start = data.startIndex + offset
        return data.subdata(in: start..<(start + length))
    }

    private static func readU16(_ data: Data, _ offset: Int) -> UInt16 {
        let base = data.startIndex + offset
        return UInt16(data[base]) | (UInt16(data[base + 1]) << 8)
    }

    private static func readU32(_ data: Data, _ offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        return UInt32(data[base])
            | (UInt32(data[base + 1]) << 8)
            | (UInt32(data[base + 2]) << 16)
            | (UInt32(data[base + 3]) << 24)
    }
}
