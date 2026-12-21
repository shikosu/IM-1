// main.swift : la fenêtre de l'émulateur IM-1 (outils/im1fenetre.py la lance et lui parle par ses tubes stdin / stdout).
// Compilation (faite toute seule par im1fenetre.py au premier lancement) :
//     swiftc -O -swift-version 5 outils/fenetre/main.swift -o build/emu/im1fenetre
//
// Ce programme ne sait rien de l'IM-1 : il montre une image et transmet la souris et le clavier du Mac.
//
// Python -> fenêtre (stdin), des lignes ASCII ; « I » est suivi des octets de l'image :
//   I F L H N\n + N octets   image RGB565, 2 octets par pixel (petit-boutiste), L × H pixels ; converti ICI en 8 bits par composante :
//                            R8 = {R5, R5[4:2]}, V8 = {V6, V6[5:4]}, B8 = {B5, B5[4:2]} (rapport 16 §7.2)
//   I R L H N\n + N octets   image RVB 24 bits, 3 octets par pixel (R, V, B) : texte et modes hérités, couleurs sur 8 bits
//   T titre\n                titre de la fenêtre (UTF-8)
//   C chemin\n               écrit la dernière image reçue dans un fichier PNG ; répond « C ok » ou « C erreur … »
//   V chemin\n               écrit dans un PNG ce que la vue de la fenêtre dessine (essai de la vraie fenêtre) ; répond « V ok »
//   Q\n                      quitter
// Fenêtre -> Python (stdout), une ligne par message :
//   P                        la fenêtre est prête (ou, avec --sans-fenetre, le convertisseur)
//   M dx dy b                déplacement relatif de la souris en points (entiers) et boutons enfoncés (bit 0 gauche, 1 droit, 2 milieu)
//   K code e                 touche du Mac (code « keyCode » de macOS, PAS un code HID : la traduction est faite par Python), e = 1 enfoncée, 0 relâchée
//   G e                      le pointeur est capturé (1) ou libéré (0)
//   X                        la fenêtre a été fermée
// Option --sans-fenetre : pas de fenêtre ni d'AppKit graphique, seulement la conversion et les commandes C et Q (pour les tests).
import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

signal(SIGPIPE, SIG_IGN)

// ---------- vers Python ----------
let verrouSortie = NSLock()
func envoyer(_ s: String) {
    verrouSortie.lock()
    defer { verrouSortie.unlock() }
    let octets = Array((s + "\n").utf8)
    var fait = 0
    while fait < octets.count {
        let n = octets[fait...].withUnsafeBytes { write(1, $0.baseAddress, $0.count) }
        if n <= 0 { return }
        fait += n
    }
}

// ---------- depuis Python ----------
final class Lecteur {
    private var tampon = [UInt8]()
    private var debut = 0
    private func remplir() -> Bool {
        var buf = [UInt8](repeating: 0, count: 1 << 20)
        let n = read(0, &buf, buf.count)
        if n <= 0 { return false }
        if debut == tampon.count { tampon.removeAll(keepingCapacity: true); debut = 0 }
        tampon.append(contentsOf: buf[0..<n])
        return true
    }
    func ligne() -> String? {
        var vus = 0                                         // octets déjà examinés depuis `debut`
        while true {
            while debut + vus < tampon.count {
                if tampon[debut + vus] == 10 {
                    let s = String(decoding: tampon[debut..<debut + vus], as: UTF8.self)
                    debut += vus + 1
                    return s
                }
                vus += 1
            }
            if !remplir() { return nil }
        }
    }
    func octets(_ n: Int) -> [UInt8]? {
        while tampon.count - debut < n { if !remplir() { return nil } }
        let r = Array(tampon[debut..<debut + n])
        debut += n
        return r
    }
}

// ---------- conversion RGB565 -> RGBA ----------
// pixel en mémoire = octets R, V, B, 0xFF ; lu comme UInt32 petit-boutiste : R | V << 8 | B << 16 | 0xFF << 24
let table565: [UInt32] = (0..<65536).map { m in
    let r = (m >> 11) & 31, v = (m >> 5) & 63, b = m & 31
    let r8 = UInt32((r << 3) | (r >> 2)), v8 = UInt32((v << 2) | (v >> 4)), b8 = UInt32((b << 3) | (b >> 2))
    return r8 | (v8 << 8) | (b8 << 16) | 0xFF00_0000
}

func convertir565(_ src: [UInt8], _ n: Int) -> [UInt32] {
    var dst = [UInt32](repeating: 0, count: n)
    src.withUnsafeBytes { s in
        dst.withUnsafeMutableBufferPointer { d in
            table565.withUnsafeBufferPointer { t in
                for i in 0..<n {
                    let lo = UInt16(s[2 * i]), hi = UInt16(s[2 * i + 1])
                    d[i] = t[Int(lo | (hi << 8))]
                }
            }
        }
    }
    return dst
}

