import XCTest
@testable import Fantasma

final class UpdateCheckerTests: XCTestCase {
    func testVersionComparisonUsesNumericComponents() {
        XCTAssertLessThan(FantasmaVersion("0.4.9")!, FantasmaVersion("v0.4.10")!)
        XCTAssertLessThan(FantasmaVersion("0.9.99")!, FantasmaVersion("1.0.0")!)
        XCTAssertEqual(FantasmaVersion("v0.4.11"), FantasmaVersion("0.4.11"))
    }

    func testCheckResultOnlyOffersNewerStableRelease() throws {
        guard case .available(let update) = try UpdateChecker.result(
            currentVersion: "0.4.11", release: release("v0.4.12")
        ) else {
            return XCTFail("A newer release should be offered")
        }
        XCTAssertEqual(update.version.description, "0.4.12")
        XCTAssertEqual(update.archiveURL.absoluteString, "https://github.com/andrew-bierman/fantasma/releases/download/v0.4.12/Fantasma-0.4.12-arm64.zip")

        guard case .current = try UpdateChecker.result(currentVersion: "0.4.11", release: release("v0.4.11")) else {
            return XCTFail("The installed release should be current")
        }
        guard case .current = try UpdateChecker.result(currentVersion: "0.4.12", release: release("v0.4.11")) else {
            return XCTFail("A development build should not offer an older release")
        }
    }

    func testMalformedVersionCannotProduceUpdateLink() {
        XCTAssertNil(FantasmaVersion("v0.4"))
        XCTAssertNil(FantasmaVersion("v0.4.11-beta"))
        XCTAssertNil(FantasmaVersion("v0.-1.0"))
        XCTAssertThrowsError(try UpdateChecker.result(currentVersion: "0.4.11", release: release("bad")))
    }

    func testNewerReleaseMustHaveTheExpectedArchiveAndChecksum() {
        XCTAssertThrowsError(try UpdateChecker.result(currentVersion: "0.4.11",
            release: release("v0.4.12", repository: "https://example.com/fantasma")))
        XCTAssertThrowsError(try UpdateChecker.result(currentVersion: "0.4.11",
            release: release("v0.4.12", digest: nil)))
    }

    func testCheckResultAcceptsUppercaseDigestAndNormalizesToLowercase() throws {
        let upperHex = "0123456789ABCDEF" + String(repeating: "F", count: 48)
        guard case .available(let update) = try UpdateChecker.result(
            currentVersion: "0.4.21",
            release: release("v0.4.22", digest: "sha256:\(upperHex)")
        ) else {
            return XCTFail("A release with an uppercase SHA-256 digest should be accepted")
        }
        XCTAssertEqual(update.sha256, upperHex.lowercased())

        guard case .available(let upperPrefixUpdate) = try UpdateChecker.result(
            currentVersion: "0.4.21",
            release: release("v0.4.22", digest: "SHA256:\(upperHex)")
        ) else {
            return XCTFail("A release with an uppercase SHA256 prefix should be accepted")
        }
        XCTAssertEqual(upperPrefixUpdate.sha256, upperHex.lowercased())

        XCTAssertThrowsError(try UpdateChecker.result(
            currentVersion: "0.4.21",
            release: release("v0.4.22", digest: "sha256:" + String(repeating: "G", count: 64))
        ))
    }

    func testAtomicReplacementCanRestorePreviousBundle() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let installed = folder.appendingPathComponent("Fantasma.app")
        let staged = folder.appendingPathComponent("Staged.app")
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: false)
        let marker = installed.appendingPathComponent("previous")
        XCTAssertTrue(FileManager.default.createFile(atPath: marker.path, contents: Data()))

        try UpdateInstaller.swap(installed, staged)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.appendingPathComponent("previous").path))
        try UpdateInstaller.swap(installed, staged)
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
    }

    private func release(
        _ tag: String,
        repository: String = "https://github.com/andrew-bierman/fantasma",
        digest: String? = "sha256:" + String(repeating: "a", count: 64)
    ) -> UpdateChecker.Release {
        let archive = "Fantasma-\(tag.dropFirst())-arm64.zip"
        return .init(tag_name: tag, assets: [
            .init(name: archive, browser_download_url: URL(string: "\(repository)/releases/download/\(tag)/\(archive)")!,
                  digest: digest),
        ])
    }
}
