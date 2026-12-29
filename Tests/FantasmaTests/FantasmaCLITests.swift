import Darwin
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

    func testHelpDescribesTogglePin() {
        XCTAssertTrue(FantasmaCLI.actions.contains("+toggle-pin"))
        XCTAssertTrue(
            FantasmaCLI.usageText().contains("+toggle-pin      Keep the float visible when focus is lost")
        )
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
            (["+toggle-pin", "--extra"], "Unknown option: --extra"),
            (["+toggle-pin", "on"], "Unknown option: on"),
            (["+toggle-pin", "--width", "5"], "Unknown option: --width"),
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
                send: { _ in
                    posted = true
                    return .success(IPCResponse(ok: true))
                },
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
            var sentRequest: IPCRequest?
            var stderrLines: [String] = []

            let exitCode = FantasmaCLI.handle(
                args,
                send: { request in
                    sentRequest = request
                    return .success(IPCResponse(ok: true))
                },
                stdout: { _ in },
                stderr: { stderrLines.append($0) }
            )

            XCTAssertEqual(exitCode, 0, "Expected exit 0 for \(args)")
            XCTAssertTrue(stderrLines.isEmpty, "Unexpected stderr for \(args): \(stderrLines)")
            XCTAssertEqual(sentRequest, IPCRequest(action: .newWindow, command: "htop"), "Wrong IPC request for \(args)")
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
                send: { _ in
                    posted = true
                    return .success(IPCResponse(ok: true))
                },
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

    func testToggleFloatPassesOneShotFrameAndRejectsInvalidValues() {
        var sentRequest: IPCRequest?
        var stderrLines: [String] = []

        let exitCode = FantasmaCLI.handle(
            ["+toggle-float", "--width", "600", "--height", "400", "--x", "100", "--y", "80"],
            send: { request in
                sentRequest = request
                return .success(IPCResponse(ok: true))
            },
            stdout: { _ in },
            stderr: { stderrLines.append($0) }
        )

        XCTAssertEqual(exitCode, 0)
        XCTAssertTrue(stderrLines.isEmpty)
        XCTAssertEqual(
            sentRequest,
            IPCRequest(action: .toggleFloat, frame: IPCFrameOverride(x: 100, y: 80, width: 600, height: 400))
        )
        XCTAssertEqual(
            sentRequest?.frame?.toFloatFrameState(),
            FloatFrameState(x: 100, y: 80, width: 600, height: 400)
        )

        // Also test --key=value form and plain +toggle-float without frame flags.
        sentRequest = nil
        let equalsExit = FantasmaCLI.handle(
            ["+toggle-float", "--width=500", "--y=40"],
            send: { request in
                sentRequest = request
                return .success(IPCResponse(ok: true))
            },
            stdout: { _ in },
            stderr: { stderrLines.append($0) }
        )
        XCTAssertEqual(equalsExit, 0)
        XCTAssertEqual(
            sentRequest,
            IPCRequest(action: .toggleFloat, frame: IPCFrameOverride(x: nil, y: 40, width: 500, height: nil))
        )
        XCTAssertEqual(
            sentRequest?.frame?.toFloatFrameState(),
            FloatFrameState(x: nil, y: 40, width: 500, height: nil)
        )

        sentRequest = nil
        let plainExit = FantasmaCLI.handle(
            ["+toggle-float"],
            send: { request in
                sentRequest = request
                return .success(IPCResponse(ok: true))
            },
            stdout: { _ in },
            stderr: { stderrLines.append($0) }
        )
        XCTAssertEqual(plainExit, 0)
        XCTAssertEqual(sentRequest, IPCRequest(action: .toggleFloat, frame: nil))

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
            var didSend = false
            let code = FantasmaCLI.handle(
                args,
                send: { _ in
                    didSend = true
                    return .success(IPCResponse(ok: true))
                },
                stdout: { _ in },
                stderr: { err.append($0) }
            )
            XCTAssertEqual(code, 2, "Expected exit 2 for \(args)")
            XCTAssertFalse(didSend, "Should not send IPC for \(args)")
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
        XCTAssertTrue(output.contains("shell_integration = true"))
        XCTAssertTrue(output.contains("notify_after = 10"))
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

    func testVerifyBundleReportsChildKilledBySignalAsFailure() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let rootURL = URL(fileURLWithPath: dir, isDirectory: true)
        let macOSDir = rootURL.appendingPathComponent("Fantasma.app/Contents/MacOS", isDirectory: true)
        let binDir = rootURL.appendingPathComponent("bin", isDirectory: true)
        let binaryURL = macOSDir.appendingPathComponent("Fantasma")
        let symlinkURL = binDir.appendingPathComponent("fantasma")
        try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        try Data("#!/bin/sh\necho before\nkill -KILL $$\n".utf8).write(to: binaryURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binaryURL.path)
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: binaryURL)

        var outLines: [String] = []
        var errLines: [String] = []
        let exitCode = FantasmaCLI.verifyBundle(
            executablePath: symlinkURL.path,
            bundleURL: binDir,
            environment: ["PATH": "/usr/bin:/bin"],
            stdout: { outLines.append($0) },
            stderr: { errLines.append($0) }
        )
        XCTAssertEqual(exitCode, 1)
        XCTAssertEqual(outLines, ["before"])
        XCTAssertEqual(errLines, ["Bundle verification was terminated by signal 9."])
    }

    func testUnwritableStandardErrorStillReturnsUsageExitCode() throws {
        // A read-only descriptor fails writes with EBADF, like `2>&-`, without
        // freeing fd 2 for reuse by the test process.
        let savedStderr = Darwin.dup(STDERR_FILENO)
        try XCTSkipIf(savedStderr < 0, "Could not save stderr")
        let readOnly = Darwin.open("/dev/null", O_RDONLY)
        _ = Darwin.dup2(readOnly, STDERR_FILENO)
        let exitCode = FantasmaCLI.handle(["--bogus"])
        _ = Darwin.dup2(savedStderr, STDERR_FILENO)
        Darwin.close(savedStderr)
        Darwin.close(readOnly)

        XCTAssertGreaterThanOrEqual(readOnly, 0)
        XCTAssertEqual(exitCode, 2)
    }

    func testResolveAppBundleURLFollowsRelativeSymlinkChain() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let rootURL = URL(fileURLWithPath: dir, isDirectory: true)
        let appURL = rootURL.appendingPathComponent("Fantasma.app", isDirectory: true)
        let macOSDir = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
        let binDir = rootURL.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        try Data().write(to: macOSDir.appendingPathComponent("Fantasma"))
        let hop = binDir.appendingPathComponent("hop").path
        let link = binDir.appendingPathComponent("fantasma").path
        try FileManager.default.createSymbolicLink(
            atPath: hop, withDestinationPath: "../Fantasma.app/Contents/MacOS/Fantasma"
        )
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: "hop")

        XCTAssertEqual(
            FantasmaCLI.resolveAppBundleURL(executablePath: link, bundleURL: binDir)?
                .resolvingSymlinksInPath().path,
            appURL.resolvingSymlinksInPath().path
        )
    }

    func testExtremeFrameValuesAreRejectedOrClamped() throws {
        var errLines: [String] = []
        let overflow = FantasmaCLI.handle(
            ["+toggle-float", "--width=9223372036854775808"],
            send: { _ in
                XCTFail("Should not send IPC for an overflowing width")
                return .success(IPCResponse(ok: true))
            },
            stdout: { _ in },
            stderr: { errLines.append($0) }
        )
        XCTAssertEqual(overflow, 2)
        XCTAssertEqual(errLines.first, "Invalid integer for --width: 9223372036854775808")

        var sentRequest: IPCRequest?
        let accepted = FantasmaCLI.handle(
            ["+toggle-float", "--width=\(Int.max)", "--height", "\(Int.max)", "--x", "\(Int.min)", "--y=\(Int.min)"],
            send: { request in
                sentRequest = request
                return .success(IPCResponse(ok: true))
            },
            stdout: { _ in },
            stderr: { _ in }
        )
        XCTAssertEqual(accepted, 0)
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let oneShot = try XCTUnwrap(sentRequest?.frame?.toFloatFrameState())
        XCTAssertEqual(
            OverlayGeometry.oneShotFrame(
                current: NSRect(x: 100, y: 100, width: 560, height: 360),
                override: oneShot,
                visibleFrame: visible
            ),
            visible
        )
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
            var sentRequest: IPCRequest?
            var stderrLines: [String] = []
            let exitCode = FantasmaCLI.handle(
                args,
                send: { request in
                    sentRequest = request
                    return .success(IPCResponse(ok: true))
                },
                stdout: { _ in },
                stderr: { stderrLines.append($0) }
            )
            XCTAssertEqual(exitCode, 0, "Expected exit 0 for \(args)")
            XCTAssertTrue(stderrLines.isEmpty, "Unexpected stderr for \(args): \(stderrLines)")
            XCTAssertEqual(sentRequest, IPCRequest(action: .newWindow, command: expectedCommand))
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
                send: { _ in
                    posted = true
                    return .success(IPCResponse(ok: true))
                },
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
                send: { _ in
                    posted = true
                    return .success(IPCResponse(ok: true))
                },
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
        var sentRequest: IPCRequest?
        let coordExit = FantasmaCLI.handle(
            ["+toggle-float", "--x", "0", "--y", "-20"],
            send: { request in
                sentRequest = request
                return .success(IPCResponse(ok: true))
            },
            stdout: { _ in },
            stderr: { _ in }
        )
        XCTAssertEqual(coordExit, 0)
        XCTAssertEqual(sentRequest, IPCRequest(action: .toggleFloat, frame: IPCFrameOverride(x: 0, y: -20)))

        // IPCFrameOverride.toFloatFrameState drops non-positive dimensions defensively.
        XCTAssertNil(IPCFrameOverride(width: 0, height: -5).toFloatFrameState())
        XCTAssertEqual(
            IPCFrameOverride(x: 10, width: 0, height: -5).toFloatFrameState(),
            FloatFrameState(x: 10, y: nil, width: nil, height: nil)
        )
        XCTAssertEqual(
            IPCFrameOverride(x: 0, y: -10, width: 600, height: 400).toFloatFrameState(),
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
                send: { _ in
                    posted = true
                    return .success(IPCResponse(ok: true))
                },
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
        // +settings, +toggle-pin, +reload-config, +new-window (no -e), --new-window (no -e)
        let ipcCases: [([String], IPCAction)] = [
            (["+settings"], .openSettings),
            (["+toggle-pin"], .togglePin),
            (["+reload-config"], .reloadConfig),
            (["+new-window"], .newWindow),
            (["--new-window"], .newWindow),
        ]
        for (args, expectedAction) in ipcCases {
            var sentRequest: IPCRequest?
            var stdoutLines: [String] = []
            var stderrLines: [String] = []

            let exitCode = FantasmaCLI.handle(
                args,
                send: { request in
                    sentRequest = request
                    return .success(IPCResponse(ok: true))
                },
                stdout: { stdoutLines.append($0) },
                stderr: { stderrLines.append($0) }
            )
            XCTAssertEqual(exitCode, 0, "Expected exit 0 for \(args)")
            XCTAssertEqual(sentRequest, IPCRequest(action: expectedAction))
            XCTAssertTrue(stdoutLines.isEmpty)
            XCTAssertTrue(stderrLines.isEmpty)
        }

        // IPC delivery failures and server rejections surface on stderr with exit code 1.
        do {
            var errLines: [String] = []
            let notRunningCode = FantasmaCLI.handle(
                ["+toggle-float"],
                send: { _ in .failure(.notRunning) },
                stdout: { _ in },
                stderr: { errLines.append($0) }
            )
            XCTAssertEqual(notRunningCode, 1)
            XCTAssertEqual(errLines, [FantasmaIPCError.notRunning.localizedDescription])

            var authErrLines: [String] = []
            let unauthCode = FantasmaCLI.handle(
                ["+new-window", "-e", "id"],
                send: { _ in .failure(.unauthorized("signature mismatch")) },
                stdout: { _ in },
                stderr: { authErrLines.append($0) }
            )
            XCTAssertEqual(unauthCode, 1)
            XCTAssertEqual(authErrLines, [FantasmaIPCError.unauthorized("signature mismatch").localizedDescription])

            var rejectedErrLines: [String] = []
            let rejectedCode = FantasmaCLI.handle(
                ["+reload-config"],
                send: { _ in .success(IPCResponse(ok: false, error: "Fantasma is shutting down.")) },
                stdout: { _ in },
                stderr: { rejectedErrLines.append($0) }
            )
            XCTAssertEqual(rejectedCode, 1)
            XCTAssertEqual(rejectedErrLines, ["Fantasma is shutting down."])
        }

        // +list-themes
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
            XCTAssertGreaterThan(stdoutLines.count, 400)
            XCTAssertEqual(stdoutLines, stdoutLines.sorted())
        }

        // +show-config with all optional fields populated
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let configPath = (dir as NSString).appendingPathComponent("fantasma.conf")
        let missingGhostty = (dir as NSString).appendingPathComponent("missing-ghostty.conf")
        try """
        font_family = Menlo
        theme_light = iTerm2 Solarized Light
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
            "theme_light = iTerm2 Solarized Light",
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

    private struct DecodedShowConfig: Decodable {
        struct ConfigFields: Decodable {
            let theme: String
            let fontSize: Int
            let padding: Int
            let clearOnOpen: Bool
            let copyOnSelect: Bool
            let normalTitleBar: Bool
            let menuBarIcon: Bool
            let linkUrl: Bool
            let rememberFrame: Bool
            let shellIntegration: Bool
            let notifyAfter: Int
            let fontFamily: String?
            let themeLight: String?
            let themeDark: String?
            let floatWidth: Int?
            let floatHeight: Int?
            let floatX: Int?
            let floatY: Int?
            let hotkey: String?
            let command: String?

            enum CodingKeys: String, CodingKey {
                case theme
                case fontSize = "font_size"
                case padding
                case clearOnOpen = "clear_on_open"
                case copyOnSelect = "copy_on_select"
                case normalTitleBar = "normal_title_bar"
                case menuBarIcon = "menu_bar_icon"
                case linkUrl = "link_url"
                case rememberFrame = "remember_frame"
                case shellIntegration = "shell_integration"
                case notifyAfter = "notify_after"
                case fontFamily = "font_family"
                case themeLight = "theme_light"
                case themeDark = "theme_dark"
                case floatWidth = "float_width"
                case floatHeight = "float_height"
                case floatX = "float_x"
                case floatY = "float_y"
                case hotkey
                case command
            }
        }

        struct Diagnostic: Decodable {
            let path: String
            let line: Int?
            let severity: String
            let kind: String
            let key: String?
            let message: String
        }

        let path: String
        let primaryReadable: Bool
        let config: ConfigFields
        let diagnostics: [Diagnostic]

        enum CodingKeys: String, CodingKey {
            case path
            case primaryReadable = "primary_readable"
            case config
            case diagnostics
        }
    }

    func testListThemesJSONOutputsValidThemeArray() throws {
        var stdoutLines: [String] = []
        var stderrLines: [String] = []
        let exitCode = FantasmaCLI.handle(
            ["+list-themes", "--json"],
            stdout: { stdoutLines.append($0) },
            stderr: { stderrLines.append($0) }
        )

        XCTAssertEqual(exitCode, 0)
        XCTAssertTrue(stderrLines.isEmpty)

        let rawOutput = stdoutLines.joined(separator: "\n")
        let data = try XCTUnwrap(rawOutput.data(using: .utf8))
        let themes = try JSONDecoder().decode([String].self, from: data)
        XCTAssertGreaterThan(themes.count, 400)
        XCTAssertEqual(themes, ThemeCatalog.bundled.themes.map(\.name))
        XCTAssertEqual(themes, themes.sorted())
        XCTAssertTrue(themes.contains("Dracula"))
    }

    func testShowConfigJSONMissingPrimaryConfigPrintsDefaultsWithEmptyDiagnostics() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let missingConfig = (dir as NSString).appendingPathComponent("missing-fantasma.conf")
        let missingGhostty = (dir as NSString).appendingPathComponent("missing-ghostty.conf")
        var stdoutLines: [String] = []
        var stderrLines: [String] = []
        let exitCode = FantasmaCLI.handle(
            ["+show-config", "--json"],
            configPath: missingConfig,
            ghosttyPath: missingGhostty,
            stdout: { stdoutLines.append($0) },
            stderr: { stderrLines.append($0) }
        )

        XCTAssertEqual(exitCode, 0)
        XCTAssertTrue(stderrLines.isEmpty)

        let rawOutput = stdoutLines.joined(separator: "\n")
        XCTAssertFalse(rawOutput.contains("\\/"))
        let data = try XCTUnwrap(rawOutput.data(using: .utf8))
        let decoded = try JSONDecoder().decode(DecodedShowConfig.self, from: data)
        XCTAssertEqual(decoded.path, missingConfig)
        XCTAssertTrue(decoded.primaryReadable)
        XCTAssertTrue(decoded.diagnostics.isEmpty)
        XCTAssertEqual(decoded.config.theme, "Dracula")
        XCTAssertEqual(decoded.config.fontSize, 13)
        XCTAssertEqual(decoded.config.padding, 8)
        XCTAssertTrue(decoded.config.clearOnOpen)
        XCTAssertTrue(decoded.config.copyOnSelect)
        XCTAssertTrue(decoded.config.normalTitleBar)
        XCTAssertTrue(decoded.config.menuBarIcon)
        XCTAssertTrue(decoded.config.linkUrl)
        XCTAssertTrue(decoded.config.rememberFrame)
        XCTAssertTrue(decoded.config.shellIntegration)
        XCTAssertEqual(decoded.config.notifyAfter, 10)
        XCTAssertNil(decoded.config.fontFamily)
        XCTAssertNil(decoded.config.themeLight)
        XCTAssertNil(decoded.config.themeDark)
        XCTAssertNil(decoded.config.floatWidth)
        XCTAssertNil(decoded.config.floatHeight)
        XCTAssertNil(decoded.config.floatX)
        XCTAssertNil(decoded.config.floatY)
        XCTAssertNil(decoded.config.hotkey)
        XCTAssertNil(decoded.config.command)
    }

    func testShowConfigJSONOutputsResolvedConfigAndDiagnostics() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let configPath = (dir as NSString).appendingPathComponent("fantasma.conf")
        let missingGhostty = (dir as NSString).appendingPathComponent("missing-ghostty.conf")
        try """
        unknown_key = foo
        font_size = 0
        theme = Nord
        font_family = Menlo
        theme_light = iTerm2 Solarized Light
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
            ["+show-config", "--json"],
            configPath: configPath,
            ghosttyPath: missingGhostty,
            stdout: { stdoutLines.append($0) },
            stderr: { stderrLines.append($0) }
        )

        XCTAssertEqual(exitCode, 0)
        XCTAssertTrue(stderrLines.isEmpty)

        let data = try XCTUnwrap(stdoutLines.joined(separator: "\n").data(using: .utf8))
        let decoded = try JSONDecoder().decode(DecodedShowConfig.self, from: data)
        XCTAssertEqual(decoded.path, configPath)
        XCTAssertTrue(decoded.primaryReadable)

        XCTAssertEqual(decoded.config.theme, "Nord")
        XCTAssertEqual(decoded.config.fontSize, 13)
        XCTAssertEqual(decoded.config.padding, 8)
        XCTAssertTrue(decoded.config.clearOnOpen)
        XCTAssertTrue(decoded.config.copyOnSelect)
        XCTAssertTrue(decoded.config.normalTitleBar)
        XCTAssertTrue(decoded.config.menuBarIcon)
        XCTAssertTrue(decoded.config.linkUrl)
        XCTAssertTrue(decoded.config.rememberFrame)
        XCTAssertTrue(decoded.config.shellIntegration)
        XCTAssertEqual(decoded.config.notifyAfter, 10)
        XCTAssertEqual(decoded.config.fontFamily, "Menlo")
        XCTAssertEqual(decoded.config.themeLight, "iTerm2 Solarized Light")
        XCTAssertEqual(decoded.config.themeDark, "Nord")
        XCTAssertEqual(decoded.config.floatWidth, 640)
        XCTAssertEqual(decoded.config.floatHeight, 420)
        XCTAssertEqual(decoded.config.floatX, 120)
        XCTAssertEqual(decoded.config.floatY, 90)
        XCTAssertEqual(decoded.config.hotkey, "ctrl+shift+space")
        XCTAssertEqual(decoded.config.command, "htop")

        XCTAssertEqual(decoded.diagnostics.count, 2)
        XCTAssertEqual(decoded.diagnostics[0].path, configPath)
        XCTAssertEqual(decoded.diagnostics[0].line, 1)
        XCTAssertEqual(decoded.diagnostics[0].severity, "warning")
        XCTAssertEqual(decoded.diagnostics[0].kind, "unknownKey")
        XCTAssertEqual(decoded.diagnostics[0].key, "unknown_key")
        XCTAssertFalse(decoded.diagnostics[0].message.isEmpty)
        XCTAssertEqual(decoded.diagnostics[1].path, configPath)
        XCTAssertEqual(decoded.diagnostics[1].line, 2)
        XCTAssertEqual(decoded.diagnostics[1].severity, "warning")
        XCTAssertEqual(decoded.diagnostics[1].kind, "invalidValue")
        XCTAssertEqual(decoded.diagnostics[1].key, "font_size")
        XCTAssertFalse(decoded.diagnostics[1].message.isEmpty)
    }

    func testShowConfigJSONUnreadableFileExitsOneWithErrorDiagnostic() throws {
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
            ["+show-config", "--json"],
            configPath: configPath,
            ghosttyPath: missingGhostty,
            stdout: { stdoutLines.append($0) },
            stderr: { stderrLines.append($0) }
        )

        XCTAssertEqual(exitCode, 1)
        XCTAssertTrue(stderrLines.isEmpty)

        let data = try XCTUnwrap(stdoutLines.joined(separator: "\n").data(using: .utf8))
        let decoded = try JSONDecoder().decode(DecodedShowConfig.self, from: data)
        XCTAssertEqual(decoded.path, configPath)
        XCTAssertFalse(decoded.primaryReadable)
        XCTAssertEqual(decoded.config.theme, "Dracula")
        XCTAssertEqual(decoded.diagnostics.count, 1)
        XCTAssertEqual(decoded.diagnostics[0].path, configPath)
        XCTAssertNil(decoded.diagnostics[0].line)
        XCTAssertEqual(decoded.diagnostics[0].severity, "error")
        XCTAssertEqual(decoded.diagnostics[0].kind, "unreadableFile")
        XCTAssertNil(decoded.diagnostics[0].key)
        XCTAssertFalse(decoded.diagnostics[0].message.isEmpty)
    }

    func testJSONCommandsRejectExtraUnknownOptionsAndUsageMentionsJSON() {
        XCTAssertTrue(FantasmaCLI.usageText().contains("--json"))
        for (args, expectedOption) in [
            (["+show-config", "--json", "--extra"], "--extra"),
            (["+list-themes", "--json", "--extra"], "--extra"),
            (["--json"], "--json"),
        ] {
            var stdoutLines: [String] = []
            var stderrLines: [String] = []
            let exitCode = FantasmaCLI.handle(
                args,
                stdout: { stdoutLines.append($0) },
                stderr: { stderrLines.append($0) }
            )
            XCTAssertEqual(exitCode, 2, "Unexpected exit code for \(args)")
            XCTAssertTrue(stdoutLines.isEmpty)
            XCTAssertTrue(stderrLines.joined(separator: "\n").contains("Unknown option: \(expectedOption)"))
        }
    }
}
