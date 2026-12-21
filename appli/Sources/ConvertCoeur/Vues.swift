import AVFoundation
import Combine
import SwiftUI
import UniformTypeIdentifiers

public struct FenetrePrincipale: View {
    @Bindable var modele: Modele
    @State private var survol = false
    @State private var choixFichier = false

    public init(modele: Modele) { self.modele = modele }

    /// Une carte est insérée, retirée ou renommée.
    private static let volumes = Publishers.MergeMany([NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                                                       NSWorkspace.didRenameVolumeNotification]
        .map { NSWorkspace.shared.notificationCenter.publisher(for: $0) })

    public var body: some View {
        VStack(spacing: 0) {
            if modele.fichier == nil {
                ZoneDepot(survol: survol, choisir: { choixFichier = true })
            } else {
                Fiche(modele: modele, choisir: { choixFichier = true })
            }
            if let e = modele.erreur { BandeauErreur(texte: e) { modele.erreur = nil } }
        }
        .frame(minWidth: 580, minHeight: 600)
        .overlay {
            if survol, modele.fichier != nil {
                RoundedRectangle(cornerRadius: 10).strokeBorder(.tint, lineWidth: 3).padding(4).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !modele.occupe, let u = urls.first else { return false }
            modele.ouvrir(u)
            return true
        } isTargeted: { survol = $0 && !modele.occupe }
        .fileImporter(isPresented: $choixFichier, allowedContentTypes: [.item]) { r in
            if case .success(let u) = r { modele.ouvrir(u) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ouvrirFichier)) { _ in
            if !modele.occupe { choixFichier = true }
        }
        .confirmationDialog("\(modele.nomComplet) existe déjà", isPresented: $modele.confirmerEcrasement) {
            Button("Remplacer", role: .destructive) { modele.convertir(ecraser: true) }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("L'ancien fichier sera perdu. Tu peux aussi annuler et changer le nom.")
        }
        .confirmationDialog("Ce fichier existe déjà sur \(modele.confirmerCopie?.nom ?? "la carte")",
                            isPresented: Binding { modele.confirmerCopie != nil } set: { if !$0 { modele.confirmerCopie = nil } },
                            presenting: modele.confirmerCopie) { carte in
            Button("Remplacer", role: .destructive) { modele.copier(vers: carte, ecraser: true) }
            Button("Annuler", role: .cancel) {}
        }
        .onAppear { modele.actualiserCartes() }
        .onReceive(Self.volumes) { _ in modele.actualiserCartes() }
    }
}

public extension Notification.Name {
    /// Envoyée par le menu Fichier > Ouvrir.
    static let ouvrirFichier = Notification.Name("ouvrirFichier")
}

/// Fenêtre vide : on dépose un fichier.
struct ZoneDepot: View {
    let survol: Bool
    let choisir: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "arrow.down.doc").font(.system(size: 44, weight: .light)).foregroundStyle(survol ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            Text("Dépose un fichier ici").font(.title2)
            Text("Vidéo, GIF, image ou programme .asm").foregroundStyle(.secondary)
            Button("Choisir un fichier…", action: choisir).padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(survol ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
        }
        .padding(20)
    }
}

/// Un fichier est ouvert : réglages, conversion, résultat.
struct Fiche: View {
    @Bindable var modele: Modele
    let choisir: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            entete
            if let a = modele.analyse {
                VueApercu(modele: modele, analyse: a).frame(maxHeight: .infinity)
                reglages(a)
                bas
            } else {
                ProgressView("Lecture du fichier").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var entete: some View {
        HStack(spacing: 12) {
            Image(systemName: modele.analyse?.genre.symbole ?? "doc").font(.title).foregroundStyle(.tint).frame(width: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(modele.fichier?.lastPathComponent ?? "").font(.headline).lineLimit(1).truncationMode(.middle)
                Text(modele.analyse?.details ?? " ").foregroundStyle(.secondary)
            }
            Spacer()
            Button("Changer…", action: choisir).disabled(modele.occupe)
        }
    }

    private func reglages(_ a: Analyse) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 12) {
            GridRow {
                Text("Résultat").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                Text(a.resultat).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
            if !a.genre.profils.isEmpty {
                GridRow {
                    Text(a.genre == .gif ? "Cadrage" : "Rendu").foregroundStyle(.secondary)
                    Picker("Rendu", selection: $modele.profil) {
                        ForEach(a.genre.profils) { Text($0.nom).tag(Optional($0)) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize().disabled(modele.occupe)
                }
            }
            GridRow {
                Text("Nom").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        TextField("Nom", text: $modele.nom).labelsHidden().frame(width: 110).monospaced().disabled(modele.occupe)
                            .onSubmit { modele.convertir() }
                        Text("." + a.genre.ext).monospaced()
                    }
                    Text("8 caractères au plus : lettres, chiffres, _ ou -").font(.caption).foregroundStyle(.secondary)
                }
            }
            GridRow {
                Text("Dossier").foregroundStyle(.secondary)
                Text((modele.dossier.path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                    .help("Modifiable dans les réglages de l'appli")
            }
            if a.genre == .asm {
                GridRow {
                    Text("Câble").foregroundStyle(.secondary)
                    cable
                }
            }
        }
    }

    /// Envoi direct dans l'IM-1, sans carte SD ni conversion.
    private var cable: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Button("Envoyer et lancer") { modele.envoyer() }
                Toggle("Garder aussi sur la carte SD de l'IM-1", isOn: $modele.garderSurSD)
            }
            .disabled(modele.occupe || modele.apercu.erreur != nil)
            SuiviTransfert(transfert: modele.cable, annuler: modele.annuler)
        }
    }

    @ViewBuilder private var bas: some View {
        switch modele.etat {
        case .conversion(let etape, let part):
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(etape)
                    if let part { Text("\(Int(part * 100)) %").monospacedDigit().foregroundStyle(.secondary) }
                }
                HStack(spacing: 12) {
                    if let part { ProgressView(value: part) } else { ProgressView().progressViewStyle(.linear) }
                    Button("Annuler") { modele.annuler() }.keyboardShortcut(.cancelAction)
                }
            }
        case .fini(let r):
            CarteResultat(modele: modele, resultat: r)
        default:
            HStack {
                Spacer()
                Button("Convertir") { modele.convertir() }.buttonStyle(.borderedProminent).controlSize(.large)
                    .keyboardShortcut(.defaultAction).disabled(!modele.peutConvertir)
            }
        }
    }
}

