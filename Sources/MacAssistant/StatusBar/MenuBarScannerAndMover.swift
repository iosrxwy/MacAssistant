import AppKit
import ApplicationServices
import CoreGraphics
import MacAssistantKit

// MARK: - 菜单栏图标扫描结果

struct MenuBarScanSnapshot: Sendable {
    let rawItems: [RawMenuBarItem]
    let fallbackVisibleCount: Int
    let fallbackHiddenCount: Int
    let accessibilityTrusted: Bool
}

enum MenuBarActionOutcome: Equatable, Sendable {
    case succeeded
    case needsAccessibility
    case notMovable
    case itemNotFound
    case dividerUnavailable
    case blockedByNotch
    case failed
}

// MARK: - 菜单栏图标扫描器（跨 macOS 13–26）

enum MenuBarAppScanner {
    /// 后台线程执行扫描，永不阻塞主线程。
    /// 在 macOS 26 Tahoe 上，第三方状态栏窗口由 ControlCenter 托管，CGWindowList 的 ownerPID 全是控制中心；
    /// 因此优先走逐应用的 `AXExtrasMenuBar`（带短超时），可精准拿回每个 App 的真实身份、坐标和标题。
    static func scan(
        excludedFrames: [CGRect],
        ownPID: Int32,
        screenMinX: Double,
        screenTopY: Double = 0
    ) -> MenuBarScanSnapshot {
        let trusted = AXIsProcessTrusted()
        let fallback = countFallbackWindows(screenMinX: screenMinX, screenTopY: screenTopY)

        guard trusted else {
            return MenuBarScanSnapshot(
                rawItems: [],
                fallbackVisibleCount: fallback.visible,
                fallbackHiddenCount: fallback.hidden,
                accessibilityTrusted: false
            )
        }

        let runningApps = NSWorkspace.shared.runningApplications
        var collected: [RawMenuBarItem] = []

        for app in runningApps {
            let pid = app.processIdentifier
            guard pid > 0 else { continue }
            guard !shouldSkipProcess(app) else { continue }

            let appElement = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(appElement, 0.08)

            var extrasValue: AnyObject?
            guard AXUIElementCopyAttributeValue(appElement, "AXExtrasMenuBar" as CFString, &extrasValue) == .success,
                  let extrasElement = extrasValue
            else {
                continue
            }

            let barElement = extrasElement as! AXUIElement
            AXUIElementSetMessagingTimeout(barElement, 0.08)

            var childrenValue: AnyObject?
            guard AXUIElementCopyAttributeValue(barElement, kAXChildrenAttribute as CFString, &childrenValue) == .success,
                  let children = childrenValue as? [AXUIElement],
                  !children.isEmpty
            else {
                continue
            }

            let ownerName = app.localizedName ?? ""
            let bundleID = app.bundleIdentifier

            for (index, child) in children.enumerated() {
                AXUIElementSetMessagingTimeout(child, 0.06)
                guard let rect = readRect(of: child), rect.width > 1, rect.height > 1 else {
                    continue
                }
                if pid == ownPID, matchesAnyExcludedFrame(rect, excludedFrames: excludedFrames) {
                    continue
                }

                let title = readDisplayTitle(of: child)
                let axIdentifier = (copyStringAttribute(child, kAXIdentifierAttribute) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                collected.append(
                    RawMenuBarItem(
                        pid: pid,
                        ownerName: ownerName,
                        bundleIdentifier: bundleID,
                        title: title,
                        accessibilityIdentifier: axIdentifier,
                        elementIndex: index,
                        frameX: Double(rect.origin.x),
                        frameY: Double(rect.origin.y),
                        frameWidth: Double(rect.size.width),
                        frameHeight: Double(rect.size.height)
                    )
                )
            }
        }

        return MenuBarScanSnapshot(
            rawItems: collected,
            fallbackVisibleCount: fallback.visible,
            fallbackHiddenCount: fallback.hidden,
            accessibilityTrusted: true
        )
    }

    /// 过滤纯 XPC / ViewService 子进程（它们不会拥有菜单栏图标，且个别可能拖慢 AX 响应），
    /// 同时保留 `.prohibited` 策略的合法菜单栏常驻助手（如截图、代理工具 Helper）。
    private static func shouldSkipProcess(_ app: NSRunningApplication) -> Bool {
        if let bid = app.bundleIdentifier {
            if bid.hasPrefix("com.apple.appkit.xpc.")
                || bid.hasPrefix("com.apple.CoreSimulator.")
                || bid.hasPrefix("com.apple.WebKit.")
                || bid.contains(".xpc.")
                || bid.hasSuffix("ViewService")
                || bid.hasSuffix("QuickLook")
            {
                return true
            }
        }
        if let url = app.bundleURL {
            if url.pathExtension.lowercased() == "xpc" || url.path.contains("/XPCServices/") {
                return true
            }
        }
        return false
    }

    private static func matchesAnyExcludedFrame(_ rect: CGRect, excludedFrames: [CGRect]) -> Bool {
        for excluded in excludedFrames {
            if abs(rect.origin.x - excluded.origin.x) <= 6,
               abs(rect.size.width - excluded.size.width) <= 8
            {
                return true
            }
        }
        return false
    }

    /// 无辅助功能权限时的轻量兜底：通过 CGWindowList 统计状态栏层的可见与隐藏窗口数量。
    private static func countFallbackWindows(screenMinX: Double, screenTopY: Double) -> (visible: Int, hidden: Int) {
        guard let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else {
            return (0, 0)
        }
        let statusLayer = Int(CGWindowLevelForKey(.statusWindow))
        var visible = 0
        var hidden = 0
        for window in list {
            guard (window[kCGWindowLayer as String] as? Int) == statusLayer else { continue }
            guard let boundsDict = window[kCGWindowBounds as String] as? [String: Any],
                  let x = (boundsDict["X"] as? NSNumber)?.doubleValue,
                  let y = (boundsDict["Y"] as? NSNumber)?.doubleValue,
                  let w = (boundsDict["Width"] as? NSNumber)?.doubleValue,
                  let h = (boundsDict["Height"] as? NSNumber)?.doubleValue
            else {
                continue
            }
            // 只看当前屏幕顶部菜单栏高度范围内的正常图标（支持副屏位于主屏上方或下方）
            guard y >= screenTopY - 10, y <= screenTopY + 10, h >= 14, h <= 48, w >= 4, w < 400 else { continue }
            let name = window[kCGWindowName as String] as? String ?? ""
            if name.hasPrefix(MenuBarLayoutClassifier.ownControlMarkerPrefix) { continue }
            if x + w <= screenMinX + 1 {
                hidden += 1
            } else {
                visible += 1
            }
        }
        return (visible, hidden)
    }

    static func findElement(for item: MenuBarItemDescriptor) -> (element: AXUIElement, rect: CGRect)? {
        let appElement = AXUIElementCreateApplication(item.pid)
        AXUIElementSetMessagingTimeout(appElement, 0.15)
        var extrasValue: AnyObject?
        guard AXUIElementCopyAttributeValue(appElement, "AXExtrasMenuBar" as CFString, &extrasValue) == .success,
              let extrasElement = extrasValue
        else {
            return nil
        }

        let barElement = extrasElement as! AXUIElement
        AXUIElementSetMessagingTimeout(barElement, 0.15)
        var childrenValue: AnyObject?
        guard AXUIElementCopyAttributeValue(barElement, kAXChildrenAttribute as CFString, &childrenValue) == .success,
              let children = childrenValue as? [AXUIElement]
        else {
            return nil
        }

        // 优先按 AXIdentifier 匹配
        if !item.accessibilityIdentifier.isEmpty {
            for child in children {
                if copyStringAttribute(child, kAXIdentifierAttribute) == item.accessibilityIdentifier,
                   let rect = readRect(of: child), rect.width > 1, rect.height > 1
                {
                    return (child, rect)
                }
            }
        }

        // 其次按索引匹配
        if children.indices.contains(item.elementIndex) {
            let candidate = children[item.elementIndex]
            if let rect = readRect(of: candidate), rect.width > 1, rect.height > 1 {
                return (candidate, rect)
            }
        }

        // 最后退化为该应用的第一个有效菜单栏项
        for child in children {
            if let rect = readRect(of: child), rect.width > 1, rect.height > 1 {
                return (child, rect)
            }
        }
        return nil
    }

    static func readRect(of element: AXUIElement) -> CGRect? {
        var posValue: AnyObject?
        var sizeValue: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posValue) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let posRef = posValue,
              let sizeRef = sizeValue
        else {
            return nil
        }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posRef as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
        else {
            return nil
        }
        return CGRect(origin: point, size: size)
    }

