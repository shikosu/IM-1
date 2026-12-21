import ConvertCoeur
import SwiftUI

@main
struct Appli: App {
    @NSApplicationDelegateAdaptor private var delegue: Delegue
    @State private var modele = Modele(projet: Self.projet)

    /// Le dossier IM-1 : écrit dans Info.plist par construire.sh.
    private static var projet: URL {
        let chemin = Bundle.main.object(forInfoDictionaryKey: "IM1Dossier") as? String
        return URL(filePath: chemin ?? FileManager.default.currentDirectoryPath, directoryHint: .isDirectory)
    }

    var body: some Scene {
        Window("IM-1 Convert", id: "principale") {
            FenetrePrincipale(modele: modele)
                .onOpenURL { modele.ouvrir($0) }         // « Ouvrir avec », ou fichier déposé sur l'icône du Dock
        }
        .defaultSize(width: 760, height: 620)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Ouvrir…") { NotificationCenter.default.post(name: .ouvrirFichier, object: nil) }.keyboardShortcut("o")
            }
        }
        Settings { VueReglages(modele: modele) }
    }
}

final class Delegue: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
