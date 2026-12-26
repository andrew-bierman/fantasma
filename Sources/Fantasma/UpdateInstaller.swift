import AppKit
import CryptoKit
import Darwin
import Dispatch
import Foundation

enum UpdateInstaller {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    /// `willLaunch` runs after the swap, immediately before the new instance starts, so the
    /// caller can release its IPC socket and hotkey. `launchFailed` runs once if the launch
    /// fails, after the rollback attempt, so the caller can take them back.
    @MainActor
    static func install(
        _ release: UpdateRelease,
        replacing app: URL,
        willLaunch: @escaping @MainActor () -> Void = {},
        launchFailed: @escaping @MainActor () -> Void = {}
    ) async throws {
        try await performInstall(
            release,
            replacing: app,
            stage: { release, app in
                try await Task.detached(priority: .userInitiated) {
                    try await UpdateInstaller.stage(release, beside: app)
                }.value
            },
            swap: UpdateInstaller.swap,
            launch: { app in
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.createsNewApplicationInstance = true
                let launched = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
                guard launched.processIdentifier != getpid(), !launched.isTerminated else {
                    throw Failure("Fantasma couldn’t start a new instance.")
                }
            },
            willLaunch: willLaunch,
            launchFailed: launchFailed
        )
    }

    @MainActor
    static func performInstall(
        _ release: UpdateRelease,
        replacing app: URL,
        stage: @MainActor (UpdateRelease, URL) async throws -> URL,
        swap: (URL, URL) throws -> Void,
        launch: @MainActor (URL) async throws -> Void,
        willLaunch: @MainActor () -> Void = {},
        launchFailed: @MainActor () -> Void = {}
    ) async throws {
        try validateAppBundle(app)
        let staged = try await stage(release, app)
        let folder = staged.deletingLastPathComponent().deletingLastPathComponent()
        var retainBackup = false
        defer {
            if !retainBackup { try? FileManager.default.removeItem(at: folder) }
        }

        try validateAppBundle(app)
        try validateAppBundle(staged)
        try swap(app, staged)
        willLaunch()
        do {
            try await launch(app)
        } catch {
            do {
                try swap(app, staged)
            } catch {
                retainBackup = true
            }
            launchFailed()
            if retainBackup {
                throw Failure("The previous app is backed up at \(staged.path). Fantasma couldn’t restore it automatically.")
            }
            throw Failure("The updated app couldn’t open. Your previous version is still installed.")
        }
    }

    /// Downloads `release` next to `app` and returns the verified bundle, ready to swap in.
    /// The staging folder is removed when any check fails.
    static func stage(
        _ release: UpdateRelease,
        beside app: URL,
        download fetch: (URL) async throws -> (URL, URLResponse) = UpdateInstaller.downloadArchive,
        run: (_ executable: String, _ arguments: [String], _ failure: String) throws -> Void = {
            try UpdateInstaller.run($0, $1, failure: $2)
        }
    ) async throws -> URL {
        try validateArchiveURL(release.archiveURL, version: release.version)
        let parent = app.deletingLastPathComponent()
        sweepAbandonedStaging(in: parent)
        let folder = parent.appendingPathComponent("\(stagingPrefix)\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let marker = markStaging(folder)
        defer { if let marker { Darwin.close(marker) } }
        do {
            let (download, response) = try await fetch(release.archiveURL)
            defer { try? FileManager.default.removeItem(at: download) }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw Failure("GitHub couldn’t provide the update download.")
            }
            guard try sha256Hex(of: download) == release.sha256 else {
                throw Failure("The download checksum doesn’t match the release.")
            }
            try validateArchiveEntries(at: download, version: release.version)
            try run("/usr/bin/ditto", ["-x", "-k", download.path, folder.path], "The update ZIP couldn’t be opened.")

            let candidate = candidateURL(in: folder, version: release.version)
            try validateBundleDirectory(candidate.deletingLastPathComponent())
            try validateAppBundle(candidate)
            guard bundleVersion(at: candidate) == release.version.description else {
                throw Failure("The downloaded app has an unexpected version.")
            }
            let requirement = #"=anchor apple generic and identifier "com.andrewbierman.fantasma" and certificate leaf[subject.OU] = "666HGMV2LU" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"#
            try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R", requirement, candidate.path],
                    "The download isn’t signed by Fantasma’s developer.")
            let verifier = distributionVerifierCommand(for: candidate.path)
            try run(verifier.executable, verifier.arguments,
                    "macOS couldn’t verify the download for distribution.")
            try run(candidate.appendingPathComponent("Contents/MacOS/Fantasma").path, ["+verify-bundle"],
                    "The downloaded app couldn’t load its terminal resources.")
            try unmarkStaging(folder)
            return candidate
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    static func downloadArchive(from url: URL) async throws -> (URL, URLResponse) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 300
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        return try await session.download(from: url)
    }

