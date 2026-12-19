import DeepDeskCore
import SwiftUI

/// The automatic preview follows the stream. A deliberate tap belongs to this
/// turn and survives subsequent tokens, including the first token of the answer.
struct ThinkingTimeline {
    enum Disclosure { case automatic, expanded, collapsed }
    enum Row {
        case thought(String)
        case tools([WebCall])
    }

    let turn: Turn
    let pending: Bool
    let disclosure: Disclosure

    var live: Bool { pending && turn.answer.isEmpty }
    var hasDetails: Bool {
        !turn.reasoning.isEmpty || turn.webSteps.contains { !$0.calls.isEmpty }
    }
    var visible: Bool { (live && turn.thinking) || hasDetails }
    var preview: Bool { live && disclosure == .automatic }
    var expanded: Bool { hasDetails && (preview || disclosure == .expanded) }

    var title: String {
        if !live && !turn.reasoning.isEmpty {
            if turn.answer.isEmpty { return "思考已中断" }
            guard let seconds = turn.thinkingSeconds else { return "已思考" }
            return "已思考（用时 \(seconds) 秒）"
        }
        let calls = turn.webSteps.flatMap(\.calls)
        if live {
            if let active = calls.last(where: { $0.status == "in_progress" }) {
                switch active.action.type {
                case "search": return "正在搜索"
                case "find_in_page": return "正在查找页内内容"
                case "read_link": return "正在阅读链接"
                default: return "正在浏览网页"
                }
            }
            return turn.thinking || !turn.reasoning.isEmpty ? "正在思考" : "正在整理资料"
        }
        if turn.answer.isEmpty { return "联网已中断" }
        if calls.allSatisfy({ $0.status == "failed" }) { return "联网失败" }
        return calls.allSatisfy { $0.action.type == "read_link" } ? "已阅读链接" : "联网搜索"
    }

    var rows: [Row] {
        // The transport concatenates reasoning deltas across all steps. Only the
        // unassigned suffix follows the last tool. Use UTF-8 lengths to avoid
        // repeatedly splitting the full stream into grapheme clusters.
        let steps = turn.webSteps
        let assigned = steps.reduce(0) { $0 + ($1.reasoningContent?.utf8.count ?? 0) }
        let remaining = turn.reasoning.utf8.count - assigned
        var result: [Row] = []
        for step in steps {
            if let text = step.reasoningContent, !text.isEmpty { result.append(.thought(text)) }
            var calls = step.calls[...]
            while let first = calls.first {
                let action = first.action.type
                let count = action == "open_page" || action == "read_link"
                    ? calls.prefix { $0.action.type == action }.count : 1
                result.append(.tools(Array(calls.prefix(count))))
                calls = calls.dropFirst(count)
            }
        }
        if remaining > 0 {
            let text = preview ? turn.reasoning.suffix(320) : turn.reasoning[...]
            result.append(.thought(String(decoding: text.utf8.suffix(remaining), as: UTF8.self)))
        }
        guard preview else { return result }
        return result.suffix(6).map {
            if case .thought(let text) = $0 { return .thought(String(text.suffix(320))) }
            return $0
        }
    }
}

