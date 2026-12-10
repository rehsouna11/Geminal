import AppKit
// swift icon/render.swift in.svg out.png size
// Draws the artwork inside the macOS app-icon shape: 824/1024 of the canvas, rounded corners, centered.
let a = CommandLine.arguments
let size = CGFloat(Int(a[3])!)
guard let art = NSImage(contentsOf: URL(fileURLWithPath: a[1])) else { fatalError("cannot read \(a[1])") }
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: size, height: size)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let k = size / 1024
let body = NSRect(x: 100 * k, y: 100 * k, width: 824 * k, height: 824 * k)
NSBezierPath(roundedRect: body, xRadius: 185 * k, yRadius: 185 * k).addClip()
art.draw(in: body)
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[2]))
