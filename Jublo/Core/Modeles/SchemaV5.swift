import SwiftData

/// Version 5 (figée) : rappels (`ElementListe.rappelLe` pour le pense-bête, `Evenement.rappelBrut` pour
/// l'agenda) et cagnotte d'un voyage (`Destination.cagnotteId`).
/// Les autres modèles sont inchangés et restent déclarés dans leur version.
///
/// Contraintes CloudKit : propriétés optionnelles ou avec valeur par défaut, pas de
/// `@Attribute(.unique)`, relations optionnelles.
enum SchemaV5: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(5, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [
            ElementListe.self, SchemaV1.Cagnotte.self, SchemaV1.Versement.self,
            SchemaV3.MetadonneesSync.self,
            Evenement.self, Destination.self, SchemaV4.Sortie.self, SchemaV4.Retard.self,
            SchemaV4.Souhait.self,
        ]
    }
}
