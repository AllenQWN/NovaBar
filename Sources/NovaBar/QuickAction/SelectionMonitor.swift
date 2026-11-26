import Foundation
import AppKit
import ApplicationServices

/// 全局鼠标监听 + 读取系统当前选中文本（Accessibility）
@MainActor
final class SelectionMonitor {
    var onSelection: ((String) -> Void)?

    private var globalMonitor: Any?
    private var running = false
    /// 鼠标按下位置，用来区分「拖选」和「纯单击」
    private var mouseDownPoint: NSPoint?

    var isRunning: Bool { running }

    /// 辅助功能权限是否已授予
    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// 未授权时弹出系统授权提示
    static func promptForTrustIfNeeded() {
        guard !isTrusted else { return }
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue()
        let options = [key: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }

    func start() {
        guard !running else { return }
        running = true
        globalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseUp]
        ) { [weak self] event in
            guard let self else { return }
            if event.type == .leftMouseDown {
                self.mouseDownPoint = NSEvent.mouseLocation
            } else {
                self.handleMouseUp(clickCount: event.clickCount)
            }
        }
    }

    func stop() {
        running = false
        if let monitor = globalMonitor {
            NSEvent.removeMonitor(monitor)
            globalMonitor = nil
        }
    }

    private func handleMouseUp(clickCount: Int) {
        // 纯单击既不会产生选区，又可能被 App 赋予别的 ⌘C 语义
        // （Excel 复制单元格、Finder 复制文件、VS Code 复制整行），
        // 兜底读选区前先挡掉，避免误弹窗
        let moved = mouseDownPoint.map {
            hypot(NSEvent.mouseLocation.x - $0.x, NSEvent.mouseLocation.y - $0.y)
        } ?? 0
        guard moved >= 3 || clickCount >= 2 else { return }

        // 延迟片刻，等系统把 Accessibility 的选中状态更新好
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.running else { return }
            guard Self.isTrusted else { return }
            guard let text = Self.readSelectedText() else { return }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            self.onSelection?(trimmed)
        }
    }

    /// 从系统读取当前选中文字
    ///
    /// 先走 Accessibility：快、无副作用，原生 App 基本都能读到。
    /// Chrome、Electron 和网页编辑器通常不在聚焦元素上暴露 AXSelectedText，
    /// 这时退回模拟 ⌘C —— 只要那块区域支持复制，就一定能拿到。
    static func readSelectedText() -> String? {
        if let text = readViaAccessibility() {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                debugLog("ax 命中 len=\(trimmed.count)")
                return trimmed
            }
            debugLog("ax 返回空，退回 ⌘C")
        } else {
            debugLog("ax 无选区，退回 ⌘C")
        }

        let copied = readViaCopy()
        debugLog(copied.map { "⌘C 命中 len=\($0.count)" } ?? "⌘C 也没拿到")
        return copied
    }

    /// 临时诊断日志，和 QuickActionController 写同一个文件
    private static func debugLog(_ message: String) {
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] sel: \(message)\n"
        let url = URL(fileURLWithPath: "/tmp/novabar-quickaction.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }

    /// 通过 Accessibility 读取聚焦元素的选中文字
    private static func readViaAccessibility() -> String? {
        let system = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            system, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
            let focusedRef
        else { return nil }

        let element = focusedRef as! AXUIElement
        var selectedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element, kAXSelectedTextAttribute as CFString, &selectedRef) == .success,
            let selectedRef
        else { return nil }

        return selectedRef as? String
    }

    /// 模拟 ⌘C 读选区，读完把用户原来的剪贴板放回去。
    ///
    /// 先往剪贴板塞一个空串当哨兵：只有真的复制到东西，changeCount 才会变，
    /// 这样能区分「复制成功但内容为空」和「压根没复制」。
    private static func readViaCopy() -> String? {
        let pasteboard = NSPasteboard.general

        // clearContents 之后原来的 NSPasteboardItem 会失效，
        // 直接缓存 item 再 writeObjects 会抛 NSException 把 App 打崩，
        // 所以先把数据深拷贝出来，恢复时用数据重建 item
        let backup: [[(type: NSPasteboard.PasteboardType, data: Data)]] =
            (pasteboard.pasteboardItems ?? []).map { item in
                item.types.compactMap { type in
                    item.data(forType: type).map { (type: type, data: $0) }
                }
            }

        pasteboard.clearContents()
        pasteboard.setString("", forType: .string)
        let baseline = pasteboard.changeCount

        postCommandC()

        // 复制到剪贴板通常几十毫秒内完成，给到 200ms 足够
        var copied: String?
        var copiedFiles = false
        let deadline = Date().addingTimeInterval(0.2)
        while Date() < deadline {
            if pasteboard.changeCount != baseline {
                // Finder 里复制的是文件，不算文本选区
                copiedFiles = pasteboard.types?.contains(.fileURL) ?? false
                copied = pasteboard.string(forType: .string)
                break
            }
            usleep(12_000)
        }

        // 不管成没成，都把用户原来的剪贴板还原
        pasteboard.clearContents()
        let restored = backup.compactMap { entries -> NSPasteboardItem? in
            guard !entries.isEmpty else { return nil }
            let item = NSPasteboardItem()
            for entry in entries {
                item.setData(entry.data, forType: entry.type)
            }
            return item
        }
        if !restored.isEmpty {
            pasteboard.writeObjects(restored)
        }

        guard !copiedFiles, let copied else { return nil }
        let trimmed = copied.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 向当前前台 App 发一次 ⌘C
    private static func postCommandC() {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let keyC: CGKeyCode = 0x08

        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyC, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyC, keyDown: false)
        else { return }

        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}