/// L'original et ce que l'IM-1 affichera. Un curseur choisit l'instant d'une vidéo ou d'un GIF.
struct VueApercu: View {
    @Bindable var modele: Modele
    let analyse: Analyse

    var body: some View {
        let a = modele.apercu
        VStack(spacing: 10) {
            if analyse.genre == .asm {
                programme(a)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    cadre("Original", a.original, a)
                    cadre("Sur l'IM-1", a.rendu, a, rendu: true)
                }
                if analyse.duree > 0 {
                    HStack(spacing: 10) {
                        boutonExtrait
                        Slider(value: $modele.temps, in: 0...analyse.duree) { Text("Instant") }.labelsHidden()
                        Text(a.info ?? " ").monospacedDigit().foregroundStyle(.secondary).frame(width: 110, alignment: .trailing)
                    }
                    .disabled(modele.occupe)
                }
            }
        }
    }

    @ViewBuilder private var boutonExtrait: some View {
        if modele.extrait == .aucun {
            Button(analyse.genre == .gif ? "Animer" : "Lire \(Int(Modele.secondesExtrait)) s", systemImage: "play.fill") { modele.lireExtrait() }
                .disabled(!modele.extraitPossible)
                .help(analyse.genre == .gif ? "Joue le GIF tel que l'IM-1 l'affichera" : "Joue un extrait tel que l'IM-1 le jouera, avec le son")
        } else {
            Button("Arrêter", systemImage: "stop.fill") { modele.arreterExtrait() }
        }
    }

    /// Ce qui se calcule en ce moment, affiché sur l'image de droite.
    private func attente(_ a: Apercu) -> String? {
        if case .calcul(let t, let p) = modele.extrait { return t + (p.map { ", \(Int($0 * 100)) %" } ?? "") }
        return a.attente
    }

    private func cadre(_ titre: String, _ image: NSImage?, _ a: Apercu, rendu: Bool = false) -> some View {
        VStack(spacing: 6) {
            ZStack {
                Rectangle().fill(.black)
                if let image {
                    // Les pixels de l'IM-1 restent nets quand on les agrandit ; une image plus grande que le cadre est lissée.
                    Image(nsImage: image).resizable().interpolation(rendu && image.size.width <= 256 ? .none : .high).scaledToFit()
                        .opacity(rendu && attente(a) != nil ? 0.35 : 1)
                }
                if rendu, case .lecture(let film) = modele.extrait { Lecteur(film: film) }
                if rendu {
                    if let e = a.erreur {
                        Text(e).font(.callout).foregroundStyle(.white).multilineTextAlignment(.center).padding()
                    } else if image == nil || attente(a) != nil {
                        VStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            if let t = attente(a) { Text(t).font(.callout).monospacedDigit() }
                        }
                        .foregroundStyle(.white)
                    }
                }
            }
            .environment(\.colorScheme, .dark)
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(rendu ? "Aperçu du rendu sur l'IM-1" : "Image d'origine")
            Text(titre).font(.callout).foregroundStyle(.secondary)
        }
    }

    private func programme(_ a: Apercu) -> some View {
        VStack(spacing: 8) {
            if let e = a.erreur {
                Label { Text("L'assemblage échoue") } icon: { Image(systemName: "xmark.octagon.fill").foregroundStyle(.red) }.font(.headline)
                Text(e).monospaced().textSelection(.enabled).multilineTextAlignment(.center)
            } else if let i = a.info {
                Label { Text("L'assemblage réussit") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }.font(.headline)
                Text(i).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Joue un petit film en boucle, sans boutons.
struct Lecteur: NSViewRepresentable {
    let film: URL

    final class Vue: NSView {
        let joueur = AVQueuePlayer()
        private var boucle: AVPlayerLooper?
        private var film: URL?

        override init(frame: NSRect) {
            super.init(frame: frame)
            let c = AVPlayerLayer(player: joueur)
            c.videoGravity = .resizeAspect
            layer = c                                       // la couche avant wantsLayer : la vue l'adopte et la redimensionne
            wantsLayer = true
        }

        required init?(coder: NSCoder) { fatalError("pas de storyboard") }

        func jouer(_ f: URL) {
            guard f != film else { return }
            film = f
            boucle?.disableLooping()
            joueur.removeAllItems()
            boucle = AVPlayerLooper(player: joueur, templateItem: AVPlayerItem(url: f))
            joueur.play()
        }

        func arreter() {
            boucle?.disableLooping()
            joueur.pause()
            joueur.removeAllItems()
        }
    }

    func makeNSView(context: Context) -> Vue { Vue() }
    func updateNSView(_ v: Vue, context: Context) { v.jouer(film) }
    static func dismantleNSView(_ v: Vue, coordinator: ()) { v.arreter() }
}

/// Avancement d'une copie ou d'un envoi, puis son résultat.
struct SuiviTransfert: View {
    let transfert: Transfert
    let annuler: () -> Void

    var body: some View {
        switch transfert {
        case .aucun: EmptyView()
        case .enCours(let etape, let part):
            HStack(spacing: 10) {
                Text(etape)
                if let part { ProgressView(value: part) } else { ProgressView().progressViewStyle(.linear) }
                Button("Annuler", action: annuler).keyboardShortcut(.cancelAction)
            }
        case .fait(let t):
            Label { Text(t).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
        }
    }
}

struct CarteResultat: View {
    let modele: Modele
    let resultat: Resultat
    @State private var copie = false

    /// « PLAY.IMX » pour « run play.imx film.imv » : le lecteur qui doit aussi être sur la carte SD.
    private var lecteur: String? {
        let m = resultat.commande.split(separator: " ")
        return m.count == 3 ? m[1].uppercased() : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
                Text("\(resultat.fichier.lastPathComponent) est prêt").font(.headline)
                Text(resultat.details).foregroundStyle(.secondary)
                Spacer()
                Button("Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([resultat.fichier]) }
            }
            carteSD
            Text(estCopie ? "Mets la carte dans l'IM-1, puis tape :"
                 : "Copie \(resultat.fichier.lastPathComponent)\(lecteur.map { " et \($0)" } ?? "") sur la carte SD, puis tape sur l'IM-1 :")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(resultat.commande).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                Spacer()
                Button(copie ? "Commande copiée" : "Copier la commande") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(resultat.commande, forType: .string)
                    copie = true
                }
            }
            .padding(10)
            .background(.quinary, in: RoundedRectangle(cornerRadius: 6))
        }
        .padding(14)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 10))
    }

    private var estCopie: Bool { if case .fait = modele.copie { true } else { false } }

    @ViewBuilder private var carteSD: some View {
        if modele.copie == .aucun {
            switch modele.cartes.count {
            case 0:
                Label("Pour copier d'ici, insère une carte SD en FAT32 dans le Mac", systemImage: "sdcard").foregroundStyle(.secondary)
            case 1:
                Button("Copier sur \(modele.cartes[0].nom)", systemImage: "sdcard") { modele.copier(vers: modele.cartes[0]) }
                    .buttonStyle(.borderedProminent)
            default:
                Menu("Copier sur une carte", systemImage: "sdcard") {
                    ForEach(modele.cartes) { c in Button(c.nom) { modele.copier(vers: c) } }
                }
                .fixedSize()
            }
        } else {
            HStack {
                SuiviTransfert(transfert: modele.copie, annuler: modele.annuler)
                if estCopie, let c = modele.carteEcrite {
                    Spacer()
                    Button("Éjecter \(c.nom)", systemImage: "eject") { modele.ejecter(c) }
                }
            }
        }
    }
}

struct BandeauErreur: View {
    let texte: String
    let fermer: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("Erreur")
            Text(texte).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Fermer", systemImage: "xmark", action: fermer).labelStyle(.iconOnly).buttonStyle(.borderless)
        }
        .padding(12)
        .background(.orange.opacity(0.12))
    }
}

public struct VueReglages: View {
    @Bindable var modele: Modele
    @State private var choix = false

    public init(modele: Modele) { self.modele = modele }

    public var body: some View {
        Form {
            LabeledContent("Dossier des fichiers convertis") {
                VStack(alignment: .trailing, spacing: 8) {
                    Text((modele.dossier.path as NSString).abbreviatingWithTildeInPath).textSelection(.enabled)
                    HStack {
                        Button("Par défaut") { modele.dossier = modele.dossierParDefaut }.disabled(modele.dossier.path == modele.dossierParDefaut.path)
                        Button("Choisir…") { choix = true }
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 520)
        .disabled(modele.occupe)
        .fileImporter(isPresented: $choix, allowedContentTypes: [.folder]) { r in
            if case .success(let u) = r { modele.dossier = u }
        }
    }
}
