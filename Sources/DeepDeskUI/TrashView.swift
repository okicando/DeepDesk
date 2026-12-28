import SwiftUI
import DeepDeskCore

@MainActor
struct TrashView: View {
    @Environment(Workspace.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @State private var confirming = false
    @State private var target: (id: UUID, title: String)?

    var body: some View {
        NavigationStack {
            Group {
                if store.trashedChats.isEmpty {
                    ContentUnavailableView("回收站为空", systemImage: "trash")
                } else {
                    List(store.trashedChats) { chat in
                        row(chat)
                    }
                }
            }
            .navigationTitle("回收站")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button("清空", role: .destructive) {
                        target = nil
                        confirming = true
                    }
                    .tint(.red)
                    .disabled(store.trashedChats.isEmpty)
                    .accessibilityIdentifier("emptyTrash")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .accessibilityIdentifier("closeTrash")
                }
            }
            .alert(target == nil ? "清空回收站？" : "彻底删除对话？", isPresented: $confirming) {
                Button("取消", role: .cancel) {}
                Button(target == nil ? "清空" : "彻底删除", role: .destructive) {
                    if let target { store.deletePermanently(target.id) }
                    else { store.emptyTrash() }
                }
            } message: {
                let subject = target.map { "「\($0.title)」" } ?? "回收站中的 \(store.trashedChats.count) 条对话"
                Text("将永久删除\(subject)及其草稿，并尝试删除关联的云端附件。此操作无法撤销。")
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 540, minHeight: 360, idealHeight: 460)
        #endif
    }

    private func row(_ chat: Conversation) -> some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: chat.title).lineLimit(2).help(chat.title)
                if let date = chat.deletedAt {
                    Text(date, format: .dateTime.year().month().day().hour().minute())
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                Button { store.restore(chat.id) } label: {
                    Text("恢复").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("restoreChat")
                Button(role: .destructive) {
                    target = (chat.id, chat.title)
                    confirming = true
                } label: {
                    Image(systemName: "trash").frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("彻底删除")
                .accessibilityIdentifier("deletePermanently")
                .help("彻底删除")
            }
            .fixedSize(horizontal: true, vertical: false)
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 5)
    }
}
