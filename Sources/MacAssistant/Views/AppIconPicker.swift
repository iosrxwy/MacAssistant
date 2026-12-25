import SwiftUI
import AppKit
import ImageIO

/// 应用内置的可切换图标方案。
/// `classic` 对应随包构建的默认图标（Resources/AppIcon.png）；其余方案位于 Resources/AppIcons/。
enum AppIconOption: String, CaseIterable, Identifiable {
    case classic
    case keycap
    case retromac
    case toolbox
    case cmdwindow
    case chip

    static let defaultsKey = "MacAssistant.appIcon"

    var id: String { rawValue }

    var title: String {
        L("about.appIcon.\(rawValue)")
    }

    static func resolved(_ raw: String?) -> AppIconOption {
        guard let raw, let option = AppIconOption(rawValue: raw) else {
            return .classic
        }
        return option
    }

    var resourceURL: URL? {
        switch self {
        case .classic:
            return Bundle.module.url(forResource: "AppIcon", withExtension: "png")
        default:
            return Bundle.module.url(forResource: rawValue, withExtension: "png", subdirectory: "AppIcons")
        }
    }
}

/// 负责加载、缓存并实时切换应用图标（Dock / 切换器 / 关于页），并在下次启动自动恢复。
@MainActor
final class AppIconManager: ObservableObject {
    static let shared = AppIconManager()

    @Published private(set) var selected: AppIconOption
    @Published private(set) var currentImage: NSImage

    private var cache: [AppIconOption: NSImage] = [:]
    private var thumbnails: [AppIconOption: NSImage] = [:]
    private static let thumbnailSide: CGFloat = 160

    private init() {
        let saved = AppIconOption.resolved(UserDefaults.standard.string(forKey: AppIconOption.defaultsKey))
        self.selected = saved
        self.currentImage = Self.loadImage(for: saved) ?? NSApplication.shared.applicationIconImage
        self.cache[saved] = self.currentImage
    }

    func image(for option: AppIconOption) -> NSImage {
        if let cached = cache[option] {
            return cached
        }
        let loaded = Self.loadImage(for: option) ?? currentImage
        cache[option] = loaded
        return loaded
    }

    /// 关于页选择器只显示 68pt，缓存 160px 缩略图即可；Dock 图标仍用完整尺寸的 `image(for:)`。
    /// 直接通过 ImageIO 从磁盘降采样，避免把未选中的 1024px 位图解码并留在 `cache` 里。
    func thumbnail(for option: AppIconOption) -> NSImage {
        if let cached = thumbnails[option] {
            return cached
        }
        if let downsampled = Self.loadThumbnail(for: option) {
            thumbnails[option] = downsampled
            return downsampled
        }
        return currentImage
    }

    /// 在应用启动阶段调用：恢复用户自选图标；若仍为默认图标且以裸 SwiftPM 运行，则补上 Bundle.module 图标。
    func installOnLaunch() {
        let saved = AppIconOption.resolved(UserDefaults.standard.string(forKey: AppIconOption.defaultsKey))
        selected = saved
        let img = image(for: saved)
        currentImage = img

        let isAppBundle = Bundle.main.bundleURL.pathExtension.lowercased() == "app"
        if saved != .classic || !isAppBundle {
            NSApplication.shared.applicationIconImage = img
            NSApplication.shared.dockTile.display()
        }
    }

    func select(_ option: AppIconOption) {
        UserDefaults.standard.set(option.rawValue, forKey: AppIconOption.defaultsKey)
        let img = image(for: option)
        selected = option
        currentImage = img
        NSApplication.shared.applicationIconImage = img
        NSApplication.shared.dockTile.display()
    }

    private static func loadImage(for option: AppIconOption) -> NSImage? {
        guard let url = option.resourceURL,
              let image = NSImage(contentsOf: url),
              image.size.width > 0,
              image.size.height > 0
        else {
            assertionFailure("AppIcon resource is missing or invalid for \(option.rawValue)")
            return nil
        }
        return image
    }

    private static func loadThumbnail(for option: AppIconOption) -> NSImage? {
        guard let url = option.resourceURL,
              let source = CGImageSourceCreateWithURL(
                url as CFURL,
                [kCGImageSourceShouldCache: false] as CFDictionary
              )
        else {
            assertionFailure("AppIcon resource is missing or invalid for \(option.rawValue)")
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(thumbnailSide)
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return NSImage(
            cgImage: cgImage,
            size: NSSize(width: cgImage.width, height: cgImage.height)
        )
    }
}

struct AppIconPicker: View {
    @ObservedObject private var manager = AppIconManager.shared

    private let columns = [GridItem(.adaptive(minimum: 102), spacing: 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "app.badge")
                    .frame(width: 16, alignment: .center)
                    .foregroundStyle(.secondary)
                Text(L("about.appIcon.title"))
                    .font(.body.weight(.medium))
            }
            Text(L("about.appIcon.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(AppIconOption.allCases) { option in
                    iconButton(option)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("about.appIcon.title"))
    }

    @State private var hoveringOption: AppIconOption?

    private func iconButton(_ option: AppIconOption) -> some View {
        let selected = manager.selected == option
        let hovered = hoveringOption == option
        return Button {
            manager.select(option)
        } label: {
            VStack(spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(selected ? Color.appAccent.opacity(0.10) : Color.primary.opacity(hovered ? 0.06 : 0.03))
                    Image(nsImage: manager.thumbnail(for: option))
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 68, height: 68)
                }
                .frame(height: 82)
                .frame(maxWidth: .infinity)
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            selected ? Color.appAccent : Color.primary.opacity(hovered ? 0.24 : 0.10),
                            lineWidth: selected ? 2 : 1
                        )
                }
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.appAccent)
                            .font(.body)
                            .padding(6)
                    }
                }

                Text(option.title)
                    .font(.caption.weight(selected ? .medium : .regular))
                    .foregroundStyle(selected ? Color.appAccent : .primary)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isOver in
            hoveringOption = isOver ? option : (hoveringOption == option ? nil : hoveringOption)
        }
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("about.appIcon.\(option.rawValue)")
    }
}
