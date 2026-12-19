// From the repository root on macOS:
//   swift Scripts/AppIcon.swift path/to/square.png   (import new artwork)
//   swift Scripts/AppIcon.swift                      (rebuild from the original source)
import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let assets = URL(fileURLWithPath: "App/Assets.xcassets", isDirectory: true)
let icons = assets.appending(path: "AppIcon.appiconset")
let master = URL(fileURLWithPath: "Scripts/AppIconSource.png")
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

func process(_ image: CGImage, width: Int,
             _ operation: (inout vImage_Buffer, inout vImage_Buffer) -> vImage_Error) throws -> CGImage {
    let format = vImage_CGImageFormat(bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: space,
                                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue))!
    var src = try vImage_Buffer(cgImage: image, format: format)
    defer { src.free() }
    var dst = try vImage_Buffer(width: width, height: width, bitsPerPixel: 32)
    defer { dst.free() }
    let error = operation(&src, &dst)
    guard error == kvImageNoError else { throw CocoaError(.fileWriteUnknown) }
    return try dst.createCGImage(format: format)
}

func scaledArtwork(_ image: CGImage, width: Int) throws -> CGImage {
    if image.width == width { return image }
    return try process(image, width: width) { src, dst in
        vImageScale_ARGB8888(&src, &dst, nil, vImage_Flags(kvImageHighQualityResampling))
    }
}

func mobileIcon(_ image: CGImage) throws -> CGImage {
    // Compensate for Home Screen downsampling with a light unsharp mask:
    // original + 0.25 × (original − local 7×7 mean). Preserve uniform colors.
    let side = 7
    let count = side * side
    let divisor = 4 * count
    var kernel = [Int16](repeating: -1, count: count)
    kernel[count / 2] += Int16(count + divisor)
    return try process(image, width: image.width) { src, dst in
        vImageConvolve_ARGB8888(&src, &dst, nil, 0, 0, kernel, UInt32(side), UInt32(side),
                                Int32(divisor), nil, vImage_Flags(kvImageEdgeExtend))
    }
}

func render(_ image: CGImage, pixels: Int, mac: Bool = false, to url: URL) throws {
    let alpha: CGImageAlphaInfo = mac ? .premultipliedLast : .noneSkipLast
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                            bytesPerRow: 0, space: space, bitmapInfo: alpha.rawValue)!
    let scale = CGFloat(pixels) / 1024
    // Resample once, then composite at 1:1 without a second interpolation pass.
    context.interpolationQuality = .none
    let canvas = CGRect(x: 0, y: 0, width: pixels, height: pixels)
    if mac {
        // Round the half-width so both edges land on whole pixels at every Dock size.
        let margin = canvas.midX - (420 * scale).rounded()
        let tile = canvas.insetBy(dx: margin, dy: margin)
        let radius = tile.width * (214.0 / 840)
        let edge = CGPath(roundedRect: tile, cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -14 * scale),
                          blur: 36 * scale, color: CGColor(gray: 0, alpha: 0.25))
        context.addPath(edge)
        context.fillPath()
        context.restoreGState()
        context.addPath(edge)
        context.clip()
        context.draw(try scaledArtwork(image, width: Int(tile.width)), in: tile)
    } else {
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(canvas)
        context.draw(try scaledArtwork(image, width: pixels), in: canvas)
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
try render(mobileIcon(artwork), pixels: 1024, to: icons.appending(path: "iOS.png"))
try render(artwork, pixels: 256, to: assets.appending(path: "Mark.imageset/iOS.png"))
