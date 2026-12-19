#if os(iOS)
import AVFoundation
import DeepDeskCore
import ImageIO
import Photos
import SwiftUI
import UniformTypeIdentifiers

/// Stage a fresh JPEG without copying the original's GPS, EXIF or other metadata.
/// Decode at the working size to avoid allocating a full-size panorama or RAW.
enum PhotoJPEG {
    static let edge = 4096

    nonisolated static func source(from data: Data) async -> UploadSource? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: edge,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard !Task.isCancelled,
              let input = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(input, 0, options as CFDictionary) else { return nil }
        return encode(UIImage(cgImage: cgImage))
    }

    nonisolated static func source(from image: UIImage) async -> UploadSource? {
        encode(image)
    }

    private nonisolated static func encode(_ image: UIImage) -> UploadSource? {
        let size = image.size
        guard !Task.isCancelled, size.width > 0, size.height > 0 else { return nil }
        let scale = min(image.scale, CGFloat(edge) / max(size.width, size.height))
        let output = CGSize(width: max(1, (size.width * scale).rounded()),
                            height: max(1, (size.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: output, format: format)
        let jpeg = renderer.jpegData(withCompressionQuality: 0.93) { context in
            let rect = CGRect(origin: .zero, size: output)
            context.cgContext.setFillColor(gray: 1, alpha: 1)
            context.fill(rect)
            image.draw(in: rect)
        }
        guard !Task.isCancelled, !jpeg.isEmpty else { return nil }
        return try? UploadSource(jpeg: jpeg)
    }
}

struct CameraInput: View {
    let completion: (UploadSource?) -> Void
    @State private var granted = false
    @State private var failure: String?
    @State private var encoding: Task<Void, Never>?

    var body: some View {
        ZStack {
            if let failure {
                ContentUnavailableView {
                    Label("无法拍照", systemImage: "camera")
                } description: {
                    Text(failure)
                } actions: {
                    Button("返回") { completion(nil) }.buttonStyle(.borderedProminent)
                }
            } else if granted, encoding == nil {
                CameraPicker { image in
                    guard encoding == nil else { return }
                    guard let image else { completion(nil); return }
                    encoding = Task {
                        let source = await PhotoJPEG.source(from: image)
                        guard !Task.isCancelled else { return }
                        if let source { completion(source) }
                        else { failure = "无法保存这张照片，请检查可用空间后重试。" }
                    }
                }
                .ignoresSafeArea()
            } else {
                ProgressView()
            }
        }
        .task {
            guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                failure = "此设备没有可用相机。"
                return
            }
            let allowed: Bool
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: allowed = true
            case .notDetermined: allowed = await AVCaptureDevice.requestAccess(for: .video)
            default: allowed = false
            }
            guard !Task.isCancelled else { return }
            if allowed { granted = true }
            else { failure = "未获相机权限，可在系统设置中允许访问。" }
        }
        .onDisappear { encoding?.cancel() }
    }
}

private struct CameraPicker: UIViewControllerRepresentable {
    let capture: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(capture: capture) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.mediaTypes = [UTType.image.identifier]
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let capture: (UIImage?) -> Void

        init(capture: @escaping (UIImage?) -> Void) { self.capture = capture }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { capture(nil) }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            capture(info[.originalImage] as? UIImage)
        }
    }
}

struct RecentPhotos: View {
    let remaining: Int
    let pick: (UploadSource) -> Void
    @Environment(\.scenePhase) private var scene
    @State private var access: PHAuthorizationStatus = .notDetermined
    @State private var photos: [PHAsset] = []
    @State private var selected: String?
    @State private var visible = false
    @State private var request = PHInvalidImageRequestID
    @State private var encoding: Task<Void, Never>?
    @State private var failed = false

