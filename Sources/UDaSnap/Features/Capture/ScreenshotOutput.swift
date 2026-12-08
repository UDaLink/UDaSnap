import AppKit

/// 一次截图落盘/复制的统一结果。UI 反馈、缩略图和贴图都从这里取同一份状态，
/// 避免每个入口自己判断 `savedURL`/`clipboardFingerprint`。
@MainActor
struct ScreenshotOutput {
    let image: CGImage
    let savedURL: URL?
    let clipboardFingerprint: Data?

    var saved: Bool { savedURL != nil }
    var copied: Bool { clipboardFingerprint != nil }

    static func write(_ image: CGImage, suffix: String? = nil) -> ScreenshotOutput {
        let result = ScreenshotStorage.saveAndCopy(image, suffix: suffix)
        return ScreenshotOutput(
            image: image,
            savedURL: result.url,
            clipboardFingerprint: result.clipboardFingerprint)
    }

    func thumbnailItem(
        screen: NSScreen,
        contentScale: CGFloat,
        pinOrigin: CGPoint
    ) -> ScreenshotThumbnailItem {
        ScreenshotThumbnailItem(
            image: image,
            savedURL: savedURL,
            clipboardFingerprint: clipboardFingerprint,
            screen: screen,
            contentScale: contentScale,
            pinOrigin: pinOrigin,
            createdAt: Date())
    }
}

/// 保存成功/失败后的统一反馈。调用方只提供文案和可选的缩略图上下文，
/// HUD 位置、成功分支、缩略图创建和 onSaved 回调都在这里统一处理。
@MainActor
enum ScreenshotDelivery {

    struct Messages {
        var successTitle: String
        var successDetail: String
        var failureTitle: String = "保存失败"
        var failureDetail: String = "检查 ~/Pictures/UDaSnap 的写入权限"
    }

    struct ThumbnailContext {
        let screen: NSScreen
        let contentScale: CGFloat
        let pinOrigin: CGPoint
    }

    @discardableResult
    static func report(
        _ output: ScreenshotOutput,
        messages: Messages,
        thumbnail: ThumbnailContext? = nil,
        onSuccess: (() -> Void)? = nil,
        onSaved: ((Bool) -> Void)? = nil
    ) -> ScreenshotOutput {
        if output.saved {
            HUDController.shared.show(
                title: messages.successTitle,
                detail: messages.successDetail,
                at: NSEvent.mouseLocation,
                success: true)
            onSuccess?()
            if let thumbnail {
                ScreenshotThumbnailCenter.shared.show(
                    output.thumbnailItem(
                        screen: thumbnail.screen,
                        contentScale: thumbnail.contentScale,
                        pinOrigin: thumbnail.pinOrigin))
            }
            onSaved?(true)
        } else {
            HUDController.shared.show(
                title: messages.failureTitle,
                detail: messages.failureDetail,
                at: NSEvent.mouseLocation,
                success: false)
            onSaved?(false)
        }
        return output
    }
}