func convertir888(_ src: [UInt8], _ n: Int) -> [UInt32] {
    var dst = [UInt32](repeating: 0, count: n)
    for i in 0..<n {
        dst[i] = UInt32(src[3 * i]) | (UInt32(src[3 * i + 1]) << 8) | (UInt32(src[3 * i + 2]) << 16) | 0xFF00_0000
    }
    return dst
}

func fabriquerImage(_ px: [UInt32], _ l: Int, _ h: Int) -> CGImage? {
    let donnees = px.withUnsafeBufferPointer { Data(buffer: $0) }
    guard let fournisseur = CGDataProvider(data: donnees as CFData) else { return nil }
    return CGImage(width: l, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4 * l,
                   space: CGColorSpaceCreateDeviceRGB(),
                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                   provider: fournisseur, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
}

func ecrirePNG(_ image: CGImage, _ chemin: String) -> Bool {
    guard let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: chemin) as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { return false }
    CGImageDestinationAddImage(dest, image, nil)
    return CGImageDestinationFinalize(dest)
}

// ---------- clavier : touches de modificateur (flagsChanged) ----------
// bits « dépendants du matériel » de modifierFlags.rawValue (IOKit NX_DEVICE…KEYMASK) pour chaque keyCode de modificateur
let masquesModificateurs: [UInt16: UInt] = [0x3B: 0x0001, 0x38: 0x0002, 0x3C: 0x0004, 0x37: 0x0008, 0x36: 0x0010,
                                             0x3A: 0x0020, 0x3D: 0x0040, 0x3E: 0x2000]

// ---------- la vue ----------
final class VueEcran: NSView {
    var capturee = false
    var boutons = 0
    var restantX = 0.0, restantY = 0.0
    var enfoncees = Set<UInt16>()

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func installerCalque() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.contentsGravity = .resizeAspect
        layer?.magnificationFilter = .nearest
        layer?.minificationFilter = .trilinear
    }

    func capturer() {
        if capturee { return }
        capturee = true
        restantX = 0; restantY = 0
        CGAssociateMouseAndMouseCursorPosition(0)
        NSCursor.hide()
        envoyer("G 1")
    }

    func liberer() {
        if capturee {
            capturee = false
            CGAssociateMouseAndMouseCursorPosition(1)
            NSCursor.unhide()
            envoyer("G 0")
        }
        if boutons != 0 { boutons = 0; envoyer("M 0 0 0") }
        for k in enfoncees { envoyer("K \(k) 0") }
        enfoncees.removeAll()
    }

    // souris : relative, comme une vraie. Le premier clic capture le pointeur et n'est pas transmis.
    func bouger(_ e: NSEvent) {
        guard capturee else { return }
        restantX += Double(e.deltaX)
        restantY += Double(e.deltaY)
        let dx = Int(restantX.rounded(.towardZero)), dy = Int(restantY.rounded(.towardZero))
        restantX -= Double(dx); restantY -= Double(dy)
        if dx != 0 || dy != 0 { envoyer("M \(dx) \(dy) \(boutons)") }
    }
    func bouton(_ e: NSEvent, _ bit: Int, _ bas: Bool) {
        if !capturee {
            if bas { capturer() }
            return
        }
        let avant = boutons
        if bas { boutons |= bit } else { boutons &= ~bit }
        if boutons != avant { envoyer("M 0 0 \(boutons)") }
    }
    override func mouseMoved(with e: NSEvent) { bouger(e) }
    override func mouseDragged(with e: NSEvent) { bouger(e) }
    override func rightMouseDragged(with e: NSEvent) { bouger(e) }
    override func otherMouseDragged(with e: NSEvent) { bouger(e) }
    override func mouseDown(with e: NSEvent) { bouton(e, 1, true) }
    override func mouseUp(with e: NSEvent) { bouton(e, 1, false) }
    override func rightMouseDown(with e: NSEvent) { bouton(e, 2, true) }
    override func rightMouseUp(with e: NSEvent) { bouton(e, 2, false) }
    override func otherMouseDown(with e: NSEvent) { bouton(e, e.buttonNumber == 2 ? 4 : 0, true) }
    override func otherMouseUp(with e: NSEvent) { bouton(e, e.buttonNumber == 2 ? 4 : 0, false) }

    // clavier : le keyCode de macOS désigne une POSITION physique de touche ; Python le traduit en code HID
    func touche(_ code: UInt16, _ bas: Bool) {
        if bas { enfoncees.insert(code) } else { enfoncees.remove(code) }
        envoyer("K \(code) \(bas ? 1 : 0)")
    }
    override func keyDown(with e: NSEvent) { if !e.isARepeat { touche(e.keyCode, true) } }
    override func keyUp(with e: NSEvent) { touche(e.keyCode, false) }
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        // pointeur capturé : Cmd + touche va à l'IM-1 et non aux menus (Ctrl + Alt libère, puis Cmd+Q quitte)
        if capturee && e.type == .keyDown {
            if !e.isARepeat { touche(e.keyCode, true) }
            return true
        }
        return false
    }
    override func flagsChanged(with e: NSEvent) {
        let raw = e.modifierFlags.rawValue
        if capturee && e.modifierFlags.contains(.control) && e.modifierFlags.contains(.option) {
            liberer()                                       // Ctrl + Alt : rendre le pointeur au Mac
            return
        }
        if e.keyCode == 0x39 {                              // Verr. Maj : bascule, vue comme enfoncée tant qu'elle est allumée
            touche(0x39, e.modifierFlags.contains(.capsLock))
        } else if let m = masquesModificateurs[e.keyCode] {
            touche(e.keyCode, raw & m != 0)
        }
    }
}