    var body: some View {
        VStack(spacing: 0) {
            switch access {
            case .notDetermined:
                Button {
                    PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in
                        Task { @MainActor in if visible, scene == .active { refresh() } }
                    }
                } label: {
                    Label("允许显示最近照片", systemImage: "photo.on.rectangle.angled")
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                }
                .accessibilityIdentifier("requestRecentPhotos")
                .disabled(remaining <= 0)
            case .authorized, .limited:
                if photos.isEmpty {
                    Text("暂无可显示的照片").foregroundStyle(.secondary)
                } else {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(photos, id: \.localIdentifier) { asset in
                                Button { choose(asset) } label: {
                                    PhotoTile(asset: asset, busy: asset.localIdentifier == selected)
                                }
                                .buttonStyle(.plain)
                                .disabled(remaining <= 0 || selected != nil)
                                .accessibilityLabel("添加最近照片")
                                .accessibilityValue(asset.creationDate?.formatted() ?? "")
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            default:
                Text("未获照片权限，仍可从系统相册选择").foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, minHeight: 68)
        .onAppear {
            visible = true
            if scene == .active { refresh() }
        }
        .onChange(of: scene) { _, phase in
            if visible, phase == .active { refresh() }
            else if phase == .background { reset() }
        }
        .onDisappear {
            visible = false
            reset()
        }
        .alert("无法读取照片", isPresented: $failed) {
            Button("好") {}
        } message: {
            Text("请检查网络或设备空间，也可从系统相册重选。")
        }
    }

    private func refresh() {
        access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard access == .authorized || access == .limited else { reset(); return }
        let options = PHFetchOptions()
        options.fetchLimit = 12
        options.includeHiddenAssets = false
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        photos = (0..<assets.count).map { assets.object(at: $0) }
        if let selected, !photos.contains(where: { $0.localIdentifier == selected }) { cancelSelection() }
    }

    private func choose(_ asset: PHAsset) {
        guard remaining > 0, selected == nil else { return }
        let id = asset.localIdentifier
        selected = id
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        // Only the photo the user taps may be downloaded from iCloud.
        options.isNetworkAccessAllowed = true
        let edge = CGFloat(min(PhotoJPEG.edge, max(asset.pixelWidth, asset.pixelHeight)))
        request = PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: edge, height: edge),
                                                        contentMode: .aspectFit, options: options) { image, info in
            guard info?[PHImageResultIsDegradedKey] as? Bool != true else { return }
            Task { @MainActor in
                guard visible, selected == id, encoding == nil else { return }
                encoding = Task {
                    let source: UploadSource?
                    if let image { source = await PhotoJPEG.source(from: image) }
                    else { source = nil }
                    guard visible, !Task.isCancelled, selected == id else { return }
                    selected = nil
                    request = PHInvalidImageRequestID
                    encoding = nil
                    let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
                    guard status == .authorized || status == .limited else { refresh(); return }
                    if let source { pick(source) }
                    else { failed = true }
                }
            }
        }
    }

    private func cancelSelection() {
        selected = nil
        encoding?.cancel()
        encoding = nil
        if request != PHInvalidImageRequestID {
            PHImageManager.default().cancelImageRequest(request)
            request = PHInvalidImageRequestID
        }
    }

    private func reset() {
        cancelSelection()
        photos.removeAll()
    }
}

private struct PhotoTile: View {
    let asset: PHAsset
    let busy: Bool
    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?
    @State private var visible = false
    @State private var request = PHInvalidImageRequestID

    var body: some View {
        ZStack {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Image(systemName: "icloud.and.arrow.down").foregroundStyle(.secondary) }
        }
        .frame(width: 68, height: 68)
        .background(.primary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(alignment: .topTrailing) {
            Group {
                if busy { ProgressView().tint(.white).controlSize(.small) }
                else { Image(systemName: "plus").font(.caption.bold()).foregroundStyle(.white) }
            }
            .frame(width: 21, height: 21)
            .background(.black.opacity(0.54), in: Circle())
            .padding(4)
        }
        .onAppear {
            visible = true
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = false
            let target = CGSize(width: 68 * scale, height: 68 * scale)
            request = PHImageManager.default().requestImage(for: asset, targetSize: target,
                                                            contentMode: .aspectFill, options: options) { value, _ in
                Task { @MainActor in if visible, let value { image = value } }
            }
        }
        .onDisappear {
            visible = false
            if request != PHInvalidImageRequestID { PHImageManager.default().cancelImageRequest(request) }
            request = PHInvalidImageRequestID
            image = nil
        }
    }
}
#endif
