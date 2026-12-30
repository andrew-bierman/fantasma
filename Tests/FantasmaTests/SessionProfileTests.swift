import XCTest
@testable import Fantasma

final class SessionProfileTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("fantasma-profile-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let scratch {
            try? FileManager.default.removeItem(at: scratch)
        }
    }

    private func writeTemp(_ text: String, name: String = "profiles-\(UUID().uuidString).conf") throws -> String {
        let url = scratch.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    private func missingPath(_ name: String = "missing-\(UUID().uuidString).conf") -> String {
        scratch.appendingPathComponent(name).path
    }

    private func assertSendable<T: Sendable>(_: T) {}

    // MARK: - Model, Codable, Sendable, and Tilde Expansion

    func testProfileModelConformancesAndCodableRoundTrip() throws {
        let profile = SessionProfile(
            name: "work.dev-1",
            workingDirectory: "/Users/test/Code/fantasma",
            command: "/bin/zsh -l",
            theme: "Dracula",
            fontSize: 14,
            floatWidth: 720,
            floatHeight: 460,
            env: ["EDITOR": "nvim", "RUST_LOG": "debug"],
            clearOnOpen: false
        )

        XCTAssertEqual(profile.id, "work.dev-1")
        assertSendable(profile)
        assertSendable(SessionProfileLoadResult(profiles: [profile]))
        assertSendable(SessionProfileDiagnostic(
            line: 1,
            kind: .unknownKey,
            profile: "work.dev-1",
            key: "foo",
            message: "msg"
        ))
        assertSendable(SessionProfileError.invalidProfileName("bad name"))

        let encoded = try JSONEncoder().encode(profile)
        let decoded = try JSONDecoder().decode(SessionProfile.self, from: encoded)
        XCTAssertEqual(decoded, profile)

        // Minimal JSON without `env` decodes with an empty dictionary.
        let minimalJSON = Data(#"{"name":"minimal"}"#.utf8)
        let minimal = try JSONDecoder().decode(SessionProfile.self, from: minimalJSON)
        XCTAssertEqual(minimal, SessionProfile(name: "minimal"))
        XCTAssertEqual(minimal.env, [:])
    }

    func testResolvedWorkingDirectoryExpandsTildeAndRejectsUnsafeInputs() {
        let fakeHome = "/Users/fake-home"

        XCTAssertEqual(
            SessionProfile(name: "a", workingDirectory: "~").resolvedWorkingDirectory(homeDirectory: fakeHome),
            fakeHome
        )
        XCTAssertEqual(
            SessionProfile(name: "a", workingDirectory: "~/Code/fantasma").resolvedWorkingDirectory(homeDirectory: fakeHome),
            "/Users/fake-home/Code/fantasma"
        )
        XCTAssertEqual(
            SessionProfile(name: "a", workingDirectory: "/opt/work").resolvedWorkingDirectory(homeDirectory: fakeHome),
            "/opt/work"
        )
        XCTAssertNil(SessionProfile(name: "a", workingDirectory: nil).resolvedWorkingDirectory(homeDirectory: fakeHome))
        XCTAssertNil(SessionProfile(name: "a", workingDirectory: "   ").resolvedWorkingDirectory(homeDirectory: fakeHome))
        XCTAssertNil(SessionProfile(name: "a", workingDirectory: "/bad\0path").resolvedWorkingDirectory(homeDirectory: fakeHome))
        XCTAssertNil(SessionProfile(name: "a", workingDirectory: "/bad\npath").resolvedWorkingDirectory(homeDirectory: fakeHome))
    }

    // MARK: - Multi-Profile Parsing, Comments, CRLF & UTF-8 BOM

    func testParseMultipleProfilesWithAllFieldsDashAliasesAndEnv() {
        let fakeHome = "/Users/tester"
        let input = """
        # Fantasma profiles file

        [profile.dev] # primary workspace
        working_directory = ~/Code/fantasma
        command = "/path/a" "/path/b"
        theme = Dracula
        font_size = 15
        float_width = 760
        float_height = 480
        clear_on_open = false
        env.EDITOR = nvim
        env.PADDED = "  spaced value  "
        env.EMPTY_QUOTED = ""
        env.EMPTY_BARE =

        [profile.work.prod-1_a]
        working-directory = ~
        command = '/opt/bin/tail' '/var/log/app.log'
        theme = Nord
        font-size = 12
        float-width = 900
        float-height = 400
        clear-on-open = YES
        ENV.LOG_LEVEL = warn
        """

        let result = SessionProfileCatalog.parse(input, homeDirectory: fakeHome)
        XCTAssertTrue(result.primaryReadable)
        XCTAssertTrue(result.diagnostics.isEmpty, "Unexpected diagnostics: \(result.diagnostics)")
        XCTAssertEqual(result.profiles.count, 2)

        let dev = result.profile(named: "dev")
        XCTAssertEqual(dev, SessionProfile(
            name: "dev",
            workingDirectory: "/Users/tester/Code/fantasma",
            command: #""/path/a" "/path/b""#,
            theme: "Dracula",
            fontSize: 15,
            floatWidth: 760,
            floatHeight: 480,
            env: [
                "EDITOR": "nvim",
                "PADDED": "  spaced value  ",
                "EMPTY_QUOTED": "",
                "EMPTY_BARE": "",
            ],
            clearOnOpen: false
        ))

        let prod = result.profile(named: "work.prod-1_a")
        XCTAssertEqual(prod, SessionProfile(
            name: "work.prod-1_a",
            workingDirectory: "/Users/tester",
            command: "'/opt/bin/tail' '/var/log/app.log'",
            theme: "Nord",
            fontSize: 12,
            floatWidth: 900,
            floatHeight: 400,
            env: ["LOG_LEVEL": "warn"],
            clearOnOpen: true
        ))
        XCTAssertNil(result.profile(named: "nonexistent"))
    }

    func testParseHandlesCRLFAndUTF8BOMInMemoryAndOnDisk() throws {
        let fakeHome = "/Users/bom-home"
        let crlfWithBOM = "\u{FEFF}# header\r\n[profile.alpha]\r\nworking_directory = ~/src\r\ntheme = Nord\r\nfont_size = 14\r\nclear_on_open = false\r\n"
        let inMemory = SessionProfileCatalog.parse(crlfWithBOM, homeDirectory: fakeHome)
        XCTAssertTrue(inMemory.primaryReadable)
        XCTAssertTrue(inMemory.diagnostics.isEmpty, "Unexpected diagnostics: \(inMemory.diagnostics)")
        XCTAssertEqual(inMemory.profiles, [
            SessionProfile(
                name: "alpha",
                workingDirectory: "/Users/bom-home/src",
                theme: "Nord",
                fontSize: 14,
                clearOnOpen: false
            ),
        ])

        // Raw UTF-8 BOM bytes [0xEF, 0xBB, 0xBF] on disk with CRLF endings.
        let diskURL = scratch.appendingPathComponent("bom-crlf.conf")
        var rawBytes = Data([0xEF, 0xBB, 0xBF])
        rawBytes.append(Data("[profile.disk]\r\ntheme = Dracula\r\nunknown_key = nope\r\n".utf8))
        try rawBytes.write(to: diskURL)

        let fromDisk = SessionProfileCatalog.loadWithDiagnostics(path: diskURL.path, homeDirectory: fakeHome)
        XCTAssertTrue(fromDisk.primaryReadable)
        XCTAssertEqual(fromDisk.profiles, [SessionProfile(name: "disk", theme: "Dracula")])
        XCTAssertEqual(fromDisk.diagnostics.count, 1)
        XCTAssertEqual(fromDisk.diagnostics[0].kind, .unknownKey)
        XCTAssertEqual(fromDisk.diagnostics[0].line, 3)
        XCTAssertEqual(fromDisk.diagnostics[0].profile, "disk")
        XCTAssertEqual(fromDisk.diagnostics[0].key, "unknown_key")
    }

    // MARK: - Diagnostics: Sections, Duplicates, Unknown Keys & Themes

    func testDiagnosticsForMalformedSectionsDuplicatesAndKeysOutsideSections() {
        let input = """
        theme = Dracula
        [profile.good]
        font_size = 14
        [profile.unclosed
        font_size = 20
        [profile.trailing] garbage
        font_size = 22
        [other.section]
        font_size = 24
        [profile]
        font_size = 26
        []
        font_size = 28
        [profile.good]
        font_size = 30
        [profile.after]
        font_size = 16
        """

        let result = SessionProfileCatalog.parse(input)
        // Keys inside broken or duplicate sections must never bleed into `good`.
        XCTAssertEqual(result.profiles, [
            SessionProfile(name: "good", fontSize: 14),
            SessionProfile(name: "after", fontSize: 16),
        ])

        XCTAssertEqual(result.diagnostics.map(\.kind), [
            .keyOutsideSection,
            .malformedSection,
            .malformedSection,
            .malformedSection,
            .malformedSection,
            .malformedSection,
            .duplicateProfile,
        ])
        XCTAssertEqual(result.diagnostics.map(\.line), [1, 4, 6, 8, 10, 12, 14])
        XCTAssertEqual(result.diagnostics.last?.profile, "good")
    }

    func testDiagnosticsForUnknownKeysMalformedLinesAndUnknownTheme() {
        let input = """
        [profile.ops]
        missing_separator_line
        = orphan_value
        theme = "   "
        unknown_setting = 123
        theme = NotARealTheme
        font_size = 15
        """

        let result = SessionProfileCatalog.parse(input)
        XCTAssertEqual(result.profiles, [
            SessionProfile(name: "ops", theme: "NotARealTheme", fontSize: 15),
        ])
        XCTAssertEqual(result.diagnostics.map(\.kind), [
            .missingSeparator,
            .emptyKey,
            .emptyValue,
            .unknownKey,
            .unknownTheme,
        ])
        XCTAssertEqual(result.diagnostics.map(\.line), [2, 3, 4, 5, 6])
        XCTAssertEqual(result.diagnostics.map(\.key), [nil, nil, "theme", "unknown_setting", "theme"])
        XCTAssertTrue(result.diagnostics.allSatisfy { $0.profile == "ops" })
    }

    // MARK: - Strict Validation: Profile Names, Env Keys, Font & Float Bounds

    func testProfileNameValidationStrictRegex() {
        for valid in ["default", "dev-1", "work.prod_2", "A0._-", "z"] {
            XCTAssertTrue(SessionProfileCatalog.isValidProfileName(valid), "Expected valid: \(valid)")
        }
        for invalid in ["", "bad name", "a/b", "a:b", "foo@bar", "[dev]", "café", "dev\n", "a\0b"] {
            XCTAssertFalse(SessionProfileCatalog.isValidProfileName(invalid), "Expected invalid: \(invalid)")
        }

        let input = """
        [profile.valid_1]
        font_size = 14
        [profile.]
        font_size = 20
        [profile.bad name]
        font_size = 22
        [profile.a/b]
        font_size = 24
        """
        let result = SessionProfileCatalog.parse(input)
        XCTAssertEqual(result.profiles, [SessionProfile(name: "valid_1", fontSize: 14)])
        XCTAssertEqual(result.diagnostics.map(\.kind), [
            .invalidProfileName,
            .invalidProfileName,
            .invalidProfileName,
        ])
        XCTAssertEqual(result.diagnostics.map(\.line), [3, 5, 7])
        XCTAssertEqual(result.diagnostics.map(\.profile), ["", "bad name", "a/b"])
    }

    func testEnvKeyValidationAndInvalidEnvValues() {
        for valid in ["EDITOR", "_PRIVATE", "PATH_2", "a1_B2", "_"] {
            XCTAssertTrue(SessionProfileCatalog.isValidEnvKey(valid), "Expected valid: \(valid)")
        }
        for invalid in ["", "1BAD", "BAD-KEY", "A.B", "SPACE KEY", "KEY=VAL", "CAFÉ"] {
            XCTAssertFalse(SessionProfileCatalog.isValidEnvKey(invalid), "Expected invalid: \(invalid)")
        }

        let input = """
        [profile.envtest]
        env. = empty
        env.1BAD = starts_with_digit
        env.BAD-KEY = has_dash
        env.NUL_VAL = bad\0value
        env.GOOD_KEY = ok
        """
        let result = SessionProfileCatalog.parse(input)
        XCTAssertEqual(result.profiles, [
            SessionProfile(name: "envtest", env: ["GOOD_KEY": "ok"]),
        ])
        XCTAssertEqual(result.diagnostics.map(\.kind), [
            .invalidEnvKey,
            .invalidEnvKey,
            .invalidEnvKey,
            .invalidValue,
        ])
        XCTAssertEqual(result.diagnostics.map(\.line), [2, 3, 4, 5])
    }

    func testFontSizeFloatDimensionsAndBoolBounds() {
        let invalidInput = """
        [profile.bounds]
        font_size = 14
        font_size = 3
        font_size = 65
        font_size = 0
        font_size = -4
        font_size = nope
        float_width = 500
        float_width = 319
        float_height = 300
        float_height = 179
        clear_on_open = false
        clear_on_open = maybe
        """
        let invalid = SessionProfileCatalog.parse(invalidInput)
        // Earlier valid values survive subsequent invalid overrides.
        XCTAssertEqual(invalid.profiles, [
            SessionProfile(
                name: "bounds",
                fontSize: 14,
                floatWidth: 500,
                floatHeight: 300,
                clearOnOpen: false
            ),
        ])
        XCTAssertEqual(invalid.diagnostics.map(\.kind), Array(repeating: .invalidValue, count: 8))
        XCTAssertEqual(invalid.diagnostics.map(\.line), [3, 4, 5, 6, 7, 9, 11, 13])

        let boundaryInput = """
        [profile.min]
        font_size = 4
        float_width = 320
        float_height = 180
        clear_on_open = 0

        [profile.max]
        font_size = 64
        clear_on_open = 1
        """
        let valid = SessionProfileCatalog.parse(boundaryInput)
        XCTAssertTrue(valid.diagnostics.isEmpty, "Unexpected diagnostics: \(valid.diagnostics)")
        XCTAssertEqual(valid.profiles, [
            SessionProfile(name: "min", fontSize: 4, floatWidth: 320, floatHeight: 180, clearOnOpen: false),
            SessionProfile(name: "max", fontSize: 64, clearOnOpen: true),
        ])
    }

    // MARK: - Serialization Round-Trip & Validation Errors

    func testSerializeAndParseRoundTripPreservesAllFieldsAndQuoting() throws {
        let profiles = [
            SessionProfile(
                name: "dev",
                workingDirectory: "/Users/test/My Projects/fantasma",
                command: #""/path/a" "/path/b""#,
                theme: "Dracula",
                fontSize: 14,
                floatWidth: 720,
                floatHeight: 460,
                env: [
                    "Z_LAST": "  padded  ",
                    "A_EMPTY": "",
                    "M_QUOTED": #"a "quoted" \path""#,
                    "B_SIMPLE": "plain",
                ],
                clearOnOpen: false
            ),
            SessionProfile(
                name: "single-quote",
                command: "rex-attach -s 'my session'",
                theme: "Nord",
                fontSize: 13,
                clearOnOpen: true
            ),
        ]

        let text = try SessionProfileCatalog.serialize(profiles)
        // Env keys are emitted in deterministic sorted order.
        let aIndex = try XCTUnwrap(text.range(of: "env.A_EMPTY")?.lowerBound)
        let bIndex = try XCTUnwrap(text.range(of: "env.B_SIMPLE")?.lowerBound)
        let mIndex = try XCTUnwrap(text.range(of: "env.M_QUOTED")?.lowerBound)
        let zIndex = try XCTUnwrap(text.range(of: "env.Z_LAST")?.lowerBound)
        XCTAssertTrue(aIndex < bIndex && bIndex < mIndex && mIndex < zIndex)

        let reparsed = SessionProfileCatalog.parse(text, homeDirectory: "/Users/test")
        XCTAssertTrue(reparsed.diagnostics.isEmpty, "Unexpected diagnostics: \(reparsed.diagnostics)")
        XCTAssertEqual(reparsed.profiles, profiles)
    }

    func testSerializeRejectsInvalidProfilesWithTypedErrors() {
        XCTAssertThrowsError(try SessionProfileCatalog.serialize([SessionProfile(name: "bad name")])) { error in
            XCTAssertEqual(error as? SessionProfileError, .invalidProfileName("bad name"))
        }
        XCTAssertThrowsError(try SessionProfileCatalog.serialize([
            SessionProfile(name: "dup"),
            SessionProfile(name: "dup"),
        ])) { error in
            XCTAssertEqual(error as? SessionProfileError, .duplicateProfileName("dup"))
        }
        XCTAssertThrowsError(try SessionProfileCatalog.serialize([
            SessionProfile(name: "p", env: ["1BAD": "x"]),
        ])) { error in
            XCTAssertEqual(error as? SessionProfileError, .invalidEnvKey(profile: "p", key: "1BAD"))
        }
        XCTAssertThrowsError(try SessionProfileCatalog.serialize([
            SessionProfile(name: "p", env: ["GOOD": "line1\nline2"]),
        ])) { error in
            XCTAssertEqual(error as? SessionProfileError, .invalidEnvValue(profile: "p", key: "GOOD"))
        }
        XCTAssertThrowsError(try SessionProfileCatalog.serialize([
            SessionProfile(name: "p", fontSize: 3),
        ])) { error in
            XCTAssertEqual(error as? SessionProfileError, .invalidFontSize(profile: "p", value: 3))
        }
        XCTAssertThrowsError(try SessionProfileCatalog.serialize([
            SessionProfile(name: "p", fontSize: 65),
        ])) { error in
            XCTAssertEqual(error as? SessionProfileError, .invalidFontSize(profile: "p", value: 65))
        }
        XCTAssertThrowsError(try SessionProfileCatalog.serialize([
            SessionProfile(name: "p", floatWidth: 319),
        ])) { error in
            XCTAssertEqual(error as? SessionProfileError, .invalidFloatWidth(profile: "p", value: 319))
        }
        XCTAssertThrowsError(try SessionProfileCatalog.serialize([
            SessionProfile(name: "p", floatHeight: 179),
        ])) { error in
            XCTAssertEqual(error as? SessionProfileError, .invalidFloatHeight(profile: "p", value: 179))
        }
        XCTAssertThrowsError(try SessionProfileCatalog.serialize([
            SessionProfile(name: "p", workingDirectory: "   "),
        ])) { error in
            XCTAssertEqual(error as? SessionProfileError, .invalidWorkingDirectory(profile: "p"))
        }
        XCTAssertThrowsError(try SessionProfileCatalog.serialize([
            SessionProfile(name: "p", command: "ls\npwd"),
        ])) { error in
            XCTAssertEqual(error as? SessionProfileError, .invalidCommand(profile: "p"))
        }
        XCTAssertThrowsError(try SessionProfileCatalog.serialize([
            SessionProfile(name: "p", theme: ""),
        ])) { error in
            XCTAssertEqual(error as? SessionProfileError, .invalidTheme(profile: "p"))
        }
    }

    // MARK: - Disk Loading & Symlink-Safe Atomic Save (0600)

    func testLoadMissingUnreadableAndInvalidUTF8Files() throws {
        let missing = SessionProfileCatalog.loadWithDiagnostics(path: missingPath())
        XCTAssertTrue(missing.primaryReadable)
        XCTAssertEqual(missing.profiles, [])
        XCTAssertEqual(missing.diagnostics, [])

        let unreadable = try writeTemp("[profile.dev]\ntheme = Dracula\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadable)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: unreadable) }

        let denied = SessionProfileCatalog.loadWithDiagnostics(path: unreadable)
        XCTAssertFalse(denied.primaryReadable)
        XCTAssertEqual(denied.profiles, [])
        XCTAssertEqual(denied.diagnostics.map(\.kind), [.unreadableFile])
        XCTAssertNil(denied.diagnostics.first?.line)

        let badUTF8URL = scratch.appendingPathComponent("invalid-utf8.conf")
        try Data([0xFF, 0xFE, 0xFD]).write(to: badUTF8URL)
        let invalidUTF8 = SessionProfileCatalog.loadWithDiagnostics(path: badUTF8URL.path)
        XCTAssertFalse(invalidUTF8.primaryReadable)
        XCTAssertEqual(invalidUTF8.diagnostics.map(\.kind), [.unreadableFile])
    }

    func testSaveCreatesDirectoriesEnforces0600PermissionsAndLeavesNoTempFiles() throws {
        let fm = FileManager.default
        let fakeHome = scratch.appendingPathComponent("home")
        let targetDir = fakeHome.appendingPathComponent(".config/fantasma")
        let targetFile = targetDir.appendingPathComponent("profiles.conf")

        let profiles = SessionProfileCatalog.builtInPresets(homeDirectory: fakeHome.path)
        try SessionProfileCatalog.save(profiles, homeDirectory: fakeHome.path)

        let attrs = try fm.attributesOfItem(atPath: targetFile.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(perms, 0o600)

        let entries = try fm.contentsOfDirectory(atPath: targetDir.path)
        XCTAssertEqual(entries, ["profiles.conf"])

        let loaded = SessionProfileCatalog.loadWithDiagnostics(homeDirectory: fakeHome.path)
        XCTAssertTrue(loaded.primaryReadable)
        XCTAssertTrue(loaded.diagnostics.isEmpty, "Unexpected diagnostics: \(loaded.diagnostics)")
        XCTAssertEqual(loaded.profiles, profiles)

        // Overwriting a loosely-permissioned existing file tightens permissions to 0600.
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: targetFile.path)
        let updated = [SessionProfile(name: "focus", theme: "Nord", fontSize: 16)]
        try SessionProfileCatalog.save(updated, homeDirectory: fakeHome.path)

        let updatedAttrs = try fm.attributesOfItem(atPath: targetFile.path)
        XCTAssertEqual((updatedAttrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(SessionProfileCatalog.load(homeDirectory: fakeHome.path), updated)
    }

    func testSavePreservesExistingAndDanglingSymlinksAndRejectsCyclicSymlinks() throws {
        let fm = FileManager.default

        // 1. Existing relative symlink: target updates atomically with 0600; symlink stays a symlink.
        let realDir = scratch.appendingPathComponent("real")
        try fm.createDirectory(at: realDir, withIntermediateDirectories: true)
        let realTarget = realDir.appendingPathComponent("profiles.conf")
        try "[profile.old]\ntheme = Dracula\n".write(to: realTarget, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: realTarget.path)

        let existingLink = scratch.appendingPathComponent("profiles-link.conf")
        try fm.createSymbolicLink(atPath: existingLink.path, withDestinationPath: "real/profiles.conf")

        let savedProfiles = [SessionProfile(name: "linked", theme: "Nord", fontSize: 15)]
        try SessionProfileCatalog.save(savedProfiles, path: existingLink.path)

        let linkAttrs = try fm.attributesOfItem(atPath: existingLink.path)
        XCTAssertEqual(linkAttrs[.type] as? FileAttributeType, .typeSymbolicLink)
        let targetAttrs = try fm.attributesOfItem(atPath: realTarget.path)
        XCTAssertEqual((targetAttrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(SessionProfileCatalog.load(path: existingLink.path), savedProfiles)

        // 2. Dangling relative symlink: missing parent dirs and target created with 0600; symlink preserved.
        let danglingLink = scratch.appendingPathComponent("dangling-profiles.conf")
        let relativeDest = "nested/sub/real-profiles.conf"
        try fm.createSymbolicLink(atPath: danglingLink.path, withDestinationPath: relativeDest)

        let missingDangling = SessionProfileCatalog.loadWithDiagnostics(path: danglingLink.path)
        XCTAssertTrue(missingDangling.primaryReadable)
        XCTAssertEqual(missingDangling.profiles, [])
        XCTAssertEqual(missingDangling.diagnostics, [])

        try SessionProfileCatalog.save(savedProfiles, path: danglingLink.path)
        let danglingAttrs = try fm.attributesOfItem(atPath: danglingLink.path)
        XCTAssertEqual(danglingAttrs[.type] as? FileAttributeType, .typeSymbolicLink)
        let resolvedDanglingTarget = scratch.appendingPathComponent(relativeDest)
        let danglingTargetAttrs = try fm.attributesOfItem(atPath: resolvedDanglingTarget.path)
        XCTAssertEqual((danglingTargetAttrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(SessionProfileCatalog.load(path: danglingLink.path), savedProfiles)

        // 3. Cyclic symlink (ELOOP): load reports unreadableFile, save throws `.symlinkLoop`.
        let loopA = scratch.appendingPathComponent("loop-a.conf")
        let loopB = scratch.appendingPathComponent("loop-b.conf")
        try fm.createSymbolicLink(atPath: loopA.path, withDestinationPath: "loop-b.conf")
        try fm.createSymbolicLink(atPath: loopB.path, withDestinationPath: "loop-a.conf")

        let loopLoad = SessionProfileCatalog.loadWithDiagnostics(path: loopA.path)
        XCTAssertFalse(loopLoad.primaryReadable)
        XCTAssertEqual(loopLoad.diagnostics.map(\.kind), [.unreadableFile])

        XCTAssertThrowsError(try SessionProfileCatalog.save(savedProfiles, path: loopA.path)) { error in
            guard case .symlinkLoop = error as? SessionProfileError else {
                XCTFail("Expected .symlinkLoop, got \(error)")
                return
            }
        }
    }

    func testSaveValidationFailureDoesNotTouchDisk() {
        let targetPath = scratch.appendingPathComponent("never-created/profiles.conf").path
        XCTAssertThrowsError(try SessionProfileCatalog.save(
            [SessionProfile(name: "bad name")],
            path: targetPath
        ))
        XCTAssertFalse(FileManager.default.fileExists(atPath: targetPath))
    }

    // MARK: - Config Override Resolution

    func testResolveOverridesFieldsWithoutMutatingBaseConfig() {
        var base = FantasmaConfig()
        base.theme = "Dracula"
        base.themeLight = "iTerm2 Solarized Light"
        base.themeDark = "Dracula"
        base.fontSize = 13
        base.padding = 12
        base.clearOnOpen = true
        base.copyOnSelect = false
        base.fontFamily = "JetBrains Mono"
        base.floatWidth = 600
        base.floatHeight = 400
        base.floatX = 80
        base.floatY = 90
        base.normalTitleBar = false
        base.menuBarIcon = false
        base.hotkey = "cmd+grave"
        base.linkUrl = false
        base.rememberFrame = false
        base.command = "/bin/zsh"
        base.shellIntegration = false
        base.notifyAfter = 30

        let snapshot = base
        let profile = SessionProfile(
            name: "focus",
            workingDirectory: "/Users/test/work",
            command: "/opt/homebrew/bin/fish",
            theme: "Nord",
            fontSize: 16,
            floatWidth: 900,
            floatHeight: 560,
            env: ["EDITOR": "nvim"],
            clearOnOpen: false
        )

        let resolved = SessionProfileCatalog.resolve(profile: profile, over: base)

        // Base config is untouched.
        XCTAssertEqual(base, snapshot)

        // Profile overrides applied cleanly, and explicit theme clears inherited light/dark pair.
        XCTAssertEqual(resolved.theme, "Nord")
        XCTAssertNil(resolved.themeLight)
        XCTAssertNil(resolved.themeDark)
        XCTAssertEqual(resolved.fontSize, 16)
        XCTAssertEqual(resolved.floatWidth, 900)
        XCTAssertEqual(resolved.floatHeight, 560)
        XCTAssertEqual(resolved.command, "/opt/homebrew/bin/fish")
        XCTAssertEqual(resolved.clearOnOpen, false)

        // Unrelated base config fields are preserved verbatim.
        XCTAssertEqual(resolved.padding, 12)
        XCTAssertEqual(resolved.copyOnSelect, false)
        XCTAssertEqual(resolved.fontFamily, "JetBrains Mono")
        XCTAssertEqual(resolved.floatX, 80)
        XCTAssertEqual(resolved.floatY, 90)
        XCTAssertEqual(resolved.normalTitleBar, false)
        XCTAssertEqual(resolved.menuBarIcon, false)
        XCTAssertEqual(resolved.hotkey, "cmd+grave")
        XCTAssertEqual(resolved.linkUrl, false)
        XCTAssertEqual(resolved.rememberFrame, false)
        XCTAssertEqual(resolved.shellIntegration, false)
        XCTAssertEqual(resolved.notifyAfter, 30)
    }

    func testResolveWithNilOrOutOfBoundsProfileFieldsPreservesBase() {
        var base = FantasmaConfig()
        base.theme = "Dracula"
        base.themeLight = "Rose Pine Dawn"
        base.themeDark = "Rose Pine"
        base.fontSize = 14
        base.floatWidth = 620
        base.floatHeight = 380
        base.command = "/bin/zsh"
        base.clearOnOpen = false

        let emptyProfile = SessionProfile(name: "inherit-all")
        XCTAssertEqual(SessionProfileCatalog.resolve(profile: emptyProfile, over: base), base)

        let malformedProfile = SessionProfile(
            name: "bad-values",
            command: "ls\npwd",
            theme: "   ",
            fontSize: 999,
            floatWidth: 100,
            floatHeight: 50,
            clearOnOpen: nil
        )
        XCTAssertEqual(SessionProfileCatalog.resolve(profile: malformedProfile, over: base), base)
    }

    func testResolveEnvironmentMergesWithoutMutatingBaseAndFiltersInvalidEntries() {
        let base = ["PATH": "/usr/bin", "EDITOR": "vi"]
        let profile = SessionProfile(
            name: "dev",
            env: [
                "EDITOR": "nvim",
                "RUST_LOG": "info",
                "1INVALID": "ignored",
                "BAD_NUL": "nope\0value",
            ]
        )

        let merged = SessionProfileCatalog.resolveEnvironment(profile: profile, over: base)
        XCTAssertEqual(base, ["PATH": "/usr/bin", "EDITOR": "vi"])
        XCTAssertEqual(merged, [
            "PATH": "/usr/bin",
            "EDITOR": "nvim",
            "RUST_LOG": "info",
        ])
    }

    // MARK: - Built-in Presets & Default Template

    func testBuiltInPresetsAreValidUseBundledThemesAndRoundTripCleanly() throws {
        let fakeHome = "/Users/presets"
        let presets = SessionProfileCatalog.builtInPresets(homeDirectory: fakeHome)

        XCTAssertEqual(presets.map(\.name), SessionProfileCatalog.presetNames)
        XCTAssertEqual(SessionProfileCatalog.presetNames, ["default", "focus", "logs", "scratch"])
        XCTAssertNoThrow(try SessionProfileCatalog.validate(presets))

        for preset in presets {
            XCTAssertEqual(
                SessionProfileCatalog.builtInPreset(named: preset.name, homeDirectory: fakeHome),
                preset
            )
            if let theme = preset.theme {
                XCTAssertNotNil(
                    ThemeCatalog.bundled.theme(named: theme),
                    "Built-in preset '\(preset.name)' references unknown theme '\(theme)'"
                )
            }
        }
        XCTAssertNil(SessionProfileCatalog.builtInPreset(named: "unknown", homeDirectory: fakeHome))

        let serialized = try SessionProfileCatalog.serialize(presets)
        let reparsed = SessionProfileCatalog.parse(serialized, homeDirectory: fakeHome)
        XCTAssertTrue(reparsed.diagnostics.isEmpty, "Unexpected diagnostics: \(reparsed.diagnostics)")
        XCTAssertEqual(reparsed.profiles, presets)
    }

    func testUncommentingDefaultTemplateProducesZeroDiagnostics() {
        let fakeHome = "/Users/template"
        let template = SessionProfileCatalog.defaultTemplateText()
        var uncommentedSections = 0
        let uncommented = template
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { rawLine -> String in
                let line = String(rawLine)
                if line.hasPrefix("# [") {
                    uncommentedSections += 1
                    return String(line.dropFirst(2))
                }
                if line.hasPrefix("# "), line.contains("=") {
                    return String(line.dropFirst(2))
                }
                return line
            }
            .joined(separator: "\n")

        XCTAssertEqual(uncommentedSections, 4)
        let result = SessionProfileCatalog.parse(uncommented, homeDirectory: fakeHome)
        XCTAssertTrue(result.primaryReadable)
        XCTAssertTrue(result.diagnostics.isEmpty, "Unexpected diagnostics: \(result.diagnostics)")
        XCTAssertEqual(result.profiles, SessionProfileCatalog.builtInPresets(homeDirectory: fakeHome))
    }
}
