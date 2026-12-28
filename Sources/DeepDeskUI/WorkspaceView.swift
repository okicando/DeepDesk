import SwiftUI
import UniformTypeIdentifiers
import DeepDeskCore

extension Color {
    static let actionFill = Color(red: 0.16, green: 0.36, blue: 0.95)
    #if os(macOS)
    static let deskBlue = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.38, green: 0.63, blue: 1, alpha: 1)
            : NSColor(srgbRed: 0.16, green: 0.36, blue: 0.95, alpha: 1)
    })
    static let sheetSurface = Color(nsColor: .textBackgroundColor)
    #else
    static let deskBlue = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.38, green: 0.63, blue: 1, alpha: 1)
            : UIColor(red: 0.16, green: 0.36, blue: 0.95, alpha: 1)
    })
    static let sheetSurface = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .secondarySystemBackground : .systemBackground
    })
    #endif
}

struct Mark: View {
    let size: CGFloat
    var body: some View {
        Image("Mark").resizable().frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.235, style: .continuous))
            .accessibilityHidden(true)
    }
}

func modelName(_ model: String) -> String {
    model == "deepseek-v4-pro" ? "DeepSeek V4 Pro" : "DeepSeek Flash"
}

@MainActor
public struct WorkspaceView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = Workspace()
    @State private var showHistory = false
    @State private var showTrash = false
    @State private var export = false
    @State private var next: Destination?
    @State private var confirmExit = false
    @State private var retryID: UUID?
    @AppStorage("model") private var model = DeepSeekClient.models[0]
    @AppStorage("thinking") private var thinking = false
    @State private var web: WebMode = .off
    @FocusState private var editing: Bool
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var width
    #endif

    public init() {}

    private var compact: Bool {
        #if os(iOS)
        width == .compact
        #else
        false
        #endif
    }

    public var body: some View {
        Group {
            #if os(iOS)
            if compact {
                HistoryDrawer(isPresented: $showHistory) {
                    NavigationStack { desk }
                } panel: {
                    VStack(spacing: 0) {
                        HStack {
                            Text("对话记录").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                            Spacer()
                            Button { showHistory = false } label: {
                                Image(systemName: "xmark")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 30, height: 30)
                                    .background(.quaternary, in: Circle())
                                    .frame(width: 44, height: 44)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("完成")
                        }
                        .padding(.leading, 20).padding(.trailing, 10).padding(.top, 8)
                        history
                    }
                }
                .onChange(of: showHistory) { if showHistory { editing = false } }
            } else {
                splitView
            }
            #else
            splitView
            #endif
        }
        .environment(store)
        .onChange(of: model) { _, selected in
            if !DeepSeekClient.supportsWeb(selected) { web = .off }
        }
        .onChange(of: store.currentID) {
            web = .off
            retryID = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { store.flushDrafts() }
            if phase == .background { CityLocation.shared.suspend() }
            if phase == .active { CityLocation.shared.refreshIfNeeded() }
        }
        .onDisappear { store.flushDrafts() }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            store.flushDrafts()
        }
        #endif
        .tint(.deskBlue)
        .sheet(isPresented: $store.showSettings) { SettingsView().environment(store) }
        .sheet(isPresented: $showTrash) {
            TrashView().environment(store).workspaceAlert(store)
        }
        .workspaceAlert(store, enabled: !showTrash)
        .alert(exitTitle, isPresented: $confirmExit) {
            Button("取消", role: .cancel) { next = nil }
            Button("继续", role: .destructive) { if let next { move(to: next) } }
        } message: {
            Text(exitMessage)
        }
        .alert("重新生成回答？", isPresented: Binding(get: { retryID != nil }, set: { if !$0 { retryID = nil } }),
               presenting: retryID) { id in
            Button("取消", role: .cancel) {}
            Button("重新生成") {
                CityLocation.shared.refreshIfNeeded()
                store.regenerate(id, model: model, thinking: thinking, web: web, location: CityLocation.shared.city)
            }
        } message: { _ in Text("原回答会保留，重新生成将产生新的 API 用量。") }
        .fileExporter(isPresented: $export, document: export ? Transcript(text: store.current?.markdown ?? "") : nil,
                      contentType: .markdownText, defaultFilename: "DeepDesk.md") { result in
            if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled {
                store.errorMessage = "无法导出，请检查目标位置的访问权限。"
            }
        }
        .onAppear {
            CityLocation.shared.refreshIfNeeded()
            if !DeepSeekClient.models.contains(model) { model = DeepSeekClient.models[0] }
        }
    }

    private var splitView: some View {
        NavigationSplitView {
            history.navigationSplitViewColumnWidth(min: 210, ideal: 252, max: 330)
        } detail: { desk }
        .navigationSplitViewStyle(.balanced)
        .onAppear { showHistory = false }
    }

    private var history: some View {
        HistoryView(showTrash: $showTrash) { destination in
            showHistory = false
            navigate(to: destination)
        }
        .navigationTitle("DeepDesk")
    }

    private func applyTemplate(_ prompt: String) {
        store.draft = prompt + (store.draft.isEmpty ? "" : "\n" + store.draft)
        editing = true
    }

    private var desk: some View {
        let conversation = store.current
        let home = conversation == nil
        let composerWidth: CGFloat = home ? 680 : 810
        return VStack(spacing: 0) {
            if store.temporary {
                Label("临时对话 · 离开即清除本机记录", systemImage: "clock.badge.xmark")
                    .font(.callout).foregroundStyle(.secondary).padding(.vertical, 8)
            }
            if let conversation {
                TranscriptView(chat: conversation, pending: store.activeID == store.currentID,
                               editingMessage: store.editingTurnID != nil,
                               edit: { store.editMessage($0.id) }, retry: { retryID = $0.id })
                .id(store.currentID)
            } else {
                HomeView(compact: compact, apply: applyTemplate)
            }
            if let id = store.activeID, id != store.currentID {
                Button("其他对话正在生成", systemImage: "arrow.up.right") { navigate(to: .chat(id)) }
                    .buttonStyle(.borderless).font(.callout).padding(.top, 6)
                    .accessibilityHint("查看正在生成的对话")
            }
            ComposerView(model: $model, web: $web, thinking: $thinking, editing: $editing)
                .id(store.currentID)
                .frame(maxWidth: composerWidth)
                .padding(.horizontal, compact ? 14 : 34)
                .padding(.top, 10)
                .padding(.bottom, compact ? 10 : 18)
            #if os(macOS)
            if home {
                TemplateGrid(apply: applyTemplate)
                    .frame(maxWidth: composerWidth)
                    .padding(.horizontal, 34)
                Spacer(minLength: 0)
            }
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            LinearGradient(colors: [.deskBlue.opacity(home ? 0.05 : 0), .clear, .deskBlue.opacity(0.025)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if compact {
                ToolbarItem(placement: .navigation) {
                    Button("对话记录", systemImage: "sidebar.left") { showHistory = true }
                }
            }
            ToolbarItem(placement: .principal) {
                Menu {
                    Picker("模型", selection: $model) {
                        ForEach(DeepSeekClient.models, id: \.self) { value in Text(modelName(value)).tag(value) }
                    }
                } label: {
                    #if os(macOS)
                    Text(modelName(model)).font(.headline)
                    #else
                    HStack(spacing: 6) {
                        Text(modelName(model)).font(.headline).lineLimit(1).minimumScaleFactor(0.78)
                        Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(.secondary)
                    }.foregroundStyle(.primary)
                    #endif
                }
                .menuStyle(.borderlessButton)
                .accessibilityIdentifier("modelMenu")
                #if os(macOS)
                .menuIndicator(.visible)
                #else
                .menuIndicator(.hidden)
                #endif
                .fixedSize()
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { navigate(to: .new) } label: { Image.newChat }
                    .accessibilityLabel("新对话")
                    .keyboardShortcut("n", modifiers: .command)
                    .accessibilityIdentifier("newChat")
                    .help("新对话")
                Menu {
                    Button("API Key 与设置", systemImage: "gearshape") { store.showSettings = true }
                    Button(store.temporary ? "退出临时对话" : "新建临时对话", systemImage: "clock.badge.xmark") {
                        navigate(to: store.temporary ? .new : .temporary)
                    }
                    if !home {
                        Button("导出 Markdown", systemImage: "square.and.arrow.up") { export = true }
                            .disabled(store.activeID == store.currentID)
                    }
                } label: { Label("更多", systemImage: "ellipsis.circle") }
            }
        }
    }

    private var exitTitle: String {
        if store.temporary { return "结束临时对话？" }
        return store.editingTurnID != nil ? "放弃这次修改？" : "放弃未发送的草稿？"
    }

    private var exitMessage: String {
        if store.temporary { return "离开后将清除临时对话和草稿，并尝试删除关联的云端附件。" }
        if store.editingTurnID != nil { return "原消息和草稿将保留，本次修改及新添加的附件将被移除。" }
        return "将删除这份新对话草稿，并尝试移除已上传的附件。"
    }

    private func navigate(to destination: Destination) {
        if case .chat(let id) = destination, id == store.currentID { return }
        let discardsBlank: Bool
        if case .new = destination { discardsBlank = store.current == nil && store.hasDraft }
        else { discardsBlank = false }
        if (store.temporary && (store.current != nil || store.hasDraft)) || discardsBlank || store.editingTurnID != nil {
            next = destination
            confirmExit = true
        } else { move(to: destination) }
    }

    private func move(to destination: Destination) {
        editing = false
        switch destination {
        case .new:
            store.select()
            editing = compact
        case .temporary: store.select(temporary: true)
        case .chat(let id): store.select(id)
        }
        next = nil
    }
}

private extension View {
    @MainActor
    func workspaceAlert(_ store: Workspace, enabled: Bool = true) -> some View {
        let showing = Binding(get: { enabled && store.errorMessage != nil },
                              set: { if !$0 { store.errorMessage = nil } })
        return alert("DeepDesk", isPresented: showing) {
            Button("好", role: .cancel) {}
        } message: { Text(store.errorMessage ?? "") }
    }
}

private extension Image {
    // Supply a template image so the system toolbar tints and sizes both actions alike.
    static let newChat: Image = {
        #if os(macOS)
        let size: CGFloat = 17
        #else
        let size: CGFloat = 23
        #endif
        return Image(size: CGSize(width: size, height: size)) { context in
            context.scaleBy(x: size / 24, y: size / 24)
            var path = Path()
            path.addArc(center: CGPoint(x: 12, y: 12), radius: 10,
                        startAngle: .degrees(163), endAngle: .degrees(467), clockwise: false)
            path.addLine(to: CGPoint(x: 2, y: 22))
            path.closeSubpath()
            path.move(to: CGPoint(x: 8, y: 12))
            path.addLine(to: CGPoint(x: 16, y: 12))
            path.move(to: CGPoint(x: 12, y: 8))
            path.addLine(to: CGPoint(x: 12, y: 16))
            context.stroke(path, with: .color(.black),
                           style: StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round))
        }.renderingMode(.template)
    }()
}

enum Destination { case new, temporary, chat(UUID) }

private extension UTType {
    static let markdownText = UTType(filenameExtension: "md", conformingTo: .plainText) ?? .plainText
}

private struct Transcript: FileDocument {
    static let readableContentTypes: [UTType] = [.markdownText]
    let text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
