import AppKit
import Observation

public enum Genre: String, Sendable {
    case video, gif, image, asm
    case anim                                               // une vidéo convertie en animation lue en boucle, comme un GIF

    var libelle: String {
        switch self {
        case .video, .anim: "Vidéo"
        case .gif: "GIF animé"
        case .image: "Image"
        case .asm: "Programme"
        }
    }
    var symbole: String {
        switch self {
        case .video, .anim: "film"
        case .gif: "square.stack.3d.forward.dottedline"
        case .image: "photo"
        case .asm: "chevron.left.forwardslash.chevron.right"
        }
    }
    var ext: String {
        switch self {
        case .video: "IMV"
        case .gif, .anim: "IMA"
        case .image: "F16"
        case .asm: "IMX"
        }
    }
    var profils: [Profil] {
        switch self {
        case .asm: []
        case .video: [Profil(nom: "640 × 360", options: ["mode": .texte("film3")]),
                      Profil(nom: "320 × 180", options: ["mode": .texte("film")]),
                      Profil(nom: "16 couleurs", options: ["mode": .texte("pixel")])]
        case .gif: [Profil(nom: "Zoom sur le dessin", options: ["cadrage": .texte("zoom")]),
                    Profil(nom: "Image entière", options: ["cadrage": .texte("entier")])]
        case .anim: [Profil(nom: "Image entière", options: ["cadrage": .texte("entier"), "fond": .texte("0,0,0")]),
                     Profil(nom: "Zoom sur le dessin", options: ["cadrage": .texte("zoom"), "fond": .texte("")])]
        case .image: [Profil(nom: "Normal", options: ["tramage": .texte("aucun")]),
                      Profil(nom: "Tramé", options: ["tramage": .texte("floyd")])]
        }
    }
}

struct Profil: Identifiable, Hashable, Sendable {
    let nom: String
    let options: [String: Valeur]
    var id: String { nom }
}

public struct Analyse: Equatable, Sendable {
    var genre: Genre
    let details: String
    let son: Bool
    let duree: Double                                       // 0 : rien à parcourir (image, programme, GIF d'une image)
    var cadence = 24                                        // vidéo en 640 × 360 : images par seconde quand le réglage est automatique
}

public struct Resultat: Equatable, Sendable {
    let fichier: URL
    let commande: String
    let details: String
}

/// L'original et le rendu IM-1, côte à côte.
struct Apercu {
    var original, rendu: NSImage?
    var info: String?                                       // « Image 4 sur 24 », « 1 260 mots à partir de 0x1000 »
    var attente: String?                                    // « Choix des 16 couleurs, 40 % »
    var enCours = false
    var erreur: String?
}

/// Quelques secondes telles que l'IM-1 les jouera, avec le son.
enum Extrait: Equatable {
    case aucun
    case calcul(String, Double?)
    case lecture(URL)
}

public enum Etat: Equatable, Sendable {
    case vide, analyse, pret
    case conversion(etape: String, part: Double?)       // part : 0 à 1, nil si inconnue
    case fini(Resultat)
}

