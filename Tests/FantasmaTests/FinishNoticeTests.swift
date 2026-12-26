import AppKit
import XCTest
@testable import Fantasma

@MainActor
final class FinishNoticeTests: XCTestCase {
    private func title(
        _ exitCode: Int? = 0, _ seconds: Double = 10, after: Int = 10, focused: Bool = false
    ) -> String? {
        FinishNotice.decide(exitCode: exitCode, seconds: seconds, notifyAfter: after, isFocused: focused)?.title
    }

    func testDecision() {
        XCTAssertNil(title(0, 9.9))
        XCTAssertEqual(title(0, 10), "Finished after 10s")
        XCTAssertNil(title(0, 10, focused: true))
        XCTAssertNil(title(0, 5000, after: 0))
        XCTAssertEqual(title(nil, 134), "Finished after 2m 14s")
        XCTAssertEqual(title(1, 12), "Failed with exit 1 after 12s")
        XCTAssertNil(title(130, 60))
    }

    func testDuration() {
        XCTAssertEqual(FinishNotice.duration(59.99), "59s")
        XCTAssertEqual(FinishNotice.duration(60), "1m 0s")
        XCTAssertEqual(FinishNotice.duration(3605), "1h 0m 5s")
    }

    private final class FakeCenter: NoticeCenter {
        var state: NoticePermission
        let answer: Bool
        let accepts: Bool
        var asked = 0
        var posted: [String] = []

        init(_ state: NoticePermission, answer: Bool = false, accepts: Bool = true) {
            self.state = state
            self.answer = answer
            self.accepts = accepts
        }

        func permission() async -> NoticePermission { state }
        func askPermission() async -> Bool {
            asked += 1
            state = answer ? .allowed : .denied
            return answer
        }
        func post(title: String, body: String, id: String) async -> Bool {
            if accepts { posted.append("\(title)|\(body)|\(id)") }
            return accepts
        }
    }

    private func sendTwice(_ center: FakeCenter?) async -> Int {
        var bells = 0
        let notifier = FinishNotifier(center: center) { bells += 1 }
        for _ in 1...2 { await notifier.send(FinishNotice(title: "Finished after 10s"), folder: "code", id: "a") }
        return bells
    }

    func testPermissionIsAskedOnceAtTheFirstNotice() async {
        let center = FakeCenter(.notAsked, answer: true)
        let bells = await sendTwice(center)
        XCTAssertEqual(center.asked, 1)
        XCTAssertEqual(center.posted, ["Finished after 10s|code|a", "Finished after 10s|code|a"])
        XCTAssertEqual(bells, 0)
    }

    func testDeniedPermissionRingsTheBellAndNeverAsksAgain() async {
        let center = FakeCenter(.notAsked, answer: false)
        let bells = await sendTwice(center)
        XCTAssertEqual(center.asked, 1)
        XCTAssertEqual(bells, 2)
        XCTAssertTrue(center.posted.isEmpty)
    }

    func testBellWhenMacOSRefusesOrThereIsNoCenter() async {
        let refused = await sendTwice(FakeCenter(.allowed, accepts: false))
        XCTAssertEqual(refused, 2)
        let missing = await sendTwice(nil)
        XCTAssertEqual(missing, 2)
    }

    func testClickingANoticeForAClosedTerminalIsHarmless() {
        AppDelegate().bringForward(terminal: "closed long ago")
    }

    func testGhostWithDotStaysATemplateAndLooksDifferent() {
        let plain = MenuBarGhost.makeImage()
        let dotted = MenuBarGhost.makeImage(dot: true)
        XCTAssertTrue(dotted.isTemplate)
        XCTAssertEqual(plain.size, dotted.size)
        XCTAssertNotEqual(plain.tiffRepresentation, dotted.tiffRepresentation)
    }
}
