// Dessine l'icône de l'appli : une puce avec une flèche. Usage : swift icone.swift Icone.icns
import AppKit

func dessin(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform()
    t.scale(by: CGFloat(px) / 1024)
    t.concat()
    let fond = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(srgbRed: 0.13, green: 0.36, blue: 0.40, alpha: 1), ending: NSColor(srgbRed: 0.05, green: 0.17, blue: 0.21, alpha: 1))!
        .draw(in: fond, angle: -90)
    NSColor(srgbRed: 0.93, green: 0.78, blue: 0.42, alpha: 1).setFill()          // pattes dorées
    for i in 0..<4 {
        let p = 352 + CGFloat(i) * 88
        for r in [NSRect(x: p, y: 226, width: 56, height: 80), NSRect(x: p, y: 718, width: 56, height: 80),
                  NSRect(x: 226, y: p, width: 80, height: 56), NSRect(x: 718, y: p, width: 80, height: 56)] {
            NSBezierPath(roundedRect: r, xRadius: 10, yRadius: 10).fill()
        }
    }
    NSColor(srgbRed: 0.95, green: 0.96, blue: 0.95, alpha: 1).setFill()          // boîtier
    NSBezierPath(roundedRect: NSRect(x: 292, y: 292, width: 440, height: 440), xRadius: 44, yRadius: 44).fill()
    let f = NSBezierPath()                                                       // flèche : le fichier entre dans la puce
    f.move(to: NSPoint(x: 512, y: 640)); f.line(to: NSPoint(x: 512, y: 400))
    f.move(to: NSPoint(x: 412, y: 494)); f.line(to: NSPoint(x: 512, y: 394)); f.line(to: NSPoint(x: 612, y: 494))
    f.lineWidth = 52; f.lineCapStyle = .round; f.lineJoinStyle = .round
    NSColor(srgbRed: 0.09, green: 0.29, blue: 0.33, alpha: 1).setStroke()
    f.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let sortie = CommandLine.arguments[1]
let jeu = FileManager.default.temporaryDirectory.appending(path: "im1-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: jeu, withIntermediateDirectories: true)
for c in [16, 32, 128, 256, 512] {
    try dessin(c).write(to: jeu.appending(path: "icon_\(c)x\(c).png"))
    try dessin(2 * c).write(to: jeu.appending(path: "icon_\(c)x\(c)@2x.png"))
}
let p = Process()
p.executableURL = URL(filePath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", jeu.path, "-o", sortie]
try p.run()
p.waitUntilExit()
try FileManager.default.removeItem(at: jeu)
exit(p.terminationStatus)
