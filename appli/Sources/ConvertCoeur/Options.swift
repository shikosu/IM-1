import Foundation

/// Une option de conversion telle que le volet « Réglages avancés » la montre. Les valeurs d'origine viennent du moteur.
struct OptionAvancee: Identifiable, Sendable {
    /// Dit, d'après les valeurs de toutes les options, si celle-ci sert à quelque chose.
    typealias Regle = @Sendable ([String: Valeur]) -> Bool

    enum Controle: Sendable {
        case interrupteur
        case choix([(valeur: String, nom: String)])
        case curseur(ClosedRange<Double>, pas: Double, unite: String = "")
        case entier(ClosedRange<Int>, unite: String = "", zero: String? = nil)       // zero : ce que veut dire 0
        case instant(zero: String, ici: String)                                      // secondes, ou « 1:20 »
        case texte(exemple: String)
        case couleurs16                                                              // « FOND:ENCRE », numéros de la palette de base
        case couleur(auto: String)                                                   // « R,V,B », vide = automatique
    }

    let nom: String                                         // le nom dans le moteur (OPTIONS de outils/im1convert.py)
    let titre: String
    let aide: String
    let controle: Controle
    var visible: Regle = { _ in true }
    var id: String { nom }
}

struct GroupeOptions: Identifiable, Sendable {
    let titre: String
    let options: [OptionAvancee]
    var id: String { titre }
}

extension Genre {
    /// Toutes les options du genre, rangées par thème.
    var groupes: [GroupeOptions] {
        switch self {
        case .video: Self.groupesVideo
        case .gif: Self.groupesGif
        case .anim: Self.groupesAnim
        case .image: Self.groupesImage
        case .asm: []
        }
    }

    private static func si(_ nom: String, _ v: Valeur) -> OptionAvancee.Regle { { $0[nom] == v } }
    private static let pixel = si("mode", .texte("pixel")), parCase = si("mode", .texte("case")), noirBlanc = si("mode", .texte("nb"))
    private static let avecSon = si("son", .booleen(true))

