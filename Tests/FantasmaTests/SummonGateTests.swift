import AppKit
import XCTest
@testable import Fantasma

final class SummonGateTests: XCTestCase {
    func testHappyPathArmsThenHides() {
        var gate = SummonGate()
        gate.showRequested()
        XCTAssertEqual(gate.activationCheck(isActive: true, isKey: true), .focused)
        XCTAssertTrue(gate.holdElapsed(isActive: true, isKey: true))
        XCTAssertEqual(gate.focusLost(), .hide)
    }

    /// The reported bug: WM focus bounce steals focus before the hold
    /// completes — the float must re-attempt, not vanish.
    func testFocusBounceDuringHoldReattemptsInsteadOfHiding() {
        var gate = SummonGate()
        gate.showRequested()
        XCTAssertEqual(gate.activationCheck(isActive: true, isKey: true), .focused)
        XCTAssertFalse(gate.holdElapsed(isActive: false, isKey: false))
        XCTAssertEqual(gate.focusLost(), .reattempt)
        // Fight back and win.
        XCTAssertEqual(gate.activationCheck(isActive: true, isKey: true), .focused)
        XCTAssertTrue(gate.holdElapsed(isActive: true, isKey: true))
        XCTAssertEqual(gate.focusLost(), .hide)
    }

    /// Activation never succeeds (fresh launch, LS never activates):
    /// bounded retries, then stay visible and unarmed — never auto-hide.
    func testActivationRetriesThenGivesUp() {
        var gate = SummonGate()
        gate.showRequested()
        for _ in 0..<gate.maxAttempts {
            XCTAssertEqual(gate.activationCheck(isActive: false, isKey: false), .retry)
        }
        XCTAssertEqual(gate.activationCheck(isActive: false, isKey: false), .gaveUp)
        XCTAssertEqual(gate.focusLost(), .reattempt)
    }

    func testShowRequestedRearmsAfterGiveUp() {
        var gate = SummonGate()
        gate.showRequested()
        for _ in 0..<gate.maxAttempts { _ = gate.activationCheck(isActive: false, isKey: false) }
        XCTAssertEqual(gate.activationCheck(isActive: false, isKey: false), .gaveUp)
        gate.showRequested()
        XCTAssertEqual(gate.activationCheck(isActive: false, isKey: false), .retry)
    }

    /// hide() → orderOut fires didResignKey: a dismissed gate must neither
    /// hide again nor resurrect the window.
    func testDismissedGateIgnoresStrayFocusLoss() {
        var gate = SummonGate()
        gate.showRequested()
        XCTAssertEqual(gate.activationCheck(isActive: true, isKey: true), .focused)
        XCTAssertTrue(gate.holdElapsed(isActive: true, isKey: true))
        gate.hid()
        XCTAssertEqual(gate.focusLost(), .ignore)
        XCTAssertEqual(gate.activationCheck(isActive: true, isKey: true), .gaveUp)
    }

    func testHoldRequiresPriorFocus() {
        var gate = SummonGate()
        gate.showRequested()
        // Hold fired without a focused activation check: not armed.
        XCTAssertFalse(gate.holdElapsed(isActive: true, isKey: true))
        XCTAssertEqual(gate.focusLost(), .reattempt)
    }

    func testGrantRetryDefaultGrantsTwoAttemptsThenExpires() {
        var gate = SummonGate()
        gate.showRequested()
        for _ in 0..<gate.maxAttempts {
            XCTAssertEqual(gate.activationCheck(isActive: false, isKey: false), .retry)
        }
        XCTAssertEqual(gate.activationCheck(isActive: false, isKey: false), .gaveUp)

        gate.grantRetry()
        XCTAssertEqual(gate.attemptsLeft, 2)
        XCTAssertFalse(gate.armed)
        XCTAssertFalse(gate.holdingFocus)
        XCTAssertEqual(gate.activationCheck(isActive: false, isKey: false), .retry)
        XCTAssertEqual(gate.activationCheck(isActive: false, isKey: false), .retry)
        XCTAssertEqual(gate.activationCheck(isActive: false, isKey: false), .gaveUp)
    }

