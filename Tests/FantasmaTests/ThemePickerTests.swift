import AppKit
import GhosttyTheme
import SwiftUI
import XCTest
@testable import Fantasma

final class ThemePickerTests: XCTestCase {
    private let sampleCatalog = ThemeCatalog([
        GhosttyThemeDefinition(name: "Tokyo Night Storm", background: "24283b", foreground: "c0caf5"),
        GhosttyThemeDefinition(name: "Nord", background: "2e3440", foreground: "d8dee9"),
        GhosttyThemeDefinition(name: "Catppuccin Mocha", background: "1e1e2e", foreground: "cdd6f4"),
        GhosttyThemeDefinition(name: "Dracula", background: "282a36", foreground: "f8f8f2"),
        GhosttyThemeDefinition(name: "Tokyo Night", background: "1a1b26", foreground: "c0caf5"),
    ])

    func testInitialHighlightResolvesCaseInsensitiveNameAndNilForUnknown() {
        XCTAssertEqual(ThemeListState(current: "nord", catalog: sampleCatalog).highlighted, "Nord")
        XCTAssertEqual(ThemeListState(current: "  tokyo   night ", catalog: sampleCatalog).highlighted, "Tokyo Night")
        XCTAssertNil(ThemeListState(current: "No Such Theme", catalog: sampleCatalog).highlighted)
    }

    func testUpdateQueryFiltersCatalogAndUpdatesHighlight() {
        var state = ThemeListState(current: "Nord", catalog: sampleCatalog)
        XCTAssertEqual(state.filteredThemes.count, 5)

        state.updateQuery("tokyo")
        XCTAssertEqual(state.filteredThemes.map(\.name), ["Tokyo Night", "Tokyo Night Storm"])
        XCTAssertEqual(state.highlighted, "Tokyo Night")

        state.updateQuery("storm")
        XCTAssertEqual(state.filteredThemes.map(\.name), ["Tokyo Night Storm"])
        XCTAssertEqual(state.highlighted, "Tokyo Night Storm")

        state.updateQuery("zzzz")
        XCTAssertEqual(state.filteredThemes, [])
        XCTAssertNil(state.highlighted)

        state.updateQuery("   ")
        XCTAssertEqual(state.filteredThemes.count, 5)
        XCTAssertEqual(state.highlighted, "Catppuccin Mocha")
    }

    func testMoveNavigatesAndClampsWithinFilteredThemes() {
        var state = ThemeListState(current: "Unknown", catalog: sampleCatalog)
        XCTAssertNil(state.highlighted)

        state.move(1)
        XCTAssertEqual(state.highlighted, "Catppuccin Mocha")

        state.move(-1)
        XCTAssertEqual(state.highlighted, "Catppuccin Mocha")

        state.move(1)
        XCTAssertEqual(state.highlighted, "Dracula")

        state.move(100)
        XCTAssertEqual(state.highlighted, "Tokyo Night Storm")

        state.move(-1)
        XCTAssertEqual(state.highlighted, "Tokyo Night")

        state.updateQuery("zzzz")
        state.move(1)
        state.move(-1)
        XCTAssertNil(state.highlighted)
    }

    func testBundledCatalogFilteringAndNavigation() {
        var state = ThemeListState(current: "Dracula")
        state.updateQuery("gruvbox")
        XCTAssertFalse(state.filteredThemes.isEmpty)
        XCTAssertEqual(state.highlighted, state.filteredThemes.first?.name)

        if state.filteredThemes.count > 1 {
            state.move(1)
            XCTAssertEqual(state.highlighted, state.filteredThemes[1].name)
        }
    }

    func testThemeHexColorParsing() throws {
        let plain = try XCTUnwrap(NSColor(Color(themeHex: "ff8000")).usingColorSpace(.sRGB))
        let prefixed = try XCTUnwrap(NSColor(Color(themeHex: "#ff8000")).usingColorSpace(.sRGB))
        XCTAssertEqual(plain.redComponent, 1.0, accuracy: 0.001)
        XCTAssertEqual(plain.greenComponent, 128.0 / 255.0, accuracy: 0.001)
        XCTAssertEqual(plain.blueComponent, 0.0, accuracy: 0.001)
        XCTAssertEqual(prefixed.redComponent, plain.redComponent, accuracy: 0.001)
        XCTAssertEqual(prefixed.greenComponent, plain.greenComponent, accuracy: 0.001)
        XCTAssertEqual(prefixed.blueComponent, plain.blueComponent, accuracy: 0.001)

        let invalid = try XCTUnwrap(NSColor(Color(themeHex: "not-hex")).usingColorSpace(.sRGB))
        XCTAssertEqual(invalid.redComponent, 0.0, accuracy: 0.001)
        XCTAssertEqual(invalid.greenComponent, 0.0, accuracy: 0.001)
        XCTAssertEqual(invalid.blueComponent, 0.0, accuracy: 0.001)
    }
}
