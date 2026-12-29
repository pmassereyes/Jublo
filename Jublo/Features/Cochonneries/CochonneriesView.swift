import PhotosUI
import SwiftData
import SwiftUI

/// Bouton de l'onglet Nous, sous le compteur de retards, avec le nombre de scénarios et de
/// surprises de l'autre pas encore lus (la notification n'est pas affichée au premier plan).
struct CarteCochonneries: View {
    @Environment(Navigation.self) private var navigation
    @Environment(Identite.self) private var identite
    @Query(filter: #Predicate<Scenario> { $0.supprimeLe == nil && $0.luLe == nil }) private var scenariosNonLus: [Scenario]
    @Query(filter: #Predicate<MediaIntime> { $0.supprimeLe == nil && $0.luLe == nil }) private var mediasNonVus: [MediaIntime]
    @State private var ouverte = false

    var body: some View {
        Button {
            ouverte = true
        } label: {
            CarteRubrique(titre: "Cochonneries", symbole: "flame", resume: resume)
        }
        .buttonStyle(.plain)
        .navigationDestination(isPresented: $ouverte) {
            CochonneriesView()
        }
        // Notification touchée : un scénario ou une surprise.
        .onAppear(perform: ouvrirSiDemande)
        .onChange(of: navigation.cochonneriesDemandee) { ouvrirSiDemande() }
    }

    private var resume: String {
        let autre = identite.membre.autre
        let nouveautes = scenariosNonLus.filter { $0.auteur == autre }.count
            + mediasNonVus.filter { $0.auteur == autre }.count
        switch nouveautes {
        case 0: return "Envies, scénarios et galerie, rien que pour vous deux"
        case 1: return "1 nouveauté de \(autre.prenom)"
        default: return "\(nouveautes) nouveautés de \(autre.prenom)"
        }
    }

    private func ouvrirSiDemande() {
        if navigation.cochonneriesDemandee != nil {
            ouverte = true
        }
    }
}

/// Cochonneries : les envies de chacun, les scénarios écrits pour l'autre, et une galerie de
/// photos et vidéos derrière un code (propre à cet iPhone). La galerie se reverrouille dès que
/// Jublo quitte le premier plan.
struct CochonneriesView: View {
    @Environment(Navigation.self) private var navigation
    @Environment(\.scenePhase) private var phase

    @State private var onglet = OngletCochonneries.envies
    @State private var galerieDeverrouillee = false
    @State private var changementDeCode = false

    var body: some View {
        Page {
            SelecteurPilules(options: OngletCochonneries.allCases, selection: $onglet, titre: \.titre)
                .padding(.top, 8)
            switch onglet {
            case .envies:
                EnviesCoquinesView()
            case .scenarios:
                ScenariosView()
            case .galerie:
                if galerieDeverrouillee {
                    GalerieView {
                        galerieDeverrouillee = false
                    } changerCode: {
                        changementDeCode = true
                        galerieDeverrouillee = false
                    }
                } else {
                    VerrouGalerie(nouveauCode: $changementDeCode) { galerieDeverrouillee = true }
                }
            }
        }
        .navigationTitle("Cochonneries")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: ouvrirOngletDemande)
        .onChange(of: navigation.cochonneriesDemandee) { ouvrirOngletDemande() }
        .onChange(of: phase) { _, nouvelle in
            if nouvelle != .active {
                galerieDeverrouillee = false
                changementDeCode = false
            }
        }
    }

    private func ouvrirOngletDemande() {
        guard let demande = navigation.cochonneriesDemandee else { return }
        onglet = demande
        navigation.cochonneriesDemandee = nil
    }
}

// MARK: - Envies

/// Les envies de chacun : ce qu'on aimerait de l'autre, avec photos et liens.
struct EnviesCoquinesView: View {
    @Environment(Identite.self) private var identite
    @Query(filter: EnvieCoquine.actives, sort: \EnvieCoquine.creeLe, order: .reverse) private var envies: [EnvieCoquine]
    @Query private var pieces: [PieceJointe]

