import Foundation

/// Mach-O 一个段(segment)。
public struct MachOSegment: Sendable {
    public let name: String
    public let vmaddr: UInt64
    public let vmsize: UInt64
    public let fileoff: UInt64   // 相对切片起点
    public let filesize: UInt64
    public let sections: [MachOSection]
}

/// Mach-O 一个 section。
public struct MachOSection: Sendable {
    public let segname: String
    public let sectname: String
    public let addr: UInt64
    public let size: UInt64
    public let offset: UInt32    // 相对切片起点的文件偏移
}

/// 一个可执行文件/库的静态事实,用于决定「原生解析」还是「回退外部工具」。
public struct MachOFacts: Sendable {
    public var archs: [String]
    public var isFat: Bool
    public var isEncrypted: Bool        // cryptid == 1(FairPlay 加密壳)
    public var hasChainedFixups: Bool   // LC_DYLD_CHAINED_FIXUPS(arm64e / iOS15+)
    public var hasSwift: Bool           // 含 __swift5_* section
    public var isArm64e: Bool
    public var isPIE: Bool              // MH_PIE (0x0020_0000)
    public var hasObjC: Bool            // 含 __objc_* section
    public var fileType: UInt32         // MH_EXECUTE=2, MH_DYLIB=6, MH_BUNDLE=8 ...

    /// 未加密就能走内置 ObjC 解析。chained fixups、arm64e 和 relative method list 由内置引擎读取。
    public var nativeObjCDumpSupported: Bool { !isEncrypted }

    public init(archs: [String] = [], isFat: Bool = false, isEncrypted: Bool = false,
                hasChainedFixups: Bool = false, hasSwift: Bool = false, isArm64e: Bool = false,
                isPIE: Bool = false, hasObjC: Bool = false, fileType: UInt32 = 0) {
        self.archs = archs
        self.isFat = isFat
        self.isEncrypted = isEncrypted
        self.hasChainedFixups = hasChainedFixups
        self.hasSwift = hasSwift
        self.isArm64e = isArm64e
        self.isPIE = isPIE
        self.hasObjC = hasObjC
        self.fileType = fileType
    }
}

/// 纯 Swift 的 Mach-O 只读解析:切片、load command、段/节、cryptid、chained fixups、Swift 探测。
public enum MachOInspector {

    struct Slice { let offset: Int; let is64: Bool; let le: Bool }

    // MARK: 常量
    private enum LC {
        static let reqDyld: UInt32 = 0x8000_0000
        static let segment64: UInt32 = 0x19
        static let segment: UInt32 = 0x01
        static let encryptionInfo: UInt32 = 0x21
        static let encryptionInfo64: UInt32 = 0x2C
        static let dyldChainedFixups: UInt32 = 0x34 | 0x8000_0000
    }

    // MARK: 事实探测

    private static let maxFatSlices = 4096
    private static let maxLoadCommandsBytes = 32 * 1_024 * 1_024

    public static func facts(fileAt url: URL) -> MachOFacts? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let fileSize = fileSize(of: fh), fileSize >= 8 else { return nil }
        guard let prefix = readChunk(from: fh, at: 0, count: 8), prefix.count >= 8 else { return nil }

        let fat = isFatMagic(prefix)
        guard let sliceOffsets = parseSliceOffsets(from: fh, prefix: prefix, fileSize: fileSize),
              !sliceOffsets.isEmpty else { return nil }

