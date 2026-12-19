import SwiftUI
import DeepDeskCore

/// The main buttons are one-tap switches. The adjacent menu limits a request to links.
struct ModeControls: View {
    @Binding var model: String
    @Binding var thinking: Bool
    @Binding var web: WebMode
    @State private var requested: WebMode?
    @Environment(\.dynamicTypeSize) private var size

    private var active: Bool { web != .off }
    private var name: String { web == .readLinks ? "只读链接" : "智能搜索" }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !size.isAccessibilitySize {
                controls(labels: true, icons: true)
                controls(labels: true, icons: false)
            }
            controls(labels: false, icons: true)
        }
        .alert("切换到 DeepSeek Flash？", isPresented: Binding(
            get: { requested != nil }, set: { if !$0 { requested = nil } }
        ), presenting: requested) { mode in
            Button("取消", role: .cancel) { requested = nil }
            Button("切换并开启") {
                model = "deepseek-flash"
                web = mode
                requested = nil
            }
        } message: { _ in
            Text("联网工具仅支持 Flash。")
        }
    }

    private func choose(_ mode: WebMode) {
        if mode == .off || DeepSeekClient.supportsWeb(model) {
            web = mode
        } else {
            requested = mode
        }
    }

    private func controls(labels: Bool, icons: Bool) -> some View {
        HStack(spacing: 7) {
            Button { thinking.toggle() } label: {
                content("深度思考", icon: "atom", labels: labels, icons: icons)
                    .padding(.horizontal, labels ? 8 : 0)
            }
            .accessibilityLabel("深度思考")
            .accessibilityValue(thinking ? "已开启" : "已关闭")
            .accessibilityIdentifier("thinkingToggleButton")
            .help("深度思考")
            .modeStyle(enabled: thinking)

            HStack(spacing: 0) {
                Button { choose(active ? .off : .smart) } label: {
                    content(name, icon: web == .readLinks ? "link" : "globe", labels: labels, icons: icons)
                        .padding(.leading, labels ? 8 : 0)
                        .padding(.trailing, labels ? 3 : 0)
                }
                .accessibilityLabel(name)
                .accessibilityIdentifier("webToggle")
                .accessibilityValue(active ? "已开启" : "已关闭")
                .help(active ? "关闭联网" : "智能搜索")
                Menu {
                    modeOption(.off, title: "关闭联网")
                    modeOption(.smart, title: "智能搜索")
                    modeOption(.readLinks, title: "只读链接")
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 26, height: 36)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("联网方式").accessibilityIdentifier("webOptions")
                .help("联网方式")
            }
            .modeStyle(enabled: active)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func content(_ text: String, icon: String, labels: Bool, icons: Bool) -> some View {
        HStack(spacing: 4) {
            if icons { Image(systemName: icon).imageScale(.medium) }
            if labels { Text(text).lineLimit(1) }
        }
        #if os(iOS)
        .font(.footnote.weight(.medium))
        #else
        .font(.subheadline.weight(.medium))
        #endif
        .frame(minWidth: 36, minHeight: 36)
        .contentShape(Rectangle())
    }

    private func modeOption(_ mode: WebMode, title: String) -> some View {
        Button { choose(mode) } label: {
            if web == mode { Label(title, systemImage: "checkmark") }
            else { Text(title) }
        }
    }
}

private extension View {
    func modeStyle(enabled: Bool) -> some View {
        foregroundStyle(enabled ? Color.deskBlue : Color.secondary)
            .background(enabled ? Color.deskBlue.opacity(0.10) : Color.primary.opacity(0.035), in: Capsule(style: .circular))
            .overlay(Capsule(style: .circular).strokeBorder(enabled ? Color.deskBlue.opacity(0.35) : Color.primary.opacity(0.12)))
    }
}
