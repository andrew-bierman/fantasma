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
            for documentedFlag in ["--help", "-h", "--new-window", "--width", "--height", "--x", "--y"] {
                XCTAssertTrue(output.contains(documentedFlag), "Usage output missing flag \(documentedFlag)")
            }
        }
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
