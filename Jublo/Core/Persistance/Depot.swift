import Foundation
import OSLog
import SwiftData

/// Reçoit chaque changement fait par `Depot`, pour l'envoyer à CloudKit (`Synchronisation`).
@MainActor
protocol ObservateurChangements: AnyObject {
    func aModifie(_ modele: any Synchronisable)
    func aSupprime(_ modele: any Synchronisable)
    /// Ce qu'une écriture a changé dans une liste ou l'agenda, pour prévenir l'autre (`Signaux`).
    func aChange(_ changement: Changement)
}

/// Point d'entrée unique pour toutes les écritures locales.
///
/// Les vues lisent avec `@Query` mais ne modifient jamais un modèle elles-mêmes : chaque
/// changement est signalé à `observateur`, qui l'envoie à CloudKit.
@MainActor
@Observable
final class Depot {
    /// Durée de conservation dans la corbeille avant la purge.
    static let dureeCorbeille: TimeInterval = 30 * 24 * 60 * 60

    let contexte: ModelContext
    private let horloge: () -> Date
    @ObservationIgnored weak var observateur: (any ObservateurChangements)?

    init(contexte: ModelContext, horloge: @escaping () -> Date = { .now }) {
        self.contexte = contexte
        self.horloge = horloge
    }

    // MARK: - Listes

    /// Ajoute un élément à une liste. Renvoie nil si le titre est vide.
    /// `destinataire` ne compte que pour la wish list (par défaut : l'auteur).
    @discardableResult
    func ajouter(_ titre: String, a type: TypeListe, par membre: Membre, pour destinataire: Membre? = nil) -> ElementListe? {
        let titre = titre.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !titre.isEmpty else { return nil }
        let element = ElementListe(type: type, titre: titre, auteur: membre, pour: destinataire, le: horloge())
        contexte.insert(element)
        enregistrer()
        observateur?.aModifie(element)
        signaler(EtatAvantChangement.ajout(element))
        return element
    }

    /// Coche ou décoche un élément, en retenant qui l'a coché.
    func basculer(_ element: ElementListe, par membre: Membre) {
        let maintenant = horloge()
        let avant = EtatAvantChangement(element)
        element.estCoche.toggle()
        element.cocheLe = element.estCoche ? maintenant : nil
        element.cochePar = element.estCoche ? membre.rawValue : nil
        element.modifieLe = maintenant
        enregistrer()
        observateur?.aModifie(element)
        signaler(avant?.changement(vers: element))
    }

    /// Programme (ou retire, avec nil) le rappel d'un élément du pense-bête.
    func programmerRappel(_ date: Date?, pour element: ElementListe) {
        guard element.type == .penseBete || date == nil, element.rappelLe != date else { return }
        modifier(element) { $0.rappelLe = date }
    }

    // MARK: - Cagnotte

    @discardableResult
    func creerCagnotte(_ nom: String, objectifCentimes: Int? = nil, par membre: Membre) -> Cagnotte {
        let cagnotte = Cagnotte(nom: nom, objectifCentimes: objectifCentimes, auteur: membre, le: horloge())
        contexte.insert(cagnotte)
        enregistrer()
        observateur?.aModifie(cagnotte)
        return cagnotte
    }

    @discardableResult
    func verser(_ montantCentimes: Int, dans cagnotte: Cagnotte, par membre: Membre, note: String? = nil) -> Versement {
        let versement = Versement(montantCentimes: montantCentimes, note: note, auteur: membre, le: horloge())
        contexte.insert(versement)
        versement.cagnotte = cagnotte
        enregistrer()
        observateur?.aModifie(versement)
        return versement
    }

    /// Annule un versement : il reste dans l'historique mais sort du solde.
    func annuler(_ versement: Versement, par membre: Membre) {
        guard !versement.estAnnule else { return }
        let maintenant = horloge()
        versement.annuleLe = maintenant
        versement.annulePar = membre.rawValue
        versement.modifieLe = maintenant
        enregistrer()
        observateur?.aModifie(versement)
    }

    // MARK: - Agenda

    /// Ajoute un rendez-vous. Renvoie nil si le titre est vide.
    /// `concerne` : le membre concerné, ou nil pour les deux.
    @discardableResult
    func ajouterEvenement(
        _ titre: String, debut: Date, fin: Date? = nil, journeeEntiere: Bool = false,
        lieu: String? = nil, note: String? = nil, pour concerne: Membre? = nil,
        rappel: RappelEvenement? = nil, par membre: Membre
    ) -> Evenement? {
        guard let titre = Self.texte(titre) else { return nil }
        let evenement = Evenement(titre: titre, debut: debut, auteur: membre, le: horloge())
        evenement.fin = fin.map { max($0, debut) }
        evenement.journeeEntiere = journeeEntiere
        evenement.lieu = Self.texte(lieu)
        evenement.note = Self.texte(note)
        evenement.pourId = concerne?.rawValue
        evenement.rappelBrut = rappel?.adapte(journeeEntiere: journeeEntiere).rawValue
        return inserer(evenement)
    }

