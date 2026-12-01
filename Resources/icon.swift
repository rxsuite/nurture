import AppKit
// Yappi mark: a flat, angular Y whose left arm is a shout wedge, with two voice bars. Run: swift Resources/icon.swift <out.png>
let image = NSImage(size: NSSize(width: 1024, height: 1024), flipped: false) { _ in
  let ink = NSColor(red: 0.04, green: 0.05, blue: 0.10, alpha: 1), blue = NSColor(red: 0.57, green: 0.67, blue: 0.91, alpha: 1)
  blue.setFill()
  NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186).fill()
  func shape(_ p: [(Double, Double)]) {
    let b = NSBezierPath(); b.move(to: NSPoint(x: p[0].0, y: p[0].1))
    p.dropFirst().forEach { b.line(to: NSPoint(x: $0.0, y: $0.1)) }; b.close(); b.fill()
  }
  ink.setFill()
  shape([(210, 770), (370, 770), (470, 570), (575, 770), (725, 770), (540, 440), (540, 230), (400, 230), (400, 440)])
  shape([(655, 520), (720, 560), (720, 310), (655, 310)])
  shape([(770, 640), (835, 680), (835, 310), (770, 310)])
  return true
}
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
image.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