    private static let groupesVideo = [
        GroupeOptions(titre: "Extrait à convertir", options: [
            OptionAvancee(nom: "debut", titre: "Début", aide: "Ce qui est avant n'est pas converti.",
                          controle: .instant(zero: "au début", ici: "Commencer ici")),
            OptionAvancee(nom: "duree", titre: "Durée", aide: "Utile pour essayer vite sur l'IM-1 avant de convertir tout le film.",
                          controle: .instant(zero: "jusqu'à la fin", ici: "Finir ici")),
            OptionAvancee(nom: "fps", titre: "Images par seconde", aide: "Automatique : 24 en 640 × 360 (25 si la vidéo est à 25 ou 50), car plus d'images donne plus de carrés de couleur ; 30 dans les autres formats. En 65 536 couleurs : de 24 à 30.",
                          controle: .entier(0...60, zero: "automatique")),
        ]),
        GroupeOptions(titre: "Rendu", options: [
            OptionAvancee(nom: "mode", titre: "Format", aide: "640 × 360 : dans une fenêtre d'Irchystem. 320 × 180 : plein écran, ou agrandi dans une fenêtre d'Irchystem. Ces deux-là ont 65 536 couleurs et demandent la carte graphique. 16 par pixel : 256 × 144. 16 par case : 256 × 192, mais 2 couleurs par carré de 8 × 8. Noir et blanc : pour les dessins.",
                          controle: .choix([("film3", "640 × 360"), ("film", "320 × 180"), ("pixel", "16 couleurs par pixel"), ("case", "16 couleurs par case"), ("nb", "Noir et blanc")])),
            OptionAvancee(nom: "palette_auto", titre: "Couleurs choisies d'après la vidéo", aide: "Sinon, les 16 couleurs de base de l'IM-1.",
                          controle: .interrupteur, visible: pixel),
            OptionAvancee(nom: "tramage_pixel", titre: "Tramage", aide: "Mélange les couleurs en petits points : plus de nuances, mais un texte moins lisible.",
                          controle: .curseur(0...170, pas: 5), visible: pixel),
            OptionAvancee(nom: "stabilite_pixel", titre: "Stabilité", aide: "À 0, chaque pixel prend sa couleur la plus proche. Plus haut : moins de scintillement, mais des traînées derrière ce qui bouge.",
                          controle: .curseur(0...3, pas: 0.1), visible: pixel),
            OptionAvancee(nom: "double_tampon", titre: "Dessin caché", aide: "Chaque image est dessinée hors de l'écran puis montrée d'un coup : pas d'image déchirée.",
                          controle: .interrupteur, visible: pixel),
            OptionAvancee(nom: "budget", titre: "Mots par image", aide: "Ce que l'IM-1 peut changer à chaque image. Au-dessus de la valeur automatique (5 500, ou 2 800 sans dessin caché), il risque de prendre du retard.",
                          controle: .entier(0...20000, zero: "automatique"), visible: pixel),
            OptionAvancee(nom: "simplicite", titre: "Simplicité", aide: "Plus haut : plus de cases d'une seule couleur, le texte fin disparaît.",
                          controle: .curseur(0...8, pas: 0.1), visible: parCase),
            OptionAvancee(nom: "stabilite", titre: "Stabilité", aide: "Plus haut : une case change moins souvent de couleurs, donc moins de scintillement.",
                          controle: .curseur(0...8, pas: 0.1), visible: parCase),
            OptionAvancee(nom: "trame_case", titre: "Points dans une case", aide: "Net : la plus proche des 2 couleurs. Tramé : mélange les 2 en petits points.",
                          controle: .choix([("seuil", "Net"), ("bayer", "Tramé")]), visible: parCase),
            OptionAvancee(nom: "trame", titre: "Méthode", aide: "Net pour un dessin contrasté ; tramé pour une vidéo normale ; diffusion : plus fin, mais scintille.",
                          controle: .choix([("seuil", "Net"), ("bayer", "Tramé"), ("ed", "Diffusion")]), visible: noirBlanc),
            OptionAvancee(nom: "seuil", titre: "Seuil", aide: "Au-dessus de ce gris, un pixel devient clair. Plus bas : plus de clair.",
                          controle: .entier(0...255), visible: { noirBlanc($0) && $0["trame"] == .texte("seuil") }),
            OptionAvancee(nom: "couleurs", titre: "Fond et encre", aide: "Les deux couleurs de tout l'écran.", controle: .couleurs16, visible: noirBlanc),
            OptionAvancee(nom: "melange", titre: "Poids des couleurs", aide: "Part du rouge, du vert et du bleu dans le gris. Vide : comme l'œil les voit.",
                          controle: .texte(exemple: "0.55,0.35,0.10"), visible: noirBlanc),
        ]),
        GroupeOptions(titre: "Image", options: [
            OptionAvancee(nom: "contraste", titre: "Contraste", aide: "1 : inchangé.", controle: .curseur(0.5...2, pas: 0.05)),
            OptionAvancee(nom: "gamma", titre: "Clarté", aide: "Au-dessus de 1, éclaircit surtout les tons moyens.", controle: .curseur(0.5...2, pas: 0.05)),
            OptionAvancee(nom: "saturation", titre: "Saturation", aide: "Au-dessus de 1, des couleurs plus vives.",
                          controle: .curseur(0...3, pas: 0.05), visible: { !noirBlanc($0) }),
        ]),
        GroupeOptions(titre: "Son", options: [
            OptionAvancee(nom: "son", titre: "Convertir le son", aide: "Sans le son, le fichier est un peu plus petit.", controle: .interrupteur),
            OptionAvancee(nom: "clair", titre: "Petit haut-parleur", aide: "Coupe les graves sous 200 Hz, écrase les pointes et remonte le niveau.",
                          controle: .interrupteur, visible: avecSon),
            OptionAvancee(nom: "gain", titre: "Volume", aide: "0 : inchangé. −6 dB divise l'amplitude par deux.", controle: .curseur(-20...20, pas: 1, unite: "dB"), visible: avecSon),
            OptionAvancee(nom: "passe_haut", titre: "Couper les graves", aide: "Retire ce qui est sous cette fréquence. 0 : rien, ou 200 Hz avec « Petit haut-parleur ».",
                          controle: .entier(0...7000, unite: "Hz"), visible: avecSon),
            OptionAvancee(nom: "dither", titre: "Adoucir le grain", aide: "Un léger souffle régulier au lieu d'une distorsion : le son n'a que 8 bits.",
                          controle: .interrupteur, visible: { avecSon($0) && $0["clair"] != .booleen(true) }),
        ]),
    ]

    private static let definition = OptionAvancee(
        nom: "definition", titre: "Définition",
        aide: "Automatique : la plus fine qui tient en mémoire. 65 536 couleurs, il faut la carte graphique. « 16 couleurs » : 256 × 144, sans elle.",
        controle: .choix([("auto", "Automatique"), ("1280", "1280 × 720"), ("640", "640 × 360"),
                          ("320", "320 × 180"), ("16", "16 couleurs")]))
    private static let taille = OptionAvancee(
        nom: "reduction", titre: "Mise à la taille",
        aide: "Boîte : le plus régulier. Lanczos : plus net, avec parfois un liseré. Bilinéaire : plus doux. Pixels nets : pour agrandir du pixel art.",
        controle: .choix([("boite", "Boîte"), ("lanczos", "Lanczos"), ("bilineaire", "Bilinéaire"), ("pixels", "Pixels nets")]))

