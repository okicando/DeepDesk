import SwiftUI
import DeepDeskCore

struct ComposerView: View {
    @Environment(Workspace.self) private var store
    @Binding var model: String
    @Binding var web: WebMode
    @Binding var thinking: Bool
    var editing: FocusState<Bool>.Binding
    @State private var adding = false
    @State private var preview: DraftReview?
    @State private var original: String?
    @State private var redacted: String?

    private var busy: Bool { store.activeID != nil }
    private var canSend: Bool {
        !adding && !busy && store.attachments.allSatisfy { $0.file != nil && $0.file?.expired() == false }
            && !store.editingFiles.contains { $0.expired() }
            && (!store.editingFiles.isEmpty || !store.attachments.isEmpty || !store.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        VStack(spacing: 10) {
            composer
            if adding {
                AttachmentPanel(model: $model, presented: $adding)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeInOut(duration: 0.18), value: adding)
        .onChange(of: store.editingTurnID) { _, id in
            adding = false
            preview = nil
            original = nil
            redacted = nil
            if id != nil { editing.wrappedValue = true }
        }
        .onChange(of: editing.wrappedValue) { _, focused in
            if focused && adding { editing.wrappedValue = false }
        }
    }

    private var composer: some View {
        @Bindable var store = store
        let characterCount = store.inputText.count
        return VStack(spacing: 12) {
            if store.editingTurnID != nil {
                HStack {
                    Text("修改输入").font(.subheadline.weight(.medium))
                    Spacer()
                    Button {
                        editing.wrappedValue = false
                        store.cancelEdit()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3).symbolRenderingMode(.hierarchical)
                            .frame(width: 38, height: 38).contentShape(Rectangle())
                    }
                    .accessibilityLabel("取消修改").help("取消修改")
                    .accessibilityIdentifier("cancelEdit")
                }
                .padding(.leading, 13).padding(.trailing, 3)
                .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 13))
                .padding(.horizontal, -6).padding(.top, -9)
            }
            if !store.editingFiles.isEmpty || !store.attachments.isEmpty { DraftFilesView() }
            HStack(alignment: .top, spacing: 8) {
                PromptField(text: $store.inputText, editing: editing, send: send)
                if !store.inputText.isEmpty {
                    Button {
                        preview = DraftReview(title: store.editingTurnID == nil ? "编辑草稿" : "修改输入", text: store.inputText)
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 23, height: 24)
                    }
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("展开编辑").help("展开编辑草稿")
                }
            }
            .padding(.horizontal, 5)
            if characterCount > 500 {
                Label("\(characterCount.formatted()) 字符 · 请复核敏感信息", systemImage: "shield")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 5)
            }
            HStack(spacing: 5) {
                ModeControls(supportsWeb: DeepSeekClient.supportsWeb(model), thinking: $thinking, web: $web)
                Spacer(minLength: 0)
                tool(adding ? "收起附件" : "添加附件", symbol: adding ? "xmark.circle" : "plus.circle") {
                    editing.wrappedValue = false
                    adding.toggle()
                }.accessibilityIdentifier("attachmentToggle")
                if let original, store.inputText == redacted {
                    tool("撤销脱敏", symbol: "arrow.uturn.backward") {
                        store.inputText = original
                        self.original = nil
                        redacted = nil
                    }
                } else {
                    tool("本机脱敏", symbol: "checkmark.shield") { reviewRedaction() }
                        .disabled(store.inputText.isEmpty)
                }
                if store.activeID == store.currentID {
                    Button { store.stop() } label: {
                        Image(systemName: "stop.fill").frame(width: 38, height: 38)
                            .foregroundStyle(.white).background(Color.actionFill, in: Circle())
                    }.accessibilityLabel("停止生成").help("停止生成")
                } else {
                    Button(action: send) {
                        Image(systemName: "arrow.up").font(.title3.bold()).frame(width: 38, height: 38)
                            .foregroundStyle(.white)
                            .background(Color.actionFill.opacity(canSend ? 1 : 0.40), in: Circle())
                    }
                    .disabled(!canSend)
                    .keyboardShortcut(.return, modifiers: .command)
                    .accessibilityLabel("发送").accessibilityIdentifier("send")
                    #if os(macOS)
                    .help("Enter 或 ⌘Enter 发送，⇧Enter 换行")
                    #else
                    .help("发送 ⌘↩")
                    #endif
                }
            }
        }
        .buttonStyle(.plain)
        .padding(13).padding(.top, 4)
        .background(Color.sheetSurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .stroke(editing.wrappedValue ? Color.deskBlue.opacity(0.48) : Color.primary.opacity(0.13), lineWidth: 1))
        .shadow(color: .black.opacity(0.055), radius: 12, y: 4)
        .onChange(of: store.inputText) { _, value in
            if redacted != value { original = nil; redacted = nil }
        }
        .sheet(item: $preview) { review in
            ReviewSheet(review: review) { value in
                switch review.kind {
                case .edit: store.inputText = value
                case .redact:
                    original = store.inputText
                    redacted = value
                    store.inputText = value
                }
            }
        }
    }

    private func send() {
        guard canSend else { return }
        #if os(macOS)
        guard !PromptField.composing else { return }
        #else
        editing.wrappedValue = false
        #endif
        CityLocation.shared.refreshIfNeeded()
        store.send(model: model, thinking: thinking, web: web, location: CityLocation.shared.city)
    }

    private func tool(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium))
                .frame(width: 35, height: 38).contentShape(Rectangle())
        }
        .foregroundStyle(.secondary).help(title).accessibilityLabel(title)
    }

    private func reviewRedaction() {
        let result = Redaction(store.inputText)
        guard result.count > 0 else {
            store.errorMessage = "未匹配到常见敏感信息。请手动检查姓名、地址、机构及业务信息。"
            return
        }
        preview = DraftReview(title: "脱敏预览", detail: "已替换 \(result.count) 处，仅处理输入框文字，不含附件。请核对姓名、机构和金额。", text: result.text, kind: .redact)
    }
}

private struct DraftReview: Identifiable {
    enum Kind { case edit, redact }
    let id = UUID()
    let title: String
    var detail: String? = nil
    let text: String
    var kind: Kind = .edit
}

private struct ReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let review: DraftReview
    let apply: (String) -> Void
    @State private var value = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                if let detail = review.detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                TextEditor(text: $value).font(.body).autocorrectionDisabled().padding(8)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(.secondary.opacity(0.25)))
                Text("\(value.count) 字符").font(.caption).foregroundStyle(.secondary)
            }
            .padding()
            .navigationTitle(review.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") { apply(value); dismiss() }
                }
            }
        }
        .onAppear { value = review.text }
        #if os(macOS)
        .frame(width: 610, height: 520)
        #endif
    }
}
