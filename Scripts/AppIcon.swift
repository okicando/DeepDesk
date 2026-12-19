// Run from the repository root with "swift Scripts/AppIcon.swift" on macOS.
import AppKit

let root = URL(fileURLWithPath: "App/Assets.xcassets/AppIcon.appiconset", isDirectory: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor {
    CGColor(colorSpace: space, components: [r / 255, g / 255, b / 255, 1])!
}
func render(_ pixels: Int, mac: Bool, destination: URL = root) throws -> String {
    let g = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: mac ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)!
    let scale = CGFloat(pixels) / 1024
    g.translateBy(x: 0, y: CGFloat(pixels))
    g.scaleBy(x: scale, y: -scale)
    if mac {
        g.translateBy(x: 92, y: 92)
        g.scaleBy(x: 840 / 1024, y: 840 / 1024)
        let path = CGPath(roundedRect: CGRect(x: 0, y: 0, width: 1024, height: 1024), cornerWidth: 224, cornerHeight: 224, transform: nil)
        g.saveGState()
        g.setShadow(offset: CGSize(width: 0, height: -14 * scale), blur: 36 * scale, color: CGColor(gray: 0, alpha: 0.25))
        g.addPath(path)
        g.fillPath()
        g.restoreGState()
        g.addPath(path)
        g.clip()
    }
    func gradient(_ colors: [CGColor], from: CGPoint, to: CGPoint) {
        let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
        g.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    gradient([rgb(67, 155, 255), rgb(41, 94, 246), rgb(38, 43, 189)], from: .zero, to: CGPoint(x: 850, y: 1024))
    // A continuous paper ribbon folded into a letter D and a speech tail.
    g.saveGState()
    g.move(to: CGPoint(x: 230, y: 798))
    g.addLine(to: CGPoint(x: 230, y: 456))
    g.addQuadCurve(to: CGPoint(x: 276, y: 397), control: CGPoint(x: 230, y: 410))
    g.addLine(to: CGPoint(x: 484, y: 323))
    g.addLine(to: CGPoint(x: 484, y: 675))
    g.addLine(to: CGPoint(x: 260, y: 816))
    g.addQuadCurve(to: CGPoint(x: 230, y: 798), control: CGPoint(x: 230, y: 834))
    g.clip()
    gradient([rgb(80, 237, 246), rgb(55, 155, 247), rgb(151, 239, 255)], from: CGPoint(x: 295, y: 370), to: CGPoint(x: 450, y: 748))
    g.restoreGState()
    g.saveGState()
    g.move(to: CGPoint(x: 222, y: 285))
    g.addQuadCurve(to: CGPoint(x: 256, y: 225), control: CGPoint(x: 186, y: 225))
    g.addLine(to: CGPoint(x: 531, y: 225))
    g.addCurve(to: CGPoint(x: 536, y: 770), control1: CGPoint(x: 924, y: 225), control2: CGPoint(x: 924, y: 770))
    g.addLine(to: CGPoint(x: 342, y: 770))
    g.addLine(to: CGPoint(x: 457, y: 638))
    g.addQuadCurve(to: CGPoint(x: 502, y: 619), control: CGPoint(x: 476, y: 619))
    g.addLine(to: CGPoint(x: 533, y: 619))
    g.addCurve(to: CGPoint(x: 533, y: 376), control1: CGPoint(x: 713, y: 619), control2: CGPoint(x: 713, y: 376))
    g.addLine(to: CGPoint(x: 337, y: 376))
    g.addQuadCurve(to: CGPoint(x: 292, y: 363), control: CGPoint(x: 307, y: 376))
    g.closePath()
    g.clip()
    gradient([rgb(255, 255, 255), rgb(250, 254, 255), rgb(184, 219, 255)], from: CGPoint(x: 507, y: 375), to: CGPoint(x: 451, y: 776))
    g.restoreGState()
    let name = mac ? "Mac-\(pixels).png" : "iOS.png"
    let rep = NSBitmapImageRep(cgImage: g.makeImage()!)
    try rep.representation(using: .png, properties: [:])!.write(to: destination.appending(path: name))
    return name
}

var images = [["idiom": "universal", "platform": "ios", "size": "1024x1024", "filename": try render(1024, mac: false)]]
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        images.append(["idiom": "mac", "size": "\(size)x\(size)", "scale": "\(scale)x", "filename": try render(size * scale, mac: true)])
    }
}
try JSONSerialization.data(withJSONObject: ["images": images, "info": ["version": 1, "author": "xcode"]], options: [.prettyPrinted, .sortedKeys]).write(to: root.appending(path: "Contents.json"))
let mark = root.deletingLastPathComponent().appending(path: "Mark.imageset")
_ = try render(256, mac: false, destination: mark)
