import Foundation
import XCTest
@testable import Fantasma

final class UpdateInstallerTests: XCTestCase {
    func testFailureErrorDescription() {
        let failure = UpdateInstaller.Failure("Update failed cleanly.")
        XCTAssertEqual(failure.errorDescription, "Update failed cleanly.")
        XCTAssertEqual(failure.localizedDescription, "Update failed cleanly.")
    }

    func testSha256HexComputesDigestForFileContents() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("payload.bin")
        try Data("hello fantasma\n".utf8).write(to: file)

        XCTAssertEqual(
            try UpdateInstaller.sha256Hex(of: file),
            "0ed6a161ec127dbefb3ac2d8103f6a1465a6d8f5d4db85b8f954efde1b099a86"
        )
    }

    func testSha256HexComputesDigestForEmptyFile() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("empty.bin")
        try Data().write(to: file)

        XCTAssertEqual(
            try UpdateInstaller.sha256Hex(of: file),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
    }

    func testSha256HexStreamsMultiChunkFileContents() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("multi-chunk.bin")
        let payload = Data((0..<200_000).map { UInt8($0 & 0xff) })
        try payload.write(to: file)

        XCTAssertEqual(
            try UpdateInstaller.sha256Hex(of: file),
            "c7a7d73b68d21102bf7d6d9be27b4106497efc8119224bebfbd26b375541bde7"
        )
    }

    func testSha256HexThrowsWhenFileIsMissing() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let missing = dir.appendingPathComponent("does-not-exist.bin")
        XCTAssertThrowsError(try UpdateInstaller.sha256Hex(of: missing))
    }

    func testCandidateURLTargetsVersionedAppBundle() throws {
        let version = try XCTUnwrap(FantasmaVersion("0.4.21"))
        let folder = URL(fileURLWithPath: "/fantasma-stage", isDirectory: true)

        let candidate = UpdateInstaller.candidateURL(in: folder, version: version)
        XCTAssertEqual(candidate.path, "/fantasma-stage/Fantasma-0.4.21/Fantasma.app")
    }

    func testBundleVersionReadsCFBundleShortVersionString() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let appURL = dir.appendingPathComponent("Fantasma.app", isDirectory: true)
        let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contentsURL, withIntermediateDirectories: true)

        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.andrewbierman.fantasma",
            "CFBundleShortVersionString": "0.4.21",
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: contentsURL.appendingPathComponent("Info.plist"))

        XCTAssertEqual(UpdateInstaller.bundleVersion(at: appURL), "0.4.21")
    }

    func testBundleVersionReturnsNilWhenInfoPlistIsMissing() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let emptyApp = dir.appendingPathComponent("Missing.app", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyApp, withIntermediateDirectories: true)

        XCTAssertNil(UpdateInstaller.bundleVersion(at: emptyApp))
    }

    func testSwapExchangesDirectoriesAndSupportsRollback() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let installed = dir.appendingPathComponent("Fantasma.app", isDirectory: true)
        let staged = dir.appendingPathComponent("Staged.app", isDirectory: true)
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: false)

        try Data("v1".utf8).write(to: installed.appendingPathComponent("old.txt"))
        try Data("v2".utf8).write(to: staged.appendingPathComponent("new.txt"))

        try UpdateInstaller.swap(installed, staged)
        XCTAssertEqual(try String(contentsOf: installed.appendingPathComponent("new.txt"), encoding: .utf8), "v2")
        XCTAssertFalse(FileManager.default.fileExists(atPath: installed.appendingPathComponent("old.txt").path))
        XCTAssertEqual(try String(contentsOf: staged.appendingPathComponent("old.txt"), encoding: .utf8), "v1")
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.appendingPathComponent("new.txt").path))

        try UpdateInstaller.swap(installed, staged)
        XCTAssertEqual(try String(contentsOf: installed.appendingPathComponent("old.txt"), encoding: .utf8), "v1")
        XCTAssertEqual(try String(contentsOf: staged.appendingPathComponent("new.txt"), encoding: .utf8), "v2")
    }

    func testSwapThrowsPOSIXErrorWhenSourceOrDestinationMissing() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let existing = dir.appendingPathComponent("Fantasma.app", isDirectory: true)
        let missing = dir.appendingPathComponent("Missing.app", isDirectory: true)
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: false)

        XCTAssertThrowsError(try UpdateInstaller.swap(existing, missing)) { error in
            XCTAssertTrue(error is POSIXError)
        }
    }

    func testDistributionVerifierUsesSyspolicyCheckWhenAvailable() {
        let candidatePath = "/fantasma-stage/Fantasma-0.4.22/Fantasma.app"
        let command = UpdateInstaller.distributionVerifierCommand(for: candidatePath) { path in
            path == "/usr/bin/syspolicy_check"
        }

        XCTAssertEqual(command.executable, "/usr/bin/syspolicy_check")
        XCTAssertEqual(command.arguments, ["distribution", candidatePath])
    }

    func testDistributionVerifierFallsBackToSpctlWhenSyspolicyCheckMissing() {
        let candidatePath = "/fantasma-stage/Fantasma-0.4.22/Fantasma.app"
        let command = UpdateInstaller.distributionVerifierCommand(for: candidatePath) { _ in
            false
        }

        XCTAssertEqual(command.executable, "/usr/sbin/spctl")
        XCTAssertEqual(command.arguments, ["--assess", "--type", "execute", candidatePath])
    }

    func testValidateBundleDirectoryAcceptsRealDirectory() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let app = dir.appendingPathComponent("Fantasma.app", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: false)

        XCTAssertNoThrow(try UpdateInstaller.validateBundleDirectory(app))
    }

    func testValidateBundleDirectoryRejectsSymbolicLink() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let target = dir.appendingPathComponent("Real.app", isDirectory: true)
        let link = dir.appendingPathComponent("Link.app")
        let linkAsDirURL = dir.appendingPathComponent("Link.app", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        XCTAssertThrowsError(try UpdateInstaller.validateBundleDirectory(link)) { error in
            XCTAssertTrue(error is UpdateInstaller.Failure)
        }
        XCTAssertThrowsError(try UpdateInstaller.validateBundleDirectory(linkAsDirURL)) { error in
            XCTAssertTrue(error is UpdateInstaller.Failure)
        }
    }

    func testValidateBundleDirectoryRejectsRegularFile() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("Fantasma.app")
        try Data("not a bundle".utf8).write(to: file)

        XCTAssertThrowsError(try UpdateInstaller.validateBundleDirectory(file)) { error in
            XCTAssertTrue(error is UpdateInstaller.Failure)
        }
    }

    func testValidateBundleDirectoryThrowsWhenMissing() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let missing = dir.appendingPathComponent("Missing.app", isDirectory: true)
        XCTAssertThrowsError(try UpdateInstaller.validateBundleDirectory(missing))
    }

    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fantasma-installer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
