import Darwin
import Foundation
import XCTest
@testable import Fantasma

/// Runs the built `Fantasma` executable as a real subprocess with an isolated
/// home. `runCLI` refuses any arguments that `main.swift` would treat as a GUI
/// launch, so these tests never start the app.
final class ProcessE2ETests: XCTestCase {
    private struct HarnessError: Error, CustomStringConvertible {
        let description: String
    }

    private struct CLIResult {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    private final class PipeCollector: @unchecked Sendable {
        private let handle: FileHandle
        private let lock = NSLock()
        private var data = Data()

        init(_ pipe: Pipe) {
            handle = pipe.fileHandleForReading
        }

        func drain() {
            let collected = (try? handle.readToEnd()) ?? Data()
            lock.lock()
            data = collected
            lock.unlock()
        }

        var text: String {
            lock.lock()
            defer { lock.unlock() }
            return String(decoding: data, as: UTF8.self)
        }
    }

    /// Bytes each peer had sent (or empty at EOF), plus the requests handled.
    private final class ServerRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var connectionPayloads: [String] = []
        private var handledRequests: [IPCRequest] = []

        func recordConnection(_ payload: String) {
            lock.lock()
            connectionPayloads.append(payload)
            lock.unlock()
        }

        func recordRequest(_ request: IPCRequest) {
            lock.lock()
            handledRequests.append(request)
            lock.unlock()
        }

        var payloads: [String] {
            lock.lock()
            defer { lock.unlock() }
            return connectionPayloads
        }

        var requests: [IPCRequest] {
            lock.lock()
            defer { lock.unlock() }
            return handledRequests
        }
    }

    private static let usageHint = "Run 'fantasma --help' for usage.\n"
    private static let notRunning = "Fantasma is not running. Launch Fantasma.app first.\n"

    // MARK: - Harness

    private func executableURL() throws -> URL {
        let url = Bundle(for: ProcessE2ETests.self).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("Fantasma")
        guard FileManager.default.isExecutableFile(atPath: url.path) else {
            throw HarnessError(description: "Built Fantasma executable is missing at \(url.path)")
        }
        return url
    }

    private func socketPath(home: URL) -> String {
        home.appendingPathComponent("Library/Application Support/Fantasma/ipc.sock").path
    }

    /// `<home>/Library/Application Support/Fantasma/ipc.sock` must fit in
    /// `sun_path`. The default macOS temp directory leaves 8 bytes for the
    /// home's name; a longer TMPDIR falls back to the caches directory.
    private func makeHome() throws -> URL {
        let name = "f" + String(UUID().uuidString.prefix(7))
        let parents = [FileManager.default.temporaryDirectory]
            + FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
        for parent in parents {
            let home = parent.appendingPathComponent(name, isDirectory: true)
            guard (try? FantasmaIPC.makeSockAddrUn(path: socketPath(home: home))) != nil else {
                continue
            }
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            return home
        }
        throw HarnessError(description: "No temp directory is short enough for a Unix socket: \(parents)")
    }

    private func makeSocketDirectory(home: URL, permissions: mode_t = 0o700) throws -> URL {
        let directory = URL(fileURLWithPath: socketPath(home: home)).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard chmod(directory.path, permissions) == 0 else {
            throw HarnessError(description: "chmod failed for \(directory.path) (errno \(errno))")
        }
        return directory
    }

