import Foundation
import GhosttyTheme
import XCTest
@testable import Fantasma

final class ThemeCatalogTests: XCTestCase {
    private let catalog = ThemeCatalog.bundled

    func testEngineShipsItsThemes() {
        XCTAssertGreaterThan(GhosttyThemeCatalog.allThemes.count, 400)
    }

    func testNamesMatchWithoutRegardToCaseOrSpacing() {
        for name in ["Catppuccin Mocha", "catppuccin mocha", "  CATPPUCCIN   Mocha "] {
            XCTAssertEqual(catalog.resolve(name).name, "Catppuccin Mocha", name)
        }
    }

    func testAnUnknownNameShowsDraculaAndSuggestsCloseNames() {
        XCTAssertEqual(catalog.resolve("Solarized Light").name, "Dracula")
        XCTAssertEqual(catalog.suggestions(for: "Solarized Light").first, "iTerm2 Solarized Light")
        XCTAssertEqual(catalog.suggestions(for: "GruvboxDark").first, "Gruvbox Dark")
        XCTAssertEqual(catalog.suggestions(for: "Drakula").first, "Dracula")
        XCTAssertEqual(catalog.suggestions(for: "Tokyo").count, 3)
        XCTAssertEqual(catalog.suggestions(for: "zzzzqqq"), [])
        XCTAssertEqual(catalog.suggestions(for: " "), [])
    }

    func testAnExactNameWinsOverOneThatOnlyDiffersInCase() {
        let upper = GhosttyThemeDefinition(name: "Night Owl", background: "000000", foreground: "ffffff")
        let lower = GhosttyThemeDefinition(name: "night owl", background: "111111", foreground: "ffffff")
        for catalog in [ThemeCatalog([upper, lower]), ThemeCatalog([lower, upper])] {
            XCTAssertEqual(catalog.theme(named: "night owl"), lower)
            XCTAssertEqual(catalog.theme(named: "Night Owl"), upper)
            XCTAssertEqual(catalog.theme(named: "NIGHT OWL"), upper)
        }
    }

    func testSearchListsEverythingForABlankQueryAndPutsPrefixesFirst() {
        XCTAssertEqual(catalog.search(" ").count, catalog.themes.count)
        XCTAssertEqual(catalog.search("NORD").first?.name, "Nord")
        XCTAssertEqual(catalog.search("light").first.map { $0.name.lowercased().hasPrefix("light") }, true)
        XCTAssertEqual(catalog.search("no such theme"), [])
    }

    func testAnImportedPairResolvesBothSides() throws {
        let (fantasma, ghostty) = try makeConfigs(ghostty: "theme = light:rose pine dawn,dark:Rose  Pine\n")
        let result = FantasmaConfigLoader.loadWithDiagnostics(path: fantasma, ghosttyPath: ghostty)
        XCTAssertEqual(result.diagnostics, [])
        XCTAssertEqual(catalog.resolve(try XCTUnwrap(result.config.themeLight)).name, "Rose Pine Dawn")
        XCTAssertEqual(catalog.resolve(try XCTUnwrap(result.config.themeDark)).name, "Rose Pine")
    }

    func testUnknownNamesAreReportedOncePerKeyWithTheirLine() throws {
        let (fantasma, ghostty) = try makeConfigs(
            fantasma: "font_size = 14\ntheme_light = Solarized Light\n",
            ghostty: "theme = light:Nope Nope Nope,dark:zzzzqqq\n"
        )
        let result = FantasmaConfigLoader.loadWithDiagnostics(path: fantasma, ghosttyPath: ghostty)
        XCTAssertEqual(result.diagnostics.map(\.kind), [.unknownTheme, .unknownTheme])
        XCTAssertEqual(result.diagnostics.map(\.key), ["theme_light", "theme_dark"])
        XCTAssertEqual(result.diagnostics.map(\.line), [2, nil])
        XCTAssertEqual(
            result.diagnostics.last?.message,
            "Ghostty config: unknown theme 'zzzzqqq' for 'theme_dark', using Dracula"
        )
        // The written value stays, so saving Settings can't rewrite it.
        XCTAssertEqual(result.config.themeLight, "Solarized Light")
    }

    func testAnOverriddenGhosttyThemeIsNotReported() throws {
        let (fantasma, ghostty) = try makeConfigs(fantasma: "theme = Nord\n", ghostty: "theme = My Own Theme\n")
        XCTAssertEqual(FantasmaConfigLoader.loadWithDiagnostics(path: fantasma, ghosttyPath: ghostty).diagnostics, [])
    }

    func testEveryDocumentedThemeNameExists() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let docs = root.appendingPathComponent("docs")
        let pages = try FileManager.default.contentsOfDirectory(at: docs, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "md" } + [root.appendingPathComponent("README.md")]
        let texts = try pages.map { try String(contentsOf: $0, encoding: .utf8) }
            + [FantasmaConfigLoader.defaultTemplateText()]
        let pattern = try NSRegularExpression(pattern: #"\btheme(?:_light|_dark)? = "?([A-Za-z0-9][^"`\n]*)"#)
        var names: [String] = []
        for text in texts {
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                names.append(String(text[try XCTUnwrap(Range(match.range(at: 1), in: text))]))
            }
        }
        XCTAssertGreaterThanOrEqual(names.count, 5, "the pattern no longer finds the documented names")
        for name in names {
            XCTAssertNotNil(catalog.theme(named: name), "'\(name)' is not a bundled theme")
        }
    }

    private func makeConfigs(fantasma: String = "", ghostty: String) throws -> (fantasma: String, ghostty: String) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let paths = (dir.appendingPathComponent("fantasma.conf"), dir.appendingPathComponent("ghostty.conf"))
        try fantasma.write(to: paths.0, atomically: true, encoding: .utf8)
        try ghostty.write(to: paths.1, atomically: true, encoding: .utf8)
        return (paths.0.path, paths.1.path)
    }
}
