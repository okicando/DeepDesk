import SwiftUI
import UniformTypeIdentifiers
import DeepDeskCore

struct ComposerView: View {
    @Environment(Workspace.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    let model: String
    @Binding var thinking: Bool
    var editing: FocusState<Bool>.Binding
    @State private var picker = false
    @State private var reading = false
    @State private var preview: DraftReview?
    @State private var original: String?
    @State private var redacted: String?

    private var busy: Bool { store.activeID != nil }
    private var canSend: Bool {
        !reading && !busy && !store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 9) {
            VStack(spacing: 12) {
                HStack(alignment: .top, spacing: 8) {
                    PromptField(text: $store.draft, editing: editing, send: send)
                    if !store.draft.isEmpty {
                        Button {
                            preview = DraftReview(title: "编辑草稿", detail: "修改仅保留在当前草稿中。", text: store.draft)
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 23, height: 24)
                        }
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("展开编辑").help("展开编辑草稿")
                    }
                }
                .padding(.horizontal, 5)
                if reading {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("正在本机提取文字…").font(.footnote)
                        Spacer()
                    }
                }
                HStack(spacing: 8) {
                    tool("导入文件", symbol: "paperclip") { picker = true }
                        .disabled(reading)
                    if let original, store.draft == redacted {
                        tool("撤销脱敏", symbol: "arrow.uturn.backward") {
                            store.draft = original
                            self.original = nil
                            redacted = nil
                        }
                    } else {
                        tool("本机脱敏", symbol: "checkmark.shield") { reviewRedaction() }
                            .disabled(store.draft.isEmpty || reading)
                    }
                    Button {
                        thinking.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "brain.head.profile")
                            if !typeSize.isAccessibilitySize { Text("深度思考").lineLimit(1) }
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 11)
                        .frame(minHeight: 34)
                        .foregroundStyle(thinking ? Color.deskBlue : Color.secondary)
                        .background(thinking ? Color.deskBlue.opacity(0.11) : Color.primary.opacity(0.05), in: Capsule())
                    }
                    .accessibilityLabel("深度思考")
                    .accessibilityValue(thinking ? "已开启" : "已关闭")
                    .help("切换深度思考")
                    Spacer(minLength: 0)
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
            #if os(macOS)
            if editing.wrappedValue && store.draft.count <= 500 {
                Text("Enter 发送 · Shift + Enter 换行 · 请先脱敏").font(.caption).foregroundStyle(.secondary)
            } else { privacyHint }
            #else
            privacyHint
            #endif
        }
        .onChange(of: store.draft) { _, value in
            if redacted != value { original = nil; redacted = nil }
        }
        .fileImporter(isPresented: $picker,
                      allowedContentTypes: [.pdf, .plainText, .commaSeparatedText, UTType(filenameExtension: "md") ?? .plainText]) { result in
            let id = store.currentID
            reading = true
            Task {
                defer { reading = false }
                do {
                    let input = try result.get()
                    let text = try await DocumentReader.read(input)
                    guard id == store.currentID else { return }
                    preview = DraftReview(title: "导入材料", detail: "仅在本机提取文字，未上传文件。请核对表格和页码，确认后追加到草稿。", text: text, kind: .append)
                } catch {
                    if id == store.currentID, (error as? CocoaError)?.code != .userCancelled {
                        store.errorMessage = error.localizedDescription
                    }
                }
            }
        }
        .sheet(item: $preview) { review in
            ReviewSheet(review: review) { value in
                switch review.kind {
                case .edit: store.draft = value
                case .append:
                    store.draft += (store.draft.isEmpty ? "" : "\n\n") + "【材料】\n" + value
                case .redact:
                    original = store.draft
                    redacted = value
                    store.draft = value
                }
            }
        }
    }

    private var privacyHint: some View {
        Text(store.draft.count > 500
             ? "草稿 \(store.draft.count.formatted()) 字符 · 发送前请复核敏感信息"
             : "直连 DeepSeek · 请先脱敏并核实重要信息")
            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }

    private func send() {
        guard canSend else { return }
        #if os(macOS)
        guard !PromptField.composing else { return }
        #else
        editing.wrappedValue = false
        #endif
        store.send(model: model, thinking: thinking)
    }

    private func tool(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium))
                .frame(width: 35, height: 38).contentShape(Rectangle())
        }
        .foregroundStyle(.secondary).help(title).accessibilityLabel(title)
    }

    private func reviewRedaction() {
        let result = Redaction(store.draft)
        guard result.count > 0 else {
            store.errorMessage = "未识别出常见的邮箱、手机号、身份证号或银行卡号。请继续人工检查姓名、地址、机构和业务信息。"
            return
        }
        preview = DraftReview(title: "脱敏预览", detail: "已在本机替换 \(result.count) 处疑似敏感信息。可能有遗漏或误判，请检查姓名、机构和金额。", text: result.text, kind: .redact)
    }
}

private struct DraftReview: Identifiable {
    enum Kind { case edit, append, redact }
    let id = UUID()
    let title: String
    let detail: String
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
                Text(review.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
                    Button(review.kind == .append ? "加入草稿" : "应用") { apply(value); dismiss() }
                }
            }
        }
        .onAppear { value = review.text }
        #if os(macOS)
        .frame(width: 610, height: 520)
        #endif
    }
}