    func testGrantRetryCustomAttemptsCanSucceedAndRespectsDismissed() {
        var gate = SummonGate(maxAttempts: 1)
        gate.showRequested()
        XCTAssertEqual(gate.activationCheck(isActive: false, isKey: false), .retry)
        XCTAssertEqual(gate.activationCheck(isActive: false, isKey: false), .gaveUp)

        gate.grantRetry(attempts: 3)
        XCTAssertEqual(gate.attemptsLeft, 3)
        XCTAssertEqual(gate.activationCheck(isActive: false, isKey: false), .retry)
        XCTAssertEqual(gate.activationCheck(isActive: true, isKey: true), .focused)
        XCTAssertTrue(gate.holdElapsed(isActive: true, isKey: true))

        // Dismissed state must not be cleared by grantRetry.
        gate.hid()
        gate.grantRetry(attempts: 2)
        XCTAssertTrue(gate.dismissed)
        XCTAssertEqual(gate.activationCheck(isActive: true, isKey: true), .gaveUp)
        XCTAssertEqual(gate.focusLost(), .ignore)
    }

    func testFailedActivationCheckClearsHoldingFocus() {
        var gate = SummonGate()
        gate.showRequested()
        XCTAssertEqual(gate.activationCheck(isActive: true, isKey: true), .focused)
        XCTAssertTrue(gate.holdingFocus)

        XCTAssertEqual(gate.activationCheck(isActive: false, isKey: false), .retry)
        XCTAssertFalse(gate.holdingFocus)
        XCTAssertFalse(gate.holdElapsed(isActive: true, isKey: true))
        XCTAssertFalse(gate.armed)
    }

    func testAsymmetricActivationStatesRetryAndClearHoldingFocus() {
        var gate = SummonGate()
        gate.showRequested()
        XCTAssertEqual(gate.activationCheck(isActive: true, isKey: true), .focused)
        XCTAssertTrue(gate.holdingFocus)

        XCTAssertEqual(gate.activationCheck(isActive: true, isKey: false), .retry)
        XCTAssertFalse(gate.holdingFocus)

        XCTAssertEqual(gate.activationCheck(isActive: true, isKey: true), .focused)
        XCTAssertTrue(gate.holdingFocus)

        XCTAssertEqual(gate.activationCheck(isActive: false, isKey: true), .retry)
        XCTAssertFalse(gate.holdingFocus)
    }

    func testHoldElapsedAfterHideOrAlreadyArmedReturnsFalse() {
        var gate = SummonGate()
        gate.showRequested()
        XCTAssertEqual(gate.activationCheck(isActive: true, isKey: true), .focused)
        gate.hid()
        XCTAssertFalse(gate.holdElapsed(isActive: true, isKey: true))
        XCTAssertFalse(gate.armed)

        gate.showRequested()
        XCTAssertEqual(gate.activationCheck(isActive: true, isKey: true), .focused)
        XCTAssertTrue(gate.holdElapsed(isActive: true, isKey: true))
        XCTAssertTrue(gate.armed)
        // Second holdElapsed once already armed must return false.
        XCTAssertFalse(gate.holdElapsed(isActive: true, isKey: true))
    }

    func testShouldDowngradeToAccessoryTruthTable() {
        let cases: [(hasNormal: Bool, floatVisible: Bool, settingsVisible: Bool, expected: Bool)] = [
            (false, false, false, true),
            (false, false, true, false),
            (false, true, false, false),
            (false, true, true, false),
            (true, false, false, false),
            (true, false, true, false),
            (true, true, false, false),
            (true, true, true, false),
        ]
        for entry in cases {
            XCTAssertEqual(
                AppDelegate.shouldDowngradeToAccessory(
                    hasNormalWindows: entry.hasNormal,
                    floatVisible: entry.floatVisible,
                    settingsVisible: entry.settingsVisible
                ),
                entry.expected,
                "Unexpected downgrade result for \(entry)"
            )
        }
    }

