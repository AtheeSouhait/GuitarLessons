import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for n in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let size = n * scale
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    let base = NSBezierPath(
      roundedRect: NSRect(x: 94, y: 94, width: 836, height: 836), xRadius: 183, yRadius: 183)
    NSGradient(starting: NSColor(white: 0.22, alpha: 1), ending: NSColor(white: 0.055, alpha: 1))!
      .draw(in: base, angle: -90)
    let pick = NSBezierPath()
    pick.move(to: NSPoint(x: 512, y: 227))
    pick.curve(
      to: NSPoint(x: 224, y: 634), controlPoint1: NSPoint(x: 430, y: 227),
      controlPoint2: NSPoint(x: 224, y: 480))
    pick.curve(
      to: NSPoint(x: 800, y: 634), controlPoint1: NSPoint(x: 224, y: 864),
      controlPoint2: NSPoint(x: 800, y: 864))
    pick.curve(
      to: NSPoint(x: 512, y: 227), controlPoint1: NSPoint(x: 800, y: 480),
      controlPoint2: NSPoint(x: 594, y: 227))
    NSGradient(
      starting: NSColor(srgbRed: 1, green: 0.86, blue: 0.54, alpha: 1),
      ending: NSColor(srgbRed: 1, green: 0.52, blue: 0.15, alpha: 1))!.draw(in: pick, angle: -90)
    NSColor(white: 0.105, alpha: 1).setFill()
    for (i, h) in [84, 188, 310, 158, 92].enumerated() {
      NSBezierPath(
        roundedRect: NSRect(x: 346 + i * 72, y: 538 - h / 2, width: 44, height: h), xRadius: 22,
        yRadius: 22
      ).fill()
    }
    NSGraphicsContext.current = nil
    let name = "icon_\(n)x\(n)" + (scale == 2 ? "@2x" : "") + ".png"
    try rep.representation(using: .png, properties: [:])!.write(
      to: folder.appendingPathComponent(name))
  }
}
