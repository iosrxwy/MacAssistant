import AppKit
import SwiftUI
import MacAssistantKit

// MARK: - 磁盘透视色板与图标缓存

enum DiskSpacePalette {
    static let slices: [Color] = [
        Color(red: 0.94, green: 0.36, blue: 0.43), // 珊瑚红
        Color(red: 0.96, green: 0.56, blue: 0.24), // 暖橘
        Color(red: 0.93, green: 0.74, blue: 0.22), // 琥珀金
        Color(red: 0.18, green: 0.76, blue: 0.56), // 翡翠青
        Color(red: 0.13, green: 0.67, blue: 0.76), // 碧海青
        Color(red: 0.26, green: 0.57, blue: 0.96), // 晴空蓝
        Color(red: 0.45, green: 0.45, blue: 0.96), // 鸢尾靛
        Color(red: 0.66, green: 0.39, blue: 0.92), // 暮紫
        Color(red: 0.90, green: 0.38, blue: 0.65), // 蔷薇粉
        Color(red: 0.46, green: 0.68, blue: 0.44)  // 苔绿
    ]

    static let others = Color.secondary.opacity(0.45)

    static func color(at index: Int) -> Color {
        if index < slices.count {
            return slices[index]
        }
        return slices[index % slices.count].opacity(0.80)
    }

    /// 为大积木内部的小积木生成同色系但层次分明的明暗渐变，让相邻积木边界清晰又有整体感。
    static func subBlockColor(parentBase: Color, subIndex: Int, isFile: Bool) -> Color {
        if isFile {
            // 文件用稍微偏冷/浅一点的透明度区分文件夹
            let levels: [Double] = [0.64, 0.54, 0.46, 0.40, 0.34]
            return parentBase.opacity(levels[subIndex % levels.count])
        }
        let levels: [Double] = [0.88, 0.74, 0.62, 0.52, 0.80, 0.68]
        return parentBase.opacity(levels[subIndex % levels.count])
    }

    static func categoryColor(_ category: DiskSpaceCategory) -> Color {
        switch category {
        case .media: return Color(red: 0.92, green: 0.35, blue: 0.53)
        case .archives: return Color(red: 0.96, green: 0.57, blue: 0.22)
        case .appsAndDev: return Color(red: 0.25, green: 0.56, blue: 0.96)
        case .documentsAndImages: return Color(red: 0.17, green: 0.74, blue: 0.54)
        case .other: return Color.secondary.opacity(0.68)
        }
    }
}

@MainActor
enum DiskSpaceIconCache {
    private static var cache: [String: NSImage] = [:]
    private static let maximumCachedIcons = 300
    private static let iconSize = NSSize(width: 48, height: 48)

    static func icon(for path: String) -> NSImage {
        if let cached = cache[path] {
            return cached
        }
        let img = downsized(NSWorkspace.shared.icon(forFile: path))
        if cache.count >= maximumCachedIcons {
            cache.removeAll(keepingCapacity: true)
        }
        cache[path] = img
        return img
    }

    /// 列表和积木只显示 14–20pt，而 NSWorkspace 原图常带 512/1024px 表示。
    /// 缓存前先栅格化为 48px，避免浏览大目录时几百张全尺寸图标占用数百 MB。
    private static func downsized(_ source: NSImage) -> NSImage {
        let result = NSImage(size: iconSize)
        result.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        source.draw(
            in: NSRect(origin: .zero, size: iconSize),
            from: NSRect(origin: .zero, size: source.size),
            operation: .copy,
            fraction: 1
        )
        result.unlockFocus()
        result.isTemplate = source.isTemplate
        return result
    }
}

// MARK: - 趣味空间状态与换算

struct DiskSpaceMood {
    let emoji: String
    let headline: String
    let tint: Color

    static func evaluate(availableBytes: Int64?, totalBytes: Int64?) -> DiskSpaceMood {
        guard let avail = availableBytes, let total = totalBytes, total > 0 else {
            return DiskSpaceMood(emoji: "🧭", headline: L("diskspace.mood.ready"), tint: Color.appAccent)
        }
        let freeRatio = Double(avail) / Double(total)
        if freeRatio < 0.10 {
            return DiskSpaceMood(emoji: "🔥", headline: L("diskspace.mood.tight"), tint: .red)
        } else if freeRatio < 0.22 {
            return DiskSpaceMood(emoji: "📦", headline: L("diskspace.mood.cozy"), tint: .orange)
        } else if freeRatio < 0.45 {
            return DiskSpaceMood(emoji: "✨", headline: L("diskspace.mood.balanced"), tint: Color.appAccent)
        } else {
            return DiskSpaceMood(emoji: "🍃", headline: L("diskspace.mood.breezy"), tint: .green)
        }
    }

    static func funEquivalent(for bytes: Int64) -> String? {
        guard bytes >= 50_000_000 else { return nil }
        let gb = Double(bytes) / 1_000_000_000.0
        if gb >= 8.0 {
            let movies = max(1, Int((gb / 4.0).rounded()))
            return L("diskspace.fun.movies", movies)
        } else {
            let photos = max(1, Int((Double(bytes) / 3_000_000.0).rounded()))
            return L("diskspace.fun.photos", photos)
        }
    }
}

// MARK: - 通用 Squarified Treemap 排布引擎（支持任意层嵌套）

enum SquarifiedTreemapLayout {
    struct Entry<Payload> {
        let weight: Int64
        let payload: Payload
    }

    struct Placed<Payload> {
        let rect: CGRect
        let payload: Payload
    }

    static func compute<Payload>(entries: [Entry<Payload>], in bounds: CGRect) -> [Placed<Payload>] {
        guard bounds.width > 2, bounds.height > 2, !entries.isEmpty else { return [] }
        let sumWeight = Double(max(Int64(1), entries.reduce(Int64(0)) { $0 + max(0, $1.weight) }))
        let totalArea = Double(bounds.width * bounds.height)
        let areas = entries.map { max(1.0, Double(max(0, $0.weight)) / sumWeight * totalArea) }

        var result: [Placed<Payload>] = []
        result.reserveCapacity(entries.count)
        var remaining = bounds
        var index = 0

        while index < entries.count && remaining.width > 0.5 && remaining.height > 0.5 {
            let horizontal = remaining.width >= remaining.height
            let shortSide = Double(horizontal ? remaining.height : remaining.width)

            var rowIndices: [Int] = [index]
            var rowArea = areas[index]
            var currentWorst = worstAspect(areas: [areas[index]], sum: rowArea, side: shortSide)
            var next = index + 1

            while next < entries.count {
                let candidateAreas = rowIndices.map { areas[$0] } + [areas[next]]
                let candidateSum = rowArea + areas[next]
                let candidateWorst = worstAspect(areas: candidateAreas, sum: candidateSum, side: shortSide)
                if candidateWorst <= currentWorst {
                    rowIndices.append(next)
                    rowArea = candidateSum
                    currentWorst = candidateWorst
                    next += 1
                } else {
                    break
                }
            }

            let thickness = CGFloat(rowArea / max(1.0, shortSide))
            var offset: CGFloat = 0

            for idx in rowIndices {
                let length = CGFloat(areas[idx] / max(1.0, Double(thickness)))
                let rect: CGRect
                if horizontal {
                    rect = CGRect(
                        x: remaining.minX,
                        y: remaining.minY + offset,
                        width: max(0, min(thickness, remaining.width)),
                        height: max(0, min(length, remaining.height - offset))
                    )
                } else {
                    rect = CGRect(
                        x: remaining.minX + offset,
                        y: remaining.minY,
                        width: max(0, min(length, remaining.width - offset)),
                        height: max(0, min(thickness, remaining.height))
                    )
                }
                offset += length
                result.append(Placed(rect: rect, payload: entries[idx].payload))
            }

            if horizontal {
                remaining = CGRect(
                    x: remaining.minX + thickness,
                    y: remaining.minY,
                    width: max(0, remaining.width - thickness),
                    height: remaining.height
                )
            } else {
                remaining = CGRect(
                    x: remaining.minX,
                    y: remaining.minY + thickness,
                    width: remaining.width,
                    height: max(0, remaining.height - thickness)
                )
            }
            index = next
        }

        return result
    }

