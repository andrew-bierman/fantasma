import Darwin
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

    @MainActor
    func testCreatesParentDirectory0700AndLogFile0600() throws {
        let root = makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let logDir = root.appendingPathComponent("logs", isDirectory: true)
        let logPath = logDir.appendingPathComponent("fantasma.log").path

        fantasmaLog("permissions check", logPath: logPath)

        let dirAttrs = try FileManager.default.attributesOfItem(atPath: logDir.path)
        let dirMode = try XCTUnwrap((dirAttrs[.posixPermissions] as? NSNumber)?.uint16Value)
        XCTAssertEqual(dirMode & 0o777, 0o700)

        let fileAttrs = try FileManager.default.attributesOfItem(atPath: logPath)
        let fileMode = try XCTUnwrap((fileAttrs[.posixPermissions] as? NSNumber)?.uint16Value)
        XCTAssertEqual(fileMode & 0o777, 0o600)
    }

    @MainActor
    func testRefusesSymlinkAndLeavesTargetUntouched() throws {
        let root = makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let targetURL = root.appendingPathComponent("target.txt")
        let symlinkURL = root.appendingPathComponent("fantasma.log")
        try "sentinel\n".write(to: targetURL, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: targetURL)

        fantasmaLog("should-not-write", logPath: symlinkURL.path)

        let targetContent = try String(contentsOf: targetURL, encoding: .utf8)
        XCTAssertEqual(targetContent, "sentinel\n")
        let attrs = try FileManager.default.attributesOfItem(atPath: symlinkURL.path)
        XCTAssertEqual(attrs[.type] as? FileAttributeType, .typeSymbolicLink)
    }

    @MainActor
    func testRefusesDanglingSymlinkAndDoesNotCreateTarget() throws {
        let root = makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let missingTargetURL = root.appendingPathComponent("never-created.txt")
        let symlinkURL = root.appendingPathComponent("fantasma.log")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: missingTargetURL)

        fantasmaLog("should-not-create-target", logPath: symlinkURL.path)

        XCTAssertFalse(FileManager.default.fileExists(atPath: missingTargetURL.path))
    }

    @MainActor
    func testTimestampUses24HourPOSIXFormat() throws {
        let root = makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let logPath = root.appendingPathComponent("fantasma.log").path
        fantasmaLog("clock", logPath: logPath)

        let content = try String(contentsOfFile: logPath, encoding: .utf8)
        let pattern = #"^\[([01]\d|2[0-3]):[0-5]\d:[0-5]\d\.\d{3}\] clock\n$"#
        XCTAssertNotNil(
            content.range(of: pattern, options: .regularExpression),
            "Unexpected timestamp format: \(content)"
        )
    }

    @MainActor
    func testRefusesFIFOWithoutBlocking() throws {
        let root = makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let fifoPath = root.appendingPathComponent("fantasma.log").path
        let mkfifoResult = fifoPath.withCString { Darwin.mkfifo($0, mode_t(0o600)) }
        XCTAssertEqual(mkfifoResult, 0)

        fantasmaLog("should-not-block-on-fifo", logPath: fifoPath)

        var st: Darwin.stat = .init()
        let statResult = fifoPath.withCString { Darwin.lstat($0, &st) }
        XCTAssertEqual(statResult, 0)
        XCTAssertEqual(UInt32(st.st_mode) & UInt32(S_IFMT), UInt32(S_IFIFO))
    }

    @MainActor
    func testTightensPreExisting0644LogFileTo0600() throws {
        let root = makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let logPath = root.appendingPathComponent("fantasma.log").path
        try "legacy\n".write(toFile: logPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: logPath)

        fantasmaLog("tightened", logPath: logPath)

        let fileAttrs = try FileManager.default.attributesOfItem(atPath: logPath)
        let fileMode = try XCTUnwrap((fileAttrs[.posixPermissions] as? NSNumber)?.uint16Value)
        XCTAssertEqual(fileMode & 0o777, 0o600)

        let content = try String(contentsOfFile: logPath, encoding: .utf8)
        XCTAssertTrue(content.contains("legacy\n"))
        XCTAssertTrue(content.contains("] tightened\n"))
    }
}