    // MARK: - Vacances envisagées

    @discardableResult
    func ajouterDestination(
        _ nom: String, quand: String? = nil, budgetCentimes: Int? = nil, note: String? = nil, par membre: Membre
    ) -> Destination? {
        guard let nom = Self.texte(nom) else { return nil }
        let destination = Destination(nom: nom, auteur: membre, le: horloge())
        destination.quand = Self.texte(quand)
        destination.budgetCentimes = budgetCentimes
        destination.note = Self.texte(note)
        return inserer(destination)
    }

    func changerStatut(_ statut: StatutDestination, de destination: Destination) {
        guard destination.statut != statut else { return }
        modifier(destination) { $0.statutBrut = statut.rawValue }
    }

    /// Rattache une cagnotte à un voyage, ou l'en détache avec nil.
    func rattacher(_ cagnotte: Cagnotte?, a destination: Destination) {
        guard destination.cagnotteId != cagnotte?.id else { return }
        modifier(destination) { $0.cagnotteId = cagnotte?.id }
    }

    /// Crée la cagnotte d'un voyage : son nom, et son budget pour objectif.
    @discardableResult
    func creerCagnotte(pour destination: Destination, par membre: Membre) -> Cagnotte {
        let cagnotte = creerCagnotte(destination.nom, objectifCentimes: destination.budgetCentimes, par: membre)
        rattacher(cagnotte, a: destination)
        return cagnotte
    }

    // MARK: - Sorties à tester

    @discardableResult
    func ajouterSortie(
        _ nom: String, categorie: CategorieSortie, lieu: String? = nil, lien: String? = nil,
        note: String? = nil, par membre: Membre
    ) -> Sortie? {
        guard let nom = Self.texte(nom) else { return nil }
        let sortie = Sortie(nom: nom, categorie: categorie, auteur: membre, le: horloge())
        sortie.lieu = Self.texte(lieu)
        sortie.lien = Self.texte(lien)
        sortie.note = Self.texte(note)
        return inserer(sortie)
    }

    /// Marque une sortie comme testée, ou la remet à tester.
    func basculerTestee(_ sortie: Sortie) {
        let maintenant = horloge()
        modifier(sortie) { $0.testeeLe = $0.testeeLe == nil ? maintenant : nil }
    }

    /// Note de 1 à 5 donnée par `membre` ; nil efface son avis.
    func donnerAvis(_ avis: Int?, sur element: some Suppressible & AvisDuCouple, par membre: Membre) {
        guard element.avis(de: membre) != avis else { return }
        modifier(element) { $0.definirAvis(avis, de: membre) }
    }

    // MARK: - Retards

    /// Note un retard. Renvoie nil si la durée n'est pas positive.
    @discardableResult
    func noterRetard(
        de retardataire: Membre, minutes: Int, motif: String? = nil, le date: Date? = nil, par membre: Membre
    ) -> Retard? {
        guard minutes > 0 else { return nil }
        let maintenant = horloge()
        let retard = Retard(retardataire: retardataire, minutes: minutes, survenuLe: date ?? maintenant, auteur: membre, le: maintenant)
        retard.motif = Self.texte(motif)
        return inserer(retard)
    }

    // MARK: - Ce mois-ci, j'aimerais que tu…

    /// Confie un souhait à l'autre pour le mois de `date` (par défaut, le mois en cours).
    /// Renvoie nil si le texte est vide.
    @discardableResult
    func confierSouhait(_ texte: String, pour date: Date? = nil, par membre: Membre) -> Souhait? {
        guard let texte = Self.texte(texte) else { return nil }
        let maintenant = horloge()
        let souhait = Souhait(texte: texte, mois: Souhait.cleMois(date ?? maintenant), auteur: membre, le: maintenant)
        return inserer(souhait)
    }

    /// Coche ou décoche un souhait réalisé.
    func basculerFait(_ souhait: Souhait) {
        let maintenant = horloge()
        modifier(souhait) { $0.faitLe = $0.faitLe == nil ? maintenant : nil }
    }

    // MARK: - Cochonneries

