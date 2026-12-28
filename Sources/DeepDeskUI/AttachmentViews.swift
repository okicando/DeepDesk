import DeepDeskCore
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import ImageIO

private extension FilePurpose {
    var label: String {
        switch self {
        case .textRecognition: "文字识别"
        case .richLayoutRecognition: "图文解析"
        case .userData: "文件"
        }
    }
}

private struct DocumentIcon: View {
    let name: String

    var body: some View {
        let ext = (name as NSString).pathExtension.lowercased()
        let (icon, color): (String, Color) = switch ext {
        case "pdf": ("doc.richtext.fill", .red)
        case "xlsx", "xls", "csv", "tsv": ("tablecells.fill", .green)
        case "pptx", "ppt": ("rectangle.on.rectangle.angled.fill", .orange)
        case _ where FilePurpose.imageExtensions.contains(ext): ("photo.fill", .purple)
        default: ("doc.text.fill", .deskBlue)
        }
        Image(systemName: icon)
            .font(.title3)
            .foregroundStyle(color)
            .frame(width: 36, height: 40)
            .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
    }
}

struct AttachedFileCard: View {
    let name: String
    let detail: String
    var pending = false
    var failed = false
    var remove: (() -> Void)?

    var body: some View {
        HStack(spacing: 9) {
            DocumentIcon(name: name)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: name).font(.callout.weight(.medium))
                    .lineLimit(1).truncationMode(.middle)
                HStack(spacing: 4) {
                    if pending { ProgressView().controlSize(.mini) }
                    Text(verbatim: detail).font(.caption)
                        .foregroundStyle(failed ? Color.red : Color.secondary).lineLimit(1)
                }
            }
            .frame(width: 144, alignment: .leading)
            if let remove {
                Button(action: remove) {
                    Image(systemName: "xmark.circle.fill").font(.body)
                        .foregroundStyle(.secondary).frame(width: 28, height: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("移除 " + name)
                .help("移除附件")
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 13))
    }
}

extension ChatFile {
    var displayDetail: String {
        if expired() { return "已过期" }
        return purpose.label + " · " + ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

struct DraftFilesView: View {
    @Environment(Workspace.self) private var store
    @State private var removing: DraftAttachment?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(store.editingFiles) { file in
                    AttachedFileCard(name: file.filename, detail: file.displayDetail, failed: file.expired()) {
                        store.removeEditingFile(file.id)
                    }
                }
                ForEach(store.attachments) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        let caption = item.file?.displayDetail ?? (item.error != nil ? "上传失败" :
                            (item.uploading ? (item.purpose == .userData ? "正在上传" : "上传并解析中") : "等待上传"))
                        AttachedFileCard(name: item.name, detail: caption, pending: item.uploading,
                                         failed: item.error != nil || item.file?.expired() == true) {
                            if item.uploading { removing = item }
                            else { store.removeAttachment(item.id) }
                        }
                        if let error = item.error {
                            Button { store.retryAttachment(item.id) } label: {
                                Label("重试", systemImage: "arrow.clockwise").font(.callout.weight(.medium))
                                    .foregroundStyle(Color.deskBlue)
                            }.accessibilityLabel("重试上传 " + item.name)
                            Text(verbatim: error).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true).frame(width: 246, alignment: .leading)
                        }
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("draftFiles")
        .alert("取消上传？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { item in
            Button("继续上传", role: .cancel) {}
            Button("取消上传", role: .destructive) { store.removeAttachment(item.id) }
        } message: { _ in
            Text("服务端可能仍会完成解析并计费，文件会按保留期限过期。")
        }
    }
}

struct SentFilesView: View {
    @Environment(Workspace.self) private var store
    let files: [ChatFile]
    @State private var removing: ChatFile?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(files) { file in
                    AttachedFileCard(name: file.filename, detail: file.displayDetail, failed: file.expired(),
                                     remove: store.activeID == store.currentID || store.editingTurnID != nil ? nil : { removing = file })
                }
            }
        }
        .defaultScrollAnchor(.trailing)
        .fixedSize(horizontal: false, vertical: true)
        .buttonStyle(.plain)
        .alert("移除这份附件？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { file in
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) { store.removeSentFile(file.id) }
        } message: { _ in
            Text("将从本对话的所有版本移除这份附件，并尝试从 DeepSeek 删除。已有文字回答会保留。")
        }
    }
}

/// Selecting a file never sends it. The upload action names the recipient and
/// shows the retention period before the first byte leaves the device.
struct AttachmentPanel: View {
    @Environment(Workspace.self) private var store
    @Binding var model: String
    @Binding var presented: Bool
    @State private var selected: [UploadSource] = []
    @State private var rich = true
    @State private var browsing = true
    @State private var picker = false
    @State private var pictures: [PhotosPickerItem] = []
    @State private var camera = false
    @State private var loading = false
    @State private var loadTask: Task<Void, Never>?
    @State private var problem: String?
    private var free: Int { max(0, store.remainingFiles - selected.count) }
    private var needsParsing: Bool {
        selected.contains { (try? FilePurpose.resolve(filename: $0.url.lastPathComponent, richLayout: true)) == .richLayoutRecognition }
    }

