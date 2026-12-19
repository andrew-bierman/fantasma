import XCTest
@testable import Fantasma

final class LastWorkingDirectoryTests: XCTestCase {
    /// Distinct identities without a real surface object. The sentinel
    /// objects are retained for the whole test: an unreferenced NSObject
    /// is freed immediately under ARC and the next allocation can land on
    /// the same address, which would alias two ObjectIdentifiers together.
    private var identityKeepers: [NSObject] = []
    private func freshID() -> ObjectIdentifier {
        let keeper = NSObject()
        identityKeepers.append(keeper)
        return ObjectIdentifier(keeper)
    }

    func testUnknownSurfaceSpawnsAtFallback() {
        let tracker = LastWorkingDirectory(fallback: "/Users/x")
        XCTAssertEqual(tracker.spawnDirectory(), "/Users/x")
        XCTAssertNil(tracker.current)
    }

    private var scratch: [String] = []

    override func tearDownWithError() throws {
        for path in scratch {
            try? FileManager.default.removeItem(atPath: path)
        }
        scratch.removeAll()
    }

    /// Creates a real temporary directory; `spawnDirectory` validates
    /// existence, so spawn-path assertions need live paths.
    private func makeDirectory(_ tag: String) throws -> String {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fantasma-lwd-\(tag)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        scratch.append(url.path)
        return url.path
    }

    func testActivateThenRecordFeedsSpawnDirectory() throws {
        var tracker = LastWorkingDirectory(fallback: "/Users/x")
        let surface = freshID()
        tracker.activate(surface)
        let directory = try makeDirectory("build")
        tracker.record(surface, directory: directory)
        XCTAssertEqual(tracker.current, directory)
        XCTAssertEqual(tracker.spawnDirectory(), directory)
    }

    func testRecordBeforeActivateStillSurfacesLater() {
        var tracker = LastWorkingDirectory(fallback: "/Users/x")
        let surface = freshID()
        tracker.record(surface, directory: "/tmp/build")
        XCTAssertNil(tracker.current)
        tracker.activate(surface)
        XCTAssertEqual(tracker.current, "/tmp/build")
    }

    func testMostRecentlyActiveSurfaceWins() throws {
        var tracker = LastWorkingDirectory(fallback: "/Users/x")
        let float = freshID()
        let normal = freshID()
        let floatPath = try makeDirectory("float")
        let normalPath = try makeDirectory("normal")
        tracker.record(float, directory: floatPath)
        tracker.record(normal, directory: normalPath)
        tracker.activate(float)
        XCTAssertEqual(tracker.spawnDirectory(), floatPath)
        tracker.activate(normal)
        XCTAssertEqual(tracker.spawnDirectory(), normalPath)
    }

    func testLatestReportReplacesPrevious() {
        var tracker = LastWorkingDirectory(fallback: "/Users/x")
        let surface = freshID()
        tracker.activate(surface)
        tracker.record(surface, directory: "/tmp/one")
        tracker.record(surface, directory: "/tmp/two")
        XCTAssertEqual(tracker.current, "/tmp/two")
    }

    func testNonPathReportsAreRejected() {
        var tracker = LastWorkingDirectory(fallback: "/Users/x")
        let surface = freshID()
        tracker.activate(surface)
        // file:// URL, empty string, and bare "/" (the root is never a
        // useful cwd and would mask a parse failure).
        tracker.record(surface, directory: "file://Mac.local/Users/x")
        tracker.record(surface, directory: "")
        tracker.record(surface, directory: "/")
        XCTAssertNil(tracker.current)
        XCTAssertEqual(tracker.spawnDirectory(), "/Users/x")
    }

    func testRemoveDropsSurfaceAndPreservesLastKnownForSpawn() throws {
        var tracker = LastWorkingDirectory(fallback: "/Users/x")
        let surface = freshID()
        let directory = try makeDirectory("removed")
        tracker.record(surface, directory: directory)
        tracker.activate(surface)
        tracker.remove(surface)
        XCTAssertNil(tracker.current)
        XCTAssertEqual(tracker.spawnDirectory(), directory)
    }

