import SwiftUI
import DeepDeskCore

struct HomeView: View {
    let compact: Bool
    let apply: (String) -> Void

    var body: some View {
        #if os(macOS)
        Spacer(minLength: 0)
        HomeHeader(compact: compact).padding(.bottom, 18)
        #else
        GeometryReader { viewport in
            ScrollView {
                VStack(spacing: 30) {
                    HomeHeader(compact: compact)
                    TemplateGrid(apply: apply).frame(maxWidth: 440)
                }
                .padding(compact ? 20 : 32)
                .frame(maxWidth: .infinity, minHeight: viewport.size.height)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
        }
        #endif
    }
}

private struct HomeHeader: View {
    @Environment(Workspace.self) private var store
    let compact: Bool

    var body: some View {
        VStack(spacing: 12) {
            Mark(size: compact ? 60 : 68)
                .shadow(color: .deskBlue.opacity(0.16), radius: 12, y: 6)
            Text("DeepDesk")
                .font(.system(size: compact ? 30 : 34, weight: .bold, design: .rounded))
                .accessibilityAddTraits(.isHeader)
            if !store.configured {
                Button { store.showSettings = true } label: {
                    Label("配置 API Key", systemImage: "key.fill")
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .foregroundStyle(Color.deskBlue)
                        .background(Color.deskBlue.opacity(0.09), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("配置 DeepSeek API Key")
                .accessibilityIdentifier("configureKey")
            }
        }
    }
}

struct TemplateGrid: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let apply: (String) -> Void

    private var columns: Int {
        #if os(macOS)
        4
        #else
        typeSize >= .xxLarge ? 1 : 2
        #endif
    }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
            ForEach(OfficeTemplate.allCases, id: \.self) { template in
                Button { apply(template.prompt) } label: {
                    HStack(spacing: 9) {
                        Image(systemName: template.symbol)
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(template.color)
                            .frame(width: 22)
                            .accessibilityHidden(true)
                        Text(template.rawValue).font(.body.weight(.medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .padding(.vertical, 2)
                    .background(Color.sheetSurface.opacity(0.86), in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.09)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private extension OfficeTemplate {
    var symbol: String {
        switch self {
        case .contract: "doc.text.magnifyingglass"
        case .report: "chart.xyaxis.line"
        case .timeline: "building.columns"
        case .meeting: "list.bullet.clipboard"
        }
    }

    var color: Color {
        switch self {
        case .contract: .deskBlue
        case .report: Color(red: 0.03, green: 0.60, blue: 0.49)
        case .timeline: .indigo
        case .meeting: .orange
        }
    }
}
