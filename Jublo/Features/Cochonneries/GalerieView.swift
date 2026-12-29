import LocalAuthentication
import PhotosUI
import SwiftData
import SwiftUI

/// Code de la galerie : 4 chiffres, propre à cet iPhone, dans le trousseau (`ThisDeviceOnly`).
/// C'est un verrou d'écran, pas un chiffrement : les fichiers restent lisibles par Jublo.
enum CodeGalerie {
    static let service = "com.pmassereyes.jublo.galerie"
    static let compte = "code"
    static let longueur = 4

    static func lire() -> String? { Trousseau.lire(compte, service: service) }
    static func enregistrer(_ code: String) throws { try Trousseau.enregistrer(code, pour: compte, service: service) }
    static func oublier() { Trousseau.supprimer(compte, service: service) }

    static func estValide(_ code: String) -> Bool {
        code.count == longueur && code.allSatisfy(\.isASCII) && code.allSatisfy(\.isNumber)
    }
}

/// Écran de code devant la galerie : création du code (deux fois) au premier passage, puis
/// saisie. Après 5 erreurs, 30 secondes d'attente. « Code oublié » passe par le code de
/// l'iPhone (ou Face ID) avant de laisser en choisir un nouveau.
struct VerrouGalerie: View {
    let deverrouiller: () -> Void

    @State private var codeEnregistre = CodeGalerie.lire()
    @State private var saisie = ""
    @State private var premierChoix: String?
    @State private var message: String?
    @State private var erreurs = 0
    @State private var bloqueJusqua: Date?
    @FocusState private var focus: Bool

