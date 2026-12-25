import SwiftUI
import AppKit

enum CodeSyntaxLanguage: Equatable {
    case logos, makefile, control, plist, plain

    static func detect(file: URL?) -> CodeSyntaxLanguage {
        guard let file else { return .plain }
        if file.lastPathComponent == "Makefile" { return .makefile }
        if file.lastPathComponent == "control" { return .control }
        switch file.pathExtension.lowercased() {
        case "xm", "x", "m", "mm", "h", "swift": return .logos
        case "plist", "xml": return .plist
        default: return .plain
        }
    }
}

/// AppKit 原生代码编辑器：撤销、查找、等宽字体和轻量语法高亮。
struct SyntaxCodeEditor: NSViewRepresentable {
    @Binding var text: String
    var language: CodeSyntaxLanguage

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder

        let editor = NSTextView()
        editor.delegate = context.coordinator
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.allowsUndo = true
        editor.usesFindBar = true
        editor.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        editor.textContainerInset = NSSize(width: 10, height: 10)
        editor.isHorizontallyResizable = true
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.containerSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        editor.string = text
        scroll.documentView = editor
        context.coordinator.editor = editor
        context.coordinator.highlight()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let editor = scroll.documentView as? NSTextView else { return }
        if editor.string != text {
            let maxLength = (text as NSString).length
            var clampedRanges: [NSValue] = []
            var lastEnd = -1
            for value in editor.selectedRanges {
                let range = value.rangeValue
                let location = min(max(range.location, 0), maxLength)
                let length = min(max(range.length, 0), maxLength - location)
                let clamped = NSRange(location: location, length: length)
                if clampedRanges.isEmpty || clamped.location > lastEnd {
                    clampedRanges.append(NSValue(range: clamped))
                    lastEnd = clamped.location + clamped.length
                }
            }
            editor.string = text
            if !clampedRanges.isEmpty {
                editor.selectedRanges = clampedRanges
            }
        }
        context.coordinator.highlight()
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SyntaxCodeEditor
        weak var editor: NSTextView?
        private var highlighting = false
        private var lastHighlightedText: String?
        private var lastHighlightedLanguage: CodeSyntaxLanguage?

        init(_ parent: SyntaxCodeEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard !highlighting, let editor else { return }
            parent.text = editor.string
            highlight()
        }

        func highlight() {
            guard let editor, !editor.hasMarkedText(), let storage = editor.textStorage else { return }
            let source = editor.string
            let language = parent.language
            if lastHighlightedText == source && lastHighlightedLanguage == language {
                return
            }
            highlighting = true
            defer { highlighting = false }
            let full = NSRange(location: 0, length: (source as NSString).length)
            let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
            storage.beginEditing()
            storage.setAttributes([.font: font, .foregroundColor: NSColor.labelColor], range: full)

            switch language {
            case .logos:
                apply(Self.logosKeywords, color: .systemBlue, storage: storage, source: source)
                apply(Self.logosDirectives, color: .systemPurple, storage: storage, source: source)
                apply(Self.logosComments, color: .systemGreen, storage: storage, source: source)
            case .makefile:
                apply(Self.makefileKeywords, color: .systemPurple, storage: storage, source: source)
                apply(Self.makefileVars, color: .systemBlue, storage: storage, source: source)
                apply(Self.makefileComments, color: .systemGreen, storage: storage, source: source)
            case .control:
                apply(Self.controlKeys, color: .systemBlue, storage: storage, source: source)
            case .plist:
                apply(Self.plistTags, color: .systemPurple, storage: storage, source: source)
            case .plain:
                break
            }
            apply(Self.stringLiterals, color: .systemRed, storage: storage, source: source)
            apply(Self.numberLiterals, color: .systemOrange, storage: storage, source: source)
            storage.endEditing()
            editor.typingAttributes = [.font: font, .foregroundColor: NSColor.labelColor]
            lastHighlightedText = source
            lastHighlightedLanguage = language
        }

        private static let logosKeywords = try? NSRegularExpression(
            pattern: #"\b(class|struct|enum|typedef|void|id|BOOL|int|long|float|double|return|if|else|for|while|switch|case|break|self|super|nil|YES|NO|import)\b"#
        )
        private static let logosDirectives = try? NSRegularExpression(
            pattern: #"%(hook|end|orig|new|ctor|dtor|group|init|c|log|subclass|property)\b|#[A-Za-z_][A-Za-z0-9_]*"#
        )
        private static let logosComments = try? NSRegularExpression(
            pattern: #"//.*$|/\*[\s\S]*?\*/"#,
            options: [.anchorsMatchLines]
        )
        private static let makefileKeywords = try? NSRegularExpression(
            pattern: #"\b(include|export|override|define|endef|ifeq|ifneq|ifdef|ifndef|else|endif)\b"#
        )
        private static let makefileVars = try? NSRegularExpression(
            pattern: #"\$\([^)]+\)|^[A-Za-z_][A-Za-z0-9_]*\s*(?=[:+?]?=)"#,
            options: [.anchorsMatchLines]
        )
        private static let makefileComments = try? NSRegularExpression(
            pattern: #"#.*$"#,
            options: [.anchorsMatchLines]
        )
        private static let controlKeys = try? NSRegularExpression(
            pattern: #"^[A-Za-z][A-Za-z-]*(?=:)"#,
            options: [.anchorsMatchLines]
        )
        private static let plistTags = try? NSRegularExpression(
            pattern: #"</?[A-Za-z][^>]*>"#
        )
        private static let stringLiterals = try? NSRegularExpression(
            pattern: #"\"(?:\\.|[^\"\\])*\"|'(?:\\.|[^'\\])*'"#
        )
        private static let numberLiterals = try? NSRegularExpression(
            pattern: #"\b\d+(?:\.\d+)*\b"#
        )

        private func apply(
            _ regex: NSRegularExpression?,
            color: NSColor,
            storage: NSTextStorage,
            source: String
        ) {
            guard let regex else { return }
            let range = NSRange(location: 0, length: (source as NSString).length)
            for match in regex.matches(in: source, range: range) {
                storage.addAttribute(.foregroundColor, value: color, range: match.range)
            }
        }
    }
}
