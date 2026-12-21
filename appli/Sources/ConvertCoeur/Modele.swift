import Foundation
import Observation

public enum Genre: String, Sendable {
    case video, gif, image, asm

    var libelle: String {
        switch self {
        case .video: "Vidéo"
        case .gif: "GIF animé"
        case .image: "Image"
        case .asm: "Programme"
        }
    }
    var symbole: String {
        switch self {
        case .video: "film"
        case .gif: "square.stack.3d.forward.dottedline"
        case .image: "photo"
        case .asm: "chevron.left.forwardslash.chevron.right"
        }
    }
    var ext: String {
        switch self {
        case .video: "IMV"
        case .gif: "IMA"
        case .image: "F16"
        case .asm: "IMX"
        }
    }
    /// Ce que devient le fichier, en une phrase.
    func resultat(son: Bool) -> String {
        switch self {
        case .video: "256 × 144, 16 couleurs choisies d'après la vidéo, \(son ? "avec le son" : "sans son")"
        case .gif: "256 × 144, 16 couleurs, lu en boucle"
        case .image: "640 × 360, 65 536 couleurs, pour la carte graphique"
        case .asm: "Assemblé, prêt pour la commande run"
        }
    }
    var profils: [Profil] {
        switch self {
        case .video, .asm: []
        case .gif: [Profil(nom: "Zoom sur le dessin", options: ["cadrage": .texte("zoom")]),
                    Profil(nom: "Image entière", options: ["cadrage": .texte("entier")])]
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
    let genre: Genre
    let details: String
    let resultat: String
}

public struct Resultat: Equatable, Sendable {
    let fichier: URL
    let commande: String
    let details: String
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
    var profil: Profil?
    /// Nom sans extension : 1 à 8 lettres, chiffres, _ ou - (la carte SD de l'IM-1 ne connaît que les noms 8.3).
    public var nom = "" {
        didSet {
            let propre = String(nom.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }.prefix(8))
            if propre != nom { nom = propre }
        }
    }
    public var dossier: URL { didSet { reglages.set(dossier.path, forKey: Self.cleDossier) } }
    public let dossierParDefaut: URL

    private static let cleDossier = "dossier"
    private let reglages: UserDefaults
    let moteur: Moteur
    private var travail: Task<Void, Never>?

    public init(projet: URL, reglages: UserDefaults = .standard) {
        self.reglages = reglages
        moteur = Moteur(projet: projet)
        dossierParDefaut = projet.appending(path: "convertis", directoryHint: .isDirectory)
        dossier = reglages.string(forKey: Self.cleDossier).map { URL(filePath: $0, directoryHint: .isDirectory) } ?? dossierParDefaut
    }

    public var enConversion: Bool { if case .conversion = etat { true } else { false } }
    public var peutConvertir: Bool {
        guard analyse != nil, !nom.isEmpty else { return false }
        return switch etat { case .pret, .fini: true; default: false }
    }
    var nomComplet: String { nom + "." + (analyse?.genre.ext ?? "") }

    /// Ouvre un fichier (déposé ou choisi). Refusé pendant une conversion.
    public func ouvrir(_ url: URL) {
        guard !enConversion else { return }
        travail?.cancel()
        (fichier, analyse, profil, erreur, etat) = (url, nil, nil, nil, .analyse)
        travail = Task {
            do {
                let r = try await moteur.executer(Ordre(cmd: "analyser", fichier: url.path))
                guard !Task.isCancelled, let g = r.genre.flatMap(Genre.init) else { return }
                analyse = Analyse(genre: g, details: Self.decrire(r, g), resultat: g.resultat(son: r.son ?? false))
                profil = g.profils.first
                nom = (r.nom as NSString?)?.deletingPathExtension ?? ""
                etat = .pret
            } catch {
                guard !Task.isCancelled else { return }     // un autre fichier a été ouvert entre-temps
                (fichier, etat, erreur) = (nil, .vide, error.localizedDescription)
            }
        }
    }

    public func convertir(ecraser: Bool = false) {
        guard peutConvertir, let fichier, analyse != nil else { return }
        let sortie = dossier.appending(path: nomComplet)
        (erreur, etat) = (nil, .conversion(etape: "Préparation", part: nil))
        travail = Task {
            do {
                try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
                let ordre = Ordre(cmd: "convertir", fichier: fichier.path, sortie: sortie.path, ecraser: ecraser, options: profil?.options ?? [:])
                let r = try await moteur.executer(ordre) { [self] r in
                    guard enConversion, let fait = r.fait else { return }
                    etat = .conversion(etape: r.etape == "palette" ? "Choix des 16 couleurs" : "Conversion",
                                       part: r.total.map { min(1, Double(fait) / Double(max(1, $0))) })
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
        if enConversion { travail?.cancel() }
    }

    /// Le résultat affiché ne correspond plus aux réglages : on revient à « prêt ».
    func reglageChange() {
        if case .fini = etat { etat = .pret }
    }

    /// Attend la fin de l'opération en cours (tests).
    func attendre() async { await travail?.value }

    // MARK: textes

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
        if let n = r.images { t.append("\(n.formatted(.number.locale(fr))) images") }
        if let m = r.mots { t.append("\(m.formatted(.number.locale(fr))) mots") }
        return t.joined(separator: ", ")
    }
}
