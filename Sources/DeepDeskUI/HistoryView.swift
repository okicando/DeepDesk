import SwiftUI
import DeepDeskCore

@MainActor
struct HistoryView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(Workspace.self) private var store
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var width
    #endif

    @Environment(\.scenePhase) private var phase
    @State private var today = Date()
    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var selecting = false
    @State private var selection: Set<UUID> = []
    @State private var deletionIDs: Set<UUID> = []
    @State private var target: UUID?
    @State private var name = ""
    @State private var renaming = false
    @State private var deleting = false
    @Binding var showTrash: Bool
    let navigate: (Destination) -> Void

    private var showSettings: Bool {
        #if os(iOS)
        width != .compact
        #else
        true
        #endif
    }

    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private struct HistorySection: Identifiable {
        let id: String
        let chats: [Conversation]
    }

    private var matches: [Conversation] {
        let term = searchTerm
        return store.chats.filter { chat in
            term.isEmpty || chat.title.localizedStandardContains(term) || chat.turns.contains {
                $0.question.localizedStandardContains(term) || $0.answer.localizedStandardContains(term)
                    || $0.files.contains { $0.filename.localizedStandardContains(term) }
            }
        }
    }

    private var groups: [HistorySection] {
        var sections = Dictionary(grouping: matches) { $0.isPinned ? "置顶" : $0.groupLabel(now: today) }
        let pinned = sections.removeValue(forKey: "置顶")
        var result = sections.map { HistorySection(id: $0.key, chats: $0.value) }
            .sorted { ($0.chats.first?.updatedAt ?? .distantPast) > ($1.chats.first?.updatedAt ?? .distantPast) }
        if let pinned { result.insert(HistorySection(id: "置顶", chats: pinned), at: 0) }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            history
            Divider()
            Group {
                if selecting { selectionBar } else { shortcuts }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .onChange(of: searchTerm) {
            // Do not include hidden search results in a destructive action.
            if !selection.isEmpty { selection.formIntersection(matches.map(\.id)) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in today = Date() }
        .onChange(of: phase) { if phase == .active { today = Date() } }
        .alert("重命名对话", isPresented: $renaming) {
            TextField("对话标题", text: $name)
            Button("取消", role: .cancel) {}
            Button("保存") {
                if let target { store.rename(target, to: name) }
            }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .alert("移到回收站？", isPresented: $deleting) {
            Button("取消", role: .cancel) {}
            Button("移到回收站", role: .destructive) {
                if store.moveToTrash(deletionIDs) { finishSelection() }
            }
        } message: {
            let stopsReply = store.activeID.map(deletionIDs.contains) == true
            let count = deletionIDs.count
            let details = count > 1 ? "选中的 \(count) 条对话和草稿可从回收站恢复。" : "对话和草稿可从回收站恢复。"
            let discardsEdit = store.editingTurnID != nil && deletionIDs.contains(store.currentID)
            Text((stopsReply ? "将停止生成。" : "") + details + (discardsEdit ? "当前未发送的修改和本次新增的附件会被丢弃。" : ""))
        }
    }

    private var searchBar: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索对话", text: $query)
                .textFieldStyle(.plain)
                .focused($searching)
                .accessibilityIdentifier("historySearch")
            if !query.isEmpty {
                Button("清除搜索", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly).foregroundStyle(.secondary)
            }
            Button {
                searching = false
                if selecting { finishSelection() } else { selecting = true }
            } label: {
                Group {
                    if selecting {
                        Text("取消").font(.callout.weight(.medium)).fixedSize()
                    } else {
                        Image(systemName: "checklist").font(.body.weight(.medium))
                    }
                }
                .foregroundStyle(Color.deskBlue)
                .frame(minWidth: 40, minHeight: 40)
                .contentShape(Rectangle())
            }
            .disabled(!selecting && store.chats.isEmpty)
            .accessibilityIdentifier("historySelect")
            .accessibilityLabel(selecting ? "取消多选" : "多选对话")
            .help(selecting ? "取消多选" : "多选对话")
        }
        .padding(.leading, 11).padding(.trailing, 5)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 11))
        .padding(12)
    }

    private var shortcuts: some View {
        VStack(spacing: 2) {
            Button { navigate(store.temporary ? .new : .temporary) } label: {
                item(store.temporary ? "退出临时对话" : "临时对话", icon: "clock.badge.xmark")
                    .foregroundStyle(store.temporary ? Color.deskBlue : .primary)
            }
            .accessibilityIdentifier("temporaryChat")
            Button { showTrash = true } label: {
                item("回收站", icon: "trash", count: store.trashedChats.count)
            }
            .accessibilityIdentifier("trashButton")
            if showSettings {
                Button { store.showSettings = true } label: {
                    item("设置", icon: "gearshape", shortcut: "⌘,")
                }
                .keyboardShortcut(",", modifiers: .command)
                .accessibilityIdentifier("settings")
            }
        }
    }

    private var selectionBar: some View {
        let unpin = !selection.isEmpty && !store.chats.contains { selection.contains($0.id) && !$0.isPinned }
        let pinTitle = unpin ? "取消置顶" : "置顶"
        let actions = HStack(spacing: 16) {
            Button {
                if store.setPinned(!unpin, for: selection) { finishSelection() }
            } label: {
                Label(pinTitle, systemImage: unpin ? "pin.slash" : "pin")
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("pinSelected")
            .help(pinTitle)
            .foregroundStyle(Color.deskBlue)
            Button(role: .destructive) { confirmDeletion(selection) } label: {
                Label("删除", systemImage: "trash")
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("deleteSelected")
            .help("移到回收站")
            .foregroundStyle(.red)
        }
        .disabled(selection.isEmpty)
        return HStack(spacing: 6) {
            Text("已选 \(selection.count) 项")
                .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                .accessibilityIdentifier("historySelectionCount")
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                actions.fixedSize()
                actions.labelStyle(.iconOnly)
            }
        }
        .padding(.horizontal, 6)
    }

    private func finishSelection() {
        selection.removeAll()
        selecting = false
    }

    private func confirmDeletion(_ ids: Set<UUID>) {
        deletionIDs = ids
        deleting = true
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
                            #if os(iOS)
                            .listRowInsets(EdgeInsets(top: 8, leading: 22, bottom: 3, trailing: 12))
                            #endif
                    }
                }
            }
            .listStyle(.plain)
            #if os(iOS)
            .listSectionSpacing(6)
            .environment(\.defaultMinListHeaderHeight, 30)
            #endif
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private func item(_ label: String, icon: String, shortcut: String? = nil, count: Int = 0) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon).frame(width: 18).accessibilityHidden(true)
            Text(label)
            Spacer(minLength: 0)
            if count > 0 { Text(count.formatted()).font(.callout).foregroundStyle(.secondary) }
            #if os(macOS)
            if let shortcut { Text(shortcut).font(.caption).opacity(0.75).accessibilityHidden(true) }
            #endif
        }
        .padding(.horizontal, 11).padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func row(_ chat: Conversation) -> some View {
        let titleColor: Color = colorScheme == .dark ? .white : .primary
        let selected = selecting ? selection.contains(chat.id) : chat.id == store.currentID
        let pending = chat.id == store.activeID
        return Button {
            if selecting {
                searching = false
                selection.formSymmetricDifference([chat.id])
            } else {
                navigate(.chat(chat.id))
            }
        } label: {
            HStack(spacing: 9) {
                if selecting {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selected ? Color.deskBlue : Color.secondary)
                        .accessibilityHidden(true)
                }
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
        #if os(iOS)
        .buttonStyle(HistoryRowStyle())
        #endif
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            if !selecting {
                Button("重命名", systemImage: "pencil") { rename(chat) }
                Button("删除", systemImage: "trash", role: .destructive) { confirmDeletion([chat.id]) }
            }
        }
    }

    private func rename(_ chat: Conversation) {
        target = chat.id
        name = chat.title
        renaming = true
    }
}

#if os(iOS)
// A plain button can still fire when a horizontal drag ends inside its wide label.
private struct HistoryRowStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onTapGesture { configuration.trigger() }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { configuration.trigger() }
    }
}
#endif