// ---------- état commun ----------
var derniereImage: CGImage? = nil
let verrouImage = NSLock()
let sansFenetre = CommandLine.arguments.contains("--sans-fenetre")
var vue: VueEcran? = nil
var fenetre: NSWindow? = nil

func recevoirImage(_ fmt: String, _ l: Int, _ h: Int, _ octets: [UInt8]) {
    let n = l * h
    let px = fmt == "F" ? convertir565(octets, n) : convertir888(octets, n)
    guard let img = fabriquerImage(px, l, h) else { return }
    verrouImage.lock(); derniereImage = img; verrouImage.unlock()
    if !sansFenetre {
        DispatchQueue.main.async {
            vue?.layer?.contents = img
            if let f = fenetre, f.contentAspectRatio.width != CGFloat(l) {
                f.contentAspectRatio = NSSize(width: l, height: h)
            }
        }
    }
}

func capturerVue(_ chemin: String) -> Bool {
    var ok = false
    DispatchQueue.main.sync {
        guard let v = vue, let calque = v.layer else { return }
        let l = Int(v.bounds.width), h = Int(v.bounds.height)
        guard l > 0, h > 0,
              let ctx = CGContext(data: nil, width: l, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return }
        calque.render(in: ctx)
        if let img = ctx.makeImage() { ok = ecrirePNG(img, chemin) }
    }
    return ok
}

// ---------- boucle de lecture (fil séparé en mode fenêtre) ----------
func lireCommandes() {
    let lecteur = Lecteur()
    while let l = lecteur.ligne() {
        if l.hasPrefix("I ") {
            let p = l.split(separator: " ")
            guard p.count == 5, let largeur = Int(p[2]), let hauteur = Int(p[3]), let n = Int(p[4]), let data = lecteur.octets(n) else {
                envoyer("E image mal formée"); continue
            }
            recevoirImage(String(p[1]), largeur, hauteur, data)
            envoyer("I ok")
        } else if l.hasPrefix("T ") {
            let titre = String(l.dropFirst(2))
            DispatchQueue.main.async { fenetre?.title = titre }
        } else if l.hasPrefix("C ") {
            verrouImage.lock(); let img = derniereImage; verrouImage.unlock()
            if let img = img, ecrirePNG(img, String(l.dropFirst(2))) { envoyer("C ok") } else { envoyer("C erreur : pas d'image ou fichier illisible") }
        } else if l.hasPrefix("V ") {
            envoyer(sansFenetre ? "V erreur : pas de fenêtre" : (capturerVue(String(l.dropFirst(2))) ? "V ok" : "V erreur"))
        } else if l == "Q" {
            break
        }
    }
    if sansFenetre { exit(0) }
    DispatchQueue.main.async { NSApplication.shared.terminate(nil) }
}

// ---------- démarrage ----------
if sansFenetre {
    envoyer("P")
    lireCommandes()
} else {
    final class Delegue: NSObject, NSApplicationDelegate, NSWindowDelegate {
        func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
        func windowWillClose(_ n: Notification) { vue?.liberer(); envoyer("X") }
        func windowDidResignKey(_ n: Notification) { vue?.liberer() }
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let delegue = Delegue()
    app.delegate = delegue

    let menuPrincipal = NSMenu()
    let itemApp = NSMenuItem()
    menuPrincipal.addItem(itemApp)
    let sousMenu = NSMenu()
    sousMenu.addItem(NSMenuItem(title: "Quitter", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    itemApp.submenu = sousMenu
    app.mainMenu = menuPrincipal

    let ecran = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
    let echelle = min(1.0, min(ecran.width * 0.95 / 1280, ecran.height * 0.90 / 720))
    let taille = NSSize(width: (1280 * echelle).rounded(), height: (720 * echelle).rounded())
    let f = NSWindow(contentRect: NSRect(origin: .zero, size: taille), styleMask: [.titled, .closable, .miniaturizable, .resizable],
                     backing: .buffered, defer: false)
    f.title = "IM-1"
    f.contentAspectRatio = NSSize(width: 1280, height: 720)
    f.acceptsMouseMovedEvents = true
    f.delegate = delegue
    f.isReleasedWhenClosed = false
    let v = VueEcran(frame: NSRect(origin: .zero, size: taille))
    v.autoresizingMask = [.width, .height]
    v.installerCalque()
    f.contentView = v
    f.center()
    f.makeKeyAndOrderFront(nil)
    f.makeFirstResponder(v)
    app.activate(ignoringOtherApps: true)
    fenetre = f
    vue = v

    Thread.detachNewThread { lireCommandes() }
    envoyer("P")
    app.run()
}
