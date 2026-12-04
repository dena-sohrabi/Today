import AppKit
import Foundation

// Build Today's app icon set from a source image at every macOS icon size.
// The artwork's visible tile (its non-transparent bounds) is fitted into the
// 824/1024 box macOS icons use, so it sits at the same size as other Dock icons.
//
//   swift scripts/icon.swift assets/Today-icon-source.png assets/Today.iconset
//   iconutil -c icns assets/Today.iconset -o assets/Today.icns
let arguments = CommandLine.arguments
guard arguments.count == 3,
      let image = NSImage(contentsOf: URL(fileURLWithPath: arguments[1])),
      let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    FileHandle.standardError.write("usage: swift scripts/icon.swift <source.png> <output.iconset>\n".data(using: .utf8)!)
    exit(1)
}
let output = URL(fileURLWithPath: arguments[2], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

// Find the tile: the bounding box of pixels that are not (nearly) transparent.
let width = source.width, height = source.height
var pixels = [UInt8](repeating: 0, count: width * height * 4)
pixels.withUnsafeMutableBytes { buffer in
    let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: width * 4, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
}
var minX = width, minY = height, maxX = -1, maxY = -1
for y in 0..<height {
    for x in 0..<width where pixels[(y * width + x) * 4 + 3] > 8 {
        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
    }
}
guard maxX >= minX, let tile = source.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)) else {
    FileHandle.standardError.write("source image is fully transparent\n".data(using: .utf8)!)
    exit(1)
}
if max(tile.width, tile.height) < 824 {
    print("note: the tile is \(tile.width)x\(tile.height) px; sizes above that are upscaled and may look soft. A 1024 px source is sharpest.")
}

func drawIcon(size: Int, to url: URL) throws {
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    let scale = CGFloat(size) * 824 / 1024 / CGFloat(max(tile.width, tile.height))
    let drawn = CGSize(width: CGFloat(tile.width) * scale, height: CGFloat(tile.height) * scale)
    context.draw(tile, in: CGRect(x: (CGFloat(size) - drawn.width) / 2, y: (CGFloat(size) - drawn.height) / 2,
                                  width: drawn.width, height: drawn.height))
    try NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!.write(to: url)
}
for size in [16, 32, 128, 256, 512] {
    try drawIcon(size: size, to: output.appendingPathComponent("icon_\(size)x\(size).png"))
    try drawIcon(size: size * 2, to: output.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
