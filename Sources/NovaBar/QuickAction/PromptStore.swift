import Foundation

/// 一条可自定义的划词快捷指令
struct QuickPrompt: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var title: String
    var systemPrompt: String
}

enum PromptStore {
    private static let key = "quickActionPrompts"

    /// 内置默认 prompt
    static let defaults: [QuickPrompt] = [
        QuickPrompt(
            title: "翻译成中文",
            systemPrompt: "You are a professional translator. Translate the user's text into natural, fluent Simplified Chinese. Output only the translation, with no explanations or extra text."),
        QuickPrompt(
            title: "优化表达",
            systemPrompt: "You are a writing assistant. Improve the clarity, fluency, and professionalism of the user's text while preserving the original meaning and language. Output only the revised text."),
        QuickPrompt(
            title: "总结要点",
            systemPrompt: "Summarize the user's text into concise bullet points capturing the key information. Output in the same language as the input."),
        QuickPrompt(
            title: "翻译成英文",
            systemPrompt: "You are a professional translator. Translate the user's text into natural, fluent English. Output only the translation, with no explanations or extra text."),
    ]

    static func load() -> [QuickPrompt] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let prompts = try? JSONDecoder().decode([QuickPrompt].self, from: data),
              !prompts.isEmpty
        else { return defaults }
        return prompts
    }

    static func save(_ prompts: [QuickPrompt]) {
        if let data = try? JSONEncoder().encode(prompts) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}