    @State private var cote = ListesView.Cote.moi
    @State private var ajout = false

    var body: some View {
        let membre = cote == .moi ? identite.membre : identite.membre.autre
        let siennes = envies.filter { $0.auteur == membre }

        VStack(alignment: .leading, spacing: Mesures.espacement) {
            SelecteurPilules(options: ListesView.Cote.allCases, selection: $cote) { cote in
                cote == .moi ? "Mes envies" : "Envies de \(identite.membre.autre.prenom)"
            } couleur: { cote in
                (cote == .moi ? identite.membre : identite.membre.autre).couleur
            }
            .overlay(Capsule().strokeBorder(Color.separateur))

            if cote == .moi {
                Button {
                    ajout = true
                } label: {
                    Label("Ajouter une envie", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.pilule)
            }

            if siennes.isEmpty {
                Text(cote == .moi
                     ? "Note ce que tu aimerais de \(identite.membre.autre.prenom) : une tenue, une pratique, une idée…"
                     : "\(membre.prenom) n'a encore rien noté.")
                    .font(.jubloCorps)
                    .foregroundStyle(.texteSecondaire)
                    .padding(.vertical, 8)
            }
            ForEach(siennes) { envie in
                NavigationLink {
                    EnvieCoquineView(envie: envie)
                } label: {
                    LigneEnvieCoquine(envie: envie, pieces: pieces.filter { $0.parentId == envie.id })
                }
                .buttonStyle(.plain)
            }
        }
        .sheet(isPresented: $ajout) {
            FormulaireEnvieCoquine(envie: nil)
        }
    }
}

private struct LigneEnvieCoquine: View {
    let envie: EnvieCoquine
    let pieces: [PieceJointe]

    var body: some View {
        Carte {
            HStack(spacing: Mesures.espacement) {
                if let premiere = pieces.min(by: { $0.creeLe < $1.creeLe }) {
                    Vignette(fichier: premiere.fichierPresent ? premiere.fichier : nil, type: .photo, cote: 160)
                        .frame(width: 56, height: 56)
                        .clipShape(.rect(cornerRadius: 10))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(envie.titre)
                        .font(.jubloCorpsFort)
                        .foregroundStyle(.texte)
                        .strikethrough(envie.estFaite)
                        .multilineTextAlignment(.leading)
                    Text(resume)
                        .font(.jubloLegende)
                        .foregroundStyle(.texteSecondaire)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .foregroundStyle(.texteSecondaire)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: Mesures.zoneTactile)
        }
        .accessibilityElement(children: .combine)
    }

    private var resume: String {
        var parties: [String] = []
        if envie.estFaite { parties.append("Fait !") }
        if !pieces.isEmpty { parties.append(pieces.count == 1 ? "1 photo" : "\(pieces.count) photos") }
        let liens = envie.listeLiens.count
        if liens > 0 { parties.append(liens == 1 ? "1 lien" : "\(liens) liens") }
        return parties.isEmpty ? Formats.relatif(envie.creeLe) : parties.joined(separator: " · ")
    }
}

/// Détail d'une envie : photos, liens, « C'est fait ».
struct EnvieCoquineView: View {
    let envie: EnvieCoquine

    @Environment(Depot.self) private var depot
    @Environment(Identite.self) private var identite
    @Environment(\.dismiss) private var fermer
    @Query private var pieces: [PieceJointe]
    @State private var modification = false
    @State private var pleinEcran: PieceJointe?

    init(envie: EnvieCoquine) {
        self.envie = envie
        _pieces = Query(filter: PieceJointe.de(envie.id), sort: \PieceJointe.creeLe)
    }