        var facts = MachOFacts(isFat: sliceOffsets.count > 1 || fat)
        for sliceOffset in sliceOffsets {
            guard let sliceData = readSliceHeaderAndCommands(from: fh, at: sliceOffset, fileSize: fileSize) else {
                continue
            }
            let localSlice = Slice(offset: 0, is64: sliceData.is64, le: sliceData.le)
            if let arch = archName(sliceData.bytes, slice: localSlice) {
                facts.archs.append(arch)
                if arch == "arm64e" { facts.isArm64e = true }
            }
            scanSlice(sliceData.bytes, slice: localSlice, into: &facts)
        }
        return facts.archs.isEmpty ? nil : facts
    }

    private static func scanSlice(_ b: [UInt8], slice: Slice, into facts: inout MachOFacts) {
        let headerSize = slice.is64 ? 32 : 28
        let le = slice.le
        guard slice.offset >= 0, slice.offset <= b.count - headerSize else { return }
        let fileType = readU32(b, slice.offset + 12, le)
        if facts.fileType == 0 { facts.fileType = fileType }
        let headerFlags = readU32(b, slice.offset + 24, le)
        if (headerFlags & 0x0020_0000) != 0 { facts.isPIE = true }
        let ncmds = readU32(b, slice.offset + 16, le)
        let maxPossibleCmds = (b.count - (slice.offset + headerSize)) / 8
        let cmdLimit = Int(min(UInt64(ncmds), UInt64(max(0, maxPossibleCmds))))
        var p = slice.offset + headerSize
        for _ in 0..<cmdLimit {
            guard p <= b.count - 8 else { break }
            let cmd = readU32(b, p, le)
            guard let cmdsize = Int(exactly: readU32(b, p + 4, le)), cmdsize >= 8 else { break }
            let (rawEnd, endOverflow) = p.addingReportingOverflow(cmdsize)
            guard !endOverflow, rawEnd <= b.count else { break }
            let cmdEnd = min(rawEnd, b.count)
            switch cmd {
            case LC.encryptionInfo, LC.encryptionInfo64:
                if p <= cmdEnd - 20, readU32(b, p + 16, le) != 0 { facts.isEncrypted = true }
            case LC.dyldChainedFixups:
                facts.hasChainedFixups = true
            case LC.segment64:
                scanSegmentSections(b, at: p, cmdEnd: cmdEnd, is64: true, le: le) { sect in
                    if sect.hasPrefix("__swift5") { facts.hasSwift = true }
                    if sect.hasPrefix("__objc_") { facts.hasObjC = true }
                }
            case LC.segment:
                scanSegmentSections(b, at: p, cmdEnd: cmdEnd, is64: false, le: le) { sect in
                    if sect.hasPrefix("__swift5") { facts.hasSwift = true }
                    if sect.hasPrefix("__objc_") { facts.hasObjC = true }
                }
            default:
                break
            }
            p = cmdEnd
        }
    }

    private static func scanSegmentSections(_ b: [UInt8], at p: Int, cmdEnd: Int, is64: Bool, le: Bool,
                                            _ body: (String) -> Void) {
        let limit = min(cmdEnd, b.count)
        if is64 {
            guard p <= limit - 72 else { return }
            let nsects = readU32(b, p + 64, le)
            let maxPossible = (limit - (p + 72)) / 80
            let count = Int(min(UInt64(nsects), UInt64(max(0, maxPossible))))
            var s = p + 72
            for _ in 0..<count {
                guard s <= limit - 80 else { break }
                body(cString(b, s, max: 16))
                s += 80
            }
        } else {
            guard p <= limit - 56 else { return }
            let nsects = readU32(b, p + 48, le)
            let maxPossible = (limit - (p + 56)) / 68
            let count = Int(min(UInt64(nsects), UInt64(max(0, maxPossible))))
            var s = p + 56
            for _ in 0..<count {
                guard s <= limit - 68 else { break }
                body(cString(b, s, max: 16))
                s += 68
            }
        }
    }

    // MARK: 段/节(供 ObjC 解析使用,针对指定切片)

    /// 仅读取文件头与 load commands 解析指定切片的段/节，避免把整个大文件拷贝到 `[UInt8]`。
    static func segments(fileAt url: URL, sliceIndex: Int = 0) -> (sliceOffset: Int, le: Bool, is64: Bool, segments: [MachOSegment])? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let fileSize = fileSize(of: fh), fileSize >= 8,
              let prefix = readChunk(from: fh, at: 0, count: 8), prefix.count >= 8,
              let sliceOffsets = parseSliceOffsets(from: fh, prefix: prefix, fileSize: fileSize),
              !sliceOffsets.isEmpty
        else { return nil }
        let idx = (sliceIndex >= 0 && sliceIndex < sliceOffsets.count) ? sliceIndex : 0
        let sliceOffset = sliceOffsets[idx]
        guard let sliceOffsetInt = Int(exactly: sliceOffset),
              let sliceData = readSliceHeaderAndCommands(from: fh, at: sliceOffset, fileSize: fileSize)
        else { return nil }
        let segs = parseSegments(sliceData.bytes, slice: Slice(offset: 0, is64: sliceData.is64, le: sliceData.le))
        return (sliceOffsetInt, sliceData.le, sliceData.is64, segs)
    }

    /// 仅读取文件头与 load commands 按架构名解析切片的段/节；找不到匹配架构时回退到首切片。
    static func segments(fileAt url: URL, arch: String?) -> (sliceOffset: Int, le: Bool, is64: Bool, segments: [MachOSegment])? {
        guard let arch, !arch.isEmpty else {
            return segments(fileAt: url, sliceIndex: 0)
        }
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let fileSize = fileSize(of: fh), fileSize >= 8,
              let prefix = readChunk(from: fh, at: 0, count: 8), prefix.count >= 8,
              let sliceOffsets = parseSliceOffsets(from: fh, prefix: prefix, fileSize: fileSize),
              !sliceOffsets.isEmpty
        else { return nil }
        var matchedIndex = 0
        for (index, offset) in sliceOffsets.enumerated() {
            guard let hdr = readChunk(from: fh, at: offset, count: 16), hdr.count >= 12,
                  let meta = thinMagicInfo(readU32(hdr, 0, true)) else { continue }
            if archName(hdr, slice: Slice(offset: 0, is64: meta.is64, le: meta.le)) == arch {
                matchedIndex = index
                break
            }
        }
        let chosenOffset = sliceOffsets[matchedIndex]
        guard let sliceOffsetInt = Int(exactly: chosenOffset),
              let sliceData = readSliceHeaderAndCommands(from: fh, at: chosenOffset, fileSize: fileSize)
        else { return nil }
        let segs = parseSegments(sliceData.bytes, slice: Slice(offset: 0, is64: sliceData.is64, le: sliceData.le))
        return (sliceOffsetInt, sliceData.le, sliceData.is64, segs)
    }

    /// 解析指定切片的段/节。sliceIndex 越界时取首切片。
    public static func segments(_ b: [UInt8], sliceIndex: Int = 0) -> (sliceOffset: Int, le: Bool, is64: Bool, segments: [MachOSegment])? {
        guard let slices = try? parseSlices(b), !slices.isEmpty else { return nil }
        let slice = (sliceIndex >= 0 && sliceIndex < slices.count) ? slices[sliceIndex] : slices[0]
        let headerSize = slice.is64 ? 32 : 28
        guard slice.offset >= 0, slice.offset <= b.count - headerSize else { return nil }
        let segs = parseSegments(b, slice: slice)
        return (slice.offset, slice.le, slice.is64, segs)
    }

    private static func parseSegments(_ b: [UInt8], slice: Slice) -> [MachOSegment] {
        let headerSize = slice.is64 ? 32 : 28
        let le = slice.le
        guard slice.offset >= 0, slice.offset <= b.count - headerSize else { return [] }
        let ncmds = readU32(b, slice.offset + 16, le)
        let maxPossibleCmds = (b.count - (slice.offset + headerSize)) / 8
        let cmdLimit = Int(min(UInt64(ncmds), UInt64(max(0, maxPossibleCmds))))
        var p = slice.offset + headerSize
        var segs: [MachOSegment] = []
        for _ in 0..<cmdLimit {
            guard p <= b.count - 8 else { break }
            let cmd = readU32(b, p, le)
            guard let cmdsize = Int(exactly: readU32(b, p + 4, le)), cmdsize >= 8 else { break }
            let (rawEnd, endOverflow) = p.addingReportingOverflow(cmdsize)
            guard !endOverflow, rawEnd <= b.count else { break }
            let cmdEnd = min(rawEnd, b.count)
            if cmd == LC.segment64, p <= cmdEnd - 72 {
                let name = cString(b, p + 8, max: 16)
                let vmaddr = readU64(b, p + 24, le)
                let vmsize = readU64(b, p + 32, le)
                let fileoff = readU64(b, p + 40, le)
                let filesize = readU64(b, p + 48, le)
                let nsects = readU32(b, p + 64, le)
                let maxPossible = (cmdEnd - (p + 72)) / 80
                let count = Int(min(UInt64(nsects), UInt64(max(0, maxPossible))))
                var sects: [MachOSection] = []
                sects.reserveCapacity(count)
                var s = p + 72
                for _ in 0..<count {
                    guard s <= cmdEnd - 80 else { break }
                    sects.append(MachOSection(segname: cString(b, s + 16, max: 16),
                                              sectname: cString(b, s, max: 16),
                                              addr: readU64(b, s + 32, le),
                                              size: readU64(b, s + 40, le),
                                              offset: readU32(b, s + 48, le)))
                    s += 80
                }
                segs.append(MachOSegment(name: name, vmaddr: vmaddr, vmsize: vmsize,
                                         fileoff: fileoff, filesize: filesize, sections: sects))
            }
            p = cmdEnd
        }
        return segs
    }

    /// 选择匹配架构名的切片索引;找不到返回 0(首切片)。
    public static func sliceIndex(_ b: [UInt8], arch: String?) -> Int {
        guard let arch, let slices = try? parseSlices(b) else { return 0 }
        for (i, slice) in slices.enumerated() where archName(b, slice: slice) == arch { return i }
        return 0
    }

    // MARK: FileHandle 头部流式读取

    private static func fileSize(of fh: FileHandle) -> UInt64? {
        try? fh.seekToEnd()
    }

    private static func readChunk(from fh: FileHandle, at offset: UInt64, count: Int) -> [UInt8]? {
        guard count > 0 else { return [] }
        do {
            try fh.seek(toOffset: offset)
            guard let data = try fh.read(upToCount: count), !data.isEmpty else { return nil }
            return [UInt8](data)
        } catch {
            return nil
        }
    }

    private static func thinMagicInfo(_ magicLE: UInt32) -> (is64: Bool, le: Bool)? {
        switch magicLE {
        case 0xFEED_FACF: return (true, true)
        case 0xFEED_FACE: return (false, true)
        case 0xCFFA_EDFE: return (true, false)
        case 0xCEFA_EDFE: return (false, false)
        default: return nil
        }
    }

    private static func parseSliceOffsets(
        from fh: FileHandle,
        prefix: [UInt8],
        fileSize: UInt64
    ) -> [UInt64]? {
        let beMagic = readU32(prefix, 0, false)
        let leMagic = readU32(prefix, 0, true)
        if beMagic == 0xCAFE_BABE || beMagic == 0xCAFE_BABF || leMagic == 0xCAFE_BABE || leMagic == 0xCAFE_BABF {
            let fatLE = (leMagic == 0xCAFE_BABE || leMagic == 0xCAFE_BABF)
            let is64 = fatLE ? (leMagic == 0xCAFE_BABF) : (beMagic == 0xCAFE_BABF)
            let nfat = readU32(prefix, 4, fatLE)
            let entrySize: UInt64 = is64 ? 32 : 20
            guard nfat > 0, Int(nfat) <= maxFatSlices,
                  fileSize >= 8, UInt64(nfat) <= (fileSize - 8) / entrySize else {
                return nil
            }
            let tableBytes = Int(UInt64(nfat) * entrySize)
            guard let table = readChunk(from: fh, at: 8, count: tableBytes), table.count == tableBytes else {
                return nil
            }
            var offsets: [UInt64] = []
            offsets.reserveCapacity(Int(nfat))
            var p = 0
            for _ in 0..<Int(nfat) {
                let offset: UInt64
                if is64 {
                    offset = readU64(table, p + 8, fatLE)
                    p += 32
                } else {
                    offset = UInt64(readU32(table, p + 8, fatLE))
                    p += 20
                }
                if offset < fileSize, fileSize - offset >= 28 {
                    offsets.append(offset)
                }
            }
            return offsets
        }
        if thinMagicInfo(leMagic) != nil {
            return [0]
        }
        return nil
    }

    private static func readSliceHeaderAndCommands(
        from fh: FileHandle,
        at sliceOffset: UInt64,
        fileSize: UInt64
    ) -> (bytes: [UInt8], is64: Bool, le: Bool)? {
        guard sliceOffset < fileSize, fileSize - sliceOffset >= 28 else { return nil }
        let probeCount = Int(min(UInt64(32), fileSize - sliceOffset))
        guard let header = readChunk(from: fh, at: sliceOffset, count: probeCount), header.count >= 28 else {
            return nil
        }
        guard let meta = thinMagicInfo(readU32(header, 0, true)) else { return nil }
        let headerSize = meta.is64 ? 32 : 28
        guard header.count >= headerSize else { return nil }
        let ncmds = readU32(header, 16, meta.le)
        let sizeofcmds = readU32(header, 20, meta.le)
        let remainingInFile = fileSize - sliceOffset
        let desiredTotal: UInt64
        if sizeofcmds > 0 {
            let (sum, overflow) = UInt64(headerSize).addingReportingOverflow(UInt64(sizeofcmds))
            desiredTotal = overflow ? remainingInFile : min(sum, remainingInFile)
        } else if ncmds > 0 {
            desiredTotal = min(remainingInFile, UInt64(64 * 1024))
        } else {
            return (header, meta.is64, meta.le)
        }
        let cappedTotal = Int(min(desiredTotal, UInt64(headerSize + maxLoadCommandsBytes)))
        guard cappedTotal > header.count else {
            return (header, meta.is64, meta.le)
        }
        guard let fullHeader = readChunk(from: fh, at: sliceOffset, count: cappedTotal) else {
            return (header, meta.is64, meta.le)
        }
        return (fullHeader, meta.is64, meta.le)
    }

    // MARK: 切片解析

    private static func isFatMagic(_ b: [UInt8]) -> Bool {
        guard b.count >= 4 else { return false }
        let be = readU32(b, 0, false)
        let le = readU32(b, 0, true)
        return be == 0xCAFE_BABE || be == 0xCAFE_BABF || le == 0xCAFE_BABE || le == 0xCAFE_BABF
    }

    static func parseSlices(_ b: [UInt8]) throws -> [Slice] {
        guard b.count >= 8 else { throw MachOError.notMachO }
        let beMagic = readU32(b, 0, false)
        if beMagic == 0xCAFE_BABE || beMagic == 0xCAFE_BABF {
            return try fatSlices(b, is64: beMagic == 0xCAFE_BABF, fatLE: false)
        }
        let leMagic = readU32(b, 0, true)
        if leMagic == 0xCAFE_BABE || leMagic == 0xCAFE_BABF {
            return try fatSlices(b, is64: leMagic == 0xCAFE_BABF, fatLE: true)
        }
        switch leMagic {
        case 0xFEED_FACF: return [Slice(offset: 0, is64: true, le: true)]
        case 0xFEED_FACE: return [Slice(offset: 0, is64: false, le: true)]
        case 0xCFFA_EDFE: return [Slice(offset: 0, is64: true, le: false)]
        case 0xCEFA_EDFE: return [Slice(offset: 0, is64: false, le: false)]
        default: throw MachOError.notMachO
        }
    }

    private static func fatSlices(_ b: [UInt8], is64: Bool, fatLE le: Bool) throws -> [Slice] {
        let nfat = Int(readU32(b, 4, le))
        var result: [Slice] = []
        var p = 8
        for _ in 0..<nfat {
            let offset: Int
            if is64 {
                guard p + 32 <= b.count else { throw MachOError.truncated }
                let rawOffset = readU64(b, p + 8, le)
                p += 32
                guard rawOffset <= UInt64(Int.max) else { continue }
                offset = Int(rawOffset)
            } else {
                guard p + 20 <= b.count else { throw MachOError.truncated }
                offset = Int(readU32(b, p + 8, le)); p += 20
            }
            guard offset >= 0, offset <= b.count - 4 else { continue }
            let m = readU32(b, offset, true)
            switch m {
            case 0xFEED_FACF: result.append(Slice(offset: offset, is64: true, le: true))
            case 0xFEED_FACE: result.append(Slice(offset: offset, is64: false, le: true))
            case 0xCFFA_EDFE: result.append(Slice(offset: offset, is64: true, le: false))
            case 0xCEFA_EDFE: result.append(Slice(offset: offset, is64: false, le: false))
            default: break
            }
        }
        return result
    }

    private static func archName(_ b: [UInt8], slice: Slice) -> String? {
        guard slice.offset + 12 <= b.count else { return nil }
        let cputype = readU32(b, slice.offset + 4, slice.le)
        let cpusub = readU32(b, slice.offset + 8, slice.le) & 0x00FF_FFFF
        switch cputype {
        case 0x0100_000C: return cpusub == 2 ? "arm64e" : "arm64"
        case 0x0000_000C: return "arm"
        case 0x0100_0007: return "x86_64"
        case 0x0000_0007: return "i386"
        default: return "cpu(\(cputype))"
        }
    }

    // MARK: 字节读取

    static func readU32(_ b: [UInt8], _ o: Int, _ le: Bool) -> UInt32 {
        guard o + 4 <= b.count else { return 0 }
        let b0 = UInt32(b[o]), b1 = UInt32(b[o + 1]), b2 = UInt32(b[o + 2]), b3 = UInt32(b[o + 3])
        return le ? (b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)) : (b3 | (b2 << 8) | (b1 << 16) | (b0 << 24))
    }

    static func readU64(_ b: [UInt8], _ o: Int, _ le: Bool) -> UInt64 {
        guard o + 8 <= b.count else { return 0 }
        var v: UInt64 = 0
        if le { for i in 0..<8 { v |= UInt64(b[o + i]) << (8 * i) } }
        else { for i in 0..<8 { v = (v << 8) | UInt64(b[o + i]) } }
        return v
    }

    static func cString(_ b: [UInt8], _ o: Int, max: Int) -> String {
        var bytes: [UInt8] = []
        var i = o
        while i < b.count, i < o + max, b[i] != 0 { bytes.append(b[i]); i += 1 }
        return String(decoding: bytes, as: UTF8.self)
    }
}
