import AVFoundation
import AppKit
import SwiftUI
import Testing
@testable import ConvertCoeur

/// Le modèle de l'appli face au VRAI moteur Python du projet.
@MainActor @Suite(.serialized)
final class ConvertTests {
    static let projet = URL(filePath: #filePath).appending(path: "../../../..").standardized
    let tmp: URL
    let reglages: UserDefaults
    let suite = "test-im1convert-\(UUID().uuidString)"
    let m: Modele

    init() throws {
        tmp = FileManager.default.temporaryDirectory.appending(path: suite)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        reglages = try #require(UserDefaults(suiteName: suite))
        m = Modele(projet: Self.projet, reglages: reglages)
        m.dossier = tmp.appending(path: "convertis")         // n'existe pas encore : l'appli doit le créer
    }

    deinit {
        try? FileManager.default.removeItem(at: tmp)
        UserDefaults().removePersistentDomain(forName: suite)
    }

    func ffmpeg(_ nom: String, _ args: String...) throws -> URL {
        let u = tmp.appending(path: nom), p = Process()
        p.executableURL = URL(filePath: "/opt/homebrew/bin/ffmpeg")
        p.arguments = ["-v", "error", "-y"] + args + [u.path]
        try p.run()
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        return u
    }

    func film(_ s: Int) throws -> URL {
        try ffmpeg("Été à la mer \(s).mp4", "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=30", "-t", "\(s)", "-pix_fmt", "yuv420p")
    }

    func contenu() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: m.dossier.path))?.sorted() ?? [] }

    func attendreConversion() async throws {
        for _ in 0..<2000 {
            if case .conversion(_, .some) = m.etat { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("la conversion n'a pas commencé")
    }

    func resultat() throws -> Resultat {
        guard case .fini(let r) = m.etat else { throw ErreurMoteur(genre: .autre, message: "pas fini : \(m.etat) \(m.erreur ?? "")") }
        return r
    }

    @Test func video() async throws {
        m.ouvrir(try film(2))
        await m.attendre()
        #expect(m.etat == .pret && m.nomComplet == "ETEALAME.IMV")
        #expect(m.analyse?.details == "Vidéo, 640 × 360, 2 s")
        m.convertir()
        await m.attendre()
        let r = try resultat()
        #expect(m.analyse?.resultat.hasSuffix("sans son") == true)
        #expect(r.commande == "run play.imx etealame.imv" && contenu() == ["ETEALAME.IMV"])
        #expect(try Data(contentsOf: r.fichier).prefix(4) == Data("IMV1".utf8))
    }

    @Test func gifImageProgramme() async throws {
        let gif = try ffmpeg("a.gif", "-f", "lavfi", "-i", "testsrc2=size=320x240:rate=10", "-t", "1")
        let png = try ffmpeg("photo.png", "-f", "lavfi", "-i", "testsrc2=size=1600x900", "-frames:v", "1")
        let asm = Self.projet.appending(path: "exemples/cube.asm")
        for (f, profils, commande) in [(gif, 2, "run gif.imx a.ima"), (png, 2, "run gfx_img.imx photo.f16"), (asm, 0, "run cube.imx")] {
            m.ouvrir(f)
            await m.attendre()
            #expect(m.analyse?.genre.profils.count == profils)
            m.profil = m.analyse?.genre.profils.last
            m.convertir()
            await m.attendre()
            #expect(try resultat().commande == commande)
        }
        #expect(contenu() == ["A.IMA", "CUBE.IMX", "PHOTO.F16"])
    }

    @Test func apercuVideo() async throws {
        m.ouvrir(try film(6))
        await m.attendre()
        #expect(m.temps == 2)
        await m.attendreApercu()
        let a = m.apercu
        #expect(a.erreur == nil && !a.enCours && a.attente == nil && a.info == "2 s")
        #expect(a.original?.size == NSSize(width: 640, height: 360) && a.rendu?.size == NSSize(width: 256, height: 144))
        for k in 0...50 { m.temps = Double(k) / 10 }                    // curseur déplacé d'un coup
        await m.attendreApercu()
        #expect(m.apercu.info == "5 s")
        #expect(m.apercu.rendu?.tiffRepresentation != a.rendu?.tiffRepresentation)
    }

    @Test func apercuSuitLeProfil() async throws {
        m.ouvrir(try ffmpeg("a.gif", "-f", "lavfi", "-i", "testsrc2=size=240x240:rate=10", "-t", "1"))
        await m.attendre()
        await m.attendreApercu()
        #expect(m.apercu.info == "Image 1 sur 10" && m.analyse?.duree == 1)
        m.temps = 0.55
        await m.attendreApercu()
        #expect(m.apercu.info == "Image 6 sur 10")
        let zoom = m.apercu.rendu?.tiffRepresentation
        m.convertir()
        await m.attendre()
        _ = try resultat()
        m.profil = Genre.gif.profils.last
        #expect(m.etat == .pret)                                        // l'ancien résultat ne correspond plus
        await m.attendreApercu()
        #expect(zoom != nil && m.apercu.rendu?.tiffRepresentation != zoom)
    }

    @Test func convertirPendantLeChoixDesCouleurs() async throws {
        m.ouvrir(try film(10))
        await m.attendre()
        m.convertir()                                                   // l'aperçu calcule encore la palette
        await m.attendre()
        await m.attendreApercu()
        #expect(try resultat().fichier.lastPathComponent == "ETEALAME.IMV")
        #expect(m.apercu.rendu != nil && m.apercu.erreur == nil)
    }

    @Test func apercuProgramme() async throws {
        m.ouvrir(Self.projet.appending(path: "exemples/cube.asm"))
        await m.attendre()
        await m.attendreApercu()
        #expect(m.apercu.info?.hasSuffix("mots à partir de l'adresse 0x1000") == true && m.apercu.rendu == nil)
    }

    @Test func extraitVideo() async throws {
        m.ouvrir(try ffmpeg("f.mp4", "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=30", "-f", "lavfi", "-i", "sine=440", "-t", "20", "-pix_fmt", "yuv420p"))
        await m.attendre()
        await m.attendreApercu()
        m.lireExtrait()
        guard case .calcul = m.extrait else { Issue.record("pas de calcul"); return }
        await m.attendreExtrait()
        guard case .lecture(let film) = m.extrait else { Issue.record("pas de film : \(m.erreur ?? "")"); return }
        let a = AVURLAsset(url: film)
        let video = try #require(try await a.loadTracks(withMediaType: .video).first)
        let duree = try await a.load(.duration).seconds, taille = try await video.load(.naturalSize)
        #expect(abs(duree - 5) < 0.1 && taille == CGSize(width: 1024, height: 576))
        #expect(try await a.loadTracks(withMediaType: .audio).count == 1)
        // macOS sait vraiment le jouer : le lecteur avance
        let v = Lecteur.Vue(frame: NSRect(x: 0, y: 0, width: 256, height: 144))
        v.joueur.isMuted = true
        v.jouer(film)
        for _ in 0..<100 where !(v.joueur.currentTime().seconds >= 0.3) {   // vrai aussi pour NaN, avant le départ
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(v.joueur.currentTime().seconds >= 0.3)
        v.arreter()
        m.temps = 3                                                     // curseur déplacé : l'extrait ne correspond plus
        #expect(m.extrait == .aucun)
        await m.attendreApercu()
        #expect(m.apercu.info == "3 s")
    }

    @Test func extraitAbandonne() async throws {
        m.ouvrir(try film(20))
        await m.attendre()
        m.lireExtrait()
        m.convertir()                                                   // la conversion passe devant
        #expect(m.extrait == .aucun)
        await m.attendre()
        #expect(try resultat().fichier.lastPathComponent == "ETEALAME.IMV")
        m.lireExtrait()
        m.ouvrir(Self.projet.appending(path: "exemples/cube.asm"))
        await m.attendre()
        await m.attendreApercu()
        #expect(m.extrait == .aucun && m.erreur == nil && !m.extraitPossible)
    }

    @Test func leProfilChangeLeFichier() async throws {
        m.ouvrir(try ffmpeg("p.png", "-f", "lavfi", "-i", "testsrc2=size=1600x900", "-frames:v", "1"))
        await m.attendre()
        var vus: [Data] = []
        for p in Genre.image.profils {
            m.profil = p
            m.nom = "P\(vus.count)"
            m.convertir()
            await m.attendre()
            vus.append(try Data(contentsOf: resultat().fichier))
        }
        #expect(vus[0] != vus[1])
    }

    @Test func annulerPuisRecommencer() async throws {
        m.ouvrir(try film(40))
        await m.attendre()
        m.convertir()
        try await attendreConversion()
        m.ouvrir(Self.projet.appending(path: "exemples/cube.asm"))     // refusé pendant une conversion
        #expect(m.enConversion)
        m.annuler()
        await m.attendre()
        #expect(m.etat == .pret && m.erreur == nil && contenu().isEmpty)
        m.ouvrir(Self.projet.appending(path: "exemples/cube.asm"))
        await m.attendre()
        m.convertir()
        await m.attendre()
        #expect(try resultat().commande == "run cube.imx")
    }

    @Test func fichierDejaLa() async throws {
        m.ouvrir(Self.projet.appending(path: "exemples/cube.asm"))
        await m.attendre()
        m.convertir()
        await m.attendre()
        let f = try resultat().fichier
        try Data("ancien".utf8).write(to: f)
        m.convertir()
        await m.attendre()
        #expect(m.confirmerEcrasement && m.etat == .pret && m.erreur == nil)
        #expect(try Data(contentsOf: f) == Data("ancien".utf8))
        m.convertir(ecraser: true)
        await m.attendre()
        #expect(try Data(contentsOf: resultat().fichier).count > 1000)
    }

    @Test func erreurs() async throws {
        let texte = tmp.appending(path: "notes.txt")
        try Data("bonjour".utf8).write(to: texte)
        m.ouvrir(texte)
        await m.attendre()
        #expect(m.etat == .vide && m.fichier == nil && m.erreur?.contains("ni une vidéo") == true)
        let faux = tmp.appending(path: "faux.asm")
        try Data(".org 0x1100\nBIDULE R1\n".utf8).write(to: faux)
        m.ouvrir(faux)
        await m.attendre()
        await m.attendreApercu()
        #expect(m.erreur == nil && m.apercu.erreur?.contains("BIDULE") == true)
        m.convertir()
        await m.attendre()
        #expect(m.etat == .pret && m.erreur?.contains("BIDULE") == true)
    }

    @Test func ouvrirDeuxFichiersCoupSurCoup() async throws {
        m.ouvrir(try film(2))
        m.ouvrir(Self.projet.appending(path: "exemples/cube.asm"))
        await m.attendre()
        try await Task.sleep(for: .milliseconds(300))
        #expect(m.analyse?.genre == .asm && m.nom == "CUBE" && m.erreur == nil)
        #expect(m.apercu.original == nil && m.apercu.info != nil)       // l'aperçu est celui du 2e fichier
    }

    @Test func moteurTueEnPleineConversion() async throws {
        m.ouvrir(try film(40))
        await m.attendre()
        m.convertir()
        try await attendreConversion()
        kill(try #require(m.moteur.pid), SIGKILL)
        await m.attendre()
        #expect(m.etat == .pret && m.erreur?.contains("arrêté") == true)
        m.ouvrir(Self.projet.appending(path: "exemples/cube.asm"))      // relancé tout seul
        await m.attendre()
        #expect(m.etat == .pret && m.erreur == nil)
    }

    @Test func projetAbsent() async throws {
        let perdu = Modele(projet: tmp, reglages: reglages)
        perdu.ouvrir(Self.projet.appending(path: "exemples/cube.asm"))
        await perdu.attendre()
        #expect(perdu.etat == .vide && perdu.erreur?.contains("introuvable") == true)
    }

    @Test func moteurQuiNeDemarrePas() async throws {
        let f = FileManager.default, faux = tmp.appending(path: "faux")
        try f.createDirectory(at: faux.appending(path: ".venv/bin"), withIntermediateDirectories: true)
        try f.createDirectory(at: faux.appending(path: "outils"), withIntermediateDirectories: true)
        try f.createSymbolicLink(at: faux.appending(path: ".venv/bin/python"), withDestinationURL: Self.projet.appending(path: ".venv/bin/python").resolvingSymlinksInPath())
        try Data("import module_absent\n".utf8).write(to: faux.appending(path: "outils/im1convert.py"))
        let perdu = Modele(projet: faux, reglages: reglages)
        perdu.ouvrir(Self.projet.appending(path: "exemples/cube.asm"))
        await perdu.attendre()
        #expect(perdu.erreur?.contains("module_absent") == true, "message : \(perdu.erreur ?? "aucun")")
    }

    @Test func copieSurLaCarte() async throws {
        let carte = Carte(url: tmp.appending(path: "carte"), nom: "IM1")            // un dossier joue la carte
        try FileManager.default.createDirectory(at: carte.url, withIntermediateDirectories: true)
        m.ouvrir(try ffmpeg("a.gif", "-f", "lavfi", "-i", "testsrc2=size=320x240:rate=10", "-t", "1"))
        await m.attendre()
        m.copier(vers: carte)                                                       // rien de converti : sans effet
        #expect(m.copie == .aucun)
        m.convertir()
        await m.attendre()
        m.copier(vers: carte)
        #expect(m.occupe && !m.peutConvertir)
        await m.attendre()
        #expect(m.copie == .fait("Copié sur IM1, avec GIF.IMX") && !m.occupe && m.erreur == nil)
        let autre = Carte(url: tmp.appending(path: "autre"), nom: "AUTRE")
        m.simulerCartes([autre, carte])
        #expect(m.carteEcrite == carte)                                             // jamais proposer d'éjecter une autre carte
        m.simulerCartes([autre])
        #expect(m.carteEcrite == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: carte.url.path).sorted() == ["A.IMA", "GIF.IMX"])
        m.copier(vers: carte)
        await m.attendre()
        #expect(m.confirmerCopie == carte && m.copie == .aucun)
        m.copier(vers: carte, ecraser: true)
        await m.attendre()
        #expect(m.copie == .fait("Copié sur IM1"))
        m.nom = "AUTRE"
        #expect(m.etat == .pret && m.copie == .aucun)
        m.convertir()
        await m.attendre()
        m.copier(vers: Carte(url: tmp.appending(path: "retiree"), nom: "X"))
        await m.attendre()
        #expect(m.copie == .aucun && m.erreur?.contains("n'est plus là") == true)
    }

    /// Le faux moniteur de outils/test_im1send.py sur un pseudo-terminal : aucun vrai port n'est touché.
    func fauxIM1() throws -> (Process, String) {
        let p = Process(), sortie = Pipe()
        p.executableURL = Self.projet.appending(path: ".venv/bin/python")
        p.arguments = ["-c", "import os, pty, sys, time; sys.path.insert(0, sys.argv[1]); from test_im1send import FakeMonitor; m, s = pty.openpty(); "
            + "FakeMonitor(m, out_delay=0.00002).start(); print(os.ttyname(s), flush=True); time.sleep(60)", Self.projet.appending(path: "outils").path]
        p.standardOutput = sortie
        try p.run()
        return (p, String(decoding: sortie.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @Test func cable() async throws {
        let (p, port) = try fauxIM1()
        defer { p.terminate() }
        m.portCable = port
        m.ouvrir(Self.projet.appending(path: "exemples/cube.asm"))
        await m.attendre()
        m.envoyer()
        #expect(m.occupe)
        await m.attendre()
        #expect(m.cable == .fait("Envoyé, lancé et terminé") && m.erreur == nil && m.etat == .pret)
        m.garderSurSD = true                                                        // le faux moniteur ne sait pas écrire de SD : erreur
        #expect(m.cable == .aucun)
        m.envoyer()
        await m.attendre()
        #expect(m.cable == .aucun && m.erreur?.contains("pas été enregistré") == true)
        m.garderSurSD = false
        m.envoyer()
        for _ in 0..<1000 { if case .enCours(_, .some) = m.cable { break }; try await Task.sleep(for: .milliseconds(3)) }
        m.annuler()
        await m.attendre()
        #expect(m.cable == .aucun && m.erreur == nil)
        m.portCable = "/dev/cu.absent"
        m.envoyer()
        await m.attendre()
        #expect(m.erreur != nil && !m.occupe)
    }

    @Test func nomsEtDossier() {
        m.nom = "été à la mer"
        #expect(m.nom == "TLAMER")
        m.nom = "un-nom_trop_long"
        #expect(m.nom == "UN-NOM_T")
        #expect(Modele(projet: Self.projet, reglages: reglages).dossier.path == m.dossier.path)      // retenu d'une fois sur l'autre
        #expect(Modele.duree(5.42) == "5,4 s" && Modele.duree(219) == "3 min 39 s" && Modele.duree(59.7) == "1 min 00 s")
    }

    /// Images de la fenêtre dans chaque état : IM1_CAPTURES=/un/dossier swift test --filter captures
    @Test(.enabled(if: ProcessInfo.processInfo.environment["IM1_CAPTURES"] != nil))
    func captures() async throws {
        let dossier = URL(filePath: ProcessInfo.processInfo.environment["IM1_CAPTURES"]!)
        func photo(_ nom: String) throws {
            for (suffixe, apparence) in [("clair", NSAppearance.Name.aqua), ("sombre", .darkAqua)] {
                let v = NSHostingView(rootView: FenetrePrincipale(modele: m).background(Color(nsColor: .windowBackgroundColor)))
                let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 620), styleMask: [.titled], backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false
                w.appearance = NSAppearance(named: apparence)
                w.contentView = v
                v.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: .now + 0.3)
                let rep = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds))
                v.cacheDisplay(in: v.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: dossier.appending(path: "\(nom)_\(suffixe).png"))
            }
        }
        try photo("1_vide")
        m.ouvrir(try ffmpeg("anim.gif", "-f", "lavfi", "-i", "testsrc2=size=320x240:rate=10", "-t", "1"))
        await m.attendre()
        m.temps = 0.5
        await m.attendreApercu()
        try photo("2_gif")
        m.convertir()
        await m.attendre()
        try photo("3_fini")
        let carte = Carte(url: tmp.appending(path: "carte"), nom: "IM1")
        try FileManager.default.createDirectory(at: carte.url, withIntermediateDirectories: true)
        m.copier(vers: carte)
        await m.attendre()
        try photo("3b_copie")
        m.ouvrir(try film(40))
        await m.attendre()
        try photo("4_couleurs")
        await m.attendreApercu()
        m.convertir()
        try await attendreConversion()
        try photo("5_conversion")
        m.annuler()
        await m.attendre()
        m.lireExtrait()
        for _ in 0..<2000 { if case .calcul(_, .some) = m.extrait { break }; try await Task.sleep(for: .milliseconds(3)) }
        try photo("5b_extrait")
        m.arreterExtrait()
        m.annuler()
        await m.attendre()
        m.ouvrir(Self.projet.appending(path: "exemples/cube.asm"))
        await m.attendre()
        await m.attendreApercu()
        let (p, port) = try fauxIM1()
        defer { p.terminate() }
        m.portCable = port
        m.envoyer()
        await m.attendre()
        try photo("6_programme")
        m.erreur = "CUBE.IMX : dossier introuvable"
        try photo("7_erreur")
    }
}
