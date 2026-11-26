import AppKit
import ScreenCaptureKit

// MARK: - 屏幕标识

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) } ?? 0
    }
}

// MARK: - 截屏

enum ScreenshotCapture {
    static var hasPermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// 触发系统「屏幕录制」授权弹窗
    static func requestPermission() {
        CGRequestScreenCaptureAccess()
    }

    enum Failure: LocalizedError {
        case displayNotFound
        case permissionDenied

        var errorDescription: String? {
            switch self {
            case .displayNotFound: return "找不到要截取的显示器"
            case .permissionDenied: return "没有屏幕录制权限"
            }
        }
    }

    /// 截取整块屏幕（按 Retina 分辨率输出，关闭光标）
    static func capture(screen: NSScreen) async throws -> CGImage {
        guard hasPermission else { throw Failure.permissionDenied }

        let content = try await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else {
            throw Failure.displayNotFound
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let scale = screen.backingScaleFactor
        let config = SCStreamConfiguration()
        config.width = Int(screen.frame.width * scale)
        config.height = Int(screen.frame.height * scale)
        config.showsCursor = false
        config.captureResolution = .best

        return try await SCScreenshotManager.captureImage(
            contentFilter: filter, configuration: config)
    }
}
