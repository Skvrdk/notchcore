// Draws AppIcon.icns. Only needed when the icon changes: swiftc icon.swift -o /tmp/icon && /tmp/icon
import AppKit
import CoreImage
typealias RGB = SIMD3<Double>
let space = CGColorSpace(name: CGColorSpace.sRGB)!, ci = CIContext(options: [.workingColorSpace: space])
func cg(_ c: RGB, _ a: Double = 1) -> CGColor { CGColor(colorSpace: space, components: [min(c.x,1), min(c.y,1), min(c.z,1), a])! }
func paper(_ w: Int, _ h: Int) -> CGContext { let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: 1, y: -1); c.interpolationQuality = .high; return c }
func put(_ c: CGContext, _ i: CGImage, _ r: CGRect) { c.saveGState(); c.translateBy(x: r.minX, y: r.maxY); c.scaleBy(x: 1, y: -1); c.draw(i, in: CGRect(origin: .zero, size: r.size)); c.restoreGState() }
func ramp(_ s: [RGB], _ t: Double) -> RGB { let x = min(max(t, 0), 0.9999) * Double(s.count - 1), i = Int(x); return s[i] + (s[i + 1] - s[i]) * (x - Double(i)) }
let N = 1024, box = CGRect(x: 100, y: 100, width: 824, height: 824)
let shape = CGPath(roundedRect: box, cornerWidth: 186, cornerHeight: 186, transform: nil)

/// Light: a drawing, its glow, added up on the dark plate.
func tile(_ edge: RGB, _ grid: Double = 0.075, over: ((CGContext) -> Void)? = nil, _ draw: (CGContext, Bool) -> Void) -> CGImage {
    let light = paper(N, N); draw(light, false)
    let hot = paper(N, N); draw(hot, true)
    let a = CIImage(cgImage: light.makeImage()!), whole = CGRect(x: 0, y: 0, width: N, height: N)
    func glow(_ r: Double, _ k: Double) -> CGImage { ci.createCGImage(a.applyingFilter("CIGaussianBlur", parameters: ["inputRadius": r]).applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: k, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)]).cropped(to: whole), from: whole)! }
    let c = paper(N, N)
    c.saveGState(); c.addPath(shape); c.clip()
    c.setFillColor(cg(RGB(0.022, 0.024, 0.036))); c.fill(box)
    c.setStrokeColor(cg(edge * 0.5 + 0.5, grid)); c.setLineWidth(3)
    for i in 1..<8 { let p = 100 + CGFloat(i) * 103; c.move(to: CGPoint(x: p, y: 100)); c.addLine(to: CGPoint(x: p, y: 924)); c.move(to: CGPoint(x: 100, y: p)); c.addLine(to: CGPoint(x: 924, y: p)) }
    c.strokePath()
    c.setBlendMode(.plusLighter)
    for (r, k) in [(80.0, 1.1), (30, 0.7), (10, 0.6)] { put(c, glow(r, k), whole) }
    put(c, light.makeImage()!, whole)
    put(c, hot.makeImage()!, whole)
    for i in 0..<14 { c.setStrokeColor(cg(edge, 0.035)); c.setLineWidth(CGFloat(4 + i * 6)); c.addPath(shape); c.strokePath() }
    c.setStrokeColor(cg(edge * 0.6 + 0.3, 0.55)); c.setLineWidth(5); c.addPath(shape); c.strokePath()
    c.setBlendMode(.normal); over?(c)
    c.restoreGState()
    return c.makeImage()!
}
/// The beam: colored, with a white-hot core.
func beam(_ c: CGContext, _ p: [CGPoint], _ w: CGFloat, _ hot: Bool, closed: Bool = false, _ color: (Double, CGPoint) -> RGB) {
    c.setLineCap(.round); c.setLineJoin(.round); let q = closed ? p + [p[0]] : p
    for i in 1..<q.count { let t = Double(i) / Double(q.count), k = color(t, q[i]); c.setStrokeColor(hot ? cg(k * 0.25 + 0.75, 0.9) : cg(k)); c.setLineWidth(hot ? w * 0.34 : w); c.move(to: q[i - 1]); c.addLine(to: q[i]); c.strokePath() }
}
func path(_ corners: [(Double, Double)], _ step: Double = 6) -> [CGPoint] { var out: [CGPoint] = []; for i in 1..<corners.count { let (a, b) = (corners[i - 1], corners[i]), n = max(Int(hypot(b.0 - a.0, b.1 - a.1) / step), 1); for k in 0..<n { let t = Double(k) / Double(n); out.append(CGPoint(x: a.0 + (b.0 - a.0) * t, y: a.1 + (b.1 - a.1) * t)) } }; out.append(CGPoint(x: corners.last!.0, y: corners.last!.1)); return out }
let red = RGB(1, 0.08, 0.12), orange = RGB(1, 0.42, 0.05)

func notch(_ c: CGContext) {
    let r = CGPath(roundedRect: CGRect(x: 347, y: 50, width: 330, height: 122), cornerWidth: 42, cornerHeight: 42, transform: nil)
    c.setFillColor(cg(.zero)); c.addPath(r); c.fillPath(); c.setStrokeColor(cg(RGB(1, 0.7, 0.35), 0.85)); c.setLineWidth(6); c.addPath(r); c.strokePath()
}
// One beam bursts into an N, glowing hotter towards the middle
let icon = tile(orange, over: notch) { c, hot in
    beam(c, path([(168, 560), (268, 560), (300, 636), (352, 308), (672, 804), (724, 476), (756, 552), (856, 552)]), 50, hot) { _, p in let d = abs(p.x - 512) / 344; return ramp([RGB(1, 0.85, 0.35), RGB(1, 0.6, 0.1), orange, red, RGB(0.6, 0.02, 0.1)], d) }
}
let set = FileManager.default.temporaryDirectory.appending(path: "AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try? FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
// No smaller ones: macOS would put them on a gray plate, but makes them well out of the big ones.
for side in [128, 256, 512] { for scale in [1, 2] {
    let c = paper(side * scale, side * scale)
    put(c, icon, CGRect(x: 0, y: 0, width: side * scale, height: side * scale))
    try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: set.appending(path: "icon_\(side)x\(side)\(scale == 2 ? "@2x" : "").png"))
} }
let pack = try! Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: ["-c", "icns", set.path, "-o", "AppIcon.icns"])
pack.waitUntilExit()
exit(pack.terminationStatus)
