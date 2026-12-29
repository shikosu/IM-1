import Foundation

/// Valeur d'une option de conversion, telle qu'elle est dans le JSON (le moteur accepte 30 comme 30.0).
public enum Valeur: Codable, Sendable, Hashable {
    case texte(String), nombre(Double), booleen(Bool)

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let v = try? c.decode(Bool.self) { self = .booleen(v) }
        else if let v = try? c.decode(Double.self) { self = .nombre(v) }
        else { self = .texte(try c.decode(String.self)) }
    }

    var texte: String { if case .texte(let v) = self { v } else { "" } }
    var nombre: Double { if case .nombre(let v) = self { v } else { 0 } }
    var booleen: Bool { self == .booleen(true) }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .texte(let v): try c.encode(v)
        case .nombre(let v): try c.encode(v)
        case .booleen(let v): try c.encode(v)
        }
    }
}

/// Un ordre envoyé au moteur (le protocole est décrit en tête de outils/im1convert.py).
struct Ordre: Encodable, Sendable {
    var id = 0
    var cmd: String
    var fichier: String?
    var sortie: String?
    var ecraser: Bool?
    var vers: String?                                       // « anim » : une vidéo convertie en animation
    var options: [String: Valeur]?
    var temps, secondes: Double?
    var dossier, sd, port: String?
    var cible: Int?
}

/// Une ligne reçue du moteur. Les champs présents dépendent de l'ordre.
struct Reponse: Decodable, Sendable {
    var id: Int?
    var type: String
    var code, message: String?                              // erreur
    var etape: String?, fait, total: Int?                   // progression
    var genre, nom: String?                                 // analyse
    var cadence: Int?                                       // images par seconde « automatiques » en 640 × 360
    var largeur, hauteur, images: Int?
    var duree, fps, temps: Double?
    var son: Bool?
    var options, anim: [String: Valeur]?                    // valeurs d'origine ; anim : celles d'une vidéo convertie en animation
    var sortie, commande: String?, octets, mots: Int?       // conversion
    var lecteur, lecteurEtat: String?, renduMain: Bool?     // copie sur la carte, envoi par le câble
    var video: String?                                      // extrait animé
    var png: Data?, image, adresse: Int?                    // aperçu (le JSON donne le PNG en base64, le décodeur le lit tel quel)
}

public struct ErreurMoteur: LocalizedError, Equatable {
    public enum Genre: Equatable, Sendable { case demarrage, arrete, annule, existe, autre }
    public let genre: Genre
    public let message: String
    public var errorDescription: String? { message }
}

/// Le moteur Python (outils/im1convert.py), lancé une fois et gardé ouvert. S'il s'arrête, l'ordre suivant le relance.
@MainActor
final class Moteur {
    private struct Attente {
        let suite: CheckedContinuation<Reponse, any Error>
        let suivi: (Reponse) -> Void
    }

    /// Le côté « fils » d'un moteur lancé : découpe les lignes et garde la fin de la sortie d'erreur.
    private final class Lecture: @unchecked Sendable {      // chaque champ n'est touché que par une seule file de lecture, ou sous verrou
        private var reste = Data()
        private let verrou = NSLock()
        private var journal = Data()

        func lignes(_ d: Data) -> [Data] {
            reste.append(d)
            var res: [Data] = []
            while let i = reste.firstIndex(of: 10) {
                res.append(Data(reste[reste.startIndex..<i]))
                reste = Data(reste[(i + 1)...])
            }
            return res
        }

        func noter(_ d: Data) { verrou.withLock { journal = Data((journal + d).suffix(4000)) } }

        var derniereLigne: String? {
            let texte = verrou.withLock { String(decoding: journal, as: UTF8.self) }
            return texte.split(separator: "\n").last.map(String.init)
        }
    }

    private static let decodeur = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    private let python: URL, script: URL
    private var processus: Process?
    private var entree: FileHandle?
    private var pret = false
    private var generation = 0                              // distingue un moteur relancé du précédent
    private var attentes: [Int: Attente] = [:]
    private var dernierId = 0

    init(projet: URL) {
        python = projet.appending(path: ".venv/bin/python")
        script = projet.appending(path: "outils/im1convert.py")
        signal(SIGPIPE, SIG_IGN)                            // écrire à un moteur arrêté doit donner une erreur, pas tuer l'appli
    }

