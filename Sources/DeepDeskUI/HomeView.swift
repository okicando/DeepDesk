import SwiftUI
import DeepDeskCore

private struct Template: Identifiable {
    let kind: OfficeTemplate
    let hint: String
    let symbol: String
    let color: Color
    var id: String { kind.rawValue }

    static let all: [Template] = [
        .init(kind: .contract, hint: "核对条款与风险", symbol: "doc.text.magnifyingglass", color: .deskBlue),
        .init(kind: .report, hint: "追踪指标与异常", symbol: "chart.xyaxis.line", color: Color(red: 0.03, green: 0.60, blue: 0.49)),
        .init(kind: .timeline, hint: "整理时间线与证据", symbol: "building.columns", color: .indigo),
        .init(kind: .meeting, hint: "提炼决议与待办", symbol: "list.bullet.clipboard", color: .orange)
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
                            Button { apply(template.kind.prompt) } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Image(systemName: template.symbol).font(.system(size: 21, weight: .medium))
                                            .foregroundStyle(template.color).frame(height: 26)
                                        Spacer()
                                        Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary)
                                    }.padding(.bottom, 5)
                                    Text(template.kind.rawValue).font(.headline)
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