    func testCommandShortcutMatcherHandlesCapsLockAndRejectsExtraModifiers() {
        // Caps Lock + uppercase characters still match all float shortcuts.
        XCTAssertEqual(
            AppDelegate.commandShortcutAction(
                charactersIgnoringModifiers: "F",
                modifierFlags: [.command, .capsLock],
                isFloat: true
            ),
            .toggleFind
        )
        XCTAssertEqual(
            AppDelegate.commandShortcutAction(
                charactersIgnoringModifiers: "N",
                modifierFlags: [.command, .capsLock],
                isFloat: true
            ),
            .newNormalWindow
        )
        XCTAssertEqual(
            AppDelegate.commandShortcutAction(
                charactersIgnoringModifiers: "W",
                modifierFlags: [.command, .capsLock],
                isFloat: true
            ),
            .closeWindow
        )
        XCTAssertEqual(
            AppDelegate.commandShortcutAction(
                charactersIgnoringModifiers: "Q",
                modifierFlags: [.command, .capsLock],
                isFloat: true
            ),
            .quit
        )
        XCTAssertEqual(
            AppDelegate.commandShortcutAction(
                charactersIgnoringModifiers: ",",
                modifierFlags: [.command, .capsLock, .function],
                isFloat: true
            ),
            .openSettings
        )

        // Normal windows match F/W/, with Caps Lock but leave N/Q for the menu bar.
        XCTAssertEqual(
            AppDelegate.commandShortcutAction(
                charactersIgnoringModifiers: "F",
                modifierFlags: [.command, .capsLock],
                isFloat: false
            ),
            .toggleFind
        )
        XCTAssertEqual(
            AppDelegate.commandShortcutAction(
                charactersIgnoringModifiers: "W",
                modifierFlags: [.command, .capsLock],
                isFloat: false
            ),
            .closeWindow
        )
        XCTAssertEqual(
            AppDelegate.commandShortcutAction(
                charactersIgnoringModifiers: ",",
                modifierFlags: [.command, .capsLock],
                isFloat: false
            ),
            .openSettings
        )
        XCTAssertNil(
            AppDelegate.commandShortcutAction(
                charactersIgnoringModifiers: "N",
                modifierFlags: [.command, .capsLock],
                isFloat: false
            )
        )
        XCTAssertNil(
            AppDelegate.commandShortcutAction(
                charactersIgnoringModifiers: "Q",
                modifierFlags: [.command, .capsLock],
                isFloat: false
            )
        )

        // Extra modifiers (Shift, Option, Control) are rejected.
        XCTAssertNil(
            AppDelegate.commandShortcutAction(
                charactersIgnoringModifiers: "F",
                modifierFlags: [.command, .shift],
                isFloat: true
            )
        )
        XCTAssertNil(
            AppDelegate.commandShortcutAction(
                charactersIgnoringModifiers: "w",
                modifierFlags: [.command, .option],
                isFloat: true
            )
        )
        XCTAssertNil(
            AppDelegate.commandShortcutAction(
                charactersIgnoringModifiers: "w",
                modifierFlags: [.command, .control],
                isFloat: true
            )
        )
    }

    func testResolveRunningAppBundleHandlesSymlinksAndNonBundlePaths() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fantasma-bundle-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let appBundle = dir.appendingPathComponent("Fantasma.app", isDirectory: true)
        let macOSDir = appBundle.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)
        let binary = macOSDir.appendingPathComponent("Fantasma")
        try Data().write(to: binary)

        let binDir = dir.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        let symlink = binDir.appendingPathComponent("fantasma")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: binary)

        let resolved = AppDelegate.resolveRunningAppBundle(
            executablePath: symlink.path,
            bundleURL: binDir
        )
        XCTAssertEqual(resolved?.resolvingSymlinksInPath(), appBundle.resolvingSymlinksInPath())

        let nonApp = AppDelegate.resolveRunningAppBundle(
            executablePath: "/usr/local/bin/fantasma",
            bundleURL: URL(fileURLWithPath: "/usr/local/bin")
        )
        XCTAssertNil(nonApp)
    }
}
