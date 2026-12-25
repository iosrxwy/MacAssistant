import SwiftUI
import AppKit
import MacAssistantKit

extension SidebarSection {
    var title: String {
        switch self {
        case .system: return L("root.section.system")
        case .apps: return L("root.section.apps")
        case .daily: return L("root.section.daily")
        case .developer: return L("root.section.developer")
        case .support: return L("root.section.support")
        }
    }
}

enum SidebarIconStyle {
    static func tint(
        for item: SidebarItem,
        appearance: IconAppearance,
        colorSeed: Int
    ) -> Color {
        if let rgb = appearance.rgb {
            return Color(red: rgb.0, green: rgb.1, blue: rgb.2)
        }
        if appearance == .color {
            let rgb = SidebarIconShuffle.rgb(for: item, seed: colorSeed)
            return Color(red: rgb.0, green: rgb.1, blue: rgb.2)
        }
        return Color.primary
    }
}

/// 侧栏收起（含全屏隐藏侧栏）时贴在内容区左缘的极简灰条导航轨道。
/// 静止时以细灰条标示全部功能分区和当前所在位置；悬停时按 Codex 会话进度条样式波浪展开并浮出分区胶囊，点击即可切换。
struct CollapsedNavigationRail: View {
    let selectedItem: SidebarItem
    let iconAppearance: IconAppearance
    let iconColorSeed: Int
    var onHoverItemChange: ((SidebarItem?) -> Void)? = nil
    let onSelect: (SidebarItem) -> Void

    @SwiftUI.Environment(\.colorScheme) private var colorScheme
    @SwiftUI.Environment(\.sceneBackdrop) private var scene
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SwiftUI.Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var hoveredIndex: Int?

    private let sections = SidebarSection.allCases
    private let orderedItems = SidebarSection.orderedItems
    private let rowCenters = CollapsedRailLayout.rowCenters(
        sectionCounts: SidebarSection.allCases.map(\.items.count)
    )

    private var selectedIndex: Int? {
        orderedItems.firstIndex(of: selectedItem)
    }

    private var isHovering: Bool {
        hoveredIndex != nil
    }

    /// 空闲态宽度控制在 22pt 内，严守内容页 24pt 左侧留白，不遮挡卡片交互；悬停后轻度加宽方便顺滑上下扫动。
    private var hitWidth: CGFloat {
        isHovering ? 34 : 22
    }

    private var hoverAnimation: Animation {
        reduceMotion
            ? .easeOut(duration: 0.12)
            : .spring(response: 0.22, dampingFraction: 0.82)
    }

