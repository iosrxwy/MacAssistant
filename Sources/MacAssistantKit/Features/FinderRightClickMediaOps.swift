import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 右键「转换图片」的目标格式。`rawValue` 与文件扩展名一致。
public enum FinderImageTargetFormat: String, CaseIterable, Sendable {
    case png
    case jpg
    case webp
    case heic
    case tiff
    case bmp
    case pdf

    public var fileExtension: String { rawValue }

    public var displayLabel: String {
        switch self {
        case .png: return "PNG"
        case .jpg: return "JPG"
        case .webp: return "WebP"
        case .heic: return "HEIC"
        case .tiff: return "TIFF"
        case .bmp: return "BMP"
        case .pdf: return "PDF"
        }
    }
}

/// 访达右键里可直接点选的文件夹图标。`id` 与 `DesktopIconPreset.id` 相同。
public struct FinderQuickFolderIconOption: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let category: String
    public let red: Double
    public let green: Double
    public let blue: Double
    public let symbolName: String?

    public init(
        id: String,
        title: String,
        category: String,
        red: Double,
        green: Double,
        blue: Double,
        symbolName: String?
    ) {
        self.id = id
        self.title = title
        self.category = category
        self.red = red
        self.green = green
        self.blue = blue
        self.symbolName = symbolName
    }
}