    var body: some View {
        Page {
            VStack(alignment: .leading, spacing: 6) {
                Text(envie.titre)
                    .font(.jubloTitre)
                    .foregroundStyle(.texte)
                if let auteur = envie.auteur {
                    Text(auteur == identite.membre ? "Ton envie" : "Envie de \(auteur.prenom)")
                        .font(.jubloLegende)
                        .foregroundStyle(auteur.couleur)
                }
            }
            .padding(.top, 8)

            if !pieces.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                    ForEach(pieces) { piece in
                        Button {
                            if piece.fichierPresent { pleinEcran = piece }
                        } label: {
                            Vignette(fichier: piece.fichierPresent ? piece.fichier : nil, type: piece.type)
                                .aspectRatio(1, contentMode: .fit)
                                .clipShape(.rect(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !envie.listeLiens.isEmpty {
                Carte {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(envie.listeLiens, id: \.self) { lien in
                            Link(destination: lien) {
                                Label(lien.host() ?? lien.absoluteString, systemImage: "link")
                                    .font(.jubloCorps)
                                    .foregroundStyle(.texte)
                                    .frame(maxWidth: .infinity, minHeight: Mesures.zoneTactile, alignment: .leading)
                            }
                        }
                    }
                }
            }

            Button {
                withAnimation { depot.basculerFaite(envie) }
            } label: {
                Label(envie.estFaite ? "Fait !" : "C'est fait", systemImage: envie.estFaite ? "checkmark.circle.fill" : "circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.pilule(.douce(fond: (envie.auteur ?? identite.membre).couleurDouce, texte: (envie.auteur ?? identite.membre).couleur)))
        }
        .navigationTitle("Envie")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if envie.auteur == identite.membre {
                        Button("Modifier", systemImage: "pencil") { modification = true }
                    }
                    Button("Mettre à la corbeille", systemImage: "trash", role: .destructive) {
                        depot.supprimer(envie, par: identite.membre)
                        fermer()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .accessibilityLabel("Actions")
                }
            }
        }
        .sheet(isPresented: $modification) {
            FormulaireEnvieCoquine(envie: envie)
        }
        .fullScreenCover(item: $pleinEcran) { piece in
            MediaPleinEcran(fichier: piece.fichier, type: piece.type)
        }
    }
}

/// Ajout ou modification d'une envie : titre, liens (un par ligne) et photos.
struct FormulaireEnvieCoquine: View {
    let envie: EnvieCoquine?

    @Environment(Depot.self) private var depot
    @Environment(Identite.self) private var identite
    @State private var titre = ""
    @State private var liens = ""
    @State private var selection: [PhotosPickerItem] = []
    @State private var nouvellesPhotos: [Data] = []
    @State private var aRetirer: Set<UUID> = []
    @State private var chargement = false
    @State private var existantes: [PieceJointe] = []

    var body: some View {
        Formulaire(
            titre: envie == nil ? "Nouvelle envie" : "Modifier l'envie",
            peutEnregistrer: Depot.texte(titre) != nil && !chargement,
            enregistrer: enregistrer
        ) {
            Section {
                TextField("Ce que tu aimerais", text: $titre, axis: .vertical)
            }
            Section {
                TextField("Un lien par ligne", text: $liens, axis: .vertical)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .lineLimit(2...6)
            } header: {
                Text("Liens")
            }
            Section {
                let visibles = existantes.filter { !aRetirer.contains($0.id) }
                if !visibles.isEmpty || !nouvellesPhotos.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(visibles) { piece in
                                Vignette(fichier: piece.fichierPresent ? piece.fichier : nil, type: .photo, cote: 200)
                                    .frame(width: 72, height: 72)
                                    .clipShape(.rect(cornerRadius: 10))
                                    .overlay(alignment: .topTrailing) {
                                        boutonRetirer { aRetirer.insert(piece.id) }
                                    }
                            }
                            ForEach(nouvellesPhotos.indices, id: \.self) { rang in
                                Image(uiImage: UIImage(data: nouvellesPhotos[rang]) ?? UIImage())
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 72, height: 72)
                                    .clipShape(.rect(cornerRadius: 10))
                                    .overlay(alignment: .topTrailing) {
                                        boutonRetirer { nouvellesPhotos.remove(at: rang) }
                                    }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                let libelle = chargement ? "Préparation…" : "Ajouter des photos"
                PhotosPicker(selection: $selection, maxSelectionCount: 10, matching: .images) {
                    Label(libelle, systemImage: "photo.on.rectangle")
                }
                .disabled(chargement)
            } header: {
                Text("Photos")
            }
        }
        .onAppear {
            guard let envie, titre.isEmpty else { return }
            titre = envie.titre
            liens = envie.liens ?? ""
            existantes = depot.piecesJointes(de: envie.id)
        }
        .onChange(of: selection) {
            let choix = selection
            guard !choix.isEmpty else { return }
            chargement = true
            Task {
                nouvellesPhotos += await ChargeurMedias.photos(choix)
                selection = []
                chargement = false
            }
        }
    }

    private func boutonRetirer(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .black.opacity(0.6))
                .font(.system(size: 20))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Retirer la photo")
        .padding(2)
    }

    private func enregistrer() {
        if let envie {
            depot.modifier(envie) {
                $0.titre = Depot.texte(titre) ?? $0.titre
                $0.liens = Depot.texte(liens)
            }
            for piece in existantes where aRetirer.contains(piece.id) {
                depot.retirer(piece)
            }
            depot.joindre(nouvellesPhotos, a: envie.id, par: identite.membre)
        } else {
            depot.ajouterEnvieCoquine(titre, liens: liens, photos: nouvellesPhotos, par: identite.membre)
        }
    }
}

// MARK: - Scénarios

/// Scénarios écrits pour l'autre : ceux reçus (à marquer comme lus) et les siens (lus ou pas).
struct ScenariosView: View {
    @Environment(Identite.self) private var identite
    @Query(filter: Scenario.actifs, sort: \Scenario.creeLe, order: .reverse) private var scenarios: [Scenario]
    @State private var ecriture = false

    var body: some View {
        let moi = identite.membre
        let recus = scenarios.filter { $0.auteur == moi.autre }
        let miens = scenarios.filter { $0.auteur == moi }

        VStack(alignment: .leading, spacing: Mesures.espacement) {
            Button {
                ecriture = true
            } label: {
                Label("Écrire un scénario pour \(moi.autre.prenom)", systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.pilule)

            TitreSection(titre: "Pour toi", detail: recus.isEmpty ? nil : "\(recus.filter { !$0.estLu }.count) à lire")
            if recus.isEmpty {
                Text("\(moi.autre.prenom) ne t'a encore rien écrit.")
                    .font(.jubloCorps)
                    .foregroundStyle(.texteSecondaire)
            }
            ForEach(recus) { scenario in
                lien(scenario, etat: scenario.estLu ? "Lu \(Formats.relatif(scenario.luLe ?? .now))" : "Nouveau", nouveau: !scenario.estLu)
            }

            TitreSection(titre: "Tes scénarios")
                .padding(.top, 8)
            if miens.isEmpty {
                Text("Tu n'as encore rien écrit.")
                    .font(.jubloCorps)
                    .foregroundStyle(.texteSecondaire)
            }
            ForEach(miens) { scenario in
                lien(scenario, etat: scenario.estLu
                     ? "Lu par \(moi.autre.prenom) \(Formats.relatif(scenario.luLe ?? .now))"
                     : "Pas encore lu", nouveau: false)
            }
        }
        .sheet(isPresented: $ecriture) {
            FormulaireScenario(scenario: nil)
        }
    }

    private func lien(_ scenario: Scenario, etat: String, nouveau: Bool) -> some View {
        NavigationLink {
            ScenarioView(scenario: scenario)
        } label: {
            Carte(contour: nouveau ? scenario.auteur?.couleur : nil) {
                HStack(spacing: Mesures.espacement) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(scenario.titre)
                            .font(.jubloCorpsFort)
                            .foregroundStyle(.texte)
                            .multilineTextAlignment(.leading)
                        Text("\(Formats.relatif(scenario.creeLe)) · \(etat)")
                            .font(.jubloLegende)
                            .foregroundStyle(nouveau ? (scenario.auteur?.couleur ?? .texteSecondaire) : .texteSecondaire)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.texteSecondaire)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: Mesures.zoneTactile)
            }
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
    }
}

/// Lecture d'un scénario. Le destinataire le marque comme lu, ce qui prévient l'auteur.
struct ScenarioView: View {
    let scenario: Scenario

    @Environment(Depot.self) private var depot
    @Environment(Identite.self) private var identite
    @Environment(\.dismiss) private var fermer
    @State private var modification = false

    var body: some View {
        let moi = identite.membre
        Page {
            VStack(alignment: .leading, spacing: 6) {
                Text(scenario.titre)
                    .font(.jubloTitre)
                    .foregroundStyle(.texte)
                if let auteur = scenario.auteur {
                    Text(auteur == moi ? "Écrit par toi pour \(auteur.autre.prenom)" : "Écrit par \(auteur.prenom) pour toi")
                        .font(.jubloLegende)
                        .foregroundStyle(auteur.couleur)
                }
            }
            .padding(.top, 8)

            Carte {
                Text(scenario.texte)
                    .font(.jubloCorps)
                    .foregroundStyle(.texte)
                    .textSelection(.enabled)
            }

            if scenario.destinataire == moi {
                if let luLe = scenario.luLe {
                    Label("Lu \(Formats.relatif(luLe))", systemImage: "checkmark.circle.fill")
                        .font(.jubloCorpsFort)
                        .foregroundStyle(.texteSecondaire)
                } else {
                    Button {
                        withAnimation { depot.marquerLu(scenario, par: moi) }
                    } label: {
                        Label("Marquer comme lu", systemImage: "checkmark.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.pilule)
                    Text("Une notification préviendra \(moi.autre.prenom).")
                        .font(.jubloLegende)
                        .foregroundStyle(.texteSecondaire)
                }
            } else {
                Text(scenario.luLe.map { "Lu par \(moi.autre.prenom) \(Formats.relatif($0))" } ?? "\(moi.autre.prenom) ne l'a pas encore lu.")
                    .font(.jubloLegende)
                    .foregroundStyle(.texteSecondaire)
            }
        }
        .navigationTitle("Scénario")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if scenario.auteur == moi {
                        Button("Modifier", systemImage: "pencil") { modification = true }
                    }
                    Button("Mettre à la corbeille", systemImage: "trash", role: .destructive) {
                        depot.supprimer(scenario, par: moi)
                        fermer()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .accessibilityLabel("Actions")
                }
            }
        }
        .sheet(isPresented: $modification) {
            FormulaireScenario(scenario: scenario)
        }
    }
}

/// Écriture ou modification d'un scénario.
struct FormulaireScenario: View {
    let scenario: Scenario?

    @Environment(Depot.self) private var depot
    @Environment(Identite.self) private var identite
    @State private var titre = ""
    @State private var texte = ""

    var body: some View {
        Formulaire(
            titre: scenario == nil ? "Nouveau scénario" : "Modifier le scénario",
            libelleEnregistrer: scenario == nil ? "Envoyer" : "Enregistrer",
            peutEnregistrer: Depot.texte(texte) != nil,
            enregistrer: enregistrer
        ) {
            Section {
                TextField("Titre", text: $titre)
            }
            Section {
                TextField("Raconte…", text: $texte, axis: .vertical)
                    .lineLimit(10...40)
            } footer: {
                if scenario == nil {
                    Text("Une notification discrète, qui ne dit rien du contenu, préviendra \(identite.membre.autre.prenom).")
                }
            }
        }
        .onAppear {
            guard let scenario, texte.isEmpty else { return }
            titre = scenario.titre
            texte = scenario.texte
        }
    }

    private func enregistrer() {
        if let scenario {
            depot.modifier(scenario) {
                $0.titre = Depot.texte(titre) ?? $0.titre
                $0.texte = Depot.texte(texte) ?? $0.texte
            }
        } else {
            depot.ecrireScenario(titre, texte: texte, par: identite.membre)
        }
    }
}
