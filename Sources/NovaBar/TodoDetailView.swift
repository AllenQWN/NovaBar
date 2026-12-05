import SwiftUI
import AppKit

/// 详情弹窗当前编辑的是哪一条。
///
/// 面板和弹窗是两个独立的 Window scene，没法直接传值，用一个单例把选中项串起来。
@MainActor
final class TodoDetailState: ObservableObject {
    static let shared = TodoDetailState()

    @Published var editingID: UUID?

    private init() {}
}

/// 待办详情弹窗。
///
/// 面板只有 320pt 宽，一行放不下描述，所以点开单独一扇窗。
/// 边改边存，没有「保存」按钮——关窗即生效，和 macOS 原生习惯一致。
struct TodoDetailView: View {
    @EnvironmentObject private var store: TodoStore
    @ObservedObject private var state = TodoDetailState.shared
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var note = ""
    @State private var category: TodoCategory = .work
    /// 当前编辑的是哪一条，保存时按它写回
    @State private var loadedID: UUID?

    private var item: TodoItem? {
        guard let id = state.editingID else { return nil }
        return store.items.first { $0.id == id }
    }

    var body: some View {
        Group {
            if let item {
                editor(item)
            } else {
                emptyState
            }
        }
        .frame(width: 420, height: 430)
        .background(NBTheme.window)
        .onAppear { load() }
        .onChange(of: state.editingID) { _, _ in load() }
        // 用户在面板里删掉这条时，弹窗要跟着退出，不能停在一个不存在的任务上
        .onChange(of: item?.id) { _, newValue in
            if newValue == nil { dismiss() }
        }
    }

    // MARK: 编辑区

    private func editor(_ item: TodoItem) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("任务标题", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(NBTheme.textPrimary)
                .onChange(of: text) { _, _ in save() }

            Text(metaText(item))
                .font(.system(size: 10.5))
                .foregroundStyle(NBTheme.textTertiary)
                .padding(.top, 5)

            Text("描述")
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.3)
                .foregroundStyle(NBTheme.textTertiary)
                .padding(.top, 18)
                .padding(.bottom, 6)

            noteEditor

            HStack(spacing: 6) {
                Text("分类")
                    .font(.system(size: 9.5, weight: .semibold))
                    .tracking(0.3)
                    .foregroundStyle(NBTheme.textTertiary)
                    .padding(.trailing, 2)

                ForEach(TodoCategory.allCases, id: \.self) { value in
                    categoryChip(value)
                }

                Spacer(minLength: 0)
            }
            .padding(.top, 14)

            Spacer(minLength: 16)

            footer(item)
        }
        .padding(20)
    }

    private var noteEditor: some View {
        ZStack(alignment: .topLeading) {
            if note.isEmpty {
                Text("加一点背景、链接，或者下一步要做什么…")
                    .font(.system(size: 12))
                    .foregroundStyle(NBTheme.textTertiary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 11)
                    .allowsHitTesting(false)
            }

            TextEditor(text: $note)
                .font(.system(size: 12))
                .foregroundStyle(NBTheme.textPrimary)
                .scrollContentBackground(.hidden)
                .padding(8)
                .onChange(of: note) { _, _ in save() }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(NBTheme.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(NBTheme.hairline, lineWidth: 0.5)
                )
        )
    }

    private func categoryChip(_ value: TodoCategory) -> some View {
        let selected = category == value

        return Button {
            category = value
            save()
        } label: {
            HStack(spacing: 4) {
                Circle()
                    .fill(NBTheme.categoryColor(value))
                    .frame(width: 5, height: 5)
                Text(value.title)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
            }
            .foregroundStyle(selected ? NBTheme.textPrimary : NBTheme.textSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule().fill(selected ? NBTheme.card : NBTheme.fill)
            )
            .overlay(
                Capsule().strokeBorder(
                    selected ? NBTheme.hairline : Color.clear, lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }

    private func footer(_ item: TodoItem) -> some View {
        HStack(spacing: 10) {
            Button {
                store.delete(item.id)
                dismiss()
            } label: {
                Text("删除")
                    .font(.system(size: 11.5))
                    .foregroundStyle(NBTheme.redText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            Button {
                store.toggle(item.id)
            } label: {
                Text(item.isDone ? "标记未完成" : "标记完成")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(item.isDone ? NBTheme.textSecondary : .white)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 6)
                    .background(
                        Capsule().fill(item.isDone ? NBTheme.fill : NBTheme.accent)
                    )
            }
            .buttonStyle(.plain)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Text("没有选中任务")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(NBTheme.textPrimary)
            Text("在面板里点任意一条待办，就能在这里编辑详情。")
                .font(.system(size: 11))
                .foregroundStyle(NBTheme.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 读写

    private func load() {
        guard let item else {
            text = ""
            note = ""
            category = .work
            loadedID = nil
            return
        }
        text = item.text
        note = item.note
        category = item.category
        loadedID = item.id
    }

    private func save() {
        guard let id = loadedID else { return }
        store.update(id, text: text, note: note, category: category)
    }

    private func metaText(_ item: TodoItem) -> String {
        var parts = [item.category.title, "创建于 " + TodoDate.monthDay(item.createdAt)]
        if let doneAt = item.doneAt {
            parts.append("完成于 " + TodoDate.monthDay(doneAt))
        }
        if item.isArchived {
            parts.append("已归档")
        }
        return parts.joined(separator: " · ")
    }
}