/// 访达右键的图片与文件夹外观操作：格式转换、iconset、去除拍摄信息、桌面壁纸、快捷换图标。
public enum FinderRightClickMediaOps {
    public static let supportedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "heic", "heif", "tiff", "tif", "bmp", "gif", "icns"
    ]

    /// 标准 iconset 文件名和对应的像素边长。`@2x` 用两倍像素，供 `iconutil` 直接使用。
    private static let iconsetFiles: [(name: String, pixels: Int)] = [
        ("icon_16x16.png", 16),
        ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32),
        ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128),
        ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256),
        ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512),
        ("icon_512x512@2x.png", 1024)
    ]

    private static let webPUTI = "org.webmproject.webp" as CFString

    private enum WebPWriteResult {
        case wrote(URL)
        case encoderFailed
        case unavailable
    }

    // MARK: - 格式转换

    public static func convertImages(
        _ paths: [String],
        to format: FinderImageTargetFormat,
        revealInFinder: Bool = true
    ) -> FinderActionExecutionResult {
        guard !paths.isEmpty else {
            return hud(false, L("rightclick.exec.selectFileFirst"))
        }

        var outputs: [URL] = []
        var webpUnavailable = false
        var webpEncoderFailed = false
        for path in paths {
            guard isSupportedImageFile(path) else { continue }
            let source = URL(fileURLWithPath: path)
            if format == .webp {
                switch convertToWebP(source) {
                case let .wrote(url):
                    outputs.append(url)
                case .encoderFailed:
                    webpEncoderFailed = true
                case .unavailable:
                    webpUnavailable = true
                }
            } else if let output = convertOne(source, to: format) {
                outputs.append(output)
            }
        }

        guard !outputs.isEmpty else {
            if format == .webp, webpUnavailable, !webpEncoderFailed {
                return hud(false, L("rightclick.media.webpUnavailable"))
            }
            return hud(false, L("rightclick.exec.convertFailed"))
        }
        if revealInFinder {
            selectInFinder(outputs)
        }
        return hud(
            true,
            L("rightclick.exec.convertedImages", outputs.count, format.displayLabel),
            revealedURLs: outputs
        )
    }

    // MARK: - AppIcon iconset

    public static func generateIconset(
        from sourcePath: String,
        revealInFinder: Bool = true
    ) -> FinderActionExecutionResult {
        let source = URL(fileURLWithPath: sourcePath)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            return hud(false, L("rightclick.exec.invalidPath"))
        }
        guard let image = loadCGImage(at: source) else {
            return hud(false, L("rightclick.media.imageUnreadable", source.lastPathComponent))
        }

        let folder = FinderRightClickTemplates.nextAvailableURL(
            in: source.deletingLastPathComponent(),
            baseName: source.deletingPathExtension().lastPathComponent,
            fileExtension: "iconset"
        )
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return hud(false, L("rightclick.media.iconsetFailed"))
        }

        for item in iconsetFiles {
            let file = folder.appendingPathComponent(item.name)
            if !renderSquarePNG(image, pixelSize: item.pixels, to: file) {
                try? FileManager.default.removeItem(at: folder)
                return hud(false, L("rightclick.media.iconsetFailed"))
            }
        }
        if revealInFinder {
            selectInFinder([folder])
        }
        return hud(
            true,
            L("rightclick.media.iconsetCreated", folder.lastPathComponent),
            revealedURLs: [folder]
        )
    }

    // MARK: - 去除 EXIF

    /// 不改原图。像素按拍摄方向摆正后重新编码，不写入 EXIF、GPS、IPTC 或 TIFF 字典。
    public static func stripImageExif(
        _ paths: [String],
        revealInFinder: Bool = true
    ) -> FinderActionExecutionResult {
        guard !paths.isEmpty else {
            return hud(false, L("rightclick.exec.selectFileFirst"))
        }

        var outputs: [URL] = []
        for path in paths where isSupportedImageFile(path) {
            let source = URL(fileURLWithPath: path)
            guard let image = loadCGImage(at: source) else { continue }
            let ext = source.pathExtension.isEmpty ? "png" : source.pathExtension
            let stem = source.deletingPathExtension().lastPathComponent
            let base = stem.isEmpty ? "image-noexif" : "\(stem)-noexif"
            let destination = FinderRightClickTemplates.nextAvailableURL(
                in: source.deletingLastPathComponent(),
                baseName: base,
                fileExtension: ext
            )
            let prepared = formatDropsAlpha(ext) ? flattenedOnWhite(image) : image
            guard let uti = uti(forFileExtension: ext),
                  writeCGImage(prepared, to: destination, type: uti, properties: properties(forFileExtension: ext)) else {
                try? FileManager.default.removeItem(at: destination)
                continue
            }
            outputs.append(destination)
        }

        guard !outputs.isEmpty else {
            return hud(false, L("rightclick.media.exifFailed"))
        }
        if revealInFinder {
            selectInFinder(outputs)
        }
        return hud(true, L("rightclick.media.exifStripped", outputs.count), revealedURLs: outputs)
    }

    // MARK: - 桌面壁纸

    public static func setDesktopWallpaper(imagePath: String) -> FinderActionExecutionResult {
        let url = URL(fileURLWithPath: imagePath)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !isDirectory.boolValue,
              FileManager.default.isReadableFile(atPath: url.path) else {
            return hud(false, L("rightclick.exec.invalidPath"))
        }
        guard loadCGImage(at: url) != nil else {
            return hud(false, L("rightclick.media.imageUnreadable", url.lastPathComponent))
        }

        let applied = onMain { () -> Bool in
            let screens = NSScreen.screens
            guard !screens.isEmpty else { return false }
            var count = 0
            for screen in screens {
                do {
                    try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
                    count += 1
                } catch {
                    continue
                }
            }
            return count > 0
        }
        guard applied else {
            return hud(false, L("rightclick.media.wallpaperFailed"))
        }
        return hud(true, L("rightclick.media.wallpaperSet", url.lastPathComponent))
    }

    // MARK: - 快捷文件夹图标

    public static func curatedQuickFolderIconOptions() -> [FinderQuickFolderIconOption] {
        let rows: [(id: String, category: String)] = [
            ("color.red", "color"),
            ("color.orange", "color"),
            ("color.yellow", "color"),
            ("color.green", "color"),
            ("color.blue", "color"),
            ("color.purple", "color"),
            ("color.pink", "color"),
            ("color.graphite", "color"),
            ("type.code", "type"),
            ("type.projects", "type"),
            ("type.documents", "type"),
            ("type.downloads", "type"),
            ("type.photos", "type"),
            ("type.archive", "type"),
            ("type.tools", "type"),
            ("type.private", "type"),
            ("ai.claude", "style"),
            ("ai.gpt", "style"),
            ("ai.codex", "style"),
            ("ai.grok", "style"),
            ("cute.cat", "style"),
            ("cute.rocket", "style")
        ]
        return rows.compactMap { row in
            guard let preset = DesktopIconPresets.preset(id: row.id) else { return nil }
            return FinderQuickFolderIconOption(
                id: preset.id,
                title: preset.title,
                category: row.category,
                red: preset.red,
                green: preset.green,
                blue: preset.blue,
                symbolName: preset.symbolName
            )
        }
    }

    public static func applyQuickFolderIcon(
        presetID: String,
        to paths: [String]
    ) -> FinderActionExecutionResult {
        guard let preset = DesktopIconPresets.preset(id: presetID) else {
            return hud(false, L("rightclick.media.presetNotFound"))
        }
        let image = DesktopIconPresets.image(for: preset, pixelSize: 1024)
        return applyFolderIcon(image, to: paths)
    }

    public static func applyCustomFolderIcon(
        imageURL: URL,
        to paths: [String]
    ) -> FinderActionExecutionResult {
        let image: NSImage
        do {
            image = try DesktopIconService.loadIconImage(from: imageURL)
        } catch {
            return hud(false, error.localizedDescription)
        }
        return applyFolderIcon(image, to: paths)
    }

    public static func restoreDefaultFolderIcons(at paths: [String]) -> FinderActionExecutionResult {
        guard !paths.isEmpty else {
            return hud(false, L("rightclick.exec.selectFileFirst"))
        }
        var succeeded = 0
        var firstError: String?
        for path in paths {
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: url.path) else {
                if firstError == nil {
                    firstError = L("rightclick.exec.invalidPath")
                }
                continue
            }
            do {
                try DesktopIconService.restoreDefaultIcon(at: url)
                succeeded += 1
            } catch {
                if firstError == nil {
                    firstError = error.localizedDescription
                }
            }
        }
        if succeeded > 0 {
            return hud(true, L("rightclick.media.folderIconRestored", succeeded))
        }
        return hud(false, firstError ?? L("rightclick.media.folderIconRestoreFailed"))
    }

    // MARK: - 转换实现

    private static func convertOne(_ source: URL, to format: FinderImageTargetFormat) -> URL? {
        let destination = outputURL(for: source, fileExtension: format.fileExtension)
        let wrote: Bool
        switch format {
        case .pdf:
            wrote = convertToPDF(source, destination: destination)
        case .png, .jpg, .heic, .tiff, .bmp:
            wrote = convertRaster(source, to: format, destination: destination)
        case .webp:
            return nil
        }
        guard wrote, outputHasBytes(destination) else {
            try? FileManager.default.removeItem(at: destination)
            return nil
        }
        return destination
    }

    private static func convertToWebP(_ source: URL) -> WebPWriteResult {
        let destination = outputURL(for: source, fileExtension: FinderImageTargetFormat.webp.fileExtension)
        var triedEncoder = false

        if let cwebp = Shell.which("cwebp") {
            triedEncoder = true
            if runEncoder(cwebp, ["-q", "90", source.path, "-o", destination.path], output: destination) {
                return .wrote(destination)
            }
        }
        if let ffmpeg = Shell.which("ffmpeg") {
            triedEncoder = true
            if runEncoder(
                ffmpeg,
                ["-y", "-i", source.path, "-c:v", "libwebp", "-quality", "90", destination.path],
                output: destination
            ) {
                return .wrote(destination)
            }
        }
        if imageIOCanWriteWebP {
            triedEncoder = true
            if let image = loadCGImage(at: source),
               writeCGImage(
                   image,
                   to: destination,
                   type: webPUTI,
                   properties: [kCGImageDestinationLossyCompressionQuality: 0.90 as NSNumber]
               ) {
                return .wrote(destination)
            }
            try? FileManager.default.removeItem(at: destination)
        }
        return triedEncoder ? .encoderFailed : .unavailable
    }

    private static func convertRaster(
        _ source: URL,
        to format: FinderImageTargetFormat,
        destination: URL
    ) -> Bool {
        if let image = loadCGImage(at: source), let uti = uti(for: format) {
            let prepared = (format == .jpg || format == .bmp) ? flattenedOnWhite(image) : image
            if writeCGImage(prepared, to: destination, type: uti, properties: properties(for: format)) {
                return true
            }
            try? FileManager.default.removeItem(at: destination)
        }
        return convertWithSips(source, to: format, destination: destination)
    }

    private static func convertToPDF(_ source: URL, destination: URL) -> Bool {
        guard let image = loadCGImage(at: source) else { return false }
        if writePDF(image, to: destination) {
            return true
        }
        try? FileManager.default.removeItem(at: destination)
        return writePDFWithNSImage(image, to: destination)
    }

    private static func convertWithSips(
        _ source: URL,
        to format: FinderImageTargetFormat,
        destination: URL
    ) -> Bool {
        let sipsFormat: String
        switch format {
        case .png: sipsFormat = "png"
        case .jpg: sipsFormat = "jpeg"
        case .heic: sipsFormat = "heic"
        case .tiff: sipsFormat = "tiff"
        case .bmp: sipsFormat = "bmp"
        case .webp, .pdf: return false
        }
        var arguments = ["-s", "format", sipsFormat]
        if format == .jpg {
            arguments += ["-s", "formatOptions", "92"]
        }
        arguments += [source.path, "--out", destination.path]
        guard let result = try? Shell.run("/usr/bin/sips", arguments),
              result.succeeded,
              outputHasBytes(destination) else {
            try? FileManager.default.removeItem(at: destination)
            return false
        }
        return true
    }

    /// 先试命令行编码器。失败时删掉半成品，让下一种编码器重新写同一个路径。
    private static func runEncoder(_ launchPath: String, _ arguments: [String], output: URL) -> Bool {
        let succeeded = (try? Shell.run(launchPath, arguments))?.succeeded == true && outputHasBytes(output)
        if !succeeded {
            try? FileManager.default.removeItem(at: output)
        }
        return succeeded
    }

    private static let imageIOCanWriteWebP: Bool = {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: 1,
                  height: 1,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ),
              let image = context.makeImage()
        else {
            return false
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, webPUTI, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination)
    }()

    // MARK: - 读图与方向

    /// `CGImageSourceCreateImageAtIndex` 取出的像素仍是传感器方向。这里把 EXIF 方向烘焙进像素，
    /// 之后写文件就不再附带方向标签。
    private static func loadCGImage(at url: URL) -> CGImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        if let source = CGImageSourceCreateWithURL(url as CFURL, options),
           CGImageSourceGetCount(source) > 0,
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as NSDictionary?
            return applyOrientation(orientationValue(in: properties), to: image)
        }
        guard let nsImage = NSImage(contentsOf: url), nsImage.isValid else { return nil }
        return cgImage(from: nsImage)
    }

    private static func orientationValue(in properties: NSDictionary?) -> UInt32 {
        guard let properties else { return 1 }
        if let raw = integerProperty(properties[kCGImagePropertyOrientation]) {
            return raw
        }
        if let tiff = properties[kCGImagePropertyTIFFDictionary] as? NSDictionary,
           let raw = integerProperty(tiff[kCGImagePropertyTIFFOrientation] ?? tiff[kCGImagePropertyOrientation]) {
            return raw
        }
        return 1
    }

    /// ImageIO 桥接到 Swift 时，方向值可能是 `NSNumber` 或 `Int`。
    private static func integerProperty(_ value: Any?) -> UInt32? {
        switch value {
        case let number as NSNumber:
            let raw = number.uint32Value
            return (1...8).contains(raw) ? raw : nil
        case let raw as Int:
            return (1...8).contains(raw) ? UInt32(raw) : nil
        default:
            return nil
        }
    }

    private static func applyOrientation(_ raw: UInt32, to image: CGImage) -> CGImage {
        let orientation = CGImagePropertyOrientation(rawValue: raw) ?? .up
        if orientation == .up { return image }

        let srcW = image.width
        let srcH = image.height
        let swapsAxes: Bool
        switch orientation {
        case .left, .leftMirrored, .right, .rightMirrored:
            swapsAxes = true
        default:
            swapsAxes = false
        }
        guard let context = bitmapContext(width: swapsAxes ? srcH : srcW, height: swapsAxes ? srcW : srcH) else {
            return image
        }
        context.interpolationQuality = .high

        let w = CGFloat(srcW)
        let h = CGFloat(srcH)
        // Quartz 后乘 CTM：后调用的变换先作用在像素上。下面的顺序对应 EXIF 1–8。
        switch orientation {
        case .up:
            break
        case .upMirrored:
            context.translateBy(x: w, y: 0)
            context.scaleBy(x: -1, y: 1)
        case .down:
            context.translateBy(x: w, y: h)
            context.rotate(by: .pi)
        case .downMirrored:
            context.translateBy(x: 0, y: h)
            context.scaleBy(x: 1, y: -1)
        case .leftMirrored:
            context.translateBy(x: 0, y: w)
            context.scaleBy(x: 1, y: -1)
            context.translateBy(x: h, y: 0)
            context.rotate(by: .pi / 2)
        case .right:
            context.translateBy(x: 0, y: w)
            context.rotate(by: -.pi / 2)
        case .rightMirrored:
            context.translateBy(x: 0, y: w)
            context.rotate(by: -.pi / 2)
            context.translateBy(x: w, y: 0)
            context.scaleBy(x: -1, y: 1)
        case .left:
            context.translateBy(x: h, y: 0)
            context.rotate(by: .pi / 2)
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage() ?? image
    }

    private static func cgImage(from image: NSImage) -> CGImage? {
        var proposed = CGRect(origin: .zero, size: image.size)
        if let cgImage = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) {
            return cgImage
        }
        let bitmaps = image.representations.compactMap { $0 as? NSBitmapImageRep }
        return bitmaps.compactMap(\.cgImage).max { $0.width * $0.height < $1.width * $1.height }
    }

    private static func flattenedOnWhite(_ image: CGImage) -> CGImage {
        guard let context = bitmapContext(width: image.width, height: image.height, alpha: false) else {
            return image
        }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage() ?? image
    }

    // MARK: - 写出

    private static func renderSquarePNG(_ image: CGImage, pixelSize: Int, to url: URL) -> Bool {
        guard pixelSize > 0,
              let context = bitmapContext(width: pixelSize, height: pixelSize) else {
            return false
        }
        context.interpolationQuality = .high
        context.clear(CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))

        let sourceSize = CGSize(width: image.width, height: image.height)
        guard sourceSize.width > 0, sourceSize.height > 0 else { return false }
        let scale = min(CGFloat(pixelSize) / sourceSize.width, CGFloat(pixelSize) / sourceSize.height)
        let drawW = max(1, (sourceSize.width * scale).rounded())
        let drawH = max(1, (sourceSize.height * scale).rounded())
        let origin = CGPoint(
            x: ((CGFloat(pixelSize) - drawW) / 2).rounded(),
            y: ((CGFloat(pixelSize) - drawH) / 2).rounded()
        )
        let prepared = downscaled(image, longestSideAtMost: max(drawW, drawH) * 2)
        context.draw(prepared, in: CGRect(origin: origin, size: CGSize(width: drawW, height: drawH)))
        guard let rendered = context.makeImage() else { return false }
        return writeCGImage(rendered, to: url, type: UTType.png.identifier as CFString, properties: [:])
    }

    /// 边长超过目标两倍时先逐级减半，避免一次缩到 16px 时高频细节糊成一团。
    private static func downscaled(_ image: CGImage, longestSideAtMost limit: CGFloat) -> CGImage {
        var current = image
        var longest = CGFloat(max(current.width, current.height))
        while longest > limit, longest > 1 {
            let width = max(1, Int((CGFloat(current.width) * 0.5).rounded()))
            let height = max(1, Int((CGFloat(current.height) * 0.5).rounded()))
            guard let context = bitmapContext(width: width, height: height) else { break }
            context.interpolationQuality = .high
            context.draw(current, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let next = context.makeImage() else { break }
            current = next
            let nextLongest = CGFloat(max(current.width, current.height))
            if nextLongest >= longest { break }
            longest = nextLongest
        }
        return current
    }

    private static func writePDF(_ image: CGImage, to url: URL) -> Bool {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        guard width > 0, height > 0 else { return false }
        var mediaBox = CGRect(x: 0, y: 0, width: width, height: height)
        guard let context = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else {
            return false
        }
        context.interpolationQuality = .high
        context.beginPDFPage(nil)
        context.draw(image, in: mediaBox)
        context.endPDFPage()
        context.closePDF()
        return outputHasBytes(url)
    }

    private static func writePDFWithNSImage(_ image: CGImage, to url: URL) -> Bool {
        let size = NSSize(width: image.width, height: image.height)
        guard size.width > 0, size.height > 0 else { return false }
        let nsImage = NSImage(cgImage: image, size: size)
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: size)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return false
        }
        context.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        nsImage.draw(in: mediaBox, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        context.endPDFPage()
        context.closePDF()
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            return false
        }
        return outputHasBytes(url)
    }

    private static func writeCGImage(
        _ image: CGImage,
        to url: URL,
        type: CFString,
        properties: [CFString: Any]
    ) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination), outputHasBytes(url) else {
            try? FileManager.default.removeItem(at: url)
            return false
        }
        return true
    }

    private static func bitmapContext(width: Int, height: Int, alpha: Bool = true) -> CGContext? {
        guard width > 0, height > 0 else { return nil }
        let info = alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: rgbColorSpace(),
            bitmapInfo: info
        )
    }

    private static func rgbColorSpace() -> CGColorSpace {
        CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    }

    private static func uti(for format: FinderImageTargetFormat) -> CFString? {
        switch format {
        case .png: return UTType.png.identifier as CFString
        case .jpg: return UTType.jpeg.identifier as CFString
        case .heic: return UTType.heic.identifier as CFString
        case .tiff: return UTType.tiff.identifier as CFString
        case .bmp: return UTType.bmp.identifier as CFString
        case .webp: return webPUTI
        case .pdf: return UTType.pdf.identifier as CFString
        }
    }

    private static func uti(forFileExtension ext: String) -> CFString? {
        switch ext.lowercased() {
        case "jpg", "jpeg": return UTType.jpeg.identifier as CFString
        case "png": return UTType.png.identifier as CFString
        case "heic", "heif": return UTType.heic.identifier as CFString
        case "tif", "tiff": return UTType.tiff.identifier as CFString
        case "bmp": return UTType.bmp.identifier as CFString
        case "gif": return UTType.gif.identifier as CFString
        case "webp": return webPUTI
        case "icns": return "com.apple.icns" as CFString
        default:
            guard let type = UTType(filenameExtension: ext) else { return nil }
            return type.identifier as CFString
        }
    }

    private static func properties(for format: FinderImageTargetFormat) -> [CFString: Any] {
        switch format {
        case .jpg:
            return [kCGImageDestinationLossyCompressionQuality: 0.92 as NSNumber]
        case .webp:
            return [kCGImageDestinationLossyCompressionQuality: 0.90 as NSNumber]
        case .png, .heic, .tiff, .bmp, .pdf:
            return [:]
        }
    }

    private static func properties(forFileExtension ext: String) -> [CFString: Any] {
        switch ext.lowercased() {
        case "jpg", "jpeg":
            return [kCGImageDestinationLossyCompressionQuality: 0.92 as NSNumber]
        case "webp":
            return [kCGImageDestinationLossyCompressionQuality: 0.90 as NSNumber]
        default:
            return [:]
        }
    }

    private static func formatDropsAlpha(_ ext: String) -> Bool {
        switch ext.lowercased() {
        case "jpg", "jpeg", "bmp": return true
        default: return false
        }
    }

    // MARK: - 文件夹图标

    private static func applyFolderIcon(_ image: NSImage, to paths: [String]) -> FinderActionExecutionResult {
        guard !paths.isEmpty else {
            return hud(false, L("rightclick.exec.selectFileFirst"))
        }
        var succeeded = 0
        var firstError: String?
        for path in paths {
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: url.path) else {
                if firstError == nil {
                    firstError = L("rightclick.exec.invalidPath")
                }
                continue
            }
            do {
                try DesktopIconService.applyIcon(image, to: url)
                succeeded += 1
            } catch {
                if firstError == nil {
                    firstError = error.localizedDescription
                }
            }
        }
        if succeeded > 0 {
            return hud(true, L("rightclick.media.folderIconApplied", succeeded))
        }
        return hud(false, firstError ?? L("rightclick.media.folderIconFailed"))
    }

    // MARK: - 路径与结果

    private static func isSupportedImageFile(_ path: String) -> Bool {
        guard !path.isEmpty else { return false }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            return false
        }
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        return supportedImageExtensions.contains(ext)
    }

    private static func outputURL(for source: URL, fileExtension: String) -> URL {
        FinderRightClickTemplates.nextAvailableURL(
            in: source.deletingLastPathComponent(),
            baseName: source.deletingPathExtension().lastPathComponent,
            fileExtension: fileExtension
        )
    }

    private static func outputHasBytes(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else {
            return false
        }
        return size.int64Value > 0
    }

    private static func selectInFinder(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        onMain {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    private static func onMain<T>(_ work: () -> T) -> T {
        if Thread.isMainThread {
            return work()
        }
        return DispatchQueue.main.sync(execute: work)
    }

    private static func hud(
        _ succeeded: Bool,
        _ message: String,
        revealedURLs: [URL] = []
    ) -> FinderActionExecutionResult {
        FinderActionExecutionResult(
            succeeded: succeeded,
            message: message,
            revealedURLs: revealedURLs,
            shouldShowHUD: true
        )
    }
}
