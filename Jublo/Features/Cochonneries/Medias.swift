import AVFoundation
import AVKit
import CoreTransferable
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Vidéo choisie dans la photothèque, copiée dans un fichier temporaire (le fichier fourni par
/// le sélecteur disparaît à la fin de l'import).
struct VideoChoisie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { recu in
            let copie = FileManager.default.temporaryDirectory
                .appending(path: "\(UUID().uuidString).\(recu.file.pathExtension)")
            try FileManager.default.copyItem(at: recu.file, to: copie)
            return VideoChoisie(url: copie)
        }
    }
}

/// Chargement des photos et vidéos choisies dans la photothèque.
enum ChargeurMedias {
    /// Photos choisies, réduites et recompressées en JPEG ; celles qui sont illisibles sont ignorées.
    static func photos(_ elements: [PhotosPickerItem]) async -> [Data] {
        var photos: [Data] = []
        for element in elements {
            if let donnees = try? await element.loadTransferable(type: Data.self),
               let photo = await preparer(donnees) {
                photos.append(photo)
            }
        }
        return photos
    }

    /// Photo ou vidéo prête à ranger : JPEG réduit, ou vidéo compressée (fichier temporaire).
    static func media(_ element: PhotosPickerItem) async throws -> (TypeMedia, Data?, URL?) {
        if element.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
            guard let video = try await element.loadTransferable(type: VideoChoisie.self) else {
                throw ErreurPieceJointe.illisible
            }
            defer { try? FileManager.default.removeItem(at: video.url) }
            return (.video, nil, try await PiecesJointes.preparerVideo(video.url))
        }
        guard let donnees = try await element.loadTransferable(type: Data.self),
              let photo = await preparer(donnees) else {
            throw ErreurPieceJointe.illisible
        }
        return (.photo, photo, nil)
    }

    @concurrent
    private static func preparer(_ donnees: Data) async -> Data? {
        PiecesJointes.preparerPhoto(donnees)
    }
}

/// Aperçu carré d'une photo ou d'une vidéo, chargé en arrière-plan.
struct Vignette: View {
    let fichier: URL?
    let type: TypeMedia
    var cote: CGFloat = 400

    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(Color.separateur)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else if fichier == nil {
                    Image(systemName: "icloud.and.arrow.down")
                        .foregroundStyle(.texteSecondaire)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if type == .video {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                        .padding(6)
                }
            }
            .clipped()
            .accessibilityLabel(type.libelle)
            .task(id: fichier) {
                guard let fichier else { return }
                image = await Self.charger(fichier, type: type, cote: cote)
            }
    }

    @concurrent
    static func charger(_ fichier: URL, type: TypeMedia, cote: CGFloat) async -> UIImage? {
        switch type {
        case .photo:
            // Le plus petit côté ramené à `cote`, sans agrandir ni déformer.
            guard let image = UIImage(contentsOfFile: fichier.path(percentEncoded: false)), image.size.width > 0, image.size.height > 0 else {
                return nil
            }
            let echelle = min(1, cote / min(image.size.width, image.size.height))
            let taille = CGSize(width: image.size.width * echelle, height: image.size.height * echelle)
            return await image.byPreparingThumbnail(ofSize: taille)
        case .video:
            let generateur = AVAssetImageGenerator(asset: AVURLAsset(url: fichier))
            generateur.appliesPreferredTrackTransform = true
            generateur.maximumSize = CGSize(width: cote, height: cote)
            guard let image = try? await generateur.image(at: .zero).image else { return nil }
            return UIImage(cgImage: image)
        }
    }
}

/// Photo ou vidéo en plein écran.
struct MediaPleinEcran: View {
    let fichier: URL
    let type: TypeMedia

    @Environment(\.dismiss) private var fermer
    @Environment(\.scenePhase) private var phase
    @State private var image: UIImage?
    @State private var lecteur: AVPlayer?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            switch type {
            case .photo:
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    ProgressView().tint(.white)
                }
            case .video:
                if let lecteur {
                    VideoPlayer(player: lecteur)
                }
            }
            Button {
                fermer()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: Mesures.zoneTactile, height: Mesures.zoneTactile)
            }
            .accessibilityLabel("Fermer")
            .padding()
        }
        .task {
            switch type {
            case .photo:
                image = await Vignette.charger(fichier, type: .photo, cote: 4096)
            case .video:
                let lecteur = AVPlayer(url: fichier)
                self.lecteur = lecteur
                lecteur.play()
            }
        }
        // Jamais visible dans le sélecteur d'apps.
        .onChange(of: phase) { _, nouvelle in
            if nouvelle != .active { fermer() }
        }
        .onDisappear { lecteur?.pause() }
    }
}
