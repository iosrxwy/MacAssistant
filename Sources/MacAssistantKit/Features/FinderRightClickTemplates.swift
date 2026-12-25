import Darwin
import Foundation

/// 负责右键「新建文件」的内置模板、有效 OOXML（docx/xlsx/pptx）纯 Swift 生成器与自定义模板管理。
public enum FinderRightClickTemplates {
    public static func defaultTemplates() -> [FinderFileTemplate] {
        [
            FinderFileTemplate(id: "tpl.txt", title: L("rightclick.tpl.txt"), fileExtension: "txt", category: .document, isEnabled: true),
            FinderFileTemplate(id: "tpl.md", title: "Markdown", fileExtension: "md", category: .document, isEnabled: true),
            FinderFileTemplate(id: "tpl.docx", title: "Word", fileExtension: "docx", category: .document, isEnabled: true),
            FinderFileTemplate(id: "tpl.xlsx", title: "Excel", fileExtension: "xlsx", category: .document, isEnabled: true),
            FinderFileTemplate(id: "tpl.pptx", title: "PowerPoint", fileExtension: "pptx", category: .document, isEnabled: true),
            FinderFileTemplate(id: "tpl.rtf", title: L("rightclick.tpl.rtf"), fileExtension: "rtf", category: .document, isEnabled: false),
            FinderFileTemplate(id: "tpl.json", title: "JSON", fileExtension: "json", category: .code, isEnabled: true),
            FinderFileTemplate(id: "tpl.xml", title: "XML", fileExtension: "xml", category: .code, isEnabled: true),
            FinderFileTemplate(id: "tpl.yaml", title: "YAML", fileExtension: "yaml", category: .code, isEnabled: false),
            FinderFileTemplate(id: "tpl.sh", title: "Shell Script", fileExtension: "sh", category: .code, isEnabled: true),
            FinderFileTemplate(id: "tpl.py", title: "Python", fileExtension: "py", category: .code, isEnabled: true),
            FinderFileTemplate(id: "tpl.swift", title: "Swift", fileExtension: "swift", category: .code, isEnabled: true),
            FinderFileTemplate(id: "tpl.html", title: "HTML", fileExtension: "html", category: .code, isEnabled: false),
            FinderFileTemplate(id: "tpl.css", title: "CSS", fileExtension: "css", category: .code, isEnabled: false),
            FinderFileTemplate(id: "tpl.js", title: "JavaScript", fileExtension: "js", category: .code, isEnabled: false),
            FinderFileTemplate(id: "tpl.ts", title: "TypeScript", fileExtension: "ts", category: .code, isEnabled: false),
            FinderFileTemplate(id: "tpl.csv", title: "CSV", fileExtension: "csv", category: .document, isEnabled: false),
            FinderFileTemplate(id: "tpl.wps", title: L("rightclick.tpl.wps"), fileExtension: "wps", category: .document, isEnabled: false),
            FinderFileTemplate(id: "tpl.et", title: L("rightclick.tpl.et"), fileExtension: "et", category: .document, isEnabled: false),
            FinderFileTemplate(id: "tpl.dps", title: L("rightclick.tpl.dps"), fileExtension: "dps", category: .document, isEnabled: false),
            FinderFileTemplate(id: "tpl.svg", title: "SVG", fileExtension: "svg", category: .document, isEnabled: false),
            FinderFileTemplate(id: "tpl.sql", title: "SQL", fileExtension: "sql", category: .code, isEnabled: false),
            FinderFileTemplate(id: "tpl.plist", title: "Property List", fileExtension: "plist", category: .code, isEnabled: false),
            FinderFileTemplate(id: "tpl.ini", title: "INI / Config", fileExtension: "ini", category: .code, isEnabled: false),
            FinderFileTemplate(id: "tpl.env", title: ".env", fileExtension: "env", category: .code, isEnabled: false),
            FinderFileTemplate(id: "tpl.dockerfile", title: "Dockerfile", fileExtension: "dockerfile", category: .code, isEnabled: false),
            FinderFileTemplate(id: "tpl.makefile", title: "Makefile", fileExtension: "mk", category: .code, isEnabled: false)
        ]
    }

