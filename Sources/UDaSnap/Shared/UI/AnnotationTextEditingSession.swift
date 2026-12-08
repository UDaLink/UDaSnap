import AppKit

/// 标注文字编辑的唯一生命周期。宿主只负责计算编辑框位置和把提交后的文字
/// 转成标注对象；键盘提交、失焦提交、自动增高和焦点归还都在这里统一处理。
@MainActor
final class AnnotationTextEditingSession: NSObject, NSTextViewDelegate {

    struct Configuration {
        var frame: NSRect
        var text: String = ""
        var font: NSFont
        var textColor: NSColor
        var insertionPointColor: NSColor?
        var drawsBackground: Bool = false
        var backgroundColor: NSColor?
        var textContainerInset: NSSize = NSSize(width: 3, height: 3)
        var maxSize: NSSize
        var isVerticallyResizable: Bool = true
        var usesDelegate: Bool = true
        var autoHeight: Bool = false
        var autoHeightLimit: CGFloat = 0
        var refocusAsync: Bool = true
        var onCommit: (String) -> Void
    }

    private weak var host: NSView?
    private(set) var editor: InlineAnnotationTextView?
    private var configuration: Configuration?
    private var isEnding = false

    var isEditing: Bool { editor != nil }

    func begin(in host: NSView, configuration: Configuration) {
        commit()
        self.host = host
        self.configuration = configuration

        let editor = InlineAnnotationTextView(frame: configuration.frame)
        editor.font = configuration.font
        editor.textColor = configuration.textColor
        if let insertionPointColor = configuration.insertionPointColor {
            editor.insertionPointColor = insertionPointColor
        }
        editor.drawsBackground = configuration.drawsBackground
        if let backgroundColor = configuration.backgroundColor {
            editor.backgroundColor = backgroundColor
        }
        editor.isRichText = false
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = configuration.isVerticallyResizable
        editor.maxSize = configuration.maxSize
        editor.textContainerInset = configuration.textContainerInset
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.heightTracksTextView = false
        editor.delegate = configuration.usesDelegate ? self : nil
        editor.onCommit = { [weak self] in self?.commit() }
        editor.string = configuration.text
        editor.wantsLayer = true
        editor.layer?.borderWidth = 1
        editor.layer?.borderColor = NSColor.controlAccentColor.cgColor
        editor.layer?.cornerRadius = 3
        host.addSubview(editor)
        self.editor = editor
        host.window?.makeFirstResponder(editor)

        if configuration.refocusAsync {
            DispatchQueue.main.async { [weak self, weak editor] in
                guard let self, let editor, self.editor === editor else { return }
                self.host?.window?.makeFirstResponder(editor)
            }
        }
        editor.setSelectedRange(NSRange(location: configuration.text.utf16.count, length: 0))
    }

    func commit() {
        guard let editor, let configuration, !isEnding else { return }
        isEnding = true
        defer { isEnding = false }

        let text = editor.string
        self.editor = nil
        self.configuration = nil
        editor.onCommit = nil
        editor.delegate = nil
        editor.removeFromSuperview()
        configuration.onCommit(text)
        host?.window?.makeFirstResponder(host)
    }

    func updateAppearance(font: NSFont, textColor: NSColor) {
        editor?.font = font
        editor?.textColor = textColor
    }

    func textDidChange(_ notification: Notification) {
        guard configuration?.autoHeight == true,
            let editor,
            let configuration,
            let layoutManager = editor.layoutManager,
            let container = editor.textContainer
        else { return }
        layoutManager.ensureLayout(for: container)
        let used = layoutManager.usedRect(for: container)
        let desired = max(
            32,
            min(
                editor.maxSize.height,
                used.height + editor.textContainerInset.height * 2 + 2))
        guard abs(editor.frame.height - desired) > 0.5 else { return }
        let bottom = min(
            editor.frame.minY + desired,
            configuration.autoHeightLimit)
        editor.frame.size.height = max(32, bottom - editor.frame.minY)
        editor.needsDisplay = true
    }

    func textDidEndEditing(_ notification: Notification) {
        commit()
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if textView.hasMarkedText() { return false }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if let event = NSApp.currentEvent,
                event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.option)
                    || event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.shift)
            {
                return false
            }
            commit()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            commit()
            return true
        }
        return false
    }
}
