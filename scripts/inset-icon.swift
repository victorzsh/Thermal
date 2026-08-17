// Places a full-bleed icon rendering onto a transparent canvas at the
// proportion macOS expects inside an .icns.
//
//   inset-icon <in.png> <out.png> <output-size-px> <content-ratio>
//
// ictool renders macOS icons edge to edge, because an .icon is consumed by the
// system, which insets it itself. An .icns is not: it is a plain bitmap, and a
// full-bleed one gets treated as artwork to be re-plated — macOS 26 draws its
// own light plate around it. Baking the standard margin in is what stops that.
import AppKit

let args = CommandLine.arguments
guard args.count == 5, let outSize = Int(args[3]), let ratio = Double(args[4]) else {
    FileHandle.standardError.write("usage: inset-icon <in> <out> <size> <ratio>\n".data(using: .utf8)!)
    exit(2)
}

guard let src = NSImage(contentsOfFile: args[1]) else {
    FileHandle.standardError.write("cannot read \(args[1])\n".data(using: .utf8)!)
    exit(1)
}

guard let out = NSBitmapImageRep(bitmapDataPlanes: nil,
                                 pixelsWide: outSize, pixelsHigh: outSize,
                                 bitsPerSample: 8, samplesPerPixel: 4,
                                 hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB,
                                 bytesPerRow: 0, bitsPerPixel: 0) else {
    FileHandle.standardError.write("cannot allocate output\n".data(using: .utf8)!)
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
NSGraphicsContext.current?.imageInterpolation = .high

let content = (Double(outSize) * ratio).rounded()
let origin = ((Double(outSize) - content) / 2).rounded()
src.draw(in: NSRect(x: origin, y: origin, width: content, height: content),
         from: .zero, operation: .sourceOver, fraction: 1.0)

NSGraphicsContext.restoreGraphicsState()

guard let png = out.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write("cannot encode png\n".data(using: .utf8)!)
    exit(1)
}
do { try png.write(to: URL(fileURLWithPath: args[2])) } catch {
    FileHandle.standardError.write("cannot write \(args[2]): \(error)\n".data(using: .utf8)!)
    exit(1)
}
