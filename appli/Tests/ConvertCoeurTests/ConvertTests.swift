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
        #expect(m.resume.hasSuffix("sans son"))
        #expect(r.commande == "video etealame.imv &" && contenu() == ["ETEALAME.IMV"] && r.details.contains("48 images"))
        #expect(try Data(contentsOf: r.fichier).prefix(4) == Data("IMV3".utf8))
        let carte = Carte(url: tmp.appending(path: "carte"), nom: "IM1")            // le lecteur fait partie d'Irchystem : le film seul
        try FileManager.default.createDirectory(at: carte.url, withIntermediateDirectories: true)
        m.copier(vers: carte)
        await m.attendre()
        #expect(m.copie == .fait("Copié sur IM1"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: carte.url.path) == ["ETEALAME.IMV"])
        m.profil = Genre.video.profils[1]                               // 320 × 180
        m.nom = "PETIT"
        m.convertir()
        await m.attendre()
        let petit = try resultat()
        #expect(petit.commande == "run film.imx petit.imv" && petit.details.contains("60 images") && m.resume.hasPrefix("320 × 180, 65 536 couleurs"))
        #expect(try Data(contentsOf: petit.fichier).prefix(4) == Data("IMV2".utf8))
        m.profil = Genre.video.profils.last                             // l'ancien format, sans carte graphique
        m.nom = "SEIZE"
        m.convertir()
        await m.attendre()
        let ancien = try resultat()
        #expect(ancien.commande == "run play.imx seize.imv" && m.nombreChangees == 0)
        #expect(try Data(contentsOf: ancien.fichier).prefix(4) == Data("IMV1".utf8))
        m.changer("fps", .nombre(10))
        m.profil = Genre.video.profils.first                            // 10 images par seconde : pas possible en 65 536 couleurs
        #expect(m.option("fps") == .nombre(0) && m.resume.hasPrefix("640 × 360, 65 536 couleurs, 24 images/s"))
        m.changer("fps", .nombre(10))
        await m.attendreApercu()
        #expect(m.apercu.erreur?.contains("24 à 30") == true)
    }

    /// 25 images par seconde pour une vidéo à 25 ; un réglage à la main passe avant.
    @Test func cadenceAutomatique() async throws {
        m.ouvrir(try ffmpeg("v25.mp4", "-f", "lavfi", "-i", "testsrc2=size=480x360:rate=25", "-t", "2", "-pix_fmt", "yuv420p"))
        await m.attendre()
        #expect(m.resume.contains("25 images/s") && m.nombreChangees == 0)
        m.convertir()
        await m.attendre()
        #expect(try resultat().details.contains("50 images"))
        m.changer("fps", .nombre(30))
        #expect(m.resume.contains("30 images/s") && m.nombreChangees == 1)
        m.changer("fps", .nombre(0))
        #expect(m.resume.contains("25 images/s") && m.nombreChangees == 0)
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
        #expect(a.original?.size == NSSize(width: 640, height: 360) && a.rendu?.size == NSSize(width: 640, height: 360))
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
        m.profil = Genre.video.profils.last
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
        #expect(abs(duree - 5) < 0.1 && taille == CGSize(width: 1280, height: 720))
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

    // MARK: mode avancé

    /// Le catalogue de l'appli et celui du moteur sont écrits dans deux langages : ils doivent dire la même chose.
    @Test func catalogueEtMoteurDAccord() async throws {
        let fichiers: [(Genre, URL)] = [
            (.video, try ffmpeg("v.mp4", "-f", "lavfi", "-i", "testsrc2=size=128x72:rate=30", "-f", "lavfi", "-i", "sine=440", "-t", "2", "-pix_fmt", "yuv420p")),
            (.gif, try ffmpeg("g.gif", "-f", "lavfi", "-i", "testsrc2=size=64x48:rate=10", "-t", "0.5")),
            (.image, try ffmpeg("i.png", "-f", "lavfi", "-i", "testsrc2=size=64x36", "-frames:v", "1"))]
        for (g, f) in fichiers + [(.anim, fichiers[0].1)] {
            let r = try await m.moteur.executer(Ordre(cmd: "analyser", fichier: f.path))
            let origine = try #require(g == .anim ? r.anim : r.options)
            let options = g.groupes.flatMap(\.options)
            #expect(Set(options.map(\.nom)) == Set(origine.keys) && options.count == origine.count)
            for o in options {
                #expect(!o.aide.isEmpty)
                let v = try #require(origine[o.nom])
                var essais: [Valeur] = []
                switch (o.controle, v) {
                case (.interrupteur, .booleen(let b)): essais = [.booleen(!b)]
                case (.choix(let c), .texte(let t)):
                    #expect(c.contains { $0.valeur == t })
                    essais = c.map { .texte($0.valeur) }
                case (.curseur(let b, _, _), .nombre(let n)):
                    #expect(b.contains(n))
                    essais = [.nombre(b.lowerBound), .nombre(b.upperBound)]
                case (.entier(let b, _, _), .nombre(let n)):
                    #expect(b.contains(Int(n)))
                    essais = [.nombre(Double(b.lowerBound)), .nombre(Double(b.upperBound))]
                case (.instant, .nombre): essais = [.nombre(1)]
                case (.texte(let exemple), .texte): essais = [.texte(exemple)]
                case (.couleurs16, .texte(let t)): essais = [.texte(t), .texte("C:1")]
                case (.couleur, .texte): essais = [.texte(""), .texte("255,0,10")]
                default: Issue.record("\(o.nom) : le contrôle ne va pas avec la valeur \(v)")
                }
                for e in essais {
                    var opt = [o.nom: e]
                    if o.nom == "melange" || o.nom == "couleurs" || o.nom == "seuil" { opt["mode"] = .texte("nb") }
                    if g == .video, ["fps", "palette_auto", "tramage_pixel", "stabilite_pixel", "double_tampon", "budget"].contains(o.nom) { opt["mode"] = .texte("pixel") }
                    if g == .anim, o.nom == "definition" { opt["duree"] = .nombre(0.2) }     // en 1280 × 720, 2 s de vidéo ne tiennent pas en mémoire
                    do { _ = try await m.moteur.executer(Ordre(cmd: "apercu", fichier: f.path, vers: g == .anim ? "anim" : nil, options: opt, temps: 0)) }
                    catch { Issue.record("\(g) \(o.nom) = \(e) : \(error.localizedDescription)") }
                }
            }
        }
    }

    @Test func reglagesAvances() async throws {
        m.ouvrir(try ffmpeg("f.mp4", "-f", "lavfi", "-i", "testsrc2=size=320x180:rate=30", "-f", "lavfi", "-i", "sine=440", "-t", "6", "-pix_fmt", "yuv420p"))
        await m.attendre()
        await m.attendreApercu()
        let normal = m.apercu.rendu?.tiffRepresentation
        #expect(m.nombreChangees == 0 && m.resume == "640 × 360, 65 536 couleurs, 24 images/s, pour une fenêtre d'Irchystem, avec le son")
        func noms() -> Set<String> { Set(m.groupesVisibles.flatMap { $0.options.map(\.nom) }) }
        #expect(noms().isSuperset(of: ["fps", "saturation"]) && !noms().contains("budget"))
        m.changer("mode", .texte("pixel"))
        #expect(m.nombreChangees == 0 && m.resume == "256 × 144, 16 couleurs choisies d'après la vidéo, avec le son")
        #expect(noms().contains("budget") && !noms().contains("seuil") && !noms().contains("simplicite"))
        m.changer("budget", .nombre(3000))
        m.changer("mode", .texte("nb"))
        await m.attendreApercu()
        #expect(noms().isSuperset(of: ["trame", "couleurs"]) && noms().isDisjoint(with: ["budget", "saturation", "seuil"]))
        #expect(m.optionsActives == ["mode": .texte("nb")] && m.nombreChangees == 1)       // budget : sans effet ici, pas envoyé
        #expect(m.apercu.rendu?.size == NSSize(width: 256, height: 192) && m.resume == "256 × 192, 2 couleurs, avec le son")
        // extrait à convertir, pris au curseur
        m.temps = 2
        m.prendreInstant("debut")
        m.temps = 1
        m.prendreInstant("duree")                                       // avant le début : sans effet
        #expect(m.option("duree") == .nombre(0))
        m.temps = 3.5
        m.prendreInstant("duree")
        #expect(m.option("debut") == .nombre(2) && m.option("duree") == .nombre(1.5))
        m.changer("son", .booleen(false))
        #expect(m.resume.hasSuffix("sans son") && !noms().contains("gain"))
        m.convertir()
        await m.attendre()
        #expect(try resultat().details.contains("45 images"))
        m.changer("fps", .nombre(10))
        #expect(m.etat == .pret)                                        // le résultat ne correspond plus
        m.retablir()
        await m.attendreApercu()
        #expect(m.nombreChangees == 0 && m.apercu.rendu?.size == NSSize(width: 640, height: 360))
        m.temps = 2
        await m.attendreApercu()
        #expect(normal != nil && m.apercu.rendu?.tiffRepresentation == normal)              // retour exact au rendu d'origine
    }

    @Test func reglagesGardesParGenre() async throws {
        let f = try film(3)
        m.ouvrir(f)
        await m.attendre()
        m.changer("contraste", .nombre(1.5))
        m.changer("debut", .nombre(1))
        m.ouvrir(try ffmpeg("p.png", "-f", "lavfi", "-i", "testsrc2=size=1600x900", "-frames:v", "1"))
        await m.attendre()
        #expect(m.nombreChangees == 0 && m.profil?.nom == "Normal")
        m.changer("tramage", .texte("bayer"))
        #expect(m.profil == nil && m.nombreChangees == 1)               // ni « Normal » ni « Tramé »
        m.profil = Genre.image.profils.last
        #expect(m.option("tramage") == .texte("floyd") && m.nombreChangees == 0)
        m.changer("largeur", .nombre(321))                              // impaire : refusée, avec une explication
        await m.attendreApercu()
        #expect(m.apercu.erreur?.contains("pair") == true)
        m.ouvrir(f)
        await m.attendre()
        #expect(m.option("contraste") == .nombre(1.5) && m.option("debut") == .nombre(0))
        #expect(m.groupesVisibles.allSatisfy { $0.titre != "Son" })     // cette vidéo n'a pas de son
    }

    @Test func videoEnAnimation() async throws {
        m.ouvrir(try film(20))
        await m.attendre()
        m.changer("debut", .nombre(4))
        #expect(!m.enAnimation && m.nomComplet == "ETEALAME.IMV")
        m.enAnimation = true
        #expect(m.nomComplet == "ETEALAME.IMA" && m.profil?.nom == "Image entière" && m.nombreChangees == 1)
        #expect(m.bornesAnim == (4, 9) && m.temps == 20 / 3)
        m.enAnimation = false
        m.temps = 12
        m.enAnimation = true
        #expect(m.temps == 4)                                           // l'aperçu montre l'extrait
        #expect(m.bornesAnim == (4, 9))                                 // le même début, 5 s
        m.temps = 15
        await m.attendreApercu()
        #expect(m.apercu.erreur == nil && m.apercu.info == "Hors de l'extrait" && m.apercu.rendu != nil)
        m.temps = 6
        m.prendreInstant("duree")
        await m.attendreApercu()
        #expect(m.bornesAnim == (4, 6) && m.apercu.erreur == nil && m.apercu.rendu?.size == NSSize(width: 640, height: 360))
        m.temps = 5
        await m.attendreApercu()
        #expect(m.apercu.info == "Image 16 sur 30")
        m.lireExtrait()
        await m.attendreExtrait()
        guard case .lecture(let boucle) = m.extrait else { Issue.record("pas d'extrait : \(m.erreur ?? "")"); return }
        let secondes = try await AVURLAsset(url: boucle).load(.duration).seconds
        #expect(abs(secondes - 2) < 0.05)
        m.convertir()
        await m.attendre()
        let r = try resultat()
        #expect(r.commande == "run gif.imx etealame.ima" && r.details.contains("30 images de 640 × 360") && contenu() == ["ETEALAME.IMA"])
        #expect(try Data(contentsOf: r.fichier).prefix(4) == Data("IMA2".utf8) && m.resume.hasPrefix("Jusqu'à 1280 × 720, 65 536 couleurs"))
        m.changer("definition", .texte("16"))                           // l'ancien format reste au choix
        await m.attendreApercu()
        #expect(m.apercu.rendu?.size == NSSize(width: 256, height: 144) && m.resume == "256 × 144, 16 couleurs, lu en boucle, sans son")
        m.changer("definition", .texte("auto"))
        m.changer("duree", .nombre(0))                                  // 16 s à 15 images/s : trop
        await m.attendreApercu()
        #expect(m.apercu.erreur?.contains("224 images au plus, soit 14,9 s") == true)
        m.enAnimation = false
        await m.attendreApercu()
        #expect(m.etat == .pret && m.nomComplet == "ETEALAME.IMV" && m.apercu.erreur == nil && m.option("debut") == .nombre(4))
        m.ouvrir(try film(3))                                           // une nouvelle vidéo redevient une vidéo
        await m.attendre()
        #expect(!m.enAnimation)
    }

    @Test func instantsEtCouleurs() {
        #expect(lireInstant("80") == 80 && lireInstant("1:20") == 80 && lireInstant("1:02:03,5") == 3723.5)
        #expect(lireInstant("abc") == nil && lireInstant("1::2") == nil && lireInstant("-3") == nil && lireInstant("nan") == nil)
        #expect(ecrireInstant(80) == "1:20" && ecrireInstant(5.5) == "0:05.5" && ecrireInstant(59.96) == "1:00")
        #expect(ReglageOption.texte(ReglageOption.couleur("255,128,7")) == "255,128,7")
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
        func photo(_ nom: String, _ l: CGFloat = 760, _ h: CGFloat = 620) throws {
            for (suffixe, apparence) in [("clair", NSAppearance.Name.aqua), ("sombre", .darkAqua)] {
                let v = NSHostingView(rootView: FenetrePrincipale(modele: m).background(Color(nsColor: .windowBackgroundColor)))
                let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: l, height: h), styleMask: [.titled], backing: .buffered, defer: false)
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
        m.changer("duree", .nombre(1))
        m.convertir()
        await m.attendre()
        try photo("5c_video_finie")
        m.changer("duree", .nombre(0))
        m.lireExtrait()
        for _ in 0..<2000 { if case .calcul(_, .some) = m.extrait { break }; try await Task.sleep(for: .milliseconds(3)) }
        try photo("5b_extrait")
        UserDefaults.standard.set(true, forKey: "voletAvance")
        defer { UserDefaults.standard.removeObject(forKey: "voletAvance") }
        m.arreterExtrait()
        m.changer("contraste", .nombre(1.2))
        m.changer("debut", .nombre(12))
        await m.attendreApercu()
        try photo("8_avance_pixel", 920, 1250)
        m.changer("mode", .texte("nb"))
        m.changer("trame", .texte("seuil"))
        await m.attendreApercu()
        try photo("8_avance_nb", 920, 1250)
        m.ouvrir(try ffmpeg("anim.gif", "-f", "lavfi", "-i", "testsrc2=size=320x240:rate=10", "-t", "1"))
        await m.attendre()
        m.changer("fond", .texte("255,128,0"))
        await m.attendreApercu()
        try photo("8_avance_gif", 920, 620)
        m.ouvrir(try film(20))
        await m.attendre()
        m.enAnimation = true
        await m.attendreApercu()
        try photo("9_animation", 920, 700)
        UserDefaults.standard.set(false, forKey: "voletAvance")
        m.temps = 2
        await m.attendreApercu()
        m.convertir()
        await m.attendre()
        try photo("9_animation_simple", 580, 600)
        UserDefaults.standard.set(true, forKey: "voletAvance")
        m.ouvrir(try ffmpeg("son.mp4", "-f", "lavfi", "-i", "testsrc2=size=320x180:rate=30", "-f", "lavfi", "-i", "sine=440", "-t", "3", "-pix_fmt", "yuv420p"))
        await m.attendre()
        m.changer("mode", .texte("case"))
        await m.attendreApercu()
        try photo("8_avance_case", 920, 1250)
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
