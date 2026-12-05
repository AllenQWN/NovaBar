import SwiftUI
import AppKit
import ServiceManagement

// MARK: - 分页定义

private enum SettingsTab: String, CaseIterable, Identifiable {
    case general, birthday, account, selection, model, screenshot, sports

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "通用"
        case .birthday: return "生日"
        case .account: return "账户"
        case .selection: return "划词操作"
        case .model: return "模型"
        case .screenshot: return "截图"
        case .sports: return "运动"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "menubar.rectangle"
        case .birthday: return "birthday.cake"
        case .account: return "person.crop.circle"
        case .selection: return "text.cursor"
        case .model: return "cpu"
        case .screenshot: return "camera.viewfinder"
        case .sports: return "bicycle"
        }
    }

    var desc: String {
        switch self {
        case .general: return "刷新节奏与菜单栏显示方式"
        case .birthday: return "农历与阳历生日，到点发系统通知"
        case .account: return "Cursor 登录状态，凭证只存在本机钥匙串"
        case .selection: return "选中文字后弹出的操作菜单与 Prompt"
        case .model: return "划词功能调用的大模型"
        case .screenshot: return "全局快捷键、权限与使用方式"
        case .sports: return "MyWhoosh 的骑行记录，手动挑着补进高驰"
        }
    }
}

// MARK: - 设置窗口

/// 侧边栏分页式设置窗口（620 × 430，侧栏 152pt）
struct SettingsView: View {
    @EnvironmentObject private var viewModel: UsageViewModel
    @Environment(\.openWindow) private var openWindow

    @AppStorage("refreshMinutes") private var refreshMinutes = 5
    @AppStorage("iconOnly") private var iconOnly = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchError: String?
    @State private var tab: SettingsTab = .general
    @AppStorage("novabar.settings.pendingTab") private var pendingTab = ""

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(NBTheme.hairline)
                .frame(width: 0.5)
            pane
        }
        .frame(width: 620, height: 430)
        .background(NBTheme.window)
        .preferredColorScheme(.light)
        .onAppear(perform: consumePendingTab)
        .onChange(of: pendingTab) { _, _ in consumePendingTab() }
    }

    /// 面板上的生日提示条点进来时，直接落到生日页
    private func consumePendingTab() {
        guard !pendingTab.isEmpty, let target = SettingsTab(rawValue: pendingTab) else { return }
        tab = target
        pendingTab = ""
    }

    // MARK: 侧栏

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(SettingsTab.allCases) { item in
                SidebarItem(tab: item, isActive: item == tab) {
                    tab = item
                }
            }
            Spacer(minLength: 0)
            Text(appVersion)
                .font(.system(size: 10.5))
                .foregroundStyle(NBTheme.textTertiary)
                .padding(.leading, 9)
        }
        .padding(.horizontal, 8)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .frame(width: 152)
        .background(NBTheme.sidebar)
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        return "v\(version)"
    }

    // MARK: 右侧内容

    private var pane: some View {
        NBPaneScaffold(title: tab.title, desc: tab.desc) {
            paneBody
        }
    }

    @ViewBuilder
    private var paneBody: some View {
        switch tab {
        case .general: generalContent
        case .birthday: BirthdaySettingsView()
        case .account: accountContent
        case .selection: QuickActionSelectionSettings()
        case .model: QuickActionModelSettings()
        case .screenshot: ScreenshotSettingsView()
        case .sports: SportsSyncSettingsView()
        }
    }

    // MARK: 通用

    private var generalContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                NBGroupTitle(text: "显示")
                NBCard {
                    NBRow(icon: "clock", title: "自动刷新间隔") {
                        Picker("", selection: $refreshMinutes) {
                            Text("1 分钟").tag(1)
                            Text("5 分钟").tag(5)
                            Text("15 分钟").tag(15)
                            Text("30 分钟").tag(30)
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                        .onChange(of: refreshMinutes) { _, _ in
                            viewModel.restartTimer()
                        }
                    }
                    NBRow(icon: "menubar.rectangle",
                          title: "只显示图标",
                          subtitle: "菜单栏隐藏百分比数字",
                          divider: true) {
                        Toggle("", isOn: $iconOnly)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .controlSize(.mini)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                NBGroupTitle(text: "启动")
                NBCard {
                    NBRow(icon: "power", title: "登录时自动启动") {
                        Toggle("", isOn: $launchAtLogin)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .controlSize(.mini)
                            .onChange(of: launchAtLogin) { _, enabled in
                                toggleLaunchAtLogin(enabled)
                            }
                    }
                }
                if let launchError {
                    Text(launchError)
                        .font(.system(size: 10.5))
                        .foregroundStyle(NBTheme.redText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 3)
                        .padding(.top, 6)
                }
            }
        }
    }

    // MARK: 账户

    private var accountContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                NBGroupTitle(text: "当前账户")
                NBCard {
                    NBRow(icon: "person.crop.circle",
                          title: "Cursor",
                          subtitle: accountSubtitle) {
                        NBPill(text: accountStatusText, tone: accountTone)
                    }
                    NBDivider(inset: 40)
                    HStack(spacing: 8) {
                        Button {
                            openLogin()
                        } label: {
                            Text("重新登录")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(NBTheme.accent)
                                )
                        }
                        .buttonStyle(.plain)

                        Button {
                            viewModel.logout()
                        } label: {
                            Text("退出登录")
                                .font(.system(size: 12.5))
                                .foregroundStyle(NBTheme.redText)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                        .disabled(!viewModel.hasSession)
                        .opacity(viewModel.hasSession ? 1 : 0.4)

                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                NBGroupTitle(text: "数据来源")
                NBCard {
                    NBRow(title: "同步范围") {
                        Text("本月用量 · 账单周期")
                            .font(.system(size: 12))
                            .foregroundStyle(NBTheme.textSecondary)
                    }
                }
            }
        }
    }

    private var accountStatusText: String {
        if viewModel.needsRelogin { return "已过期" }
        return viewModel.hasSession ? "已登录" : "未登录"
    }

    private var accountTone: NBPill.Tone {
        if viewModel.needsRelogin { return .warning }
        return viewModel.hasSession ? .ok : .warning
    }

    private var accountSubtitle: String {
        if viewModel.needsRelogin { return "登录已过期，请重新登录" }
        guard viewModel.hasSession else { return "尚未连接 Cursor" }
        if let plan = viewModel.summary?.membershipType, !plan.isEmpty {
            return "\(plan) · 已连接"
        }
        return "已连接"
    }

    // MARK: 行为

    private func openLogin() {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "login")
    }

    private func toggleLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchError = nil
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            launchError = "设置失败：\(error.localizedDescription)（需使用打包后的 NovaBar.app）"
        }
    }
}

// MARK: - 侧栏按钮

private struct SidebarItem: View {
    let tab: SettingsTab
    let isActive: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(width: 14, height: 14)
                    .foregroundStyle(isActive ? NBTheme.accent : NBTheme.textSecondary)
                Text(tab.title)
                    .font(.system(size: 12.5, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(NBTheme.textPrimary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isActive ? NBTheme.fillStrong : (hovering ? NBTheme.fill : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