    /// Ajoute une envie à la liste de son auteur, avec ses photos (JPEG déjà préparés, voir
    /// `PiecesJointes.preparerPhoto`). Renvoie nil si le titre est vide.
    @discardableResult
    func ajouterEnvieCoquine(_ titre: String, liens: String? = nil, photos: [Data] = [], par membre: Membre) -> EnvieCoquine? {
        guard let titre = Self.texte(titre) else { return nil }
        let envie = EnvieCoquine(titre: titre, auteur: membre, le: horloge())
        envie.liens = Self.texte(liens)
        joindre(photos, a: envie.id, par: membre)
        return inserer(envie)
    }

    /// Ajoute des photos (JPEG) à une envie existante.
    func joindre(_ photos: [Data], a parent: UUID, par membre: Membre) {
        for photo in photos {
            let piece = PieceJointe(parent: parent, type: .photo, auteur: membre, le: horloge())
            do {
                try PiecesJointes.ecrire(photo, id: piece.id, type: .photo)
            } catch {
                journal.error("Photo non enregistrée : \(error)")
                continue
            }
            contexte.insert(piece)
            enregistrer()
            observateur?.aModifie(piece)
        }
    }

    /// Retire définitivement une pièce jointe (photo d'une envie), et son fichier.
    func retirer(_ piece: PieceJointe) {
        observateur?.aSupprime(piece)
        PiecesJointes.supprimer(id: piece.id, type: piece.type)
        contexte.delete(piece)
        enregistrer()
    }

    /// Coche ou décoche une envie réalisée.
    func basculerFaite(_ envie: EnvieCoquine) {
        let maintenant = horloge()
        modifier(envie) { $0.faitLe = $0.faitLe == nil ? maintenant : nil }
    }

    /// Écrit un scénario pour l'autre. Renvoie nil si le texte est vide.
    @discardableResult
    func ecrireScenario(_ titre: String, texte: String, par membre: Membre) -> Scenario? {
        guard let texte = Self.texte(texte) else { return nil }
        let scenario = Scenario(titre: Self.texte(titre) ?? "Sans titre", texte: texte, auteur: membre, le: horloge())
        return inserer(scenario)
    }

    /// Le destinataire a lu le scénario : l'auteur en est prévenu.
    func marquerLu(_ scenario: Scenario, par membre: Membre) {
        guard scenario.luLe == nil, scenario.destinataire == membre else { return }
        let maintenant = horloge()
        modifier(scenario) { $0.luLe = maintenant }
    }

    /// Ajoute une photo (JPEG préparé) ou une vidéo (fichier préparé) à la galerie, pour l'autre.
    @discardableResult
    func ajouterMedia(_ type: TypeMedia, donnees: Data? = nil, fichier: URL? = nil, par membre: Membre) throws -> MediaIntime {
        let maintenant = horloge()
        let media = MediaIntime(type: type, auteur: membre, le: maintenant)
        let piece = PieceJointe(parent: media.id, type: type, auteur: membre, le: maintenant)
        if let donnees {
            try PiecesJointes.ecrire(donnees, id: piece.id, type: type)
        } else if let fichier {
            try PiecesJointes.copier(fichier, id: piece.id, type: type)
        } else {
            throw ErreurPieceJointe.illisible
        }
        contexte.insert(piece)
        enregistrer()
        observateur?.aModifie(piece)
        return inserer(media)
    }

    /// Le destinataire a vu la photo ou la vidéo : l'auteur en est prévenu.
    func marquerVu(_ media: MediaIntime, par membre: Membre) {
        guard media.luLe == nil, media.destinataire == membre else { return }
        let maintenant = horloge()
        modifier(media) { $0.luLe = maintenant }
    }

    /// Pièces jointes d'une envie ou d'un média, de la plus ancienne à la plus récente.
    func piecesJointes(de parent: UUID) -> [PieceJointe] {
        lire(FetchDescriptor(predicate: PieceJointe.de(parent), sortBy: [SortDescriptor(\.creeLe)]))
    }

    // MARK: - Modification

    /// Modifie un élément (formulaires d'édition, avis, statuts) : la date de modification
    /// avance, puis le changement est enregistré et envoyé.
    func modifier<Modele: Suppressible>(_ element: Modele, _ changement: (Modele) -> Void) {
        let avant = EtatAvantChangement(element)
        changement(element)
        element.modifieLe = horloge()
        enregistrer()
        observateur?.aModifie(element)
        signaler(avant?.changement(vers: element))
    }

    /// Texte nettoyé de ses espaces, ou nil s'il est vide.
    static func texte(_ texte: String?) -> String? {
        guard let propre = texte?.trimmingCharacters(in: .whitespacesAndNewlines), !propre.isEmpty else { return nil }
        return propre
    }

    // MARK: - Corbeille

