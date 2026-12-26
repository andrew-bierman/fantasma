import XCTest
@testable import Fantasma

final class ForegroundActivityTests: XCTestCase {
    private func activity(shell: String = "zsh", custom: Bool = false) -> ForegroundActivity {
        ForegroundActivity(shellName: shell, hasCustomCommand: custom)
    }

    func testIdleShellThenCommandThenPrompt() {
        var activity = activity()
        XCTAssertFalse(activity.sample(pid: 10, name: "zsh").isRunningCommand)
        let running = activity.sample(pid: 20, name: "sleep")
        XCTAssertTrue(running.isRunningCommand)
        XCTAssertEqual(running.name, "sleep")
        XCTAssertFalse(activity.sample(pid: 10, name: "zsh").isRunningCommand)
    }

    func testNestedShellAndUnreadableNameCountOnceTheShellIsKnown() {
        var activity = activity()
        _ = activity.sample(pid: 10, name: "zsh")
        XCTAssertTrue(activity.sample(pid: 20, name: "zsh").isRunningCommand)
        XCTAssertTrue(activity.sample(pid: 21, name: nil).isRunningCommand)
        XCTAssertEqual(activity.shellPid, 10)
    }

    func testBeforeTheShellIsKnownOnlyARealCommandCounts() {
        for name in ["sh", "bash", "login", nil] {
            var activity = activity()
            XCTAssertFalse(activity.sample(pid: 10, name: name).isRunningCommand, name ?? "nil")
            XCTAssertNil(activity.shellPid, name ?? "nil")
        }
        var activity = activity()
        XCTAssertTrue(activity.sample(pid: 10, name: "vim").isRunningCommand)
        XCTAssertFalse(activity.sample(pid: nil, name: nil).isRunningCommand)
    }

    func testTheFirstPromptNamesTheShellWhateverItIsCalled() {
        var activity = activity()
        activity.promptShown(pid: nil)
        XCTAssertNil(activity.shellPid)
        activity.promptShown(pid: 10)
        XCTAssertFalse(activity.sample(pid: 10, name: "fish").isRunningCommand)
        XCTAssertTrue(activity.sample(pid: 20, name: "sh").isRunningCommand)
        // A prompt inside a nested shell doesn't replace it.
        activity.promptShown(pid: 20)
        XCTAssertEqual(activity.shellPid, 10)
    }

    func testVersionedShellBinaryIsTheShell() {
        var activity = activity()
        XCTAssertFalse(activity.sample(pid: 10, name: "zsh-5.9").isRunningCommand)
        XCTAssertEqual(activity.shellPid, 10)
    }

    func testCustomCommandShowsInTheTitleButIsNeverWorkToProtect() {
        var activity = activity(custom: true)
        let sample = activity.sample(pid: 10, name: "tmux")
        XCTAssertTrue(sample.isBusy)
        XCTAssertFalse(sample.isRunningCommand)
    }

    func testFloatIsReleasedOnlyWhenAskedIdleAndSeen() {
        for requested in [true, false] {
            for running in [true, false] {
                for unseen in [true, false] {
                    XCTAssertEqual(
                        ForegroundActivity.mayReleaseFloat(
                            requested: requested, isRunningCommand: running, hasUnseenOutput: unseen
                        ),
                        requested && !running && !unseen,
                        "\(requested) \(running) \(unseen)"
                    )
                }
            }
        }
    }

    func testWarningNamesEveryCommand() {
        XCTAssertEqual(
            ForegroundActivity.stopWarning(for: ["make"]), "“make” is still running and will be stopped."
        )
        XCTAssertEqual(
            ForegroundActivity.stopWarning(for: [nil]), "A command is still running and will be stopped."
        )
        let two = ForegroundActivity.stopWarning(for: ["make", "ssh"])
        XCTAssertTrue(two.contains("“make”") && two.contains("“ssh”") && two.contains(" are "), two)
    }

    @MainActor
    func testEscapeAnswersTheSafeButton() {
        let alert = ForegroundActivity.stopAlert(question: "Quit?", action: "Quit", names: ["make"])
        XCTAssertEqual(alert.buttons.map(\.title), ["Quit", "Cancel"])
        XCTAssertEqual(alert.buttons.last?.keyEquivalent, "\u{1b}")
    }
}