    public static var customTemplatesDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent(FinderRightClickIPC.hostBundleID, isDirectory: true)
            .appendingPathComponent("FinderTemplates", isDirectory: true)
    }

    /// 扫描自定义模板目录里的文件，生成自定义模板项。
    public static func discoverCustomTemplates(in directory: URL = customTemplatesDirectory) -> [FinderFileTemplate] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return entries
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .compactMap { url -> FinderFileTemplate? in
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                guard !isDir else { return nil }
                let ext = url.pathExtension
                let stem = url.deletingPathExtension().lastPathComponent
                return FinderFileTemplate(
                    id: "custom.\(url.lastPathComponent)",
                    title: stem.isEmpty ? url.lastPathComponent : stem,
                    fileExtension: ext,
                    category: .custom,
                    isEnabled: true,
                    isBuiltIn: false,
                    customTemplatePath: url.path
                )
            }
    }

    /// 合并已保存配置与最新内置/自定义模板列表（保留用户开关状态）。
    public static func mergedTemplates(
        saved: [FinderFileTemplate],
        customDirectory: URL = customTemplatesDirectory
    ) -> [FinderFileTemplate] {
        let savedByID = Dictionary(uniqueKeysWithValues: saved.map { ($0.id, $0) })
        var result: [FinderFileTemplate] = []
        var seen = Set<String>()

        for builtIn in defaultTemplates() {
            seen.insert(builtIn.id)
            if var existing = savedByID[builtIn.id] {
                existing.title = builtIn.title
                result.append(existing)
            } else {
                result.append(builtIn)
            }
        }

        for custom in discoverCustomTemplates(in: customDirectory) {
            seen.insert(custom.id)
            if var existing = savedByID[custom.id] {
                existing.customTemplatePath = custom.customTemplatePath
                existing.title = custom.title
                existing.fileExtension = custom.fileExtension
                result.append(existing)
            } else {
                result.append(custom)
            }
        }

        // 保留用户通过手动导入指向外部路径的自定义模板（只要源文件还存在）
        for item in saved where !item.isBuiltIn && !seen.contains(item.id) {
            if let path = item.customTemplatePath, FileManager.default.fileExists(atPath: path) {
                result.append(item)
            }
        }

        return result
    }

    /// 使用 `lstat` 判断路径是否存在（含失效符号链接），避免将其误判为不存在而被覆盖或跳过。
    internal static func entryExists(atPath path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    /// 自动避开重名，生成 `未命名.ext`、`未命名 2.ext`、`未命名 3.ext`…
    public static func nextAvailableURL(
        in directory: URL,
        baseName: String,
        fileExtension: String,
        fileManager: FileManager = .default
    ) -> URL {
        let cleanBase = baseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? L("rightclick.newfile.untitled")
            : baseName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanExt = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". "))

        func makeURL(index: Int) -> URL {
            let stem = index == 1 ? cleanBase : "\(cleanBase) \(index)"
            let filename = cleanExt.isEmpty ? stem : "\(stem).\(cleanExt)"
            return directory.appendingPathComponent(filename, isDirectory: false)
        }

        for idx in 1...9999 {
            let candidate = makeURL(index: idx)
            if !entryExists(atPath: candidate.path) && !fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return makeURL(index: Int(Date().timeIntervalSince1970))
    }

    /// 根据模板在目标目录创建新文件；`.sh` 自动赋予可执行位；`.docx/.xlsx/.pptx` 与 WPS 的 `.wps/.et/.dps` 生成有效 OOXML。
    /// `tpl.env` / `tpl.dockerfile` / `tpl.makefile` 固定为 `.env`、`Dockerfile`、`Makefile`（重名时追加 ` 2`）。
    public static func createFile(
        from template: FinderFileTemplate,
        in directory: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        let destination: URL
        switch template.id {
        case "tpl.env":
            destination = nextAvailableURL(in: directory, baseName: ".env", fileExtension: "", fileManager: fileManager)
        case "tpl.dockerfile":
            destination = nextAvailableURL(in: directory, baseName: "Dockerfile", fileExtension: "", fileManager: fileManager)
        case "tpl.makefile":
            destination = nextAvailableURL(in: directory, baseName: "Makefile", fileExtension: "", fileManager: fileManager)
        default:
            let baseName = template.isBuiltIn ? L("rightclick.newfile.untitled") : template.title
            destination = nextAvailableURL(
                in: directory,
                baseName: baseName,
                fileExtension: template.fileExtension,
                fileManager: fileManager
            )
        }

        if let customPath = template.customTemplatePath, fileManager.fileExists(atPath: customPath) {
            try fileManager.copyItem(at: URL(fileURLWithPath: customPath), to: destination)
            return destination
        }

        let content = builtInFileData(forExtension: template.fileExtension, stem: destination.deletingPathExtension().lastPathComponent)
        try content.write(to: destination, options: .atomic)

        if template.fileExtension.lowercased() == "sh" {
            try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
        }
        return destination
    }

    /// 按用户自定义文件名（含扩展名）创建文件，并根据扩展名自动填充对应有效模板（含 docx/xlsx/pptx 与 sh 可执行位）。
    public static func createCustomFile(
        named rawFilename: String,
        in directory: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        let sanitized = rawFilename
            .replacingOccurrences(of: "\0", with: "")
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if sanitized == "." || sanitized == ".." {
            throw CocoaError(
                .fileWriteInvalidFileName,
                userInfo: [NSLocalizedDescriptionKey: L("rightclick.exec.invalidPath")]
            )
        }
        let finalName = sanitized.isEmpty ? "\(L("rightclick.newfile.untitled")).txt" : sanitized

        let tempURL = URL(fileURLWithPath: finalName)
        let ext: String
        let base: String
        // 文件名用的扩展名与模板内容键分开：`.env` 不能变成 `.env.env`，`Dockerfile` / `Makefile` 没有扩展名。
        let contentExtension: String
        if finalName.hasPrefix("."), !finalName.dropFirst().contains(".") {
            base = finalName
            ext = ""
            contentExtension = String(finalName.dropFirst()).lowercased()
        } else {
            ext = tempURL.pathExtension
            base = ext.isEmpty ? finalName : tempURL.deletingPathExtension().lastPathComponent
            if ext.isEmpty {
                switch base.lowercased() {
                case "dockerfile":
                    contentExtension = "dockerfile"
                case "makefile":
                    contentExtension = "makefile"
                default:
                    contentExtension = ""
                }
            } else {
                contentExtension = ext
            }
        }

        let destination = nextAvailableURL(
            in: directory,
            baseName: base,
            fileExtension: ext,
            fileManager: fileManager
        )
        let data = builtInFileData(forExtension: contentExtension, stem: destination.deletingPathExtension().lastPathComponent)
        try data.write(to: destination, options: .atomic)
        if ext.lowercased() == "sh" {
            try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
        }
        return destination
    }

    public static func builtInFileData(forExtension ext: String, stem: String = "Untitled") -> Data {
        switch ext.lowercased() {
        case "txt":
            return Data()
        case "md":
            return Data("# \(stem)\n\n".utf8)
        case "rtf":
            return Data("{\\rtf1\\ansi\\ansicpg936\\cocoartf2709\n\\cocoatextscaling0\\cocoaplatform0{\\fonttbl}\n{\\colortbl;\\red255\\green255\\blue255;}\n\\pard\\tx560\\tx1120\\tx1680\\f0\\fs24 \\cf0 }\n".utf8)
        case "json":
            return Data("{\n  \n}\n".utf8)
        case "xml":
            return Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<root>\n</root>\n".utf8)
        case "yaml", "yml":
            return Data("# \(stem)\n".utf8)
        case "sh":
            return Data("#!/usr/bin/env bash\nset -euo pipefail\n\n".utf8)
        case "py":
            return Data("#!/usr/bin/env python3\n# -*- coding: utf-8 -*-\n\n".utf8)
        case "swift":
            return Data("import Foundation\n\n".utf8)
        case "html":
            return Data("""
            <!DOCTYPE html>
            <html lang="zh-CN">
            <head>
              <meta charset="UTF-8">
              <meta name="viewport" content="width=device-width, initial-scale=1.0">
              <title>\(stem)</title>
            </head>
            <body>

            </body>
            </html>
            """.utf8)
        case "css":
            return Data("/* \(stem) */\n".utf8)
        case "js":
            return Data("// \(stem)\n".utf8)
        case "ts":
            return Data("// \(stem)\nexport {};\n".utf8)
        case "csv":
            return Data("Column1,Column2,Column3\n".utf8)
        case "svg":
            return Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"512\" height=\"512\" viewBox=\"0 0 512 512\">\n</svg>\n".utf8)
        case "sql":
            return Data("-- \(stem)\n\n".utf8)
        case "plist":
            return Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
            </dict>
            </plist>
            """.utf8)
        case "ini", "conf", "cfg":
            return Data("# \(stem)\n[default]\n".utf8)
        case "env":
            return Data("# Environment variables\n".utf8)
        case "dockerfile":
            return Data("FROM alpine:latest\nWORKDIR /app\n".utf8)
        case "mk", "makefile":
            return Data(".PHONY: all\n\nall:\n\t@echo \"Done\"\n".utf8)
        case "gitignore":
            return Data("# macOS\n.DS_Store\n\n# Build\n.build/\n".utf8)
        case "docx", "wps":
            return makeMinimalDocx()
        case "xlsx", "et":
            return makeMinimalXlsx()
        case "pptx", "dps":
            return makeMinimalPptx()
        default:
            return Data()
        }
    }

    // MARK: - 纯 Swift OOXML 生成器（合法 ZIP STORE 归档，免第三方二进制）

    public static func makeMinimalDocx() -> Data {
        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
        </Types>
        """
        let rels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
        </Relationships>
        """
        let document = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
          <w:body>
            <w:p/>
            <w:sectPr/>
          </w:body>
        </w:document>
        """
        return StoredZipBuilder.build([
            ("[Content_Types].xml", Data(contentTypes.utf8)),
            ("_rels/.rels", Data(rels.utf8)),
            ("word/document.xml", Data(document.utf8))
        ])
    }

    public static func makeMinimalXlsx() -> Data {
        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
          <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
        </Types>
        """
        let rels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
        </Relationships>
        """
        let workbook = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
          <sheets>
            <sheet name="Sheet1" sheetId="1" r:id="rId1"/>
          </sheets>
        </workbook>
        """
        let workbookRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
        </Relationships>
        """
        let sheet1 = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
          <sheetData/>
        </worksheet>
        """
        return StoredZipBuilder.build([
            ("[Content_Types].xml", Data(contentTypes.utf8)),
            ("_rels/.rels", Data(rels.utf8)),
            ("xl/workbook.xml", Data(workbook.utf8)),
            ("xl/_rels/workbook.xml.rels", Data(workbookRels.utf8)),
            ("xl/worksheets/sheet1.xml", Data(sheet1.utf8))
        ])
    }

    public static func makeMinimalPptx() -> Data {
        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>
          <Override PartName="/ppt/slides/slide1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>
        </Types>
        """
        let rels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/>
        </Relationships>
        """
        let presentation = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:presentation xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
          <p:sldIdLst>
            <p:sldId id="256" r:id="rId1"/>
          </p:sldIdLst>
          <p:sldSz cx="12192000" cy="6858000"/>
          <p:notesSz cx="6858000" cy="9144000"/>
        </p:presentation>
        """
        let presRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide1.xml"/>
        </Relationships>
        """
        let slide1 = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
          <p:cSld>
            <p:spTree>
              <p:nvGrpSpPr>
                <p:cNvPr id="1" name=""/>
                <p:cNvGrpSpPr/>
                <p:nvPr/>
              </p:nvGrpSpPr>
              <p:grpSpPr/>
            </p:spTree>
          </p:cSld>
        </p:sld>
        """
        return StoredZipBuilder.build([
            ("[Content_Types].xml", Data(contentTypes.utf8)),
            ("_rels/.rels", Data(rels.utf8)),
            ("ppt/presentation.xml", Data(presentation.utf8)),
            ("ppt/_rels/presentation.xml.rels", Data(presRels.utf8)),
            ("ppt/slides/slide1.xml", Data(slide1.utf8))
        ])
    }
}

