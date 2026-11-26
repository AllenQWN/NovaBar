import AppKit
import UniformTypeIdentifiers

/// 截图流程：热键触发 → 截屏 → 覆盖层选区 → 复制 / 保存 / 取消
@MainActor
final class ScreenshotController {
    static let shared = ScreenshotController()

    private var window: ScreenshotOverlayWindow?
    private var sourceImage: CGImage?
    private var capturing = false

    private init() {}

    var isActive: Bool { window != nil }

    // MARK: 启动

    func start() {
        // 已经在截图中：再按一次热键视为取消
        if window != nil {
            cancel()
            return
        }
        guard !capturing else { return }

        guard ScreenshotCapture.hasPermission else {
            ScreenshotCapture.requestPermission()
            showPermissionAlert()
            return
        }

        // 以鼠标所在屏为准，多屏时截当前这一块
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen else { return }

        capturing = true
        Task { [weak self] in
            guard let self else { return }
            do {
                let image = try await ScreenshotCapture.capture(screen: screen)
                self.capturing = false
                self.present(screen: screen, image: image)
            } catch {
                self.capturing = false
                NSLog("[NovaBar] 截图失败：\(error.localizedDescription)")
            }
        }
    }

    private func present(screen: NSScreen, image: CGImage) {
        sourceImage = image
        let overlay = ScreenshotOverlayWindow(screen: screen, image: image)
        overlay.selectionView.onCancel = { [weak self] in self?.cancel() }
        overlay.selectionView.onCopy = { [weak self] in self?.copySelection() }
        overlay.selectionView.onSave = { [weak self] in self?.saveSelection() }

        window = overlay
        // 覆盖层要接收键盘（Esc / Enter），必须先激活应用
        NSApp.activate(ignoringOtherApps: true)
        overlay.makeKeyAndOrderFront(nil)
        overlay.makeFirstResponder(overlay.selectionView)
        NSCursor.crosshair.set()
    }

    // MARK: 结束

    func cancel() {
        window?.orderOut(nil)
        window = nil
        sourceImage = nil
        NSCursor.arrow.set()
    }

    // MARK: 复制 / 保存

    private func croppedImage() -> CGImage? {
        // 选区 + 标注一起合成
        window?.selectionView.renderResult()
    }

    private func copySelection() {
        guard let image = croppedImage() else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(image.pngData(), forType: .png)
        cancel()
    }

    private func saveSelection() {
        guard let image = croppedImage() else { return }
        let data = image.pngData()

        let panel = NSSavePanel()
        panel.nameFieldStringValue = defaultFileName()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true

        // 保存面板要盖在截图覆盖层之上
        panel.level = .modalPanel
        panel.beginSheetModal(for: window!) { [weak self] response in
            guard let self else { return }
            defer { self.cancel() }
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url)
            } catch {
                NSLog("[NovaBar] 保存截图失败：\(error.localizedDescription)")
            }
        }
    }

    private func defaultFileName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Screenshot \(formatter.string(from: Date())).png"
    }

    // MARK: 权限提示

    private func showPermissionAlert() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "需要「屏幕录制」权限"
        alert.informativeText = "NovaBar 截图需要读取屏幕内容。\n\n请在「系统设置 → 隐私与安全性 → 屏幕录制」中勾选 NovaBar，授权后重启应用即可使用。"
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "知道了")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - PNG 导出

extension CGImage {
    func pngData() -> Data {
        let bitmap = NSBitmapImageRep(cgImage: self)
        return bitmap.representation(using: .png, properties: [:]) ?? Data()
    }
}