    /// Met un élément à la corbeille.
    func supprimer(_ element: some Suppressible, par membre: Membre) {
        guard element.supprimeLe == nil else { return }
        let maintenant = horloge()
        let avant = EtatAvantChangement(element)
        element.supprimeLe = maintenant
        element.supprimePar = membre.rawValue
        element.modifieLe = maintenant
        enregistrer()
        observateur?.aModifie(element)
        signaler(avant?.changement(vers: element))
    }

    /// Sort un élément de la corbeille.
    func restaurer(_ element: some Suppressible) {
        guard element.supprimeLe != nil else { return }
        element.supprimeLe = nil
        element.supprimePar = nil
        element.modifieLe = horloge()
        enregistrer()
        observateur?.aModifie(element)
    }

    /// Éléments de la corbeille, du plus récemment supprimé au plus ancien.
    /// Chaque nouveau type `Suppressible` doit être ajouté ici.
    func elementsDansLaCorbeille() -> [any Suppressible] {
        var elements: [any Suppressible] = []
        elements += lire(FetchDescriptor<ElementListe>(predicate: #Predicate { $0.supprimeLe != nil }))
            .map { $0 as any Suppressible }
        elements += lire(FetchDescriptor<Cagnotte>(predicate: #Predicate { $0.supprimeLe != nil }))
            .map { $0 as any Suppressible }
        elements += lire(FetchDescriptor<Evenement>(predicate: #Predicate { $0.supprimeLe != nil }))
            .map { $0 as any Suppressible }
        elements += lire(FetchDescriptor<Destination>(predicate: #Predicate { $0.supprimeLe != nil }))
            .map { $0 as any Suppressible }
        elements += lire(FetchDescriptor<Sortie>(predicate: #Predicate { $0.supprimeLe != nil }))
            .map { $0 as any Suppressible }
        elements += lire(FetchDescriptor<Retard>(predicate: #Predicate { $0.supprimeLe != nil }))
            .map { $0 as any Suppressible }
        elements += lire(FetchDescriptor<Souhait>(predicate: #Predicate { $0.supprimeLe != nil }))
            .map { $0 as any Suppressible }
        elements += lire(FetchDescriptor<EnvieCoquine>(predicate: #Predicate { $0.supprimeLe != nil }))
            .map { $0 as any Suppressible }
        elements += lire(FetchDescriptor<Scenario>(predicate: #Predicate { $0.supprimeLe != nil }))
            .map { $0 as any Suppressible }
        elements += lire(FetchDescriptor<MediaIntime>(predicate: #Predicate { $0.supprimeLe != nil }))
            .map { $0 as any Suppressible }
        return elements.sorted { ($0.supprimeLe ?? .distantPast) > ($1.supprimeLe ?? .distantPast) }
    }

    /// Supprime définitivement les éléments mis à la corbeille depuis plus de 30 jours,
    /// sauf ceux qui ne sont pas purgeables. Les versements, qui ne sont pas
    /// `Suppressible`, ne sont jamais concernés. Les pièces jointes partent avec leur parent.
    @discardableResult
    func purger() -> Int {
        let limite = horloge().addingTimeInterval(-Self.dureeCorbeille)
        let aPurger = elementsDansLaCorbeille().filter { element in
            guard let supprimeLe = element.supprimeLe else { return false }
            return supprimeLe < limite && element.estPurgeable
        }
        for element in aPurger {
            for piece in piecesJointes(de: element.id) {
                observateur?.aSupprime(piece)
                PiecesJointes.supprimer(id: piece.id, type: piece.type)
                contexte.delete(piece)
            }
            observateur?.aSupprime(element)
            contexte.delete(element)
        }
        if !aPurger.isEmpty {
            enregistrer()
        }
        return aPurger.count
    }

    /// Date à laquelle un élément de la corbeille sera purgé.
    static func datePurge(de element: some Suppressible) -> Date? {
        element.supprimeLe?.addingTimeInterval(dureeCorbeille)
    }

    // MARK: - Privé

    private func inserer<Modele: Synchronisable>(_ modele: Modele) -> Modele {
        contexte.insert(modele)
        enregistrer()
        observateur?.aModifie(modele)
        signaler(EtatAvantChangement.ajout(modele))
        return modele
    }

    private func signaler(_ changement: Changement?) {
        if let changement {
            observateur?.aChange(changement)
        }
    }

    private func lire<Modele: PersistentModel>(_ descripteur: FetchDescriptor<Modele>) -> [Modele] {
        do {
            return try contexte.fetch(descripteur)
        } catch {
            journal.error("Lecture impossible : \(error)")
            return []
        }
    }

    private func enregistrer() {
        do {
            try contexte.save()
        } catch {
            journal.error("Enregistrement impossible : \(error)")
        }
    }
}

private let journal = Logger(subsystem: "com.pmassereyes.jublo", category: "Depot")