    var pid: Int32? { processus?.processIdentifier }

    /// Envoie un ordre et attend sa réponse finale. `suivi` reçoit les réponses intermédiaires (progression).
    /// Si la tâche Swift est annulée, l'ordre l'est aussi dans le moteur.
    func executer(_ ordre: Ordre, suivi: @escaping (Reponse) -> Void = { _ in }) async throws -> Reponse {
        try demarrer()
        dernierId += 1
        var ordre = ordre
        ordre.id = dernierId
        let id = dernierId
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { suite in
                attentes[id] = Attente(suite: suite, suivi: suivi)
                do {
                    try ecrire(ordre)
                    if Task.isCancelled { annuler(id) }
                } catch {
                    attentes.removeValue(forKey: id)?.suite.resume(throwing: ErreurMoteur(genre: .arrete, message: "Le moteur de conversion ne répond plus."))
                }
            }
        } onCancel: {
            Task { @MainActor in self.annuler(id) }
        }
    }

    private func annuler(_ id: Int) {
        guard attentes[id] != nil else { return }
        dernierId += 1
        try? ecrire(Ordre(id: dernierId, cmd: "annuler", cible: id))
    }

    private func ecrire(_ ordre: Ordre) throws {
        try entree?.write(contentsOf: JSONEncoder().encode(ordre) + [10])
    }

    private func demarrer() throws {
        if processus != nil { return }
        for f in [python, script] where !FileManager.default.fileExists(atPath: f.path) {
            throw ErreurMoteur(genre: .demarrage, message: "Fichier introuvable : \(f.path)")
        }
        let p = Process(), versMoteur = Pipe(), duMoteur = Pipe(), erreurs = Pipe()
        p.executableURL = python
        p.arguments = [script.path]
        p.standardInput = versMoteur
        p.standardOutput = duMoteur
        p.standardError = erreurs
        generation += 1
        pret = false
        let g = generation, lecture = Lecture()
        // Tout passe par la file principale : l'ordre des lignes est conservé, et la fin (données vides) arrive après la dernière.
        duMoteur.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil }
            let lignes = lecture.lignes(d)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    lignes.forEach { self?.recevoir($0, g) }
                }
            }
            // un court délai : la cause de l'arrêt arrive par l'autre tuyau (sortie d'erreur), parfois un peu après
            if d.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    MainActor.assumeIsolated { self?.fin(g, lecture.derniereLigne) }
                }
            }
        }
        erreurs.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil } else { lecture.noter(d) }
        }
        do { try p.run() } catch {
            throw ErreurMoteur(genre: .demarrage, message: "Le moteur de conversion ne démarre pas : \(error.localizedDescription)")
        }
        processus = p
        entree = versMoteur.fileHandleForWriting
    }

    private func recevoir(_ ligne: Data, _ g: Int) {
        guard g == generation, let r = try? Self.decodeur.decode(Reponse.self, from: ligne) else { return }
        if r.type == "pret" { pret = true }
        guard let id = r.id, let a = attentes[id] else { return }
        switch r.type {
        case "fini":
            attentes[id] = nil
            a.suite.resume(returning: r)
        case "annule":
            attentes[id] = nil
            a.suite.resume(throwing: ErreurMoteur(genre: .annule, message: "Annulé"))
        case "erreur":
            attentes[id] = nil
            a.suite.resume(throwing: ErreurMoteur(genre: r.code == "existe" ? .existe : .autre, message: r.message ?? "Erreur inconnue"))
        default:
            a.suivi(r)
        }
    }

    private func fin(_ g: Int, _ derniereErreur: String?) {
        guard g == generation else { return }
        let e = pret
            ? ErreurMoteur(genre: .arrete, message: "Le moteur de conversion s'est arrêté. Réessaie : il sera relancé.")
            : ErreurMoteur(genre: .demarrage, message: "Le moteur de conversion ne démarre pas : \(derniereErreur ?? "raison inconnue")")
        processus = nil
        entree = nil
        let restantes = attentes.values
        attentes = [:]
        restantes.forEach { $0.suite.resume(throwing: e) }
    }
}