    private static let stagingPrefix = ".fantasma-update-"
    private static let stagingMarkerName = ".staging"

    /// Marks `folder` as holding only a download in progress. The returned descriptor owns an
    /// exclusive lock on the marker, which the kernel drops if this process dies. Returns nil
    /// if the marker can't be created or locked; the folder is then never swept.
    static func markStaging(_ folder: URL) -> Int32? {
        // Lock under another name first so a sweep never sees an unlocked marker.
        let pending = folder.appendingPathComponent("\(stagingMarkerName)-pending").path
        let descriptor = Darwin.open(
            pending,
            O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC | O_EXLOCK | O_NONBLOCK,
            0o600
        )
        guard descriptor >= 0 else { return nil }
        guard rename(pending, folder.appendingPathComponent(stagingMarkerName).path) == 0 else {
            Darwin.close(descriptor)
            return nil
        }
        return descriptor
    }

    /// Must succeed before the swap: from then on the folder can hold the previous app, which
    /// a sweep must never delete.
    static func unmarkStaging(_ folder: URL) throws {
        guard unlink(folder.appendingPathComponent(stagingMarkerName).path) == 0 || errno == ENOENT else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    /// Deletes staging folders whose installer died before the swap. Folders without a marker
    /// (possible backups) and folders whose marker is locked (live installs) are left alone.
    static func sweepAbandonedStaging(in parent: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
        for name in names where name.hasPrefix(stagingPrefix) {
            guard UUID(uuidString: String(name.dropFirst(stagingPrefix.count))) != nil else { continue }
            let folder = parent.appendingPathComponent(name, isDirectory: true)
            guard (try? validateBundleDirectory(folder)) != nil else { continue }
            let descriptor = Darwin.open(
                folder.appendingPathComponent(stagingMarkerName).path,
                O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_EXLOCK | O_NONBLOCK
            )
            guard descriptor >= 0 else { continue }
            defer { Darwin.close(descriptor) }
            // The installer may have unlinked the marker between our open and lock.
            var info = Darwin.stat()
            guard Darwin.fstat(descriptor, &info) == 0, info.st_nlink > 0 else { continue }
            try? FileManager.default.removeItem(at: folder)
        }
    }

    static func distributionVerifierCommand(
        for candidatePath: String,
        fileExists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> (executable: String, arguments: [String]) {
        if fileExists("/usr/bin/syspolicy_check") {
            return ("/usr/bin/syspolicy_check", ["distribution", candidatePath])
        }
        return ("/usr/sbin/spctl", ["--assess", "--type", "execute", candidatePath])
    }

    static func validateBundleDirectory(_ url: URL) throws {
        guard url.isFileURL else {
            throw Failure("The app bundle isn’t a valid local directory.")
        }
        let target = URL(fileURLWithPath: url.path, isDirectory: false)
        let values = try target.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isSymbolicLink == false, values.isDirectory == true else {
            throw Failure("The app bundle must be a directory, not a symbolic link or file.")
        }
    }

    static func validateAppBundle(_ url: URL) throws {
        try validateBundleDirectory(url)
        let bundleURL = URL(fileURLWithPath: url.path, isDirectory: false)
        guard bundleURL.pathExtension == "app" else {
            throw Failure("The update target must be an .app bundle.")
        }
        let contentsURL = bundleURL.appendingPathComponent("Contents", isDirectory: false)
        let contentsValues = try? contentsURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard contentsValues?.isSymbolicLink == false, contentsValues?.isDirectory == true else {
            throw Failure("The app bundle is missing a valid Contents directory.")
        }
        let infoPlistURL = contentsURL.appendingPathComponent("Info.plist", isDirectory: false)
        let infoPlistValues = try? infoPlistURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard infoPlistValues?.isSymbolicLink == false, infoPlistValues?.isRegularFile == true else {
            throw Failure("The app bundle is missing a valid Contents/Info.plist.")
        }
    }

    static func validateArchiveURL(_ url: URL, version: FantasmaVersion) throws {
        let expectedPath = "/andrew-bierman/fantasma/releases/download/v\(version)/Fantasma-\(version)-arm64.zip"
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
              components.scheme == "https",
              components.host?.lowercased() == "github.com",
              components.port == nil,
              components.user == nil,
              components.password == nil,
              components.percentEncodedPath == expectedPath,
              components.query == nil,
              components.fragment == nil else {
            throw Failure("The update download URL isn’t an official Fantasma release archive.")
        }
    }

    static func validateArchiveEntries(
        at zipURL: URL,
        version: FantasmaVersion,
        maxUncompressedBytes: UInt64 = 512 * 1024 * 1024
    ) throws {
        let maxEntries = 10_000
        let maxCentralDirectoryBytes: UInt64 = 64 * 1024 * 1024
        let minEOCDSize = 22
        let maxEOCDWindow = minEOCDSize + Int(UInt16.max)
        let eocdSignature: UInt32 = 0x0605_4b50
        let centralDirectorySignature: UInt32 = 0x0201_4b50

        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: zipURL)
        } catch {
            throw Failure("The update archive couldn’t be read.")
        }
        defer { try? handle.close() }

        let fileSize = try handle.seekToEnd()
        guard fileSize >= UInt64(minEOCDSize) else {
            throw Failure("The update archive is truncated or invalid.")
        }

        let tailLength = Int(min(fileSize, UInt64(maxEOCDWindow)))
        let tailStart = fileSize - UInt64(tailLength)
        let tail = try readExact(from: handle, offset: tailStart, count: tailLength)

        var eocdOffsetInTail: Int?
        for candidate in stride(from: tail.count - minEOCDSize, through: 0, by: -1) {
            if readUInt32LE(tail, at: candidate) == eocdSignature {
                let commentLength = Int(readUInt16LE(tail, at: candidate + 20))
                if candidate + minEOCDSize + commentLength == tail.count {
                    eocdOffsetInTail = candidate
                    break
                }
            }
        }
        guard let eocdIndex = eocdOffsetInTail else {
            throw Failure("The update archive isn’t a valid ZIP file.")
        }

        let eocdFileOffset = tailStart + UInt64(eocdIndex)
        let diskNumber = readUInt16LE(tail, at: eocdIndex + 4)
        let centralDirDisk = readUInt16LE(tail, at: eocdIndex + 6)
        let entriesOnDisk = readUInt16LE(tail, at: eocdIndex + 8)
        let totalEntries = readUInt16LE(tail, at: eocdIndex + 10)
        let centralDirSize = readUInt32LE(tail, at: eocdIndex + 12)
        let centralDirOffset = readUInt32LE(tail, at: eocdIndex + 16)

        guard diskNumber != 0xFFFF,
              centralDirDisk != 0xFFFF,
              entriesOnDisk != 0xFFFF,
              totalEntries != 0xFFFF,
              centralDirSize != 0xFFFF_FFFF,
              centralDirOffset != 0xFFFF_FFFF else {
            throw Failure("ZIP64 update archives aren’t supported.")
        }
        guard diskNumber == 0, centralDirDisk == 0, entriesOnDisk == totalEntries else {
            throw Failure("Multi-disk update archives aren’t supported.")
        }
        guard totalEntries > 0, Int(totalEntries) <= maxEntries else {
            throw Failure("The update archive contains an unexpected number of entries.")
        }

        let cdOffset = UInt64(centralDirOffset)
        let cdSize = UInt64(centralDirSize)
        let (cdEnd, cdOverflow) = cdOffset.addingReportingOverflow(cdSize)
        guard !cdOverflow, cdSize > 0, cdSize <= maxCentralDirectoryBytes, cdEnd == eocdFileOffset else {
            throw Failure("The update archive directory is corrupted.")
        }

        let cdData = try readExact(from: handle, offset: cdOffset, count: Int(cdSize))
        let expectedPrefix = "Fantasma-\(version)/"
        let macOSMetadataPrefix = "__MACOSX/\(expectedPrefix)"
        var totalUncompressed: UInt64 = 0
        var cursor = 0
        var entries: [ArchiveEntry] = []
        var seenPaths = Set<String>()

        for _ in 0..<Int(totalEntries) {
            guard cursor + 46 <= cdData.count else {
                throw Failure("The update archive directory is truncated.")
            }
            guard readUInt32LE(cdData, at: cursor) == centralDirectorySignature else {
                throw Failure("The update archive contains an invalid entry header.")
            }

            let versionMadeBy = readUInt16LE(cdData, at: cursor + 4)
            let generalPurposeFlag = readUInt16LE(cdData, at: cursor + 8)
            let method = readUInt16LE(cdData, at: cursor + 10)
            let crc = readUInt32LE(cdData, at: cursor + 16)
            let compressedSize = readUInt32LE(cdData, at: cursor + 20)
            let uncompressedSize = readUInt32LE(cdData, at: cursor + 24)
            let fileNameLength = Int(readUInt16LE(cdData, at: cursor + 28))
            let extraFieldLength = Int(readUInt16LE(cdData, at: cursor + 30))
            let commentLength = Int(readUInt16LE(cdData, at: cursor + 32))
            let diskNumberStart = readUInt16LE(cdData, at: cursor + 34)
            let externalAttrs = readUInt32LE(cdData, at: cursor + 38)
            let localHeaderOffset = readUInt32LE(cdData, at: cursor + 42)

            guard compressedSize != 0xFFFF_FFFF,
                  uncompressedSize != 0xFFFF_FFFF,
                  localHeaderOffset != 0xFFFF_FFFF,
                  diskNumberStart != 0xFFFF else {
                throw Failure("ZIP64 update archive entries aren’t supported.")
            }
            guard diskNumberStart == 0 else {
                throw Failure("Multi-disk update archives aren’t supported.")
            }
            guard (generalPurposeFlag & 0x0001) == 0 else {
                throw Failure("Encrypted update archives aren’t supported.")
            }
            let (localHeaderEnd, localOverflow) = UInt64(localHeaderOffset).addingReportingOverflow(30)
            guard !localOverflow, localHeaderEnd <= cdOffset else {
                throw Failure("The update archive entry offset is invalid.")
            }

            let nameStart = cursor + 46
            let nameEnd = nameStart + fileNameLength
            let extraStart = nameEnd
            let extraEnd = extraStart + extraFieldLength
            let entryEnd = extraEnd + commentLength
            guard entryEnd <= cdData.count else {
                throw Failure("The update archive entry metadata is truncated.")
            }

            try validateExtraFields(in: cdData, from: extraStart, to: extraEnd)

            let nameSlice = cdData[(cdData.startIndex + nameStart)..<(cdData.startIndex + nameEnd)]
            guard !nameSlice.isEmpty,
                  !nameSlice.contains(0),
                  let name = String(bytes: nameSlice, encoding: .utf8),
                  !name.isEmpty else {
                throw Failure("The update archive contains an invalid entry name.")
            }

            let components = name.split(separator: "/", omittingEmptySubsequences: false)
            let hasAllowedPrefix = name == expectedPrefix
                || name.hasPrefix(expectedPrefix)
                || name == "__MACOSX/"
                || name == macOSMetadataPrefix
                || name.hasPrefix(macOSMetadataPrefix)
            guard !name.contains("\\"),
                  !name.hasPrefix("/"),
                  !components.contains(".."),
                  hasAllowedPrefix else {
                throw Failure("The update archive contains an unexpected path: \(name)")
            }

            // The app volume is usually case-insensitive, so names differing only by case collide.
            let path = components.filter { !$0.isEmpty && $0 != "." }.joined(separator: "/").lowercased()
            guard seenPaths.insert(path).inserted else {
                throw Failure("The update archive contains a duplicate path: \(name)")
            }

            let hostOS = versionMadeBy >> 8
            if hostOS == 3 || hostOS == 19 {
                let fileType = (externalAttrs >> 16) & 0o170000
                guard fileType == 0 || fileType == 0o100000 || fileType == 0o040000 else {
                    throw Failure("The update archive contains an unsupported special file.")
                }
            }

            let (nextTotal, sizeOverflow) = totalUncompressed.addingReportingOverflow(UInt64(uncompressedSize))
            guard !sizeOverflow, nextTotal <= maxUncompressedBytes else {
                throw Failure("The update archive exceeds the maximum allowed size.")
            }
            totalUncompressed = nextTotal

            entries.append(ArchiveEntry(
                name: Data(nameSlice),
                flags: generalPurposeFlag,
                method: method,
                crc: crc,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                localHeaderOffset: UInt64(localHeaderOffset)
            ))
            cursor = entryEnd
        }

        guard cursor == cdData.count else {
            throw Failure("The update archive directory has unexpected trailing data.")
        }
        try validateLocalEntries(entries, in: handle, centralDirectoryOffset: cdOffset)
    }

