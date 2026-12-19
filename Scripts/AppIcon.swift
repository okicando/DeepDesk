// From the repository root on macOS:
//   swift Scripts/AppIcon.swift path/to/square.png   (import new artwork)
//   swift Scripts/AppIcon.swift                      (rebuild from the iOS master)
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let assets = URL(fileURLWithPath: "App/Assets.xcassets", isDirectory: true)
let icons = assets.appending(path: "AppIcon.appiconset")
let master = icons.appending(path: "iOS.png")
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func load(_ url: URL) throws -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          image.width == image.height, image.width >= 1024 else {
        throw CocoaError(.fileReadCorruptFile, userInfo: [
            NSLocalizedDescriptionKey: "请选择至少 1024 × 1024 像素的正方形图片。"
        ])
    }
    return image
}

func render(_ image: CGImage, pixels: Int, mac: Bool = false, to url: URL) throws {
    let alpha: CGImageAlphaInfo = mac ? .premultipliedLast : .noneSkipLast
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                            bytesPerRow: 0, space: space, bitmapInfo: alpha.rawValue)!
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: scale)
    context.interpolationQuality = .high
    let canvas = CGRect(x: 0, y: 0, width: 1024, height: 1024)
    if mac {
        // Leave room for the Dock shadow and match the artwork's rounded edge.
        let tile = canvas.insetBy(dx: 92, dy: 92)
        let edge = CGPath(roundedRect: tile, cornerWidth: 214, cornerHeight: 214, transform: nil)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -14 * scale),
                          blur: 36 * scale, color: CGColor(gray: 0, alpha: 0.25))
        context.addPath(edge)
        context.fillPath()
        context.restoreGState()
        context.addPath(edge)
        context.clip()
        context.draw(image, in: tile)
    } else {
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(canvas)
        context.draw(image, in: canvas)
    }

    let png = NSMutableData()
    guard let output = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil),
          let result = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(output, result, nil)
    guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
    try png.write(to: url, options: .atomic)
}

if let path = CommandLine.arguments.dropFirst().first {
    try render(load(URL(fileURLWithPath: path)), pixels: 1024, to: master)
}
let artwork = try load(master)
for size in [16, 32, 64, 128, 256, 512, 1024] {
    try render(artwork, pixels: size, mac: true, to: icons.appending(path: "Mac-\(size).png"))
}
try render(artwork, pixels: 256, to: assets.appending(path: "Mark.imageset/iOS.png"))
