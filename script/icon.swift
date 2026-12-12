import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func draw(_ size: Int, scale: Int) throws {
    let pixels = size * scale
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                  isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: Double(pixels) / 1024, y: Double(pixels) / 1024)
    let frame = NSRect(x: 83, y: 83, width: 858, height: 858)
    let base = NSBezierPath(roundedRect: frame, xRadius: 199, yRadius: 199)
    let night = NSColor(srgbRed: 0.021, green: 0.039, blue: 0.114, alpha: 1)
    let sea = NSColor(srgbRed: 0.37, green: 1, blue: 0.86, alpha: 1)
    let azure = NSColor(srgbRed: 0.11, green: 0.6, blue: 1, alpha: 1)
    NSGradient(colors: [.systemIndigo, night, night, .systemTeal])!.draw(in: base, angle: 50)
    NSColor.white.withAlphaComponent(0.32).setStroke()
    base.lineWidth = 6
    base.stroke()
    let arc = NSBezierPath()
    arc.appendArc(withCenter: CGPoint(x: 512, y: 512), radius: 274, startAngle: -25, endAngle: 305)
    arc.lineWidth = 79
    arc.lineCapStyle = .round
    sea.setStroke()
    arc.stroke()
    let wave = NSBezierPath()
    wave.move(to: .init(x: 234, y: 497))
    wave.curve(to: .init(x: 500, y: 524), controlPoint1: .init(x: 370, y: 372), controlPoint2: .init(x: 426, y: 435))
    wave.curve(to: .init(x: 782, y: 531), controlPoint1: .init(x: 580, y: 637), controlPoint2: .init(x: 670, y: 628))
    wave.lineWidth = 64
    wave.lineCapStyle = .round
    azure.setStroke()
    wave.stroke()
    NSGraphicsContext.restoreGraphicsState()
    let suffix = scale == 2 ? "@2x" : ""
    let name = "icon_\(size)x\(size)\(suffix).png"
    try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name))
}

for size in [16, 32, 128, 256, 512] {
    try draw(size, scale: 1)
    try draw(size, scale: 2)
}