    private struct ArchiveEntry {
        let name: Data
        let flags: UInt16
        let method: UInt16
        let crc: UInt32
        let compressedSize: UInt32
        let uncompressedSize: UInt32
        let localHeaderOffset: UInt64
    }

    /// `ditto` extracts by local header, including entries the central directory doesn't list,
    /// so local entries must match the directory and account for every byte before it.
    private static func validateLocalEntries(
        _ entries: [ArchiveEntry],
        in handle: FileHandle,
        centralDirectoryOffset: UInt64
    ) throws {
        let mismatch = Failure("The update archive contents don’t match its directory.")
        let sorted = entries.sorted { $0.localHeaderOffset < $1.localHeaderOffset }
        guard sorted.first?.localHeaderOffset == 0 else { throw mismatch }

        for (index, entry) in sorted.enumerated() {
            let next = index + 1 < sorted.count ? sorted[index + 1].localHeaderOffset : centralDirectoryOffset
            let headerEnd = entry.localHeaderOffset + 30
            guard headerEnd <= next else { throw mismatch }
            let header = try readExact(from: handle, offset: entry.localHeaderOffset, count: 30)
            let nameLength = Int(readUInt16LE(header, at: 26))
            let extraLength = Int(readUInt16LE(header, at: 28))
            // Every term is at most 32 bits wide, so these UInt64 sums can't overflow.
            let dataStart = headerEnd + UInt64(nameLength) + UInt64(extraLength)
            let dataEnd = dataStart + UInt64(entry.compressedSize)
            guard readUInt32LE(header, at: 0) == 0x0403_4b50,
                  readUInt16LE(header, at: 6) == entry.flags,
                  readUInt16LE(header, at: 8) == entry.method,
                  nameLength == entry.name.count,
                  dataEnd <= next else { throw mismatch }

            let metadata = try readExact(from: handle, offset: headerEnd, count: nameLength + extraLength)
            guard metadata.prefix(nameLength) == entry.name else { throw mismatch }
            try validateExtraFields(in: metadata, from: nameLength, to: metadata.count)

            let localCompressed = readUInt32LE(header, at: 18)
            let localUncompressed = readUInt32LE(header, at: 22)
            let sizesMatch = localCompressed == entry.compressedSize && localUncompressed == entry.uncompressedSize
            guard entry.flags & 0x0008 != 0 else {
                guard sizesMatch, dataEnd == next else { throw mismatch }
                continue
            }

            // Bit 3: a data descriptor, with or without its signature, follows the data.
            let descriptorLength = next - dataEnd
            guard sizesMatch || (localCompressed == 0 && localUncompressed == 0),
                  descriptorLength == 12 || descriptorLength == 16 else { throw mismatch }
            let descriptor = try readExact(from: handle, offset: dataEnd, count: Int(descriptorLength))
            let fields = descriptor.count - 12
            guard fields == 0 || readUInt32LE(descriptor, at: 0) == 0x0807_4b50,
                  readUInt32LE(descriptor, at: fields) == entry.crc,
                  readUInt32LE(descriptor, at: fields + 4) == entry.compressedSize,
                  readUInt32LE(descriptor, at: fields + 8) == entry.uncompressedSize else { throw mismatch }
        }
    }