    var body: some View {
        let slices = sectionSlices
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(slices.enumerated()), id: \.element.section.id) { sectionOffset, slice in
                if sectionOffset > 0 {
                    Color.clear
                        .frame(width: hitWidth, height: CollapsedRailLayout.sectionGap)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectHoveredItem()
                        }
                }
                ForEach(Array(slice.section.items.enumerated()), id: \.element.id) { itemOffset, item in
                    let flatIndex = slice.startIndex + itemOffset
                    tickRow(item: item, section: slice.section, flatIndex: flatIndex)
                }
            }
        }
        .padding(.vertical, CollapsedRailLayout.verticalInset)
        .frame(width: hitWidth, alignment: .leading)
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onEnded { value in
                    guard value.location.x >= 0, value.location.x <= hitWidth + 8 else { return }
                    if let idx = CollapsedRailLayout.nearestIndex(forY: value.location.y, centers: rowCenters),
                       orderedItems.indices.contains(idx) {
                        onSelect(orderedItems[idx])
                    }
                }
        )
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case .active(let location):
                let next = CollapsedRailLayout.nearestIndex(forY: location.y, centers: rowCenters)
                if hoveredIndex != next {
                    withAnimation(hoverAnimation) {
                        hoveredIndex = next
                    }
                    let nextItem = next.flatMap { orderedItems.indices.contains($0) ? orderedItems[$0] : nil }
                    onHoverItemChange?(nextItem)
                }
            case .ended:
                if hoveredIndex != nil {
                    withAnimation(.easeOut(duration: reduceMotion ? 0.10 : 0.18)) {
                        hoveredIndex = nil
                    }
                    onHoverItemChange?(nil)
                }
            }
        }
        .overlay(alignment: .topLeading) {
            if let index = hoveredIndex,
               orderedItems.indices.contains(index),
               rowCenters.indices.contains(index) {
                let item = orderedItems[index]
                let targetY = rowCenters[index]
                Color.clear
                    .frame(width: 1, height: 1)
                    .overlay(alignment: .leading) {
                        tooltipPill(for: item)
                            .fixedSize()
                    }
                    .offset(x: 36, y: targetY - 0.5)
                    .allowsHitTesting(false)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .scale(scale: 0.96, anchor: .leading))
                    )
            }
        }
        .onDisappear {
            if hoveredIndex != nil {
                hoveredIndex = nil
                onHoverItemChange?(nil)
            }
        }
    }

    private struct SectionSlice {
        let section: SidebarSection
        let startIndex: Int
    }

    private var sectionSlices: [SectionSlice] {
        var result: [SectionSlice] = []
        var cursor = 0
        for section in sections {
            result.append(SectionSlice(section: section, startIndex: cursor))
            cursor += section.items.count
        }
        return result
    }

    private func tickRow(item: SidebarItem, section: SidebarSection, flatIndex: Int) -> some View {
        let isSelected = (flatIndex == selectedIndex)
        let style = CollapsedRailLayout.tickStyle(
            index: flatIndex,
            hoveredIndex: hoveredIndex,
            selectedIndex: selectedIndex,
            reduceMotion: reduceMotion
        )
        let barColor = isSelected
            ? Color.appAccent.opacity(style.opacity)
            : Color.primary.opacity(style.opacity)

        return Button {
            onSelect(item)
        } label: {
            HStack(spacing: 0) {
                Capsule(style: .continuous)
                    .fill(barColor)
                    .frame(width: style.width, height: style.height)
                    .padding(.leading, 6)
                Spacer(minLength: 0)
            }
            .frame(width: hitWidth, height: CollapsedRailLayout.rowPitch, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.title), \(section.title)")
        .accessibilityHint(L("root.accessibility.open", item.title))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityValue(isSelected ? L("root.accessibility.selected") : "")
        .accessibilityIdentifier("collapsedRail.\(item.rawValue)")
    }

    private func tooltipPill(for item: SidebarItem) -> some View {
        let isSelected = item == selectedItem
        let dark = colorScheme == .dark || scene.prefersDarkAppearance
        let iconTint = isSelected
            ? Color.appAccent
            : SidebarIconStyle.tint(
                for: item,
                appearance: iconAppearance,
                colorSeed: iconColorSeed
            )

        return HStack(spacing: 7) {
            Image(systemName: item.icon)
                .font(.system(size: 12, weight: .medium))
                .symbolRenderingMode(iconAppearance.usesHierarchicalColor ? .hierarchical : .monochrome)
                .foregroundStyle(iconTint)
                .frame(width: 15, alignment: .center)

            Text(item.title)
                .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(Color.primary)
                .lineLimit(1)

            if let section = SidebarSection.section(containing: item) {
                Text(section.title)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if isSelected {
                Circle()
                    .fill(Color.appAccent)
                    .frame(width: 5, height: 5)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background {
            if reduceTransparency {
                Capsule(style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            } else {
                ZStack {
                    Capsule(style: .continuous)
                        .fill(.regularMaterial)
                    Capsule(style: .continuous)
                        .fill(dark ? Color.white.opacity(0.06) : Color.white.opacity(0.70))
                }
            }
        }
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(
                    dark ? Color.white.opacity(0.16) : Color.black.opacity(0.08),
                    lineWidth: 1
                )
        }
        .shadow(
            color: Color.black.opacity(dark ? 0.34 : 0.12),
            radius: 10,
            x: 0,
            y: 3
        )
    }

    private func selectHoveredItem() {
        guard let index = hoveredIndex, orderedItems.indices.contains(index) else { return }
        onSelect(orderedItems[index])
    }
}
