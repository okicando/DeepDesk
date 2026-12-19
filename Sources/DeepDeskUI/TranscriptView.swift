import DeepDeskCore
import SwiftUI

struct TranscriptView: View {
    let chat: Conversation
    let pending: Bool
    let retry: () -> Void
    @State private var followsReply = true

    var body: some View {
        GeometryReader { viewport in
            let compact = viewport.size.width < 540
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 32) {
                        ForEach(chat.turns) { turn in
                            let last = turn.id == chat.turns.last?.id
                            ExchangeView(turn: turn, compact: compact, pending: pending && last,
                                         retry: last ? retry : nil)
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .frame(maxWidth: 760)
                    .padding(.horizontal, compact ? 18 : 34)
                    .padding(.top, 24)
                    .frame(maxWidth: .infinity)
                    .background {
                        GeometryReader { content in
                            let frame = content.frame(in: .named(chat.id))
                            Color.clear.onChange(of: frame) { previous, current in
                                // A growing reply moves the bottom edge. Scrolling back
                                // to read moves the top edge down, so stop following.
                                if current.maxY <= viewport.size.height + 24 {
                                    followsReply = true
                                } else if current.minY > previous.minY + 1 {
                                    followsReply = false
                                }
                                if followsReply, current.height > previous.height {
                                    proxy.scrollTo("end", anchor: .bottom)
                                }
                            }
                        }
                    }
                }
                .coordinateSpace(name: chat.id)
                .scrollDismissesKeyboard(.interactively)
                .onAppear { proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: chat.turns.last?.id) {
                    followsReply = true
                    proxy.scrollTo("end", anchor: .bottom)
                }
                .onChange(of: viewport.size.height) {
                    if followsReply { proxy.scrollTo("end", anchor: .bottom) }
                }
                .overlay(alignment: .bottom) {
                    if !followsReply {
                        Button {
                            followsReply = true
                            proxy.scrollTo("end", anchor: .bottom)
                        } label: {
                            Image(systemName: "arrow.down").font(.body.weight(.medium))
                                .frame(width: 38, height: 38)
                                .background(.regularMaterial, in: Circle())
                                .overlay(Circle().strokeBorder(.primary.opacity(0.1)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("跳至最新回复")
                        .help("跳至最新回复")
                        .padding(.bottom, 8)
                    }
                }
            }
        }
    }
}

private struct ExchangeView: View {
    @Environment(Workspace.self) private var store
    let turn: Turn
    let compact: Bool
    let pending: Bool
    let retry: (() -> Void)?
    @State private var expandedQuestion = false
    @State private var expandedThought = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            question
            HStack(spacing: 9) {
                Mark(size: 26)
                Text(modelName(turn.model))
                    .font(.subheadline.weight(.semibold))
                if pending {
                    ProgressView().controlSize(.small)
                    Text(turn.thinking && turn.answer.isEmpty ? "正在思考" : "正在生成")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !turn.reasoning.isEmpty {
                DisclosureGroup(isExpanded: $expandedThought) {
                    Text(verbatim: turn.reasoning)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .lineSpacing(4)
                        .padding(.top, 6)
                } label: {
                    Label("思考过程", systemImage: "brain")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(12)
                .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
            }
            if !turn.answer.isEmpty {
                AnswerView(text: turn.answer)
            }
            if !pending {
                if let notice = turn.notice {
                    Label(notice, systemImage: "info.circle")
                        .font(.callout).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    if retry != nil && (!store.configured || notice.contains("密钥") || notice.contains("余额")) {
                        Button("API Key 与余额") { store.showSettings = true }
                            .buttonStyle(.borderless)
                    }
                }
                actions
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var question: some View {
        let long = turn.question.utf8.count > 960 || turn.question.prefix(960).filter(\.isNewline).count >= 8
        return VStack(alignment: .trailing, spacing: 3) {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: turn.question)
                    .lineSpacing(4)
                    .lineLimit(long && !expandedQuestion ? 7 : nil)
                    .textSelection(.enabled)
                if long {
                    Button(expandedQuestion ? "收起提问" : "展开完整提问") { expandedQuestion.toggle() }
                        .font(.caption).buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(Color.deskBlue.opacity(0.105), in: RoundedRectangle(cornerRadius: 18))
            HStack(spacing: 6) {
                Button {
                    if !store.draft.isEmpty { store.draft += "\n" }
                    store.draft += turn.question
                } label: {
                    Image(systemName: "square.and.pencil").frame(width: 30, height: 30)
                }
                .help("将提问追加到输入框")
                .accessibilityLabel("将提问追加到输入框")
                CopyTextButton(title: "复制提问", text: turn.question)
            }
            .labelStyle(.iconOnly)
            .font(.callout)
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(.leading, compact ? 32 : 100)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var actions: some View {
        HStack(spacing: 12) {
            if !turn.answer.isEmpty {
                CopyTextButton(title: "复制", text: turn.answer)
            }
            if let retry {
                Button(action: retry) { Label("重新生成", systemImage: "arrow.clockwise") }
                    .disabled(store.activeID != nil)
            }
            Spacer(minLength: 0)
            if let usage = turn.usage {
                let detail = "输入 \(usage.promptTokens.formatted()) · 输出 \(usage.completionTokens.formatted())"
                ViewThatFits(in: .horizontal) {
                    Text("\(detail) · 共 \(usage.totalTokens.formatted()) tokens")
                    Text("\(usage.totalTokens.formatted()) tokens")
                }
                .font(.caption.monospacedDigit())
                .help(detail)
                .accessibilityLabel(detail + " tokens")
            }
        }
        .font(.callout)
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }
}