/// L'état de la fenêtre. Un seul fichier à la fois.
@MainActor @Observable
public final class Modele {
    public private(set) var etat = Etat.vide
    public private(set) var fichier: URL?
    public private(set) var analyse: Analyse?
    public var erreur: String?
    public var confirmerEcrasement = false
    /// Valeurs d'origine des options (données par le moteur), et celles que l'utilisateur a changées.
    private var origine: [String: Valeur] = [:]
    /// Valeurs d'origine pour chaque forme que le fichier peut prendre (une vidéo : .IMV ou .IMA).
    private var origines: [Genre: [String: Valeur]] = [:]
    private var changees: [String: Valeur] = [:]
    /// Réglages gardés pour le prochain fichier du même genre.
    private var memoire: [Genre: [String: Valeur]] = [:]
    /// Le choix simple de la fenêtre principale ; nil si le volet avancé a choisi autre chose.
    var profil: Profil? {
        get { analyse?.genre.profils.first { $0.options.allSatisfy { option($0.key) == $0.value } } }
        set { newValue?.options.forEach { changer($0.key, $0.value) } }
    }
    private(set) var apercu = Apercu()
    private(set) var extrait = Extrait.aucun
    /// Les cartes SD présentes dans le Mac.
    private(set) var cartes: [Carte] = []
    private(set) var copie = Transfert.aucun
    private(set) var cable = Transfert.aucun
    /// La carte qu'on vient d'écrire, tant qu'elle est là : la seule que l'appli propose d'éjecter.
    var carteEcrite: Carte? { cartes.first { $0 == derniereCarte } }
    private var derniereCarte: Carte?
    /// La carte où le fichier existe déjà : l'appli demande avant de remplacer.
    var confirmerCopie: Carte?
    /// Câble : enregistrer aussi le programme sur la carte SD qui est dans l'IM-1.
    var garderSurSD = false { didSet { if garderSurSD != oldValue { cable = .aucun } } }
    /// Port série imposé (tests) ; nil : le moteur cherche l'IM-1.
    var portCable: String?
    /// Instant montré par l'aperçu, en secondes.
    var temps = 0.0 {
        didSet { if temps != oldValue { arreterExtrait(); demanderApercu() } }
    }
    /// Nom sans extension : 1 à 8 lettres, chiffres, _ ou - (la carte SD de l'IM-1 ne connaît que les noms 8.3).
    public var nom = "" {
        didSet {
            let propre = String(nom.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }.prefix(8))
            if propre != nom { nom = propre }
            if nom != oldValue { resultatPerime() }
        }
    }
    public var dossier: URL { didSet { reglages.set(dossier.path, forKey: Self.cleDossier); resultatPerime() } }
    public let dossierParDefaut: URL

    private static let cleDossier = "dossier"
    private let reglages: UserDefaults
    let moteur: Moteur
    private var travail: Task<Void, Never>?
    private var travailApercu: Task<Void, Never>?
    private var apercuARefaire = false
    private var travailExtrait: Task<Void, Never>?

    public init(projet: URL, reglages: UserDefaults = .standard) {
        self.reglages = reglages
        moteur = Moteur(projet: projet)
        dossierParDefaut = projet.appending(path: "convertis", directoryHint: .isDirectory)
        dossier = reglages.string(forKey: Self.cleDossier).map { URL(filePath: $0, directoryHint: .isDirectory) } ?? dossierParDefaut
    }

    public var enConversion: Bool { if case .conversion = etat { true } else { false } }
    /// Une opération longue est en cours : on ne change plus rien.
    public var occupe: Bool { enConversion || copie.actif || cable.actif }
    public var peutConvertir: Bool {
        guard analyse != nil, !nom.isEmpty, !occupe else { return false }
        return switch etat { case .pret, .fini: true; default: false }
    }
    var nomComplet: String { nom + "." + (analyse?.genre.ext ?? "") }

    /// Ouvre un fichier (déposé ou choisi). Refusé pendant une conversion ou un transfert.
    public func ouvrir(_ url: URL) {
        guard !occupe else { return }
        travail?.cancel()
        arreterExtrait()
        travailApercu?.cancel()
        travailApercu = nil
        (fichier, analyse, erreur, etat, apercu) = (url, nil, nil, .analyse, Apercu())
        (copie, cable) = (.aucun, .aucun)
        travail = Task {
            do {
                let r = try await moteur.executer(Ordre(cmd: "analyser", fichier: url.path))
                guard !Task.isCancelled, let g = r.genre.flatMap(Genre.init) else { return }
                origines = [g: r.options ?? [:], .anim: r.anim ?? [:]]
                (origine, changees) = (r.options ?? [:], memoire[g] ?? [:])
                analyse = Analyse(genre: g, details: Self.decrire(r, g), son: r.son ?? false,
                                  duree: g == .gif && r.images == 1 ? 0 : r.duree ?? 0, cadence: r.cadence ?? 24)
                nom = (r.nom as NSString?)?.deletingPathExtension ?? ""
                etat = .pret
                temps = g == .video ? (r.duree ?? 0) / 3 : 0         // le début d'une vidéo est souvent noir
                demanderApercu()
            } catch {
                guard !Task.isCancelled else { return }     // un autre fichier a été ouvert entre-temps
                (fichier, etat, erreur) = (nil, .vide, error.localizedDescription)
            }
        }
    }

    public func convertir(ecraser: Bool = false) {
        guard peutConvertir, let fichier, analyse != nil else { return }
        let sortie = dossier.appending(path: nomComplet)
        if case .calcul = extrait { arreterExtrait() }      // le moteur fait une chose à la fois : la conversion d'abord
        (erreur, etat, copie) = (nil, .conversion(etape: "Préparation", part: nil), .aucun)
        travail = Task {
            do {
                try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
                let ordre = Ordre(cmd: "convertir", fichier: fichier.path, sortie: sortie.path, ecraser: ecraser, vers: vers, options: optionsActives)
                let r = try await moteur.executer(ordre) { [self] r in
                    guard enConversion, let fait = r.fait else { return }
                    etat = .conversion(etape: Self.etape(r), part: Self.part(r, fait))
                }
                etat = .fini(Resultat(fichier: sortie, commande: r.commande ?? "", details: Self.decrireResultat(r)))
            } catch let e as ErreurMoteur where e.genre == .annule {
                etat = .pret
            } catch let e as ErreurMoteur where e.genre == .existe {
                (etat, confirmerEcrasement) = (.pret, true)
            } catch {
                (etat, erreur) = (.pret, error.localizedDescription)
            }
        }
    }

    public func annuler() {
        if occupe { travail?.cancel() }
    }

    // MARK: transferts

    func actualiserCartes() { cartes = Carte.presentes() }
    func simulerCartes(_ c: [Carte]) { cartes = c }        // tests

    func copier(vers carte: Carte, ecraser: Bool = false) {
        guard !occupe, case .fini(let r) = etat else { return }
        (erreur, copie, derniereCarte) = (nil, .enCours("Copie sur \(carte.nom)", nil), carte)
        travail = Task {
            do {
                let ordre = Ordre(cmd: "copier", fichier: r.fichier.path, ecraser: ecraser, dossier: carte.url.path)
                let rep = try await moteur.executer(ordre) { [self] r in
                    guard copie.actif, let fait = r.fait else { return }
                    copie = .enCours(r.etape == "relecture" ? "Vérification de la copie" : "Copie sur \(carte.nom)", Self.part(r, fait))
                }
                var t = "Copié sur \(carte.nom)"
                if let l = rep.lecteur, rep.lecteurEtat == "copie" { t += ", avec \(l)" }
                if let l = rep.lecteur, rep.lecteurEtat == "different" { t += ". Attention, son \(l) n'est pas celui du projet : remplace-le si la lecture échoue" }
                copie = .fait(t)
            } catch {
                copie = .aucun
                switch (error as? ErreurMoteur)?.genre {
                case .annule: break
                case .existe: confirmerCopie = carte
                default: erreur = error.localizedDescription
                }
                actualiserCartes()
            }
        }
    }

    func ejecter(_ carte: Carte) {
        guard !occupe else { return }
        travail = Task {
            do {
                try await FileManager.default.unmountVolume(at: carte.url, options: [.allPartitionsAndEjectDisk, .withoutUI])
                copie = .fait("Carte éjectée, tu peux la retirer")
            } catch {
                erreur = "\(carte.nom) ne peut pas être éjectée : \(error.localizedDescription)"
            }
            actualiserCartes()
        }
    }

    /// Envoie le programme .asm dans l'IM-1 par le câble, et le lance.
    func envoyer() {
        guard !occupe, analyse?.genre == .asm, let fichier, !(garderSurSD && nom.isEmpty) else { return }
        (erreur, cable) = (nil, .enCours("Recherche de l'IM-1", nil))
        travail = Task {
            do {
                let ordre = Ordre(cmd: "envoyer", fichier: fichier.path, sd: garderSurSD ? nomComplet : nil, port: portCable)
                let r = try await moteur.executer(ordre) { [self] r in
                    guard cable.actif, let fait = r.fait else { return }
                    let textes = ["envoi": "Envoi", "sd": "Enregistrement sur la carte SD de l'IM-1", "lancement": "Lancement"]
                    cable = .enCours(textes[r.etape ?? ""] ?? "Recherche de l'IM-1", Self.part(r, fait))
                }
                cable = .fait((r.renduMain == true ? "Envoyé, lancé et terminé" : "Envoyé et lancé")
                    + (r.commande.map { ". La prochaine fois : \($0)" } ?? ""))
            } catch {
                cable = .aucun
                if (error as? ErreurMoteur)?.genre != .annule { erreur = error.localizedDescription }
            }
        }
    }

    /// Le résultat affiché ne correspond plus aux réglages : on revient à « prêt ».
    private func resultatPerime() {
        if case .fini = etat { (etat, copie) = (.pret, .aucun) }
        if case .fait = cable { cable = .aucun }
    }

    private func reglageChange() {
        arreterExtrait()
        resultatPerime()
        demanderApercu()
    }

    /// Refait l'aperçu. Un seul à la fois : les demandes qui arrivent pendant un calcul (curseur déplacé) n'en donnent
    /// qu'un de plus, avec les derniers réglages. L'image suit donc le curseur sans prendre de retard.
    private func demanderApercu() {
        guard analyse != nil else { return }
        apercuARefaire = true
        guard travailApercu == nil else { return }
        travailApercu = Task {
            while apercuARefaire, !Task.isCancelled {
                apercuARefaire = false
                await calculerApercu()
            }
            if !Task.isCancelled { travailApercu = nil }      // sinon un autre fichier a déjà pris la place
        }
    }

    private func calculerApercu() async {
        guard let fichier, let analyse else { return }
        apercu.enCours = true
        let ordre = Ordre(cmd: "apercu", fichier: fichier.path, vers: vers, options: optionsActives, temps: temps)
        do {
            let r = try await moteur.executer(ordre) { [self] r in
                guard self.fichier == fichier else { return }
                if r.type == "original" {
                    apercu.original = r.png.flatMap(NSImage.init(data:))
                } else if let fait = r.fait {
                    let p = Self.part(r, fait)
                    apercu.attente = Self.etape(r) + (p.map { ", \(Int($0 * 100)) %" } ?? "")
                    if enConversion { etat = .conversion(etape: Self.etape(r), part: p) }     // la conversion attend ce même calcul
                }
            }
            guard !Task.isCancelled else { return }
            var info: String?
            if let k = r.image, let n = r.images, n > 1 { info = "Image \(k + 1) sur \(n)" }
            if let m = r.mots, let a = r.adresse {
                info = "\(m.formatted(.number.locale(Self.fr))) mots à partir de l'adresse 0x" + String(format: "%04X", a)
            }
            if analyse.genre == .video { info = Self.duree(r.temps ?? temps) }
            if analyse.genre == .anim, r.image == nil { info = "Hors de l'extrait" }
            apercu = Apercu(original: apercu.original, rendu: r.png.flatMap(NSImage.init(data:)), info: info)
        } catch {
            guard !Task.isCancelled else { return }
            apercu.enCours = false
            apercu.attente = nil
            if (error as? ErreurMoteur)?.genre != .annule {
                apercu = Apercu(original: apercu.original, erreur: error.localizedDescription)
            }
        }
    }

    // MARK: options

    func option(_ nom: String) -> Valeur? { changees[nom] ?? origine[nom] }

    func changer(_ nom: String, _ v: Valeur) {
        guard let o = origine[nom], v != option(nom) else { return }
        changees[nom] = v == o ? nil : v
        if nom == "mode", [.texte("film3"), .texte("film")].contains(v), let f = changees["fps"]?.nombre, !(24...30).contains(f) {
            changees["fps"] = nil                           // cadence permise en 16 couleurs seulement
        }
        if let g = analyse?.genre {                         // le début et la durée ne valent que pour ce fichier
            memoire[g] = changees.filter { !["debut", "duree"].contains($0.key) }
        }
        reglageChange()
    }

    /// Une vidéo peut devenir un .IMV (avec le son) ou une animation .IMA lue en boucle, comme un GIF.
    var enAnimation: Bool {
        get { analyse?.genre == .anim }
        set {
            let g: Genre = newValue ? .anim : .video
            guard !occupe, let ancien = analyse?.genre, ancien != g, [.video, .anim].contains(ancien), let o = origines[g] else { return }
            var c = memoire[g] ?? [:]
            for n in ["debut", "duree"] { if let v = changees[n], v != o[n] { c[n] = v } }      // le même extrait
            (origine, changees) = (o, c)
            analyse?.genre = g
            if newValue, !(bornesAnim.debut..<bornesAnim.fin).contains(temps) { temps = bornesAnim.debut }     // montrer l'extrait
            reglageChange()
        }
    }
    private var vers: String? { enAnimation ? "anim" : nil }

    /// Début et fin de l'animation dans la vidéo, en secondes.
    var bornesAnim: (debut: Double, fin: Double) {
        let debut = option("debut")?.nombre ?? 0, duree = option("duree")?.nombre ?? 0, total = analyse?.duree ?? 0
        let fin = duree > 0 ? debut + duree : total
        return (debut, max(debut, total > 0 ? min(fin, total) : fin))
    }

    /// « Commencer ici » et « Finir ici » : l'instant que montre l'aperçu.
    func prendreInstant(_ nom: String) {
        let debut = option("debut")?.nombre ?? 0, ici = (temps * 10).rounded() / 10
        if nom == "debut" { changer("debut", .nombre(ici)) } else if ici > debut { changer("duree", .nombre(((ici - debut) * 10).rounded() / 10)) }
    }

    func retablir() {
        guard !changees.isEmpty else { return }
        changees = [:]
        if let g = analyse?.genre { memoire[g] = nil }
        reglageChange()
    }

    var groupesVisibles: [GroupeOptions] {
        let valeurs = origine.merging(changees) { $1 }
        return (analyse?.genre.groupes ?? []).compactMap { g in
            if g.titre == "Son", analyse?.son != true { return nil }
            let o = g.options.filter { $0.visible(valeurs) }
            return o.isEmpty ? nil : GroupeOptions(titre: g.titre, options: o)
        }
    }

    /// Les options changées qui comptent : celles d'un mode qui n'est pas choisi ne partent pas au moteur.
    var optionsActives: [String: Valeur] {
        let vues = Set(groupesVisibles.flatMap { $0.options.map(\.nom) })
        return changees.filter { vues.contains($0.key) }
    }

    /// Combien de réglages avancés diffèrent de l'origine (sans le choix simple de la fenêtre principale).
    var nombreChangees: Int {
        let simples = profil.map { Set($0.options.keys) } ?? []
        return optionsActives.keys.filter { !simples.contains($0) }.count
    }

    /// Ce que devient le fichier, en une phrase.
    var resume: String {
        guard let analyse else { return "" }
        switch analyse.genre {
        case .video:
            let choisie = Int(option("fps")?.nombre ?? 0), cadence = choisie > 0 ? choisie : analyse.cadence
            let image = switch option("mode")?.texte {
            case "film3": "640 × 360, 65 536 couleurs, \(cadence) images/s, pour une fenêtre d'Irchystem"
            case "film": "320 × 180, 65 536 couleurs, pour la carte graphique"
            case "case": "256 × 192, 16 couleurs, 2 par case de 8 × 8"
            case "nb": "256 × 192, 2 couleurs"
            default: "256 × 144, 16 couleurs" + (option("palette_auto")?.booleen == true ? " choisies d'après la vidéo" : " de base")
            }
            return image + (analyse.son && option("son")?.booleen == true ? ", avec le son" : ", sans son")
        case .gif, .anim:
            let image = switch option("definition")?.texte {
            case "16": "256 × 144, 16 couleurs"
            case "1280": "1280 × 720, 65 536 couleurs, pour la carte graphique"
            case "640": "640 × 360, 65 536 couleurs, pour la carte graphique"
            case "320": "320 × 180, 65 536 couleurs, pour la carte graphique"
            default: "Jusqu'à 1280 × 720, 65 536 couleurs, pour la carte graphique"
            }
            return image + ", lu en boucle" + (analyse.genre == .anim ? ", sans son" : "")
        case .image: return "\(Int(option("largeur")?.nombre ?? 0)) × \(Int(option("hauteur")?.nombre ?? 0)), 65 536 couleurs, pour la carte graphique"
        case .asm: return "Assemblé, prêt pour la commande run"
        }
    }

    // MARK: extrait animé

    static let secondesExtrait = 5.0
    var extraitPossible: Bool { (analyse?.duree ?? 0) > 0 && !occupe && apercu.erreur == nil }

    /// Calcule l'extrait à partir de l'instant de l'aperçu, puis le joue en boucle.
    func lireExtrait() {
        guard extraitPossible, let fichier else { return }
        arreterExtrait()
        extrait = .calcul("Préparation", nil)
        travailExtrait = Task {
            let ordre = Ordre(cmd: "extrait", fichier: fichier.path, vers: vers, options: optionsActives, temps: temps, secondes: Self.secondesExtrait)
            do {
                let r = try await moteur.executer(ordre) { [self] r in
                    guard !Task.isCancelled, case .calcul = extrait, let fait = r.fait else { return }
                    extrait = .calcul(r.etape == "palette" ? "Choix des 16 couleurs" : "Calcul de l'extrait", Self.part(r, fait))
                }
                guard !Task.isCancelled, let v = r.video else { return }
                extrait = .lecture(URL(filePath: v))
            } catch {
                guard !Task.isCancelled else { return }
                extrait = .aucun
                if (error as? ErreurMoteur)?.genre != .annule { erreur = error.localizedDescription }
            }
        }
    }

    func arreterExtrait() {
        travailExtrait?.cancel()
        travailExtrait = nil
        extrait = .aucun
    }

    func attendreExtrait() async { await travailExtrait?.value }

    /// Attend la fin de l'opération en cours, puis de l'aperçu (tests).
    func attendre() async { await travail?.value }
    func attendreApercu() async { await travailApercu?.value }

    // MARK: textes

    private static func etape(_ r: Reponse) -> String {
        switch r.etape {
        case "palette": "Choix des 16 couleurs"
        case "images": "Calcul des images"
        default: "Conversion"
        }
    }
    private static func part(_ r: Reponse, _ fait: Int) -> Double? { r.total.map { min(1, Double(fait) / Double(max(1, $0))) } }

    static func duree(_ s: Double) -> String {
        if s < 10 { return s.formatted(.number.precision(.fractionLength(0...1)).locale(fr)) + " s" }
        let t = Int(s.rounded())
        return t < 60 ? "\(t) s" : "\(t / 60) min \(String(format: "%02d", t % 60)) s"
    }

    private static let fr = Locale(identifier: "fr_FR")

    private static func decrire(_ r: Reponse, _ g: Genre) -> String {
        var t = [g.libelle]
        if let l = r.largeur, let h = r.hauteur { t.append("\(l) × \(h)") }
        if g == .gif, let n = r.images { t.append(n > 1 ? "\(n) images" : "1 image") }
        if let d = r.duree { t.append(duree(d)) }
        return t.joined(separator: ", ")
    }

    private static func decrireResultat(_ r: Reponse) -> String {
        var t: [String] = []
        if let o = r.octets { t.append(Int64(o).formatted(.byteCount(style: .file).locale(fr))) }
        if let n = r.images { t.append("\(n.formatted(.number.locale(fr))) images" + (r.largeur.map { " de \($0) × \(r.hauteur ?? 0)" } ?? "")) }
        if let m = r.mots { t.append("\(m.formatted(.number.locale(fr))) mots") }
        return t.joined(separator: ", ")
    }
}
