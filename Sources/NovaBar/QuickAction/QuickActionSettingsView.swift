import SwiftUI
import AppKit

// MARK: - 划词操作分页

/// 设置页 · 划词操作：启用开关、辅助功能权限、Prompt 列表
struct QuickActionSelectionSettings: View {
    @AppStorage("quickActionEnabled") private var enabled = true

    @State private var prompts: [QuickPrompt] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                NBGroupTitle(text: "启用")
                NBCard {
                    NBRow(title: "选中文字后自动弹出菜单") {
                        Toggle("", isOn: $enabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .controlSize(.mini)
                            .onChange(of: enabled) { _, on in
                                QuickActionController.shared.setEnabled(on)
                            }
                    }
                    NBRow(title: "辅助功能权限",
                          subtitle: "读取选中文字所必需",
                          divider: true) {
                        if SelectionMonitor.isTrusted {
                            NBPill(text: "已授予")
                        } else {
                            Button {
                                SelectionMonitor.promptForTrustIfNeeded()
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
            }

            VStack(alignment: .leading, spacing: 0) {
                NBGroupTitle(text: "Prompt 列表")
                NBCard {
                    if prompts.isEmpty {
                        Text("还没有任何操作，点「恢复默认」载入内置的四条。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(NBTheme.textSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 14)
                    }

                    ForEach(Array(prompts.enumerated()), id: \.element.id) { index, prompt in
                        PromptRow(
                            prompt: binding(for: prompt.id),
                            showsDivider: index > 0,
                            onDelete: {
                                prompts.removeAll { $0.id == prompt.id }
                                savePrompts()
                            }
                        )
                    }

                    if !prompts.isEmpty {
                        NBDivider()
                    }
                    HStack(spacing: 8) {
                        Button {
                            prompts.append(QuickPrompt(title: "新指令",
                                                       systemPrompt: "描述要模型对选中文字做的事"))
                            savePrompts()
                        } label: {
                            Label("添加", systemImage: "plus")
                                .font(.system(size: 12))
                                .foregroundStyle(NBTheme.accent)
                        }
                        .buttonStyle(.plain)

                        Spacer(minLength: 0)

                        Button {
                            prompts = PromptStore.defaults
                            savePrompts()
                        } label: {
                            Text("恢复默认")
                                .font(.system(size: 12))
                                .foregroundStyle(NBTheme.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
            }
        }
        .onAppear {
            prompts = PromptStore.load()
        }
    }

    /// 按 id 取绑定：ForEach 用索引遍历时不能直接拿 $prompts[index]
    private func binding(for id: QuickPrompt.ID) -> Binding<QuickPrompt> {
        Binding(
            get: { prompts.first { $0.id == id } ?? QuickPrompt(title: "", systemPrompt: "") },
            set: { updated in
                guard let index = prompts.firstIndex(where: { $0.id == id }) else { return }
                prompts[index] = updated
                savePrompts()
            }
        )
    }

    private func savePrompts() {
        PromptStore.save(prompts)
    }
}

// MARK: - 单条 Prompt

private struct PromptRow: View {
    @Binding var prompt: QuickPrompt
    let showsDivider: Bool
    let onDelete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if showsDivider {
                NBDivider()
            }
            HStack(spacing: 6) {
                TextField("名称", text: $prompt.title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(NBTheme.textPrimary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(NBTheme.fill))
                    .frame(width: 96)

                TextField("指令", text: $prompt.systemPrompt)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(NBTheme.textSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(NBTheme.fill))

                Button(action: onDelete) {
                    Image(systemName: "minus")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(NBTheme.textTertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
    }
}

// MARK: - 模型分页

/// 设置页 · 模型：提供商、模型、思考模式、API Key
struct QuickActionModelSettings: View {
    @State private var kind: String = ProviderKind.glm.rawValue
    @State private var vertexProjectID = ""
    @State private var vertexLocation = "global"
    @State private var vertexModel = "google/gemini-3.8-flash"
    @State private var openAIBaseURL = "https://open.bigmodel.cn/api/paas/v4"
    @State private var openAIModel = "glm-4.7-flash"
    @State private var deepseekThinking = false
    @State private var apiKey = ""

    private var isVertex: Bool { kind == ProviderKind.vertex.rawValue }
    private var isDeepSeek: Bool { kind == ProviderKind.deepseek.rawValue }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                NBGroupTitle(text: "提供商")
                NBCard {
                    NBRow(title: "提供商") {
                        Picker("", selection: $kind) {
                            ForEach(ProviderKind.allCases) { provider in
                                Text(provider.rawValue).tag(provider.rawValue)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                        .onChange(of: kind) { _, newKind in
                            applyPreset(newKind)
                            saveProvider()
                        }
                    }

                    if isVertex {
                        vertexRows
                    } else if isDeepSeek {
                        deepSeekRows
                    } else {
                        customRows
                    }
                }

                modelNote
            }

            if !isVertex {
                VStack(alignment: .leading, spacing: 0) {
                    NBGroupTitle(text: "凭据")
                    NBCard {
                        NBRow(title: "API Key") {
                            SecureField("粘贴 API Key", text: $apiKey)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12))
                                .foregroundStyle(NBTheme.textPrimary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(NBTheme.fill))
                                .frame(width: 196)
                                .onChange(of: apiKey) { _, newValue in
                                    if !newValue.isEmpty { SecretStore.saveAPIKey(newValue) }
                                }
                        }
                    }
                    Text("API Key 只保存在本机钥匙串，不会写进配置文件。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(NBTheme.textTertiary)
                        .padding(.leading, 3)
                        .padding(.top, 6)
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    NBGroupTitle(text: "凭据")
                    NBCard {
                        NBRow(title: "认证方式", subtitle: "使用本机 gcloud 登录态，无需填写密钥") {
                            Text("ADC")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(NBTheme.textSecondary)
                        }
                    }
                }
            }
        }
        .onAppear(perform: loadAll)
    }

    // MARK: 各提供商字段

    private var vertexRows: some View {
        Group {
            NBRow(title: "Project ID", divider: true) {
                TextField("GCP 项目 ID", text: $vertexProjectID)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(NBTheme.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(NBTheme.fill))
                    .frame(width: 196)
                    .onChange(of: vertexProjectID) { _, _ in saveProvider() }
            }
            NBRow(title: "模型", divider: true) {
                Picker("", selection: $vertexModel) {
                    ForEach(GeminiCatalog.models) { model in
                        Text(model.title).tag(model.id)
                    }
                    if !GeminiCatalog.contains(vertexModel) {
                        Text("自定义：\(vertexModel)").tag(vertexModel)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .onChange(of: vertexModel) { _, newValue in
                    // 预设里的 3.x / 4.x 模型目前只在 global 提供
                    if GeminiCatalog.contains(newValue), vertexLocation != "global" {
                        vertexLocation = "global"
                    }
                    saveProvider()
                }
            }
            NBRow(title: "区域", divider: true) {
                Picker("", selection: $vertexLocation) {
                    ForEach(GeminiCatalog.locations, id: \.self) { location in
                        Text(location == "global" ? "global（推荐）" : location).tag(location)
                    }
                    if !GeminiCatalog.locations.contains(vertexLocation) {
                        Text("自定义：\(vertexLocation)").tag(vertexLocation)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .onChange(of: vertexLocation) { _, _ in saveProvider() }
            }
        }
    }

    private var deepSeekRows: some View {
        Group {
            NBRow(title: "模型", divider: true) {
                Picker("", selection: $openAIModel) {
                    ForEach(DeepSeekCatalog.models) { model in
                        Text(model.title).tag(model.id)
                    }
                    if !DeepSeekCatalog.contains(openAIModel) {
                        Text("自定义：\(openAIModel)").tag(openAIModel)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .onChange(of: openAIModel) { _, _ in saveProvider() }
            }
            NBRow(title: "思考模式",
                  subtitle: "关闭后响应更快、费用更低",
                  divider: true) {
                Toggle("", isOn: $deepseekThinking)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.mini)
                    .onChange(of: deepseekThinking) { _, _ in saveProvider() }
            }
        }
    }

    private var customRows: some View {
        Group {
            NBRow(title: "Base URL", divider: true) {
                TextField("https://…", text: $openAIBaseURL)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(NBTheme.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(NBTheme.fill))
                    .frame(width: 196)
                    .onChange(of: openAIBaseURL) { _, _ in saveProvider() }
            }
            NBRow(title: "模型", divider: true) {
                TextField("模型 ID", text: $openAIModel)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(NBTheme.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(NBTheme.fill))
                    .frame(width: 196)
                    .onChange(of: openAIModel) { _, _ in saveProvider() }
            }
        }
    }

    /// 模型说明文字（放在卡片下方，不挤在行里）
    @ViewBuilder
    private var modelNote: some View {
        if isVertex, let note = GeminiCatalog.note(for: vertexModel) {
            Text(note)
                .font(.system(size: 10.5))
                .foregroundStyle(NBTheme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 3)
                .padding(.top, 6)
        } else if isDeepSeek, let note = DeepSeekCatalog.note(for: openAIModel) {
            Text(note)
                .font(.system(size: 10.5))
                .foregroundStyle(NBTheme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 3)
                .padding(.top, 6)
        }
    }

    // MARK: 读取与保存

    private func loadAll() {
        var config = AppConfig.provider
        kind = ProviderKind(rawValue: config.kind)?.rawValue ?? ProviderKind.glm.rawValue

        // 旧配置可能指向已退役的 Vertex 模型，自动升级到当前推荐项
        if GeminiCatalog.retiredIDs.contains(config.vertexModel) {
            let defaults = ProviderConfig()
            config.vertexModel = defaults.vertexModel
            config.vertexLocation = defaults.vertexLocation
            AppConfig.provider = config
        }

        vertexProjectID = config.vertexProjectID
        vertexLocation = config.vertexLocation
        vertexModel = config.vertexModel
        openAIBaseURL = config.openAIBaseURL
        openAIModel = config.openAIModel
        deepseekThinking = config.deepseekThinking
        apiKey = SecretStore.loadAPIKey() ?? ""
    }

    /// 切换到某个预设提供商时，自动填好 Base URL 与模型；自定义档保留现有值
    private func applyPreset(_ newKind: String) {
        guard let provider = ProviderKind(rawValue: newKind), provider.isOpenAICompatible else { return }
        if !provider.presetBaseURL.isEmpty {
            openAIBaseURL = provider.presetBaseURL
            openAIModel = provider.presetModel
        }
    }

    private func saveProvider() {
        var config = ProviderConfig()
        config.kind = kind
        config.vertexProjectID = vertexProjectID.trimmingCharacters(in: .whitespaces)
        config.vertexLocation = vertexLocation.trimmingCharacters(in: .whitespaces)
        config.vertexModel = vertexModel.trimmingCharacters(in: .whitespaces)
        config.openAIBaseURL = openAIBaseURL.trimmingCharacters(in: .whitespaces)
        config.openAIModel = openAIModel.trimmingCharacters(in: .whitespaces)
        config.deepseekThinking = deepseekThinking
        AppConfig.provider = config
    }
}
