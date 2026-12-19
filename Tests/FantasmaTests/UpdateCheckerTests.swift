import Foundation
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
        XCTAssertNil(FantasmaVersion("v0.-0.1"))
        XCTAssertNil(FantasmaVersion("v0.+1.0"))
        XCTAssertNil(FantasmaVersion("+1.0.0"))
        XCTAssertNil(FantasmaVersion("99999999999999999999.0.0"))
        XCTAssertNil(FantasmaVersion("\u{0660}.\u{0664}.\u{0662}\u{0668}"))
        XCTAssertNil(FantasmaVersion("v\u{0661}.\u{0662}.\u{0663}"))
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

    func testCheckResultRejectsInvalidDigestLengthsAndPrefixes() {
        let invalidDigests = [
            "sha256:" + String(repeating: "a", count: 63),
            "sha256:" + String(repeating: "a", count: 65),
            "sha512:" + String(repeating: "a", count: 64),
            "sha512:" + String(repeating: "a", count: 128),
        ]

        for digest in invalidDigests {
            XCTAssertThrowsError(
                try UpdateChecker.result(
                    currentVersion: "0.4.21",
                    release: release("v0.4.22", digest: digest)
                ),
                "Should reject digest \(digest)"
            ) { error in
                XCTAssertEqual(error as? UpdateChecker.CheckError, .missingArchive)
            }
        }
    }

    func testCheckErrorDescriptionsAreUserFacing() {
        XCTAssertEqual(
            UpdateChecker.CheckError.invalidResponse.errorDescription,
            "GitHub didn’t return release information."
        )
        XCTAssertEqual(
            UpdateChecker.CheckError.invalidVersion.errorDescription,
            "The release version couldn’t be read."
        )
        XCTAssertEqual(
            UpdateChecker.CheckError.missingArchive.errorDescription,
            "The release doesn’t have a verifiable Apple silicon download."
        )
    }

    func testCheckReturnsAvailableUpdateAndSetsExpectedRequest() async throws {
        let sha = String(repeating: "b", count: 64)
        let body = """
        {
          "tag_name": "v0.4.28",
          "assets": [
            {
              "name": "Fantasma-0.4.28-arm64.zip",
              "browser_download_url": "https://github.com/andrew-bierman/fantasma/releases/download/v0.4.28/Fantasma-0.4.28-arm64.zip",
              "digest": "sha256:\(sha)"
            }
          ]
        }
        """

        let result = try await UpdateChecker.check(currentVersion: "0.4.27") { request in
            XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "Fantasma-update-check")
            XCTAssertEqual(request.timeoutInterval, 8)
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (Data(body.utf8), response)
        }

        guard case .available(let update) = result else {
            return XCTFail("Expected an available update")
        }
        XCTAssertEqual(update.version.description, "0.4.28")
        XCTAssertEqual(update.sha256, sha)
        XCTAssertEqual(
            update.archiveURL.absoluteString,
            "https://github.com/andrew-bierman/fantasma/releases/download/v0.4.28/Fantasma-0.4.28-arm64.zip"
        )
    }

    func testCheckReturnsCurrentWhenUpToDate() async throws {
        let body = """
        {
          "tag_name": "v0.4.28",
          "assets": []
        }
        """

        let result = try await UpdateChecker.check(currentVersion: "0.4.28") { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (Data(body.utf8), response)
        }

        guard case .current = result else {
            return XCTFail("Expected current result when installed version matches latest")
        }
    }

    func testCheckThrowsInvalidResponseOnNon200Status() async {
        for statusCode in [404, 500] {
            do {
                _ = try await UpdateChecker.check(currentVersion: "0.4.27") { request in
                    let response = HTTPURLResponse(
                        url: request.url!,
                        statusCode: statusCode,
                        httpVersion: nil,
                        headerFields: nil
                    )!
                    return (Data(), response)
                }
                XCTFail("Expected invalidResponse for HTTP \(statusCode)")
            } catch let error as UpdateChecker.CheckError {
                XCTAssertEqual(error, .invalidResponse)
            } catch {
                XCTFail("Unexpected error for HTTP \(statusCode): \(error)")
            }
        }
    }

    func testCheckThrowsOnMalformedJSON() async {
        do {
            _ = try await UpdateChecker.check(currentVersion: "0.4.27") { request in
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (Data("{not valid json".utf8), response)
            }
            XCTFail("Expected DecodingError for malformed JSON")
        } catch is DecodingError {
            // expected
        } catch {
            XCTFail("Expected DecodingError, got \(error)")
        }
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
