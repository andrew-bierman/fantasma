import Foundation
import XCTest
@testable import Fantasma

final class SettingsTests: XCTestCase {
    func testSavingPreservesOtherKeysAndCommentsAndClearsEveryAlias() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("fantasma.conf")
        let ghostty = directory.appendingPathComponent("missing-ghostty.conf")
        try FantasmaConfigLoader.saveSettings(["menu-bar-icon": "true"], path: path.path)
        XCTAssertEqual(try String(contentsOf: path, encoding: .utf8), "menu-bar-icon = true\n")
        try """
        # My config
        theme = Dracula
        hotkey = cmd+a
        # Keep this note
        future-key = leave me
        float_x = 100
        float-x = 200
        float_y = 30

        """.write(to: path, atomically: true, encoding: .utf8)
        let original = SettingsValues(FantasmaConfigLoader.load(path: path.path, ghosttyPath: ghostty.path))
        var edited = original
        edited.x = ""
        edited.y = ""
        edited.menuBarIcon = false

        // A text-editor change made while the Settings window was open survives.
        let current = try String(contentsOf: path, encoding: .utf8)
        try (current + "font-size = 18\n").write(to: path, atomically: true, encoding: .utf8)
        try FantasmaConfigLoader.saveSettings(edited.changes(from: original), path: path.path)

        XCTAssertEqual(try String(contentsOf: path, encoding: .utf8), """
        # My config
        theme = Dracula
        hotkey = cmd+a
        # Keep this note
        future-key = leave me
        font-size = 18
        menu-bar-icon = false

        """)
        let loaded = FantasmaConfigLoader.load(path: path.path, ghosttyPath: ghostty.path)
        XCTAssertFalse(loaded.menuBarIcon)
        XCTAssertNil(loaded.floatX)
        XCTAssertNil(loaded.floatY)
        XCTAssertEqual(loaded.fontSize, 18)
    }

    func testSavingDoesNotOverwriteUnreadableConfig() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let bytes = Data([0xFF, 0xFE, 0x80])
        try bytes.write(to: file)
        XCTAssertThrowsError(try FantasmaConfigLoader.saveSettings(["menu-bar-icon": "false"], path: file.path))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testInvalidGeometryAndShortcutDoNotProduceEdits() throws {
        let original = SettingsValues(FantasmaConfig())
        var edited = original
        edited.width = "199"
        XCTAssertThrowsError(try edited.changes(from: original))
        edited.width = "800"
        edited.x = "10"
        XCTAssertThrowsError(try edited.changes(from: original))
        edited.y = "12"
        edited.hotkey = "bad binding"
        XCTAssertThrowsError(try edited.changes(from: original))
        edited.hotkey = "cmd+grave"
        XCTAssertEqual(try edited.changes(from: original), [
            "hotkey": "cmd+grave", "float-width": "800", "float-x": "10", "float-y": "12",
        ])
    }

    func testSavingAndClearingCommand() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("fantasma.conf")
        let ghostty = directory.appendingPathComponent("missing-ghostty.conf")

        let original = SettingsValues(FantasmaConfigLoader.load(path: path.path, ghosttyPath: ghostty.path))
        var edited = original
        edited.command = "rex-attach --session fantasma"
        try FantasmaConfigLoader.saveSettings(edited.changes(from: original), path: path.path)

        let loaded = FantasmaConfigLoader.load(path: path.path, ghosttyPath: ghostty.path)
        XCTAssertEqual(loaded.command, "rex-attach --session fantasma")

        let savedValues = SettingsValues(loaded)
        var cleared = savedValues
        cleared.command = ""
        try FantasmaConfigLoader.saveSettings(cleared.changes(from: savedValues), path: path.path)
        XCTAssertNil(FantasmaConfigLoader.load(path: path.path, ghosttyPath: ghostty.path).command)
    }
}
