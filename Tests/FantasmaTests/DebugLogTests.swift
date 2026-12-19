import XCTest
@testable import Fantasma

final class DebugLogTests: XCTestCase {
    private func makeTempDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("fantasma-debuglog-\(UUID().uuidString)", isDirectory: true)
    }

    @MainActor
    func testCreatesDirectoryAndFile() throws {
        let root = makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let logPath = root
            .appendingPathComponent("nested", isDirectory: true)
            .appendingPathComponent("logs", isDirectory: true)
            .appendingPathComponent("fantasma.log")
            .path

        fantasmaLog("booted", logPath: logPath)

        XCTAssertTrue(FileManager.default.fileExists(atPath: logPath))
        let content = try String(contentsOfFile: logPath, encoding: .utf8)
        XCTAssertTrue(content.contains("] booted\n"))
    }

    @MainActor
    func testLineFormatAndAppend() throws {
        let root = makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let logPath = root.appendingPathComponent("fantasma.log").path

        fantasmaLog("first event", logPath: logPath)
        fantasmaLog("second event", logPath: logPath)

        let content = try String(contentsOfFile: logPath, encoding: .utf8)
        XCTAssertTrue(content.hasSuffix("\n"))
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        XCTAssertEqual(lines.count, 2)

        let pattern = #"^\[\d{2}:\d{2}:\d{2}\.\d{3}\] "#
        XCTAssertNotNil(String(lines[0]).range(of: pattern, options: .regularExpression))
        XCTAssertNotNil(String(lines[1]).range(of: pattern, options: .regularExpression))
        XCTAssertTrue(lines[0].hasSuffix("] first event"))
        XCTAssertTrue(lines[1].hasSuffix("] second event"))
    }

    @MainActor
    func testSanitizesCarriageReturnsAndNewlines() throws {
        let root = makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let logPath = root.appendingPathComponent("fantasma.log").path

        fantasmaLog("alpha\nbeta\rgamma\r\ndelta", logPath: logPath)

        let content = try String(contentsOfFile: logPath, encoding: .utf8)
        XCTAssertFalse(content.contains("\r"))
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].hasSuffix("] alpha beta gamma delta"))
    }

    @MainActor
    func testTruncatesWhenExceedingMaxBytes() throws {
        let root = makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let logPath = root.appendingPathComponent("fantasma.log").path

        fantasmaLog("first-entry-over-limit", logPath: logPath, maxBytes: 10)
        fantasmaLog("after-truncate", logPath: logPath, maxBytes: 10)

        let truncated = try String(contentsOfFile: logPath, encoding: .utf8)
        XCTAssertFalse(truncated.contains("first-entry-over-limit"))
        XCTAssertTrue(truncated.contains("] after-truncate\n"))

        // Within maxBytes, subsequent writes append without truncating.
        fantasmaLog("still-appending", logPath: logPath, maxBytes: 500)
        let appended = try String(contentsOfFile: logPath, encoding: .utf8)
        XCTAssertTrue(appended.contains("] after-truncate\n"))
        XCTAssertTrue(appended.contains("] still-appending\n"))
    }
}
