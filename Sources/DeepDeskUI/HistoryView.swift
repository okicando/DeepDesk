import SwiftUI
import DeepDeskCore

@MainActor
struct HistoryView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(Workspace.self) private var store
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var width
    #endif

    @State private var query = ""
    @State private var target: UUID?
    @State private var name = ""
    @State private var renaming = false
    @State private var deleting = false
    let navigate: (Destination) -> Void

    private var showSettings: Bool {
        #if os(iOS)
        width != .compact
        #else
        true
        #endif
    }

    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private struct Group: Identifiable {
        let id: String
        let chats: [Conversation]
    }

    private var groups: [Group] {
        let term = searchTerm
        let matches = store.chats.filter { chat in
            term.isEmpty || chat.title.localizedStandardContains(term) || chat.turns.contains {
                $0.question.localizedStandardContains(term) || $0.answer.localizedStandardContains(term)
                    || $0.files.contains { $0.filename.localizedStandardContains(term) }
            }
        }
        let now = Date()
        return Dictionary(grouping: matches) { $0.groupLabel(now: now) }
            .map { Group(id: $0.key, chats: $0.value) }
            .sorted { ($0.chats.first?.updatedAt ?? .distantPast) > ($1.chats.first?.updatedAt ?? .distantPast) }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                Button { navigate(.new) } label: {
                    item("新对话", icon: "square.and.pencil", shortcut: "⌘N")
                        .fontWeight(.medium).foregroundStyle(.white)
                        .background(Color.actionFill, in: RoundedRectangle(cornerRadius: 11))
                }
                .keyboardShortcut("n", modifiers: .command)
                .accessibilityIdentifier("newChat")

                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索对话", text: $query)
                        .textFieldStyle(.plain)
                        .accessibilityIdentifier("historySearch")
                    if !query.isEmpty {
                        Button("清除搜索", systemImage: "xmark.circle.fill") { query = "" }
                            .labelStyle(.iconOnly).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 11).padding(.vertical, 9)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 11))
            }
            .padding(12)

            history

            Divider()
            VStack(spacing: 2) {
                Button { navigate(store.temporary ? .new : .temporary) } label: {
                    item(store.temporary ? "退出临时对话" : "临时对话", icon: "clock.badge.xmark")
                        .foregroundStyle(store.temporary ? Color.deskBlue : .primary)
                }
                .accessibilityIdentifier("temporaryChat")
                if showSettings {
                    Button { store.showSettings = true } label: {
                        item("设置", icon: "gearshape", shortcut: "⌘,")
                    }
                    .keyboardShortcut(",", modifiers: .command)
                    .accessibilityIdentifier("settings")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .alert("重命名对话", isPresented: $renaming) {
            TextField("对话标题", text: $name)
            Button("取消", role: .cancel) {}
            Button("保存") {
                if let target { store.rename(target, to: name) }
            }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .alert("删除对话？", isPresented: $deleting) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                if let target { store.delete(target) }
            }
        } message: {
            Text(target == store.activeID ? "将停止生成、删除本机记录并尝试删除云端附件。" : "将删除本机消息并尝试删除这条对话的云端附件，无法撤销。")
        }
    }

    @ViewBuilder private var history: some View {
        let sections = groups
        if sections.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: searchTerm.isEmpty ? "bubble.left.and.bubble.right" : "magnifyingglass")
                    .font(.title2).foregroundStyle(.tertiary)
                Text(searchTerm.isEmpty ? "暂无对话记录" : "没有匹配的对话")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding(.top, 36)
            Spacer()
        } else {
            List {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.chats) { chat in
                            row(chat)
                                .listRowInsets(EdgeInsets(top: 1, leading: 10, bottom: 1, trailing: 10))
                                .listRowSeparator(.hidden)
                                .listRowBackground(Color.clear)
                        }
                    } header: {
                        Text(section.id).font(.callout.weight(.medium))
                            .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.65) : .secondary)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private func item(_ label: String, icon: String, shortcut: String? = nil) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon).frame(width: 18).accessibilityHidden(true)
            Text(label)
            Spacer(minLength: 0)
            #if os(macOS)
            if let shortcut { Text(shortcut).font(.caption).opacity(0.75).accessibilityHidden(true) }
            #endif
        }
        .padding(.horizontal, 11).padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func row(_ chat: Conversation) -> some View {
        let titleColor: Color = colorScheme == .dark ? .white : .primary
        let selected = chat.id == store.currentID
        let pending = chat.id == store.activeID
        return Button { navigate(.chat(chat.id)) } label: {
            HStack(spacing: 9) {
                Text(verbatim: chat.title)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(chat.title)
                if pending {
                    ProgressView().controlSize(.small).frame(width: 18).accessibilityLabel("正在生成")
                }
            }
            .foregroundStyle(selected ? Color.deskBlue : titleColor)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Color.deskBlue.opacity(selected ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            Button("重命名", systemImage: "pencil") { rename(chat) }
            Button("删除", systemImage: "trash", role: .destructive) { target = chat.id; deleting = true }
        }
        .swipeActions(allowsFullSwipe: false) {
            Button("删除", systemImage: "trash") { target = chat.id; deleting = true }.tint(.red)
            Button("重命名", systemImage: "pencil") { rename(chat) }.tint(.deskBlue)
        }
    }

    private func rename(_ chat: Conversation) {
        target = chat.id
        name = chat.title
        renaming = true
    }
}
