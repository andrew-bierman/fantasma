import Foundation
import XCTest
@testable import Fantasma

final class FantasmaCLITests: XCTestCase {
    private func makeTempDir() throws -> String {
        let dir = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("fantasma-cli-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return dir
    }

    func testHelpFlagsReturnZeroAndPrintUsageWithoutStderr() {
        for flag in ["--help", "-h", "+help"] {
            var stdoutLines: [String] = []
            var stderrLines: [String] = []

            let exitCode = FantasmaCLI.handle(
                [flag],
                stdout: { stdoutLines.append($0) },
                stderr: { stderrLines.append($0) }
            )

            XCTAssertEqual(exitCode, 0, "Expected exit code 0 for \(flag)")
            XCTAssertTrue(stderrLines.isEmpty, "Expected empty stderr for \(flag)")

            let output = stdoutLines.joined(separator: "\n")
            XCTAssertEqual(output, FantasmaCLI.usageText())
            for action in FantasmaCLI.actions {
                XCTAssertTrue(output.contains(action), "Usage output missing action \(action)")
            }
            for documentedFlag in [
                "--help", "-h", "--version", "-v", "--new-window", "--pin",
                "--command", "-e", "--width", "--height", "--x", "--y",
            ] {
                XCTAssertTrue(output.contains(documentedFlag), "Usage output missing flag \(documentedFlag)")
            }
        }
    }

    func testVersionFlagsPrintVersionAndExitZero() {
        for flag in ["--version", "-v", "+version"] {
            var stdoutLines: [String] = []
            var stderrLines: [String] = []

            let exitCode = FantasmaCLI.handle(
                [flag],
                version: "0.4.22",
                stdout: { stdoutLines.append($0) },
                stderr: { stderrLines.append($0) }
            )

            XCTAssertEqual(exitCode, 0, "Expected exit code 0 for \(flag)")
            XCTAssertEqual(stdoutLines, ["fantasma 0.4.22"], "Unexpected stdout for \(flag)")
            XCTAssertTrue(stderrLines.isEmpty, "Expected empty stderr for \(flag)")
        }

        var stderrLines: [String] = []
        let extraExitCode = FantasmaCLI.handle(
            ["--version", "--extra"],
            version: "0.4.22",
            stdout: { _ in },
            stderr: { stderrLines.append($0) }
        )
        XCTAssertEqual(extraExitCode, 2)
        XCTAssertTrue(stderrLines.joined(separator: "\n").contains("Unknown option: --extra"))
    }

    func testNonCLIArgumentsReturnNilForGUILaunch() {
        var stdoutLines: [String] = []
        var stderrLines: [String] = []

        XCTAssertNil(
            FantasmaCLI.handle(
                [],
                stdout: { stdoutLines.append($0) },
                stderr: { stderrLines.append($0) }
            )
        )
        XCTAssertTrue(stdoutLines.isEmpty)
        XCTAssertTrue(stderrLines.isEmpty)
    }

    func testValidGUILaunchFlagsAndLaunchServicesFlagsPassThrough() {
        let validInvocations: [[String]] = [
            ["--pin"],
            ["-psn_0_1234"],
            ["-psn_0_1234", "--pin"],
            ["-AppleLanguages", "(en)"],
            ["-AppleLanguages"],
            ["-NSDocumentRevisionsDebugMode", "YES"],
            ["-NSDocumentRevisionsDebugMode", "YES", "--pin"],
            ["-e", "htop"],
            ["--command", "rex-attach -s dev"],
            ["--command=htop"],
            ["--pin", "-e", "cmd --help"],
        ]

        for args in validInvocations {
            var stdoutLines: [String] = []
            var stderrLines: [String] = []
            let exitCode = FantasmaCLI.handle(
                args,
                stdout: { stdoutLines.append($0) },
                stderr: { stderrLines.append($0) }
            )
            XCTAssertNil(exitCode, "Expected GUI launch (nil) for \(args), got \(String(describing: exitCode))")
            XCTAssertTrue(stdoutLines.isEmpty, "Unexpected stdout for \(args)")
            XCTAssertTrue(stderrLines.isEmpty, "Unexpected stderr for \(args): \(stderrLines)")
        }
    }

    func testUnknownActionsAndFlagsReturnExitTwo() {
        let invalidInvocations: [([String], String)] = [
            (["+bogus"], "Unknown option: +bogus"),
            (["--unknown"], "Unknown option: --unknown"),
            (["-z"], "Unknown option: -z"),
            (["positional"], "Unknown option: positional"),
            (["+settings", "--extra"], "Unknown option: --extra"),
            (["+reload-config", "--extra"], "Unknown option: --extra"),
            (["+new-window", "--unknown"], "Unknown option: --unknown"),
            (["-AppleLanguages", "(en)", "--unknown"], "Unknown option: --unknown"),
        ]

        for (args, expectedError) in invalidInvocations {
            var stdoutLines: [String] = []
            var stderrLines: [String] = []
            var posted = false

            let exitCode = FantasmaCLI.handle(
                args,
                post: { _, _ in posted = true },
                stdout: { stdoutLines.append($0) },
                stderr: { stderrLines.append($0) }
            )

            XCTAssertEqual(exitCode, 2, "Expected exit code 2 for \(args)")
            XCTAssertFalse(posted, "Should not post IPC for invalid args \(args)")
            XCTAssertTrue(stdoutLines.isEmpty, "Expected empty stdout for \(args)")
            let errText = stderrLines.joined(separator: "\n")
            XCTAssertTrue(errText.contains(expectedError), "Missing '\(expectedError)' in stderr: \(errText)")
            XCTAssertTrue(errText.contains("Run 'fantasma --help' for usage."), "Missing usage hint in stderr: \(errText)")
        }
    }

    func testIsHelpRequestDoesNotHijackHelpAfterCommandFlag() {
        XCTAssertTrue(FantasmaCLI.isHelpRequest(["--help"]))
        XCTAssertTrue(FantasmaCLI.isHelpRequest(["-h"]))
        XCTAssertTrue(FantasmaCLI.isHelpRequest(["+help"]))
        XCTAssertTrue(FantasmaCLI.isHelpRequest(["+toggle-float", "--help"]))

        XCTAssertFalse(FantasmaCLI.isHelpRequest(["-e", "cmd --help"]))
        XCTAssertFalse(FantasmaCLI.isHelpRequest(["-e", "cmd", "--help"]))
        XCTAssertFalse(FantasmaCLI.isHelpRequest(["--command", "--help"]))
        XCTAssertFalse(FantasmaCLI.isHelpRequest(["--command=cmd", "-h"]))
        XCTAssertFalse(FantasmaCLI.isHelpRequest(["+new-window", "-e", "cmd", "--help"]))

        var stdoutLines: [String] = []
        var stderrLines: [String] = []
        let exitCode = FantasmaCLI.handle(
            ["-e", "cmd --help"],
            stdout: { stdoutLines.append($0) },
            stderr: { stderrLines.append($0) }
        )
        XCTAssertNil(exitCode)
        XCTAssertTrue(stdoutLines.isEmpty)
        XCTAssertTrue(stderrLines.isEmpty)
        XCTAssertEqual(FantasmaCLI.parseCommandFlag(["-e", "cmd --help"]), "cmd --help")
    }

    func testNewWindowOrderIndependentWithCommandFlag() {
        let invocations: [[String]] = [
            ["+new-window", "-e", "htop"],
            ["--new-window", "-e", "htop"],
            ["-e", "htop", "+new-window"],
            ["-e", "htop", "--new-window"],
            ["--command=htop", "--new-window"],
            ["--new-window", "--command", "htop"],
        ]

        for args in invocations {
            var postedName: Notification.Name?
            var postedInfo: [AnyHashable: Any]?
            var stderrLines: [String] = []

            let exitCode = FantasmaCLI.handle(
                args,
                post: { name, userInfo in
                    postedName = name
                    postedInfo = userInfo
                },
                stdout: { _ in },
                stderr: { stderrLines.append($0) }
            )

            XCTAssertEqual(exitCode, 0, "Expected exit 0 for \(args)")
            XCTAssertTrue(stderrLines.isEmpty, "Unexpected stderr for \(args): \(stderrLines)")
            XCTAssertEqual(postedName, .fantasmaNewWindow, "Wrong notification for \(args)")
            XCTAssertEqual(postedInfo as? [String: String], ["command": "htop"], "Wrong userInfo for \(args)")
        }
    }

    func testMissingCommandValueReturnsExitTwo() {
        let invalidInvocations: [[String]] = [
            ["-e"],
            ["--command"],
            ["--command="],
            ["-e", ""],
            ["+new-window", "-e"],
            ["+new-window", "--command"],
            ["+new-window", "--command="],
            ["--new-window", "-e"],
        ]

        for args in invalidInvocations {
            var stderrLines: [String] = []
            var posted = false

            let exitCode = FantasmaCLI.handle(
                args,
                post: { _, _ in posted = true },
                stdout: { _ in },
                stderr: { stderrLines.append($0) }
            )

            XCTAssertEqual(exitCode, 2, "Expected exit 2 for \(args)")
            XCTAssertFalse(posted, "Should not post IPC for \(args)")
            XCTAssertTrue(
                stderrLines.joined(separator: "\n").contains("Missing value"),
                "Expected Missing value error for \(args), got \(stderrLines)"
            )
        }
    }

    func testToggleFloatPassesOneShotFrameUserInfoAndRejectsInvalidValues() {
        var postedName: Notification.Name?
        var postedInfo: [AnyHashable: Any]?
        var stderrLines: [String] = []

        let exitCode = FantasmaCLI.handle(
            ["+toggle-float", "--width", "600", "--height", "400", "--x", "100", "--y", "80"],
            post: { name, userInfo in
                postedName = name
                postedInfo = userInfo
            },
            stdout: { _ in },
            stderr: { stderrLines.append($0) }
        )

        XCTAssertEqual(exitCode, 0)
        XCTAssertTrue(stderrLines.isEmpty)
        XCTAssertEqual(postedName, .fantasmaToggleFloat)
        XCTAssertEqual(
            postedInfo as? [String: String],
            ["width": "600", "height": "400", "x": "100", "y": "80"]
        )
        XCTAssertEqual(
            FantasmaCLI.parseOneShotFrame(from: postedInfo),
            FloatFrameState(x: 100, y: 80, width: 600, height: 400)
        )

        // Also test --key=value form and plain +toggle-float without frame flags.
        postedName = nil
        postedInfo = nil
        let equalsExit = FantasmaCLI.handle(
            ["+toggle-float", "--width=500", "--y=40"],
            post: { name, userInfo in
                postedName = name
                postedInfo = userInfo
            },
            stdout: { _ in },
            stderr: { stderrLines.append($0) }
        )
        XCTAssertEqual(equalsExit, 0)
        XCTAssertEqual(postedName, .fantasmaToggleFloat)
        XCTAssertEqual(postedInfo as? [String: String], ["width": "500", "y": "40"])
        XCTAssertEqual(
            FantasmaCLI.parseOneShotFrame(from: postedInfo),
            FloatFrameState(x: nil, y: 40, width: 500, height: nil)
        )

        postedName = nil
        postedInfo = ["sentinel": "1"]
        let plainExit = FantasmaCLI.handle(
            ["+toggle-float"],
            post: { name, userInfo in
                postedName = name
                postedInfo = userInfo
            },
            stdout: { _ in },
            stderr: { stderrLines.append($0) }
        )
        XCTAssertEqual(plainExit, 0)
        XCTAssertEqual(postedName, .fantasmaToggleFloat)
        XCTAssertNil(postedInfo)

        // Invalid and missing frame flag values return exit code 2.
        let invalidFrameCases: [([String], String)] = [
            (["+toggle-float", "--width", "abc"], "Invalid integer for --width: abc"),
            (["+toggle-float", "--width=abc"], "Invalid integer for --width: abc"),
            (["+toggle-float", "--width"], "Missing value for --width."),
            (["+toggle-float", "--height="], "Missing value for --height."),
            (["+toggle-float", "--bogus", "10"], "Unknown option: --bogus"),
        ]
        for (args, expectedError) in invalidFrameCases {
            var err: [String] = []
            var didPost = false
            let code = FantasmaCLI.handle(
                args,
                post: { _, _ in didPost = true },
                stdout: { _ in },
                stderr: { err.append($0) }
            )
            XCTAssertEqual(code, 2, "Expected exit 2 for \(args)")
            XCTAssertFalse(didPost, "Should not post IPC for \(args)")
            XCTAssertTrue(
                err.joined(separator: "\n").contains(expectedError),
                "Expected '\(expectedError)' for \(args), got \(err)"
            )
        }
    }

    func testResolveAppBundleURLResolvesSymlinks() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let appURL = URL(fileURLWithPath: dir).appendingPathComponent("Fantasma.app", isDirectory: true)
        let macOSDir = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
        let binaryURL = macOSDir.appendingPathComponent("Fantasma")
        let binDir = URL(fileURLWithPath: dir).appendingPathComponent("bin", isDirectory: true)
        let symlinkURL = binDir.appendingPathComponent("fantasma")

        try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: binaryURL)
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: binaryURL)

        // Invoked through symlink (like /opt/homebrew/bin/fantasma or ~/.local/bin/fantasma)
        let resolvedFromSymlink = FantasmaCLI.resolveAppBundleURL(
            executablePath: symlinkURL.path,
            bundleURL: binDir
        )
        XCTAssertEqual(
            resolvedFromSymlink?.resolvingSymlinksInPath().path,
            appURL.resolvingSymlinksInPath().path
        )

        // Direct executable inside Fantasma.app
        let resolvedDirect = FantasmaCLI.resolveAppBundleURL(
            executablePath: binaryURL.path,
            bundleURL: appURL
        )
        XCTAssertEqual(
            resolvedDirect?.resolvingSymlinksInPath().path,
            appURL.resolvingSymlinksInPath().path
        )

        // Fallback to bundleURL when executablePath is empty
        let resolvedFallback = FantasmaCLI.resolveAppBundleURL(
            executablePath: "",
            bundleURL: appURL
        )
        XCTAssertEqual(
            resolvedFallback?.resolvingSymlinksInPath().path,
            appURL.resolvingSymlinksInPath().path
        )

        // Plain binary outside any .app returns nil
        let nonAppBinary = binDir.appendingPathComponent("plain-fantasma")
        try Data("#!/bin/sh\n".utf8).write(to: nonAppBinary)
        XCTAssertNil(
            FantasmaCLI.resolveAppBundleURL(
                executablePath: nonAppBinary.path,
                bundleURL: binDir
            )
        )
    }

    func testVerifyBundleReportsErrorsAndSucceedsThroughSymlink() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let binDir = URL(fileURLWithPath: dir).appendingPathComponent("bin", isDirectory: true)
        let nonAppBinary = binDir.appendingPathComponent("fantasma-dev")
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        try Data().write(to: nonAppBinary)

        // Failure when not inside a .app bundle
        var outLines: [String] = []
        var errLines: [String] = []
        let notBundleExit = FantasmaCLI.verifyBundle(
            executablePath: nonAppBinary.path,
            bundleURL: binDir,
            initializeTerminal: { XCTFail("Should not initialize terminal outside .app") },
            resourceDirectories: { [] },
            stdout: { outLines.append($0) },
            stderr: { errLines.append($0) }
        )
        XCTAssertEqual(notBundleExit, 1)
        XCTAssertTrue(outLines.isEmpty)
        XCTAssertEqual(errLines, ["Run this check from the executable inside Fantasma.app."])

        // Create fake .app with symlink + resources
        let appURL = URL(fileURLWithPath: dir).appendingPathComponent("Fantasma.app", isDirectory: true)
        let macOSDir = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
        let resourcesDir = appURL.appendingPathComponent("Contents/Resources", isDirectory: true)
        let ghosttyDir = resourcesDir.appendingPathComponent("Ghostty", isDirectory: true)
        let terminfoDir = resourcesDir.appendingPathComponent("terminfo", isDirectory: true)
        let binaryURL = macOSDir.appendingPathComponent("Fantasma")
        let symlinkURL = binDir.appendingPathComponent("fantasma")

        try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ghosttyDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: terminfoDir, withIntermediateDirectories: true)
        try Data().write(to: binaryURL)
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: binaryURL)

        // Failure when resources resolve outside the bundle
        outLines = []
        errLines = []
        let outsideExit = FantasmaCLI.verifyBundle(
            executablePath: symlinkURL.path,
            bundleURL: binDir,
            initializeTerminal: {},
            resourceDirectories: { [binDir, terminfoDir] },
            stdout: { outLines.append($0) },
            stderr: { errLines.append($0) }
        )
        XCTAssertEqual(outsideExit, 1)
        XCTAssertTrue(outLines.isEmpty)
        XCTAssertEqual(errLines, ["Ghostty resources must resolve inside the app bundle."])

        // Success through symlink when resources resolve inside the bundle
        outLines = []
        errLines = []
        var initialized = false
        let okExit = FantasmaCLI.verifyBundle(
            executablePath: symlinkURL.path,
            bundleURL: binDir,
            initializeTerminal: { initialized = true },
            resourceDirectories: { [ghosttyDir, terminfoDir] },
            stdout: { outLines.append($0) },
            stderr: { errLines.append($0) }
        )
        XCTAssertEqual(okExit, 0)
        XCTAssertTrue(initialized)
        XCTAssertEqual(outLines, ["Ghostty initialized using packaged resources."])
        XCTAssertTrue(errLines.isEmpty)
    }

    func testShowConfigMissingPrimaryConfigPrintsDefaults() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let missingConfig = (dir as NSString).appendingPathComponent("missing-fantasma.conf")
        let missingGhostty = (dir as NSString).appendingPathComponent("missing-ghostty.conf")
        var stdoutLines: [String] = []
        var stderrLines: [String] = []

        let exitCode = FantasmaCLI.handle(
            ["+show-config"],
            configPath: missingConfig,
            ghosttyPath: missingGhostty,
            stdout: { stdoutLines.append($0) },
            stderr: { stderrLines.append($0) }
        )

        XCTAssertEqual(exitCode, 0)
        XCTAssertTrue(stderrLines.isEmpty)

        let output = stdoutLines.joined(separator: "\n")
        XCTAssertTrue(output.contains("theme = Dracula"))
        XCTAssertTrue(output.contains("font_size = 13"))
        XCTAssertTrue(output.contains("padding = 8"))
    }

    func testShowConfigInvalidAndUnknownKeysPrintsFallbackAndDiagnostics() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let configPath = (dir as NSString).appendingPathComponent("fantasma.conf")
        let missingGhostty = (dir as NSString).appendingPathComponent("missing-ghostty.conf")
        try """
        unknown_key = foo
        font_size = 0
        theme = Nord
        """.write(toFile: configPath, atomically: true, encoding: .utf8)

        var stdoutLines: [String] = []
        var stderrLines: [String] = []

        let exitCode = FantasmaCLI.handle(
            ["+show-config"],
            configPath: configPath,
            ghosttyPath: missingGhostty,
            stdout: { stdoutLines.append($0) },
            stderr: { stderrLines.append($0) }
        )

        XCTAssertEqual(exitCode, 0)

        let output = stdoutLines.joined(separator: "\n")
        XCTAssertTrue(output.contains("theme = Nord"))
        XCTAssertTrue(output.contains("font_size = 13"))

        let errOutput = stderrLines.joined(separator: "\n")
        XCTAssertTrue(errOutput.contains("\(configPath):1: warning:"))
        XCTAssertTrue(errOutput.contains("unknown_key"))
        XCTAssertTrue(errOutput.contains("\(configPath):2: warning:"))
        XCTAssertTrue(errOutput.contains("font_size"))
    }

    func testShowConfigUnreadablePrimaryFileWritesErrorAndExitsOne() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let configPath = (dir as NSString).appendingPathComponent("unreadable.conf")
        let missingGhostty = (dir as NSString).appendingPathComponent("missing-ghostty.conf")
        try "theme = Nord\n".write(toFile: configPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: configPath)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: configPath) }

        var stdoutLines: [String] = []
        var stderrLines: [String] = []

        let exitCode = FantasmaCLI.handle(
            ["+show-config"],
            configPath: configPath,
            ghosttyPath: missingGhostty,
            stdout: { stdoutLines.append($0) },
            stderr: { stderrLines.append($0) }
        )

        XCTAssertEqual(exitCode, 1)

        let errOutput = stderrLines.joined(separator: "\n")
        XCTAssertTrue(errOutput.contains("\(configPath): error:"))

        let output = stdoutLines.joined(separator: "\n")
        XCTAssertTrue(output.contains("theme = Dracula"))
    }

    func testParseCommandFlagAndShowConfigCommand() throws {
        XCTAssertEqual(FantasmaCLI.parseCommandFlag(["--command", "rex-attach -s dev"]), "rex-attach -s dev")
        XCTAssertEqual(FantasmaCLI.parseCommandFlag(["-e", "htop"]), "htop")
        XCTAssertEqual(FantasmaCLI.parseCommandFlag(["--command=rex-attach"]), "rex-attach")
        XCTAssertNil(FantasmaCLI.parseCommandFlag(["--command", ""]))
        XCTAssertNil(FantasmaCLI.parseCommandFlag(["+new-window"]))

        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let configPath = (dir as NSString).appendingPathComponent("fantasma.conf")
        let missingGhostty = (dir as NSString).appendingPathComponent("missing-ghostty.conf")
        try "command = rex-attach --session fantasma\n".write(toFile: configPath, atomically: true, encoding: .utf8)

        var stdoutLines: [String] = []
        var stderrLines: [String] = []
        let exitCode = FantasmaCLI.handle(
            ["+show-config"],
            configPath: configPath,
            ghosttyPath: missingGhostty,
            stdout: { stdoutLines.append($0) },
            stderr: { stderrLines.append($0) }
        )

        XCTAssertEqual(exitCode, 0)
        XCTAssertTrue(stderrLines.isEmpty)
        XCTAssertTrue(stdoutLines.joined(separator: "\n").contains("command = rex-attach --session fantasma"))
    }

    func testResolveVersionReadsAppBundleInfoPlistAndFallsBackToDev() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let rootURL = URL(fileURLWithPath: dir, isDirectory: true)
        let binDir = rootURL.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)

        // Valid .app with Info.plist
        let validApp = rootURL.appendingPathComponent("Valid.app", isDirectory: true)
        let validMacOS = validApp.appendingPathComponent("Contents/MacOS", isDirectory: true)
        let validBinary = validMacOS.appendingPathComponent("Fantasma")
        let plistURL = validApp.appendingPathComponent("Contents/Info.plist")
        try FileManager.default.createDirectory(at: validMacOS, withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: validBinary)
        let plistData = try PropertyListSerialization.data(
            fromPropertyList: [
                "CFBundleIdentifier": "com.example.fantasma.test",
                "CFBundleShortVersionString": "1.2.3",
            ],
            format: .xml,
            options: 0
        )
        try plistData.write(to: plistURL)

        let symlinkURL = binDir.appendingPathComponent("fantasma")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: validBinary)

        // Direct executable inside .app
        XCTAssertEqual(
            FantasmaCLI.resolveVersion(executablePath: validBinary.path, bundleURL: validApp),
            "1.2.3"
        )
        // Invoked through symlink outside .app
        XCTAssertEqual(
            FantasmaCLI.resolveVersion(executablePath: symlinkURL.path, bundleURL: binDir),
            "1.2.3"
        )

        // Separate .app missing Info.plist -> "dev" (never leaks Bundle.main)
        let noPlistApp = rootURL.appendingPathComponent("NoPlist.app", isDirectory: true)
        let noPlistMacOS = noPlistApp.appendingPathComponent("Contents/MacOS", isDirectory: true)
        let noPlistBinary = noPlistMacOS.appendingPathComponent("Fantasma")
        try FileManager.default.createDirectory(at: noPlistMacOS, withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: noPlistBinary)
        XCTAssertEqual(
            FantasmaCLI.resolveVersion(executablePath: noPlistBinary.path, bundleURL: noPlistApp),
            "dev"
        )

        // Plain binary outside any .app -> "dev"
        let plainBinary = binDir.appendingPathComponent("plain-fantasma")
        try Data("#!/bin/sh\n".utf8).write(to: plainBinary)
        XCTAssertEqual(
            FantasmaCLI.resolveVersion(executablePath: plainBinary.path, bundleURL: binDir),
            "dev"
        )

        // End-to-end --version through FantasmaCLI.handle
        var stdoutLines: [String] = []
        var stderrLines: [String] = []
        let exitCode = FantasmaCLI.handle(
            ["--version"],
            executablePath: symlinkURL.path,
            bundleURL: binDir,
            stdout: { stdoutLines.append($0) },
            stderr: { stderrLines.append($0) }
        )
        XCTAssertEqual(exitCode, 0)
        XCTAssertEqual(stdoutLines, ["fantasma 1.2.3"])
        XCTAssertTrue(stderrLines.isEmpty)
    }

    func testRunResolvedBundleCheckForwardsStreamsAvoidsDeadlockAndGuardsRecursion() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let rootURL = URL(fileURLWithPath: dir, isDirectory: true)
        let cleanEnv = ProcessInfo.processInfo.environment.filter {
            $0.key != FantasmaCLI.verifyBundleReexecEnvKey
        }

        func makeFakeApp(name: String, script: String) throws -> (symlink: URL, binDir: URL) {
            let caseDir = rootURL.appendingPathComponent(name, isDirectory: true)
            let appURL = caseDir.appendingPathComponent("Fantasma.app", isDirectory: true)
            let macOSDir = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
            let binDir = caseDir.appendingPathComponent("bin", isDirectory: true)
            let binaryURL = macOSDir.appendingPathComponent("Fantasma")
            let symlinkURL = binDir.appendingPathComponent("fantasma")

            try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
            try Data(script.utf8).write(to: binaryURL)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binaryURL.path)
            try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: binaryURL)
            return (symlinkURL, binDir)
        }

        // 1. Forwards stdout, stderr, exit code, and sets FANTASMA_VERIFY_BUNDLE_REEXEC=1
        do {
            let setup = try makeFakeApp(
                name: "forward",
                script: """
                #!/bin/sh
                echo "arg=$1 reexec=$FANTASMA_VERIFY_BUNDLE_REEXEC"
                echo "warn-on-stderr" >&2
                exit 42
                """
            )
            var outLines: [String] = []
            var errLines: [String] = []
            let exitCode = FantasmaCLI.verifyBundle(
                executablePath: setup.symlink.path,
                bundleURL: setup.binDir,
                environment: cleanEnv,
                stdout: { outLines.append($0) },
                stderr: { errLines.append($0) }
            )
            XCTAssertEqual(exitCode, 42)
            XCTAssertEqual(outLines, ["arg=+verify-bundle reexec=1"])
            XCTAssertEqual(errLines, ["warn-on-stderr"])
        }

        // 2. Drains >128 KB stderr before stdout closes without pipe-buffer deadlock
        do {
            let setup = try makeFakeApp(
                name: "large-stderr",
                script: """
                #!/bin/sh
                /usr/bin/awk 'BEGIN { s = sprintf("%1024s", ""); gsub(/ /, "E", s); for (i = 0; i < 200; i++) print s }' >&2
                echo "stdout-after-large-stderr"
                exit 0
                """
            )
            var outLines: [String] = []
            var errLines: [String] = []
            let exitCode = FantasmaCLI.verifyBundle(
                executablePath: setup.symlink.path,
                bundleURL: setup.binDir,
                environment: cleanEnv,
                stdout: { outLines.append($0) },
                stderr: { errLines.append($0) }
            )
            XCTAssertEqual(exitCode, 0)
            XCTAssertEqual(outLines, ["stdout-after-large-stderr"])
            XCTAssertGreaterThan(errLines.joined(separator: "\n").utf8.count, 128 * 1024)
        }

        // 3. Recursion guard stops re-exec when FANTASMA_VERIFY_BUNDLE_REEXEC=1 is already set
        do {
            let sentinelURL = rootURL.appendingPathComponent("reexec-sentinel")
            let setup = try makeFakeApp(
                name: "reexec-guard",
                script: """
                #!/bin/sh
                /usr/bin/touch "\(sentinelURL.path)"
                echo "should-not-run"
                exit 0
                """
            )
            var guardEnv = cleanEnv
            guardEnv[FantasmaCLI.verifyBundleReexecEnvKey] = "1"
            var outLines: [String] = []
            var errLines: [String] = []
            let exitCode = FantasmaCLI.verifyBundle(
                executablePath: setup.symlink.path,
                bundleURL: setup.binDir,
                environment: guardEnv,
                stdout: { outLines.append($0) },
                stderr: { errLines.append($0) }
            )
            XCTAssertEqual(exitCode, 1)
            XCTAssertFalse(FileManager.default.fileExists(atPath: sentinelURL.path))
            XCTAssertTrue(outLines.isEmpty)
            XCTAssertFalse(errLines.isEmpty)
        }

        // 4. Invalid UTF-8 bytes in child output are decoded lossily instead of dropped
        do {
            let setup = try makeFakeApp(
                name: "invalid-utf8",
                script: """
                #!/bin/sh
                /usr/bin/printf 'prefix-\\377-suffix\\n'
                exit 0
                """
            )
            var outLines: [String] = []
            var errLines: [String] = []
            let exitCode = FantasmaCLI.verifyBundle(
                executablePath: setup.symlink.path,
                bundleURL: setup.binDir,
                environment: cleanEnv,
                stdout: { outLines.append($0) },
                stderr: { errLines.append($0) }
            )
            XCTAssertEqual(exitCode, 0)
            XCTAssertEqual(outLines.count, 1)
            XCTAssertTrue(outLines[0].hasPrefix("prefix-"))
            XCTAssertTrue(outLines[0].hasSuffix("-suffix"))
            XCTAssertTrue(errLines.isEmpty)
        }
    }

    func testVerifyBundleRejectsEmptyNonExistentAndFileResourceDirectories() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let appURL = URL(fileURLWithPath: dir).appendingPathComponent("Fantasma.app", isDirectory: true)
        let macOSDir = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
        let resourcesDir = appURL.appendingPathComponent("Contents/Resources", isDirectory: true)
        let binaryURL = macOSDir.appendingPathComponent("Fantasma")
        let regularFile = resourcesDir.appendingPathComponent("not-a-dir")
        let missingDir = resourcesDir.appendingPathComponent("missing-dir", isDirectory: true)

        try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: resourcesDir, withIntermediateDirectories: true)
        try Data().write(to: binaryURL)
        try Data("file".utf8).write(to: regularFile)

        let invalidDirectorySets: [[URL?]] = [
            [],
            [missingDir],
            [regularFile],
            [nil],
        ]

        for directories in invalidDirectorySets {
            var outLines: [String] = []
            var errLines: [String] = []
            let exitCode = FantasmaCLI.verifyBundle(
                executablePath: binaryURL.path,
                bundleURL: appURL,
                initializeTerminal: {},
                resourceDirectories: { directories },
                stdout: { outLines.append($0) },
                stderr: { errLines.append($0) }
            )
            XCTAssertEqual(exitCode, 1, "Expected exit 1 for resourceDirectories=\(directories)")
            XCTAssertTrue(outLines.isEmpty)
            XCTAssertEqual(errLines, ["Ghostty resources must resolve inside the app bundle."])
        }
    }

    func testRepeatedCommandFlagsLastWinsAndPinInteraction() {
        XCTAssertEqual(FantasmaCLI.parseCommandFlag(["-e", "first", "-e", "second"]), "second")
        XCTAssertEqual(FantasmaCLI.parseCommandFlag(["--command", "first", "--command=second"]), "second")
        XCTAssertEqual(FantasmaCLI.parseCommandFlag(["--command=first", "-e", "second"]), "second")
        XCTAssertEqual(FantasmaCLI.parseCommandFlag(["-e", "-e"]), "-e")
        XCTAssertNil(FantasmaCLI.parseCommandFlag(["-e", "   "]))
        XCTAssertNil(FantasmaCLI.parseCommandFlag(["--command= \t "]))

        // `-e --pin` consumes `--pin` as the command value, not as the pin flag.
        XCTAssertEqual(
            FantasmaCLI.parseGUILaunchOptions(["-e", "--pin"]),
            FantasmaCLI.GUILaunchOptions(command: "--pin", pinned: false)
        )
        XCTAssertFalse(FantasmaCLI.parsePinFlag(["-e", "--pin"]))
        XCTAssertFalse(FantasmaCLI.parsePinFlag(["--command", "--pin"]))
        XCTAssertTrue(FantasmaCLI.parsePinFlag(["--pin", "-e", "htop"]))
        XCTAssertTrue(FantasmaCLI.parsePinFlag(["-e", "htop", "--pin"]))

        // Repeated -e / --command in +new-window follows last-wins semantics.
        let newWindowCases: [([String], String)] = [
            (["+new-window", "-e", "first", "--command", "second"], "second"),
            (["+new-window", "--command=first", "-e", "second"], "second"),
            (["+new-window", "-e", "-e"], "-e"),
        ]
        for (args, expectedCommand) in newWindowCases {
            var postedName: Notification.Name?
            var postedInfo: [AnyHashable: Any]?
            var stderrLines: [String] = []
            let exitCode = FantasmaCLI.handle(
                args,
                post: { name, userInfo in
                    postedName = name
                    postedInfo = userInfo
                },
                stdout: { _ in },
                stderr: { stderrLines.append($0) }
            )
            XCTAssertEqual(exitCode, 0, "Expected exit 0 for \(args)")
            XCTAssertTrue(stderrLines.isEmpty, "Unexpected stderr for \(args): \(stderrLines)")
            XCTAssertEqual(postedName, .fantasmaNewWindow)
            XCTAssertEqual(postedInfo as? [String: String], ["command": expectedCommand])
        }
    }

    func testWhitespaceOnlyCommandValuesReturnExitTwo() {
        let invalidInvocations: [[String]] = [
            ["-e", "   "],
            ["--command", "\t\n "],
            ["--command= \t "],
            ["+new-window", "-e", "   "],
            ["+new-window", "--command", "\t "],
            ["+new-window", "--command= \t "],
            ["--new-window", "-e", "  "],
        ]

        for args in invalidInvocations {
            var stderrLines: [String] = []
            var posted = false
            let exitCode = FantasmaCLI.handle(
                args,
                post: { _, _ in posted = true },
                stdout: { _ in },
                stderr: { stderrLines.append($0) }
            )
            XCTAssertEqual(exitCode, 2, "Expected exit 2 for \(args)")
            XCTAssertFalse(posted, "Should not post IPC for \(args)")
            XCTAssertTrue(
                stderrLines.joined(separator: "\n").contains("Missing value"),
                "Expected Missing value error for \(args), got \(stderrLines)"
            )
        }
    }

    func testNonPositiveFrameDimensionsAndOneShotFrameNumberValidation() {
        let invalidDimensionCases: [[String]] = [
            ["+toggle-float", "--width", "0"],
            ["+toggle-float", "--width=0"],
            ["+toggle-float", "--width", "-5"],
            ["+toggle-float", "--height", "0"],
            ["+toggle-float", "--height", "-10"],
            ["+toggle-float", "--height=-10"],
        ]

        for args in invalidDimensionCases {
            var stderrLines: [String] = []
            var posted = false
            let exitCode = FantasmaCLI.handle(
                args,
                post: { _, _ in posted = true },
                stdout: { _ in },
                stderr: { stderrLines.append($0) }
            )
            XCTAssertEqual(exitCode, 2, "Expected exit 2 for \(args)")
            XCTAssertFalse(posted, "Should not post IPC for \(args)")
            XCTAssertTrue(
                stderrLines.joined(separator: "\n").contains("must be positive"),
                "Expected positive dimension error for \(args), got \(stderrLines)"
            )
        }

        // Zero and negative coordinates remain valid for --x / --y.
        var postedInfo: [AnyHashable: Any]?
        let coordExit = FantasmaCLI.handle(
            ["+toggle-float", "--x", "0", "--y", "-20"],
            post: { _, userInfo in postedInfo = userInfo },
            stdout: { _ in },
            stderr: { _ in }
        )
        XCTAssertEqual(coordExit, 0)
        XCTAssertEqual(postedInfo as? [String: String], ["x": "0", "y": "-20"])

        // parseOneShotFrame rejects booleans, non-exact / non-finite NSNumbers, and non-positive dimensions.
        XCTAssertNil(FantasmaCLI.parseOneShotFrame(from: ["width": NSNumber(value: true)]))
        XCTAssertNil(FantasmaCLI.parseOneShotFrame(from: ["height": NSNumber(value: false)]))
        XCTAssertNil(FantasmaCLI.parseOneShotFrame(from: ["x": true]))
        XCTAssertNil(FantasmaCLI.parseOneShotFrame(from: ["width": NSNumber(value: 12.5)]))
        XCTAssertNil(FantasmaCLI.parseOneShotFrame(from: ["height": NSNumber(value: Double.infinity)]))
        XCTAssertNil(FantasmaCLI.parseOneShotFrame(from: ["y": NSNumber(value: Double.nan)]))
        XCTAssertNil(FantasmaCLI.parseOneShotFrame(from: ["width": 0, "height": -5]))
        XCTAssertEqual(
            FantasmaCLI.parseOneShotFrame(from: ["width": "0", "height": "-5", "x": 10]),
            FloatFrameState(x: 10, y: nil, width: nil, height: nil)
        )

        // Exact integer NSNumbers, Swift Ints, and numeric Strings still parse.
        XCTAssertEqual(
            FantasmaCLI.parseOneShotFrame(from: [
                "width": NSNumber(value: 600),
                "height": NSNumber(value: 400.0),
                "x": 0,
                "y": "-10",
            ]),
            FloatFrameState(x: 0, y: -10, width: 600, height: 400)
        )
    }

    func testDuplicateNewWindowAndExtraArgsAndLaunchServicesBoundaryFlagsReturnExitTwo() {
        let invalidInvocations: [([String], String)] = [
            // Duplicate new-window flags
            (["+new-window", "+new-window"], "Unknown option: +new-window"),
            (["--new-window", "+new-window"], "Unknown option: +new-window"),
            (["+new-window", "--new-window"], "Unknown option: --new-window"),
            (["--new-window", "--new-window"], "Unknown option: --new-window"),
            (["-e", "htop", "+new-window", "--new-window"], "Unknown option: --new-window"),
            // Extra arguments on local / bundle actions
            (["+list-themes", "--extra"], "Unknown option: --extra"),
            (["+show-config", "--extra"], "Unknown option: --extra"),
            (["+verify-bundle", "--extra"], "Unknown option: --extra"),
            // LaunchServices prefix boundary flags
            (["-psn_"], "Unknown option: -psn_"),
            (["-NS"], "Unknown option: -NS"),
            (["-Apple"], "Unknown option: -Apple"),
            (["-NSFoo", "+bogus"], "Unknown option: +bogus"),
            (["-AppleFoo", "--bogus"], "Unknown option: --bogus"),
        ]

        for (args, expectedError) in invalidInvocations {
            var stdoutLines: [String] = []
            var stderrLines: [String] = []
            var posted = false
            let exitCode = FantasmaCLI.handle(
                args,
                post: { _, _ in posted = true },
                stdout: { stdoutLines.append($0) },
                stderr: { stderrLines.append($0) }
            )
            XCTAssertEqual(exitCode, 2, "Expected exit 2 for \(args)")
            XCTAssertFalse(posted, "Should not post IPC for \(args)")
            XCTAssertTrue(stdoutLines.isEmpty, "Expected empty stdout for \(args)")
            let errText = stderrLines.joined(separator: "\n")
            XCTAssertTrue(errText.contains(expectedError), "Missing '\(expectedError)' for \(args) in: \(errText)")
        }
    }

    func testHappyPathIPCDispatchListThemesAndShowConfigOptionalFields() throws {
        // +settings, +reload-config, +new-window (no -e), --new-window (no -e)
        let ipcCases: [([String], Notification.Name)] = [
            (["+settings"], .fantasmaOpenSettings),
            (["+reload-config"], .fantasmaReloadConfig),
            (["+new-window"], .fantasmaNewWindow),
            (["--new-window"], .fantasmaNewWindow),
        ]
        for (args, expectedNotification) in ipcCases {
            var postedName: Notification.Name?
            var postedInfo: [AnyHashable: Any]? = ["sentinel": "1"]
            var stdoutLines: [String] = []
            var stderrLines: [String] = []

            let exitCode = FantasmaCLI.handle(
                args,
                post: { name, userInfo in
                    postedName = name
                    postedInfo = userInfo
                },
                stdout: { stdoutLines.append($0) },
                stderr: { stderrLines.append($0) }
            )
            XCTAssertEqual(exitCode, 0, "Expected exit 0 for \(args)")
            XCTAssertEqual(postedName, expectedNotification)
            XCTAssertNil(postedInfo, "Expected nil userInfo for \(args)")
            XCTAssertTrue(stdoutLines.isEmpty)
            XCTAssertTrue(stderrLines.isEmpty)
        }

        // +list-themes (GhosttyThemeCatalog may be empty at runtime; verify exit 0, no stderr, and sorted output)
        do {
            var stdoutLines: [String] = []
            var stderrLines: [String] = []
            let exitCode = FantasmaCLI.handle(
                ["+list-themes"],
                stdout: { stdoutLines.append($0) },
                stderr: { stderrLines.append($0) }
            )
            XCTAssertEqual(exitCode, 0)
            XCTAssertTrue(stderrLines.isEmpty)
            XCTAssertEqual(stdoutLines, stdoutLines.sorted())
        }

        // +show-config with all optional fields populated
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let configPath = (dir as NSString).appendingPathComponent("fantasma.conf")
        let missingGhostty = (dir as NSString).appendingPathComponent("missing-ghostty.conf")
        try """
        font_family = Menlo
        theme_light = Solarized Light
        theme_dark = Nord
        float_width = 640
        float_height = 420
        float_x = 120
        float_y = 90
        hotkey = ctrl+shift+space
        command = htop
        """.write(toFile: configPath, atomically: true, encoding: .utf8)

        var stdoutLines: [String] = []
        var stderrLines: [String] = []
        let exitCode = FantasmaCLI.handle(
            ["+show-config"],
            configPath: configPath,
            ghosttyPath: missingGhostty,
            stdout: { stdoutLines.append($0) },
            stderr: { stderrLines.append($0) }
        )
        XCTAssertEqual(exitCode, 0)
        XCTAssertTrue(stderrLines.isEmpty, "Unexpected stderr: \(stderrLines)")
        let output = stdoutLines.joined(separator: "\n")
        for expectedLine in [
            "font_family = Menlo",
            "theme_light = Solarized Light",
            "theme_dark = Nord",
            "float_width = 640",
            "float_height = 420",
            "float_x = 120",
            "float_y = 90",
            "hotkey = ctrl+shift+space",
            "command = htop",
        ] {
            XCTAssertTrue(output.contains(expectedLine), "Missing '\(expectedLine)' in:\n\(output)")
        }
    }
}
