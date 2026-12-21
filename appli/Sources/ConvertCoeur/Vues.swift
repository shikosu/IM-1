import SwiftUI
import UniformTypeIdentifiers

public struct FenetrePrincipale: View {
    @Bindable var modele: Modele
    @State private var survol = false
    @State private var choixFichier = false

    public init(modele: Modele) { self.modele = modele }

    public var body: some View {
        VStack(spacing: 0) {
            if modele.fichier == nil {
                ZoneDepot(survol: survol, choisir: { choixFichier = true })
            } else {
                Fiche(modele: modele, choisir: { choixFichier = true })
            }
            if let e = modele.erreur { BandeauErreur(texte: e) { modele.erreur = nil } }
        }
        .frame(minWidth: 480, minHeight: 400)
        .overlay {
            if survol, modele.fichier != nil {
                RoundedRectangle(cornerRadius: 10).strokeBorder(.tint, lineWidth: 3).padding(4).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !modele.enConversion, let u = urls.first else { return false }
            modele.ouvrir(u)
            return true
        } isTargeted: { survol = $0 && !modele.enConversion }
        .fileImporter(isPresented: $choixFichier, allowedContentTypes: [.item]) { r in
            if case .success(let u) = r { modele.ouvrir(u) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ouvrirFichier)) { _ in
            if !modele.enConversion { choixFichier = true }
        }
        .confirmationDialog("\(modele.nomComplet) existe déjà", isPresented: $modele.confirmerEcrasement) {
            Button("Remplacer", role: .destructive) { modele.convertir(ecraser: true) }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("L'ancien fichier sera perdu. Tu peux aussi annuler et changer le nom.")
        }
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
                reglages(a)
                Spacer(minLength: 0)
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
            Button("Changer…", action: choisir).disabled(modele.enConversion)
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
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            GridRow {
                Text("Nom").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        TextField("Nom", text: $modele.nom).labelsHidden().frame(width: 110).monospaced()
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
        }
        .disabled(modele.enConversion)
        .onChange(of: modele.profil) { modele.reglageChange() }
        .onChange(of: modele.nom) { modele.reglageChange() }
        .onChange(of: modele.dossier) { modele.reglageChange() }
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
            CarteResultat(resultat: r)
        default:
            HStack {
                Spacer()
                Button("Convertir") { modele.convertir() }.buttonStyle(.borderedProminent).controlSize(.large)
                    .keyboardShortcut(.defaultAction).disabled(!modele.peutConvertir)
            }
        }
    }
}

struct CarteResultat: View {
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
            Text("Copie \(resultat.fichier.lastPathComponent)\(lecteur.map { " et \($0)" } ?? "") sur la carte SD, puis tape sur l'IM-1 :")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(resultat.commande).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                Spacer()
                Button(copie ? "Copié" : "Copier") {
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
        .disabled(modele.enConversion)
        .fileImporter(isPresented: $choix, allowedContentTypes: [.folder]) { r in
            if case .success(let u) = r { modele.dossier = u }
        }
    }
}
