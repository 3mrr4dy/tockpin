import AppKit

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension == "svg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
precondition(files.count == 14)
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 560, pixelsHigh: 128,
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let context = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
NSColor(srgbRed: 0.94, green: 0.95, blue: 0.96, alpha: 1).setFill()
NSBezierPath(rect: NSRect(x: 0, y: 0, width: 560, height: 128)).fill()
for (index, file) in files.enumerated() {
    guard let icon = NSImage(contentsOf: file), icon.isValid,
          let src = icon.tiffRepresentation, let converted = NSBitmapImageRep(data: src),
          (0..<converted.pixelsWide).contains(where: { x in
              (0..<converted.pixelsHigh).contains { y in (converted.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 }
          }) else { fatalError("Blank asset: \(file.lastPathComponent)") }
    let x = CGFloat(index % 7) * 80, y = CGFloat(1 - index / 7) * 64
    icon.draw(in: NSRect(x: x + 12, y: y + 27, width: 16, height: 16))
    icon.draw(in: NSRect(x: x + 38, y: y + 23, width: 24, height: 24))
    (file.deletingPathExtension().lastPathComponent as NSString).draw(
        at: CGPoint(x: x + 12, y: y + 6), withAttributes: [.font: NSFont.systemFont(ofSize: 10)])
    print("PASS: \(file.lastPathComponent)")
}
NSGraphicsContext.restoreGraphicsState()
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