    private static func validateExtraFields(in data: Data, from start: Int, to end: Int) throws {
        var cursor = start
        while cursor < end {
            guard cursor + 4 <= end else {
                throw Failure("The update archive entry extra field is truncated.")
            }
            let headerID = readUInt16LE(data, at: cursor)
            let next = cursor + 4 + Int(readUInt16LE(data, at: cursor + 2))
            guard next <= end else {
                throw Failure("The update archive entry extra field is malformed.")
            }
            if headerID == 0x0001 || headerID == 0x7075 || headerID == 0x756e {
                throw Failure("The update archive contains an unsupported extra field.")
            }
            cursor = next
        }
    }

    private static func readExact(from handle: FileHandle, offset: UInt64, count: Int) throws -> Data {
        try handle.seek(toOffset: offset)
        var result = Data()
        result.reserveCapacity(count)
        while result.count < count {
            guard let chunk = try handle.read(upToCount: count - result.count), !chunk.isEmpty else {
                throw Failure("The update archive is truncated or corrupted.")
            }
            result.append(chunk)
        }
        return result
    }

    private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        let base = data.startIndex + offset
        return UInt16(data[base]) | (UInt16(data[base + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        return UInt32(data[base])
            | (UInt32(data[base + 1]) << 8)
            | (UInt32(data[base + 2]) << 16)
            | (UInt32(data[base + 3]) << 24)
    }

    static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let readChunk = try autoreleasepool { () -> Bool in
                guard let chunk = try handle.read(upToCount: 65_536), !chunk.isEmpty else {
                    return false
                }
                hasher.update(data: chunk)
                return true
            }
            if !readChunk { break }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func candidateURL(in folder: URL, version: FantasmaVersion) -> URL {
        folder.appendingPathComponent("Fantasma-\(version)/Fantasma.app")
    }

    static func bundleVersion(at appURL: URL) -> String? {
        Bundle(url: appURL)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    static func swap(_ installed: URL, _ staged: URL) throws {
        guard renamex_np(installed.path, staged.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    static func run(
        _ executable: String,
        _ arguments: [String],
        timeout: TimeInterval = 60,
        failure: String
    ) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { @Sendable _ in
            exited.signal()
        }

        try process.run()

        let deadline: DispatchTime = .now() + max(0, timeout)
        if exited.wait(timeout: deadline) == .timedOut {
            process.terminate()
            if exited.wait(timeout: .now() + 0.5) == .timedOut {
                let pid = process.processIdentifier
                if process.isRunning, pid > 0 {
                    _ = kill(pid, SIGKILL)
                    _ = exited.wait(timeout: .now() + 0.5)
                }
            }
            throw Failure(failure)
        }

        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            throw Failure(failure)
        }
    }
}
