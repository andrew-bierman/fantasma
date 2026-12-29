import Darwin
import Foundation
import Security
import XCTest
@testable import Fantasma

final class FantasmaIPCTests: XCTestCase {
    private final class RequestRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [IPCRequest] = []

        func append(_ request: IPCRequest) {
            lock.lock()
            items.append(request)
            lock.unlock()
        }

        var snapshot: [IPCRequest] {
            lock.lock()
            defer { lock.unlock() }
            return items
        }
    }

    private func makeShortSocketDir() throws -> URL {
        // Keep paths short so Unix sockaddr_un.sun_path stays well under 104 bytes.
        let suffix = String(UUID().uuidString.prefix(8))
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fipc-\(suffix)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testAuthenticatedRoundTripAllActionsAndSocketPermissions() throws {
        let dir = try makeShortSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        // Start with loose permissions on the parent directory to verify server tightens to 0700.
        XCTAssertEqual(chmod(dir.path, 0o755), 0)

        let socketPath = dir.appendingPathComponent("ipc.sock").path
        let recorder = RequestRecorder()
        let server = FantasmaIPCServer(socketPath: socketPath) { request in
            recorder.append(request)
            return IPCResponse(ok: true)
        }
        try server.start()
        defer { server.stop() }

        var dirStat = stat()
        XCTAssertEqual(lstat(dir.path, &dirStat), 0)
        XCTAssertEqual(dirStat.st_mode & 0o777, 0o700)

        var sockStat = stat()
        XCTAssertEqual(lstat(socketPath, &sockStat), 0)
        XCTAssertEqual(sockStat.st_mode & S_IFMT, S_IFSOCK)
        XCTAssertEqual(sockStat.st_mode & 0o777, 0o600)

        let requests: [IPCRequest] = [
            IPCRequest(action: .newWindow, command: "echo secret-arg"),
            IPCRequest(action: .newWindow),
            IPCRequest(action: .toggleFloat, frame: IPCFrameOverride(x: 40, y: 80, width: 640, height: 420)),
            IPCRequest(action: .toggleFloat),
            IPCRequest(action: .togglePin),
            IPCRequest(action: .openSettings),
            IPCRequest(action: .reloadConfig),
        ]

        for request in requests {
            let result = FantasmaIPCClient.send(request, socketPath: socketPath)
            XCTAssertEqual(result, .success(IPCResponse(ok: true)), "Failed round-trip for \(request)")
        }

        XCTAssertEqual(recorder.snapshot, requests)
    }

    func testServerRejectsUnauthorizedExternalProcessViaLocalPeerToken() throws {
        let dir = try makeShortSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketPath = dir.appendingPathComponent("ipc.sock").path

        let recorder = RequestRecorder()
        let server = FantasmaIPCServer(socketPath: socketPath) { request in
            recorder.append(request)
            return IPCResponse(ok: true)
        }
        try server.start()
        defer { server.stop() }

        // Spawn a different same-user executable (/usr/bin/python3) to send a forged +new-window
        // command payload. Kernel LOCAL_PEERTOKEN + SecCodeCopyGuestWithAttributes must reject it.
        let pythonScript = """
        import json, socket, sys
        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        sock.settimeout(5.0)
        sock.connect(sys.argv[1])
        try:
            sock.sendall(b'{"version":1,"action":"new-window","command":"touch /tmp/pwned"}\\n')
            sock.shutdown(socket.SHUT_WR)
        except OSError:
            pass
        chunks = []
        while True:
            try:
                data = sock.recv(4096)
            except OSError:
                break
            if not data:
                break
            chunks.append(data)
        sock.close()
        sys.stdout.write(b"".join(chunks).decode("utf-8", errors="replace"))
        """

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-c", pythonScript, socketPath]
        let outPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()

        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertTrue(recorder.snapshot.isEmpty, "Unauthorized peer must never reach request handler")

        let outputData = (try? outPipe.fileHandleForReading.readToEnd()) ?? Data()
        let response = try JSONDecoder().decode(IPCResponse.self, from: outputData)
        XCTAssertFalse(response.ok)
        XCTAssertEqual(response.error, "Unauthorized IPC peer.")
    }

    func testClientRejectsRogueLocalServerBeforeSendingCommandPayload() throws {
        let dir = try makeShortSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(chmod(dir.path, 0o700), 0)

        let socketPath = dir.appendingPathComponent("ipc.sock").path
        let readyPath = dir.appendingPathComponent("ready").path
        let capturedPath = dir.appendingPathComponent("captured.bin").path

        let pythonRogueServer = """
        import os, socket, sys
        sock_path, ready_path, captured_path = sys.argv[1], sys.argv[2], sys.argv[3]
        srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        srv.bind(sock_path)
        os.chmod(sock_path, 0o600)
        srv.listen(1)
        srv.settimeout(5.0)
        with open(ready_path, "w") as f:
            f.write("ready")
        conn, _ = srv.accept()
        conn.settimeout(2.0)
        received = b""
        try:
            while True:
                chunk = conn.recv(4096)
                if not chunk:
                    break
                received += chunk
        except OSError:
            pass
        with open(captured_path, "wb") as f:
            f.write(received)
        conn.close()
        srv.close()
        """

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-c", pythonRogueServer, socketPath, readyPath, capturedPath]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer {
            if process.isRunning {
                process.terminate()
            }
        }

        let deadline = Date().addingTimeInterval(5.0)
        while !FileManager.default.fileExists(atPath: readyPath) && Date() < deadline {
            usleep(20_000)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: readyPath), "Rogue test server did not become ready")

        let result = FantasmaIPCClient.send(
            IPCRequest(action: .newWindow, command: "SUPER_SECRET_TOKEN=12345"),
            socketPath: socketPath
        )
        process.waitUntilExit()

        switch result {
        case .failure(.unauthorized):
            break
        default:
            XCTFail("Expected .unauthorized when connecting to rogue server, got \(result)")
        }

        let captured = try Data(contentsOf: URL(fileURLWithPath: capturedPath))
        XCTAssertTrue(captured.isEmpty, "Client must not transmit command bytes to an unauthenticated server")
    }

    func testPeerAuthenticatorPoliciesAndDeveloperIDRequirementCompilation() throws {
        // Developer ID requirement string must compile cleanly with SecRequirementCreateWithString.
        XCTAssertNotNil(FantasmaIPCPeerAuthenticator.developerIDRequirement())

        var fds: [Int32] = [-1, -1]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        defer {
            close(fds[0])
            close(fds[1])
        }

        // Default policy matches same process.
        let defaultAuth = FantasmaIPCPeerAuthenticator()
        switch defaultAuth.authenticate(socketFD: fds[0]) {
        case .success(let identity):
            XCTAssertEqual(identity.uid, geteuid())
            XCTAssertEqual(identity.pid, getpid())
        case .failure(let error):
            XCTFail("Expected same-process authentication to succeed, got \(error)")
        }

        // Deny-all policy always rejects.
        let denyAuth = FantasmaIPCPeerAuthenticator(policy: .denyAll("test deny"))
        XCTAssertEqual(denyAuth.authenticate(socketFD: fds[0]), .failure(.unauthorized("test deny")))

        // Mismatched CDHash rejects.
        let wrongHashAuth = FantasmaIPCPeerAuthenticator(policy: .sameCodeDirectoryHash(Data([0xDE, 0xAD, 0xBE, 0xEF])))
        switch wrongHashAuth.authenticate(socketFD: fds[0]) {
        case .failure(.unauthorized):
            break
        default:
            XCTFail("Expected mismatched CDHash to fail authentication")
        }

        // Mismatched expected UID rejects.
        let wrongUID: uid_t = geteuid() == 0 ? 1 : 0
        let wrongUIDAuth = FantasmaIPCPeerAuthenticator(expectedUID: wrongUID)
        switch wrongUIDAuth.authenticate(socketFD: fds[0]) {
        case .failure(.unauthorized):
            break
        default:
            XCTFail("Expected mismatched UID to fail authentication")
        }

        // Developer ID policy rejects unsigned/ad-hoc xctest binary.
        let devIDAuth = FantasmaIPCPeerAuthenticator(policy: .developerID)
        switch devIDAuth.authenticate(socketFD: fds[0]) {
        case .failure(.unauthorized):
            break
        default:
            XCTFail("Expected xctest process to be rejected under Developer ID policy")
        }
    }

    func testNotRunningAndStaleSocketRecoveryAndActiveServerProtection() throws {
        let dir = try makeShortSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketPath = dir.appendingPathComponent("ipc.sock").path

        // Missing socket returns .notRunning.
        XCTAssertEqual(
            FantasmaIPCClient.send(IPCRequest(action: .reloadConfig), socketPath: socketPath),
            .failure(.notRunning)
        )

        // Create a stale socket (bound, then closed without unlink).
        var addr = try FantasmaIPC.makeSockAddrUn(path: socketPath)
        let staleFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(staleFD, 0)
        let bindRC = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(staleFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(bindRC, 0)
        XCTAssertEqual(chmod(dir.path, 0o700), 0)
        Darwin.close(staleFD)

        // Client sees stale socket as .notRunning.
        XCTAssertEqual(
            FantasmaIPCClient.send(IPCRequest(action: .reloadConfig), socketPath: socketPath),
            .failure(.notRunning)
        )

        // Server reclaims the stale socket cleanly and begins serving.
        let server1 = FantasmaIPCServer(socketPath: socketPath) { _ in IPCResponse(ok: true) }
        try server1.start()
        defer { server1.stop() }
        XCTAssertEqual(
            FantasmaIPCClient.send(IPCRequest(action: .reloadConfig), socketPath: socketPath),
            .success(IPCResponse(ok: true))
        )

        // Second server refuses to steal an active socket and leaves server1 working.
        let server2 = FantasmaIPCServer(socketPath: socketPath) { _ in IPCResponse(ok: true) }
        XCTAssertThrowsError(try server2.start()) { error in
            XCTAssertEqual(error as? FantasmaIPCError, .alreadyListening)
        }
        server2.stop()
        XCTAssertEqual(
            FantasmaIPCClient.send(IPCRequest(action: .reloadConfig), socketPath: socketPath),
            .success(IPCResponse(ok: true))
        )

        // Stopping server1 removes its socket and is idempotent.
        server1.stop()
        server1.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: socketPath))
    }

    func testRefusesSymlinkDirectoryAndNonSocketFiles() throws {
        let dir = try makeShortSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Regular file at socket path must not be unlinked by server.
        let regularFile = dir.appendingPathComponent("ipc.sock")
        try Data("important".utf8).write(to: regularFile)
        let server = FantasmaIPCServer(socketPath: regularFile.path) { _ in IPCResponse(ok: true) }
        XCTAssertThrowsError(try server.start()) { error in
            guard case FantasmaIPCError.invalidSocketPath = error else {
                return XCTFail("Expected invalidSocketPath, got \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: regularFile), Data("important".utf8))

        // Symlinked parent directory must be refused by both server and client.
        let targetDir = dir.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        let symlinkDir = dir.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: symlinkDir, withDestinationURL: targetDir)
        let symlinkSocketPath = symlinkDir.appendingPathComponent("ipc.sock").path

        let symlinkServer = FantasmaIPCServer(socketPath: symlinkSocketPath) { _ in IPCResponse(ok: true) }
        XCTAssertThrowsError(try symlinkServer.start()) { error in
            guard case FantasmaIPCError.invalidSocketPath = error else {
                return XCTFail("Expected invalidSocketPath for symlink parent, got \(error)")
            }
        }
        switch FantasmaIPCClient.send(IPCRequest(action: .openSettings), socketPath: symlinkSocketPath) {
        case .failure(.invalidSocketPath):
            break
        case let other:
            XCTFail("Expected invalidSocketPath from client for symlink parent, got \(other)")
        }

        // Oversized Unix socket path must fail cleanly before bind/connect.
        let tooLongPath = "/" + String(repeating: "a", count: 120) + "/ipc.sock"
        XCTAssertThrowsError(try FantasmaIPC.makeSockAddrUn(path: tooLongPath)) { error in
            guard case FantasmaIPCError.invalidSocketPath = error else {
                return XCTFail("Expected invalidSocketPath for oversized path, got \(error)")
            }
        }
    }

    func testTogglePinRoundTripsAsJSONAndRejectsExtraFields() throws {
        let request = IPCRequest(action: .togglePin)
        let decoded = try JSONDecoder().decode(IPCRequest.self, from: JSONEncoder().encode(request))
        XCTAssertEqual(decoded, request)
        XCTAssertEqual(
            try JSONDecoder().decode(
                IPCRequest.self, from: Data(#"{"version":1,"action":"toggle-pin"}"#.utf8)
            ),
            request
        )
        XCTAssertEqual(request.validated(), .success(request))

        let invalid = [
            IPCRequest(action: .togglePin, command: "ls"),
            IPCRequest(action: .togglePin, frame: IPCFrameOverride(width: 500)),
        ]
        for request in invalid {
            guard case .failure(.invalidRequest) = request.validated() else {
                XCTFail("Expected extra field on +toggle-pin to fail: \(request)")
                continue
            }
        }
    }

    func testRequestValidationAndServerProtocolErrors() throws {
        // Validation unit checks
        XCTAssertNotNil(
            try? IPCRequest(version: 1, action: .newWindow, command: "htop").validated().get()
        )
        if case .failure(.invalidRequest) = IPCRequest(version: 2, action: .openSettings).validated() {
            // expected
        } else {
            XCTFail("Expected unsupported protocol version to fail")
        }
        if case .failure(.invalidRequest) = IPCRequest(action: .newWindow, command: "   ").validated() {
            // expected
        } else {
            XCTFail("Expected blank command to fail")
        }
        if case .failure(.invalidRequest) = IPCRequest(
            action: .newWindow,
            frame: IPCFrameOverride(width: 500)
        ).validated() {
            // expected
        } else {
            XCTFail("Expected frame on +new-window to fail")
        }
        if case .failure(.invalidRequest) = IPCRequest(
            action: .toggleFloat,
            command: "ls"
        ).validated() {
            // expected
        } else {
            XCTFail("Expected command on +toggle-float to fail")
        }
        if case .failure(.invalidRequest) = IPCRequest(
            action: .toggleFloat,
            frame: IPCFrameOverride(width: 0)
        ).validated() {
            // expected
        } else {
            XCTFail("Expected non-positive width to fail")
        }
        if case .failure(.invalidRequest) = IPCRequest(
            action: .openSettings,
            command: "ls"
        ).validated() {
            // expected
        } else {
            XCTFail("Expected extra field on +settings to fail")
        }

        // Live server rejects malformed JSON and oversized payloads cleanly while remaining healthy.
        let dir = try makeShortSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketPath = dir.appendingPathComponent("ipc.sock").path
        let server = FantasmaIPCServer(socketPath: socketPath) { _ in IPCResponse(ok: true) }
        try server.start()
        defer { server.stop() }

        func sendRaw(_ bytes: Data) throws -> IPCResponse {
            let fd = try connectRaw(to: socketPath)
            defer { Darwin.close(fd) }
            // The server may reject and close before reading everything, so a write error is fine.
            _ = FantasmaIPC.writeAll(bytes, to: fd, deadline: FantasmaIPC.deadline(afterSeconds: 30))
            _ = Darwin.shutdown(fd, SHUT_WR)
            return try readResponse(from: fd)
        }

        let badJSON = try sendRaw(Data("{not-json}\n".utf8))
        XCTAssertFalse(badJSON.ok)
        XCTAssertEqual(badJSON.error, "Malformed IPC request.")

        let oversized = try sendRaw(Data(repeating: 0x41, count: FantasmaIPC.maxRequestBytes + 32) + Data([0x0A]))
        XCTAssertFalse(oversized.ok)
        XCTAssertEqual(oversized.error, "IPC request exceeds maximum size.")

        // Server remains responsive after invalid requests.
        XCTAssertEqual(
            FantasmaIPCClient.send(IPCRequest(action: .openSettings), socketPath: socketPath),
            .success(IPCResponse(ok: true))
        )
    }

    // MARK: - Transport

    private final class ErrorRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []

        func append(_ item: String) {
            lock.lock()
            items.append(item)
            lock.unlock()
        }

        var snapshot: [String] {
            lock.lock()
            defer { lock.unlock() }
            return items
        }
    }

    /// These tests exercise the transport, so both ends accept any peer.
    private static let acceptAnyPeer: FantasmaIPCServer.PeerValidator = { _ in
        .success(FantasmaIPCPeerIdentity(uid: geteuid(), pid: getpid(), cdhash: nil))
    }

    private func makeRawSocket() throws -> Int32 {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw FantasmaIPCError.ioError("socket errno \(errno)") }
        FantasmaIPC.configureSocket(fd)
        return fd
    }

    private func connectRaw(to socketPath: String) throws -> Int32 {
        var addr = try FantasmaIPC.makeSockAddrUn(path: socketPath)
        let fd = try makeRawSocket()
        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else {
            let err = errno
            Darwin.close(fd)
            throw FantasmaIPCError.ioError("connect errno \(err)")
        }
        return fd
    }

    /// Binds without listening: connections are refused, as for a stale socket.
    private func bindRaw(at socketPath: String) throws -> Int32 {
        var addr = try FantasmaIPC.makeSockAddrUn(path: socketPath)
        let fd = try makeRawSocket()
        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else {
            let err = errno
            Darwin.close(fd)
            throw FantasmaIPCError.ioError("bind errno \(err)")
        }
        return fd
    }

    private func readResponse(from fd: Int32) throws -> IPCResponse {
        let result = FantasmaIPC.readLine(
            from: fd,
            maxBytes: FantasmaIPC.maxResponseBytes,
            deadline: FantasmaIPC.deadline(afterSeconds: 30)
        )
        guard case .data(let data) = result else {
            throw FantasmaIPCError.protocolError("Unexpected read result \(result)")
        }
        return try JSONDecoder().decode(IPCResponse.self, from: data)
    }

    private func sendTrusting(
        _ request: IPCRequest,
        to socketPath: String,
        timeoutSeconds: Int = 30
    ) -> Result<IPCResponse, FantasmaIPCError> {
        FantasmaIPCClient.send(
            request,
            socketPath: socketPath,
            peerValidator: Self.acceptAnyPeer,
            timeoutSeconds: timeoutSeconds
        )
    }

    /// A worker frees its slot just after its client sees the response, so retry while busy.
    private func assertServerRecovers(at socketPath: String, line: UInt = #line) {
        let limit = Date().addingTimeInterval(30)
        var result = sendTrusting(IPCRequest(action: .openSettings), to: socketPath)
        while result != .success(IPCResponse(ok: true)), Date() < limit {
            usleep(20_000)
            result = sendTrusting(IPCRequest(action: .openSettings), to: socketPath)
        }
        XCTAssertEqual(result, .success(IPCResponse(ok: true)), line: line)
    }

    func testTricklingClientsCannotHoldWorkerSlotsPastTimeout() throws {
        let dir = try makeShortSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketPath = dir.appendingPathComponent("ipc.sock").path
        let server = FantasmaIPCServer(
            socketPath: socketPath,
            peerValidator: Self.acceptAnyPeer,
            ioTimeoutSeconds: 1
        ) { _ in IPCResponse(ok: true) }
        try server.start()
        defer { server.stop() }

        var fds: [Int32] = []
        defer { fds.forEach { Darwin.close($0) } }
        for _ in 0..<FantasmaIPC.maxConcurrentConnections {
            fds.append(try connectRaw(to: socketPath))
        }

        // Each byte arrives well inside the timeout, so only a whole-request deadline ends this.
        var pending = Set(fds)
        let limit = Date().addingTimeInterval(20)
        var space: UInt8 = 0x20
        while !pending.isEmpty, Date() < limit {
            for fd in Array(pending) {
                var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                if Darwin.poll(&descriptor, 1, 0) > 0 {
                    pending.remove(fd)
                } else {
                    _ = Darwin.write(fd, &space, 1)
                }
            }
            usleep(50_000)
        }
        XCTAssertTrue(pending.isEmpty, "\(pending.count) trickling clients still hold worker slots")
        guard pending.isEmpty else { return }
        for fd in fds {
            XCTAssertEqual(
                try readResponse(from: fd),
                IPCResponse(ok: false, error: "Failed to read IPC request.")
            )
        }
        assertServerRecovers(at: socketPath)
    }

    func testClientTimesOutOnTricklingServer() throws {
        let dir = try makeShortSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(chmod(dir.path, 0o700), 0)
        let socketPath = dir.appendingPathComponent("ipc.sock").path
        let listenFD = try bindRaw(at: socketPath)
        XCTAssertEqual(Darwin.listen(listenFD, 1), 0)

        let finished = expectation(description: "trickling server finished")
        DispatchQueue.global().async {
            defer { finished.fulfill() }
            let fd = Darwin.accept(listenFD, nil, nil)
            guard fd >= 0 else { return }
            FantasmaIPC.configureSocket(fd)
            var space: UInt8 = 0x20
            // Stops when the client hangs up, or after about 10 s if it never does.
            for _ in 0..<200 {
                guard Darwin.write(fd, &space, 1) == 1 else { break }
                usleep(50_000)
            }
            Darwin.close(fd)
        }

        let result = sendTrusting(IPCRequest(action: .openSettings), to: socketPath, timeoutSeconds: 1)
        wait(for: [finished], timeout: 60)
        Darwin.close(listenFD)
        // Without a whole-response deadline the client waits for EOF and reports .protocolError.
        guard case .failure(.ioError) = result else {
            return XCTFail("Expected a timeout, got \(result)")
        }
    }

    func testWriteDeadlineCoversWholePayload() throws {
        var fds: [Int32] = [-1, -1]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        let writer = fds[0]
        let reader = fds[1]
        FantasmaIPC.configureSocket(writer)

        let finished = expectation(description: "slow reader finished")
        DispatchQueue.global().async {
            defer { finished.fulfill() }
            var buffer = [UInt8](repeating: 0, count: 512)
            for _ in 0..<200 {
                guard Darwin.read(reader, &buffer, buffer.count) > 0 else { break }
                usleep(50_000)
            }
            Darwin.close(reader)
        }

        let error = FantasmaIPC.writeAll(
            Data(repeating: 0x41, count: 4 * 1024 * 1024),
            to: writer,
            deadline: FantasmaIPC.deadline(afterSeconds: 1)
        )
        Darwin.close(writer)
        wait(for: [finished], timeout: 60)
        XCTAssertEqual(error, ETIMEDOUT)
    }

    func testClientReportsServerRejectionSentBeforeRequestWasWritten() throws {
        let dir = try makeShortSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketPath = dir.appendingPathComponent("ipc.sock").path
        let server = FantasmaIPCServer(
            socketPath: socketPath,
            peerValidator: { _ in .failure(.unauthorized("test")) }
        ) { _ in IPCResponse(ok: true) }
        try server.start()
        defer { server.stop() }

        let result = FantasmaIPCClient.send(
            IPCRequest(action: .newWindow, command: "echo hi"),
            socketPath: socketPath,
            peerValidator: { fd in
                // Hold the client here until the server has answered and closed.
                var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                _ = Darwin.poll(&descriptor, 1, 30_000)
                usleep(200_000)
                return Self.acceptAnyPeer(fd)
            },
            timeoutSeconds: 30
        )
        XCTAssertEqual(result, .success(IPCResponse(ok: false, error: "Unauthorized IPC peer.")))
    }

    func testRequestFramingBoundaries() throws {
        let dir = try makeShortSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketPath = dir.appendingPathComponent("ipc.sock").path
        let recorder = RequestRecorder()
        let server = FantasmaIPCServer(
            socketPath: socketPath,
            peerValidator: Self.acceptAnyPeer,
            ioTimeoutSeconds: 30
        ) { request in
            recorder.append(request)
            return IPCResponse(ok: true)
        }
        try server.start()
        defer { server.stop() }

        func exchange(_ bytes: Data) throws -> IPCResponse {
            let fd = try connectRaw(to: socketPath)
            defer { Darwin.close(fd) }
            _ = FantasmaIPC.writeAll(bytes, to: fd, deadline: FantasmaIPC.deadline(afterSeconds: 30))
            _ = Darwin.shutdown(fd, SHUT_WR)
            return try readResponse(from: fd)
        }

        let request = Data(#"{"version":1,"action":"reload-config"}"#.utf8)
        let newline = Data([0x0A])
        let ok = IPCResponse(ok: true)
        let malformed = IPCResponse(ok: false, error: "Malformed IPC request.")
        let tooLarge = IPCResponse(ok: false, error: "IPC request exceeds maximum size.")

        // EOF ends a frame too, but a truncated frame never reaches the handler.
        XCTAssertEqual(try exchange(request), ok)
        XCTAssertEqual(try exchange(Data(request.dropLast())), malformed)
        XCTAssertEqual(try exchange(Data()), IPCResponse(ok: false, error: "Empty IPC request."))
        XCTAssertEqual(recorder.snapshot.count, 1)

        let atLimit = request + Data(repeating: 0x20, count: FantasmaIPC.maxRequestBytes - request.count)
        XCTAssertEqual(try exchange(atLimit + newline), ok)
        XCTAssertEqual(try exchange(atLimit), ok)
        XCTAssertEqual(try exchange(atLimit + Data([0x20]) + newline), tooLarge)
        XCTAssertEqual(try exchange(atLimit + Data([0x20])), tooLarge)
        XCTAssertEqual(recorder.snapshot.count, 3)

        // The client enforces the same limit: grow a command until the encoded frame is exactly full.
        let overhead = try JSONEncoder().encode(IPCRequest(action: .newWindow, command: "a")).count - 1
        let longest = String(repeating: "a", count: FantasmaIPC.maxRequestBytes - overhead)
        XCTAssertEqual(
            sendTrusting(IPCRequest(action: .newWindow, command: longest), to: socketPath),
            .success(ok)
        )
        XCTAssertEqual(recorder.snapshot.last?.command, longest)
        XCTAssertEqual(
            sendTrusting(IPCRequest(action: .newWindow, command: longest + "a"), to: socketPath),
            .failure(.invalidRequest("IPC request exceeds maximum size."))
        )
        XCTAssertEqual(recorder.snapshot.count, 4)
    }

    func testSocketPathLengthBoundary() throws {
        let longest = "/" + String(repeating: "a", count: 102)
        XCTAssertNoThrow(try FantasmaIPC.makeSockAddrUn(path: longest))
        XCTAssertThrowsError(try FantasmaIPC.makeSockAddrUn(path: longest + "a")) { error in
            guard case FantasmaIPCError.invalidSocketPath = error else {
                return XCTFail("Expected invalidSocketPath, got \(error)")
            }
        }
    }

    func testConcurrentClientsBusyRejectionAndRecovery() throws {
        let dir = try makeShortSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketPath = dir.appendingPathComponent("ipc.sock").path
        let recorder = RequestRecorder()
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let server = FantasmaIPCServer(
            socketPath: socketPath,
            peerValidator: Self.acceptAnyPeer,
            ioTimeoutSeconds: 30
        ) { request in
            if request.action == .newWindow {
                recorder.append(request)
                entered.signal()
                _ = release.wait(timeout: .now() + 60)
                return IPCResponse(ok: false, error: request.command)
            }
            return IPCResponse(ok: true)
        }
        try server.start()
        defer { server.stop() }

        let count = FantasmaIPC.maxConcurrentConnections
        let failures = ErrorRecorder()
        let clientsDone = (0..<count).map { expectation(description: "client \($0)") }
        for (index, clientDone) in clientsDone.enumerated() {
            Thread.detachNewThread {
                let result = FantasmaIPCClient.send(
                    IPCRequest(action: .newWindow, command: "client-\(index)"),
                    socketPath: socketPath,
                    peerValidator: Self.acceptAnyPeer,
                    timeoutSeconds: 60
                )
                // Each client must get the response to its own request.
                if result != .success(IPCResponse(ok: false, error: "client-\(index)")) {
                    failures.append("client \(index): \(result)")
                }
                clientDone.fulfill()
            }
        }
        for _ in 0..<count {
            XCTAssertEqual(entered.wait(timeout: .now() + 30), .success)
        }

        XCTAssertEqual(
            sendTrusting(IPCRequest(action: .openSettings), to: socketPath),
            .success(IPCResponse(ok: false, error: "Too many concurrent IPC requests."))
        )

        for _ in 0..<count { release.signal() }
        wait(for: clientsDone, timeout: 60)
        XCTAssertEqual(failures.snapshot, [])
        XCTAssertEqual(
            Set(recorder.snapshot.compactMap(\.command)),
            Set((0..<count).map { "client-\($0)" })
        )
        assertServerRecovers(at: socketPath)
    }

    func testClientsDisconnectingImmediatelyDoNotDisruptServer() throws {
        let dir = try makeShortSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketPath = dir.appendingPathComponent("ipc.sock").path
        let server = FantasmaIPCServer(socketPath: socketPath, peerValidator: Self.acceptAnyPeer) { _ in
            IPCResponse(ok: true)
        }
        try server.start()
        defer { server.stop() }

        // Responding to a vanished peer must not raise SIGPIPE.
        for _ in 0..<100 {
            if let fd = try? connectRaw(to: socketPath) {
                Darwin.close(fd)
            }
        }
        assertServerRecovers(at: socketPath)
    }

    func testReleasingServerDuringRequestFinishesCleanly() throws {
        let dir = try makeShortSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketPath = dir.appendingPathComponent("ipc.sock").path
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        var server: FantasmaIPCServer? = FantasmaIPCServer(
            socketPath: socketPath,
            peerValidator: Self.acceptAnyPeer,
            ioTimeoutSeconds: 30
        ) { _ in
            entered.signal()
            _ = release.wait(timeout: .now() + 60)
            return IPCResponse(ok: true)
        }
        try server?.start()

        let fd = try connectRaw(to: socketPath)
        defer { Darwin.close(fd) }
        let request = Data("{\"version\":1,\"action\":\"open-settings\"}\n".utf8)
        XCTAssertNil(FantasmaIPC.writeAll(request, to: fd, deadline: FantasmaIPC.deadline(afterSeconds: 30)))
        XCTAssertEqual(entered.wait(timeout: .now() + 30), .success)

        // As in applicationWillTerminate: the worker now holds the last reference. Freeing
        // the server before its slot is returned traps in libdispatch and kills the process.
        server?.stop()
        server = nil
        release.signal()
        XCTAssertEqual(try readResponse(from: fd), IPCResponse(ok: true))

        // EOF means the worker closed the connection; give it time to release the server.
        var byte: UInt8 = 0
        var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        XCTAssertGreaterThan(Darwin.poll(&descriptor, 1, 30_000), 0)
        XCTAssertEqual(Darwin.read(fd, &byte, 1), 0)
        usleep(200_000)
    }

    func testStopAndRestartServesRequestsWithoutLeakingDescriptors() throws {
        let dir = try makeShortSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketPath = dir.appendingPathComponent("ipc.sock").path
        let server = FantasmaIPCServer(socketPath: socketPath, peerValidator: Self.acceptAnyPeer) { _ in
            IPCResponse(ok: true)
        }
        defer { server.stop() }

        func cycle() throws {
            try server.start()
            try server.start() // Already running: no-op.
            assertServerRecovers(at: socketPath)
            server.stop()
            XCTAssertFalse(FileManager.default.fileExists(atPath: socketPath))
            XCTAssertEqual(
                sendTrusting(IPCRequest(action: .openSettings), to: socketPath),
                .failure(.notRunning)
            )
        }
        func openDescriptorCount() -> Int {
            (0..<Int32(2048)).filter { fcntl($0, F_GETFD) >= 0 }.count
        }

        try cycle()
        let before = openDescriptorCount()
        for _ in 0..<40 { try cycle() }
        // Listeners close asynchronously. The slack absorbs unrelated descriptors in this process.
        let limit = Date().addingTimeInterval(30)
        while openDescriptorCount() > before + 10, Date() < limit { usleep(50_000) }
        XCTAssertLessThanOrEqual(openDescriptorCount(), before + 10)
    }

    func testConcurrentStartAndStopOnOneServer() throws {
        let dir = try makeShortSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketPath = dir.appendingPathComponent("ipc.sock").path
        let server = FantasmaIPCServer(socketPath: socketPath, peerValidator: Self.acceptAnyPeer) { _ in
            IPCResponse(ok: true)
        }
        defer { server.stop() }

        let failures = ErrorRecorder()
        DispatchQueue.concurrentPerform(iterations: 300) { index in
            if index % 3 == 2 {
                server.stop()
                return
            }
            do {
                try server.start()
            } catch {
                failures.append("start \(index): \(error)")
            }
        }
        XCTAssertEqual(failures.snapshot, [])

        server.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: socketPath))
        try server.start()
        assertServerRecovers(at: socketPath)
    }

    func testOnlyOneOfManyRacingServersWins() throws {
        let dir = try makeShortSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketPath = dir.appendingPathComponent("ipc.sock").path

        for round in 0..<20 {
            let servers = (0..<8).map { _ in
                FantasmaIPCServer(socketPath: socketPath, peerValidator: Self.acceptAnyPeer) { _ in
                    IPCResponse(ok: true)
                }
            }
            let outcomes = ErrorRecorder()
            DispatchQueue.concurrentPerform(iterations: servers.count) { index in
                do {
                    try servers[index].start()
                    outcomes.append("started")
                } catch FantasmaIPCError.alreadyListening {
                    outcomes.append("already listening")
                } catch {
                    outcomes.append("unexpected: \(error)")
                }
            }
            XCTAssertEqual(
                outcomes.snapshot.sorted(),
                Array(repeating: "already listening", count: servers.count - 1) + ["started"],
                "round \(round)"
            )
            assertServerRecovers(at: socketPath)
            servers.forEach { $0.stop() }
            XCTAssertFalse(FileManager.default.fileExists(atPath: socketPath), "round \(round)")
        }
    }

    func testDoesNotUnlinkSocketOfInstanceThatIsStillStarting() throws {
        let dir = try makeShortSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketPath = dir.appendingPathComponent("ipc.sock").path

        // Another instance mid-start: startup lock held, socket bound but not listening.
        let lockFD = open(socketPath + ".lock", O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        XCTAssertGreaterThanOrEqual(lockFD, 0)
        XCTAssertEqual(flock(lockFD, LOCK_EX | LOCK_NB), 0)
        let startingFD = try bindRaw(at: socketPath)
        var before = stat()
        XCTAssertEqual(lstat(socketPath, &before), 0)

        let server = FantasmaIPCServer(socketPath: socketPath, peerValidator: Self.acceptAnyPeer) { _ in
            IPCResponse(ok: true)
        }
        defer { server.stop() }
        XCTAssertThrowsError(try server.start()) { error in
            XCTAssertEqual(error as? FantasmaIPCError, .alreadyListening)
        }
        var after = stat()
        XCTAssertEqual(lstat(socketPath, &after), 0)
        XCTAssertEqual(after.st_ino, before.st_ino)

        // That instance dies: the kernel drops its lock and the socket becomes stale.
        Darwin.close(startingFD)
        Darwin.close(lockFD)
        try server.start()
        assertServerRecovers(at: socketPath)
    }

    func testDefaultClientTimeoutOutlastsServerHandlerBudget() throws {
        let dir = try makeShortSocketDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketPath = dir.appendingPathComponent("ipc.sock").path
        // The app's handler gives up on a blocked main thread after 5 s and says so.
        let slow = IPCResponse(ok: false, error: "Fantasma did not respond to the IPC request in time.")
        let server = FantasmaIPCServer(socketPath: socketPath, peerValidator: Self.acceptAnyPeer) { _ in
            Thread.sleep(forTimeInterval: 5.5)
            return slow
        }
        try server.start()
        defer { server.stop() }

        let result = FantasmaIPCClient.send(
            IPCRequest(action: .openSettings),
            socketPath: socketPath,
            peerValidator: Self.acceptAnyPeer
        )
        XCTAssertEqual(result, .success(slow))
    }
}
