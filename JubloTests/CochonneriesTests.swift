import CloudKit
import Foundation
import SwiftData
import Testing
@testable import Jublo

/// Cochonneries : envies, scénarios, galerie et pièces jointes (schéma V6).
@MainActor
struct CochonneriesTests {
    let banc: Banc
    let espion = ObservateurEspion()
    let zone = CKRecordZone.ID(zoneName: "Jublo", ownerName: CKCurrentUserDefaultName)
    let photo = Data([0xFF, 0xD8, 0xFF, 0xD9])

    init() throws {
        banc = try Banc()
        banc.depot.observateur = espion
    }

    private var miroir: MiroirLocal { MiroirLocal(contexte: banc.conteneur.mainContext) }

    @Test func uneEnvieGardeSesPhotosEtSesLiens() throws {
        let envie = try #require(banc.depot.ajouterEnvieCoquine(
            "  Tenue  ", liens: "exemple.fr/a\n\nhttps://exemple.fr/b", photos: [photo, photo], par: .julie
        ))
        let pieces = banc.depot.piecesJointes(de: envie.id)

        #expect(envie.titre == "Tenue")
        #expect(envie.auteur == .julie)
        #expect(envie.listeLiens.map(\.absoluteString) == ["https://exemple.fr/a", "https://exemple.fr/b"])
        #expect(pieces.count == 2)
        #expect(pieces.allSatisfy { $0.fichierPresent && $0.parentId == envie.id })
        #expect(Set(espion.modifies) == Set(pieces.map(\.id) + [envie.id]))
        // Pas de notification pour les envies.
        #expect(espion.changements.isEmpty)
        #expect(banc.depot.ajouterEnvieCoquine("  ", par: .julie) == nil)
    }

    @Test func laPurgeEmporteLesPiecesJointesEtLeursFichiers() throws {
        let envie = try #require(banc.depot.ajouterEnvieCoquine("Tenue", photos: [photo], par: .pablo))
        let piece = try #require(banc.depot.piecesJointes(de: envie.id).first)
        let fichier = piece.fichier
        banc.depot.supprimer(envie, par: .pablo)
        #expect(banc.depot.elementsDansLaCorbeille().count == 1)

        banc.avancer(jours: 31)
        #expect(banc.depot.purger() == 1)

        #expect(try banc.tous(PieceJointe.self).isEmpty)
        #expect(!PiecesJointes.existe(fichier))
        #expect(espion.supprimes.contains(piece.id))
    }

    @Test func unScenarioPrevientLAutrePuisSonAuteurQuandIlEstLu() throws {
        let scenario = try #require(banc.depot.ecrireScenario("", texte: "Il était une fois", par: .pablo))
        #expect(scenario.titre == "Sans titre")
        #expect(scenario.destinataire == .julie)

        // Seul le destinataire peut le marquer comme lu.
        banc.depot.marquerLu(scenario, par: .pablo)
        #expect(!scenario.estLu)
        banc.depot.marquerLu(scenario, par: .julie)
        banc.depot.marquerLu(scenario, par: .julie)
        #expect(scenario.estLu)

        let rubriques = espion.changements.map { Signaux.rubrique($0, maintenant: banc.maintenant) }
        #expect(rubriques == [.scenario, .scenarioLu])
    }

    @Test func unMediaDeLaGaleriePrevientLAutrePuisSonAuteurQuandIlEstVu() throws {
        let media = try banc.depot.ajouterMedia(.photo, donnees: photo, par: .julie)
        let piece = try #require(banc.depot.piecesJointes(de: media.id).first)
        #expect(piece.fichierPresent)
        #expect(media.destinataire == .pablo)

        banc.depot.marquerVu(media, par: .julie)
        #expect(!media.estVu)
        banc.depot.marquerVu(media, par: .pablo)
        #expect(media.estVu)

        let rubriques = espion.changements.map { Signaux.rubrique($0, maintenant: banc.maintenant) }
        #expect(rubriques == [.media, .mediaVu])
        #expect(throws: ErreurPieceJointe.self) { try banc.depot.ajouterMedia(.video, par: .julie) }
    }

    @Test func lesNouveauxTypesVontALaCorbeille() throws {
        let envie = try #require(banc.depot.ajouterEnvieCoquine("Tenue", par: .pablo))
        let scenario = try #require(banc.depot.ecrireScenario("Titre", texte: "Texte", par: .pablo))
        let media = try banc.depot.ajouterMedia(.video, donnees: photo, par: .pablo)
        banc.depot.supprimer(envie, par: .pablo)
        banc.depot.supprimer(scenario, par: .pablo)
        banc.depot.supprimer(media, par: .julie)

        let libelles = Set(banc.depot.elementsDansLaCorbeille().map(\.libelleType))
        #expect(libelles == ["Cochonneries", "Scénario", "Galerie"])
        #expect(media.titreAffiche == "Vidéo")
    }

    // MARK: - Synchronisation

    @Test func unScenarioFaitLAllerRetourChiffre() throws {
        let scenario = try #require(banc.depot.ecrireScenario("Titre", texte: "Secret", par: .julie))
        banc.depot.marquerLu(scenario, par: .pablo)
        let enregistrement = miroir.enregistrement(pour: scenario, zone: zone)

        #expect(enregistrement.recordType == "Scenario")
        #expect(enregistrement["texte"] == nil)
        #expect(enregistrement.encryptedValues["texte"] as? String == "Secret")

        let autre = try Banc()
        MiroirLocal(contexte: autre.conteneur.mainContext).appliquer([enregistrement])
        let recu = try #require(autre.tous(Scenario.self).first)
        #expect(recu.id == scenario.id)
        #expect(recu.texte == "Secret")
        #expect(recu.auteur == .julie)
        #expect(recu.luLe == scenario.luLe)
    }

    @Test func unePieceJointeArriveAvecSonFichier() throws {
        let envie = try #require(banc.depot.ajouterEnvieCoquine("Tenue", photos: [photo], par: .pablo))
        let piece = try #require(banc.depot.piecesJointes(de: envie.id).first)
        let enregistrement = miroir.enregistrement(pour: piece, zone: zone)
        let asset = try #require(enregistrement["fichier"] as? CKAsset)
        #expect(asset.fileURL == piece.fichier)

        // L'autre iPhone reçoit le fichier dans un dossier temporaire : il est copié.
        let recu = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).jpg")
        try FileManager.default.copyItem(at: piece.fichier, to: recu)
        PiecesJointes.supprimer(id: piece.id, type: .photo)
        enregistrement["fichier"] = CKAsset(fileURL: recu)
        let autre = try Banc()
        MiroirLocal(contexte: autre.conteneur.mainContext).appliquer([enregistrement])

        let copie = try #require(autre.tous(PieceJointe.self).first)
        #expect(copie.parentId == envie.id)
        #expect(copie.fichierPresent)
        #expect(try Data(contentsOf: copie.fichier) == photo)

        // Effacée sur le serveur : le fichier part aussi.
        MiroirLocal(contexte: autre.conteneur.mainContext).supprimer([enregistrement.recordID])
        #expect(try autre.tous(PieceJointe.self).isEmpty)
        #expect(!PiecesJointes.existe(copie.fichier))
    }

    /// Un appareil qui n'a pas le fichier n'efface jamais celui du serveur.
    @Test func leFichierNEstJointQueSIlEstLa() throws {
        let envie = try #require(banc.depot.ajouterEnvieCoquine("Tenue", photos: [photo], par: .pablo))
        let piece = try #require(banc.depot.piecesJointes(de: envie.id).first)
        let neuf = CKRecord(recordType: "PieceJointe", recordID: CKRecord.ID(recordName: piece.id.uuidString, zoneID: zone))
        piece.remplir(neuf)
        #expect(neuf["fichier"] is CKAsset)

        PiecesJointes.supprimer(id: piece.id, type: .photo)
        let sansFichier = CKRecord(recordType: "PieceJointe", recordID: neuf.recordID)
        piece.remplir(sansFichier)
        #expect(sansFichier["fichier"] == nil)
    }

    /// Build 74 : un dossier au nom avec espace (« Application Support ») faisait croire le
    /// fichier absent, et les pièces partaient sans lui.
    @Test func unFichierEstTrouveMalgreLEspaceDuDossier() throws {
        #expect(PiecesJointes.dossier.path(percentEncoded: false).contains(" "))
        let envie = try #require(banc.depot.ajouterEnvieCoquine("Tenue", photos: [photo], par: .pablo))
        let piece = try #require(banc.depot.piecesJointes(de: envie.id).first)
        #expect(piece.fichierPresent)
        #expect(miroir.piecesAvecFichier().map(\.id) == [piece.id])
        #expect(miroir.enregistrement(pour: piece, zone: zone)["fichier"] is CKAsset)
    }

    @Test func lesPiecesARenvoyerSortentDeLaListeUneFoisParties() throws {
        let stockage = try #require(UserDefaults(suiteName: "tests-pieces-\(UUID().uuidString)"))
        let (une, autre) = (UUID(), UUID())
        PiecesJointes.marquerARenvoyer([une, autre], stockage: stockage)
        PiecesJointes.marquerARenvoyer([une], stockage: stockage)
        #expect(PiecesJointes.doitRenvoyer(une, stockage: stockage))

        PiecesJointes.renvoyee(une, stockage: stockage)
        #expect(!PiecesJointes.doitRenvoyer(une, stockage: stockage))
        #expect(PiecesJointes.doitRenvoyer(autre, stockage: stockage))
    }

    @Test func leMiroirConnaitLesNouveauxTypes() throws {
        let envie = try #require(banc.depot.ajouterEnvieCoquine("Tenue", photos: [photo], par: .pablo))
        let scenario = try #require(banc.depot.ecrireScenario("Titre", texte: "Texte", par: .pablo))
        let media = try banc.depot.ajouterMedia(.photo, donnees: photo, par: .pablo)

        let ids = Set(miroir.tousLesModeles().map(\.id))
        #expect(ids.isSuperset(of: [envie.id, scenario.id, media.id]))
        #expect(ids.count == 5)
        #expect(miroir.modele(scenario.id, type: nil) is Scenario)
        #expect(miroir.modele(media.id, type: "MediaIntime") is MediaIntime)
    }

    // MARK: - Confidentialité

    @Test func lAssistantNeVoitRienDesCochonneries() throws {
        _ = banc.depot.ecrireScenario("Titre discret", texte: "Texte très privé", par: .pablo)
        _ = banc.depot.ajouterEnvieCoquine("Envie très privée", par: .julie)
        let consignes = ContexteAssistant.consignes(
            pour: .pablo, donnees: .lire(dans: banc.conteneur.mainContext), maintenant: banc.maintenant
        )

        #expect(!consignes.contains("Texte très privé"))
        #expect(!consignes.contains("Titre discret"))
        #expect(!consignes.contains("Envie très privée"))
    }

    @Test func lesNotificationsNeDisentRienDuContenu() {
        #expect(Signaux.titre(.scenario) == "Jublo")
        #expect(Signaux.texte(.scenario, de: .julie) == "Julie t'a écrit un scénario")
        #expect(Signaux.texte(.scenarioLu, de: .pablo) == "Pablo a lu ton scénario")
        #expect(Signaux.texte(.media, de: .julie) == "Julie t'a laissé une surprise")
        #expect(Signaux.texte(.mediaVu, de: .julie) == "Julie a vu ta surprise")
        #expect(Signaux.typeEnregistrement(.mediaVu, pour: .julie) == "SignalMediaVuPourJulie")
    }

    @Test func toucherLaNotificationOuvreLOngletDesCochonneries() {
        let navigation = Navigation(onglet: .accueil)
        navigation.ouvrir(Signaux.ecran(.scenarioLu))
        #expect(navigation.onglet == .nous)
        #expect(navigation.cochonneriesDemandee == .scenarios)

        navigation.ouvrir(Signaux.ecran(.media))
        #expect(navigation.cochonneriesDemandee == .galerie)

        navigation.ouvrir(Signaux.ecran(.courses))
        #expect(navigation.cochonneriesDemandee == nil)
    }

    @Test func leCodeDeLaGalerieFaitQuatreChiffres() {
        #expect(CodeGalerie.estValide("0429"))
        #expect(!CodeGalerie.estValide("042"))
        #expect(!CodeGalerie.estValide("04a9"))
        #expect(!CodeGalerie.estValide("٠١٢٣"))
    }
}