    private static func readDisplayTitle(of element: AXUIElement) -> String {
        let title = (copyStringAttribute(element, kAXTitleAttribute) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return title }
        let desc = (copyStringAttribute(element, kAXDescriptionAttribute) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !desc.isEmpty { return desc }
        let help = (copyStringAttribute(element, kAXHelpAttribute) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return help
    }

    private static func copyStringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }
}

// MARK: - 菜单栏图标拖动与点击执行器

enum MenuBarActionExecutor {
    /// 合成一次平滑的 ⌘+拖动，把指定图标从当前位置移到目标 X 坐标，并在结束后恢复用户鼠标位置。
    static func performCommandDrag(from start: CGPoint, to end: CGPoint) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        guard let source = CGEventSource(stateID: .hidSystemState) else { return false }

        let savedCursor = CGEvent(source: nil)?.location
        var commandPressed = false
        var mousePressed = false
        var lastPoint = start

        CGAssociateMouseAndMouseCursorPosition(0)
        defer {
            if mousePressed {
                if let mouseUp = CGEvent(
                    mouseEventSource: source,
                    mouseType: .leftMouseUp,
                    mouseCursorPosition: lastPoint,
                    mouseButton: .left
                ) {
                    mouseUp.flags = commandPressed ? .maskCommand : []
                    mouseUp.post(tap: .cghidEventTap)
                }
                usleep(30_000)
            }
            if commandPressed {
                releaseCommand(source: source)
                usleep(20_000)
            }
            restoreCursor(savedCursor)
            CGAssociateMouseAndMouseCursorPosition(1)
        }

