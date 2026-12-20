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
            var addr = try FantasmaIPC.makeSockAddrUn(path: socketPath)
            let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            XCTAssertGreaterThanOrEqual(fd, 0)
            defer { Darwin.close(fd) }
            FantasmaIPC.configureSocket(fd, timeoutSeconds: 5)
            let rc = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            XCTAssertEqual(rc, 0)
            XCTAssertTrue(FantasmaIPC.writeAll(bytes, to: fd))
            _ = Darwin.shutdown(fd, SHUT_WR)
            switch FantasmaIPC.readLine(from: fd, maxBytes: FantasmaIPC.maxResponseBytes) {
            case .data(let data):
                return try JSONDecoder().decode(IPCResponse.self, from: data)
            default:
                throw FantasmaIPCError.protocolError("Unexpected read result")
            }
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
}
