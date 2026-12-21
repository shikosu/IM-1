import Foundation

/// Une carte SD (ou une clé) où l'IM-1 saura lire : FAT32, amovible, inscriptible.
public struct Carte: Identifiable, Hashable, Sendable {
    let url: URL
    let nom: String
    public var id: URL { url }

    static func presentes() -> [Carte] {
        let cles: Set<URLResourceKey> = [.volumeNameKey, .volumeLocalizedFormatDescriptionKey, .volumeIsReadOnlyKey, .volumeIsInternalKey,
                                         .volumeIsRemovableKey, .volumeIsEjectableKey]
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(cles), options: .skipHiddenVolumes) ?? []
        return volumes.compactMap { u in
            guard let v = try? u.resourceValues(forKeys: cles), v.volumeIsReadOnly != true,
                  v.volumeLocalizedFormatDescription?.contains("FAT32") == true,
                  v.volumeIsRemovable == true || v.volumeIsEjectable == true || v.volumeIsInternal == false else { return nil }
            return Carte(url: u, nom: v.volumeName ?? u.lastPathComponent)
        }
        .sorted { $0.nom < $1.nom }
    }
}

/// Une copie vers la carte SD ou un envoi par le câble.
public enum Transfert: Equatable, Sendable {
    case aucun
    case enCours(String, Double?)
    case fait(String)

    var actif: Bool { if case .enCours = self { true } else { false } }
}
