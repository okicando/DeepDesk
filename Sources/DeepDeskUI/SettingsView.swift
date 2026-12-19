import SwiftUI
import DeepDeskCore

struct SettingsView: View {
    @Environment(Workspace.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var balance: DeepSeekBalance?
    @State private var checking = false
    @State private var check: Task<Void, Never>?
    @State private var feedback: String?
    @State private var deletion: Removal?
    @State private var confirm = false
    @State private var saved = false
    @State private var discard = false

    private enum Removal { case key, history }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Link(destination: URL(string: "https://platform.deepseek.com/api_keys")!) {
                        Label("从 DeepSeek 开放平台获取密钥", systemImage: "arrow.up.right.square")
                    }
                    SecureField(store.configured ? "已保存，输入新密钥可替换" : "粘贴你的 API Key", text: $key)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .accessibilityIdentifier("api-key")
                        .onChange(of: key) { _, _ in
                            balance = nil
                            if !key.isEmpty { saved = false; feedback = nil }
                        }
                        .disabled(checking)
                    HStack {
                        Button("验证并查余额") { verify() }
                            .disabled(checking || (!store.configured && key.isEmpty))
                        if checking { ProgressView().controlSize(.small) }
                        Spacer()
                        Button("保存密钥") {
                            do {
                                try store.saveKey(key)
                                key = ""
                                saved = true
                                feedback = nil
                            } catch { feedback = error.localizedDescription }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || checking)
                    }
                    .buttonStyle(.borderless)
                    if saved {
                        Label("已保存至系统钥匙串", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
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
                        Button("移除本机密钥", role: .destructive) { deletion = .key; confirm = true }
                            .disabled(checking || store.activeID != nil)
                    }
                } header: { Text("DeepSeek API") } footer: {
                    Text("验证只查询余额。保存不会自动发送草稿，密钥仅用于直连 api.deepseek.com。")
                }
                Section {
                    Link("模型与计费说明", destination: URL(string: "https://api-docs.deepseek.com/zh-cn/quick_start/pricing/")!)
                    Link("账户与充值", destination: URL(string: "https://platform.deepseek.com/top_up")!)
                } header: { Text("费用") } footer: {
                    Text("DeepDesk 是非官方开源客户端。API 按用量由 DeepSeek 收费，发送时包含当前对话中成功完成的历史问答。")
                }
                Section {
                    Button("清除所有对话与草稿", role: .destructive) { deletion = .history; confirm = true }
                    Link("开源代码与隐私说明", destination: URL(string: "https://github.com/okicando/DeepDesk")!)
                } header: { Text("本机数据") } footer: {
                    Text("普通对话以 JSON 保存在本机，未额外加密。临时对话不会写入历史。仅发送获授权的材料，重要法律和财务结论请由专业人员复核。")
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
            } message: {
                Text("如需使用这个 API Key，请先点「保存密钥」。")
            }
            .alert(deletion == .key ? "移除本机密钥？" : "清除所有对话与草稿？", isPresented: $confirm) {
                Button("取消", role: .cancel) {}
                Button(deletion == .key ? "移除" : "清除", role: .destructive) {
                    if deletion == .key {
                        do {
                            try store.removeKey()
                            key = ""
                            balance = nil
                            saved = false
                            feedback = nil
                        } catch { feedback = error.localizedDescription }
                    } else {
                        store.clearAll()
                        dismiss()
                    }
                }
            } message: {
                Text(deletion == .key ? "不会撤销开放平台上的密钥，也不会清除对话。" : "此操作无法撤销，将停止当前生成并删除本机对话。API Key 会保留。")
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
