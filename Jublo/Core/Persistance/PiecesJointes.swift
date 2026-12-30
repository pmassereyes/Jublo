import AVFoundation
import CloudKit
import Foundation
import OSLog
import UIKit

/// Fichiers des pièces jointes (photos et vidéos), rangés hors de la base sous le nom de leur
/// `id` : `Application Support/PiecesJointes`, ou un dossier temporaire avec `-baseEnMemoire`
/// et dans les tests. Envoyés à iCloud tels quels, en `CKAsset`.
enum PiecesJointes {
    /// Taille maximale d'une vidéo après compression.
    static let tailleMaxVideo = 200 * 1024 * 1024
    /// Plus grand côté d'une photo, en pixels.
    static let cotePhoto: CGFloat = 2048

    static let dossier: URL = {
        let processus = ProcessInfo.processInfo
        let temporaire = processus.arguments.contains("-baseEnMemoire")
            || processus.environment["XCTestConfigurationFilePath"] != nil
            || processus.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        let racine = temporaire
            // Espace et accent voulus : comme « Application Support », ils attrapent un chemin
            // lu encodé (« %20 »), l'erreur du build 74.
            ? FileManager.default.temporaryDirectory.appending(path: "jublo pièces-\(processus.processIdentifier)")
            : URL.applicationSupportDirectory.appending(path: "PiecesJointes")
        try? FileManager.default.createDirectory(at: racine, withIntermediateDirectories: true)
        return racine
    }()

    static func url(id: UUID, type: TypeMedia) -> URL {
        dossier.appending(path: "\(id.uuidString).\(type.extensionFichier)")
    }

    /// Le chemin doit être lu sans encodage : `path()` donnerait « Application%20Support ».
    static func existe(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    // MARK: - Rattrapage

    private static let cleARenvoyer = "sync.piecesARenvoyer"

    /// Pièces dont le fichier doit repartir à iCloud même si l'enregistrement y est déjà : le
    /// build 74 les envoyait sans fichier (voir `Synchronisation.rattraperPiecesJointes`).
    static func doitRenvoyer(_ id: UUID, stockage: UserDefaults = .standard) -> Bool {
        stockage.stringArray(forKey: cleARenvoyer)?.contains(id.uuidString) ?? false
    }

    static func marquerARenvoyer(_ ids: [UUID], stockage: UserDefaults = .standard) {
        let deja = Set(stockage.stringArray(forKey: cleARenvoyer) ?? [])
        stockage.set(Array(deja.union(ids.map(\.uuidString))).sorted(), forKey: cleARenvoyer)
    }

    /// Fichier bien parti : plus besoin de le renvoyer.
    static func renvoyee(_ id: UUID, stockage: UserDefaults = .standard) {
        guard var ids = stockage.stringArray(forKey: cleARenvoyer), ids.contains(id.uuidString) else { return }
        ids.removeAll { $0 == id.uuidString }
        stockage.set(ids, forKey: cleARenvoyer)
    }

    /// Range des données sous le nom de la pièce jointe.
    static func ecrire(_ donnees: Data, id: UUID, type: TypeMedia) throws {
        try donnees.write(to: url(id: id, type: type), options: .atomic)
    }

    /// Copie un fichier (asset reçu d'iCloud, vidéo compressée) sous le nom de la pièce jointe.
    static func copier(_ source: URL, id: UUID, type: TypeMedia) throws {
        let destination = url(id: id, type: type)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.copyItem(at: source, to: destination)
    }

    static func supprimer(id: UUID, type: TypeMedia) {
        try? FileManager.default.removeItem(at: url(id: id, type: type))
    }

    // MARK: - Préparation

    /// Photo réduite à `cotePhoto` et recompressée en JPEG.
    static func preparerPhoto(_ donnees: Data) -> Data? {
        guard let image = UIImage(data: donnees) else { return nil }
        let echelle = min(1, cotePhoto / max(image.size.width, image.size.height))
        let taille = CGSize(width: image.size.width * echelle, height: image.size.height * echelle)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let reduite = UIGraphicsImageRenderer(size: taille, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: taille))
        }
        return reduite.jpegData(compressionQuality: 0.8)
    }

    /// Vidéo recompressée en HEVC 1080p dans un fichier temporaire. Lève une erreur si elle
    /// dépasse encore `tailleMaxVideo`.
    nonisolated static func preparerVideo(_ source: URL) async throws -> URL {
        let destination = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        let asset = AVURLAsset(url: source)
        if let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHEVC1920x1080) {
            if #available(iOS 18, *) {
                try await session.export(to: destination, as: .mov)
            } else {
                session.outputURL = destination
                session.outputFileType = .mov
                await session.export()
                if let erreur = session.error { throw erreur }
            }
        } else {
            try FileManager.default.copyItem(at: source, to: destination)
        }
        let taille = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard taille <= tailleMaxVideo else {
            try? FileManager.default.removeItem(at: destination)
            throw ErreurPieceJointe.videoTropLourde(megaOctets: taille / 1_048_576)
        }
        return destination
    }
}

enum ErreurPieceJointe: LocalizedError {
    case videoTropLourde(megaOctets: Int)
    case illisible

    var errorDescription: String? {
        switch self {
        case .videoTropLourde(let taille):
            "Vidéo trop lourde (\(taille) Mo, même compressée) : \(PiecesJointes.tailleMaxVideo / 1_048_576) Mo au plus."
        case .illisible:
            "Impossible de lire ce fichier."
        }
    }
}
