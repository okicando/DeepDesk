import DeepDeskCore
import SwiftUI

enum CostFormat {
    // CNY 0.02 per million makes even the eighth decimal place significant.
    static func cny(_ value: Decimal) -> String {
        value.formatted(.number.locale(Locale(identifier: "en_US_POSIX"))
            .grouping(.never).precision(.fractionLength(0...8))) + " CNY"
    }
}

struct UsageButton: View {
    let usage: DeepSeekUsage
    let cost: TokenCost?
    let time: RequestTime?
    @State private var showingDetails = false

    var body: some View {
        let summary = cost.map { "≈ " + CostFormat.cny($0.total) } ?? "费用未知"
        Button { showingDetails = true } label: {
            HStack(spacing: 4) {
                Text(verbatim: summary)
                Image(systemName: "chevron.down").imageScale(.small)
            }
            .font(.footnote.monospacedDigit())
            .frame(minHeight: 30)
            .contentShape(Rectangle())
        }
        .help("输入 \(usage.promptTokens.formatted()) · 输出 \(usage.completionTokens.formatted()) tokens")
        .accessibilityIdentifier("usageButton")
        .accessibilityLabel("本轮预估费用")
        .accessibilityValue(summary)
        #if os(iOS)
        .sheet(isPresented: $showingDetails) {
            ScrollView { details }
                .presentationDetents([.height(sheetHeight), .large])
                .presentationBackground(.background)
                .presentationDragIndicator(.visible)
        }
        #else
        .popover(isPresented: $showingDetails) {
            details.frame(width: 420)
        }
        #endif
    }

    #if os(iOS)
    private var sheetHeight: CGFloat {
        let base: CGFloat = cost == nil ? 215 : 465
        guard let web = usage.serverToolUse else { return base }
        let tools = [web.toolSearch, web.toolFetch, web.toolImageSearch].filter { $0 > 0 }
        return base + 22 * CGFloat(tools.count)
    }
    #endif

    private var details: some View {
        VStack(alignment: .leading, spacing: 16) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { title; Spacer(minLength: 0); total }
                    .lineLimit(1)
                VStack(alignment: .leading, spacing: 6) { title; total }
            }
            if let cost {
                Text(cost.period == .peak ? "按「高峰时段」价格计算" : "按「空闲时段」价格计算")
                    .font(.subheadline).foregroundStyle(Color.primary.opacity(0.7))
                VStack(spacing: 0) {
                    ChargeRow(kind: "输入", cache: "缓存命中", charge: cost.cacheHit)
                    Divider()
                    ChargeRow(kind: "输入", cache: "缓存未命中", charge: cost.cacheMiss)
                    Divider()
                    ChargeRow(kind: "输出", cache: nil, charge: cost.output)
                }
                .padding(.horizontal, 16)
                .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 18))
            } else {
                Text(usage.cacheBreakdown == nil ? "缺少有效的缓存明细" : "缺少有效的计价信息")
                    .font(.subheadline).foregroundStyle(Color.primary.opacity(0.7))
                VStack(spacing: 8) {
                    if let counts = usage.cacheBreakdown {
                        LabeledContent("缓存命中", value: "\(counts.hit.formatted()) tokens")
                        LabeledContent("缓存未命中", value: "\(counts.miss.formatted()) tokens")
                    } else {
                        LabeledContent("输入", value: "\(usage.promptTokens.formatted()) tokens")
                    }
                    LabeledContent("输出", value: "\(usage.completionTokens.formatted()) tokens")
                }
                .font(.callout.monospacedDigit())
            }
            VStack(spacing: 6) {
                if let time { LabeledContent("发送时间", value: time.localTimestamp) }
                if let web = usage.serverToolUse {
                    if web.toolSearch > 0 { LabeledContent("搜索", value: "\(web.toolSearch) 次") }
                    if web.toolFetch > 0 { LabeledContent("网页读取", value: "\(web.toolFetch) 次") }
                    if web.toolImageSearch > 0 { LabeledContent("图片搜索", value: "\(web.toolImageSearch) 次") }
                }
            }
            .font(.footnote.monospacedDigit()).foregroundStyle(Color.primary.opacity(0.7))
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 20)
        .padding(.vertical, 24)
    }

    private var title: some View {
        Label("本轮预估费用", systemImage: "yensign.circle")
            .font(.headline)
    }

    private var total: some View {
        Text(verbatim: cost.map { CostFormat.cny($0.total) } ?? "费用未知")
            .font(.title3.weight(.semibold).monospacedDigit())
            .minimumScaleFactor(0.8)
            .accessibilityIdentifier("costTotal")
    }
}

private struct ChargeRow: View {
    let kind: String
    let cache: String?
    let charge: TokenCost.Charge

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(kind).fontWeight(.semibold)
                    if let cache { Text(cache).foregroundStyle(Color.primary.opacity(0.7)) }
                }
                .frame(minWidth: 76, alignment: .leading)
                .fixedSize()
                numbers.fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text([kind, cache].compactMap { $0 }.joined(separator: " · ")).fontWeight(.semibold)
                numbers
            }
        }
        .font(.subheadline.monospacedDigit())
        .padding(.vertical, 16)
    }

    private var numbers: some View {
        VStack(spacing: 7) {
            line("单价", CostFormat.cny(charge.pricePerMillion) + " / 百万 tokens")
            line("用量", "\(charge.tokens.formatted()) tokens")
            line("金额", CostFormat.cny(charge.amount))
        }
    }

    private func line(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label).foregroundStyle(Color.primary.opacity(0.7)).fixedSize()
            Spacer(minLength: 0)
            Text(verbatim: value).multilineTextAlignment(.trailing)
        }
    }
}
