import AppKit
import Foundation

@main struct BuildIcon {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let output = CommandLine.arguments.count > 2 ? URL(fileURLWithPath: CommandLine.arguments[2]) : root
        let folder = output.appendingPathComponent("dist/TalkZero.iconset")
        try FileManager.default.createDirectory(at: output.appendingPathComponent("macos/Resources"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try BrandArtwork.svg.write(to: output.appendingPathComponent("macos/Resources/BrandIcon.svg"), atomically: true, encoding: .utf8)
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = size * scale
                let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: pixels * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.translateBy(x: 0, y: CGFloat(pixels))
                context.scaleBy(x: CGFloat(pixels) / 1024, y: -CGFloat(pixels) / 1024)
                BrandArtwork.draw(in: context)
                let image = NSBitmapImageRep(cgImage: context.makeImage()!)
                let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
                try image.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
            }
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        process.arguments = ["-c", "icns", folder.path, "-o", output.appendingPathComponent("macos/Resources/AppIcon.icns").path]
        try process.run(); process.waitUntilExit()
        guard process.terminationStatus == 0 else { exit(1) }
        print("App icon and website SVG generated from BrandArtwork.swift")
    }
}
