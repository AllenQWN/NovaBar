import SwiftUI
import AppKit

// MARK: - 快捷键录制

@MainActor
final class HotkeyRecorder: ObservableObject {
    @Published var recording = false
    private var monitor: Any?

    func start(onRecord: @escaping (Hotkey) -> Void) {
        stop()
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            // Esc 取消录制
            if event.keyCode == 53 {
                Task { @MainActor in self.stop() }
                return nil
            }
            if let hotkey = Hotkey(event: event) {
                Task { @MainActor in
                    self.stop()
                    onRecord(hotkey)
                }
                return nil
            }
            // 没按修饰键的组合不生效，但也吞掉，避免触发菜单等其它行为
            return nil
        }
    }

    func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

// MARK: - 截图设置

struct ScreenshotSettingsView: View {
    @State private var hotkey = HotkeyStore.load()
    @StateObject private var recorder = HotkeyRecorder()
    @State private var hasPermission = ScreenshotCapture.hasPermission

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                NBGroupTitle(text: "快捷键")
                NBCard {
                    NBRow(title: "截图快捷键",
                          subtitle: recorder.recording ? "按下新的组合键，Esc 取消" : "按下后进入区域截图") {
                        HStack(spacing: 8) {
                            Text(recorder.recording ? "录入中…" : hotkey.displayString)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(recorder.recording ? NBTheme.accent : NBTheme.textPrimary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(recorder.recording ? NBTheme.accent.opacity(0.12) : NBTheme.fill)
                                )

                            Button {
                                if recorder.recording {
                                    recorder.stop()
                                } else {
                                    recorder.start { newHotkey in
                                        hotkey = newHotkey
                                        HotkeyStore.save(newHotkey)
                                        HotkeyManager.shared.register(newHotkey)
                                    }
                                }
                            } label: {
                                Text(recorder.recording ? "取消" : "更改")
                                    .font(.system(size: 12))
                                    .foregroundStyle(NBTheme.accent)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    NBRow(title: "恢复默认", subtitle: "⌘⇧A", divider: true) {
                        Button {
                            let fallback = Hotkey.screenshotDefault
                            hotkey = fallback
                            HotkeyStore.save(fallback)
                            HotkeyManager.shared.register(fallback)
                        } label: {
                            Text("重置")
                                .font(.system(size: 12))
                                .foregroundStyle(NBTheme.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .disabled(hotkey == .screenshotDefault)
                        .opacity(hotkey == .screenshotDefault ? 0.4 : 1)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                NBGroupTitle(text: "权限")
                NBCard {
                    NBRow(title: "屏幕录制权限",
                          subtitle: "截取屏幕内容所必需") {
                        if hasPermission {
                            NBPill(text: "已授权")
                        } else {
                            Button {
                                ScreenshotCapture.requestPermission()
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                    NSWorkspace.shared.open(url)
                                }
                            } label: {
                                Text("去授权")
                                    .font(.system(size: 12))
                                    .foregroundStyle(NBTheme.accent)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(NBTheme.accent.opacity(0.10))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !hasPermission {
                    Text("授权后需要重启 NovaBar 才能生效。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(NBTheme.orangeText)
                        .padding(.leading, 3)
                        .padding(.top, 6)
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                NBGroupTitle(text: "使用方式")
                NBCard {
                    NBRow(title: "拖拽创建选区", subtitle: "拖动边缘或四角调整大小，拖动选区内部移动位置")
                    NBRow(title: "Enter 复制，Esc 取消", divider: true)
                }
            }
        }
        .onAppear {
            hasPermission = ScreenshotCapture.hasPermission
        }
        .onDisappear {
            recorder.stop()
        }
    }
}
