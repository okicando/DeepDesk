import SwiftUI
import DeepDeskCore

struct SettingsView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(Workspace.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var balance: DeepSeekBalance?
    @State private var checking = false
    @State private var check: Task<Void, Never>?
    @State private var feedback: String?
    @State private var deletion: Removal?
    @State private var confirm = false
    @State private var discard = false
    private let location = CityLocation.shared

    private enum Removal { case key, history }

    private var rowLayout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    rowLayout {
                        SecureField("API Key", text: $key, prompt: Text(store.configured ? "输入新密钥" : "API Key"))
                            .labelsHidden()
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .accessibilityIdentifier("api-key")
                            .onChange(of: key) { _, _ in
                                balance = nil
                                if !key.isEmpty { feedback = nil }
                            }
                            .disabled(checking)
                        Link(destination: URL(string: "https://platform.deepseek.com/api_keys")!) {
                            Label("获取密钥", systemImage: "arrow.up.right.square")
                        }
                        .buttonStyle(.borderless)
                    }
                    #if os(iOS)
                    .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                    #endif
                    rowLayout {
                        Button("验证并查余额") { verify() }
                            .disabled(checking || (!store.configured && key.isEmpty))
                        if checking { ProgressView().controlSize(.small) }
                        if !typeSize.isAccessibilitySize { Spacer() }
                        Button(store.configured ? "替换密钥" : "保存密钥") {
                            do {
                                try store.saveKey(key)
                                key = ""
                                feedback = nil
                            } catch { feedback = error.localizedDescription }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || checking)
                    }
                    .buttonStyle(.borderless)
                    if let balance {
                        Label(balance.isAvailable ? "账户可用" : "账户余额不足",
                              systemImage: balance.isAvailable ? "checkmark.circle" : "exclamationmark.triangle")
                        ForEach(balance.balances.indices, id: \.self) { index in
                            let item = balance.balances[index]
                            LabeledContent("可用余额", value: "\(item.totalBalance) \(item.currency)")
                        }
                    }
                    if let feedback { Text(feedback).foregroundStyle(.red) }
                    if store.configured {
                        rowLayout {
                            if key.isEmpty {
                                Label("已存入钥匙串", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("新密钥未保存").foregroundStyle(.secondary)
                            }
                            if !typeSize.isAccessibilitySize { Spacer() }
                            Button("移除本机密钥", role: .destructive) { deletion = .key; confirm = true }
                                .buttonStyle(.borderless)
                                .disabled(checking || store.activeID != nil)
                        }
                    }
                } header: { Text("DeepSeek API") } footer: {
                    Text("非官方客户端，密钥仅发送至 api.deepseek.com。")
                }
                Section {
                    Link("模型价格", destination: URL(string: "https://api-docs.deepseek.com/zh-cn/quick_start/pricing/")!)
                    Link("账户与充值", destination: URL(string: "https://platform.deepseek.com/top_up")!)
                } header: { Text("费用") } footer: {
                    Text("DeepSeek 按量计费，含本对话已完成的历史问答。")
                }
                Section {
                    Toggle("向 DeepSeek Flash 分享所在城市", isOn: Binding(
                        get: { location.enabled }, set: { location.setEnabled($0) }
                    ))
                    .accessibilityIdentifier("shareCity")
                    if let status = location.status {
                        Text(verbatim: status).foregroundStyle(.secondary)
                    }
                } header: { Text("位置") } footer: {
                    Text("使用系统大致位置。仅随提问发送城市名，获取失败时留空。")
                }
                Section {
                    Link("源码与隐私说明", destination: URL(string: "https://github.com/okicando/DeepDesk")!)
                    Button("清除所有对话与草稿", role: .destructive) { deletion = .history; confirm = true }
                } header: { Text("本机数据") } footer: {
                    Text("普通对话和草稿存于本机，未额外加密。仅发送已授权材料，重要结论请由专业人员复核。")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("设置")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        if key.isEmpty { dismiss() } else { discard = true }
                    }
                }
            }
            .interactiveDismissDisabled(!key.isEmpty)
            .alert("放弃未保存的密钥？", isPresented: $discard) {
                Button("继续编辑", role: .cancel) {}
                Button("放弃", role: .destructive) { dismiss() }
            }
            .alert(deletion == .key ? "移除本机密钥？" : "清除所有对话与草稿？", isPresented: $confirm) {
                Button("取消", role: .cancel) {}
                Button(deletion == .key ? "移除" : "清除", role: .destructive) {
                    if deletion == .key {
                        do {
                            try store.removeKey()
                            key = ""
                            balance = nil
                            feedback = nil
                        } catch { feedback = error.localizedDescription }
                    } else {
                        store.clearAll()
                        dismiss()
                    }
                }
            } message: {
                Text(deletion == .key ? "不会撤销开放平台上的密钥，也不会清除对话。" : "将停止生成并永久删除本机对话和草稿，保留 API Key。应用会尝试删除关联的云端附件。删除失败时，附件保留至服务端规定的过期时间。")
            }
        }
        #if os(macOS)
        .frame(width: 500, height: 560)
        #endif
        .onDisappear { check?.cancel(); key = "" }
    }

    private func verify() {
        guard !checking else { return }
        checking = true
        feedback = nil
        balance = nil
        check = Task {
            defer { checking = false }
            do { balance = try await store.checkBalance(using: key) }
            catch { if !Task.isCancelled { feedback = error.localizedDescription } }
        }
    }
}
