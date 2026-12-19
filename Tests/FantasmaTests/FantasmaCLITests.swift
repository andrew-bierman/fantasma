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
}
