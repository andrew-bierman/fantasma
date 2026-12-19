import AppKit
import CryptoKit
import Darwin

enum UpdateInstaller {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    @MainActor
    static func install(_ release: UpdateRelease, replacing app: URL) async throws {
        try validateAppBundle(app)
        let staged = try await Task.detached(priority: .userInitiated) {
            try await stage(release, beside: app)
        }.value
        let folder = staged.deletingLastPathComponent().deletingLastPathComponent()
        var retainBackup = false
        defer {
            if !retainBackup { try? FileManager.default.removeItem(at: folder) }
        }

        try validateAppBundle(app)
        try validateAppBundle(staged)
        try swap(app, staged)
        do {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            let launched = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
            guard launched.processIdentifier != getpid(), !launched.isTerminated else {
                throw Failure("Fantasma couldn’t start a new instance.")
            }
        } catch {
            do {
                try swap(app, staged)
            } catch {
                retainBackup = true
                throw Failure("The previous app is backed up at \(staged.path). Fantasma couldn’t restore it automatically.")
            }
            throw Failure("The updated app couldn’t open. Your previous version is still installed.")
        }
    }

    private static func stage(_ release: UpdateRelease, beside app: URL) async throws -> URL {
        let parent = app.deletingLastPathComponent()
        let folder = parent.appendingPathComponent(".fantasma-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        do {
            let (download, response) = try await URLSession.shared.download(from: release.archiveURL)
            defer { try? FileManager.default.removeItem(at: download) }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw Failure("GitHub couldn’t provide the update download.")
            }
            guard try sha256Hex(of: download) == release.sha256 else {
                throw Failure("The download checksum doesn’t match the release.")
            }
            try run("/usr/bin/ditto", ["-x", "-k", download.path, folder.path], failure: "The update ZIP couldn’t be opened.")

            let candidate = candidateURL(in: folder, version: release.version)
            try validateBundleDirectory(candidate.deletingLastPathComponent())
            try validateAppBundle(candidate)
            guard bundleVersion(at: candidate) == release.version.description else {
                throw Failure("The downloaded app has an unexpected version.")
            }
            let requirement = #"=anchor apple generic and identifier "com.andrewbierman.fantasma" and certificate leaf[subject.OU] = "666HGMV2LU" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"#
            try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R", requirement, candidate.path],
                    failure: "The download isn’t signed by Fantasma’s developer.")
            let verifier = distributionVerifierCommand(for: candidate.path)
            try run(verifier.executable, verifier.arguments,
                    failure: "macOS couldn’t verify the download for distribution.")
            try run(candidate.appendingPathComponent("Contents/MacOS/Fantasma").path, ["+verify-bundle"],
                    failure: "The downloaded app couldn’t load its terminal resources.")
            return candidate
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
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

    private static func run(_ executable: String, _ arguments: [String], failure: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure(failure) }
    }
}