    private static func worstAspect(areas: [Double], sum: Double, side: Double) -> Double {
        guard !areas.isEmpty, sum > 0, side > 0 else { return .infinity }
        let side2 = side * side
        let sum2 = sum * sum
        let maxA = areas.max() ?? 1
        let minA = max(1e-6, areas.min() ?? 1)
        return max((side2 * maxA) / sum2, sum2 / (side2 * minA))
    }
}

// MARK: - 1. 嵌套拼盘积木图（SpaceSniffer / GrandPerspective 风格：大积木套小积木再套微积木）

struct BentoBlockInfo: Identifiable, Equatable {
    let id: String
    let node: DiskSpaceNode?
    let parentID: String?
    let parentTitle: String?
    let title: String
    let bytes: Int64
    let fractionOfRoot: Double
    let color: Color
    let isAggregateOthers: Bool

    static func == (lhs: BentoBlockInfo, rhs: BentoBlockInfo) -> Bool {
        lhs.id == rhs.id && lhs.bytes == rhs.bytes
    }
}

struct DiskTreemapView: View {
    let currentNode: DiskSpaceNode
    @Binding var hoveredNodeID: String?
    let onDrillInto: (DiskSpaceNode) -> Void
    let onReveal: (DiskSpaceNode) -> Void
    let onRequestTrash: (DiskSpaceNode) -> Void

