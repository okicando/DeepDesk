import DeepDeskCore
import SwiftUI

struct TranscriptView: View {
    let chat: Conversation
    let pending: Bool
    let retry: () -> Void
    @State private var followsReply = true
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        GeometryReader { viewport in
            let compact = viewport.size.width < 540
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 32) {
                        ForEach(chat.turns) { turn in
                            let last = turn.id == chat.turns.last?.id
                            ExchangeView(turn: turn, compact: compact, pending: pending && last,
                                         retry: last && (!turn.question.isEmpty || !turn.files.isEmpty) ? retry : nil,
                                         onExpand: { followsReply = false })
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
                            Color.clear.onChange(of: frame, initial: true) { previous, current in
                                let previousHeight = contentHeight
                                contentHeight = current.height
                                // A growing reply moves the bottom edge. Scrolling back
                                // to read moves the top edge down, so stop following.
                                if current.maxY <= viewport.size.height + 24 {
                                    followsReply = true
                                } else if current.minY > previous.minY + 1 {
                                    followsReply = false
                                }
                                if pending, followsReply, current.height > viewport.size.height, current.height > previousHeight {
                                    proxy.scrollTo("end", anchor: .bottom)
                                }
                            }
                        }
                    }
                }
                .defaultScrollAnchor(.bottom)
                .coordinateSpace(name: chat.id)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: chat.turns.last?.id) {
                    followsReply = true
                    if contentHeight > viewport.size.height { proxy.scrollTo("end", anchor: .bottom) }
                }
                .onChange(of: viewport.size.height) {
                    if followsReply && contentHeight > viewport.size.height { proxy.scrollTo("end", anchor: .bottom) }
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
    let onExpand: () -> Void
    @State private var expandedQuestion = false
    @State private var showSources = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            question
            HStack(spacing: 9) {
                Mark(size: 26)
                Text(modelName(turn.model))
                    .font(.subheadline.weight(.semibold))
                if pending {
                    ProgressView().controlSize(.small)
                    if !turn.answer.isEmpty || (!turn.thinking && turn.reasoning.isEmpty && turn.webSteps.isEmpty) {
                        Text("正在生成").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            ThinkingView(turn: turn, pending: pending, showSources: { showSources = true }, onExpand: onExpand)
            if !turn.answer.isEmpty {
                AnswerView(text: turn.answer, citations: turn.webCitations)
            }
            if !pending {
                if let activity = WebActivity.summary(for: turn) {
                    Label(activity, systemImage: "globe")
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("webActivity")
                }
                let references = turn.webReferences
                if !references.isEmpty {
                    Button { showSources = true } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "globe")
                            Text(WebActivity.sourcesLabel(references))
                            Image(systemName: "chevron.right").font(.caption2)
                        }
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 12).frame(minHeight: 32)
                        .background(.primary.opacity(0.045), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("webSources")
                }
                if let notice = turn.notice {
                    Label(notice, systemImage: "info.circle")
                        .font(.callout).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    if retry != nil && (!store.configured || notice.contains("密钥") || notice.contains("余额")) {
                        Button("API Key 与余额") { store.showSettings = true }
                            .buttonStyle(.borderless)
                    }
                }
                if !turn.answer.isEmpty || retry != nil || turn.usage != nil {
                    actions
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $showSources) { WebSourcesView(turn: turn) }
    }

    private var question: some View {
        let long = turn.question.utf8.count > 960 || turn.question.prefix(960).filter(\.isNewline).count >= 8
        return VStack(alignment: .trailing, spacing: 3) {
            if !turn.files.isEmpty { SentFilesView(files: turn.files) }
            if !turn.question.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: turn.question)
                        .lineSpacing(4)
                        .lineLimit(long && !expandedQuestion ? 7 : nil)
                        .textSelection(.enabled)
                    if long {
                        Button(expandedQuestion ? "收起" : "展开") { expandedQuestion.toggle() }
                            .font(.callout).buttonStyle(.borderless)
                            .accessibilityLabel(expandedQuestion ? "收起提问" : "展开完整提问")
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(Color.deskBlue.opacity(0.105), in: RoundedRectangle(cornerRadius: 18))
            } else if turn.files.isEmpty {
                Text("附件已移除").font(.callout).foregroundStyle(.secondary)
            }
            if let time = turn.requestTime, RequestTime.asksForClock(turn.question) {
                VStack(alignment: .trailing, spacing: 3) {
                    Text("发送时设备时间  \(time.localTimestamp)  \(time.offset)")
                        .accessibilityIdentifier("deviceClock")
                    if time.localTimestamp != time.beijingTimestamp {
                        Text("北京时间  \(time.beijingTimestamp)")
                    }
                }
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
                .padding(.top, 4)
            }
            if !turn.question.isEmpty {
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
                .font(.callout)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.leading, compact ? 32 : 100)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var actions: some View {
        HStack(spacing: 6) {
            if !turn.answer.isEmpty {
                CopyTextButton(title: "复制回答", text: turn.answer)
            }
            if let retry {
                Button(action: retry) {
                    Label("重新生成", systemImage: "arrow.clockwise")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 30, minHeight: 28)
                        .contentShape(Rectangle())
                }
                .help("重新生成")
                .disabled(store.activeID != nil)
            }
            Spacer(minLength: 0)
            if let usage = turn.usage {
                UsageButton(usage: usage, time: turn.requestTime)
            }
        }
        .font(.callout)
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }
}

// Tool declarations, actual tool activity and cited URLs are separate evidence.
enum WebActivity {
    static func summary(for turn: Turn) -> String? {
        guard turn.webMode != .off, turn.notice == nil, !turn.answer.isEmpty else { return nil }
        let calls = turn.webSteps.flatMap(\.calls)
        // The expandable timeline already lists each call, including empty results and failures.
        if !calls.isEmpty {
            if !turn.reasoning.isEmpty, calls.allSatisfy({ $0.status == "failed" }) {
                return turn.webMode == .readLinks ? "链接读取失败" : "联网失败"
            }
            return nil
        }
        if let tools = turn.usage?.serverToolUse {
            var entries: [String] = []
            if tools.toolSearch > 0 { entries.append("搜索 \(tools.toolSearch) 次") }
            if tools.toolFetch > 0 { entries.append("网页读取 \(tools.toolFetch) 次") }
            if tools.toolImageSearch > 0 { entries.append("图片搜索 \(tools.toolImageSearch) 次") }
            if !entries.isEmpty { return entries.joined(separator: " · ") }
        }
        return turn.webMode == .smart ? "智能搜索 · 本轮无搜索记录" : "只读链接 · 本轮无读取记录"
    }

    static func sourcesLabel(_ references: [WebReference]) -> String {
        let cited = references.filter(\.isCited).count
        return "网页 \(references.count) · " + (cited > 0 ? "引用 \(cited)" : "未引用")
    }
}

private struct UsageButton: View {
    let usage: DeepSeekUsage
    let time: RequestTime?
    @State private var showingDetails = false

    var body: some View {
        let detail = "输入 \(usage.promptTokens.formatted()) · 输出 \(usage.completionTokens.formatted())"
        Button { showingDetails = true } label: {
            HStack(spacing: 4) {
                Text("\(usage.totalTokens.formatted()) tokens")
                Image(systemName: "chevron.down").imageScale(.small)
            }
            .font(.caption.monospacedDigit())
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .help(detail)
        .accessibilityLabel("Token 用量")
        .accessibilityValue("共 \(usage.totalTokens.formatted())，\(detail)")
        .popover(isPresented: $showingDetails) {
            Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    Text("输入")
                    Text(usage.promptTokens.formatted())
                }
                GridRow {
                    Text("输出")
                    Text(usage.completionTokens.formatted())
                }
                if let time {
                    GridRow { Text("发送时间"); Text(time.localTimestamp) }
                    GridRow { Text("设备时区"); Text(time.offset) }
                }
                if let web = usage.serverToolUse {
                    if web.toolSearch > 0 {
                        GridRow { Text("搜索"); Text("\(web.toolSearch) 次") }
                    }
                    if web.toolFetch > 0 {
                        GridRow { Text("网页读取"); Text("\(web.toolFetch) 次") }
                    }
                    if web.toolImageSearch > 0 {
                        GridRow { Text("图片搜索"); Text("\(web.toolImageSearch) 次") }
                    }
                }
            }
            .font(.callout.monospacedDigit())
            .foregroundStyle(.primary)
            .padding()
            .presentationCompactAdaptation(.popover)
        }
    }
}
