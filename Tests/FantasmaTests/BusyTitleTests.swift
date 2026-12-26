import Darwin
import XCTest
@testable import Fantasma

final class BusyTitleTests: XCTestCase {
    func testNoForegroundProcessIsIdle() {
        // No process yet (or already torn down): idle, nothing locked.
        let result = BusyTitle.hasRunningCommand(
            foregroundPid: nil,
            foregroundName: nil,
            shellName: "zsh",
            shellPid: nil
        )
        XCTAssertFalse(result.isBusy)
        XCTAssertNil(result.lockedShellPid)
    }

    func testUnidentifiedForegroundMatchingShellNameLocksShellPid() {
        let result = BusyTitle.hasRunningCommand(
            foregroundPid: 4242,
            foregroundName: "zsh",
            shellName: "zsh",
            shellPid: nil
        )
        XCTAssertFalse(result.isBusy)
        XCTAssertEqual(result.lockedShellPid, 4242)
    }

    func testShellWrapperIsIgnoredBeforeTheShellIsObserved() {
        // Fantasma execs the login shell through /bin/sh -c; the wrapper
        // must not surface as a running command (nor lock as the shell).
        let result = BusyTitle.hasRunningCommand(
            foregroundPid: 100,
            foregroundName: "sh",
            shellName: "zsh",
            shellPid: nil
        )
        XCTAssertFalse(result.isBusy)
        XCTAssertNil(result.lockedShellPid)
    }

    func testUnknownForegroundCommandIsBusyWithoutLocking() {
        let result = BusyTitle.hasRunningCommand(
            foregroundPid: 200,
            foregroundName: "vim",
            shellName: "zsh",
            shellPid: nil
        )
        XCTAssertTrue(result.isBusy)
        XCTAssertNil(result.lockedShellPid)
    }

    func testLockedShellPidMakesIdentityWinOverNames() {
        // Same pid as the locked shell: idle even if proc_name returned
        // something else.
        let idle = BusyTitle.hasRunningCommand(
            foregroundPid: 4242,
            foregroundName: "renamed-shell",
            shellName: "zsh",
            shellPid: 4242
        )
        XCTAssertFalse(idle.isBusy)
        XCTAssertEqual(idle.lockedShellPid, 4242)

        // A different foreground is busy while keeping the login shell pid
        // locked so returning to the login shell restores idle by identity.
        let busy = BusyTitle.hasRunningCommand(
            foregroundPid: 200,
            foregroundName: "vim",
            shellName: "zsh",
            shellPid: 4242
        )
        XCTAssertTrue(busy.isBusy)
        XCTAssertEqual(busy.lockedShellPid, 4242)
        let returned = BusyTitle.hasRunningCommand(
            foregroundPid: 4242,
            foregroundName: "zsh",
            shellName: "zsh",
            shellPid: busy.lockedShellPid
        )
        XCTAssertFalse(returned.isBusy)
        XCTAssertEqual(returned.lockedShellPid, 4242)
    }

    func testNestedSubshellRemainsBusyWhileShellPidIsLocked() {
        // Lock the login shell first.
        let initial = BusyTitle.hasRunningCommand(
            foregroundPid: 4242,
            foregroundName: "zsh",
            shellName: "zsh",
            shellPid: nil
        )
        XCTAssertFalse(initial.isBusy)
        XCTAssertEqual(initial.lockedShellPid, 4242)

        // Running a nested `zsh` (different pid, same basename) must stay busy
        // across consecutive polls instead of re-locking onto the child shell.
        let nestedFirst = BusyTitle.hasRunningCommand(
            foregroundPid: 5000,
            foregroundName: "zsh",
            shellName: "zsh",
            shellPid: initial.lockedShellPid
        )
        XCTAssertTrue(nestedFirst.isBusy)
        XCTAssertEqual(nestedFirst.lockedShellPid, 4242)

        let nestedSecond = BusyTitle.hasRunningCommand(
            foregroundPid: 5000,
            foregroundName: "zsh",
            shellName: "zsh",
            shellPid: nestedFirst.lockedShellPid
        )
        XCTAssertTrue(nestedSecond.isBusy)
        XCTAssertEqual(nestedSecond.lockedShellPid, 4242)

        // Once the subshell exits, the original login shell pid is idle again.
        let backToLogin = BusyTitle.hasRunningCommand(
            foregroundPid: 4242,
            foregroundName: "zsh",
            shellName: "zsh",
            shellPid: nestedSecond.lockedShellPid
        )
        XCTAssertFalse(backToLogin.isBusy)
        XCTAssertEqual(backToLogin.lockedShellPid, 4242)
    }

    func testDisplayTitle() {
        XCTAssertEqual(BusyTitle.displayTitle(isBusy: true, foregroundName: "vim"), "fantasma — vim")
        XCTAssertEqual(BusyTitle.displayTitle(isBusy: false, foregroundName: "vim"), "fantasma")
        XCTAssertEqual(BusyTitle.displayTitle(isBusy: true, foregroundName: nil), "fantasma")
        XCTAssertEqual(BusyTitle.displayTitle(isBusy: true, foregroundName: ""), "fantasma")
        let code = NSHomeDirectory() + "/code"
        XCTAssertEqual(BusyTitle.displayTitle(isBusy: false, foregroundName: "zsh", directory: code), "fantasma — ~/code")
        XCTAssertEqual(BusyTitle.displayTitle(isBusy: true, foregroundName: "vim", directory: code), "fantasma — vim")
        XCTAssertEqual(BusyTitle.displayTitle(isBusy: false, foregroundName: nil, directory: "/etc"), "fantasma — /etc")
    }

    func testProcessNameAnswersForOwnProcess() {
        // The basename source resolves a live, self-owned pid; exact value
        // depends on the test runner's path, so only presence is asserted.
        let name = BusyTitle.processName(for: getpid())
        XCTAssertNotNil(name)
        XCTAssertFalse(name?.isEmpty ?? true)
    }

    func testFallbackProcessNameResolvesOwnPidAndRejectsInvalidPid() {
        let name = BusyTitle.fallbackProcessName(for: getpid())
        XCTAssertNotNil(name)
        XCTAssertFalse(name?.isEmpty ?? true)
        XCTAssertNil(BusyTitle.fallbackProcessName(for: -1))
    }

    func testNilForegroundNameBeforeLockIsIdle() {
        let result = BusyTitle.hasRunningCommand(
            foregroundPid: 300,
            foregroundName: nil,
            shellName: "zsh",
            shellPid: nil
        )
        XCTAssertFalse(result.isBusy)
        XCTAssertNil(result.lockedShellPid)
    }

    func testNilForegroundPidPreservesLockedShellPid() {
        let result = BusyTitle.hasRunningCommand(
            foregroundPid: nil,
            foregroundName: nil,
            shellName: "zsh",
            shellPid: 4242
        )
        XCTAssertFalse(result.isBusy)
        XCTAssertEqual(result.lockedShellPid, 4242)
    }

    func testLoginShellNamedShLocksShellPidInsteadOfBeingIgnored() {
        let result = BusyTitle.hasRunningCommand(
            foregroundPid: 777,
            foregroundName: "sh",
            shellName: "sh",
            shellPid: nil
        )
        XCTAssertFalse(result.isBusy)
        XCTAssertEqual(result.lockedShellPid, 777)
    }
}
