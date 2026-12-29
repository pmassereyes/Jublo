import Foundation
import SwiftData

/// Onglets de la page Cochonneries.
enum OngletCochonneries: String, CaseIterable, Identifiable {
    case envies, scenarios, galerie

    var id: Self { self }

    var titre: String {
        switch self {
        case .envies: "Envies"
        case .scenarios: "Scénarios"
        case .galerie: "Galerie"
        }
    }
}

/// Photo ou vidéo d'une pièce jointe, et d'un média de la galerie.
enum TypeMedia: String, CaseIterable {
    case photo
    case video

    var extensionFichier: String { self == .photo ? "jpg" : "mov" }
    var libelle: String { self == .photo ? "Photo" : "Vidéo" }
}

extension SchemaV6 {
    /// Cochonneries › Envies : ce que l'auteur aimerait de l'autre (une tenue, une pratique…).
    /// La liste de chacun est faite de ses propres envies. Les photos sont des `PieceJointe`.
    @Model
    final class EnvieCoquine {
        var id: UUID = UUID()
        var titre: String = ""
        /// Liens, un par ligne.
        var liens: String?
        /// Réalisée : cochée par l'un ou l'autre.
        var faitLe: Date?

        var auteurId: String = ""
        var creeLe: Date = Date.now
        var modifieLe: Date = Date.now
        var supprimeLe: Date?
        var supprimePar: String?

        init(titre: String, auteur: Membre, le date: Date) {
            self.titre = titre
            auteurId = auteur.rawValue
            creeLe = date
            modifieLe = date
        }
    }

    /// Cochonneries › Scénarios : un texte écrit pour l'autre, qui le marque comme lu.
    @Model
    final class Scenario {
        var id: UUID = UUID()
        var titre: String = ""
        var texte: String = ""
        /// Lu par le destinataire (l'autre).
        var luLe: Date?

        var auteurId: String = ""
        var creeLe: Date = Date.now
        var modifieLe: Date = Date.now
        var supprimeLe: Date?
        var supprimePar: String?

        init(titre: String, texte: String, auteur: Membre, le date: Date) {
            self.titre = titre
            self.texte = texte
            auteurId = auteur.rawValue
            creeLe = date
            modifieLe = date
        }
    }

    /// Cochonneries › Galerie (derrière un code) : une photo ou une vidéo ajoutée pour l'autre,
    /// qui la marque comme vue. Le fichier est dans une `PieceJointe` rattachée.
    @Model
    final class MediaIntime {
        var id: UUID = UUID()
        var typeBrut: String = TypeMedia.photo.rawValue
        /// Vu par le destinataire (l'autre).
        var luLe: Date?

        var auteurId: String = ""
        var creeLe: Date = Date.now
        var modifieLe: Date = Date.now
        var supprimeLe: Date?
        var supprimePar: String?

        init(type: TypeMedia, auteur: Membre, le date: Date) {
            typeBrut = type.rawValue
            auteurId = auteur.rawValue
            creeLe = date
            modifieLe = date
        }
    }

    /// Fichier (photo ou vidéo) d'une envie ou d'un média de la galerie. **Jamais modifiée**
    /// après sa création, pour que le fichier ne soit envoyé qu'une fois à iCloud : l'état qui
    /// change (lu, corbeille) est porté par le parent. Le fichier lui-même est rangé par
    /// `PiecesJointes`, sous le nom de l'`id`. Supprimée avec son parent, à la purge.
    @Model
    final class PieceJointe {
        var id: UUID = UUID()
        /// `id` de l'`EnvieCoquine` ou du `MediaIntime` (simple identifiant, pas de relation).
        var parentId: UUID?
        var typeBrut: String = TypeMedia.photo.rawValue

        var auteurId: String = ""
        var creeLe: Date = Date.now
        var modifieLe: Date = Date.now

        init(parent: UUID, type: TypeMedia, auteur: Membre, le date: Date) {
            parentId = parent
            typeBrut = type.rawValue
            auteurId = auteur.rawValue
            creeLe = date
            modifieLe = date
        }
    }
}

extension EnvieCoquine: Suppressible {
    var libelleType: String { "Cochonneries" }
    var titreAffiche: String { titre }
    var estFaite: Bool { faitLe != nil }

    /// Liens valides, dans l'ordre de saisie.
    var listeLiens: [URL] {
        (liens ?? "").split(whereSeparator: \.isNewline).compactMap { ligne in
            let texte = ligne.trimmingCharacters(in: .whitespaces)
            guard !texte.isEmpty else { return nil }
            let complet = texte.contains("://") ? texte : "https://\(texte)"
            guard let url = URL(string: complet), url.host() != nil else { return nil }
            return url
        }
    }

    static var actives: Predicate<EnvieCoquine> {
        #Predicate { $0.supprimeLe == nil }
    }
}

extension Scenario: Suppressible {
    var libelleType: String { "Scénario" }
    var titreAffiche: String { titre }
    var estLu: Bool { luLe != nil }
    var destinataire: Membre? { auteur?.autre }

    static var actifs: Predicate<Scenario> {
        #Predicate { $0.supprimeLe == nil }
    }
}

extension MediaIntime: Suppressible {
    var type: TypeMedia { TypeMedia(rawValue: typeBrut) ?? .photo }
    var libelleType: String { "Galerie" }
    var titreAffiche: String { type.libelle }
    var estVu: Bool { luLe != nil }
    var destinataire: Membre? { auteur?.autre }

    static var actifs: Predicate<MediaIntime> {
        #Predicate { $0.supprimeLe == nil }
    }
}

extension PieceJointe {
    var type: TypeMedia { TypeMedia(rawValue: typeBrut) ?? .photo }
    /// Fichier local, s'il est arrivé.
    var fichier: URL { PiecesJointes.url(id: id, type: type) }
    var fichierPresent: Bool { FileManager.default.fileExists(atPath: fichier.path()) }

    static func de(_ parent: UUID) -> Predicate<PieceJointe> {
        let id: UUID? = parent
        return #Predicate { $0.parentId == id }
    }
}
