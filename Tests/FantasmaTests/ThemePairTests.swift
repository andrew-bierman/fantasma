import XCTest
@testable import Fantasma

final class ThemePairTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("fantasma-theme-pair-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let scratch {
            try? FileManager.default.removeItem(at: scratch)
        }
    }

    // MARK: - Resolver rules

    func testUnsetPairFallsBackToThemeForBothAppearances() {
        XCTAssertEqual(
            ThemePair.effectiveName(theme: "Dracula", light: nil, dark: nil, isDarkAppearance: false),
            "Dracula"
        )
        XCTAssertEqual(
            ThemePair.effectiveName(theme: "Dracula", light: nil, dark: nil, isDarkAppearance: true),
            "Dracula"
        )
    }

    func testDarkSideWinsOnDarkAppearance() {
        XCTAssertEqual(
            ThemePair.effectiveName(theme: "Dracula", light: "Solarized Light", dark: "Solarized Dark", isDarkAppearance: true),
            "Solarized Dark"
        )
    }

    func testLightSideWinsOnLightAppearance() {
        XCTAssertEqual(
            ThemePair.effectiveName(theme: "Dracula", light: "Solarized Light", dark: "Solarized Dark", isDarkAppearance: false),
            "Solarized Light"
        )
    }

    func testOnlyLightSetCoversLightAndFallsBackOnDark() {
        XCTAssertEqual(
            ThemePair.effectiveName(theme: "Dracula", light: "Solarized Light", dark: nil, isDarkAppearance: false),
            "Solarized Light"
        )
        XCTAssertEqual(
            ThemePair.effectiveName(theme: "Dracula", light: "Solarized Light", dark: nil, isDarkAppearance: true),
            "Dracula"
        )
    }

    func testOnlyDarkSetCoversDarkAndFallsBackOnLight() {
        XCTAssertEqual(
            ThemePair.effectiveName(theme: "Dracula", light: nil, dark: "Solarized Dark", isDarkAppearance: true),
            "Solarized Dark"
        )
        XCTAssertEqual(
            ThemePair.effectiveName(theme: "Dracula", light: nil, dark: "Solarized Dark", isDarkAppearance: false),
            "Dracula"
        )
    }

    func testBlankAndWhitespaceSidesFallBackToThemeAndTrimValidSides() {
        XCTAssertEqual(
            ThemePair.effectiveName(theme: "Dracula", light: "", dark: "   ", isDarkAppearance: false),
            "Dracula"
        )
        XCTAssertEqual(
            ThemePair.effectiveName(theme: "Dracula", light: "  \n\t ", dark: "\r\n", isDarkAppearance: true),
            "Dracula"
        )
        XCTAssertEqual(
            ThemePair.effectiveName(theme: "Dracula", light: "  Solarized Light \n", dark: nil, isDarkAppearance: false),
            "Solarized Light"
        )
        XCTAssertEqual(
            ThemePair.effectiveName(theme: "Dracula", light: nil, dark: "\tSolarized Dark  ", isDarkAppearance: true),
            "Solarized Dark"
        )
    }

    // MARK: - Config keys

    func testPairKeysParse() {
        let path = writeTemp("""
        theme = Dracula
        theme_light = Solarized Light
        theme_dark = Solarized Dark
        """)
        let config = FantasmaConfigLoader.load(path: path, ghosttyPath: missingPath())
        XCTAssertEqual(config.theme, "Dracula")
        XCTAssertEqual(config.themeLight, "Solarized Light")
        XCTAssertEqual(config.themeDark, "Solarized Dark")
    }

    func testPairKeysDefaultToNil() {
        XCTAssertNil(FantasmaConfig().themeLight)
        XCTAssertNil(FantasmaConfig().themeDark)
    }

    func testEmptyPairValuesAreDropped() {
        let path = writeTemp("""
        theme = Dracula
        theme_light = ""
        theme_dark =
        """)
        let config = FantasmaConfigLoader.load(path: path, ghosttyPath: missingPath())
        XCTAssertNil(config.themeLight)
        XCTAssertNil(config.themeDark)
    }

    func testGhosttyDashCasePairKeysNormalize() {
        // keyNormalize is applied to every parsed key, so dash-case
        // spellings land on the same fields.
        let path = writeTemp("""
        theme-light = Solarized Light
        theme-dark = Solarized Dark
        """)
        let config = FantasmaConfigLoader.load(path: path, ghosttyPath: missingPath())
        XCTAssertEqual(config.themeLight, "Solarized Light")
        XCTAssertEqual(config.themeDark, "Solarized Dark")
    }

    private func writeTemp(_ text: String, name: String = "fantasma-test-\(UUID().uuidString).conf") -> String {
        let url = scratch.appendingPathComponent(name)
        try? text.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    private func missingPath(_ name: String = "missing-ghostty-\(UUID().uuidString).conf") -> String {
        scratch.appendingPathComponent(name).path
    }
}
