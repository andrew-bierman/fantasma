import XCTest
@testable import Fantasma

final class FantasmaConfigTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("fantasma-config-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let scratch {
            try? FileManager.default.removeItem(at: scratch)
        }
    }

    private func writeTemp(_ text: String, name: String = "fantasma-test-\(UUID().uuidString).conf") -> String {
        let url = scratch.appendingPathComponent(name)
        try? text.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    private func missingPath(_ name: String = "does-not-exist-\(UUID().uuidString).conf") -> String {
        scratch.appendingPathComponent(name).path
    }

    func testDefaultsMatchPlan() {
        XCTAssertEqual(FantasmaConfig(), FantasmaConfig(
            theme: "Dracula",
            fontSize: 13,
            padding: 8,
            clearOnOpen: true,
            copyOnSelect: true,
            fontFamily: nil,
            floatWidth: nil,
            floatHeight: nil,
            floatX: nil,
            floatY: nil,
            normalTitleBar: true,
            menuBarIcon: true,
            hotkey: "",
            themeLight: nil,
            themeDark: nil,
            linkUrl: true,
            rememberFrame: true,
            command: nil
        ))
    }

    func testMissingFilesYieldDefaults() {
        XCTAssertEqual(
            FantasmaConfigLoader.load(path: missingPath(), ghosttyPath: missingPath()),
            FantasmaConfig()
        )
    }

    func testFantasmaKeysParse() {
        let path = writeTemp("""
        # fantasma config
        theme = GruvboxDark
        font_size = 15
        padding = 12
        clear_on_open = false
        float_width = 800
        float_height = 500
        float_x = 100
        float_y = 50
        normal_title_bar = false
        copy_on_select = false
        font_family = JetBrains Mono
        """)
        let config = FantasmaConfigLoader.load(path: path, ghosttyPath: missingPath())
        XCTAssertEqual(config.theme, "GruvboxDark")
        XCTAssertEqual(config.fontSize, 15)
        XCTAssertEqual(config.padding, 12)
        XCTAssertEqual(config.clearOnOpen, false)
        XCTAssertEqual(config.copyOnSelect, false)
        XCTAssertEqual(config.fontFamily, "JetBrains Mono")
        XCTAssertEqual(config.floatWidth, 800)
        XCTAssertEqual(config.floatHeight, 500)
        XCTAssertEqual(config.floatX, 100)
        XCTAssertEqual(config.floatY, 50)
        XCTAssertEqual(config.normalTitleBar, false)
    }

    func testGhosttyKeysApplyWhenNoFantasmaOverrides() {
        let ghostty = writeTemp("""
        theme = Catppuccin Mocha
        font-size = 16
        window-padding-x = 10
        copy-on-select = false
        cursor-style = bar
        """)

        let config = FantasmaConfigLoader.load(
            path: missingPath(),
            ghosttyPath: ghostty
        )
        XCTAssertEqual(config.theme, "Catppuccin Mocha")
        XCTAssertEqual(config.fontSize, 16)
        XCTAssertEqual(config.padding, 10)
        XCTAssertEqual(config.copyOnSelect, false)
    }

    func testGhosttyPaddingImportDeterministicallyPrefersXOverY() {
        let xFirst = writeTemp("""
        window-padding-x = 14
        window-padding-y = 4
        """)
        let yFirst = writeTemp("""
        window-padding-y = 4
        window-padding-x = 14
        """)
        let yOnly = writeTemp("""
        window-padding-y = 18
        """)

        for _ in 0..<20 {
            XCTAssertEqual(
                FantasmaConfigLoader.load(path: missingPath(), ghosttyPath: xFirst).padding,
                14
            )
            XCTAssertEqual(
                FantasmaConfigLoader.load(path: missingPath(), ghosttyPath: yFirst).padding,
                14
            )
        }
        XCTAssertEqual(
            FantasmaConfigLoader.load(path: missingPath(), ghosttyPath: yOnly).padding,
            18
        )
    }

    func testFantasmaOverridesGhostty() {
        let ghostty = writeTemp("""
        theme = Catppuccin Mocha
        font-size = 16
        """)
        let fantasma = writeTemp("theme = Dracula")

        let config = FantasmaConfigLoader.load(path: fantasma, ghosttyPath: ghostty)
        XCTAssertEqual(config.theme, "Dracula")
        XCTAssertEqual(config.fontSize, 16)
    }

    func testDefaultTildePathResolvesAgainstInjectedHomeDirectory() throws {
        // Regression: tilde-prefixed default paths must be expanded before
        // reading without ever touching the developer's real ~/.config.
        let fakeHome = scratch.appendingPathComponent("home")
        let configDir = fakeHome.appendingPathComponent(".config/fantasma")
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        let configFile = configDir.appendingPathComponent("fantasma.conf")
        try "float_width = 777\n".write(to: configFile, atomically: true, encoding: .utf8)

        let loaded = FantasmaConfigLoader.load(homeDirectory: fakeHome.path)
        XCTAssertEqual(loaded.floatWidth, 777)
        XCTAssertEqual(
            FantasmaConfigLoader.resolvePath(FantasmaConfigLoader.defaultPath, homeDirectory: fakeHome.path),
            configFile.path
        )
    }

    func testGhosttyDashKeysNormalizeToSnake() {
        XCTAssertEqual(FantasmaConfigLoader.parse_key("font-size"), "font_size")
        XCTAssertEqual(FantasmaConfigLoader.parse_key("WINDOW-PADDING-X"), "window_padding_x")
    }

    func testLinkUrlGateParses() {
        XCTAssertEqual(FantasmaConfig().linkUrl, true)
        let off = FantasmaConfigLoader.load(path: writeTemp("link_url = false"), ghosttyPath: missingPath())
        XCTAssertEqual(off.linkUrl, false)
        // Ghostty's `link-url` is NOT mapped onto the gate: upstream it
        // switches URL detection/underline off entirely, while this gate
        // only decides whether a click opens. Different semantics, so the
        // recognized-keys map drops it on purpose.
        let ghosttyLinkOff = FantasmaConfigLoader.load(
            path: missingPath(),
            ghosttyPath: writeTemp("link-url = NO")
        )
        XCTAssertEqual(ghosttyLinkOff.linkUrl, true)
        // Unparseable values keep the default rather than silently disabling.
        let garbage = FantasmaConfigLoader.load(path: writeTemp("link_url = sometimes"), ghosttyPath: missingPath())
        XCTAssertEqual(garbage.linkUrl, true)
    }

    func testRememberFrameParses() {
        XCTAssertEqual(FantasmaConfig().rememberFrame, true)
        let off = FantasmaConfigLoader.load(path: writeTemp("remember_frame = false"), ghosttyPath: missingPath())
        XCTAssertEqual(off.rememberFrame, false)
        let quoted = FantasmaConfigLoader.load(path: writeTemp("remember_frame = \"false\""), ghosttyPath: missingPath())
        XCTAssertEqual(quoted.rememberFrame, false)
        let garbage = FantasmaConfigLoader.load(path: writeTemp("remember_frame = sometimes"), ghosttyPath: missingPath())
        XCTAssertEqual(garbage.rememberFrame, true)
    }

    func testMenuBarIconDefaultsOnAndCanBeDisabled() {
        XCTAssertTrue(FantasmaConfig().menuBarIcon)
        let off = FantasmaConfigLoader.load(path: writeTemp("menu_bar_icon = false"), ghosttyPath: missingPath())
        XCTAssertFalse(off.menuBarIcon)
        let garbage = FantasmaConfigLoader.load(path: writeTemp("menu_bar_icon = sometimes"), ghosttyPath: missingPath())
        XCTAssertTrue(garbage.menuBarIcon)
    }

    func testUnreadablePrimaryConfigSignals() throws {
        // An existing-but-unreadable primary config is a transient failure:
        // the loader reports it instead of silently applying defaults.
        let path = writeTemp("theme = Dracula")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o000], ofItemAtPath: path
        )
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path) }
        let loaded = FantasmaConfigLoader.loadWithStatus(path: path, ghosttyPath: missingPath())
        XCTAssertEqual(loaded.primaryReadable, false)
        // A MISSING primary file is legitimate "use defaults" — readable.
        let missing = FantasmaConfigLoader.loadWithStatus(path: missingPath(), ghosttyPath: missingPath())
        XCTAssertEqual(missing.primaryReadable, true)
        XCTAssertEqual(missing.config, FantasmaConfig())
    }

    func testUnknownKeysAndCommentsIgnored() {
        let path = writeTemp("""
        # comment
        unknown_directive = whatever
        cursor-style = bar

          theme   =  SolarizedDark
        """)
        let config = FantasmaConfigLoader.load(path: path, ghosttyPath: missingPath())
        XCTAssertEqual(config.theme, "SolarizedDark")
        XCTAssertEqual(config.fontSize, 13)
    }

    func testBoolAndNumberValidationMatchesOverlayMinimumSize() {
        let invalid = writeTemp("""
        clear_on_open = FALSE
        copy_on_select = yes
        font_size = 0
        padding = -3
        float_width = 319
        float_height = 179
        """)
        let invalidResult = FantasmaConfigLoader.loadWithDiagnostics(path: invalid, ghosttyPath: missingPath())
        XCTAssertEqual(invalidResult.config.clearOnOpen, false)
        XCTAssertEqual(invalidResult.config.copyOnSelect, true)
        XCTAssertEqual(invalidResult.config.fontSize, 13)
        XCTAssertEqual(invalidResult.config.padding, 8)
        XCTAssertNil(invalidResult.config.floatWidth)
        XCTAssertNil(invalidResult.config.floatHeight)
        XCTAssertEqual(invalidResult.diagnostics.map(\.key), ["font_size", "padding", "float_width", "float_height"])

        let atMinimum = writeTemp("""
        float_width = 320
        float_height = 180
        """)
        let validResult = FantasmaConfigLoader.loadWithDiagnostics(path: atMinimum, ghosttyPath: missingPath())
        XCTAssertTrue(validResult.diagnostics.isEmpty)
        XCTAssertEqual(validResult.config.floatWidth, 320)
        XCTAssertEqual(validResult.config.floatHeight, 180)
    }

    func testDefaultTemplateTextAndEnsureDefaultFileUses560x360() throws {
        let template = FantasmaConfigLoader.defaultTemplateText()
        XCTAssertTrue(template.contains("# float_width = 560"))
        XCTAssertTrue(template.contains("# float_height = 360"))
        XCTAssertTrue(template.contains("# hotkey = "))
        XCTAssertTrue(template.contains("# font_family = "))
        XCTAssertTrue(template.contains("# theme_light = "))
        XCTAssertTrue(template.contains("# theme_dark = "))

        let dir = scratch.appendingPathComponent("default-\(UUID().uuidString)").path
        let path = (dir as NSString).appendingPathComponent("fantasma.conf")

        let url = try FantasmaConfigLoader.ensureDefaultFile(path: path)
        XCTAssertEqual(url.path, path)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), template)

        // Existing file is preserved.
        try "theme = Nord\n".write(toFile: path, atomically: true, encoding: .utf8)
        _ = try FantasmaConfigLoader.ensureDefaultFile(path: path)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "theme = Nord\n")
    }

    func testUncommentingDefaultTemplateProducesZeroDiagnostics() {
        let template = FantasmaConfigLoader.defaultTemplateText()
        var uncommentedKeyLines = 0
        let uncommented = template
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { rawLine -> String in
                let line = String(rawLine)
                if line.hasPrefix("# "), line.contains("=") {
                    uncommentedKeyLines += 1
                    return String(line.dropFirst(2))
                }
                return line
            }
            .joined(separator: "\n")

        XCTAssertGreaterThanOrEqual(uncommentedKeyLines, 18)
        let path = writeTemp(uncommented)
        let result = FantasmaConfigLoader.loadWithDiagnostics(path: path, ghosttyPath: missingPath())
        XCTAssertTrue(result.primaryReadable)
        XCTAssertTrue(result.diagnostics.isEmpty, "Unexpected diagnostics: \(result.diagnostics)")
        XCTAssertEqual(result.config.theme, "Dracula")
        XCTAssertEqual(result.config.themeLight, "iTerm2 Solarized Light")
        XCTAssertEqual(result.config.themeDark, "Dracula")
        XCTAssertEqual(result.config.fontSize, 13)
        XCTAssertEqual(result.config.fontFamily, "Menlo")
        XCTAssertEqual(result.config.padding, 8)
        XCTAssertEqual(result.config.hotkey, "cmd+grave")
        XCTAssertEqual(result.config.floatWidth, 560)
        XCTAssertEqual(result.config.floatHeight, 360)
        XCTAssertEqual(result.config.floatX, 200)
        XCTAssertEqual(result.config.floatY, 110)
        XCTAssertEqual(result.config.command, "/bin/zsh")
    }

    func testHotkeyValidationInConfigDiagnostics() {
        let invalid = writeTemp("""
        hotkey = hyper+q
        hotkey = cmd++grave
        """)
        let invalidResult = FantasmaConfigLoader.loadWithDiagnostics(path: invalid, ghosttyPath: missingPath())
        XCTAssertEqual(invalidResult.config.hotkey, "")
        XCTAssertEqual(invalidResult.diagnostics.count, 2)
        XCTAssertEqual(invalidResult.diagnostics[0].kind, .invalidValue)
        XCTAssertEqual(invalidResult.diagnostics[0].key, "hotkey")
        XCTAssertEqual(invalidResult.diagnostics[0].line, 1)
        XCTAssertEqual(invalidResult.diagnostics[1].kind, .invalidValue)
        XCTAssertEqual(invalidResult.diagnostics[1].key, "hotkey")
        XCTAssertEqual(invalidResult.diagnostics[1].line, 2)

        let valid = writeTemp("hotkey = ctrl+shift+space\n")
        let validResult = FantasmaConfigLoader.loadWithDiagnostics(path: valid, ghosttyPath: missingPath())
        XCTAssertTrue(validResult.diagnostics.isEmpty)
        XCTAssertEqual(validResult.config.hotkey, "ctrl+shift+space")

        let emptyBare = writeTemp("hotkey =\n")
        let emptyBareResult = FantasmaConfigLoader.loadWithDiagnostics(path: emptyBare, ghosttyPath: missingPath())
        XCTAssertTrue(emptyBareResult.diagnostics.isEmpty)
        XCTAssertEqual(emptyBareResult.config.hotkey, "")

        let emptyQuoted = writeTemp("hotkey = \"\"\n")
        let emptyQuotedResult = FantasmaConfigLoader.loadWithDiagnostics(path: emptyQuoted, ghosttyPath: missingPath())
        XCTAssertTrue(emptyQuotedResult.diagnostics.isEmpty)
        XCTAssertEqual(emptyQuotedResult.config.hotkey, "")
    }

    func testHasInvalidHotkeyTracksFinalDirectiveOnly() {
        let missingResult = FantasmaConfigLoader.loadWithDiagnostics(path: missingPath(), ghosttyPath: missingPath())
        XCTAssertFalse(missingResult.hasInvalidHotkey)

        let invalidOnly = writeTemp("hotkey = hyper+q\n")
        let invalidOnlyResult = FantasmaConfigLoader.loadWithDiagnostics(path: invalidOnly, ghosttyPath: missingPath())
        XCTAssertTrue(invalidOnlyResult.hasInvalidHotkey)
        XCTAssertEqual(invalidOnlyResult.config.hotkey, "")

        let invalidThenValid = writeTemp("""
        hotkey = hyper+q
        hotkey = cmd+grave
        """)
        let invalidThenValidResult = FantasmaConfigLoader.loadWithDiagnostics(path: invalidThenValid, ghosttyPath: missingPath())
        XCTAssertFalse(invalidThenValidResult.hasInvalidHotkey)
        XCTAssertEqual(invalidThenValidResult.config.hotkey, "cmd+grave")

        let validThenInvalid = writeTemp("""
        hotkey = cmd+grave
        hotkey = hyper+q
        """)
        let validThenInvalidResult = FantasmaConfigLoader.loadWithDiagnostics(path: validThenInvalid, ghosttyPath: missingPath())
        XCTAssertTrue(validThenInvalidResult.hasInvalidHotkey)

        let invalidThenDisable = writeTemp("""
        hotkey = hyper+q
        hotkey =
        """)
        let invalidThenDisableResult = FantasmaConfigLoader.loadWithDiagnostics(path: invalidThenDisable, ghosttyPath: missingPath())
        XCTAssertFalse(invalidThenDisableResult.hasInvalidHotkey)
        XCTAssertEqual(invalidThenDisableResult.config.hotkey, "")
    }

    func testLoadWithDiagnosticsTracksLineNumbersAndPreservesFallbacks() {
        let ghostty = writeTemp("""
        font-size = 16
        cursor-style = bar
        unmapped_directive_without_equals
        """)
        let fantasma = writeTemp("""
        # header comment

        missing_equals_line
        = orphan_value
        theme = ""
        unknown_key = foo
        font_size = 0
        padding = -1
        float_width = 319
        float_height = 179
        float_x = nope
        clear_on_open = maybe
        copy_on_select = false
        hotkey = cmd++grave
        """)

        let result = FantasmaConfigLoader.loadWithDiagnostics(path: fantasma, ghosttyPath: ghostty)
        XCTAssertTrue(result.primaryReadable)
        // Fallback defaults and valid Ghostty/Fantasma values are preserved.
        XCTAssertEqual(result.config.fontSize, 16)
        XCTAssertEqual(result.config.theme, "Dracula")
        XCTAssertEqual(result.config.padding, 8)
        XCTAssertNil(result.config.floatWidth)
        XCTAssertNil(result.config.floatHeight)
        XCTAssertNil(result.config.floatX)
        XCTAssertEqual(result.config.clearOnOpen, true)
        XCTAssertEqual(result.config.copyOnSelect, false)
        XCTAssertEqual(result.config.hotkey, "")

        // Line numbers are 1-based and count blank lines and comments;
        // unknown Ghostty directives produce no diagnostics.
        XCTAssertEqual(result.diagnostics.count, 11)
        XCTAssertEqual(result.diagnostics[0].kind, .missingSeparator)
        XCTAssertEqual(result.diagnostics[0].line, 3)
        XCTAssertEqual(result.diagnostics[1].kind, .emptyKey)
        XCTAssertEqual(result.diagnostics[1].line, 4)
        XCTAssertEqual(result.diagnostics[2].kind, .emptyValue)
        XCTAssertEqual(result.diagnostics[2].line, 5)
        XCTAssertEqual(result.diagnostics[2].key, "theme")
        XCTAssertEqual(result.diagnostics[3].kind, .unknownKey)
        XCTAssertEqual(result.diagnostics[3].line, 6)
        XCTAssertEqual(result.diagnostics[3].key, "unknown_key")
        XCTAssertEqual(result.diagnostics[4].kind, .invalidValue)
        XCTAssertEqual(result.diagnostics[4].line, 7)
        XCTAssertEqual(result.diagnostics[4].key, "font_size")
        XCTAssertEqual(result.diagnostics[5].kind, .invalidValue)
        XCTAssertEqual(result.diagnostics[5].line, 8)
        XCTAssertEqual(result.diagnostics[5].key, "padding")
        XCTAssertEqual(result.diagnostics[6].kind, .invalidValue)
        XCTAssertEqual(result.diagnostics[6].line, 9)
        XCTAssertEqual(result.diagnostics[6].key, "float_width")
        XCTAssertEqual(result.diagnostics[7].kind, .invalidValue)
        XCTAssertEqual(result.diagnostics[7].line, 10)
        XCTAssertEqual(result.diagnostics[7].key, "float_height")
        XCTAssertEqual(result.diagnostics[8].kind, .invalidValue)
        XCTAssertEqual(result.diagnostics[8].line, 11)
        XCTAssertEqual(result.diagnostics[8].key, "float_x")
        XCTAssertEqual(result.diagnostics[9].kind, .invalidValue)
        XCTAssertEqual(result.diagnostics[9].line, 12)
        XCTAssertEqual(result.diagnostics[9].key, "clear_on_open")
        XCTAssertEqual(result.diagnostics[10].kind, .invalidValue)
        XCTAssertEqual(result.diagnostics[10].line, 14)
        XCTAssertEqual(result.diagnostics[10].key, "hotkey")
    }

    func testLoadWithDiagnosticsReportsUnreadablePrimaryFile() throws {
        let path = writeTemp("theme = Dracula")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path) }

        let result = FantasmaConfigLoader.loadWithDiagnostics(path: path, ghosttyPath: missingPath())
        XCTAssertFalse(result.primaryReadable)
        XCTAssertEqual(result.config, FantasmaConfig())
        XCTAssertEqual(result.diagnostics.count, 1)
        XCTAssertEqual(result.diagnostics.first?.kind, .unreadableFile)
        XCTAssertNil(result.diagnostics.first?.line)
    }

    func testDanglingAndCyclicSymlinksAreHandledSafely() throws {
        let fm = FileManager.default

        // Dangling symlink: missing target loads defaults cleanly, and ensureDefaultFile
        // creates the resolved target while preserving the symlink itself.
        let danglingLink = scratch.appendingPathComponent("dangling-fantasma.conf")
        let relativeTarget = "nested/sub/real-fantasma.conf"
        try fm.createSymbolicLink(atPath: danglingLink.path, withDestinationPath: relativeTarget)

        let missingResult = FantasmaConfigLoader.loadWithDiagnostics(
            path: danglingLink.path,
            ghosttyPath: missingPath()
        )
        XCTAssertTrue(missingResult.primaryReadable)
        XCTAssertTrue(missingResult.diagnostics.isEmpty)
        XCTAssertEqual(missingResult.config, FantasmaConfig())

        _ = try FantasmaConfigLoader.ensureDefaultFile(path: danglingLink.path)
        let attrs = try fm.attributesOfItem(atPath: danglingLink.path)
        XCTAssertEqual(attrs[.type] as? FileAttributeType, .typeSymbolicLink)
        let resolvedTarget = scratch.appendingPathComponent(relativeTarget)
        XCTAssertEqual(
            try String(contentsOf: resolvedTarget, encoding: .utf8),
            FantasmaConfigLoader.defaultTemplateText()
        )

        // Cyclic symlink (ELOOP): load reports unreadableFile, ensureDefaultFile throws.
        let loopA = scratch.appendingPathComponent("loop-a.conf")
        let loopB = scratch.appendingPathComponent("loop-b.conf")
        try fm.createSymbolicLink(atPath: loopA.path, withDestinationPath: "loop-b.conf")
        try fm.createSymbolicLink(atPath: loopB.path, withDestinationPath: "loop-a.conf")

        let loopResult = FantasmaConfigLoader.loadWithDiagnostics(
            path: loopA.path,
            ghosttyPath: missingPath()
        )
        XCTAssertFalse(loopResult.primaryReadable)
        XCTAssertEqual(loopResult.diagnostics.count, 1)
        XCTAssertEqual(loopResult.diagnostics.first?.kind, .unreadableFile)
        XCTAssertThrowsError(try FantasmaConfigLoader.ensureDefaultFile(path: loopA.path))
    }

    func testCommandParsesFromFantasmaAndGhosttyConfigs() {
        let ghostty = writeTemp("command = /usr/bin/env bash\n")
        let fromGhostty = FantasmaConfigLoader.load(
            path: missingPath(),
            ghosttyPath: ghostty
        )
        XCTAssertEqual(fromGhostty.command, "/usr/bin/env bash")

        let fantasma = writeTemp("command = rex-attach --session fantasma\n")
        let result = FantasmaConfigLoader.loadWithDiagnostics(path: fantasma, ghosttyPath: ghostty)
        XCTAssertTrue(result.diagnostics.isEmpty)
        XCTAssertEqual(result.config.command, "rex-attach --session fantasma")
    }

    func testUnquotingPreservesMultiQuotedCommandsAndUnescapesSingleStrings() {
        let doubleMulti = writeTemp(#"command = "/path/a" "/path/b""# + "\n")
        XCTAssertEqual(
            FantasmaConfigLoader.load(path: doubleMulti, ghosttyPath: missingPath()).command,
            #""/path/a" "/path/b""#
        )

        let singleMulti = writeTemp("command = '/path/a' '/path/b'\n")
        XCTAssertEqual(
            FantasmaConfigLoader.load(path: singleMulti, ghosttyPath: missingPath()).command,
            "'/path/a' '/path/b'"
        )

        let escapedSingle = writeTemp(#"command = "\"/Users/me/My Scripts/start.sh\"""# + "\n")
        XCTAssertEqual(
            FantasmaConfigLoader.load(path: escapedSingle, ghosttyPath: missingPath()).command,
            #""/Users/me/My Scripts/start.sh""#
        )

        let escapedBackslash = writeTemp(#"command = "C:\\Program Files\\shell.exe""# + "\n")
        XCTAssertEqual(
            FantasmaConfigLoader.load(path: escapedBackslash, ghosttyPath: missingPath()).command,
            #"C:\Program Files\shell.exe"#
        )

        let unclosedEscapedEnd = writeTemp(#"command = "foo\""# + "\n")
        XCTAssertEqual(
            FantasmaConfigLoader.load(path: unclosedEscapedEnd, ghosttyPath: missingPath()).command,
            #""foo\""#
        )
    }

    func testWhitespaceOnlyAndPaddedQuotedValuesAreTrimmedAfterUnquoting() {
        let path = writeTemp("""
        theme = "   "
        theme_light = "   "
        font_size = " 14 "
        clear_on_open = " false "
        hotkey = "   "
        """)
        let result = FantasmaConfigLoader.loadWithDiagnostics(path: path, ghosttyPath: missingPath())
        XCTAssertEqual(result.config.theme, "Dracula")
        XCTAssertNil(result.config.themeLight)
        XCTAssertEqual(result.config.fontSize, 14)
        XCTAssertEqual(result.config.clearOnOpen, false)
        XCTAssertEqual(result.config.hotkey, "")
        XCTAssertEqual(result.diagnostics.count, 1)
        XCTAssertEqual(result.diagnostics.first?.kind, .emptyValue)
        XCTAssertEqual(result.diagnostics.first?.key, "theme")
    }

    func testUTF8BOMOnFirstLineParsesWithoutDiagnostics() {
        let path = writeTemp("\u{FEFF}theme = Nord\nfont_size = 15\n")
        let result = FantasmaConfigLoader.loadWithDiagnostics(path: path, ghosttyPath: missingPath())
        XCTAssertTrue(result.primaryReadable)
        XCTAssertTrue(result.diagnostics.isEmpty, "Unexpected diagnostics: \(result.diagnostics)")
        XCTAssertEqual(result.config.theme, "Nord")
        XCTAssertEqual(result.config.fontSize, 15)
    }

    func testEmptyFantasmaValuesClearGhosttyInheritedCommandAndFontFamily() {
        let ghostty = writeTemp("""
        command = /usr/bin/env fish
        font-family = JetBrains Mono
        """)
        let fantasma = writeTemp("""
        command =
        font_family = ""
        theme_light = ""
        theme_dark =
        """)
        let result = FantasmaConfigLoader.loadWithDiagnostics(path: fantasma, ghosttyPath: ghostty)
        XCTAssertTrue(result.diagnostics.isEmpty, "Unexpected diagnostics: \(result.diagnostics)")
        XCTAssertNil(result.config.command)
        XCTAssertNil(result.config.fontFamily)
        XCTAssertNil(result.config.themeLight)
        XCTAssertNil(result.config.themeDark)
    }

    func testGhosttyRepeatedFontFamilyImportsPrimaryNotFallback() {
        let fallbacks = writeTemp("""
        font-family = JetBrains Mono
        font-family = Noto Sans CJK JP
        """)
        XCTAssertEqual(
            FantasmaConfigLoader.load(path: missingPath(), ghosttyPath: fallbacks).fontFamily,
            "JetBrains Mono"
        )

        // An empty value resets Ghostty's list, so the next one is primary.
        let reset = writeTemp("""
        font-family = JetBrains Mono
        font-family = ""
        font-family = Menlo
        font-family = Noto Sans CJK JP
        """)
        XCTAssertEqual(
            FantasmaConfigLoader.load(path: missingPath(), ghosttyPath: reset).fontFamily,
            "Menlo"
        )

        // fantasma.conf keeps last-assignment-wins.
        let fantasma = writeTemp("""
        font_family = Menlo
        font_family = Monaco
        """)
        XCTAssertEqual(
            FantasmaConfigLoader.load(path: fantasma, ghosttyPath: fallbacks).fontFamily,
            "Monaco"
        )
    }

    func testGhosttyFractionalFontSizeRoundsInsteadOfBeingDropped() {
        let cases = [("16.5", 17), ("15.2", 15), ("18", 18), ("nan", 13), ("inf", 13), ("1e300", 13), ("-4.5", 13)]
        for (raw, expected) in cases {
            let ghostty = writeTemp("font-size = \(raw)\n")
            XCTAssertEqual(
                FantasmaConfigLoader.load(path: missingPath(), ghosttyPath: ghostty).fontSize,
                expected,
                "font-size = \(raw)"
            )
        }
    }

    func testGhosttyCommandStripsDirectAndShellPrefixes() {
        let direct = writeTemp("command = direct:/usr/bin/env fish\n")
        XCTAssertEqual(
            FantasmaConfigLoader.load(path: missingPath(), ghosttyPath: direct).command,
            "/usr/bin/env fish"
        )

        let shell = writeTemp("command = shell: tmux new -A\n")
        XCTAssertEqual(
            FantasmaConfigLoader.load(path: missingPath(), ghosttyPath: shell).command,
            "tmux new -A"
        )

        let emptyPrefix = writeTemp("command = direct:   \n")
        XCTAssertNil(FantasmaConfigLoader.load(path: missingPath(), ghosttyPath: emptyPrefix).command)
    }

    func testShellIntegrationDefaultsOnAndImportsGhosttyNone() {
        XCTAssertTrue(FantasmaConfigLoader.load(path: missingPath(), ghosttyPath: missingPath()).shellIntegration)
        XCTAssertFalse(
            FantasmaConfigLoader.load(path: writeTemp("shell_integration = false"), ghosttyPath: missingPath())
                .shellIntegration
        )
        let none = writeTemp("shell-integration = none")
        XCTAssertFalse(FantasmaConfigLoader.load(path: missingPath(), ghosttyPath: none).shellIntegration)
        XCTAssertTrue(
            FantasmaConfigLoader.load(path: writeTemp("shell_integration = true"), ghosttyPath: none).shellIntegration
        )
        for other in ["detect", "zsh", "fish"] {
            let ghostty = writeTemp("shell-integration = \(other)")
            XCTAssertTrue(FantasmaConfigLoader.load(path: missingPath(), ghosttyPath: ghostty).shellIntegration, other)
        }
    }

    func testNotifyAfterAcceptsZeroAndRejectsNegatives() {
        func load(_ value: String) -> FantasmaConfigLoadResult {
            FantasmaConfigLoader.loadWithDiagnostics(
                path: writeTemp("notify_after = \(value)"), ghosttyPath: missingPath()
            )
        }
        XCTAssertEqual(load("0").config.notifyAfter, 0)
        XCTAssertEqual(load("90").config.notifyAfter, 90)
        let negative = load("-1")
        XCTAssertEqual(negative.config.notifyAfter, 10)
        XCTAssertEqual(negative.diagnostics.map(\.kind), [.invalidValue])
    }

    func testOnlyAPlainZshLoadsTheIntegration() {
        func loads(_ enabled: Bool = true, _ command: String? = nil, _ shell: String = "/bin/zsh") -> Bool {
            TerminalSurface.loadsZshIntegration(enabled: enabled, command: command, loginShell: shell)
        }
        XCTAssertTrue(loads())
        XCTAssertTrue(loads(true, "  "))
        XCTAssertTrue(loads(true, nil, "/opt/homebrew/bin/zsh"))
        XCTAssertFalse(loads(false))
        XCTAssertFalse(loads(true, "tmux attach"))
        XCTAssertFalse(loads(true, nil, "/bin/bash"))
    }

    func testGhosttyThemePairImportAndFantasmaOverrides() {
        let lightDark = writeTemp("theme = light:Solarized Light,dark:Solarized Dark\n")
        let fromLightDark = FantasmaConfigLoader.load(path: missingPath(), ghosttyPath: lightDark)
        XCTAssertEqual(fromLightDark.themeLight, "Solarized Light")
        XCTAssertEqual(fromLightDark.themeDark, "Solarized Dark")

        let darkLight = writeTemp("theme = dark:Catppuccin Mocha,light:Catppuccin Latte\n")
        let fromDarkLight = FantasmaConfigLoader.load(path: missingPath(), ghosttyPath: darkLight)
        XCTAssertEqual(fromDarkLight.themeLight, "Catppuccin Latte")
        XCTAssertEqual(fromDarkLight.themeDark, "Catppuccin Mocha")

        // Base `theme` in fantasma.conf overrides the Ghostty light/dark pair cleanly.
        let fantasmaThemeOnly = writeTemp("theme = Nord\n")
        let overriddenBase = FantasmaConfigLoader.load(path: fantasmaThemeOnly, ghosttyPath: lightDark)
        XCTAssertEqual(overriddenBase.theme, "Nord")
        XCTAssertNil(overriddenBase.themeLight)
        XCTAssertNil(overriddenBase.themeDark)

        // Side-specific override keeps the opposite Ghostty side intact.
        let fantasmaDarkOnly = writeTemp("theme_dark = Dracula\n")
        let overriddenDark = FantasmaConfigLoader.load(path: fantasmaDarkOnly, ghosttyPath: lightDark)
        XCTAssertEqual(overriddenDark.themeLight, "Solarized Light")
        XCTAssertEqual(overriddenDark.themeDark, "Dracula")

        // Explicit empty side clears just that Ghostty-inherited side.
        let fantasmaClearLight = writeTemp("theme_light =\n")
        let clearedLight = FantasmaConfigLoader.load(path: fantasmaClearLight, ghosttyPath: lightDark)
        XCTAssertNil(clearedLight.themeLight)
        XCTAssertEqual(clearedLight.themeDark, "Solarized Dark")
    }

    func testGhosttyPaddingCommaSyntaxAndFallbackToY() {
        let commaX = writeTemp("""
        window-padding-x = 10,12
        window-padding-y = 4
        """)
        XCTAssertEqual(
            FantasmaConfigLoader.load(path: missingPath(), ghosttyPath: commaX).padding,
            10
        )

        let invalidXFallbackToY = writeTemp("""
        window-padding-x = bogus
        window-padding-y = 6,8
        """)
        XCTAssertEqual(
            FantasmaConfigLoader.load(path: missingPath(), ghosttyPath: invalidXFallbackToY).padding,
            6
        )

        let negativeXFallbackToY = writeTemp("""
        window-padding-x = -4
        window-padding-y = 12
        """)
        XCTAssertEqual(
            FantasmaConfigLoader.load(path: missingPath(), ghosttyPath: negativeXFallbackToY).padding,
            12
        )

        let partialCommaX = writeTemp("""
        window-padding-x = -1,14
        window-padding-y = 4
        """)
        XCTAssertEqual(
            FantasmaConfigLoader.load(path: missingPath(), ghosttyPath: partialCommaX).padding,
            14
        )
    }

    @MainActor
    func testSurfaceCommandWrapsCustomCommandInLoginShell() {
        XCTAssertEqual(
            TerminalSurface.surfaceCommand(custom: nil, loginShell: "/bin/zsh"),
            "/bin/sh -c 'exec '\\''/bin/zsh'\\'' -l'"
        )
        XCTAssertEqual(
            TerminalSurface.surfaceCommand(custom: "   ", loginShell: "/bin/zsh"),
            "/bin/sh -c 'exec '\\''/bin/zsh'\\'' -l'"
        )
        XCTAssertEqual(
            TerminalSurface.surfaceCommand(custom: "rex-attach -s 'my session'", loginShell: "/bin/zsh"),
            "/bin/sh -c 'exec '\\''/bin/zsh'\\'' -l -c '\\''rex-attach -s '\\''\\'\\'''\\''my session'\\''\\'\\'''\\'''\\'''"
        )
    }

    func testCursorStyleAndBackgroundOpacityDefaults() {
        let config = FantasmaConfig()
        XCTAssertEqual(config.cursorStyle, .block)
        XCTAssertEqual(config.backgroundOpacity, 1.0, accuracy: 0.0001)
    }

    func testCursorStyleAndBackgroundOpacityFantasmaKeys() {
        let barAndAlpha = writeTemp("""
        cursor_style = bar
        background_opacity = 0.85
        """)
        let loaded = FantasmaConfigLoader.loadWithDiagnostics(path: barAndAlpha, ghosttyPath: missingPath())
        XCTAssertTrue(loaded.diagnostics.isEmpty)
        XCTAssertEqual(loaded.config.cursorStyle, .bar)
        XCTAssertEqual(loaded.config.backgroundOpacity, 0.85, accuracy: 0.0001)

        let dashAndCase = writeTemp("""
        cursor-style = UNDERLINE
        background-opacity = 0.1
        """)
        let loadedDash = FantasmaConfigLoader.loadWithDiagnostics(path: dashAndCase, ghosttyPath: missingPath())
        XCTAssertTrue(loadedDash.diagnostics.isEmpty)
        XCTAssertEqual(loadedDash.config.cursorStyle, .underline)
        XCTAssertEqual(loadedDash.config.backgroundOpacity, 0.1, accuracy: 0.0001)

        let fullOpaque = writeTemp("""
        cursor_style = block
        background_opacity = 1
        """)
        let loadedOpaque = FantasmaConfigLoader.loadWithDiagnostics(path: fullOpaque, ghosttyPath: missingPath())
        XCTAssertTrue(loadedOpaque.diagnostics.isEmpty)
        XCTAssertEqual(loadedOpaque.config.cursorStyle, .block)
        XCTAssertEqual(loadedOpaque.config.backgroundOpacity, 1.0, accuracy: 0.0001)
    }

    func testCursorStyleAndBackgroundOpacityInvalidDiagnostics() {
        let invalid = writeTemp("""
        cursor_style = hollow
        background_opacity = 0.09
        background_opacity = 1.01
        background_opacity = nan
        background_opacity = inf
        background_opacity = bogus
        """)
        let loaded = FantasmaConfigLoader.loadWithDiagnostics(path: invalid, ghosttyPath: missingPath())
        XCTAssertEqual(loaded.config.cursorStyle, .block)
        XCTAssertEqual(loaded.config.backgroundOpacity, 1.0, accuracy: 0.0001)
        XCTAssertEqual(loaded.diagnostics.count, 6)
        XCTAssertTrue(loaded.diagnostics.allSatisfy { $0.kind == .invalidValue })
        XCTAssertEqual(loaded.diagnostics.first?.key, "cursor_style")
        XCTAssertTrue(loaded.diagnostics.dropFirst().allSatisfy { $0.key == "background_opacity" })
    }

    func testGhosttyCursorStyleAndBackgroundOpacityParityAndOverrides() {
        let ghostty = writeTemp("""
        cursor-style = bar
        background-opacity = 0.75
        """)
        let fromGhostty = FantasmaConfigLoader.load(path: missingPath(), ghosttyPath: ghostty)
        XCTAssertEqual(fromGhostty.cursorStyle, .bar)
        XCTAssertEqual(fromGhostty.backgroundOpacity, 0.75, accuracy: 0.0001)

        let invalidGhostty = writeTemp("""
        cursor-style = beam
        background-opacity = 0.05
        """)
        let fromInvalidGhostty = FantasmaConfigLoader.loadWithDiagnostics(path: missingPath(), ghosttyPath: invalidGhostty)
        XCTAssertTrue(fromInvalidGhostty.diagnostics.isEmpty)
        XCTAssertEqual(fromInvalidGhostty.config.cursorStyle, .block)
        XCTAssertEqual(fromInvalidGhostty.config.backgroundOpacity, 1.0, accuracy: 0.0001)

        let fantasmaOverride = writeTemp("""
        cursor_style = underline
        background_opacity = 0.9
        """)
        let overridden = FantasmaConfigLoader.load(path: fantasmaOverride, ghosttyPath: ghostty)
        XCTAssertEqual(overridden.cursorStyle, .underline)
        XCTAssertEqual(overridden.backgroundOpacity, 0.9, accuracy: 0.0001)
    }

    @MainActor
    func testTerminalSurfaceCursorStyleMapping() {
        XCTAssertEqual(TerminalSurface.terminalCursorStyle(.block), .block)
        XCTAssertEqual(TerminalSurface.terminalCursorStyle(.bar), .bar)
        XCTAssertEqual(TerminalSurface.terminalCursorStyle(.underline), .underline)
    }
}