        // 1. 移动到源图标中心
        CGWarpMouseCursorPosition(start)
        usleep(25_000)

        // 2. 按下 Command 键
        guard let cmdDown = CGEvent(keyboardEventSource: source, virtualKey: 0x37, keyDown: true) else {
            return false
        }
        cmdDown.flags = .maskCommand
        cmdDown.post(tap: .cghidEventTap)
        commandPressed = true
        usleep(25_000)

        // 3. ⌘ + 左键按下
        guard let mouseDown = CGEvent(
            mouseEventSource: source,
            mouseType: .leftMouseDown,
            mouseCursorPosition: start,
            mouseButton: .left
        ) else {
            return false
        }
        mouseDown.flags = .maskCommand
        mouseDown.post(tap: .cghidEventTap)
        mousePressed = true
        usleep(55_000)

        // 4. 分步平滑拖动，确保 WindowServer 完整追踪到跨分隔符的移动
        let steps = 12
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let point = CGPoint(
                x: start.x + (end.x - start.x) * t,
                y: start.y + (end.y - start.y) * t
            )
            lastPoint = point
            if let drag = CGEvent(
                mouseEventSource: source,
                mouseType: .leftMouseDragged,
                mouseCursorPosition: point,
                mouseButton: .left
            ) {
                drag.flags = .maskCommand
                drag.post(tap: .cghidEventTap)
            }
            usleep(12_000)
        }
        usleep(35_000)

        return true
    }

    /// 触发菜单栏图标：优先走 AXPress（最干净不抢鼠标），不支持的 App 回退为合成单击。
    static func triggerMenuBarItem(
        _ item: MenuBarItemDescriptor,
        minValidX: Double = 0,
        maxValidX: Double? = nil
    ) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        guard let found = MenuBarAppScanner.findElement(for: item) else { return false }

        if AXUIElementPerformAction(found.element, kAXPressAction as CFString) == .success {
            return true
        }

        // 回退：合成一次中心点单击（并恢复鼠标）
        guard let source = CGEventSource(stateID: .hidSystemState) else { return false }
        let center = CGPoint(x: found.rect.midX, y: found.rect.midY)
        guard Double(center.x) >= minValidX,
              maxValidX.map({ Double(center.x) <= $0 }) ?? true
        else { return false }

        let savedCursor = CGEvent(source: nil)?.location
        CGAssociateMouseAndMouseCursorPosition(0)
        defer {
            restoreCursor(savedCursor)
            CGAssociateMouseAndMouseCursorPosition(1)
        }
        CGWarpMouseCursorPosition(center)
        usleep(20_000)

        if let down = CGEvent(
            mouseEventSource: source,
            mouseType: .leftMouseDown,
            mouseCursorPosition: center,
            mouseButton: .left
        ), let up = CGEvent(
            mouseEventSource: source,
            mouseType: .leftMouseUp,
            mouseCursorPosition: center,
            mouseButton: .left
        ) {
            down.post(tap: .cghidEventTap)
            usleep(30_000)
            up.post(tap: .cghidEventTap)
            usleep(20_000)
            return true
        }

        return false
    }

    private static func releaseCommand(source: CGEventSource) {
        if let cmdUp = CGEvent(keyboardEventSource: source, virtualKey: 0x37, keyDown: false) {
            cmdUp.flags = []
            cmdUp.post(tap: .cghidEventTap)
        }
    }

    private static func restoreCursor(_ point: CGPoint?) {
        guard let point else { return }
        CGWarpMouseCursorPosition(point)
    }
}