    private static let groupesGif = [
        GroupeOptions(titre: "Cadrage", options: [
            OptionAvancee(nom: "cadrage", titre: "Cadrage", aide: "Zoom : une fenêtre fixe autour de ce qui bouge.",
                          controle: .choix([("zoom", "Zoom sur le dessin"), ("entier", "Image entière")])),
            OptionAvancee(nom: "marge", titre: "Marge", aide: "Espace autour du dessin, en part de sa hauteur.",
                          controle: .curseur(0...1, pas: 0.01), visible: si("cadrage", .texte("zoom"))),
        ]),
        GroupeOptions(titre: "Rendu", options: [
            definition,
            taille,
            OptionAvancee(nom: "fond", titre: "Couleur du fond", aide: "Remplit les zones transparentes et le tour de l'écran.",
                          controle: .couleur(auto: "Celle des bords du GIF")),
        ]),
    ]

    private static let groupesAnim = [
        GroupeOptions(titre: "Extrait à convertir", options: [
            OptionAvancee(nom: "debut", titre: "Début", aide: "Ce qui est avant n'est pas converti.",
                          controle: .instant(zero: "au début", ici: "Commencer ici")),
            OptionAvancee(nom: "duree", titre: "Durée", aide: "Toute l'animation tient en mémoire : plus elle est courte, plus elle peut être fine. 224 images au plus, soit 14,9 s à 15 images par seconde.",
                          controle: .instant(zero: "jusqu'à la fin", ici: "Finir ici")),
            OptionAvancee(nom: "fps", titre: "Images par seconde", aide: "Plus : un mouvement plus fluide, mais une animation plus courte (7,4 s au plus à 30).",
                          controle: .entier(1...30)),
        ]),
        GroupeOptions(titre: "Cadrage", options: [
            OptionAvancee(nom: "cadrage", titre: "Cadrage", aide: "Zoom : une fenêtre fixe autour de ce qui n'a pas la couleur du fond.",
                          controle: .choix([("entier", "Image entière"), ("zoom", "Zoom sur le dessin")])),
            OptionAvancee(nom: "marge", titre: "Marge", aide: "Espace autour du dessin, en part de sa hauteur.",
                          controle: .curseur(0...1, pas: 0.01), visible: si("cadrage", .texte("zoom"))),
        ]),
        GroupeOptions(titre: "Rendu", options: [
            definition,
            taille,
            OptionAvancee(nom: "fond", titre: "Couleur du fond", aide: "Remplit les bandes. En 16 couleurs, c'est aussi l'une d'elles et le tour de l'écran.",
                          controle: .couleur(auto: "Celle des bords de la vidéo")),
        ]),
    ]

    private static let groupesImage = [
        GroupeOptions(titre: "Cadrage", options: [
            OptionAvancee(nom: "cadrage", titre: "Cadrage", aide: "Remplir coupe ce qui dépasse ; entière ajoute des bandes noires ; étirer déforme.",
                          controle: .choix([("cadrer", "Remplir"), ("entier", "Image entière"), ("etirer", "Étirer")])),
            OptionAvancee(nom: "largeur", titre: "Largeur", aide: "Un nombre pair. 640 × 360 remplit l'écran.", controle: .entier(2...1280, unite: "pixels")),
            OptionAvancee(nom: "hauteur", titre: "Hauteur", aide: "1 280 × 720 le remplit aussi, deux fois plus fin, avec un fichier 4 fois plus gros.",
                          controle: .entier(1...720, unite: "pixels")),
        ]),
        GroupeOptions(titre: "Rendu", options: [
            OptionAvancee(nom: "tramage", titre: "Tramage", aide: "Évite les paliers dans les dégradés. Diffusion : le plus joli sur une photo.",
                          controle: .choix([("aucun", "Aucun"), ("bayer", "Régulier"), ("floyd", "Diffusion")])),
        ]),
    ]
}

/// « 80 » ou « 1:20 » -> 80 secondes ; nil si ce n'est pas un instant.
func lireInstant(_ t: String) -> Double? {
    let morceaux = t.replacing(",", with: ".").split(separator: ":", omittingEmptySubsequences: false).map { Double($0.trimmingCharacters(in: .whitespaces)) }
    guard (1...3).contains(morceaux.count), !morceaux.contains(nil) else { return nil }
    let s = morceaux.reduce(0) { $0 * 60 + $1! }
    return s.isFinite && s >= 0 ? s : nil
}

/// 80 -> « 1:20 », 5.5 -> « 0:05.5 »
func ecrireInstant(_ s: Double) -> String {
    let d = Int((s * 10).rounded()), reste = d % 600
    return "\(d / 600):" + String(format: "%02d", reste / 10) + (reste % 10 == 0 ? "" : ".\(reste % 10)")
}