    private func writeConfig(_ text: String, home: URL) throws -> URL {
        let url = home.appendingPathComponent(".config/fantasma/fantasma.conf")
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func runCLI(_ arguments: [String], home: URL, timeout: TimeInterval = 120) throws -> CLIResult {
        let missingConfig = home.appendingPathComponent("no-such-config").path
        let dryRunStatus = FantasmaCLI.handle(
            arguments,
            configPath: missingConfig,
            ghosttyPath: missingConfig,
            send: { _ in .failure(.notRunning) },
            stdout: { _ in },
            stderr: { _ in }
        )
        guard dryRunStatus != nil else {
            throw HarnessError(description: "Refusing to run \(arguments): it would launch the GUI")
        }

        let process = Process()
        process.executableURL = try executableURL()
        process.arguments = arguments
        process.currentDirectoryURL = home
        process.environment = [
            "HOME": home.path,
            "CFFIXED_USER_HOME": home.path,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        ]
        process.standardInput = FileHandle.nullDevice
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        try process.run()

        let stdoutCollector = PipeCollector(stdoutPipe)
        let stderrCollector = PipeCollector(stderrPipe)
        let readers = DispatchGroup()
        DispatchQueue.global().async(group: readers) { stdoutCollector.drain() }
        DispatchQueue.global().async(group: readers) { stderrCollector.drain() }

        if exited.wait(timeout: .now() + timeout) == .timedOut {
            kill(process.processIdentifier, SIGKILL)
            _ = exited.wait(timeout: .now() + 10)
            throw HarnessError(description: "Fantasma \(arguments) did not exit within \(timeout)s")
        }
        guard readers.wait(timeout: .now() + 30) == .success else {
            throw HarnessError(description: "Output of Fantasma \(arguments) never reached EOF")
        }
        guard process.terminationReason == .exit else {
            throw HarnessError(
                description: "Fantasma \(arguments) died from signal \(process.terminationStatus): \(stderrCollector.text)"
            )
        }
        return CLIResult(
            status: process.terminationStatus,
            stdout: stdoutCollector.text,
            stderr: stderrCollector.text
        )
    }

    // MARK: - Local actions

    func testHelpAndVersionPrintToStdoutAndExitZero() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }

