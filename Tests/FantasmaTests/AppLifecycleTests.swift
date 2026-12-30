import AppKit
import Dispatch
import XCTest
@testable import Fantasma

final class AppLifecycleTests: XCTestCase {
    // MARK: - IPC main-thread bridge

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0

        func increment() {
            lock.lock()
            count += 1
            lock.unlock()
        }

        var value: Int {
            lock.lock()
            defer { lock.unlock() }
            return count
        }
    }

    /// Holds scheduled work until the test runs it, like a blocked main thread.
    private final class HeldQueue: @unchecked Sendable {
        private let lock = NSLock()
        private var held: [@Sendable () -> Void] = []

        func add(_ work: @escaping @Sendable () -> Void) {
            lock.lock()
            held.append(work)
            lock.unlock()
        }

        func runAll() {
            lock.lock()
            let work = held
            held = []
            lock.unlock()
            for item in work { item() }
        }
    }

    private let notRun = IPCResponse(ok: false, error: "not run")
    private let stillRunning = IPCResponse(ok: true, error: "still running")
    private let finished = IPCResponse(ok: true, error: "finished")

    func testBridgeReturnsTheResponseOfCompletedWork() {
        let runs = Counter()
        let finished = self.finished
        let response = IPCMainThreadBridge.run(
            claimTimeout: 0,
            finishTimeout: 0,
            schedule: { work in work() },
            notRun: notRun,
            stillRunning: stillRunning,
            work: {
                runs.increment()
                return finished
            }
        )
        XCTAssertEqual(response, finished)
        XCTAssertEqual(runs.value, 1)
    }

    /// The reported bug: a timed-out toggle ran once the main thread was free
    /// again, so a scripted retry toggled twice.
    func testBridgeNeverRunsWorkItReportedAsNotRun() {
        let runs = Counter()
        let queue = HeldQueue()
        let finished = self.finished
        let response = IPCMainThreadBridge.run(
            claimTimeout: 0,
            finishTimeout: 0,
            schedule: { work in queue.add(work) },
            notRun: notRun,
            stillRunning: stillRunning,
            work: {
                runs.increment()
                return finished
            }
        )
        XCTAssertEqual(response, notRun)

        queue.runAll()
        XCTAssertEqual(runs.value, 0)
    }

    func testBridgeDoesNotReportStartedWorkAsNotRun() {
        let runs = Counter()
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let ended = DispatchSemaphore(value: 0)
        let finished = self.finished
        let response = IPCMainThreadBridge.run(
            claimTimeout: 0,
            finishTimeout: 0,
            schedule: { work in
                Thread.detachNewThread {
                    work()
                    ended.signal()
                }
                started.wait()
            },
            notRun: notRun,
            stillRunning: stillRunning,
            work: {
                runs.increment()
                started.signal()
                release.wait()
                return finished
            }
        )
        XCTAssertEqual(response, stillRunning)

        release.signal()
        XCTAssertEqual(ended.wait(timeout: .now() + 60), .success)
        XCTAssertEqual(runs.value, 1)
    }

    func testBridgeWaitsForStartedWorkToFinish() {
        let started = DispatchSemaphore(value: 0)
        let finished = self.finished
        let response = IPCMainThreadBridge.run(
            claimTimeout: 0,
            finishTimeout: 60,
            schedule: { work in
                Thread.detachNewThread { work() }
                started.wait()
            },
            notRun: notRun,
            stillRunning: stillRunning,
            work: {
                started.signal()
                Thread.sleep(forTimeInterval: 0.05)
                return finished
            }
        )
        XCTAssertEqual(response, finished)
    }

    func testBridgeAnswersBeforeTheClientGivesUp() {
        XCTAssertLessThan(
            IPCMainThreadBridge.claimTimeout + IPCMainThreadBridge.finishTimeout,
            TimeInterval(AppDelegate.forwardTimeoutSeconds)
        )
    }

    func testStillRunningResponseOnlyInvitesRetriesThatAreSafe() {
        XCTAssertTrue(AppDelegate.stillRunningResponse(for: .toggleFloat).ok)
        XCTAssertTrue(AppDelegate.stillRunningResponse(for: .togglePin).ok)
        XCTAssertTrue(AppDelegate.stillRunningResponse(for: .newWindow).ok)
        XCTAssertTrue(AppDelegate.stillRunningResponse(for: .openSettings).ok)

        let reload = AppDelegate.stillRunningResponse(for: .reloadConfig)
        XCTAssertFalse(reload.ok)
        XCTAssertNotNil(reload.error)
    }

    // MARK: - Second instance

    func testShellLaunchForwardsItsIntentToTheRunningInstance() {
        XCTAssertEqual(
            AppDelegate.occupiedSocketAction(command: nil, pinned: false, launchedByLaunchd: false),
            .forward(IPCRequest(action: .toggleFloat))
        )
        XCTAssertEqual(
            AppDelegate.occupiedSocketAction(command: nil, pinned: true, launchedByLaunchd: false),
            .forward(IPCRequest(action: .toggleFloat))
        )
        XCTAssertEqual(
            AppDelegate.occupiedSocketAction(command: "htop", pinned: true, launchedByLaunchd: false),
            .forward(IPCRequest(action: .newWindow, command: "htop"))
        )
        XCTAssertEqual(
            AppDelegate.occupiedSocketAction(command: "htop", pinned: false, launchedByLaunchd: true),
            .forward(IPCRequest(action: .newWindow, command: "htop"))
        )
    }

    /// Released updaters start the new version while the old one still owns
    /// the socket, then quit. Exiting here would leave no app running.
    func testLaunchServicesLaunchKeepsRunningBesideAnOldInstance() {
        XCTAssertEqual(
            AppDelegate.occupiedSocketAction(command: nil, pinned: false, launchedByLaunchd: true),
            .launch
        )
    }

    func testOnlyAcknowledgedForwardsEndTheSecondInstance() {
        XCTAssertTrue(AppDelegate.forwardSucceeded(.success(IPCResponse(ok: true))))
        XCTAssertFalse(AppDelegate.forwardSucceeded(
            .success(IPCResponse(ok: false, error: "Unauthorized IPC peer."))
        ))
        XCTAssertFalse(AppDelegate.forwardSucceeded(.failure(.notRunning)))
        XCTAssertFalse(AppDelegate.forwardSucceeded(.failure(.unauthorized("signature"))))
    }

    // MARK: - Float pin

    func testUnpinHidesOnlyAVisibleFloatWithoutTheKeyboard() {
        for bits in 0..<16 {
            let visible = bits & 1 != 0
            let key = bits & 2 != 0
            let active = bits & 4 != 0
            let summoning = bits & 8 != 0
            // Visible and settled, and not both key and active.
            let expected = [0b0001, 0b0011, 0b0101].contains(bits)
            XCTAssertEqual(
                AppDelegate.shouldHideOnUnpin(
                    floatVisible: visible,
                    floatIsKey: key,
                    appIsActive: active,
                    isSummoning: summoning
                ),
                expected,
                "visible=\(visible) key=\(key) active=\(active) summoning=\(summoning)"
            )
        }
    }

    func testTogglePinShortcutIsShiftCommandP() {
        XCTAssertTrue(AppDelegate.isTogglePinShortcut(characters: "P", modifierFlags: [.command, .shift]))
        XCTAssertTrue(AppDelegate.isTogglePinShortcut(characters: "p", modifierFlags: [.command, .shift, .capsLock]))
        XCTAssertTrue(AppDelegate.isTogglePinShortcut(characters: "P", modifierFlags: [.command, .shift, .function]))

        XCTAssertFalse(AppDelegate.isTogglePinShortcut(characters: "p", modifierFlags: .command))
        XCTAssertFalse(AppDelegate.isTogglePinShortcut(characters: "P", modifierFlags: [.command, .capsLock]))
        XCTAssertFalse(AppDelegate.isTogglePinShortcut(characters: "P", modifierFlags: .shift))
        XCTAssertFalse(AppDelegate.isTogglePinShortcut(characters: "P", modifierFlags: [.control, .shift]))
        XCTAssertFalse(AppDelegate.isTogglePinShortcut(characters: "P", modifierFlags: [.command, .shift, .option]))
        XCTAssertFalse(AppDelegate.isTogglePinShortcut(characters: "P", modifierFlags: [.command, .shift, .control]))
        XCTAssertFalse(AppDelegate.isTogglePinShortcut(characters: "O", modifierFlags: [.command, .shift]))
        XCTAssertFalse(AppDelegate.isTogglePinShortcut(characters: nil, modifierFlags: [.command, .shift]))
    }

    @MainActor
    func testPinStartsFromTheLaunchOptionAndCanChange() {
        XCTAssertFalse(AppDelegate().pinned)
        let delegate = AppDelegate(pinned: true)
        XCTAssertTrue(delegate.pinned)
        delegate.togglePinFromMenu(nil)
        XCTAssertFalse(delegate.pinned)
        delegate.setFloatPinned(false)
        XCTAssertFalse(delegate.pinned)
        delegate.togglePinFromMenu(nil)
        XCTAssertTrue(delegate.pinned)
    }

    // MARK: - Float shell exit

    func testFloatShellExitQuitsOnlyWithoutTiledWindows() {
        XCTAssertEqual(AppDelegate.floatShellExitAction(hasNormalWindows: false), .quit)
        XCTAssertEqual(AppDelegate.floatShellExitAction(hasNormalWindows: true), .retireFloat)
    }

    // MARK: - Config reload

    private func load(_ text: String) throws -> FantasmaConfigLoadResult {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fantasma-lifecycle-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("fantasma.conf")
        try text.write(to: file, atomically: true, encoding: .utf8)
        return FantasmaConfigLoader.loadWithDiagnostics(
            path: file.path,
            ghosttyPath: dir.appendingPathComponent("missing").path
        )
    }

    func testReloadReportsUnreadableFileAndRejectedHotkey() throws {
        let unreadable = FantasmaConfigLoadResult(
            config: FantasmaConfig(),
            primaryReadable: false,
            diagnostics: []
        )
        XCTAssertNotNil(AppDelegate.reloadFailure(for: unreadable))

        let rejected = try XCTUnwrap(
            AppDelegate.reloadFailure(for: load("font_size = 15\nhotkey = not-a-key\n"))
        )
        XCTAssertTrue(rejected.contains("not-a-key"), rejected)

        XCTAssertNil(AppDelegate.reloadFailure(for: try load("hotkey = cmd+grave\n")))
        XCTAssertNil(AppDelegate.reloadFailure(for: try load("hotkey = not-a-key\nhotkey =\n")))
    }

    func testClearingHotkeyAfterAnInvalidLineDisablesIt() throws {
        var previous = FantasmaConfig()
        previous.hotkey = "cmd+grave"
        let next = try XCTUnwrap(AppDelegate.resolvedReloadConfig(
            previous: previous,
            loaded: load("hotkey = not-a-key\nhotkey =\n")
        ))
        XCTAssertEqual(next.hotkey, "")
    }

    private func needsRebuild(
        hasCommandOverride: Bool = false,
        _ change: (inout FantasmaConfig) -> Void
    ) -> Bool {
        let previous = FantasmaConfig()
        var current = previous
        change(&current)
        return AppDelegate.floatNeedsRebuild(
            previous: previous,
            current: current,
            hasCommandOverride: hasCommandOverride
        )
    }

    func testThemeOnlyReloadKeepsTheFloatSurface() {
        XCTAssertFalse(needsRebuild { $0.theme = "Nord" })
        XCTAssertFalse(needsRebuild { $0.themeLight = "Nord" })
        XCTAssertFalse(needsRebuild { $0.themeDark = "Nord" })
        XCTAssertFalse(needsRebuild { $0.hotkey = "cmd+grave" })
    }

    func testSurfaceSettingsStillRebuildTheFloat() {
        XCTAssertTrue(needsRebuild { $0.fontSize += 1 })
        XCTAssertTrue(needsRebuild { $0.padding += 1 })
        XCTAssertTrue(needsRebuild { $0.fontFamily = "Menlo" })
        XCTAssertTrue(needsRebuild { $0.copyOnSelect.toggle() })
        XCTAssertTrue(needsRebuild { $0.linkUrl.toggle() })
        XCTAssertTrue(needsRebuild { $0.shellIntegration.toggle() })
        XCTAssertTrue(needsRebuild { $0.command = "htop" })
    }

    func testCommandChangeKeepsAFloatRunningItsLaunchOverride() {
        XCTAssertFalse(needsRebuild(hasCommandOverride: true) { $0.command = "htop" })
        XCTAssertTrue(needsRebuild(hasCommandOverride: true) { $0.fontSize += 1 })
    }

    // MARK: - Modal alerts

    /// A modal loop started from a main-actor task must still drain the main
    /// queue, or terminals and IPC stall while an update alert is open.
    @MainActor
    func testMainQueueDrainsInsideNestedRunLoop() async {
        let drained = await AppDelegate.runOutsideMainQueue {
            let ran = Counter()
            DispatchQueue.main.async { ran.increment() }
            let deadline = Date(timeIntervalSinceNow: 60)
            while ran.value == 0, Date() < deadline {
                _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
            }
            return ran.value == 1
        }
        XCTAssertTrue(drained)
    }
}
