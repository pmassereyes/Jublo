import XCTest

/// Cochonneries sur une base vierge : une envie, un scénario, et la galerie derrière son code.
/// Le test ne choisit jamais de code : il vérifie seulement que la galerie est verrouillée.
final class ParcoursCochonneriesTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testEnvieScenarioEtGalerieVerrouillee() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-baseEnMemoire", "-onglet", "nous", "-membreCourant", "pablo",
            "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR",
        ]
        app.launch()

        let carte = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Cochonneries")).firstMatch
        for _ in 0..<5 where !carte.isHittable {
            app.swipeUp()
        }
        carte.tap()

        // Envies
        app.buttons["Ajouter une envie"].tap()
        let titre = app.textFields["Ce que tu aimerais"]
        XCTAssertTrue(titre.waitForExistence(timeout: 2))
        titre.tap()
        titre.typeText("Une tenue")
        app.navigationBars.buttons["Enregistrer"].tap()
        XCTAssertTrue(app.staticTexts["Une tenue"].waitForExistence(timeout: 2))
        capturer(app, "cochonneries-envies")

        // Scénarios
        app.buttons["Scénarios"].tap()
        app.buttons["Écrire un scénario pour Julie"].tap()
        let texte = app.textFields["Raconte…"]
        XCTAssertTrue(texte.waitForExistence(timeout: 2))
        app.textFields["Titre"].tap()
        app.textFields["Titre"].typeText("Ce soir")
        texte.tap()
        texte.typeText("Un texte")
        app.navigationBars.buttons["Envoyer"].tap()
        XCTAssertTrue(app.staticTexts["Ce soir"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Pas encore lu")).firstMatch.exists)
        capturer(app, "cochonneries-scenarios")

        // Galerie : verrouillée, création ou saisie du code.
        app.buttons["Galerie"].tap()
        let verrou = app.staticTexts["Galerie verrouillée"].waitForExistence(timeout: 2)
            || app.staticTexts["Choisis un code à 4 chiffres"].exists
        XCTAssertTrue(verrou)
        capturer(app, "cochonneries-galerie")
    }

    private func capturer(_ app: XCUIApplication, _ nom: String) {
        let piece = XCTAttachment(screenshot: app.screenshot())
        piece.name = nom
        piece.lifetime = .keepAlways
        add(piece)
    }
}