        for flag in ["+help", "--help", "-h"] {
            let result = try runCLI([flag], home: home)
            XCTAssertEqual(result.status, 0, flag)
            XCTAssertEqual(result.stdout, FantasmaCLI.usageText() + "\n", flag)
            XCTAssertEqual(result.stderr, "", flag)
        }
        for flag in ["+version", "--version", "-v"] {
            let result = try runCLI([flag], home: home)
            XCTAssertEqual(result.status, 0, flag)
            // The bare executable has no Info.plist beside it.
            XCTAssertEqual(result.stdout, "fantasma dev\n", flag)
            XCTAssertEqual(result.stderr, "", flag)
        }
    }

    func testListThemesPrintsTheCatalog() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let result = try runCLI(["+list-themes"], home: home)
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.stderr, "")
        let names = result.stdout.split(separator: "\n").map(String.init)
        XCTAssertTrue(names.contains("Dracula"))
        XCTAssertTrue(names.contains("Catppuccin Mocha"))
        XCTAssertEqual(names, names.sorted())
    }

    func testShowConfigSuggestsNamesForAnUnknownTheme() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }

        _ = try writeConfig("font_size = 14\ntheme = Solarized Light\n", home: home)
        let result = try runCLI(["+show-config"], home: home)
        XCTAssertEqual(result.status, 0)
        XCTAssertTrue(result.stdout.contains("theme = Solarized Light"), "the file's own value must stay visible")
        XCTAssertTrue(result.stderr.contains("fantasma.conf:2: warning:"), result.stderr)
        XCTAssertTrue(result.stderr.contains("using Dracula"), result.stderr)
        XCTAssertTrue(result.stderr.contains("iTerm2 Solarized Light"), result.stderr)
    }

    func testShowConfigReadsIsolatedHomeAndSeparatesDiagnostics() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let defaults = try runCLI(["+show-config"], home: home)
        XCTAssertEqual(defaults.status, 0)
        XCTAssertTrue(defaults.stdout.contains("font_size = "), defaults.stdout)
        XCTAssertEqual(defaults.stderr, "")

        let config = try writeConfig("font_size = 37\npadding = not-a-number\n", home: home)
        let configured = try runCLI(["+show-config"], home: home)
        XCTAssertEqual(configured.status, 0)
        XCTAssertTrue(configured.stdout.contains("font_size = 37"), configured.stdout)
        XCTAssertTrue(configured.stderr.contains("fantasma.conf:2: warning:"), configured.stderr)
        XCTAssertFalse(configured.stdout.contains("warning:"), configured.stdout)

        // A directory at the config path is unreadable even when run as root.
        try FileManager.default.removeItem(at: config)
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        let unreadable = try runCLI(["+show-config"], home: home)
        XCTAssertEqual(unreadable.status, 1)
        XCTAssertTrue(unreadable.stderr.contains("error: Could not read config file"), unreadable.stderr)
    }

    func testInvalidArgumentsExitTwoWithUsageHint() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let cases: [(arguments: [String], message: String)] = [
            (["--bogus"], "Unknown option: --bogus"),
            (["+bogus"], "Unknown option: +bogus"),
            (["+version", "extra"], "Unknown option: extra"),
            (["+show-config", "extra"], "Unknown option: extra"),
            (["+reload-config", "extra"], "Unknown option: extra"),
            (["+new-window", "--width", "5"], "Unknown option: --width"),
            (["+new-window", "-e", " "], "Missing value for -e."),
            (["+toggle-float", "--depth", "5"], "Unknown option: --depth"),
            (["+toggle-float", "--width", "wide"], "Invalid integer for --width: wide"),
            (["+toggle-float", "--width=1.5"], "Invalid integer for --width: 1.5"),
            (["+toggle-float", "--width", "0"], "Value for --width must be positive: 0"),
            (["+toggle-float", "--height", "-5"], "Value for --height must be positive: -5"),
            (["+toggle-float", "--x"], "Missing value for --x."),
            (["+toggle-float", "--y="], "Missing value for --y."),
        ]
        for (arguments, message) in cases {
            let result = try runCLI(arguments, home: home)
            XCTAssertEqual(result.status, 2, "\(arguments)")
            XCTAssertEqual(result.stdout, "", "\(arguments)")
            XCTAssertEqual(result.stderr, message + "\n" + Self.usageHint, "\(arguments)")
        }
    }

    // MARK: - IPC client

    func testIPCActionsWithoutServerExitOneWithNotRunningMessage() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let commands = [
            ["+reload-config"],
            ["+settings"],
            ["+new-window", "-e", "true"],
            ["+toggle-float", "--width", "700"],
        ]
        for arguments in commands {
            let result = try runCLI(arguments, home: home)
            XCTAssertEqual(result.status, 1, "\(arguments)")
            XCTAssertEqual(result.stdout, "", "\(arguments)")
            XCTAssertEqual(result.stderr, Self.notRunning, "\(arguments)")
        }

        // Same answer when the directory exists but holds no socket.
        _ = try makeSocketDirectory(home: home)
        let result = try runCLI(["+reload-config"], home: home)
        XCTAssertEqual(result.status, 1)
        XCTAssertEqual(result.stderr, Self.notRunning)
    }

    func testStaleSocketFileReportsNotRunning() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        _ = try makeSocketDirectory(home: home)

        let path = socketPath(home: home)
        var address = try FantasmaIPC.makeSockAddrUn(path: path)
        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        // Closing without unlinking leaves the file a crashed app would leave.
        Darwin.close(descriptor)
        XCTAssertEqual(bound, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))

        let result = try runCLI(["+reload-config"], home: home)
        XCTAssertEqual(result.status, 1)
        XCTAssertEqual(result.stderr, Self.notRunning)
    }

    func testNonSocketFileAtSocketPathIsRejectedAndPreserved() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        _ = try makeSocketDirectory(home: home)
        let file = URL(fileURLWithPath: socketPath(home: home))
        try Data("important".utf8).write(to: file)

        let result = try runCLI(["+reload-config"], home: home)
        XCTAssertEqual(result.status, 1)
        XCTAssertEqual(
            result.stderr,
            "Invalid IPC socket path: IPC path is not a Unix domain socket.\n"
        )
        XCTAssertEqual(try Data(contentsOf: file), Data("important".utf8))
    }

    func testUnsafeSocketDirectoryPermissionsAreRejected() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }

        for permissions: mode_t in [0o777, 0o720, 0o702] {
            _ = try makeSocketDirectory(home: home, permissions: permissions)
            let result = try runCLI(["+reload-config"], home: home)
            let label = String(permissions, radix: 8)
            XCTAssertEqual(result.status, 1, label)
            XCTAssertEqual(
                result.stderr,
                "IPC peer authentication failed: Socket directory has unsafe group/other write permissions.\n",
                label
            )
        }
    }

    func testOverlongSocketPathIsRejected() throws {
        let base = try makeHome()
        defer { try? FileManager.default.removeItem(at: base) }
        let home = base.appendingPathComponent(String(repeating: "h", count: 100), isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)

        let result = try runCLI(["+reload-config"], home: home)
        XCTAssertEqual(result.status, 1)
        XCTAssertTrue(
            result.stderr.hasPrefix("Invalid IPC socket path: Socket path exceeds maximum"),
            result.stderr
        )
    }

    /// The test process is signed differently from the child, so the child must
    /// refuse the server before writing its request. The server accepts every
    /// peer and records what each one sent, so a leaked payload would show up.
    func testClientRefusesDifferentlySignedServerBeforeSendingPayload() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let path = socketPath(home: home)
        let recorder = ServerRecorder()
        let server = FantasmaIPCServer(
            socketPath: path,
            peerValidator: { descriptor in
                // Wait until the peer sends something or closes (the socket may
                // be non-blocking); MSG_PEEK leaves the bytes for the server.
                var readable = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
                _ = poll(&readable, 1, 60_000)
                var buffer = [UInt8](repeating: 0, count: 4096)
                let count = recv(descriptor, &buffer, buffer.count, Int32(MSG_PEEK))
                recorder.recordConnection(String(decoding: buffer.prefix(max(count, 0)), as: UTF8.self))
                return .success(FantasmaIPCPeerIdentity(uid: geteuid(), pid: 0, cdhash: nil))
            },
            ioTimeoutSeconds: 60,
            handler: { request in
                recorder.recordRequest(request)
                return IPCResponse(ok: true)
            }
        )
        try server.start()
        defer { server.stop() }

        let secret = "E2E_SECRET_\(UUID().uuidString)"
        let result = try runCLI(["+new-window", "-e", "echo \(secret)"], home: home)
        XCTAssertEqual(result.status, 1)
        XCTAssertEqual(result.stdout, "")
        // "Peer …" means the child examined the server's signature; other
        // reasons would mean it never got that far.
        XCTAssertTrue(
            result.stderr.hasPrefix("IPC peer authentication failed: Peer "),
            result.stderr
        )
        XCTAssertFalse(result.stderr.contains(secret))

        // Control: a client that accepts this server does get recorded, so the
        // recorder would have caught the child's payload.
        let control = IPCRequest(action: .newWindow, command: "control-command")
        let controlResult = FantasmaIPCClient.send(
            control,
            socketPath: path,
            peerValidator: { _ in
                .success(FantasmaIPCPeerIdentity(uid: geteuid(), pid: 0, cdhash: nil))
            },
            timeoutSeconds: 60
        )
        XCTAssertEqual(controlResult, .success(IPCResponse(ok: true)))

        // The child's connection is handled on a concurrent queue. The kernel
        // may also drop a connection closed before accept(), so its absence
        // after the wait is not an error.
        let deadline = Date().addingTimeInterval(10)
        while recorder.payloads.count < 2, Date() < deadline {
            usleep(20_000)
        }
        XCTAssertTrue(recorder.payloads.contains { $0.contains("control-command") })
        XCTAssertEqual(recorder.payloads.filter { !$0.isEmpty }.count, 1, "Child sent bytes to the server")
        XCTAssertFalse(recorder.payloads.contains { $0.contains(secret) })
        XCTAssertEqual(recorder.requests, [control])
    }
}
