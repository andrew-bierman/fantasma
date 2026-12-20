import AppKit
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

    func testInvalidHotkeyReloadPreservesPreviousBindingUntilExplicitlyCleared() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fantasma-e2e-hotkey-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let configPath = dir.appendingPathComponent("fantasma.conf").path
        let missingGhostty = dir.appendingPathComponent("missing-ghostty.conf").path

        try "hotkey = cmd+grave\nfont_size = 14\n".write(
            toFile: configPath,
            atomically: true,
            encoding: .utf8
        )
        let initial = FantasmaConfigLoader.loadWithDiagnostics(
            path: configPath,
            ghosttyPath: missingGhostty
        )
        XCTAssertEqual(initial.config.hotkey, "cmd+grave")

        // Edit file with an invalid hotkey + valid font_size change.
        try "hotkey = not-a-real-key\nfont_size = 16\n".write(
            toFile: configPath,
            atomically: true,
            encoding: .utf8
        )
        let invalidReload = FantasmaConfigLoader.loadWithDiagnostics(
            path: configPath,
            ghosttyPath: missingGhostty
        )
        XCTAssertEqual(invalidReload.config.hotkey, "")
        XCTAssertTrue(invalidReload.diagnostics.contains(where: {
            $0.key == "hotkey" && $0.kind == .invalidValue
        }))

        let resolvedInvalid = try XCTUnwrap(
            AppDelegate.resolvedReloadConfig(previous: initial.config, loaded: invalidReload)
        )
        XCTAssertEqual(resolvedInvalid.hotkey, "cmd+grave")
        XCTAssertEqual(resolvedInvalid.fontSize, 16)

        // Explicitly clearing the hotkey disables it cleanly.
        try "hotkey =\nfont_size = 16\n".write(
            toFile: configPath,
            atomically: true,
            encoding: .utf8
        )
        let clearedReload = FantasmaConfigLoader.loadWithDiagnostics(
            path: configPath,
            ghosttyPath: missingGhostty
        )
        let resolvedCleared = try XCTUnwrap(
            AppDelegate.resolvedReloadConfig(previous: resolvedInvalid, loaded: clearedReload)
        )
        XCTAssertEqual(resolvedCleared.hotkey, "")
    }

    func testCLIOneShotFrameFlowsIntoOverlayGeometryOneShotFrame() throws {
        var sentRequest: IPCRequest?
        let exitCode = FantasmaCLI.handle(
            ["+toggle-float", "--width", "700", "--height", "420", "--x", "50", "--y", "80"],
            send: { request in
                sentRequest = request
                return .success(IPCResponse(ok: true))
            }
        )
        XCTAssertEqual(exitCode, 0)
        let parsed = try XCTUnwrap(sentRequest?.frame?.toFloatFrameState())
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let current = OverlayGeometry.frame(for: visible)
        let result = OverlayGeometry.oneShotFrame(
            current: current,
            override: parsed,
            visibleFrame: visible
        )
        XCTAssertEqual(result.width, 700, accuracy: 0.5)
        XCTAssertEqual(result.height, 420, accuracy: 0.5)
        XCTAssertEqual(result.minX, 50, accuracy: 0.5)
        XCTAssertEqual(result.maxY, visible.maxY - 80, accuracy: 0.5)
    }

    @MainActor
    func testFontZoomClampsAtMinMaxAndResetsFromZero() {
        let zoom = FontZoom(defaultFontSize: 62)
        var actions: [String] = []

        // Increase stops once zoomed font size hits 64.
        zoom.apply(.increase) { actions.append($0); return true }
        zoom.apply(.increase) { actions.append($0); return true }
        zoom.apply(.increase) { actions.append($0); return true }
        XCTAssertEqual(zoom.step, 2)
        XCTAssertEqual(actions, ["increase_font_size:1", "increase_font_size:1"])

        // Decrease from near-min stops at 4.
        let smallZoom = FontZoom(defaultFontSize: 5)
        var smallActions: [String] = []
        smallZoom.apply(.decrease) { smallActions.append($0); return true }
        smallZoom.apply(.decrease) { smallActions.append($0); return true }
        XCTAssertEqual(smallZoom.step, -1)
        XCTAssertEqual(smallActions, ["decrease_font_size:1"])

        // Reset at step 0 still dispatches reset_font_size and keeps step at 0.
        let zeroZoom = FontZoom(defaultFontSize: 13)
        var resetActions: [String] = []
        zeroZoom.apply(.reset) { resetActions.append($0); return true }
        XCTAssertEqual(zeroZoom.step, 0)
        XCTAssertEqual(resetActions, ["reset_font_size"])

        // Failed dispatch does not mutate step.
        zeroZoom.apply(.increase) { _ in false }
        XCTAssertEqual(zeroZoom.step, 0)
    }

    @MainActor
    func testMenuBarGhostProducesTemplate16x16Image() {
        let image = MenuBarGhost.makeImage()
        XCTAssertEqual(image.size, NSSize(width: 16, height: 16))
        XCTAssertTrue(image.isTemplate)
    }
}
