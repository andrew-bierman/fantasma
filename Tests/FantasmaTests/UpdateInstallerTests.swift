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

    func testValidateAppBundleAcceptsValidAppBundle() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let app = dir.appendingPathComponent("Fantasma.app", isDirectory: true)
        try makeAppBundle(at: app)

        XCTAssertNoThrow(try UpdateInstaller.validateAppBundle(app))
    }

    func testValidateAppBundleRejectsNonAppDirectory() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let binDir = dir.appendingPathComponent("bin", isDirectory: true)
        let contentsDir = binDir.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contentsDir, withIntermediateDirectories: true)
        try Data().write(to: contentsDir.appendingPathComponent("Info.plist"))

        XCTAssertThrowsError(try UpdateInstaller.validateAppBundle(binDir)) { error in
            XCTAssertTrue(error is UpdateInstaller.Failure)
        }
    }

    func testValidateAppBundleRejectsSymlinkedApp() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let realApp = dir.appendingPathComponent("Real.app", isDirectory: true)
        try makeAppBundle(at: realApp)
        let linkApp = dir.appendingPathComponent("Link.app")
        try FileManager.default.createSymbolicLink(at: linkApp, withDestinationURL: realApp)

        XCTAssertThrowsError(try UpdateInstaller.validateAppBundle(linkApp)) { error in
            XCTAssertTrue(error is UpdateInstaller.Failure)
        }
    }

    func testValidateAppBundleRejectsMissingInfoPlist() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let app = dir.appendingPathComponent("Fantasma.app", isDirectory: true)
        try FileManager.default.createDirectory(
            at: app.appendingPathComponent("Contents", isDirectory: true),
            withIntermediateDirectories: true
        )

        XCTAssertThrowsError(try UpdateInstaller.validateAppBundle(app)) { error in
            XCTAssertTrue(error is UpdateInstaller.Failure)
        }
    }

    func testValidateAppBundleRejectsSymlinkedInfoPlist() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let app = dir.appendingPathComponent("Fantasma.app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let realPlist = dir.appendingPathComponent("OutsideInfo.plist")
        try Data("<plist/>".utf8).write(to: realPlist)
        try FileManager.default.createSymbolicLink(
            at: contents.appendingPathComponent("Info.plist"),
            withDestinationURL: realPlist
        )

        XCTAssertThrowsError(try UpdateInstaller.validateAppBundle(app)) { error in
            XCTAssertTrue(error is UpdateInstaller.Failure)
        }
    }

    func testValidateArchiveURLAcceptsOfficialGitHubRelease() throws {
        let version = try XCTUnwrap(FantasmaVersion("0.4.28"))
        let url = try XCTUnwrap(
            URL(string: "https://github.com/andrew-bierman/fantasma/releases/download/v0.4.28/Fantasma-0.4.28-arm64.zip")
        )
        XCTAssertNoThrow(try UpdateInstaller.validateArchiveURL(url, version: version))
    }

    func testValidateArchiveURLRejectsUnexpectedOriginOrPath() throws {
        let version = try XCTUnwrap(FantasmaVersion("0.4.28"))
        let invalidURLs = [
            "http://github.com/andrew-bierman/fantasma/releases/download/v0.4.28/Fantasma-0.4.28-arm64.zip",
            "https://evil.example.com/andrew-bierman/fantasma/releases/download/v0.4.28/Fantasma-0.4.28-arm64.zip",
            "https://github.com.evil.example.com/andrew-bierman/fantasma/releases/download/v0.4.28/Fantasma-0.4.28-arm64.zip",
            "https://github.com/other-org/fantasma/releases/download/v0.4.28/Fantasma-0.4.28-arm64.zip",
            "https://github.com/andrew-bierman/fantasma/releases/download/v0.4.27/Fantasma-0.4.27-arm64.zip",
            "https://github.com/andrew-bierman/fantasma/releases/download/v0.4.28/Fantasma-0.4.28-x86_64.zip",
            "https://github.com/andrew-bierman/fantasma/releases/download/v0.4.28/Fantasma-0.4.28-arm64.zip?raw=1",
        ]

        for raw in invalidURLs {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertThrowsError(try UpdateInstaller.validateArchiveURL(url, version: version), "Should reject \(raw)") { error in
                XCTAssertTrue(error is UpdateInstaller.Failure)
            }
        }
    }

    func testValidateArchiveEntriesAcceptsValidReleaseZip() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let version = try XCTUnwrap(FantasmaVersion("0.4.28"))
        let zipURL = dir.appendingPathComponent("valid.zip")
        let dittoTimestampExtra = makeExtraField(headerID: 0x5855, payload: Data(repeating: 0, count: 8))
        let zipData = buildZip(entries: [
            TestZipEntry(name: "Fantasma-0.4.28/", externalAttrs: UInt32(0o040755) << 16, extraField: dittoTimestampExtra),
            TestZipEntry(name: "Fantasma-0.4.28/Fantasma.app/", externalAttrs: UInt32(0o040755) << 16, extraField: dittoTimestampExtra),
            TestZipEntry(name: "Fantasma-0.4.28/Fantasma.app/Contents/Info.plist", content: Data("plist".utf8), extraField: dittoTimestampExtra),
            TestZipEntry(
                name: "Fantasma-0.4.28/Fantasma.app/Contents/MacOS/Fantasma",
                content: Data("binary".utf8),
                externalAttrs: UInt32(0o100755) << 16,
                extraField: dittoTimestampExtra
            ),
            TestZipEntry(name: "__MACOSX/", externalAttrs: UInt32(0o040755) << 16),
            TestZipEntry(name: "__MACOSX/Fantasma-0.4.28/", externalAttrs: UInt32(0o040755) << 16),
            TestZipEntry(
                name: "__MACOSX/Fantasma-0.4.28/._Fantasma.app",
                content: Data("appledouble".utf8),
                extraField: dittoTimestampExtra
            ),
        ])
        try zipData.write(to: zipURL)

        XCTAssertNoThrow(try UpdateInstaller.validateArchiveEntries(at: zipURL, version: version))
    }

    func testValidateArchiveEntriesRejectsUnexpectedMacOSMetadataPaths() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let version = try XCTUnwrap(FantasmaVersion("0.4.28"))
        let invalidMetadataPaths = [
            "__MACOSX/Other/._evil",
            "__MACOSX/Fantasma-0.4.27/._Fantasma.app",
            "__MACOSX/Fantasma-0.4.28/../evil",
            "__MACOSX/._evil",
        ]

        for (index, badPath) in invalidMetadataPaths.enumerated() {
            let zipURL = dir.appendingPathComponent("bad-macosx-\(index).zip")
            try buildZip(entries: [TestZipEntry(name: badPath)]).write(to: zipURL)
            XCTAssertThrowsError(
                try UpdateInstaller.validateArchiveEntries(at: zipURL, version: version),
                "Should reject metadata path \(badPath)"
            ) { error in
                XCTAssertTrue(error is UpdateInstaller.Failure)
            }
        }
    }

    func testValidateArchiveEntriesRejectsDisallowedAndMalformedExtraFields() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let version = try XCTUnwrap(FantasmaVersion("0.4.28"))
        let invalidExtraFields: [(String, Data)] = [
            ("unicode-path-0x7075", makeExtraField(headerID: 0x7075, payload: Data("override".utf8))),
            ("zip64-0x0001", makeExtraField(headerID: 0x0001, payload: Data(repeating: 0, count: 8))),
            ("asi-unix-0x756e", makeExtraField(headerID: 0x756e, payload: Data(repeating: 0, count: 14))),
            ("truncated-tlv", Data([0x55, 0x58])),
            ("overflow-tlv", Data([0x55, 0x58, 0x10, 0x00, 0x01, 0x02])),
        ]

        for (label, extraField) in invalidExtraFields {
            let zipURL = dir.appendingPathComponent("bad-extra-\(label).zip")
            try buildZip(entries: [
                TestZipEntry(
                    name: "Fantasma-0.4.28/Fantasma.app/Contents/Info.plist",
                    content: Data("plist".utf8),
                    extraField: extraField
                ),
            ]).write(to: zipURL)

            XCTAssertThrowsError(
                try UpdateInstaller.validateArchiveEntries(at: zipURL, version: version),
                "Should reject extra field \(label)"
            ) { error in
                XCTAssertTrue(error is UpdateInstaller.Failure)
            }
        }
    }

    func testValidateArchiveEntriesRejectsGapBetweenCentralDirectoryAndEOCD() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let version = try XCTUnwrap(FantasmaVersion("0.4.28"))
        let zipURL = dir.appendingPathComponent("cd-gap.zip")
        try buildZip(
            entries: [
                TestZipEntry(
                    name: "Fantasma-0.4.28/Fantasma.app/Contents/Info.plist",
                    content: Data("plist".utf8)
                ),
            ],
            gapBeforeEOCD: 20
        ).write(to: zipURL)

        XCTAssertThrowsError(try UpdateInstaller.validateArchiveEntries(at: zipURL, version: version)) { error in
            XCTAssertTrue(error is UpdateInstaller.Failure)
        }
    }

    func testValidateArchiveEntriesRejectsSpecialPosixFileTypes() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let version = try XCTUnwrap(FantasmaVersion("0.4.28"))
        let disallowedModes: [UInt32] = [
            0o010644, // FIFO
            0o020600, // Character device
            0o140755, // Socket
        ]

        for (index, mode) in disallowedModes.enumerated() {
            let zipURL = dir.appendingPathComponent("special-\(index).zip")
            try buildZip(entries: [
                TestZipEntry(
                    name: "Fantasma-0.4.28/Fantasma.app/Contents/special",
                    versionMadeBy: (3 << 8) | 20,
                    externalAttrs: mode << 16
                ),
            ]).write(to: zipURL)

            XCTAssertThrowsError(
                try UpdateInstaller.validateArchiveEntries(at: zipURL, version: version),
                "Should reject POSIX mode \(String(mode, radix: 8))"
            ) { error in
                XCTAssertTrue(error is UpdateInstaller.Failure)
            }
        }
    }

    func testValidateArchiveEntriesRejectsPathTraversalAndBadPaths() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let version = try XCTUnwrap(FantasmaVersion("0.4.28"))
        let badPaths = [
            "../escape",
            "Fantasma-0.4.28/../escape",
            "/etc/passwd",
            "Fantasma-0.4.27/Fantasma.app/Contents/Info.plist",
            "Other/Fantasma.app/Contents/Info.plist",
            "Fantasma-0.4.28\\..\\evil",
        ]

        for (index, badPath) in badPaths.enumerated() {
            let zipURL = dir.appendingPathComponent("bad-\(index).zip")
            try buildZip(entries: [TestZipEntry(name: badPath)]).write(to: zipURL)
            XCTAssertThrowsError(
                try UpdateInstaller.validateArchiveEntries(at: zipURL, version: version),
                "Should reject path \(badPath)"
            ) { error in
                XCTAssertTrue(error is UpdateInstaller.Failure)
            }
        }
    }

    func testValidateArchiveEntriesRejectsNulByteInEntryName() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let version = try XCTUnwrap(FantasmaVersion("0.4.28"))
        let zipURL = dir.appendingPathComponent("nul.zip")
        var rawName = Data("Fantasma-0.4.28/Fantasma.app/Contents/Info.plist".utf8)
        rawName.append(0)
        try buildZip(entries: [TestZipEntry(name: "", nameBytes: rawName)]).write(to: zipURL)

        XCTAssertThrowsError(try UpdateInstaller.validateArchiveEntries(at: zipURL, version: version)) { error in
            XCTAssertTrue(error is UpdateInstaller.Failure)
        }
    }

    func testValidateArchiveEntriesRejectsSymlinkEntry() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let version = try XCTUnwrap(FantasmaVersion("0.4.28"))
        let zipURL = dir.appendingPathComponent("symlink.zip")
        try buildZip(entries: [
            TestZipEntry(
                name: "Fantasma-0.4.28/Fantasma.app/Contents/Info.plist",
                content: Data("/etc/hosts".utf8),
                versionMadeBy: (3 << 8) | 20,
                externalAttrs: UInt32(0o120777) << 16
            ),
        ]).write(to: zipURL)

        XCTAssertThrowsError(try UpdateInstaller.validateArchiveEntries(at: zipURL, version: version)) { error in
            XCTAssertTrue(error is UpdateInstaller.Failure)
        }
    }

    func testValidateArchiveEntriesRejectsEncryptedEntry() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let version = try XCTUnwrap(FantasmaVersion("0.4.28"))
        let zipURL = dir.appendingPathComponent("encrypted.zip")
        try buildZip(entries: [
            TestZipEntry(
                name: "Fantasma-0.4.28/Fantasma.app/Contents/Info.plist",
                content: Data("secret".utf8),
                generalPurposeFlag: 0x0001
            ),
        ]).write(to: zipURL)

        XCTAssertThrowsError(try UpdateInstaller.validateArchiveEntries(at: zipURL, version: version)) { error in
            XCTAssertTrue(error is UpdateInstaller.Failure)
        }
    }

    func testValidateArchiveEntriesRejectsOversizedUncompressedSize() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let version = try XCTUnwrap(FantasmaVersion("0.4.28"))
        let zipURL = dir.appendingPathComponent("oversized.zip")
        try buildZip(entries: [
            TestZipEntry(
                name: "Fantasma-0.4.28/Fantasma.app/Contents/MacOS/Fantasma",
                uncompressedSizeOverride: 2048
            ),
        ]).write(to: zipURL)

        XCTAssertThrowsError(
            try UpdateInstaller.validateArchiveEntries(at: zipURL, version: version, maxUncompressedBytes: 1024)
        ) { error in
            XCTAssertTrue(error is UpdateInstaller.Failure)
        }
    }

    func testValidateArchiveEntriesRejectsZip64EmptyAndTruncatedArchives() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let version = try XCTUnwrap(FantasmaVersion("0.4.28"))

        let emptyZip = dir.appendingPathComponent("empty.zip")
        try buildZip(entries: []).write(to: emptyZip)
        XCTAssertThrowsError(try UpdateInstaller.validateArchiveEntries(at: emptyZip, version: version)) { error in
            XCTAssertTrue(error is UpdateInstaller.Failure)
        }

        let zip64EOCD = dir.appendingPathComponent("zip64-eocd.zip")
        try buildZip(
            entries: [TestZipEntry(name: "Fantasma-0.4.28/Fantasma.app/Contents/Info.plist")],
            totalEntriesOverride: 0xFFFF
        ).write(to: zip64EOCD)
        XCTAssertThrowsError(try UpdateInstaller.validateArchiveEntries(at: zip64EOCD, version: version)) { error in
            XCTAssertTrue(error is UpdateInstaller.Failure)
        }

        let zip64Entry = dir.appendingPathComponent("zip64-entry.zip")
        try buildZip(entries: [
            TestZipEntry(
                name: "Fantasma-0.4.28/Fantasma.app/Contents/Info.plist",
                uncompressedSizeOverride: 0xFFFF_FFFF
            ),
        ]).write(to: zip64Entry)
        XCTAssertThrowsError(try UpdateInstaller.validateArchiveEntries(at: zip64Entry, version: version)) { error in
            XCTAssertTrue(error is UpdateInstaller.Failure)
        }

        let truncatedZip = dir.appendingPathComponent("truncated.zip")
        let validData = buildZip(entries: [
            TestZipEntry(name: "Fantasma-0.4.28/Fantasma.app/Contents/Info.plist", content: Data("abc".utf8)),
        ])
        try validData.prefix(validData.count - 5).write(to: truncatedZip)
        XCTAssertThrowsError(try UpdateInstaller.validateArchiveEntries(at: truncatedZip, version: version)) { error in
            XCTAssertTrue(error is UpdateInstaller.Failure)
        }

        let corruptZip = dir.appendingPathComponent("corrupt.zip")
        try Data("not a zip archive at all".utf8).write(to: corruptZip)
        XCTAssertThrowsError(try UpdateInstaller.validateArchiveEntries(at: corruptZip, version: version)) { error in
            XCTAssertTrue(error is UpdateInstaller.Failure)
        }
    }

    func testRunTerminatesTimedOutSubprocess() {
        let start = Date()
        XCTAssertThrowsError(
            try UpdateInstaller.run("/bin/sleep", ["60"], timeout: 0.2, failure: "timed out")
        ) { error in
            XCTAssertEqual((error as? UpdateInstaller.Failure)?.errorDescription, "timed out")
        }
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertLessThan(elapsed, 30)
    }

    func testRunHandlesZeroAndNonZeroExitStatuses() {
        XCTAssertNoThrow(try UpdateInstaller.run("/usr/bin/true", [], timeout: 5, failure: "should succeed"))
        XCTAssertThrowsError(
            try UpdateInstaller.run("/usr/bin/false", [], timeout: 5, failure: "command failed")
        ) { error in
            XCTAssertEqual((error as? UpdateInstaller.Failure)?.errorDescription, "command failed")
        }
    }

    @MainActor
    func testPerformInstallSucceedsAndCleansUpStagingFolder() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let installedApp = dir.appendingPathComponent("Fantasma.app", isDirectory: true)
        try makeAppBundle(at: installedApp, version: "0.4.27", marker: "old")

        let stagingFolder = dir.appendingPathComponent(".fantasma-update-success", isDirectory: true)
        let stagedApp = stagingFolder.appendingPathComponent("Fantasma-0.4.28/Fantasma.app", isDirectory: true)
        try makeAppBundle(at: stagedApp, version: "0.4.28", marker: "new")

        let release = try makeTestRelease(version: "0.4.28")
        var launchedURL: URL?

        try await UpdateInstaller.performInstall(
            release,
            replacing: installedApp,
            stage: { _, _ in stagedApp },
            swap: UpdateInstaller.swap,
            launch: { url in launchedURL = url }
        )

        XCTAssertEqual(launchedURL, installedApp)
        XCTAssertEqual(
            try String(contentsOf: installedApp.appendingPathComponent("Contents/marker.txt"), encoding: .utf8),
            "new"
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: stagingFolder.path))
    }

    @MainActor
    func testPerformInstallRollsBackAndCleansUpWhenLaunchFails() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let installedApp = dir.appendingPathComponent("Fantasma.app", isDirectory: true)
        try makeAppBundle(at: installedApp, version: "0.4.27", marker: "old")

        let stagingFolder = dir.appendingPathComponent(".fantasma-update-rollback", isDirectory: true)
        let stagedApp = stagingFolder.appendingPathComponent("Fantasma-0.4.28/Fantasma.app", isDirectory: true)
        try makeAppBundle(at: stagedApp, version: "0.4.28", marker: "new")

        let release = try makeTestRelease(version: "0.4.28")

        do {
            try await UpdateInstaller.performInstall(
                release,
                replacing: installedApp,
                stage: { _, _ in stagedApp },
                swap: UpdateInstaller.swap,
                launch: { _ in throw TestError.launchFailed }
            )
            XCTFail("Expected launch failure to throw")
        } catch let failure as UpdateInstaller.Failure {
            XCTAssertEqual(
                failure.errorDescription,
                "The updated app couldn’t open. Your previous version is still installed."
            )
        }

        XCTAssertEqual(
            try String(contentsOf: installedApp.appendingPathComponent("Contents/marker.txt"), encoding: .utf8),
            "old"
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: stagingFolder.path))
    }

    @MainActor
    func testPerformInstallRetainsBackupWhenRollbackFails() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let installedApp = dir.appendingPathComponent("Fantasma.app", isDirectory: true)
        try makeAppBundle(at: installedApp, version: "0.4.27", marker: "old")

        let stagingFolder = dir.appendingPathComponent(".fantasma-update-retain", isDirectory: true)
        let stagedApp = stagingFolder.appendingPathComponent("Fantasma-0.4.28/Fantasma.app", isDirectory: true)
        try makeAppBundle(at: stagedApp, version: "0.4.28", marker: "new")

        let release = try makeTestRelease(version: "0.4.28")
        var swapCount = 0

        do {
            try await UpdateInstaller.performInstall(
                release,
                replacing: installedApp,
                stage: { _, _ in stagedApp },
                swap: { lhs, rhs in
                    swapCount += 1
                    if swapCount == 1 {
                        try UpdateInstaller.swap(lhs, rhs)
                    } else {
                        throw TestError.rollbackSwapFailed
                    }
                },
                launch: { _ in throw TestError.launchFailed }
            )
            XCTFail("Expected rollback failure to throw")
        } catch let failure as UpdateInstaller.Failure {
            XCTAssertTrue(failure.errorDescription?.contains(stagedApp.path) == true)
        }

        XCTAssertEqual(swapCount, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: stagingFolder.path))
        XCTAssertEqual(
            try String(contentsOf: stagedApp.appendingPathComponent("Contents/marker.txt"), encoding: .utf8),
            "old"
        )
    }

    @MainActor
    func testPerformInstallPropagatesStagingErrorWithoutSwapping() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let installedApp = dir.appendingPathComponent("Fantasma.app", isDirectory: true)
        try makeAppBundle(at: installedApp, version: "0.4.27")
        let release = try makeTestRelease(version: "0.4.28")

        var swapCalled = false
        var launchCalled = false

        do {
            try await UpdateInstaller.performInstall(
                release,
                replacing: installedApp,
                stage: { _, _ in throw TestError.stageFailed },
                swap: { _, _ in swapCalled = true },
                launch: { _ in launchCalled = true }
            )
            XCTFail("Expected staging failure to propagate")
        } catch TestError.stageFailed {
            // expected
        }

        XCTAssertFalse(swapCalled)
        XCTAssertFalse(launchCalled)
    }

    @MainActor
    func testPerformInstallRejectsNonAppTargetWithoutStaging() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let nonAppDir = dir.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: nonAppDir, withIntermediateDirectories: true)
        let release = try makeTestRelease(version: "0.4.28")

        var stageCalled = false
        var swapCalled = false
        var launchCalled = false

        do {
            try await UpdateInstaller.performInstall(
                release,
                replacing: nonAppDir,
                stage: { _, _ in
                    stageCalled = true
                    return nonAppDir
                },
                swap: { _, _ in swapCalled = true },
                launch: { _ in launchCalled = true }
            )
            XCTFail("Expected non-.app target to be rejected")
        } catch is UpdateInstaller.Failure {
            // expected
        }

        XCTAssertFalse(stageCalled)
        XCTAssertFalse(swapCalled)
        XCTAssertFalse(launchCalled)
    }

    @MainActor
    func testPerformInstallRunsWillLaunchBetweenSwapAndLaunch() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (installedApp, stagedApp) = try makeInstallFixture(in: dir)
        var events: [String] = []

        try await UpdateInstaller.performInstall(
            try makeTestRelease(version: "0.4.28"),
            replacing: installedApp,
            stage: { _, _ in stagedApp },
            swap: UpdateInstaller.swap,
            launch: { _ in events.append("launch") },
            willLaunch: { events.append("willLaunch:\(self.marker(of: installedApp))") },
            launchFailed: { events.append("launchFailed") }
        )

        XCTAssertEqual(events, ["willLaunch:new", "launch"])
    }

    @MainActor
    func testPerformInstallRunsLaunchFailedOnceAfterRollback() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (installedApp, stagedApp) = try makeInstallFixture(in: dir)
        var events: [String] = []

        do {
            try await UpdateInstaller.performInstall(
                try makeTestRelease(version: "0.4.28"),
                replacing: installedApp,
                stage: { _, _ in stagedApp },
                swap: UpdateInstaller.swap,
                launch: { _ in
                    events.append("launch")
                    throw TestError.launchFailed
                },
                willLaunch: { events.append("willLaunch:\(self.marker(of: installedApp))") },
                launchFailed: { events.append("launchFailed:\(self.marker(of: installedApp))") }
            )
            XCTFail("Expected launch failure to throw")
        } catch {
            events.append("thrown")
        }

        XCTAssertEqual(events, ["willLaunch:new", "launch", "launchFailed:old", "thrown"])
    }

    @MainActor
    func testPerformInstallRunsLaunchFailedOnceWhenRollbackFails() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (installedApp, stagedApp) = try makeInstallFixture(in: dir)
        var events: [String] = []

        do {
            try await UpdateInstaller.performInstall(
                try makeTestRelease(version: "0.4.28"),
                replacing: installedApp,
                stage: { _, _ in stagedApp },
                swap: UpdateInstaller.swap,
                launch: { _ in
                    // Makes the real rollback swap fail with ENOENT.
                    try FileManager.default.removeItem(at: installedApp)
                    throw TestError.launchFailed
                },
                willLaunch: { events.append("willLaunch") },
                launchFailed: { events.append("launchFailed") }
            )
            XCTFail("Expected rollback failure to throw")
        } catch let failure as UpdateInstaller.Failure {
            events.append("thrown")
            XCTAssertTrue(failure.errorDescription?.contains(stagedApp.path) == true)
        }

        XCTAssertEqual(events, ["willLaunch", "launchFailed", "thrown"])
        XCTAssertEqual(marker(of: stagedApp), "old")
    }

    @MainActor
    func testPerformInstallSkipsHooksWhenSwapFails() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (installedApp, stagedApp) = try makeInstallFixture(in: dir)
        var events: [String] = []

        do {
            try await UpdateInstaller.performInstall(
                try makeTestRelease(version: "0.4.28"),
                replacing: installedApp,
                stage: { _, _ in stagedApp },
                swap: { _, _ in throw POSIXError(.ENOTSUP) },
                launch: { _ in events.append("launch") },
                willLaunch: { events.append("willLaunch") },
                launchFailed: { events.append("launchFailed") }
            )
            XCTFail("Expected swap failure to throw")
        } catch is POSIXError {
            // expected
        }

        XCTAssertEqual(events, [])
        XCTAssertEqual(marker(of: installedApp), "old")
    }

    func testSweepRemovesStagingFolderOnlyAfterItsInstallerDies() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = try makeStagingFolder(in: dir)

        // Closing the descriptor releases the lock, as the kernel does when a process dies.
        let lock = try XCTUnwrap(UpdateInstaller.markStaging(folder))
        UpdateInstaller.sweepAbandonedStaging(in: dir)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path), "A live install must survive")

        close(lock)
        UpdateInstaller.sweepAbandonedStaging(in: dir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testSweepKeepsStagedAppsBackupsAndUnrelatedFolders() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Staging finished, so this folder may hold the previous app from now on.
        let finished = try makeStagingFolder(in: dir)
        let finishedLock = try XCTUnwrap(UpdateInstaller.markStaging(finished))
        try UpdateInstaller.unmarkStaging(finished)
        close(finishedLock)

        // Left by a version that predates the marker.
        let unmarked = try makeStagingFolder(in: dir)

        let unrelated = dir.appendingPathComponent(".fantasma-update-notes", isDirectory: true)
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: false)
        close(try XCTUnwrap(UpdateInstaller.markStaging(unrelated)))

        UpdateInstaller.sweepAbandonedStaging(in: dir)
        for folder in [finished, unmarked, unrelated] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path), folder.lastPathComponent)
        }
    }

    func testValidateArchiveEntriesRejectsLocalNameThatDiffersFromDirectory() throws {
        let app = "Fantasma-0.4.28/Fantasma.app/Contents/"
        // Same length, so only the name comparison can catch it.
        try assertArchiveRejected([TestZipEntry(name: app + "a", localName: app + "b", content: Data("x".utf8))])
    }

    func testValidateArchiveEntriesRejectsEntriesMissingFromDirectory() throws {
        let app = "Fantasma-0.4.28/Fantasma.app/Contents/"
        let listed = TestZipEntry(name: app + "a", content: Data("x".utf8))
        let other = TestZipEntry(name: app + "b", content: Data("z".utf8))
        let hidden = TestZipEntry(name: app + "hidden", omitFromDirectory: true, content: Data("y".utf8))
        try assertArchiveRejected([hidden, listed, other])
        try assertArchiveRejected([listed, hidden, other])
        try assertArchiveRejected([listed, other, hidden])
    }

    func testValidateArchiveEntriesRejectsDuplicatePaths() throws {
        let app = "Fantasma-0.4.28/Fantasma.app/Contents/"
        for duplicate in ["Info.plist", "info.PLIST", "./Info.plist", "Info.plist/"] {
            try assertArchiveRejected([
                TestZipEntry(name: app + "Info.plist", content: Data("x".utf8)),
                TestZipEntry(name: app + duplicate, content: Data("y".utf8)),
            ])
        }
    }

    func testValidateArchiveEntriesChecksDataDescriptors() throws {
        let app = "Fantasma-0.4.28/Fantasma.app/Contents/"
        // The fixture's CRC is zero; both sizes are one byte.
        let fields = Data([0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0])
        let signature = Data([0x50, 0x4b, 0x07, 0x08])
        func entries(_ descriptor: Data) -> [TestZipEntry] {
            [
                TestZipEntry(name: app + "a", dataDescriptor: descriptor, content: Data("x".utf8), generalPurposeFlag: 0x0008),
                TestZipEntry(name: app + "b", content: Data("y".utf8)),
            ]
        }

        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let version = try XCTUnwrap(FantasmaVersion("0.4.28"))
        for descriptor in [fields, signature + fields] {
            let zip = dir.appendingPathComponent("descriptor-\(descriptor.count).zip")
            try buildZip(entries: entries(descriptor)).write(to: zip)
            XCTAssertNoThrow(try UpdateInstaller.validateArchiveEntries(at: zip, version: version))
        }

        try assertArchiveRejected(entries(Data()))
        try assertArchiveRejected(entries(Data(repeating: 0, count: 12)))
        try assertArchiveRejected(entries(Data(repeating: 0, count: 4) + fields))
        try assertArchiveRejected(entries(signature + fields + Data([0])))
    }

    private func assertArchiveRejected(
        _ entries: [TestZipEntry],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let version = try XCTUnwrap(FantasmaVersion("0.4.28"))
        let zip = dir.appendingPathComponent("bad.zip")
        try buildZip(entries: entries).write(to: zip)
        XCTAssertThrowsError(
            try UpdateInstaller.validateArchiveEntries(at: zip, version: version), file: file, line: line
        ) { error in
            XCTAssertTrue(error is UpdateInstaller.Failure, file: file, line: line)
        }
    }

    func testDittoArchivePassesValidationAndExtractsToCandidate() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let version = try XCTUnwrap(FantasmaVersion("0.4.28"))
        let release = dir.appendingPathComponent("Fantasma-0.4.28", isDirectory: true)
        try makeAppBundle(at: release.appendingPathComponent("Fantasma.app"), version: "0.4.28", marker: "new")
        let zip = dir.appendingPathComponent("release.zip")
        let output = dir.appendingPathComponent("output", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)

        // Same flags as release.yml and stage().
        try UpdateInstaller.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", release.path, zip.path], failure: "pack")
        try UpdateInstaller.validateArchiveEntries(at: zip, version: version)
        try UpdateInstaller.run("/usr/bin/ditto", ["-x", "-k", zip.path, output.path], failure: "extract")

        let candidate = UpdateInstaller.candidateURL(in: output, version: version)
        XCTAssertNoThrow(try UpdateInstaller.validateAppBundle(candidate))
        XCTAssertEqual(UpdateInstaller.bundleVersion(at: candidate), "0.4.28")
        XCTAssertEqual(marker(of: candidate), "new")
    }

    // MARK: - Staging real archives

    func testStageRejectsAWrongChecksum() async throws {
        try await assertStageFails("The download checksum doesn’t match the release.", sha256: String(repeating: "0", count: 64))
    }

    func testStageRejectsAWrongBundleVersion() async throws {
        try await assertStageFails("The downloaded app has an unexpected version.", bundleVersion: "0.4.27")
    }

    func testStageRejectsAnAdHocSignature() async throws {
        try await assertStageFails("The download isn’t signed by Fantasma’s developer.")
    }

    func testStageRejectsAFailedDownload() async throws {
        try await assertStageFails("GitHub couldn’t provide the update download.", statusCode: 404)
    }

    func testStageRejectsAnArchiveOutsideItsVersionedFolder() async throws {
        try await assertStageFails(
            "The update archive contains an unexpected path: Other/", archiveFolder: "Other"
        )
    }

    func testStageRejectsAnAppWithoutAnInfoPlist() async throws {
        try await assertStageFails("The app bundle is missing a valid Contents/Info.plist.") { app in
            try FileManager.default.removeItem(at: app.appendingPathComponent("Contents/Info.plist"))
        }
    }

    /// The archive check refuses symlinks, so the folder is swapped for one after extraction.
    func testStageRejectsALinkInPlaceOfTheExtractedFolder() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fixture = try makeStageFixture(in: dir)
        do {
            _ = try await UpdateInstaller.stage(
                fixture.release, beside: fixture.installed, download: fixture.download
            ) { executable, arguments, failure in
                try UpdateInstaller.run(executable, arguments, failure: failure)
                guard executable == "/usr/bin/ditto" else { return }
                let extracted = URL(fileURLWithPath: try XCTUnwrap(arguments.last))
                    .appendingPathComponent("Fantasma-0.4.28")
                let moved = dir.appendingPathComponent("moved")
                try FileManager.default.moveItem(at: extracted, to: moved)
                try FileManager.default.createSymbolicLink(at: extracted, withDestinationURL: moved)
            }
            XCTFail("expected stage to fail")
        } catch {
            XCTAssertEqual(
                error.localizedDescription, "The app bundle must be a directory, not a symbolic link or file."
            )
        }
        try assertNothingStaged(in: dir, installed: fixture.installed)
    }

    func testStageRejectsAnUnofficialURLWithoutDownloading() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let release = UpdateRelease(
            version: try XCTUnwrap(FantasmaVersion("0.4.28")),
            archiveURL: try XCTUnwrap(URL(string: "https://example.com/Fantasma-0.4.28-arm64.zip")),
            sha256: ""
        )
        do {
            _ = try await UpdateInstaller.stage(release, beside: dir.appendingPathComponent("Fantasma.app")) { _ in
                XCTFail("must not download")
                throw TestError.stageFailed
            }
            XCTFail("expected stage to fail")
        } catch {
            XCTAssertEqual(
                error.localizedDescription, "The update download URL isn’t an official Fantasma release archive."
            )
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [])
    }

    /// Only the developer's certificate and Apple's notary can satisfy the last three tools,
    /// so their order and their failures are checked with recorded answers. Extraction is real.
    func testStageRunsEveryVerifierInOrderAndStopsAtAFailure() async throws {
        let messages = [
            "The download isn’t signed by Fantasma’s developer.",
            "macOS couldn’t verify the download for distribution.",
            "The downloaded app couldn’t load its terminal resources.",
        ]
        for failing in [nil, 0, 1, 2] as [Int?] {
            let dir = try makeTempDirectory()
            defer { try? FileManager.default.removeItem(at: dir) }
            let fixture = try makeStageFixture(in: dir)
            var calls: [(executable: String, arguments: [String])] = []
            let answer: (String, [String], String) throws -> Void = { executable, arguments, failure in
                if executable == "/usr/bin/ditto" {
                    return try UpdateInstaller.run(executable, arguments, failure: failure)
                }
                calls.append((executable, arguments))
                if calls.count - 1 == failing { throw UpdateInstaller.Failure(failure) }
            }

            do {
                let candidate = try await UpdateInstaller.stage(
                    fixture.release, beside: fixture.installed, download: fixture.download, run: answer
                )
                XCTAssertNil(failing)
                XCTAssertEqual(calls.count, 3)
                XCTAssertEqual(calls[0].executable, "/usr/bin/codesign")
                XCTAssertTrue(calls[0].arguments.contains { $0.contains("666HGMV2LU") })
                XCTAssertEqual(calls[1].executable, UpdateInstaller.distributionVerifierCommand(for: "").executable)
                XCTAssertEqual(calls[2].executable, candidate.appendingPathComponent("Contents/MacOS/Fantasma").path)
                XCTAssertEqual(calls[2].arguments, ["+verify-bundle"])
                let staging = candidate.deletingLastPathComponent().deletingLastPathComponent()
                XCTAssertFalse(
                    FileManager.default.fileExists(atPath: staging.appendingPathComponent(".staging").path),
                    "a staged app must not look abandoned"
                )
            } catch {
                let index = try XCTUnwrap(failing, "unexpected failure: \(error)")
                XCTAssertEqual(error.localizedDescription, messages[index])
                XCTAssertEqual(calls.count, index + 1, "nothing may run after a failed check")
                try assertNothingStaged(in: dir, installed: fixture.installed)
            }
        }
    }

    /// Run by scripts/e2e-live-ipc.sh, which sets FANTASMA_E2E_LIVE=1. Downloads the release.
    func testLatestPublishedReleaseStages() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["FANTASMA_E2E_LIVE"] == "1", "needs FANTASMA_E2E_LIVE=1")
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let installed = dir.appendingPathComponent("Fantasma.app", isDirectory: true)
        try makeAppBundle(at: installed, version: "0.0.1", marker: "old")

        let token = environment["GITHUB_TOKEN"]
        let result = try await UpdateChecker.check(currentVersion: "0.0.1") { request in
            var request = request
            // Hosted runners share an address, so anonymous requests hit the rate limit.
            if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            return try await URLSession.shared.data(for: request)
        }
        guard case .available(let release) = result else { return XCTFail("no published release found") }

        let candidate = try await UpdateInstaller.stage(release, beside: installed)
        XCTAssertEqual(UpdateInstaller.bundleVersion(at: candidate), release.version.description)
        XCTAssertEqual(marker(of: installed), "old")
    }

    private struct StageFixture {
        let release: UpdateRelease
        let installed: URL
        let download: (URL) async throws -> (URL, URLResponse)
    }

    /// Packs an ad hoc signed app the way release.yml does and serves it from disk.
    private func makeStageFixture(
        in dir: URL,
        archiveFolder: String = "Fantasma-0.4.28",
        bundleVersion: String = "0.4.28",
        sha256: String? = nil,
        statusCode: Int = 200,
        modify: (URL) throws -> Void = { _ in }
    ) throws -> StageFixture {
        let installed = dir.appendingPathComponent("Fantasma.app", isDirectory: true)
        try makeAppBundle(at: installed, version: "0.4.27", marker: "old")

        let source = dir.appendingPathComponent("source", isDirectory: true)
        let folder = source.appendingPathComponent(archiveFolder, isDirectory: true)
        let app = folder.appendingPathComponent("Fantasma.app", isDirectory: true)
        try makeAppBundle(at: app, version: bundleVersion)
        let executable = app.appendingPathComponent("Contents/MacOS/Fantasma")
        try FileManager.default.createDirectory(
            at: executable.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: executable)
        try UpdateInstaller.run("/usr/bin/codesign", ["--force", "--sign", "-", app.path], failure: "sign")
        try modify(app)
        let zip = dir.appendingPathComponent("release.zip")
        try UpdateInstaller.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", folder.path, zip.path], failure: "pack")

        let base = try makeTestRelease(version: "0.4.28")
        let release = UpdateRelease(
            version: base.version,
            archiveURL: base.archiveURL,
            sha256: try sha256 ?? UpdateInstaller.sha256Hex(of: zip)
        )
        return StageFixture(release: release, installed: installed) { url in
            let response = HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil)
            return (zip, try XCTUnwrap(response))
        }
    }

    private func assertStageFails(
        _ message: String,
        archiveFolder: String = "Fantasma-0.4.28",
        bundleVersion: String = "0.4.28",
        sha256: String? = nil,
        statusCode: Int = 200,
        line: UInt = #line,
        modify: (URL) throws -> Void = { _ in }
    ) async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fixture = try makeStageFixture(
            in: dir, archiveFolder: archiveFolder, bundleVersion: bundleVersion,
            sha256: sha256, statusCode: statusCode, modify: modify
        )
        do {
            _ = try await UpdateInstaller.stage(
                fixture.release, beside: fixture.installed, download: fixture.download
            )
            XCTFail("expected stage to fail", line: line)
        } catch {
            XCTAssertEqual(error.localizedDescription, message, line: line)
        }
        try assertNothingStaged(in: dir, installed: fixture.installed, line: line)
    }

    private func assertNothingStaged(in dir: URL, installed: URL, line: UInt = #line) throws {
        let left = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(left.filter { $0.hasPrefix(".fantasma-update-") }, [], "staging folder left", line: line)
        XCTAssertEqual(marker(of: installed), "old", line: line)
        XCTAssertEqual(UpdateInstaller.bundleVersion(at: installed), "0.4.27", line: line)
    }

    private func makeInstallFixture(in dir: URL) throws -> (installed: URL, staged: URL) {
        let installed = dir.appendingPathComponent("Fantasma.app", isDirectory: true)
        try makeAppBundle(at: installed, version: "0.4.27", marker: "old")
        let staged = dir.appendingPathComponent(
            ".fantasma-update-\(UUID().uuidString)/Fantasma-0.4.28/Fantasma.app", isDirectory: true
        )
        try makeAppBundle(at: staged, version: "0.4.28", marker: "new")
        return (installed, staged)
    }

    private func makeStagingFolder(in dir: URL) throws -> URL {
        let folder = dir.appendingPathComponent(".fantasma-update-\(UUID().uuidString)", isDirectory: true)
        try makeAppBundle(at: folder.appendingPathComponent("Fantasma-0.4.28/Fantasma.app"), marker: "app")
        return folder
    }

    private func marker(of app: URL) -> String {
        (try? String(contentsOf: app.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)) ?? "missing"
    }

    private enum TestError: Error {
        case stageFailed
        case launchFailed
        case rollbackSwapFailed
    }

    private struct TestZipEntry {
        var name: String
        var nameBytes: Data? = nil
        var localName: String? = nil
        var omitFromDirectory = false
        var dataDescriptor: Data? = nil
        var content: Data = Data()
        var uncompressedSizeOverride: UInt32? = nil
        var compressedSizeOverride: UInt32? = nil
        var versionMadeBy: UInt16 = (3 << 8) | 20
        var generalPurposeFlag: UInt16 = 0
        var externalAttrs: UInt32 = UInt32(0o100644) << 16
        var extraField: Data = Data()
    }

    private func buildZip(
        entries: [TestZipEntry],
        totalEntriesOverride: UInt16? = nil,
        centralDirSizeOverride: UInt32? = nil,
        centralDirOffsetOverride: UInt32? = nil,
        gapBeforeEOCD: Int = 0
    ) -> Data {
        var archive = Data()
        var centralDirectory = Data()

        for entry in entries {
            let rawName = entry.nameBytes ?? Data(entry.name.utf8)
            let localName = entry.localName.map { Data($0.utf8) } ?? rawName
            let localHeaderOffset = UInt32(archive.count)
            let compressedSize = entry.compressedSizeOverride ?? UInt32(entry.content.count)
            let uncompressedSize = entry.uncompressedSizeOverride ?? UInt32(entry.content.count)

            appendUInt32LE(0x0403_4b50, to: &archive)
            appendUInt16LE(20, to: &archive)
            appendUInt16LE(entry.generalPurposeFlag, to: &archive)
            appendUInt16LE(0, to: &archive)
            appendUInt16LE(0, to: &archive)
            appendUInt16LE(0, to: &archive)
            appendUInt32LE(0, to: &archive)
            appendUInt32LE(UInt32(entry.content.count), to: &archive)
            appendUInt32LE(UInt32(entry.content.count), to: &archive)
            appendUInt16LE(UInt16(localName.count), to: &archive)
            appendUInt16LE(0, to: &archive)
            archive.append(localName)
            archive.append(entry.content)
            if let descriptor = entry.dataDescriptor { archive.append(descriptor) }
            if entry.omitFromDirectory { continue }

            appendUInt32LE(0x0201_4b50, to: &centralDirectory)
            appendUInt16LE(entry.versionMadeBy, to: &centralDirectory)
            appendUInt16LE(20, to: &centralDirectory)
            appendUInt16LE(entry.generalPurposeFlag, to: &centralDirectory)
            appendUInt16LE(0, to: &centralDirectory)
            appendUInt16LE(0, to: &centralDirectory)
            appendUInt16LE(0, to: &centralDirectory)
            appendUInt32LE(0, to: &centralDirectory)
            appendUInt32LE(compressedSize, to: &centralDirectory)
            appendUInt32LE(uncompressedSize, to: &centralDirectory)
            appendUInt16LE(UInt16(rawName.count), to: &centralDirectory)
            appendUInt16LE(UInt16(entry.extraField.count), to: &centralDirectory)
            appendUInt16LE(0, to: &centralDirectory)
            appendUInt16LE(0, to: &centralDirectory)
            appendUInt16LE(0, to: &centralDirectory)
            appendUInt32LE(entry.externalAttrs, to: &centralDirectory)
            appendUInt32LE(localHeaderOffset, to: &centralDirectory)
            centralDirectory.append(rawName)
            centralDirectory.append(entry.extraField)
        }

        let cdOffset = UInt32(archive.count)
        archive.append(centralDirectory)
        if gapBeforeEOCD > 0 {
            archive.append(Data(repeating: 0, count: gapBeforeEOCD))
        }

        let entryCount = totalEntriesOverride ?? UInt16(entries.filter { !$0.omitFromDirectory }.count)
        appendUInt32LE(0x0605_4b50, to: &archive)
        appendUInt16LE(0, to: &archive)
        appendUInt16LE(0, to: &archive)
        appendUInt16LE(entryCount, to: &archive)
        appendUInt16LE(entryCount, to: &archive)
        appendUInt32LE(centralDirSizeOverride ?? UInt32(centralDirectory.count), to: &archive)
        appendUInt32LE(centralDirOffsetOverride ?? cdOffset, to: &archive)
        appendUInt16LE(0, to: &archive)

        return archive
    }

    private func makeExtraField(headerID: UInt16, payload: Data = Data()) -> Data {
        var field = Data()
        appendUInt16LE(headerID, to: &field)
        appendUInt16LE(UInt16(payload.count), to: &field)
        field.append(payload)
        return field
    }

    private func appendUInt16LE(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }

    private func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }

    private func makeAppBundle(at appURL: URL, version: String = "0.4.27", marker: String? = nil) throws {
        let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contentsURL, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleExecutable": "Fantasma",
            "CFBundleIdentifier": "com.andrewbierman.fantasma",
            "CFBundleShortVersionString": version,
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: contentsURL.appendingPathComponent("Info.plist"))
        if let marker {
            try Data(marker.utf8).write(to: contentsURL.appendingPathComponent("marker.txt"))
        }
    }

    private func makeTestRelease(version: String) throws -> UpdateRelease {
        let parsedVersion = try XCTUnwrap(FantasmaVersion(version))
        let url = try XCTUnwrap(
            URL(string: "https://github.com/andrew-bierman/fantasma/releases/download/v\(parsedVersion)/Fantasma-\(parsedVersion)-arm64.zip")
        )
        return UpdateRelease(version: parsedVersion, archiveURL: url, sha256: String(repeating: "a", count: 64))
    }

    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fantasma-installer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