// MARK: - 极简纯 Swift ZIP（STORE）打包器

enum StoredZipBuilder {
    private static let crc32Table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            let index = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = crc32Table[index] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }

    static func build(_ entries: [(path: String, data: Data)]) -> Data {
        var archive = Data()
        var centralDirectory = Data()

        for entry in entries {
            let nameData = Data(entry.path.utf8)
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)
            let localOffset = UInt32(archive.count)

            // Local file header
            archive.appendLE(UInt32(0x04034B50))
            archive.appendLE(UInt16(20)) // version needed
            archive.appendLE(UInt16(0x0800)) // UTF-8
            archive.appendLE(UInt16(0)) // compression = STORE
            archive.appendLE(UInt16(0)) // mod time
            archive.appendLE(UInt16(0x5421)) // mod date
            archive.appendLE(crc)
            archive.appendLE(size)
            archive.appendLE(size)
            archive.appendLE(UInt16(nameData.count))
            archive.appendLE(UInt16(0)) // extra len
            archive.append(nameData)
            archive.append(entry.data)

            // Central directory header
            centralDirectory.appendLE(UInt32(0x02014B50))
            centralDirectory.appendLE(UInt16(20)) // version made by
            centralDirectory.appendLE(UInt16(20)) // version needed
            centralDirectory.appendLE(UInt16(0x0800)) // UTF-8
            centralDirectory.appendLE(UInt16(0)) // STORE
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0x5421))
            centralDirectory.appendLE(crc)
            centralDirectory.appendLE(size)
            centralDirectory.appendLE(size)
            centralDirectory.appendLE(UInt16(nameData.count))
            centralDirectory.appendLE(UInt16(0)) // extra
            centralDirectory.appendLE(UInt16(0)) // comment
            centralDirectory.appendLE(UInt16(0)) // disk
            centralDirectory.appendLE(UInt16(0)) // internal attrs
            centralDirectory.appendLE(UInt32(0)) // external attrs
            centralDirectory.appendLE(localOffset)
            centralDirectory.append(nameData)
        }

        let cdOffset = UInt32(archive.count)
        let cdSize = UInt32(centralDirectory.count)
        archive.append(centralDirectory)

        // End of central directory
        archive.appendLE(UInt32(0x06054B50))
        archive.appendLE(UInt16(0))
        archive.appendLE(UInt16(0))
        archive.appendLE(UInt16(entries.count))
        archive.appendLE(UInt16(entries.count))
        archive.appendLE(cdSize)
        archive.appendLE(cdOffset)
        archive.appendLE(UInt16(0))

        return archive
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }

    mutating func appendLE(_ value: UInt32) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
}
