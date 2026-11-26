import Foundation
import AppKit

/// 统筹划词快捷操作：监听选中 → 弹浮窗 → 调模型 → 展示结果
@MainActor
final class QuickActionController {
    static let shared = QuickActionController()

    private let monitor = SelectionMonitor()
    private let panel = QuickActionPanel()
    /// 最后一次执行的动作，供结果卡「重试」使用
    private var lastPrompt: QuickPrompt?

    private init() {
        monitor.onSelection = { [weak self] text in
            self?.handleSelection(text)
        }
        panel.onPick = { [weak self] prompt in
            self?.run(prompt: prompt)
        }
        panel.onCopy = { [weak self] in
            self?.copyResult()
        }
        panel.onRetry = { [weak self] in
            self?.retry()
        }
    }

    /// 根据「开关 + 权限」状态，启动或停止监听（幂等）
    func refreshEnabled() {
        let shouldRun = AppConfig.quickActionEnabled && SelectionMonitor.isTrusted
        if shouldRun {
            monitor.start()
        } else {
            monitor.stop()
            panel.close()
        }
    }

    func setEnabled(_ on: Bool) {
        AppConfig.quickActionEnabled = on
        refreshEnabled()
    }

    // MARK: 流程

    private func handleSelection(_ text: String) {
        let prompts = PromptStore.load()
        let providerName = ProviderFactory.makeProvider().displayName
        let point = NSEvent.mouseLocation
        panel.show(selected: text, prompts: prompts, provider: providerName, at: point)
    }

    private func run(prompt: QuickPrompt) {
        let text = panel.selectedText
        guard !text.isEmpty else { return }
        lastPrompt = prompt
        panel.showLoading(prompt.title)
        log("pick=\(prompt.title) model=\(ProviderFactory.makeProvider().displayName) inputLen=\(text.count)")

        Task {
            do {
                let provider = ProviderFactory.makeProvider()
                let result = try await provider.complete(
                    systemPrompt: prompt.systemPrompt,
                    userText: text)
                log("result len=\(result.count) preview=\(result.prefix(80))")
                panel.showResult(result)
            } catch {
                log("error \(error.localizedDescription)")
                panel.showError(error.localizedDescription)
            }
        }
    }

    /// 结果卡「重试」：用同一个动作、同一段原文重新请求
    private func retry() {
        guard let prompt = lastPrompt else { return }
        run(prompt: prompt)
    }

    /// 临时诊断日志，写入 /tmp/novabar-quickaction.log
    private func log(_ message: String) {
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(message)\n"
        let url = URL(fileURLWithPath: "/tmp/novabar-quickaction.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }

    private func copyResult() {
        let text = panel.resultText
        guard !text.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        panel.close()
    }
}