@MainActor
struct MigrationV6Tests {
    @Test func uneBaseV5GardeSesDonneesEtGagneLesCochonneries() throws {
        let dossier = FileManager.default.temporaryDirectory.appending(path: "jublo-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dossier) }
        let url = dossier.appending(path: "jublo.store")
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)

        do {
            let schemaV5 = Schema(versionedSchema: SchemaV5.self)
            let v5 = try ModelContainer(
                for: schemaV5,
                configurations: [ModelConfiguration(schema: schemaV5, url: url, cloudKitDatabase: .none)]
            )
            let contexte = v5.mainContext
            let element = SchemaV5.ElementListe(type: .penseBete, titre: "Plombier", auteur: .julie, le: date)
            element.rappelLe = date
            contexte.insert(element)
            contexte.insert(SchemaV4.Retard(retardataire: .pablo, minutes: 12, survenuLe: date, auteur: .julie, le: date))
            try contexte.save()
        }

        let v6 = try Persistance.conteneur(url: url)
        let contexte = v6.mainContext
        let element = try #require(try contexte.fetch(FetchDescriptor<ElementListe>()).first)
        #expect(element.titre == "Plombier")
        #expect(element.rappelLe == date)
        #expect(try contexte.fetchCount(FetchDescriptor<Retard>()) == 1)
        #expect(try contexte.fetchCount(FetchDescriptor<Scenario>()) == 0)

        let depot = Depot(contexte: contexte, horloge: { date })
        let scenario = try #require(depot.ecrireScenario("Titre", texte: "Texte", par: .julie))
        #expect(try contexte.fetch(FetchDescriptor<Scenario>()).first?.id == scenario.id)
    }
}