struct ThinkingView: View {
    let turn: Turn
    let pending: Bool
    let showSources: () -> Void
    var onExpand: () -> Void = {}
    @State private var disclosure = ThinkingTimeline.Disclosure.automatic
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .subheadline) private var previewHeight = 128
    @ScaledMetric(relativeTo: .subheadline) private var railWidth = 16

    var body: some View {
        let state = ThinkingTimeline(turn: turn, pending: pending, disclosure: disclosure)
        if state.visible {
            VStack(alignment: .leading, spacing: 4) {
                if state.hasDetails {
                    Button {
                        if disclosure != .expanded { onExpand() }
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                            disclosure = disclosure == .expanded ? .collapsed : .expanded
                        }
                    } label: {
                        HStack(spacing: 7) {
                            Text(state.title)
                            Image(systemName: state.preview ? "chevron.up.chevron.down" :
                                    (state.expanded ? "chevron.down" : "chevron.right"))
                                .font(.caption2.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 30)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("thinkingToggle")
                    .accessibilityValue(state.preview ? "实时预览" : (state.expanded ? "已展开" : "已收起"))
                    .accessibilityHint(disclosure == .expanded ? "收起过程" : "展开完整过程")
                } else {
                    Text(state.title).frame(minHeight: 30)
                }

                if state.expanded {
                    if state.preview {
                        timeline(state)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 6)
                            .mask(alignment: .bottom) {
                                LinearGradient(stops: [
                                    .init(color: .clear, location: 0),
                                    .init(color: .black, location: 0.16),
                                    .init(color: .black, location: 0.87),
                                    .init(color: .clear, location: 1)
                                ], startPoint: .top, endPoint: .bottom)
                                .frame(height: previewHeight)
                            }
                            .frame(maxHeight: previewHeight, alignment: .bottom)
                            .clipped()
                            .contentShape(Rectangle())
                            .accessibilityIdentifier("thinkingPreview")
                    } else {
                        timeline(state).accessibilityIdentifier("thinkingDetails")
                    }
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func timeline(_ state: ThinkingTimeline) -> some View {
        let rows = state.rows
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(rows.indices, id: \.self) { i in
                let row = rows[i]
                Group {
                    switch row {
                    case .thought(let text):
                        if state.live {
                            Text(verbatim: text).lineSpacing(4).textSelection(.enabled)
                        } else {
                            AnswerView(text: text)
                        }
                    case .tools(let calls):
                        VStack(alignment: .leading, spacing: 4) {
                            tools(calls, live: state.live)
                            if state.disclosure == .expanded, let query = Self.searchDetail(calls, live: state.live) {
                                Text(verbatim: query).textSelection(.enabled)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, railWidth + 8)
                .padding(.bottom, i == rows.count - 1 ? 0 : 10)
                .overlay(alignment: .leading) {
                    rail(row, first: i == 0, last: i == rows.count - 1)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
            }
        }
        .font(.subheadline)
    }

    private func rail(_ row: ThinkingTimeline.Row, first: Bool, last: Bool) -> some View {
        let line = Rectangle().fill(.secondary.opacity(0.35)).frame(width: 1)
        return VStack(spacing: 0) {
            switch row {
            case .thought:
                line.frame(height: railWidth * 0.30).opacity(first ? 0 : 1)
                Circle().fill(.secondary.opacity(0.65)).frame(width: 5, height: 5).padding(.vertical, 3)
            case .tools(let calls):
                let action = calls.first?.action.type
                Image(systemName: action == "search" ? "magnifyingglass" : action == "find_in_page"
                      ? "text.magnifyingglass" : "globe")
                    .font(.footnote).frame(height: railWidth * 1.35)
            }
            line.padding(.bottom, last ? railWidth * 0.45 : 0)
        }
        .frame(width: railWidth)
    }

    @ViewBuilder
    private func tools(_ calls: [WebCall], live: Bool) -> some View {
        let hosts = calls.filter { $0.status == "completed" }
            .flatMap { ($0.sources ?? []) + [$0.page].compactMap { $0 } }
            .compactMap { WebReference.destination($0.url)?.host }
        let caption = Self.toolCaption(calls, live: live)
        if hosts.isEmpty {
            Text(verbatim: caption).lineLimit(disclosure == .expanded ? nil : 2)
        } else {
            Button(action: showSources) {
                HStack(spacing: 6) {
                    Text(verbatim: caption)
                    siteMarks(hosts)
                    Image(systemName: "chevron.right").font(.caption2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("查看网页来源")
        }
    }

    private nonisolated static func searchTerms(_ call: WebCall) -> String? {
        guard call.action.type == "search", let queries = call.action.queries else { return nil }
        let terms = queries.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: "、")
        return terms.isEmpty ? nil : terms
    }

    // In progress the caption already contains the query. Keep it available after completion.
    nonisolated static func searchDetail(_ calls: [WebCall], live: Bool) -> String? {
        guard let call = calls.first, !(live && call.status == "in_progress"),
              let terms = searchTerms(call) else { return nil }
        return "搜索词  " + terms
    }

    nonisolated static func toolCaption(_ calls: [WebCall], live: Bool) -> String {
        guard let call = calls.first else { return "" }
        let action = call.action.type
        let completed = calls.filter { $0.status == "completed" }
        let failed = calls.filter { $0.status == "failed" }
        if completed.count + failed.count < calls.count {
            guard live else { return "操作已中断" }
            switch action {
            case "search": return "搜索 " + (searchTerms(call) ?? "网页")
            case "find_in_page": return "页内查找 " + (call.action.pattern ?? "内容")
            default:
                let reading = action == "read_link"
                if calls.count == 1, let raw = call.action.url, let host = WebReference.destination(raw)?.host {
                    return (reading ? "阅读 " : "浏览 ") + host
                }
                return reading ? "阅读 \(calls.count) 个链接" : "浏览 \(calls.count) 个页面"
            }
        }
        if completed.isEmpty {
            switch call.error?.code {
            case "url_not_accessible": return "链接无法访问"
            case "url_not_allowed": return "不允许读取该链接"
            default: return action == "search" ? "搜索失败" : "网页操作失败"
            }
        }
        let suffix = failed.isEmpty ? "" : "，\(failed.count) 个失败"
        switch action {
        case "search":
            guard let sources = call.sources else { return "搜索完成" }
            let urls = Set(sources.compactMap { WebReference.destination($0.url) })
            if urls.isEmpty { return sources.isEmpty ? "未搜到网页" : "未返回可用网页" }
            return "搜索到 \(urls.count) 个网页"
        case "find_in_page": return "已查找 " + (call.action.pattern ?? "网页内容")
        default:
            let urls = completed.compactMap { ($0.page?.url ?? $0.action.url).flatMap(WebReference.destination) }
            let reading = action == "read_link"
            if urls.count != completed.count {
                return (reading ? "已阅读" : "已浏览") + " \(completed.count) 次" + suffix
            }
            let count = Set(urls).count
            return (reading ? "已阅读 \(count) 个链接" : "已浏览 \(count) 个页面") + suffix
        }
    }

    // Local monograms keep third-party sites from receiving background requests.
    private func siteMarks(_ hosts: [String]) -> some View {
        var seen = Set<String>()
        let sites = hosts.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
            .filter { seen.insert($0).inserted }
        return HStack(spacing: -4) {
            ForEach(0..<min(3, sites.count), id: \.self) { i in
                Text(sites[i].prefix(1).uppercased())
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 16, height: 16)
                    .background([Color.actionFill, .indigo, .teal][i], in: Circle())
                    .overlay(Circle().strokeBorder(Color.sheetSurface, lineWidth: 1))
            }
        }
        .accessibilityHidden(true)
    }
}
