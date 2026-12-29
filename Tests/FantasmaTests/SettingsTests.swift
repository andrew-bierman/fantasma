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
        XCTAssertEqual(try String(contentsOf: path, encoding: .utf8), "menu_bar_icon = true\n")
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
        menu_bar_icon = false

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
        XCTAssertThrowsError(try FantasmaConfigLoader.saveSettings(["menu_bar_icon": "false"], path: file.path))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testSavingPreservesRestrictiveFileMode() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try "theme = Dracula\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try FantasmaConfigLoader.saveSettings(["menu_bar_icon": "false"], path: file.path)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        let mode = try XCTUnwrap((attributes[.posixPermissions] as? NSNumber)?.uint16Value)
        XCTAssertEqual(mode & 0o777, 0o600)
    }

    func testInvalidGeometryAndShortcutDoNotProduceEdits() throws {
        let original = SettingsValues(FantasmaConfig())
        var edited = original
        edited.width = "319"
        XCTAssertThrowsError(try edited.changes(from: original))
        edited.width = "320"
        edited.height = "179"
        XCTAssertThrowsError(try edited.changes(from: original))
        edited.height = "180"
        edited.x = "10"
        XCTAssertThrowsError(try edited.changes(from: original))
        edited.y = "12"
        edited.hotkey = "bad binding"
        XCTAssertThrowsError(try edited.changes(from: original))
        edited.hotkey = "cmd++grave"
        XCTAssertThrowsError(try edited.changes(from: original))
        edited.hotkey = "cmd+grave"
        XCTAssertEqual(try edited.changes(from: original), [
            "hotkey": "cmd+grave",
            "float_width": "320",
            "float_height": "180",
            "float_x": "10",
            "float_y": "12",
        ])
    }

    func testAppearanceWritesOnlyEditedKeys() throws {
        let original = SettingsValues(FantasmaConfig())
        var edited = original
        edited.theme = "Nord"
        XCTAssertEqual(try edited.changes(from: original), ["theme": "Nord"])

        edited = original
        edited.fontSize = "15"
        edited.fontFamily = "Menlo"
        XCTAssertEqual(try edited.changes(from: original), ["font_size": "15", "font_family": "Menlo"])

        edited = original
        edited.notifyAfter = "0"
        XCTAssertEqual(try edited.changes(from: original), ["notify_after": "0"])
        edited.notifyAfter = "-1"
        XCTAssertThrowsError(try edited.changes(from: original))

        edited = original
        for size in ["0", "-3", "12.5", "big"] {
            edited.fontSize = size
            XCTAssertThrowsError(try edited.changes(from: original), size)
        }
    }

    func testUneditedValuesProduceNoEdits() throws {
        let defaults = SettingsValues(FantasmaConfig())
        XCTAssertEqual(try defaults.changes(from: defaults), [:])
        XCTAssertEqual(defaults.padding, "8")
        XCTAssertTrue(defaults.copyOnSelect)
        XCTAssertTrue(defaults.linkUrl)
        XCTAssertTrue(defaults.shellIntegration)
        XCTAssertTrue(defaults.normalTitleBar)
    }

    func testEachTerminalControlWritesOnlyItsOwnKey() throws {
        let original = SettingsValues(FantasmaConfig())
        let edits: [(key: String, value: String, edit: (inout SettingsValues) -> Void)] = [
            ("padding", "0", { $0.padding = "0" }),
            ("copy_on_select", "false", { $0.copyOnSelect = false }),
            ("link_url", "false", { $0.linkUrl = false }),
            ("shell_integration", "false", { $0.shellIntegration = false }),
            ("normal_title_bar", "false", { $0.normalTitleBar = false }),
        ]
        for (key, value, edit) in edits {
            var edited = original
            edit(&edited)
            XCTAssertEqual(try edited.changes(from: original), [key: value], key)
        }
    }

    func testPaddingMustBeAWholeNumberOfAtLeastZero() throws {
        let original = SettingsValues(FantasmaConfig())
        var edited = original
        for padding in ["-1", "1.5", "wide"] {
            edited.padding = padding
            XCTAssertThrowsError(try edited.changes(from: original), padding) { error in
                XCTAssertEqual(error.localizedDescription, "Padding must be a whole number of at least 0.")
            }
        }
    }

    func testClearingPaddingRemovesTheLine() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("fantasma.conf")
        let ghostty = directory.appendingPathComponent("missing-ghostty.conf")
        try "theme = Nord\npadding = 20\n".write(to: path, atomically: true, encoding: .utf8)

        let original = SettingsValues(FantasmaConfigLoader.load(path: path.path, ghosttyPath: ghostty.path))
        XCTAssertEqual(original.padding, "20")
        var cleared = original
        cleared.padding = ""
        try FantasmaConfigLoader.saveSettings(cleared.changes(from: original), path: path.path)

        XCTAssertEqual(try String(contentsOf: path, encoding: .utf8), "theme = Nord\n")
        let result = FantasmaConfigLoader.loadWithDiagnostics(path: path.path, ghosttyPath: ghostty.path)
        XCTAssertEqual(result.config.padding, FantasmaConfig().padding)
        XCTAssertEqual(result.diagnostics, [])
    }

    func testTerminalControlsRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("fantasma.conf").path
        let ghostty = directory.appendingPathComponent("missing-ghostty.conf").path

        let original = SettingsValues(FantasmaConfigLoader.load(path: path, ghosttyPath: ghostty))
        var edited = original
        edited.padding = "12"
        edited.copyOnSelect = false
        edited.linkUrl = false
        edited.shellIntegration = false
        edited.normalTitleBar = false
        try FantasmaConfigLoader.saveSettings(edited.changes(from: original), path: path)

        let result = FantasmaConfigLoader.loadWithDiagnostics(path: path, ghosttyPath: ghostty)
        XCTAssertEqual(result.diagnostics, [])
        XCTAssertEqual(result.config.padding, 12)
        XCTAssertFalse(result.config.copyOnSelect)
        XCTAssertFalse(result.config.linkUrl)
        XCTAssertFalse(result.config.shellIntegration)
        XCTAssertFalse(result.config.normalTitleBar)
        XCTAssertEqual(SettingsValues(result.config), edited)
    }

    func testTurningOnCopyOnSelectOverridesTheGhosttyConfig() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("fantasma.conf").path
        let ghostty = directory.appendingPathComponent("ghostty.conf").path
        try "copy-on-select = false\n".write(toFile: ghostty, atomically: true, encoding: .utf8)

        let inherited = SettingsValues(FantasmaConfigLoader.load(path: path, ghosttyPath: ghostty))
        XCTAssertFalse(inherited.copyOnSelect)
        var edited = inherited
        edited.copyOnSelect = true
        try FantasmaConfigLoader.saveSettings(edited.changes(from: inherited), path: path)

        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "copy_on_select = true\n")
        XCTAssertTrue(FantasmaConfigLoader.load(path: path, ghosttyPath: ghostty).copyOnSelect)
    }

    func testAFunctionKeyAloneIsAValidShortcut() throws {
        let original = SettingsValues(FantasmaConfig())
        var edited = original
        edited.hotkey = "f12"
        XCTAssertEqual(try edited.changes(from: original), ["hotkey": "f12"])
        edited.hotkey = "return"
        XCTAssertThrowsError(try edited.changes(from: original)) { error in
            XCTAssertEqual(
                error.localizedDescription,
                "Enter a shortcut such as cmd+grave or f12, or leave it blank."
            )
        }
    }

    func testPaddingIgnoresSurroundingSpaces() throws {
        let original = SettingsValues(FantasmaConfig())
        var edited = original
        edited.padding = " 8 "
        XCTAssertEqual(try edited.changes(from: original), [:])
        edited.padding = " 12 "
        XCTAssertEqual(try edited.changes(from: original), ["padding": "12"])
    }

    func testEditingPaddingOverridesTheGhosttyConfig() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("fantasma.conf").path
        let ghostty = directory.appendingPathComponent("ghostty.conf").path
        try "window-padding-x = 20\n".write(toFile: ghostty, atomically: true, encoding: .utf8)

        let inherited = SettingsValues(FantasmaConfigLoader.load(path: path, ghosttyPath: ghostty))
        XCTAssertEqual(inherited.padding, "20")
        var edited = inherited
        edited.padding = "8"
        try FantasmaConfigLoader.saveSettings(edited.changes(from: inherited), path: path)

        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "padding = 8\n")
        XCTAssertEqual(FantasmaConfigLoader.load(path: path, ghosttyPath: ghostty).padding, 8)
    }

    func testTurningThePairOnSavesBothSidesAndOffClearsBoth() throws {
        let single = SettingsValues(FantasmaConfig(theme: "Nord"))
        XCTAssertFalse(single.usesThemePair)
        var pair = single
        pair.usesThemePair = true
        XCTAssertEqual(try pair.changes(from: single), ["theme_light": "Nord", "theme_dark": "Nord"])

        // A side the config leaves out shows the base theme and is not written.
        let half = SettingsValues(FantasmaConfig(theme: "Nord", themeLight: "Nord Light"))
        XCTAssertTrue(half.usesThemePair)
        XCTAssertEqual(half.themeDark, "Nord")
        var edited = half
        edited.themeLight = "Rose Pine Dawn"
        XCTAssertEqual(try edited.changes(from: half), ["theme_light": "Rose Pine Dawn"])

        edited = half
        edited.usesThemePair = false
        XCTAssertEqual(try edited.changes(from: half), ["theme_light": "", "theme_dark": ""])
    }

    func testThePairStartsFromTheThemeJustPicked() throws {
        let single = SettingsValues(FantasmaConfig(theme: "Nord"))
        var edited = single
        edited.theme = "Rose Pine"
        edited.usesThemePair = true
        XCTAssertEqual(
            try edited.changes(from: single),
            ["theme": "Rose Pine", "theme_light": "Rose Pine", "theme_dark": "Rose Pine"]
        )

        // A side with its own theme keeps it.
        let half = SettingsValues(FantasmaConfig(theme: "Nord", themeLight: "Nord Light"))
        edited = half
        edited.usesThemePair = false
        edited.theme = "Rose Pine"
        edited.usesThemePair = true
        XCTAssertEqual(try edited.changes(from: half), ["theme": "Rose Pine", "theme_dark": "Rose Pine"])
    }

    func testTurningOffAnImportedPairLastsAfterAReload() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("fantasma.conf").path
        let ghostty = directory.appendingPathComponent("ghostty.conf").path
        try "theme = light:Nord Light,dark:Nord\n".write(toFile: ghostty, atomically: true, encoding: .utf8)

        let original = SettingsValues(FantasmaConfigLoader.load(path: path, ghosttyPath: ghostty))
        XCTAssertTrue(original.usesThemePair)
        var edited = original
        edited.usesThemePair = false
        try FantasmaConfigLoader.saveSettings(edited.changes(from: original), path: path)

        let reloaded = FantasmaConfigLoader.loadWithDiagnostics(path: path, ghosttyPath: ghostty)
        XCTAssertNil(reloaded.config.themeLight)
        XCTAssertNil(reloaded.config.themeDark)
        XCTAssertEqual(reloaded.diagnostics, [])
    }

    func testAnUnknownThemeSurvivesAnUnrelatedSave() throws {
        let original = SettingsValues(FantasmaConfig(theme: "solarized  light"))
        var edited = original
        edited.menuBarIcon = false
        XCTAssertEqual(try edited.changes(from: original), ["menu_bar_icon": "false"])
    }

    func testNewlineSanitizationPreventsConfigDirectiveInjection() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("fantasma.conf")
        let ghostty = directory.appendingPathComponent("missing-ghostty.conf")

        let original = SettingsValues(FantasmaConfig())
        var badHotkey = original
        badHotkey.hotkey = "cmd+grave\nmenu_bar_icon = false"
        XCTAssertThrowsError(try badHotkey.changes(from: original))

        var multilineCommand = original
        multilineCommand.command = "echo hi\nmenu_bar_icon = false\r\nclear_on_open = false"
        let changes = try multilineCommand.changes(from: original)
        XCTAssertEqual(changes, ["command": "echo hi menu_bar_icon = false clear_on_open = false"])
        try FantasmaConfigLoader.saveSettings(changes, path: path.path)

        // Direct saveSettings callers are also sanitized against embedded CR/LF.
        try FantasmaConfigLoader.saveSettings(
            ["theme": "Nord\r\nremember_frame = false"],
            path: path.path
        )

        let raw = try String(contentsOf: path, encoding: .utf8)
        XCTAssertFalse(raw.contains("\nmenu_bar_icon = false"))
        XCTAssertFalse(raw.contains("\nclear_on_open = false"))
        XCTAssertFalse(raw.contains("\nremember_frame = false"))

        let result = FantasmaConfigLoader.loadWithDiagnostics(path: path.path, ghosttyPath: ghostty.path)
        XCTAssertEqual(result.diagnostics.map(\.kind), [.unknownTheme])
        XCTAssertTrue(result.config.menuBarIcon)
        XCTAssertTrue(result.config.clearOnOpen)
        XCTAssertTrue(result.config.rememberFrame)
        XCTAssertEqual(result.config.command, "echo hi menu_bar_icon = false clear_on_open = false")
        XCTAssertEqual(result.config.theme, "Nord remember_frame = false")
    }

    func testSavingDeduplicatesRepeatedActiveKeysAndPreservesComments() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("fantasma.conf")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        try """
        # Header comment
        float-width = 400
        # float_width = 560
        theme = Dracula
        float_width = 500
        menu-bar-icon = true
        menu_bar_icon = false

        """.write(to: path, atomically: true, encoding: .utf8)

        try FantasmaConfigLoader.saveSettings(
            ["float_width": "640", "menu_bar_icon": "true"],
            path: path.path
        )

        XCTAssertEqual(try String(contentsOf: path, encoding: .utf8), """
        # Header comment
        # float_width = 560
        theme = Dracula
        float_width = 640
        menu_bar_icon = true

        """)
    }

    func testKeepShellRememberFrameAndHeightRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("fantasma.conf")
        let ghostty = directory.appendingPathComponent("missing-ghostty.conf")

        let original = SettingsValues(FantasmaConfigLoader.load(path: path.path, ghosttyPath: ghostty.path))
        XCTAssertFalse(original.keepShell)
        XCTAssertTrue(original.rememberFrame)
        XCTAssertEqual(original.height, "")

        var edited = original
        edited.keepShell = true
        edited.rememberFrame = false
        edited.height = "420"

        let changes = try edited.changes(from: original)
        XCTAssertEqual(changes, [
            "clear_on_open": "false",
            "remember_frame": "false",
            "float_height": "420",
        ])

        try FantasmaConfigLoader.saveSettings(changes, path: path.path)
        let result = FantasmaConfigLoader.loadWithDiagnostics(path: path.path, ghosttyPath: ghostty.path)
        XCTAssertTrue(result.diagnostics.isEmpty)
        let reloaded = SettingsValues(result.config)
        XCTAssertEqual(reloaded, edited)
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

    func testQuotedCommandRoundTripsLosslesslyThroughSettings() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("fantasma.conf")
        let ghostty = directory.appendingPathComponent("missing-ghostty.conf")

        let commands = [
            #""/Users/me/My Scripts/start.sh""#,
            "'/Users/me/My Scripts/start.sh'",
            #""/path/a" "/path/b""#,
            #"echo "hello \"world\"""#,
            #""/bin/sh" -c "echo a\\b""#,
        ]

        for command in commands {
            let original = SettingsValues(FantasmaConfigLoader.load(path: path.path, ghosttyPath: ghostty.path))
            var edited = original
            edited.command = command
            try FantasmaConfigLoader.saveSettings(edited.changes(from: original), path: path.path)

            let result = FantasmaConfigLoader.loadWithDiagnostics(path: path.path, ghosttyPath: ghostty.path)
            XCTAssertTrue(result.diagnostics.isEmpty, "Unexpected diagnostics for \(command): \(result.diagnostics)")
            XCTAssertEqual(result.config.command, command)
            XCTAssertEqual(SettingsValues(result.config).command, command)
        }
    }

    func testSaveSettingsPreservesCROnlyCRLFAndUTF8BOM() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let ghostty = directory.appendingPathComponent("missing-ghostty.conf")

        // CR-only (\r) file must preserve every line and line ending style.
        let crPath = directory.appendingPathComponent("cr.conf")
        try "theme = Dracula\rfont_size = 14\r".write(to: crPath, atomically: true, encoding: .utf8)
        try FantasmaConfigLoader.saveSettings(["theme": "Nord", "padding": "12"], path: crPath.path)
        XCTAssertEqual(
            try String(contentsOf: crPath, encoding: .utf8),
            "theme = Nord\rfont_size = 14\rpadding = 12\r"
        )
        let crLoaded = FantasmaConfigLoader.loadWithDiagnostics(path: crPath.path, ghosttyPath: ghostty.path)
        XCTAssertTrue(crLoaded.diagnostics.isEmpty)
        XCTAssertEqual(crLoaded.config.theme, "Nord")
        XCTAssertEqual(crLoaded.config.fontSize, 14)
        XCTAssertEqual(crLoaded.config.padding, 12)

        // CRLF file without trailing newline must not introduce bare LF endings.
        let crlfPath = directory.appendingPathComponent("crlf.conf")
        try "theme = Dracula\r\nfont_size = 14".write(to: crlfPath, atomically: true, encoding: .utf8)
        try FantasmaConfigLoader.saveSettings(["padding": "10"], path: crlfPath.path)
        XCTAssertEqual(
            try String(contentsOf: crlfPath, encoding: .utf8),
            "theme = Dracula\r\nfont_size = 14\r\npadding = 10\r\n"
        )

        // UTF-8 BOM on line 1 must still match the first key and remain readable.
        let bomPath = directory.appendingPathComponent("bom.conf")
        try Data("\u{FEFF}theme = Dracula\nfont_size = 14\n".utf8).write(to: bomPath)
        try FantasmaConfigLoader.saveSettings(["theme": "Nord"], path: bomPath.path)
        XCTAssertEqual(
            try Data(contentsOf: bomPath),
            Data("\u{FEFF}theme = Nord\nfont_size = 14\n".utf8)
        )
        let bomLoaded = FantasmaConfigLoader.loadWithDiagnostics(path: bomPath.path, ghosttyPath: ghostty.path)
        XCTAssertTrue(bomLoaded.diagnostics.isEmpty)
        XCTAssertEqual(bomLoaded.config.theme, "Nord")
    }

    func testClearingGhosttyInheritedCommandAndFontFamilyPersistsOverride() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("fantasma.conf")
        let ghostty = directory.appendingPathComponent("ghostty.conf")
        try """
        command = /usr/bin/env fish
        font-family = JetBrains Mono
        """.write(to: ghostty, atomically: true, encoding: .utf8)

        let initial = SettingsValues(FantasmaConfigLoader.load(path: path.path, ghosttyPath: ghostty.path))
        XCTAssertEqual(initial.command, "/usr/bin/env fish")

        var cleared = initial
        cleared.command = ""
        try FantasmaConfigLoader.saveSettings(cleared.changes(from: initial), path: path.path)
        try FantasmaConfigLoader.saveSettings(["font_family": ""], path: path.path)

        let result = FantasmaConfigLoader.loadWithDiagnostics(path: path.path, ghosttyPath: ghostty.path)
        XCTAssertTrue(result.diagnostics.isEmpty, "Unexpected diagnostics: \(result.diagnostics)")
        XCTAssertNil(result.config.command)
        XCTAssertNil(result.config.fontFamily)
        XCTAssertEqual(SettingsValues(result.config).command, "")
    }

    func testSaveSettingsPreservesDanglingSymlinkAndRejectsCyclicSymlink() throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let linkDir = directory.appendingPathComponent("links")
        try fm.createDirectory(at: linkDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        let ghostty = directory.appendingPathComponent("missing-ghostty.conf")

        let link = linkDir.appendingPathComponent("fantasma.conf")
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: "../targets/nested/fantasma.conf")

        try FantasmaConfigLoader.saveSettings(["theme": "Nord", "menu_bar_icon": "false"], path: link.path)
        let attrs = try fm.attributesOfItem(atPath: link.path)
        XCTAssertEqual(attrs[.type] as? FileAttributeType, .typeSymbolicLink)

        let target = directory.appendingPathComponent("targets/nested/fantasma.conf")
        XCTAssertTrue(fm.fileExists(atPath: target.path))
        let loaded = FantasmaConfigLoader.load(path: link.path, ghosttyPath: ghostty.path)
        XCTAssertEqual(loaded.theme, "Nord")
        XCTAssertFalse(loaded.menuBarIcon)

        let loopA = directory.appendingPathComponent("loop-a.conf")
        let loopB = directory.appendingPathComponent("loop-b.conf")
        try fm.createSymbolicLink(atPath: loopA.path, withDestinationPath: "loop-b.conf")
        try fm.createSymbolicLink(atPath: loopB.path, withDestinationPath: "loop-a.conf")
        XCTAssertThrowsError(
            try FantasmaConfigLoader.saveSettings(["theme": "Nord"], path: loopA.path)
        )
    }

    func testSymlinkedConfigDirectoryWithRelativeParentSymlinkTarget() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dotfilesDir = root.appendingPathComponent("dotfiles/fantasma")
        let configParent = root.appendingPathComponent("config")
        try fm.createDirectory(at: dotfilesDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: configParent, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let ghostty = root.appendingPathComponent("missing-ghostty.conf")

        // config/fantasma -> ../dotfiles/fantasma
        let symlinkedConfigDir = configParent.appendingPathComponent("fantasma")
        try fm.createSymbolicLink(
            atPath: symlinkedConfigDir.path,
            withDestinationPath: "../dotfiles/fantasma"
        )
        // dotfiles/fantasma/fantasma.conf -> ../shared/fantasma.conf (dangling initially)
        let nestedLink = dotfilesDir.appendingPathComponent("fantasma.conf")
        try fm.createSymbolicLink(
            atPath: nestedLink.path,
            withDestinationPath: "../shared/fantasma.conf"
        )

        let configPath = symlinkedConfigDir.appendingPathComponent("fantasma.conf").path
        let realTarget = root.appendingPathComponent("dotfiles/shared/fantasma.conf")
        let wrongLexicalTarget = root.appendingPathComponent("config/shared/fantasma.conf")

        _ = try FantasmaConfigLoader.ensureDefaultFile(path: configPath)
        XCTAssertTrue(fm.fileExists(atPath: realTarget.path))
        XCTAssertFalse(fm.fileExists(atPath: wrongLexicalTarget.path))
        XCTAssertEqual(
            try String(contentsOf: realTarget, encoding: .utf8),
            FantasmaConfigLoader.defaultTemplateText()
        )

        try FantasmaConfigLoader.saveSettings(["theme": "Nord", "menu_bar_icon": "false"], path: configPath)
        let linkAttrs = try fm.attributesOfItem(atPath: nestedLink.path)
        XCTAssertEqual(linkAttrs[.type] as? FileAttributeType, .typeSymbolicLink)
        XCTAssertFalse(fm.fileExists(atPath: wrongLexicalTarget.path))

        let loaded = FantasmaConfigLoader.loadWithDiagnostics(path: configPath, ghosttyPath: ghostty.path)
        XCTAssertTrue(loaded.primaryReadable)
        XCTAssertTrue(loaded.diagnostics.isEmpty, "Unexpected diagnostics: \(loaded.diagnostics)")
        XCTAssertEqual(loaded.config.theme, "Nord")
        XCTAssertFalse(loaded.config.menuBarIcon)
    }

    func testSettingsValuesNumericOffsetAndDuplicateModifierEdgeCases() throws {
        let original = SettingsValues(FantasmaConfig())

        // Integer overflow is rejected on geometry and offsets.
        var overflowWidth = original
        overflowWidth.width = "99999999999999999999999999"
        XCTAssertThrowsError(try overflowWidth.changes(from: original))

        var overflowOffsets = original
        overflowOffsets.x = "99999999999999999999999999"
        overflowOffsets.y = "10"
        XCTAssertThrowsError(try overflowOffsets.changes(from: original))

        // Decimals are rejected.
        var decimalHeight = original
        decimalHeight.height = "360.5"
        XCTAssertThrowsError(try decimalHeight.changes(from: original))

        var decimalOffsets = original
        decimalOffsets.x = "12.5"
        decimalOffsets.y = "20"
        XCTAssertThrowsError(try decimalOffsets.changes(from: original))

        // Negative width/height are rejected, while negative offsets are valid (multi-display).
        var negativeWidth = original
        negativeWidth.width = "-400"
        XCTAssertThrowsError(try negativeWidth.changes(from: original))

        var negativeHeight = original
        negativeHeight.height = "-200"
        XCTAssertThrowsError(try negativeHeight.changes(from: original))

        var negativeOffsets = original
        negativeOffsets.x = "-120"
        negativeOffsets.y = "-40"
        XCTAssertEqual(
            try negativeOffsets.changes(from: original),
            ["float_x": "-120", "float_y": "-40"]
        )

        // Partial offsets (either side blank or whitespace-only) are rejected.
        var yOnly = original
        yOnly.y = "50"
        XCTAssertThrowsError(try yOnly.changes(from: original))

        var whitespaceX = original
        whitespaceX.x = "   "
        whitespaceX.y = "50"
        XCTAssertThrowsError(try whitespaceX.changes(from: original))

        var withOffsets = FantasmaConfig()
        withOffsets.floatX = 100
        withOffsets.floatY = 200
        let offsetOriginal = SettingsValues(withOffsets)
        var partialClear = offsetOriginal
        partialClear.x = ""
        XCTAssertThrowsError(try partialClear.changes(from: offsetOriginal))

        // Duplicate modifiers in hotkey are rejected.
        var duplicateMod = original
        duplicateMod.hotkey = "cmd+cmd+grave"
        XCTAssertThrowsError(try duplicateMod.changes(from: original))

        duplicateMod.hotkey = "alt+opt+space"
        XCTAssertThrowsError(try duplicateMod.changes(from: original))
    }
}
