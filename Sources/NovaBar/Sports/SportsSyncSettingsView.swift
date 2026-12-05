import SwiftUI

/// 设置页「运动」分页。
///
/// 三段：数据管道（两个账号）→ 待同步（检测 + 清单）→ 同步规则。
/// 清单是主角，所以放在第二屏位置，打开就能看到。
struct SportsSyncSettingsView: View {
    @ObservedObject private var store = SportsSyncStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            pipelineSection
            pendingSection
            rulesSection
        }
    }

    // MARK: 数据管道

    private var pipelineSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            NBGroupTitle(text: "数据管道")
            NBCard {
                accountRow(.myWhoosh)
                connectorRow
                accountRow(.coros)
            }
        }
    }

    private func accountRow(_ kind: SportsAccountKind) -> some View {
        let connected = store.isConnected(kind)
        return HStack(spacing: 9) {
            accountLogo(kind)
            VStack(alignment: .leading, spacing: 1) {
                Text(kind.title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(NBTheme.textPrimary)
                Text(connected ? kind.subtitle : "未连接")
                    .font(.system(size: 10.5))
                    .foregroundStyle(NBTheme.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            NBPill(text: connected ? "已连接" : "未连接", tone: connected ? .ok : .warning)
            Button {
                SportsWebLogin.shared.present(kind)
            } label: {
                Text(connected ? "重新登录" : "登录")
                    .font(.system(size: 11.5))
                    .foregroundStyle(NBTheme.accent)
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 34)
    }

    private func accountLogo(_ kind: SportsAccountKind) -> some View {
        Text(kind.badgeLetter)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 26, height: 26)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(kind == .myWhoosh ? NBTheme.rgb(0x5B4FE9) : NBTheme.textPrimary)
            )
    }

    /// 两个账号之间的竖向连接线，对齐 logo 中心
    private var connectorRow: some View {
        HStack(spacing: 7) {
            Rectangle()
                .fill(NBTheme.textTertiary.opacity(0.45))
                .frame(width: 1, height: 13)
                .frame(width: 26)
            Text("FIT")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(NBTheme.textTertiary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 14)
    }

    // MARK: 待同步

    private var pendingSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("待同步")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(NBTheme.textSecondary)
                Spacer(minLength: 0)
                detectButton
            }
            .padding(.leading, 3)
            .padding(.bottom, 6)

            NBCard {
                pendingContent
            }
        }
    }

    private var detectButton: some View {
        Button {
            store.detect()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(store.isBusy ? "检测中" : "检测")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(NBTheme.textPrimary)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(NBTheme.fill)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(store.isBusy)
    }

    @ViewBuilder
    private var pendingContent: some View {
        switch store.phase {
        case .idle:
            hintState(
                icon: "arrow.down.doc",
                title: "点「检测」看看 MyWhoosh 上",
                subtitle: "有哪些骑行还没进高驰")
        case .detecting:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("正在读取 MyWhoosh 活动…")
                    .font(.system(size: 11.5))
                    .foregroundStyle(NBTheme.textSecondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 14)
        case .detected, .syncing:
            listContent
        case .finished:
            hintState(
                icon: "checkmark.circle",
                title: "最近 \(store.rangeDays) 天的骑行",
                subtitle: "都已在高驰里了")
        case .failed(let message):
            failedState(message)
        }
    }

    private func hintState(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .light))
                .foregroundStyle(NBTheme.textTertiary)
            Text(title)
                .font(.system(size: 11.5))
                .foregroundStyle(NBTheme.textSecondary)
            Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(NBTheme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
    }

    private func failedState(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Circle()
                    .fill(NBTheme.redText)
                    .frame(width: 7, height: 7)
                Text("检测失败")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(NBTheme.redText)
                Spacer(minLength: 0)
            }
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(NBTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
    }

    // MARK: 清单

    private var listContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                checkbox(isOn: store.allSelected, disabled: false) {
                    store.toggleAll()
                }
                HStack(spacing: 3) {
                    Text("发现")
                    Text("\(store.pending.count)")
                        .fontWeight(.semibold)
                    Text("条未同步")
                }
                .font(.system(size: 11.5))
                .foregroundStyle(NBTheme.textPrimary)
                Spacer(minLength: 0)
                Text("最近 \(store.rangeDays) 天")
                    .font(.system(size: 10.5))
                    .foregroundStyle(NBTheme.textTertiary)
            }
            .padding(.horizontal, 12)
            .frame(height: 30)

            NBDivider(inset: 12)

            ForEach(Array(store.pending.enumerated()), id: \.element.id) { index, item in
                pendingRow(item)
                if index < store.pending.count - 1 {
                    NBDivider(inset: 12)
                }
            }

            NBDivider(inset: 0)
            bottomBar
        }
    }

    private func pendingRow(_ item: PendingRide) -> some View {
        HStack(spacing: 8) {
            checkbox(isOn: item.isSelected, disabled: item.failure != nil) {
                store.toggle(item.id)
            }
            Text(item.activity.dateText)
                .font(.system(size: 11))
                .foregroundStyle(NBTheme.textSecondary)
                .frame(width: 34, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.activity.title)
                    .font(.system(size: 12))
                    .foregroundStyle(item.failure == nil ? NBTheme.textPrimary : NBTheme.textSecondary)
                    .lineLimit(1)
                if let failure = item.failure {
                    Text(failure)
                        .font(.system(size: 10))
                        .foregroundStyle(NBTheme.redText)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            if item.failure != nil {
                Button {
                    store.retry(item.id)
                } label: {
                    Text("重试")
                        .font(.system(size: 10.5))
                        .foregroundStyle(NBTheme.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(NBTheme.hairline, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else if store.syncingID == item.id {
                Text("上传中")
                    .font(.system(size: 11))
                    .foregroundStyle(NBTheme.accent)
            } else if item.activity.duration > 0 {
                Text(item.activity.durationText)
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(NBTheme.textSecondary)
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 31)
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Text("已选 \(store.selectedCount) 条")
                .font(.system(size: 11.5))
                .foregroundStyle(NBTheme.textSecondary)
            Spacer(minLength: 8)
            if case .syncing(let current, let total, _) = store.phase {
                Text("\(current)/\(total)")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(NBTheme.textSecondary)
                Button {
                    store.cancelSync()
                } label: {
                    Text("取消")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(NBTheme.textPrimary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(NBTheme.fillStrong)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    store.syncSelected()
                } label: {
                    Text("同步选中")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(store.canSync ? NBTheme.accent : NBTheme.textTertiary.opacity(0.5))
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!store.canSync)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(NBTheme.rgb(0xFAFAFB))
    }

    // MARK: 规则

    private var rulesSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            NBGroupTitle(text: "同步规则")
            NBCard {
                NBRow(icon: "bicycle",
                      title: "只同步骑行",
                      subtitle: "关掉后跑步和划船也会列出来") {
                    Toggle("", isOn: $store.rideOnly)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.mini)
                }
                NBRow(icon: "calendar",
                      title: "检测范围",
                      subtitle: "范围越大检测越慢",
                      divider: true) {
                    Picker("", selection: $store.rangeDays) {
                        Text("7 天").tag(7)
                        Text("30 天").tag(30)
                        Text("90 天").tag(90)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
            }
        }
    }

    // MARK: 勾选框

    private func checkbox(isOn: Bool, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(isOn ? NBTheme.accent : Color.clear)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(isOn ? Color.clear : NBTheme.textTertiary.opacity(0.65), lineWidth: 1)
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 14, height: 14)
            .opacity(disabled ? 0.35 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}
