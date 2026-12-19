import SwiftUI
import DeepDeskCore

struct WebSourcesView: View {
    @Environment(\.dismiss) private var dismiss
    let turn: Turn

    var body: some View {
        let references = turn.webReferences
        let cited = references.filter(\.isCited)
        NavigationStack {
            List {
                section("回答引用", cited)
                section(cited.isEmpty ? "联网结果" : "其他网页", references.filter { !$0.isCited })
            }
            .listStyle(.plain)
            .overlay {
                if references.isEmpty {
                    ContentUnavailableView("暂无来源", systemImage: "globe")
                }
            }
            .navigationTitle("网页来源")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 540, minHeight: 380, idealHeight: 560)
        #else
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #endif
    }

    @ViewBuilder
    private func section(_ title: String, _ references: [WebReference]) -> some View {
        if !references.isEmpty {
            Section(title) {
                ForEach(references) { reference in
                    Link(destination: reference.url) {
                        HStack(alignment: .top, spacing: 10) {
                            Group {
                                if let number = reference.number { Text("\(number)").monospacedDigit() }
                                else { Image(systemName: "globe") }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.deskBlue)
                            .frame(minWidth: 24, minHeight: 24)
                            .background(Color.deskBlue.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))

                            VStack(alignment: .leading, spacing: 5) {
                                Text(verbatim: reference.title)
                                    .font(.body.weight(.medium)).foregroundStyle(.primary)
                                    .lineLimit(3)
                                if let snippet = reference.snippet {
                                    Text(verbatim: snippet).font(.callout).lineLimit(3)
                                }
                                let host = reference.url.host ?? reference.url.absoluteString
                                HStack(spacing: 6) {
                                    Text(verbatim: host).truncationMode(.middle).layoutPriority(1)
                                    if let site = reference.siteName, site != host {
                                        Text("·")
                                        Text(verbatim: site)
                                    }
                                }
                                .font(.caption).lineLimit(1)
                                if let day = reference.publicationDate {
                                    Text("发布于 \(day)").font(.caption)
                                }
                            }
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "arrow.up.right")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(reference.url.absoluteString)
                }
            }
        }
    }
}
