import AppKit
import UDaSnapCore

/// 标注窗口与现有截图存储之间的桥。
@MainActor
final class AnnotationCoordinator {

    private let pinStore: PinStore
    private var editors: [AnnotationEditorWindowController] = []
    private var nextCascadeIndex = 0
    var onSaved: ((Bool) -> Void)?

    init(pinStore: PinStore) {
        self.pinStore = pinStore
    }

    func present(
        image: CGImage,
        contentScale: CGFloat,
        screen: NSScreen,
        pinOrigin: CGPoint,
        preferredFrame: NSRect? = nil,
        objects: [AnnotationObject] = []
    ) {
        guard AppEnvironment.shared.compliance.isAccepted else { return }
        if editors.isEmpty {
            nextCascadeIndex = 0
        }
        let document = AnnotationDocument(
            image: image,
            contentScale: contentScale,
            objects: objects)
        let cascadeIndex = nextCascadeIndex
        nextCascadeIndex += 1
        let editor = AnnotationEditorWindowController(
            document: document,
            screen: screen,
            cascadeIndex: cascadeIndex,
            preferredFrame: preferredFrame
        )
        editors.append(editor)
        editor.onFinish = { [weak self, weak editor] action in
            guard let self, let editor else { return }
            self.remove(editor)
            switch action {
            case .cancel:
                break
            case .done(let image):
                self.commit(image, pinOrigin: pinOrigin, screen: screen, makePin: false)
            case .pin(let image):
                self.commit(image, pinOrigin: pinOrigin, screen: screen, makePin: true)
            }
        }
        editor.show()
    }

    func dismiss() {
        let openEditors = editors
        editors.removeAll()
        for editor in openEditors {
            editor.onFinish = nil
            editor.close()
        }
    }

    private func remove(_ editor: AnnotationEditorWindowController) {
        editors.removeAll { $0 === editor }
    }

    private func commit(_ image: CGImage, pinOrigin: CGPoint, screen: NSScreen, makePin: Bool) {
        guard AppEnvironment.shared.compliance.isAccepted else { return }
        let savedResult = ScreenshotStorage.saveAndCopy(image)
        let clipboardFingerprint = savedResult.clipboardFingerprint
        let saved = savedResult.url
        if makePin {
            let pin = PinWindowController(
                image: image,
                savedURL: saved,
                clipboardFingerprint: clipboardFingerprint,
                origin: pinOrigin,
                onScreen: screen)
            pinStore.add(pin)
        }
        if saved != nil {
            let copied = clipboardFingerprint != nil
            HUDController.shared.show(
                title: makePin ? "已贴图" : "已保存",
                detail: makePin
                    ? (copied ? "已复制、保存并贴图" : "已保存并贴图；剪贴板写入失败")
                    : (copied ? "已复制并保存" : "已保存；剪贴板写入失败"),
                at: NSEvent.mouseLocation,
                success: true
            )
            onSaved?(true)
        } else {
            HUDController.shared.show(
                title: "保存失败",
                detail: clipboardFingerprint == nil
                    ? "剪贴板和磁盘都写入失败，请检查权限"
                    : "已复制到剪贴板，检查 ~/Pictures/UDaSnap 写入权限",
                at: NSEvent.mouseLocation,
                success: false
            )
            onSaved?(false)
        }
    }
}
