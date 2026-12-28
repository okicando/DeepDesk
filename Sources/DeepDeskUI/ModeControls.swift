import SwiftUI
import DeepDeskCore

struct ModeControls: View {
    let supportsWeb: Bool
    @Binding var thinking: Bool
    @Binding var web: WebMode
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !size.isAccessibilitySize {
                controls(labels: true, icons: true)
                controls(labels: true, icons: false)
            }
            controls(labels: false, icons: true)
        }
    }

    private func controls(labels: Bool, icons: Bool) -> some View {
        HStack(spacing: 7) {
            Button { thinking.toggle() } label: {
                content("深度思考", icon: "atom", labels: labels, icons: icons)
            }
            .accessibilityLabel("深度思考")
            .accessibilityIdentifier("thinkingToggleButton")
            .help("深度思考")
            .modeStyle(enabled: thinking)

            Button { web = web == .smart ? .off : .smart } label: {
                content("智能搜索", icon: "globe", labels: labels, icons: icons)
            }
            .accessibilityLabel("智能搜索")
            .accessibilityIdentifier("webToggle")
            .help(supportsWeb ? "智能搜索" : "智能搜索仅支持 DeepSeek Flash")
            .modeStyle(enabled: web == .smart)
            .disabled(!supportsWeb)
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
        .padding(.horizontal, labels ? 8 : 0)
        .contentShape(Rectangle())
    }
}

private extension View {
    func modeStyle(enabled: Bool) -> some View {
        foregroundStyle(enabled ? Color.deskBlue : Color.secondary)
            .background(enabled ? Color.deskBlue.opacity(0.10) : Color.primary.opacity(0.035), in: Capsule(style: .circular))
            .overlay(Capsule(style: .circular).strokeBorder(enabled ? Color.deskBlue.opacity(0.35) : Color.primary.opacity(0.12)))
            .accessibilityValue(enabled ? "已开启" : "已关闭")
    }
}
