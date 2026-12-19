import Foundation
import XCTest
@testable import Fantasma

/// End-to-end non-GUI integration tests covering QA walkthrough flows (#64)
/// that can execute headlessly in CI without Accessibility permission.
final class E2EIntegrationTests: XCTestCase {
    func testSettingsSavePersistsHotkeyAndThemeAcrossShowConfigReload() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fantasma-e2e-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let configPath = dir.appendingPathComponent("fantasma.conf").path
        let missingGhostty = dir.appendingPathComponent("missing-ghostty.conf").path

        try FantasmaConfigLoader.saveSettings(
            [
                "hotkey": "ctrl+option+space",
                "theme": "Dracula",
            ],
            path: configPath
        )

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
        XCTAssertTrue(output.contains("hotkey = ctrl+option+space"), "Missing persisted hotkey in: \(output)")
        XCTAssertTrue(output.contains("theme = Dracula"), "Missing persisted theme in: \(output)")
    }

    func testOverlaySummonDismissPreservesWorkingDirectory() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fantasma-e2e-cwd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var gate = SummonGate()
        var cwdTracker = LastWorkingDirectory(fallback: NSHomeDirectory())
        let surfaceSentinel = NSObject()
        let surfaceID = ObjectIdentifier(surfaceSentinel)

        // Summon overlay and settle focus
        gate.showRequested()
        XCTAssertEqual(gate.activationCheck(isActive: true, isKey: true), .focused)
        XCTAssertTrue(gate.holdElapsed(isActive: true, isKey: true))

        // Shell reports `cd <dir>` via OSC 7
        cwdTracker.activate(surfaceID)
        cwdTracker.record(surfaceID, directory: dir.path)

        // Dismiss on focus loss (clear_on_open = true tears down the float surface)
        XCTAssertEqual(gate.focusLost(), .hide)
        gate.hid()
        cwdTracker.remove(surfaceID)
        XCTAssertNil(cwdTracker.current)

        // Re-summon spawns in the preserved directory despite surface teardown
        gate.showRequested()
        XCTAssertEqual(cwdTracker.spawnDirectory(), dir.path)
    }
}
