import SwiftUI
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // 菜单栏应用：不显示 Dock 图标
        NSApp.setActivationPolicy(.accessory)
        QuickActionController.shared.refreshEnabled()

        // 「最近一小时用量」只能靠持续采样自己攒，所以开机就按 30 秒跑，
        // 不等面板打开——否则每次点开网络 tab 都是一小时从零开始
        NetworkStore.shared.start(interval: 30)

        // 截图全局快捷键
        HotkeyManager.shared.onTrigger = {
            ScreenshotController.shared.start()
        }
        HotkeyManager.shared.register(HotkeyStore.load())

        // 农历生日的公历日期每年都变，启动时重排未来两次通知
        Task {
            await BirthdayNotifier.reschedule(
                items: BirthdayStore.shared.items,
                enabled: BirthdayStore.shared.notificationsEnabled
            )
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // 用户可能刚在系统设置里授了辅助功能权限，回到应用时重新检测
        QuickActionController.shared.refreshEnabled()
    }
}

@main
struct NovaBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var viewModel: UsageViewModel
    @AppStorage("iconOnly") private var iconOnly = false

    init() {
        let vm = UsageViewModel()
        _viewModel = StateObject(wrappedValue: vm)
        // 启动即拉起首次刷新与定时器（面板的 onAppear 只在点开时触发，不够早）
        DispatchQueue.main.async { vm.bootstrap() }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContentView()
                .environmentObject(viewModel)
        } label: {
            if iconOnly {
                Image(systemName: "cursorarrow.rays")
            } else {
                Text(viewModel.menuBarLabel)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
            }
        }
        .menuBarExtraStyle(.window)

        Window("登录 Cursor", id: "login") {
            LoginView()
                .environmentObject(viewModel)
        }
        .defaultSize(width: 960, height: 660)

        Settings {
            SettingsView()
                .environmentObject(viewModel)
        }
    }
}