    var body: some View {
        Carte {
            VStack(spacing: Mesures.espacement) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(.texte)
                    .accessibilityHidden(true)
                Text(titre)
                    .font(.jubloSousTitre)
                    .foregroundStyle(.texte)
                    .multilineTextAlignment(.center)
                HStack(spacing: 14) {
                    ForEach(0..<CodeGalerie.longueur, id: \.self) { rang in
                        Circle()
                            .fill(rang < saisie.count ? Color.texte : Color.separateur)
                            .frame(width: 14, height: 14)
                    }
                }
                .accessibilityHidden(true)
                SecureField("Code", text: $saisie)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .focused($focus)
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                    .accessibilityLabel("Code de la galerie")
                if let message {
                    Text(message)
                        .font(.jubloLegende)
                        .foregroundStyle(.pablo)
                        .multilineTextAlignment(.center)
                }
                Button(focus ? "Saisir le code" : "Afficher le clavier") { focus = true }
                    .buttonStyle(.pilule(.contour, compacte: true))
                if codeEnregistre != nil {
                    Button("Code oublié ?") { reinitialiser() }
                        .font(.jubloLegende)
                        .foregroundStyle(.texteSecondaire)
                        .frame(minHeight: Mesures.zoneTactile)
                } else {
                    Text("Le code reste sur cet iPhone : chacun choisit le sien.")
                        .font(.jubloLegende)
                        .foregroundStyle(.texteSecondaire)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
        .contentShape(.rect)
        .onTapGesture { focus = true }
        .onAppear { focus = true }
        .onChange(of: saisie) { _, nouvelle in
            let chiffres = String(nouvelle.filter(\.isNumber).prefix(CodeGalerie.longueur))
            if chiffres != nouvelle {
                saisie = chiffres
                return
            }
            if chiffres.count == CodeGalerie.longueur {
                valider(chiffres)
            }
        }
    }

    private var titre: String {
        if codeEnregistre != nil { return "Galerie verrouillée" }
        return premierChoix == nil ? "Choisis un code à \(CodeGalerie.longueur) chiffres" : "Confirme le code"
    }

    private func valider(_ code: String) {
        defer { saisie = "" }
        if let bloqueJusqua, bloqueJusqua > .now {
            message = "Trop d'essais : réessaie dans \(Int(bloqueJusqua.timeIntervalSinceNow.rounded(.up))) s."
            return
        }
        if let codeEnregistre {
            if code == codeEnregistre {
                erreurs = 0
                deverrouiller()
            } else {
                erreurs += 1
                if erreurs >= 5 {
                    erreurs = 0
                    bloqueJusqua = .now.addingTimeInterval(30)
                    message = "Trop d'essais : réessaie dans 30 s."
                } else {
                    message = "Code incorrect."
                }
            }
            return
        }
        guard let premier = premierChoix else {
            premierChoix = code
            message = nil
            return
        }
        guard premier == code, CodeGalerie.estValide(code) else {
            premierChoix = nil
            message = "Les deux codes ne correspondent pas. Recommence."
            return
        }
        do {
            try CodeGalerie.enregistrer(code)
            codeEnregistre = code
            deverrouiller()
        } catch {
            premierChoix = nil
            message = error.localizedDescription
        }
    }

    private func reinitialiser() {
        let contexte = LAContext()
        var erreur: NSError?
        guard contexte.canEvaluatePolicy(.deviceOwnerAuthentication, error: &erreur) else {
            message = "Il faut un code sur cet iPhone pour réinitialiser celui de la galerie."
            return
        }
        Task {
            do {
                try await contexte.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Choisir un nouveau code pour la galerie")
                CodeGalerie.oublier()
                codeEnregistre = nil
                premierChoix = nil
                message = nil
                focus = true
            } catch {
                message = "Réinitialisation annulée."
            }
        }
    }
}

/// Galerie déverrouillée : photos et vidéos de chacun, ajoutées pour l'autre, qui les marque
/// comme vues.
struct GalerieView: View {
    let verrouiller: () -> Void

    @Environment(Depot.self) private var depot
    @Environment(Identite.self) private var identite
    @Query(filter: MediaIntime.actifs, sort: \MediaIntime.creeLe, order: .reverse) private var medias: [MediaIntime]
    @Query private var pieces: [PieceJointe]

    @State private var cote = ListesView.Cote.autre
    @State private var selection: [PhotosPickerItem] = []
    @State private var progression: String?
    @State private var erreur: String?
    @State private var ouvert: MediaIntime?

    var body: some View {
        let membre = cote == .moi ? identite.membre : identite.membre.autre
        let siens = medias.filter { $0.auteur == membre }

        VStack(alignment: .leading, spacing: Mesures.espacement) {
            SelecteurPilules(options: [ListesView.Cote.autre, .moi], selection: $cote) { cote in
                cote == .moi ? "De toi" : "De \(identite.membre.autre.prenom)"
            } couleur: { cote in
                (cote == .moi ? identite.membre : identite.membre.autre).couleur
            }
            .overlay(Capsule().strokeBorder(Color.separateur))

            let libelle = progression ?? "Ajouter pour \(identite.membre.autre.prenom)"
            HStack(spacing: 8) {
                PhotosPicker(selection: $selection, maxSelectionCount: 10, matching: .any(of: [.images, .videos])) {
                    Label(libelle, systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.pilule)
                .disabled(progression != nil)
                Button {
                    verrouiller()
                } label: {
                    Image(systemName: "lock")
                        .accessibilityLabel("Verrouiller")
                }
                .buttonStyle(.pilule(.contour))
            }
            if let erreur {
                Text(erreur)
                    .font(.jubloLegende)
                    .foregroundStyle(.pablo)
            }

            if siens.isEmpty {
                Text(cote == .moi ? "Tu n'as encore rien ajouté." : "\(membre.prenom) n'a encore rien ajouté.")
                    .font(.jubloCorps)
                    .foregroundStyle(.texteSecondaire)
                    .padding(.vertical, 8)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 6)], spacing: 6) {
                ForEach(siens) { media in
                    let piece = pieces.first { $0.parentId == media.id }
                    Button {
                        ouvert = media
                    } label: {
                        Vignette(fichier: piece.flatMap { $0.fichierPresent ? $0.fichier : nil }, type: media.type)
                            .aspectRatio(1, contentMode: .fit)
                            .clipShape(.rect(cornerRadius: 10))
                            .overlay(alignment: .topTrailing) {
                                if !media.estVu {
                                    Circle()
                                        .fill(membre.couleur)
                                        .frame(width: 12, height: 12)
                                        .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                                        .padding(6)
                                        .accessibilityLabel(cote == .moi ? "Pas encore vu" : "Nouveau")
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            Button("Changer le code de cet iPhone") {
                CodeGalerie.oublier()
                verrouiller()
            }
            .font(.jubloLegende)
            .foregroundStyle(.texteSecondaire)
            .frame(minHeight: Mesures.zoneTactile)
        }
        .onChange(of: selection) {
            let choix = selection
            guard !choix.isEmpty else { return }
            Task { await ajouter(choix) }
        }
        .fullScreenCover(item: $ouvert) { media in
            FicheMedia(media: media, piece: pieces.first { $0.parentId == media.id })
        }
    }

    private func ajouter(_ choix: [PhotosPickerItem]) async {
        erreur = nil
        for (rang, element) in choix.enumerated() {
            progression = "Préparation \(rang + 1)/\(choix.count)…"
            do {
                let (type, donnees, fichier) = try await ChargeurMedias.media(element)
                defer { if let fichier { try? FileManager.default.removeItem(at: fichier) } }
                try depot.ajouterMedia(type, donnees: donnees, fichier: fichier, par: identite.membre)
            } catch {
                erreur = error.localizedDescription
            }
        }
        selection = []
        progression = nil
        cote = .moi
    }
}

/// Photo ou vidéo de la galerie en plein écran, avec « J'ai vu » pour le destinataire.
private struct FicheMedia: View {
    let media: MediaIntime
    let piece: PieceJointe?

    @Environment(Depot.self) private var depot
    @Environment(Identite.self) private var identite
    @Environment(\.dismiss) private var fermer

    var body: some View {
        let moi = identite.membre
        ZStack(alignment: .bottom) {
            if let piece, piece.fichierPresent {
                MediaPleinEcran(fichier: piece.fichier, type: piece.type)
            } else {
                Color.black.ignoresSafeArea()
                VStack(spacing: Mesures.espacement) {
                    Text("Pas encore arrivé sur cet iPhone.")
                        .foregroundStyle(.white)
                    Button("Fermer") { fermer() }
                        .buttonStyle(.pilule(.douce(fond: .white.opacity(0.2), texte: .white), compacte: true))
                }
            }
            HStack(spacing: 8) {
                if media.destinataire == moi {
                    if media.estVu {
                        Label("Vu", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.white)
                    } else {
                        Button {
                            depot.marquerVu(media, par: moi)
                        } label: {
                            Label("J'ai vu", systemImage: "eye")
                        }
                        .buttonStyle(.pilule)
                    }
                } else {
                    Text(media.luLe.map { "Vu par \(moi.autre.prenom) \(Formats.relatif($0))" } ?? "Pas encore vu")
                        .foregroundStyle(.white)
                }
                Spacer()
                Button {
                    depot.supprimer(media, par: moi)
                    fermer()
                } label: {
                    Image(systemName: "trash")
                        .accessibilityLabel("Mettre à la corbeille")
                }
                .buttonStyle(.pilule(.douce(fond: .white.opacity(0.2), texte: .white), compacte: true))
            }
            .font(.jubloCorpsFort)
            .padding(.horizontal, Mesures.marge)
            .padding(.bottom, 8)
        }
    }
}