    @State private var hoveredBlock: BentoBlockInfo?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let outerPadding: CGFloat = 3
                let layoutBounds = CGRect(
                    x: 0,
                    y: 0,
                    width: max(0, geo.size.width - outerPadding * 2),
                    height: max(0, geo.size.height - outerPadding * 2)
                )
                let placed = layoutLevel1(in: layoutBounds)
                ZStack(alignment: .topLeading) {
                    // 拼盘底托
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary.opacity(0.035))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        )

                    ForEach(placed, id: \.payload.id) { item in
                        let gap: CGFloat = 5
                        let w = max(2, item.rect.width - gap)
                        let h = max(2, item.rect.height - gap)
                        level1TrayBlock(item.payload, width: w, height: h)
                            .frame(width: w, height: h)
                            .offset(x: item.rect.minX + gap / 2, y: item.rect.minY + gap / 2)
                    }
                }
                .padding(outerPadding)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(currentNode.id)
            .transition(.opacity.combined(with: .scale(scale: 0.97)))

            // 底部实时预览条（含路径层级 + 大小 + 快捷动作）
            inspectorFooterBar
        }
        .onChange(of: currentNode.id) { _ in
            hoveredBlock = nil
        }
    }

    private var activeBlock: BentoBlockInfo? {
        if let hoveredBlock { return hoveredBlock }
        guard let hoveredNodeID else { return nil }
        guard let idx = currentNode.children.firstIndex(where: { $0.id == hoveredNodeID }) else { return nil }
        let match = currentNode.children[idx]
        let total = max(Int64(1), currentNode.bytes)
        return BentoBlockInfo(
            id: match.id,
            node: match,
            parentID: nil,
            parentTitle: nil,
            title: match.name,
            bytes: match.bytes,
            fractionOfRoot: Double(match.bytes) / Double(total),
            color: DiskSpacePalette.color(at: idx),
            isAggregateOthers: false
        )
    }

    private var inspectorFooterBar: some View {
        HStack(spacing: 8) {
            if let active = activeBlock {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(active.color)
                    .frame(width: 10, height: 10)

                HStack(spacing: 4) {
                    if let parentTitle = active.parentTitle {
                        Text(parentTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.tertiary)
                    }
                    Text(active.title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Text(DiskSpaceService.formatBytes(active.bytes))
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(active.isAggregateOthers ? Color.secondary : active.color)

                Text(active.fractionOfRoot >= 0.001 ? String(format: "(%.1f%%)", active.fractionOfRoot * 100) : "(<0.1%)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)

                Spacer(minLength: 6)

                if let node = active.node {
                    Text(node.isDirectory ? L("diskspace.bento.clickEnter") : L("diskspace.sunburst.clickReveal"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                Image(systemName: "square.grid.3x2.fill")
                    .font(.caption2)
                    .foregroundStyle(Color.appAccent)
                Text(L("diskspace.bento.hint"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .insetSurfaceBackground(
            RoundedRectangle(cornerRadius: 8, style: .continuous),
            legacyFill: Color.primary.opacity(0.04),
            glassFill: AnyShapeStyle(Color.primary.opacity(0.05))
        )
    }

    // MARK: 第一层大积木（拼盘格）

    @ViewBuilder
    private func level1TrayBlock(_ info: BentoBlockInfo, width: CGFloat, height: CGFloat) -> some View {
        let canRenderNested = (info.node?.isDirectory == true)
            && !(info.node?.children.filter { $0.bytes > 0 }.isEmpty ?? true)
            && width >= 104 && height >= 74

        if canRenderNested, let node = info.node {
            nestedFolderTray(info: info, node: node, width: width, height: height)
        } else {
            leafBlockView(info: info, width: width, height: height, cornerRadius: 10, isSubBlock: false)
        }
    }

    /// 大积木容器：顶部可点击标题栏 + 内部嵌套排布的第二层小积木拼盘！
    private func nestedFolderTray(
        info: BentoBlockInfo,
        node: DiskSpaceNode,
        width: CGFloat,
        height: CGFloat
    ) -> some View {
        let headerH: CGFloat = 24
        let isSelfHovered = hoveredNodeID == info.id || hoveredBlock?.id == info.id
        let isChildHovered = hoveredBlock?.parentID == info.id
        let highlighted = isSelfHovered || isChildHovered
        let innerW = max(2, width - 8)
        let innerH = max(2, height - headerH - 6)
        let subPlaced = layoutLevel2(parent: node, parentColor: info.color, in: CGRect(x: 0, y: 0, width: innerW, height: innerH))

        return VStack(spacing: 0) {
            // 大积木标题条：点击直接进入这个大积木看它的全屏拼盘！
            HStack(spacing: 5) {
                Image(nsImage: DiskSpaceIconCache.icon(for: node.url.path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 14, height: 14)

                Text(info.title)
                    .font(.system(size: 11, weight: .bold))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                Text(DiskSpaceService.formatBytes(info.bytes))
                    .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(highlighted ? info.color : .primary.opacity(0.88))

                if width >= 165 {
                    Text(String(format: "%.0f%%", info.fractionOfRoot * 100))
                        .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(highlighted ? info.color : .secondary)
            }
            .padding(.horizontal, 7)
            .frame(height: headerH)
            .background(info.color.opacity(highlighted ? 0.24 : 0.14))
            .contentShape(Rectangle())
            .onHover { hovering in
                if hovering {
                    hoveredBlock = info
                    hoveredNodeID = info.id
                } else if hoveredBlock?.id == info.id {
                    hoveredBlock = nil
                    hoveredNodeID = nil
                }
            }
            .onTapGesture {
                onDrillInto(node)
            }
            .contextMenu { blockContextMenu(for: node) }

            // 大积木内部嵌着的小积木拼盘！
            ZStack(alignment: .topLeading) {
                ForEach(subPlaced, id: \.payload.id) { sub in
                    let subGap: CGFloat = 3
                    let sw = max(2, sub.rect.width - subGap)
                    let sh = max(2, sub.rect.height - subGap)
                    level2SubBlock(
                        sub.payload,
                        parentNode: node,
                        width: sw,
                        height: sh
                    )
                    .frame(width: sw, height: sh)
                    .offset(x: sub.rect.minX + subGap / 2, y: sub.rect.minY + subGap / 2)
                }
            }
            .frame(width: innerW, height: innerH, alignment: .topLeading)
            .padding(.horizontal, 4)
            .padding(.top, 2)
            .padding(.bottom, 4)
        }
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(info.color.opacity(highlighted ? 0.12 : 0.06))
        )
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    info.color.opacity(highlighted ? 0.88 : 0.42),
                    lineWidth: highlighted ? 1.8 : 1.1
                )
        )
        .shadow(color: info.color.opacity(highlighted ? 0.22 : 0.04), radius: highlighted ? 8 : 2, y: 1)
        .animation(.easeOut(duration: 0.12), value: highlighted)
    }

    // MARK: 第二层小积木（大块内部再绘第三层微积木马赛克！）

    @ViewBuilder
    private func level2SubBlock(
        _ info: BentoBlockInfo,
        parentNode: DiskSpaceNode,
        width: CGFloat,
        height: CGFloat
    ) -> some View {
        let isHovered = hoveredBlock?.id == info.id
        let hasMicroMosaic = (info.node?.isDirectory == true)
            && !(info.node?.children.filter { $0.bytes > 0 }.isEmpty ?? true)
            && width >= 66 && height >= 46
        let showFull = width >= 72 && height >= 42
        let showTitleOnly = !showFull && width >= 44 && height >= 22

        ZStack(alignment: .topLeading) {
            // 立体枕状积木渐变（Cushion 质感）
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            info.color.opacity(isHovered ? 0.92 : 0.72),
                            info.color.opacity(isHovered ? 0.72 : 0.48)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            // 第三层微积木纹理（Canvas 高性能绘制，零开销呈现三层深度！）
            if hasMicroMosaic, let subNode = info.node {
                microMosaicLayer(for: subNode, tint: info.color, width: width, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .allowsHitTesting(false)
            }

            // 顶部微高光棱边（积木倒角反光）
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isHovered ? 0.85 : 0.36),
                            Color.black.opacity(0.18)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: isHovered ? 1.8 : 0.8
                )

            if showFull {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        if let node = info.node, width >= 94 {
                            Image(systemName: node.isDirectory ? "folder.fill" : "doc.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        Text(info.title)
                            .font(.system(size: width >= 115 ? 11 : 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .shadow(color: .black.opacity(0.42), radius: 1.5, y: 0.5)
                    }
                    Spacer(minLength: 0)
                    Text(DiskSpaceService.formatBytes(info.bytes))
                        .font(.system(size: width >= 115 ? 11 : 9.5, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.95))
                        .shadow(color: .black.opacity(0.45), radius: 1.5, y: 0.5)
                }
                .padding(5)
            } else if showTitleOnly {
                Text(info.title)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .shadow(color: .black.opacity(0.4), radius: 1, y: 0.5)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 3)
            }
        }
        .scaleEffect(isHovered ? 1.02 : 1.0)
        .zIndex(isHovered ? 5 : 1)
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onHover { hovering in
            if hovering {
                hoveredBlock = info
                hoveredNodeID = parentNode.id
            } else if hoveredBlock?.id == info.id {
                hoveredBlock = nil
                hoveredNodeID = nil
            }
        }
        .onTapGesture {
            if let node = info.node {
                if node.isDirectory {
                    onDrillInto(node)
                } else {
                    onReveal(node)
                }
            } else {
                // 点击「其余 N 项」进入父级大积木查看详情
                onDrillInto(parentNode)
            }
        }
        .contextMenu {
            if let node = info.node {
                blockContextMenu(for: node)
            } else {
                Button(L("diskspace.openFolder")) { onDrillInto(parentNode) }
            }
        }
        .help("\(parentNode.name) › \(info.title) · \(DiskSpaceService.formatBytes(info.bytes))")
    }

    /// 第三层微积木马赛克（纯 Canvas 渲染，在大块小积木里若隐若现地呈现下一层文件块分布）
    private func microMosaicLayer(for folder: DiskSpaceNode, tint: Color, width: CGFloat, height: CGFloat) -> some View {
        let topChildren = Array(folder.children.filter { $0.bytes > 0 }.prefix(8))
        return Canvas { context, size in
            let insetRect = CGRect(x: 4, y: 20, width: max(0, size.width - 8), height: max(0, size.height - 24))
            guard insetRect.width > 16, insetRect.height > 12, !topChildren.isEmpty else { return }
            let entries = topChildren.enumerated().map { idx, child in
                SquarifiedTreemapLayout.Entry(weight: child.bytes, payload: idx)
            }
            let rects = SquarifiedTreemapLayout.compute(entries: entries, in: insetRect)
            for item in rects {
                let r = item.rect.insetBy(dx: 1.2, dy: 1.2)
                guard r.width > 2, r.height > 2 else { continue }
                let path = Path(roundedRect: r, cornerRadius: 3)
                let shade = item.payload % 2 == 0 ? Color.black.opacity(0.14) : Color.white.opacity(0.11)
                context.fill(path, with: .color(shade))
                context.stroke(path, with: .color(Color.white.opacity(0.16)), lineWidth: 0.6)
            }
        }
    }

    /// 独立叶子块（没有嵌套子块的文件、较小目录或「其余 N 项」）
    @ViewBuilder
    private func leafBlockView(
        info: BentoBlockInfo,
        width: CGFloat,
        height: CGFloat,
        cornerRadius: CGFloat,
        isSubBlock: Bool
    ) -> some View {
        let isHovered = hoveredNodeID == info.id || hoveredBlock?.id == info.id
        let showFull = width >= 80 && height >= 48
        let showCompact = !showFull && width >= 46 && height >= 26

        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            info.color.opacity(isHovered ? 0.56 : 0.38),
                            info.color.opacity(isHovered ? 0.36 : 0.22)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            info.color.opacity(isHovered ? 0.95 : 0.45),
                            lineWidth: isHovered ? 2 : 1
                        )
                )

            if showFull {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        if let node = info.node {
                            Image(nsImage: DiskSpaceIconCache.icon(for: node.url.path))
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 16, height: 16)
                        } else {
                            Image(systemName: "ellipsis.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(info.title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(DiskSpaceService.formatBytes(info.bytes))
                            .font(.system(size: width >= 125 ? 13 : 11, weight: .bold, design: .rounded).monospacedDigit())
                        if width >= 110 {
                            Text(String(format: "%.1f%%", info.fractionOfRoot * 100))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(7)
            } else if showCompact {
                VStack(alignment: .leading, spacing: 1) {
                    Text(info.title)
                        .font(.system(size: 9.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(DiskSpaceService.formatBytes(info.bytes))
                        .font(.system(size: 8.5, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(4)
            }
        }
        .scaleEffect(isHovered ? 1.015 : 1.0)
        .zIndex(isHovered ? 4 : 0)
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .onHover { hovering in
            if hovering {
                hoveredBlock = info
                hoveredNodeID = info.isAggregateOthers ? nil : info.id
            } else if hoveredBlock?.id == info.id {
                hoveredBlock = nil
                hoveredNodeID = nil
            }
        }
        .onTapGesture {
            if let node = info.node {
                if node.isDirectory {
                    onDrillInto(node)
                } else {
                    onReveal(node)
                }
            }
        }
        .contextMenu {
            if let node = info.node {
                blockContextMenu(for: node)
            }
        }
        .help("\(info.title) · \(DiskSpaceService.formatBytes(info.bytes))")
    }

    @ViewBuilder
    private func blockContextMenu(for node: DiskSpaceNode) -> some View {
        let protected = DiskSpaceService.isProtectedFromTrash(url: node.url)
        if node.isDirectory {
            Button { onDrillInto(node) } label: {
                Label(L("diskspace.openFolder"), systemImage: "folder.fill")
            }
        }
        Button { onReveal(node) } label: {
            Label(L("diskspace.revealInFinder"), systemImage: "magnifyingglass.circle")
        }
        Button { copyToClipboard(node.url.path) } label: {
            Label(L("diskspace.context.copyPath"), systemImage: "doc.on.doc")
        }
        Divider()
        Button(role: .destructive) { onRequestTrash(node) } label: {
            Label(L("diskspace.moveToTrash"), systemImage: "trash")
        }
        .disabled(protected)
    }

    // MARK: 数据切分（Level 1 & Level 2）

    private func layoutLevel1(in bounds: CGRect) -> [SquarifiedTreemapLayout.Placed<BentoBlockInfo>] {
        let total = max(Int64(1), currentNode.bytes)
        let children = currentNode.children.filter { $0.bytes > 0 }
        guard !children.isEmpty else { return [] }

        var entries: [SquarifiedTreemapLayout.Entry<BentoBlockInfo>] = []
        var restBytes: Int64 = currentNode.omittedChildBytes
        var restCount = currentNode.omittedChildCount

        for (idx, child) in children.enumerated() {
            let ratio = Double(child.bytes) / Double(total)
            if entries.count < 11 && (ratio >= 0.012 || entries.count < 6) {
                entries.append(
                    SquarifiedTreemapLayout.Entry(
                        weight: child.bytes,
                        payload: BentoBlockInfo(
                            id: child.id,
                            node: child,
                            parentID: nil,
                            parentTitle: nil,
                            title: child.name,
                            bytes: child.bytes,
                            fractionOfRoot: ratio,
                            color: DiskSpacePalette.color(at: idx),
                            isAggregateOthers: false
                        )
                    )
                )
            } else {
                restBytes += child.bytes
                restCount += 1
            }
        }

        if restBytes > 0 && restCount > 0 {
            entries.append(
                SquarifiedTreemapLayout.Entry(
                    weight: restBytes,
                    payload: BentoBlockInfo(
                        id: "__bento_others__",
                        node: nil,
                        parentID: nil,
                        parentTitle: nil,
                        title: L("diskspace.chart.others", restCount),
                        bytes: restBytes,
                        fractionOfRoot: Double(restBytes) / Double(total),
                        color: DiskSpacePalette.others,
                        isAggregateOthers: true
                    )
                )
            )
        }

        return SquarifiedTreemapLayout.compute(entries: entries, in: bounds)
    }

    private func layoutLevel2(
        parent: DiskSpaceNode,
        parentColor: Color,
        in bounds: CGRect
    ) -> [SquarifiedTreemapLayout.Placed<BentoBlockInfo>] {
        let rootTotal = max(Int64(1), currentNode.bytes)
        let parentTotal = max(Int64(1), parent.bytes)
        let children = parent.children.filter { $0.bytes > 0 }
        guard !children.isEmpty else { return [] }

        var entries: [SquarifiedTreemapLayout.Entry<BentoBlockInfo>] = []
        var restBytes: Int64 = parent.omittedChildBytes
        var restCount = parent.omittedChildCount

        for (idx, child) in children.enumerated() {
            let ratioInParent = Double(child.bytes) / Double(parentTotal)
            if entries.count < 9 && (ratioInParent >= 0.025 || entries.count < 4) {
                entries.append(
                    SquarifiedTreemapLayout.Entry(
                        weight: child.bytes,
                        payload: BentoBlockInfo(
                            id: child.id,
                            node: child,
                            parentID: parent.id,
                            parentTitle: parent.name,
                            title: child.name,
                            bytes: child.bytes,
                            fractionOfRoot: Double(child.bytes) / Double(rootTotal),
                            color: DiskSpacePalette.subBlockColor(
                                parentBase: parentColor,
                                subIndex: idx,
                                isFile: !child.isDirectory
                            ),
                            isAggregateOthers: false
                        )
                    )
                )
            } else {
                restBytes += child.bytes
                restCount += 1
            }
        }

        if restBytes > 0 && restCount > 0 {
            entries.append(
                SquarifiedTreemapLayout.Entry(
                    weight: restBytes,
                    payload: BentoBlockInfo(
                        id: "__sub_others_\(parent.id)",
                        node: nil,
                        parentID: parent.id,
                        parentTitle: parent.name,
                        title: L("diskspace.chart.others", restCount),
                        bytes: restBytes,
                        fractionOfRoot: Double(restBytes) / Double(rootTotal),
                        color: parentColor.opacity(0.32),
                        isAggregateOthers: true
                    )
                )
            )
        }

        return SquarifiedTreemapLayout.compute(entries: entries, in: bounds)
    }
}

// MARK: - 2. 趣味空间气泡宇宙（CleanMyMac Space Lens 风格：大泡嵌套小泡）

struct DiskBubbleItem: Identifiable {
    let id: String
    let node: DiskSpaceNode?
    let title: String
    let bytes: Int64
    let fraction: Double
    let color: Color
    let center: CGPoint
    let radius: CGFloat
    let isAggregateOthers: Bool
}

struct DiskBubbleMapView: View {
    let currentNode: DiskSpaceNode
    @Binding var hoveredNodeID: String?
    let onDrillInto: (DiskSpaceNode) -> Void
    let onReveal: (DiskSpaceNode) -> Void
    let onRequestTrash: (DiskSpaceNode) -> Void

    @State private var localHoveredBubble: DiskBubbleItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let bubbles = packBubbles(in: geo.size)
                ZStack {
                    ForEach(bubbles) { bubble in
                        bubbleView(bubble)
                            .position(bubble.center)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(currentNode.id)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))

            HStack(spacing: 8) {
                if let active = activeBubble {
                    Circle().fill(active.color).frame(width: 8, height: 8)
                    Text(active.title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(DiskSpaceService.formatBytes(active.bytes))
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(active.isAggregateOthers ? Color.secondary : active.color)
                    Text(active.fraction >= 0.001 ? String(format: "(%.1f%%)", active.fraction * 100) : "(<0.1%)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let node = active.node {
                        Text(node.isDirectory ? L("diskspace.sunburst.clickEnter") : L("diskspace.sunburst.clickReveal"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Image(systemName: "bubbles.and.sparkles.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.appAccent)
                    Text(L("diskspace.bubbles.hint"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .insetSurfaceBackground(
                RoundedRectangle(cornerRadius: 8, style: .continuous),
                legacyFill: Color.primary.opacity(0.04),
                glassFill: AnyShapeStyle(Color.primary.opacity(0.05))
            )
        }
        .onChange(of: currentNode.id) { _ in
            localHoveredBubble = nil
        }
    }

    private var activeBubble: DiskBubbleItem? {
        if let localHoveredBubble { return localHoveredBubble }
        guard let hoveredNodeID else { return nil }
        guard let match = currentNode.children.first(where: { $0.id == hoveredNodeID }) else { return nil }
        let idx = currentNode.children.firstIndex(where: { $0.id == hoveredNodeID }) ?? 0
        let total = max(Int64(1), currentNode.bytes)
        return DiskBubbleItem(
            id: match.id,
            node: match,
            title: match.name,
            bytes: match.bytes,
            fraction: Double(match.bytes) / Double(total),
            color: DiskSpacePalette.color(at: idx),
            center: .zero,
            radius: 0,
            isAggregateOthers: false
        )
    }

    @ViewBuilder
    private func bubbleView(_ bubble: DiskBubbleItem) -> some View {
        let diameter = max(18, bubble.radius * 2)
        let isHovered = hoveredNodeID == bubble.id || localHoveredBubble?.id == bubble.id
        let isDimmed = hoveredNodeID != nil && !isHovered

        ZStack {
            // 玻璃球主体
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            bubble.color.opacity(isHovered ? 0.58 : 0.44),
                            bubble.color.opacity(isHovered ? 0.30 : 0.18)
                        ],
                        center: .topLeading,
                        startRadius: 2,
                        endRadius: max(12, bubble.radius * 1.45)
                    )
                )

            // CleanMyMac Space Lens 风格：大文件夹气泡底部若隐若现的内部子泡
            if diameter >= 110, let node = bubble.node, node.isDirectory {
                nestedMiniBubbles(for: node, diameter: diameter, tint: bubble.color)
                    .clipShape(Circle())
                    .allowsHitTesting(false)
            }

            // 玻璃球高光弧 + 外圈描边
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isHovered ? 0.78 : 0.42),
                            bubble.color.opacity(isHovered ? 0.95 : 0.48)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: isHovered ? 2.4 : 1.3
                )
                .shadow(color: bubble.color.opacity(isHovered ? 0.38 : 0.12), radius: isHovered ? 12 : 4, y: 2)

            if diameter >= 94 {
                VStack(spacing: 3) {
                    if let node = bubble.node {
                        Image(nsImage: DiskSpaceIconCache.icon(for: node.url.path))
                            .resizable()
                            .interpolation(.high)
                            .frame(width: diameter >= 138 ? 28 : 20, height: diameter >= 138 ? 28 : 20)
                    } else {
                        Image(systemName: "ellipsis.circle.fill")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Text(bubble.title)
                        .font(.system(size: diameter >= 138 ? 13 : 11, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 10)
                    Text(DiskSpaceService.formatBytes(bubble.bytes))
                        .font(.system(size: diameter >= 138 ? 14 : 11, weight: .bold, design: .rounded).monospacedDigit())
                    if diameter >= 122 {
                        Text(String(format: "%.1f%%", bubble.fraction * 100))
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            } else if diameter >= 54 {
                VStack(spacing: 1) {
                    Text(bubble.title)
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, 6)
                    Text(DiskSpaceService.formatBytes(bubble.bytes))
                        .font(.system(size: 9, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            } else if diameter >= 28, let node = bubble.node {
                Image(nsImage: DiskSpaceIconCache.icon(for: node.url.path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: min(18, diameter * 0.52), height: min(18, diameter * 0.52))
            }
        }
        .frame(width: diameter, height: diameter)
        .opacity(isDimmed ? 0.58 : 1.0)
        .scaleEffect(isHovered ? 1.055 : 1.0)
        .zIndex(isHovered ? 10 : 1)
        .animation(.spring(response: 0.24, dampingFraction: 0.78), value: isHovered)
        .contentShape(Circle())
        .onHover { hovering in
            if hovering {
                localHoveredBubble = bubble
                hoveredNodeID = bubble.isAggregateOthers ? nil : bubble.id
            } else if localHoveredBubble?.id == bubble.id {
                localHoveredBubble = nil
                hoveredNodeID = nil
            }
        }
        .onTapGesture {
            if let node = bubble.node {
                if node.isDirectory {
                    onDrillInto(node)
                } else {
                    onReveal(node)
                }
            }
        }
        .contextMenu {
            if let node = bubble.node {
                let protected = DiskSpaceService.isProtectedFromTrash(url: node.url)
                if node.isDirectory {
                    Button { onDrillInto(node) } label: {
                        Label(L("diskspace.openFolder"), systemImage: "folder.fill")
                    }
                }
                Button { onReveal(node) } label: {
                    Label(L("diskspace.revealInFinder"), systemImage: "magnifyingglass.circle")
                }
                Button { copyToClipboard(node.url.path) } label: {
                    Label(L("diskspace.context.copyPath"), systemImage: "doc.on.doc")
                }
                Divider()
                Button(role: .destructive) { onRequestTrash(node) } label: {
                    Label(L("diskspace.moveToTrash"), systemImage: "trash")
                }
                .disabled(protected)
            }
        }
        .help("\(bubble.title) · \(DiskSpaceService.formatBytes(bubble.bytes))")
    }

    private func nestedMiniBubbles(for folder: DiskSpaceNode, diameter: CGFloat, tint: Color) -> some View {
        let top = Array(folder.children.filter { $0.bytes > 0 }.prefix(4))
        let total = Double(max(Int64(1), folder.bytes))
        return Canvas { context, size in
            guard !top.isEmpty else { return }
            let anchors: [(CGFloat, CGFloat)] = [
                (0.28, 0.74), (0.68, 0.76), (0.50, 0.86), (0.80, 0.48)
            ]
            for (idx, child) in top.enumerated() {
                let frac = min(0.55, max(0.08, Double(child.bytes) / total))
                let r = diameter * CGFloat(0.10 + sqrt(frac) * 0.16)
                let anchor = anchors[idx % anchors.count]
                let rect = CGRect(
                    x: size.width * anchor.0 - r,
                    y: size.height * anchor.1 - r,
                    width: r * 2,
                    height: r * 2
                )
                let circle = Path(ellipseIn: rect)
                context.fill(circle, with: .color(Color.white.opacity(0.09)))
                context.stroke(circle, with: .color(Color.white.opacity(0.18)), lineWidth: 0.8)
            }
        }
    }

    private struct RawBubble {
        let id: String
        let node: DiskSpaceNode?
        let title: String
        let bytes: Int64
        let fraction: Double
        let color: Color
        let isAggregateOthers: Bool
        let unitRadius: Double
    }

    private func packBubbles(in size: CGSize) -> [DiskBubbleItem] {
        guard size.width > 40, size.height > 40 else { return [] }
        let total = max(Int64(1), currentNode.bytes)
        let children = currentNode.children.filter { $0.bytes > 0 }
        guard !children.isEmpty else { return [] }

        var raw: [RawBubble] = []
        var restBytes: Int64 = currentNode.omittedChildBytes
        var restCount = currentNode.omittedChildCount

        for (idx, child) in children.enumerated() {
            let ratio = Double(child.bytes) / Double(total)
            if raw.count < 11 && (ratio >= 0.01 || raw.count < 6) {
                raw.append(
                    RawBubble(
                        id: child.id,
                        node: child,
                        title: child.name,
                        bytes: child.bytes,
                        fraction: ratio,
                        color: DiskSpacePalette.color(at: idx),
                        isAggregateOthers: false,
                        unitRadius: max(0.11, sqrt(ratio))
                    )
                )
            } else {
                restBytes += child.bytes
                restCount += 1
            }
        }

        if restBytes > 0 && restCount > 0 {
            let ratio = Double(restBytes) / Double(total)
            raw.append(
                RawBubble(
                    id: "__bubble_others__",
                    node: nil,
                    title: L("diskspace.chart.others", restCount),
                    bytes: restBytes,
                    fraction: ratio,
                    color: DiskSpacePalette.others,
                    isAggregateOthers: true,
                    unitRadius: max(0.10, sqrt(ratio))
                )
            )
        }

        let pad = 0.032
        var placed: [(x: Double, y: Double, r: Double)] = []
        placed.reserveCapacity(raw.count)

        for (i, item) in raw.enumerated() {
            let r = item.unitRadius
            if i == 0 {
                placed.append((0, 0, r))
                continue
            }
            if i == 1 {
                let d = placed[0].r + r + pad
                placed.append((d * cos(-0.42), d * sin(-0.42), r))
                continue
            }

            var bestPos: (x: Double, y: Double)? = nil
            var bestDist = Double.infinity

            for a in 0..<placed.count {
                for b in (a + 1)..<placed.count {
                    let c1 = placed[a]
                    let c2 = placed[b]
                    let r1 = c1.r + r + pad
                    let r2 = c2.r + r + pad
                    for pt in circleIntersections(x1: c1.x, y1: c1.y, r1: r1, x2: c2.x, y2: c2.y, r2: r2) {
                        if !overlapsAny(x: pt.x, y: pt.y, r: r, pad: pad * 0.85, placed: placed) {
                            let dist = hypot(pt.x, pt.y)
                            if dist < bestDist {
                                bestDist = dist
                                bestPos = pt
                            }
                        }
                    }
                }
            }

            if bestPos == nil {
                for base in placed {
                    let dist = base.r + r + pad
                    for step in 0..<24 {
                        let ang = Double(step) * (.pi * 2.0 / 24.0)
                        let cx = base.x + dist * cos(ang)
                        let cy = base.y + dist * sin(ang)
                        if !overlapsAny(x: cx, y: cy, r: r, pad: pad * 0.85, placed: placed) {
                            let d0 = hypot(cx, cy)
                            if d0 < bestDist {
                                bestDist = d0
                                bestPos = (cx, cy)
                            }
                        }
                    }
                }
            }

            let chosen = bestPos ?? (Double(i) * 0.25, 0)
            placed.append((chosen.x, chosen.y, r))
        }

        var minX = Double.infinity, maxX = -Double.infinity
        var minY = Double.infinity, maxY = -Double.infinity
        for c in placed {
            minX = min(minX, c.x - c.r)
            maxX = max(maxX, c.x + c.r)
            minY = min(minY, c.y - c.r)
            maxY = max(maxY, c.y + c.r)
        }
        let bbW = max(0.01, maxX - minX)
        let bbH = max(0.01, maxY - minY)
        let scale = min(Double(size.width) * 0.92 / bbW, Double(size.height) * 0.92 / bbH)
        let midX = (minX + maxX) / 2.0
        let midY = (minY + maxY) / 2.0
        let canvasCenterX = Double(size.width) / 2.0
        let canvasCenterY = Double(size.height) / 2.0

        return zip(raw, placed).map { item, c in
            DiskBubbleItem(
                id: item.id,
                node: item.node,
                title: item.title,
                bytes: item.bytes,
                fraction: item.fraction,
                color: item.color,
                center: CGPoint(
                    x: canvasCenterX + (c.x - midX) * scale,
                    y: canvasCenterY + (c.y - midY) * scale
                ),
                radius: CGFloat(c.r * scale),
                isAggregateOthers: item.isAggregateOthers
            )
        }
    }

    private func circleIntersections(
        x1: Double, y1: Double, r1: Double,
        x2: Double, y2: Double, r2: Double
    ) -> [(x: Double, y: Double)] {
        let dx = x2 - x1
        let dy = y2 - y1
        let d = hypot(dx, dy)
        guard d > 1e-6, d <= r1 + r2 + 1e-6, d >= abs(r1 - r2) - 1e-6 else { return [] }
        let a = (r1 * r1 - r2 * r2 + d * d) / (2 * d)
        let h2 = max(0, r1 * r1 - a * a)
        let h = sqrt(h2)
        let xm = x1 + a * dx / d
        let ym = y1 + a * dy / d
        let rx = -dy * (h / d)
        let ry = dx * (h / d)
        return [(xm + rx, ym + ry), (xm - rx, ym - ry)]
    }

    private func overlapsAny(
        x: Double, y: Double, r: Double, pad: Double,
        placed: [(x: Double, y: Double, r: Double)]
    ) -> Bool {
        for c in placed {
            if hypot(x - c.x, y - c.y) < (r + c.r + pad) {
                return true
            }
        }
        return false
    }
}

// MARK: - 3. 交互式星盘透视图（DaisyDisk 风格 Sunburst）

struct DiskSunburstSlice: Identifiable, Equatable {
    let id: String
    let node: DiskSpaceNode?
    let title: String
    let bytes: Int64
    let fraction: Double
    let startAngle: Double
    let endAngle: Double
    let color: Color
    let depth: Int
    let isAggregateOthers: Bool

    var midAngle: Double { (startAngle + endAngle) / 2 }
    var span: Double { endAngle - startAngle }

    static func == (lhs: DiskSunburstSlice, rhs: DiskSunburstSlice) -> Bool {
        lhs.id == rhs.id && lhs.bytes == rhs.bytes && lhs.startAngle == rhs.startAngle && lhs.endAngle == rhs.endAngle
    }
}

struct DiskSunburstView: View {
    let currentNode: DiskSpaceNode
    let canGoUp: Bool
    @Binding var hoveredNodeID: String?
    let onDrillInto: (DiskSpaceNode) -> Void
    let onGoUp: () -> Void
    let onReveal: (DiskSpaceNode) -> Void

    @State private var isHoveringCenter = false
    @State private var localHoveredSlice: DiskSunburstSlice?
    @SwiftUI.Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var slices: (inner: [DiskSunburstSlice], outer: [DiskSunburstSlice]) {
        buildSlices()
    }

    private var activeSlice: DiskSunburstSlice? {
        if let localHoveredSlice { return localHoveredSlice }
        guard let hoveredNodeID else { return nil }
        let all = slices
        return all.inner.first(where: { $0.id == hoveredNodeID })
            ?? all.outer.first(where: { $0.id == hoveredNodeID })
    }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let maxR = max(70, min(225, side / 2 - 14))
            let innerR = maxR * 0.40
            let midR = maxR * 0.74
            let outerR = maxR * 0.94
            let built = slices
            let activeID = activeSlice?.id

            ZStack {
                Canvas { context, _ in
                    let trackPath = annularArcPath(
                        center: center,
                        innerRadius: innerR,
                        outerRadius: midR,
                        startDeg: 0,
                        endDeg: 359.999
                    )
                    context.fill(trackPath, with: .color(Color.primary.opacity(0.05)))

                    for slice in built.inner {
                        let isHighlighted = activeID == slice.id
                        let isDimmed = activeID != nil && !isHighlighted
                        let gap = slice.span > 4 ? 1.2 : 0.35
                        let rOut = isHighlighted ? midR + 6 : midR
                        let path = annularArcPath(
                            center: center,
                            innerRadius: innerR + 1.5,
                            outerRadius: rOut,
                            startDeg: slice.startAngle + gap / 2,
                            endDeg: max(slice.startAngle + gap / 2 + 0.3, slice.endAngle - gap / 2)
                        )
                        let opacity = isDimmed ? 0.52 : (isHighlighted ? 1.0 : 0.90)
                        context.fill(path, with: .color(slice.color.opacity(opacity)))

                        if isHighlighted {
                            context.stroke(
                                path,
                                with: .color(Color.white.opacity(0.9)),
                                style: StrokeStyle(lineWidth: 2, lineJoin: .round)
                            )
                        }
                    }

                    for slice in built.outer {
                        let isHighlighted = activeID == slice.id
                        let isDimmed = activeID != nil && !isHighlighted
                        let gap = slice.span > 3 ? 0.9 : 0.25
                        let rOut = isHighlighted ? outerR + 5 : outerR
                        let path = annularArcPath(
                            center: center,
                            innerRadius: midR + 4,
                            outerRadius: rOut,
                            startDeg: slice.startAngle + gap / 2,
                            endDeg: max(slice.startAngle + gap / 2 + 0.25, slice.endAngle - gap / 2)
                        )
                        let opacity = isDimmed ? 0.32 : (isHighlighted ? 0.95 : 0.58)
                        context.fill(path, with: .color(slice.color.opacity(opacity)))

                        if isHighlighted {
                            context.stroke(
                                path,
                                with: .color(Color.white.opacity(0.85)),
                                style: StrokeStyle(lineWidth: 1.5, lineJoin: .round)
                            )
                        }
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover(coordinateSpace: .local) { phase in
                    switch phase {
                    case .active(let pt):
                        updateHover(at: pt, center: center, innerR: innerR, midR: midR, outerR: outerR, built: built)
                    case .ended:
                        isHoveringCenter = false
                        localHoveredSlice = nil
                        hoveredNodeID = nil
                    }
                }
                .gesture(
                    SpatialTapGesture(coordinateSpace: .local)
                        .onEnded { value in
                            handleTap(at: value.location, center: center, innerR: innerR, midR: midR, outerR: outerR, built: built)
                        }
                )

                ForEach(built.inner.filter { $0.span >= 28 && !$0.isAggregateOthers }) { slice in
                    let rad = (slice.midAngle - 90.0) * .pi / 180.0
                    let labelR = (innerR + midR) * 0.51
                    let x = center.x + cos(rad) * labelR
                    let y = center.y + sin(rad) * labelR
                    VStack(spacing: 1) {
                        Text(slice.title)
                            .font(.system(size: 11, weight: .bold))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: 74)
                        Text(String(format: "%.0f%%", slice.fraction * 100))
                            .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                            .opacity(0.92)
                    }
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                    .position(x: x, y: y)
                    .allowsHitTesting(false)
                }

                centerHub(diameter: Self.centerHubDiameter(for: innerR))
                    .position(center)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(currentNode.id)
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
        .onChange(of: currentNode.id) { _ in
            localHoveredSlice = nil
            isHoveringCenter = false
        }
    }

    private static func centerHubDiameter(for innerR: CGFloat) -> CGFloat {
        max(108, min(176, innerR * 1.88))
    }

    @ViewBuilder
    private func centerHub(diameter: CGFloat) -> some View {
        let size = max(108, min(176, diameter))
        ZStack {
            Circle()
                .fill(reduceTransparency ? AnyShapeStyle(Color(nsColor: .controlBackgroundColor)) : AnyShapeStyle(.ultraThinMaterial))
                .overlay(
                    Circle()
                        .strokeBorder(
                            isHoveringCenter && canGoUp
                                ? Color.appAccent.opacity(0.75)
                                : Color.primary.opacity(0.12),
                            lineWidth: isHoveringCenter && canGoUp ? 2 : 1
                        )
                )
                .shadow(color: .black.opacity(0.14), radius: 12, y: 3)

            VStack(spacing: 3) {
                if let slice = activeSlice {
                    if let node = slice.node {
                        Image(nsImage: DiskSpaceIconCache.icon(for: node.url.path))
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 26, height: 26)
                    } else {
                        Image(systemName: "ellipsis.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }

                    Text(slice.title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 12)

                    Text(DiskSpaceService.formatBytes(slice.bytes))
                        .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(slice.isAggregateOthers ? .primary : slice.color)

                    Text(formatPercent(slice.fraction))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)

                    if let node = slice.node {
                        Text(node.isDirectory ? L("diskspace.sunburst.clickEnter") : L("diskspace.sunburst.clickReveal"))
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                } else if isHoveringCenter && canGoUp {
                    Image(systemName: "arrow.uturn.up.circle.fill")
                        .font(.title)
                        .foregroundStyle(Color.appAccent)
                    Text(L("diskspace.up"))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Color.appAccent)
                } else {
                    Image(nsImage: DiskSpaceIconCache.icon(for: currentNode.url.path))
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 26, height: 26)
                    Text(currentNode.name)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 12)
                    Text(DiskSpaceService.formatBytes(currentNode.bytes))
                        .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                    Text(L("diskspace.itemCount", currentNode.fileCount))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if canGoUp {
                        HStack(spacing: 2) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 8, weight: .bold))
                            Text(L("diskspace.sunburst.tapUp"))
                                .font(.system(size: 9))
                        }
                        .foregroundStyle(Color.appAccent)
                        .padding(.top, 1)
                    }
                }
            }
            .padding(8)
        }
        .frame(width: size, height: size)
        .scaleEffect(isHoveringCenter && canGoUp ? 1.04 : 1.0)
        .animation(.easeOut(duration: 0.14), value: isHoveringCenter)
    }

    private func buildSlices() -> (inner: [DiskSunburstSlice], outer: [DiskSunburstSlice]) {
        let total = max(Int64(1), currentNode.bytes)
        let children = currentNode.children.filter { $0.bytes > 0 }
        guard !children.isEmpty else { return ([], []) }

        var inner: [DiskSunburstSlice] = []
        var outer: [DiskSunburstSlice] = []

        var majorNodes: [(node: DiskSpaceNode, color: Color)] = []
        var minorBytes: Int64 = currentNode.omittedChildBytes
        var minorCount = currentNode.omittedChildCount

        for (idx, child) in children.enumerated() {
            let ratio = Double(child.bytes) / Double(total)
            if majorNodes.count < 11 && ratio >= 0.012 {
                majorNodes.append((child, DiskSpacePalette.color(at: idx)))
            } else {
                minorBytes += child.bytes
                minorCount += 1
            }
        }

        if majorNodes.isEmpty {
            minorBytes = currentNode.omittedChildBytes
            minorCount = currentNode.omittedChildCount
            for (idx, child) in children.enumerated() {
                if idx < 8 {
                    majorNodes.append((child, DiskSpacePalette.color(at: idx)))
                } else {
                    minorBytes += child.bytes
                    minorCount += 1
                }
            }
        }

        let effectiveTotal = max(
            Int64(1),
            majorNodes.reduce(Int64(0)) { $0 + $1.node.bytes } + max(Int64(0), minorBytes)
        )

        var cursor: Double = 0
        for item in majorNodes {
            let fraction = Double(item.node.bytes) / Double(effectiveTotal)
            let sweep = fraction * 360.0
            let start = cursor
            let end = cursor + sweep
            cursor = end

            inner.append(
                DiskSunburstSlice(
                    id: item.node.id,
                    node: item.node,
                    title: item.node.name,
                    bytes: item.node.bytes,
                    fraction: Double(item.node.bytes) / Double(total),
                    startAngle: start,
                    endAngle: end,
                    color: item.color,
                    depth: 1,
                    isAggregateOthers: false
                )
            )

            if item.node.isDirectory && sweep >= 14 && item.node.bytes > 0 {
                let grandChildren = item.node.children.filter { $0.bytes > 0 }.prefix(6)
                var subCursor = start
                let parentBytes = max(Int64(1), item.node.bytes)
                for (subIdx, gc) in grandChildren.enumerated() {
                    let subFrac = Double(gc.bytes) / Double(parentBytes)
                    let subSweep = subFrac * sweep
                    guard subSweep >= 2.2 else { continue }
                    let subEnd = min(end, subCursor + subSweep)
                    let shadeOpacity = max(0.55, 1.0 - Double(subIdx) * 0.08)
                    outer.append(
                        DiskSunburstSlice(
                            id: gc.id,
                            node: gc,
                            title: gc.name,
                            bytes: gc.bytes,
                            fraction: Double(gc.bytes) / Double(total),
                            startAngle: subCursor,
                            endAngle: subEnd,
                            color: item.color.opacity(shadeOpacity),
                            depth: 2,
                            isAggregateOthers: false
                        )
                    )
                    subCursor = subEnd
                }
            }
        }

        if minorBytes > 0 && minorCount > 0 && cursor < 359.5 {
            let sweep = max(1.0, 360.0 - cursor)
            inner.append(
                DiskSunburstSlice(
                    id: "__others__",
                    node: nil,
                    title: L("diskspace.chart.others", minorCount),
                    bytes: minorBytes,
                    fraction: Double(minorBytes) / Double(total),
                    startAngle: cursor,
                    endAngle: min(360.0, cursor + sweep),
                    color: DiskSpacePalette.others,
                    depth: 1,
                    isAggregateOthers: true
                )
            )
        }

        return (inner, outer)
    }

    private func hitTest(
        at pt: CGPoint,
        center: CGPoint,
        innerR: CGFloat,
        midR: CGFloat,
        outerR: CGFloat,
        built: (inner: [DiskSunburstSlice], outer: [DiskSunburstSlice])
    ) -> (center: Bool, slice: DiskSunburstSlice?) {
        let dx = pt.x - center.x
        let dy = pt.y - center.y
        let r = hypot(dx, dy)
        let centerRadius = max(innerR, Self.centerHubDiameter(for: innerR) / 2)
        if r < centerRadius { return (true, nil) }
        var deg = atan2(dy, dx) * 180.0 / .pi + 90.0
        if deg < 0 { deg += 360.0 }

        if r < midR + 4 {
            return (false, built.inner.first { deg >= $0.startAngle && deg <= $0.endAngle })
        }
        if r <= outerR + 5 {
            return (false, built.outer.first { deg >= $0.startAngle && deg <= $0.endAngle })
        }
        return (false, nil)
    }

    private func updateHover(
        at pt: CGPoint,
        center: CGPoint,
        innerR: CGFloat,
        midR: CGFloat,
        outerR: CGFloat,
        built: (inner: [DiskSunburstSlice], outer: [DiskSunburstSlice])
    ) {
        let hit = hitTest(at: pt, center: center, innerR: innerR, midR: midR, outerR: outerR, built: built)
        isHoveringCenter = hit.center
        localHoveredSlice = hit.slice
        hoveredNodeID = hit.slice?.isAggregateOthers == false ? hit.slice?.id : nil
    }

    private func handleTap(
        at pt: CGPoint,
        center: CGPoint,
        innerR: CGFloat,
        midR: CGFloat,
        outerR: CGFloat,
        built: (inner: [DiskSunburstSlice], outer: [DiskSunburstSlice])
    ) {
        let hit = hitTest(at: pt, center: center, innerR: innerR, midR: midR, outerR: outerR, built: built)
        if hit.center {
            if canGoUp { onGoUp() }
            return
        }
        if let node = hit.slice?.node {
            if node.isDirectory {
                onDrillInto(node)
            } else {
                onReveal(node)
            }
        }
    }

    private func annularArcPath(
        center: CGPoint,
        innerRadius: CGFloat,
        outerRadius: CGFloat,
        startDeg: Double,
        endDeg: Double
    ) -> Path {
        let start = Angle(degrees: startDeg - 90)
        let end = Angle(degrees: endDeg - 90)
        var path = Path()
        path.addArc(center: center, radius: outerRadius, startAngle: start, endAngle: end, clockwise: false)
        path.addArc(center: center, radius: innerRadius, startAngle: end, endAngle: start, clockwise: true)
        path.closeSubpath()
        return path
    }

    private func formatPercent(_ fraction: Double) -> String {
        fraction >= 0.001 ? String(format: "%.1f%%", fraction * 100) : "<0.1%"
    }
}

// MARK: - 扫描中雷达卡片

struct DiskScanningRadarCard: View {
    let progress: DiskSpaceScanProgress
    let onCancel: () -> Void

    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Card(padding: 20) {
            HStack(spacing: 18) {
                radarGlyph
                    .frame(width: 64, height: 64)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(L("diskspace.scanning.title"))
                            .font(.headline)
                        Spacer()
                        Button(role: .cancel, action: onCancel) {
                            Label(L("common.cancel"), systemImage: "xmark")
                        }
                        .softActionButtonStyle(.secondary)
                    }

                    HStack(spacing: 16) {
                        Label {
                            Text("\(progress.scannedFiles)")
                                .font(.title3.bold().monospacedDigit())
                        } icon: {
                            Image(systemName: "doc.on.doc.fill")
                                .foregroundStyle(Color.appAccent)
                        }

                        Label {
                            Text(DiskSpaceService.formatBytes(progress.scannedBytes))
                                .font(.title3.bold().monospacedDigit())
                        } icon: {
                            Image(systemName: "internaldrive.fill")
                                .foregroundStyle(.orange)
                        }
                    }

                    Text(progress.currentPath)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
    }

    @ViewBuilder
    private var radarGlyph: some View {
        if reduceMotion {
            ZStack {
                Circle().stroke(Color.appAccent.opacity(0.25), lineWidth: 2)
                Circle().stroke(Color.appAccent.opacity(0.4), lineWidth: 2).padding(10)
                Image(systemName: "scope")
                    .font(.title3)
                    .foregroundStyle(Color.appAccent)
            }
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                let angle = (t * 140).truncatingRemainder(dividingBy: 360)
                let pulse = (t.truncatingRemainder(dividingBy: 1.6)) / 1.6

                ZStack {
                    Circle()
                        .stroke(Color.appAccent.opacity(0.16), lineWidth: 1.5)
                    Circle()
                        .stroke(Color.appAccent.opacity(0.24), lineWidth: 1.5)
                        .padding(10)
                    Circle()
                        .stroke(Color.appAccent.opacity(max(0, 0.55 * (1 - pulse))), lineWidth: 2)
                        .scaleEffect(0.35 + pulse * 0.65)
                    Circle()
                        .trim(from: 0, to: 0.25)
                        .stroke(
                            AngularGradient(
                                colors: [Color.appAccent.opacity(0.0), Color.appAccent],
                                center: .center
                            ),
                            style: StrokeStyle(lineWidth: 5, lineCap: .round)
                        )
                        .padding(4)
                        .rotationEffect(.degrees(angle))
                    Image(systemName: "internaldrive.fill")
                        .font(.callout)
                        .foregroundStyle(Color.appAccent)
                }
            }
        }
    }
}