    var body: some View {
        VStack(spacing: 10) {
            if let problem {
                Text(verbatim: problem).font(.footnote).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            if loading {
                ProgressView("正在准备照片").controlSize(.small)
            } else if !browsing && !selected.isEmpty {
                review
            } else if free > 0 {
                #if os(iOS)
                RecentPhotos(remaining: free) { source in add([source]) }
                #endif
                HStack(spacing: 8) {
                    #if os(iOS)
                    Button { camera = true } label: { tile("拍照", "camera") }
                        .accessibilityIdentifier("takePhoto")
                    #endif
                    PhotosPicker(selection: $pictures, maxSelectionCount: max(1, free), selectionBehavior: .ordered,
                                 matching: .images, preferredItemEncoding: .compatible) {
                        tile("相册", "photo.on.rectangle")
                    }
                    .accessibilityIdentifier("photoLibrary")
                    Button { picker = true } label: { tile("文件", "paperclip") }
                        .accessibilityIdentifier("pickFiles")
                }
                if !selected.isEmpty { Button("查看已选（\(selected.count)）") { browsing = false } }
            } else {
                Text("本次请求已达 20 份文件上限").font(.callout).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 3)
        .fileImporter(isPresented: $picker, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            do { add(try result.get().map(UploadSource.init(url:))) }
            catch where (error as? CocoaError)?.code == .userCancelled {}
            catch { problem = "无法打开所选文件，请检查读取权限。" }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $camera) {
            CameraInput { source in
                camera = false
                if let source { add([source]) }
            }
        }
        #endif
        .onChange(of: pictures) { _, items in
            guard !items.isEmpty else { return }
            pictures = []
            loadPhotos(items)
        }
        .onDisappear { loadTask?.cancel() }
    }

    private func tile(_ text: String, _ icon: String) -> some View {
        VStack(spacing: 7) {
            Image(systemName: icon).font(.title3)
            Text(text).font(.callout.weight(.medium))
        }
        .frame(maxWidth: .infinity, minHeight: 68)
        .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 15))
        .contentShape(Rectangle())
    }

    private var review: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(selected) { entry in
                        let name = entry.url.lastPathComponent
                        let purpose = try? FilePurpose.resolve(filename: name, richLayout: rich)
                        AttachedFileCard(name: name, detail: purpose?.label ?? "格式不支持") {
                            selected.removeAll { $0.id == entry.id }
                            problem = nil
                            if selected.isEmpty { browsing = true }
                        }
                    }
                }
            }.fixedSize(horizontal: false, vertical: true)
            if needsParsing {
                Picker("解析方式", selection: $rich) {
                    Text("图文解析").tag(true)
                    Text("仅识别文字").tag(false)
                }
                .labelsHidden().pickerStyle(.segmented)
            }
            Text("文件将上传至 DeepSeek，附件不参与本机脱敏。" +
                 (needsParsing ? "解析按页计费。" : "") + (store.temporary ? "保留 1 小时。" : "保留 30 天。"))
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Button("继续添加") { browsing = true }.disabled(free == 0)
                Spacer()
                let flash = DeepSeekClient.supportsWeb(model)
                Button(!store.configured ? "配置 API Key" : (flash ? "上传（\(selected.count)）" : "切换至 Flash 并上传")) {
                    guard store.configured else { store.showSettings = true; return }
                    if !flash { model = "deepseek-flash" }
                    let before = store.attachments.count
                    store.uploadSources(selected, richLayout: rich)
                    if store.attachments.count > before { presented = false }
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("uploadFiles")
            }
        }
    }

    private func add(_ entries: [UploadSource]) {
        guard !entries.isEmpty else { return }
        guard entries.count <= free else {
            problem = "本轮还可添加 \(free) 份文件。"
            return
        }
        do {
            for entry in entries {
                _ = try FilePurpose.resolve(filename: entry.url.lastPathComponent, richLayout: rich)
            }
            selected += entries
            problem = nil
            browsing = false
        } catch { problem = error.localizedDescription }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) {
        loading = true
        problem = nil
        loadTask = Task {
            var result: [UploadSource] = []
            for item in items {
                guard !Task.isCancelled else { return }
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let source = await PhotoJPEG.source(from: data) else {
                    problem = "照片读取失败，请确认原图已下载后重选。"
                    loading = false
                    return
                }
                result.append(source)
            }
            guard !Task.isCancelled else { return }
            loading = false
            add(result)
        }
    }
}

#if os(macOS)
enum PhotoJPEG {
    static func source(from data: Data) async -> UploadSource? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 4096] as CFDictionary
        guard let input = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(input, 0, options) else { return nil }
        let output = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.94] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { return nil }
        return try? UploadSource(jpeg: output as Data)
    }
}
#endif