    func testRemovedSurfacePreservedDirectoryFallsBackWhenDeleted() throws {
        let doomed = FileManager.default.temporaryDirectory
            .appendingPathComponent("fantasma-lwd-removed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: doomed, withIntermediateDirectories: true)
        var tracker = LastWorkingDirectory(fallback: "/Users/x")
        let surface = freshID()
        tracker.activate(surface)
        tracker.record(surface, directory: doomed.path)
        tracker.remove(surface)
        XCTAssertNil(tracker.current)
        XCTAssertEqual(tracker.spawnDirectory(), doomed.path)
        try FileManager.default.removeItem(at: doomed)
        XCTAssertEqual(tracker.spawnDirectory(), "/Users/x")
    }

    func testNewActiveSurfaceReplacesPreservedDirectoryOnceItReports() throws {
        var tracker = LastWorkingDirectory(fallback: "/Users/x")
        let first = freshID()
        let second = freshID()
        let dir1 = try makeDirectory("first")
        let dir2 = try makeDirectory("second")

        tracker.activate(first)
        tracker.record(first, directory: dir1)
        tracker.remove(first)
        XCTAssertEqual(tracker.spawnDirectory(), dir1)

        // New surface activated before its first OSC 7 report still inherits dir1.
        tracker.activate(second)
        XCTAssertEqual(tracker.spawnDirectory(), dir1)

        // Once the new surface reports dir2 and tears down, dir2 becomes lastKnown.
        tracker.record(second, directory: dir2)
        tracker.remove(second)
        XCTAssertEqual(tracker.spawnDirectory(), dir2)
    }

    func testRemoveKeepsOtherSurfaceActive() {
        var tracker = LastWorkingDirectory(fallback: "/Users/x")
        let a = freshID()
        let b = freshID()
        tracker.record(a, directory: "/tmp/a")
        tracker.record(b, directory: "/tmp/b")
        tracker.activate(b)
        tracker.remove(a)
        XCTAssertEqual(tracker.current, "/tmp/b")
    }

    func testDeletedDirectoryFallsBack() throws {
        let doomed = FileManager.default.temporaryDirectory
            .appendingPathComponent("fantasma-lwd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: doomed, withIntermediateDirectories: true)
        var tracker = LastWorkingDirectory(fallback: "/Users/x")
        let surface = freshID()
        tracker.record(surface, directory: doomed.path)
        tracker.activate(surface)
        XCTAssertEqual(tracker.spawnDirectory(), doomed.path)
        try FileManager.default.removeItem(at: doomed)
        XCTAssertEqual(tracker.spawnDirectory(), "/Users/x")
    }

    func testFileAtPathIsRejectedForSpawn() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("fantasma-lwd-file-\(UUID().uuidString)")
        try Data().write(to: file)
        var tracker = LastWorkingDirectory(fallback: "/Users/x")
        let surface = freshID()
        tracker.record(surface, directory: file.path)
        tracker.activate(surface)
        XCTAssertEqual(tracker.spawnDirectory(), "/Users/x")
        try FileManager.default.removeItem(at: file)
    }

    func testRootEquivalentPathsAndEmbeddedNULAreRejected() throws {
        var tracker = LastWorkingDirectory(fallback: "/Users/x")
        let surface = freshID()
        tracker.activate(surface)

        let invalidPaths = ["//", "///", "/.", "/..", "/./.", "/a/..", "/tmp/a\0b"]
        for invalid in invalidPaths {
            tracker.record(surface, directory: invalid)
            XCTAssertNil(tracker.current, "Expected '\(invalid)' to be rejected")
            XCTAssertEqual(tracker.spawnDirectory(), "/Users/x")
        }

        // Invalid reports must not clobber a previously recorded valid directory.
        let validDir = try makeDirectory("valid")
        tracker.record(surface, directory: validDir)
        for invalid in invalidPaths {
            tracker.record(surface, directory: invalid)
        }
        XCTAssertEqual(tracker.current, validDir)
        XCTAssertEqual(tracker.spawnDirectory(), validDir)
    }

    func testUnsearchableDirectoriesFallBack() throws {
        var tracker = LastWorkingDirectory(fallback: "/Users/x")
        let surface = freshID()
        tracker.activate(surface)

        for (tag, mode) in [("mode000", 0o000), ("mode600", 0o600)] {
            let dir = try makeDirectory(tag)
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: dir)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir) }

            tracker.record(surface, directory: dir)
            XCTAssertEqual(
                tracker.spawnDirectory(),
                "/Users/x",
                "Expected non-searchable directory (\(tag)) to fall back"
            )
        }
    }

    func testSymlinkHandlingForSpawnDirectory() throws {
        let root = try makeDirectory("symlinks")
        let targetDir = try makeDirectory("symlink-target-dir")
        let targetFile = (root as NSString).appendingPathComponent("target-file")
        try Data().write(to: URL(fileURLWithPath: targetFile))

        let linkToDir = (root as NSString).appendingPathComponent("link-dir")
        let brokenLink = (root as NSString).appendingPathComponent("broken-link")
        let linkToFile = (root as NSString).appendingPathComponent("link-file")

        try FileManager.default.createSymbolicLink(atPath: linkToDir, withDestinationPath: targetDir)
        try FileManager.default.createSymbolicLink(
            atPath: brokenLink,
            withDestinationPath: (root as NSString).appendingPathComponent("missing-target")
        )
        try FileManager.default.createSymbolicLink(atPath: linkToFile, withDestinationPath: targetFile)

        var tracker = LastWorkingDirectory(fallback: "/Users/x")
        let surface = freshID()
        tracker.activate(surface)

        tracker.record(surface, directory: linkToDir)
        XCTAssertEqual(tracker.spawnDirectory(), linkToDir)

        tracker.record(surface, directory: brokenLink)
        XCTAssertEqual(tracker.spawnDirectory(), "/Users/x")

        tracker.record(surface, directory: linkToFile)
        XCTAssertEqual(tracker.spawnDirectory(), "/Users/x")
    }

    func testRemoveOnInactiveSurfacePreservesLastKnown() throws {
        var tracker = LastWorkingDirectory(fallback: "/Users/x")
        let activeSurface = freshID()
        let inactiveSurface = freshID()
        let activeDir = try makeDirectory("active-preserved")
        let inactiveDir = try makeDirectory("inactive-ignored")

        tracker.activate(activeSurface)
        tracker.record(activeSurface, directory: activeDir)
        tracker.remove(activeSurface)
        XCTAssertNil(tracker.current)
        XCTAssertEqual(tracker.spawnDirectory(), activeDir)

        // Removing an inactive surface with its own recorded directory must not overwrite lastKnown.
        tracker.record(inactiveSurface, directory: inactiveDir)
        tracker.remove(inactiveSurface)
        XCTAssertNil(tracker.current)
        XCTAssertEqual(tracker.spawnDirectory(), activeDir)
    }
}
