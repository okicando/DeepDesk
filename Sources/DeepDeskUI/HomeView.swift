import SwiftUI
import DeepDeskCore

private struct Template: Identifiable {
    let title: String
    let hint: String
    let symbol: String
    let color: Color
    let prompt: String
    var id: String { title }

    static let all: [Template] = [
        .init(title: "合同审阅", hint: "核对条款与风险", symbol: "doc.text.magnifyingglass", color: .deskBlue,
              prompt: "请从我方角度审阅以下合同。先询问缺失的签约立场和适用法域，再按风险排序，列出条款原文、潜在影响、建议改写和待确认事项。\n\n"),
        .init(title: "财报分析", hint: "追踪指标与异常", symbol: "chart.xyaxis.line", color: Color(red: 0.03, green: 0.60, blue: 0.49),
              prompt: "请分析以下财务资料，列出报告期、币种、单位和口径，比较收入、利润与经营现金流，展示计算过程并标注数据来源。将异常和待核实的原因分开列出。\n\n"),
        .init(title: "案情梳理", hint: "整理时间线与证据", symbol: "building.columns", color: .indigo,
              prompt: "请按时间整理以下案情，列出各方主张、争议焦点、对应证据与材料缺口，区分已证实的事实和当事人陈述，不推定缺失的事实。\n\n"),
        .init(title: "会议纪要", hint: "提炼决议与待办", symbol: "list.bullet.clipboard", color: .orange,
              prompt: "请将以下会议记录整理为讨论要点、已定事项、未决问题和行动清单。逐项标明负责人和截止时间，未明确的内容标注为待确认。\n\n")
    ]
}

struct HomeView: View {
    @Environment(Workspace.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    let compact: Bool
    let apply: (String) -> Void

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: compact ? 26 : 32) {
                    VStack(spacing: 12) {
                        Mark(size: compact ? 64 : 72)
                            .shadow(color: .deskBlue.opacity(0.20), radius: 14, y: 7)
                        Text("DeepDesk").font(.system(size: compact ? 32 : 36, weight: .bold, design: .rounded))
                        if !store.configured {
                            Button { store.showSettings = true } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "key.fill")
                                    Text("配置 DeepSeek API Key")
                                    Image(systemName: "chevron.right").font(.caption2.bold())
                                }
                                .font(.callout.weight(.medium)).padding(.horizontal, 14).padding(.vertical, 8)
                                .foregroundStyle(Color.deskBlue).background(Color.deskBlue.opacity(0.09), in: Capsule())
                            }
                            .buttonStyle(.plain).accessibilityIdentifier("configureKey")
                        } else {
                            Text("选择一项工作，或直接提问").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12),
                                             count: typeSize.isAccessibilitySize || geo.size.width < 350 ? 1 : 2), spacing: 12) {
                        ForEach(Template.all) { template in
                            Button { apply(template.prompt) } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Image(systemName: template.symbol).font(.system(size: 21, weight: .medium))
                                            .foregroundStyle(template.color).frame(height: 26)
                                        Spacer()
                                        Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary)
                                    }.padding(.bottom, 5)
                                    Text(template.title).font(.headline)
                                    Text(template.hint).font(.subheadline).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(compact ? 15 : 18)
                                .background(Color.sheetSurface.opacity(0.86), in: RoundedRectangle(cornerRadius: 18))
                                .overlay(RoundedRectangle(cornerRadius: 18).stroke(.primary.opacity(0.085)))
                                .shadow(color: .black.opacity(0.025), radius: 6, y: 3)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: 540)
                }
                .padding(.horizontal, compact ? 20 : 32)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
        }
    }
}
