import Darwin
import Dispatch
import Foundation
import Security

enum IPCAction: String, Codable, Equatable, Sendable {
    case newWindow = "new-window"
    case toggleFloat = "toggle-float"
    case togglePin = "toggle-pin"
    case openSettings = "open-settings"
    case reloadConfig = "reload-config"
    case tileFloat = "tile-float"
    case floatWindow = "float-window"
}

struct IPCFrameOverride: Codable, Equatable, Sendable {
    var x: Int?
    var y: Int?
    var width: Int?
    var height: Int?

    init(x: Int? = nil, y: Int? = nil, width: Int? = nil, height: Int? = nil) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    init?(from state: FloatFrameState) {
        guard state.x != nil || state.y != nil || state.width != nil || state.height != nil else {
            return nil
        }
        self.x = state.x
        self.y = state.y
        self.width = state.width
        self.height = state.height
    }

    func toFloatFrameState() -> FloatFrameState? {
        let validWidth = width.flatMap { $0 > 0 ? $0 : nil }
        let validHeight = height.flatMap { $0 > 0 ? $0 : nil }
        guard x != nil || y != nil || validWidth != nil || validHeight != nil else {
            return nil
        }
        return FloatFrameState(x: x, y: y, width: validWidth, height: validHeight)
    }

    var isEmpty: Bool {
        x == nil && y == nil && width == nil && height == nil
    }
}

struct IPCRequest: Codable, Equatable, Sendable {
    var version: Int
    var action: IPCAction
    var command: String?
    var frame: IPCFrameOverride?

    init(
        version: Int = FantasmaIPC.protocolVersion,
        action: IPCAction,
        command: String? = nil,
        frame: IPCFrameOverride? = nil
    ) {
        self.version = version
        self.action = action
        self.command = command
        self.frame = frame
    }

    func validated() -> Result<IPCRequest, FantasmaIPCError> {
        guard version == FantasmaIPC.protocolVersion else {
            return .failure(.invalidRequest("Unsupported IPC protocol version: \(version)"))
        }
        switch action {
        case .newWindow:
            guard frame == nil else {
                return .failure(.invalidRequest("Frame overrides are only valid for +toggle-float."))
            }
            if let command, command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .failure(.invalidRequest("Command must not be blank."))
            }
        case .toggleFloat:
            guard command == nil else {
                return .failure(.invalidRequest("Command overrides are only valid for +new-window."))
            }
            if let frame {
                if let width = frame.width, width <= 0 {
                    return .failure(.invalidRequest("Frame width must be positive."))
                }
                if let height = frame.height, height <= 0 {
                    return .failure(.invalidRequest("Frame height must be positive."))
                }
                if frame.isEmpty {
                    return .failure(.invalidRequest("Frame override must specify at least one field."))
                }
            }
        case .togglePin, .openSettings, .reloadConfig, .tileFloat, .floatWindow:
            guard command == nil, frame == nil else {
                return .failure(.invalidRequest("Action \(action.rawValue) does not accept extra fields."))
            }
        }
        return .success(self)
    }
}

struct IPCResponse: Codable, Equatable, Sendable {
    var ok: Bool
    var error: String?

    init(ok: Bool, error: String? = nil) {
        self.ok = ok
        self.error = error
    }
}

enum FantasmaIPCError: Error, LocalizedError, Equatable, Sendable {
    case notRunning
    case unauthorized(String)
    case invalidSocketPath(String)
    case alreadyListening
    case invalidRequest(String)
    case protocolError(String)
    case ioError(String)

    var errorDescription: String? {
        switch self {
        case .notRunning:
            return "Fantasma is not running. Launch Fantasma.app first."
        case .unauthorized(let reason):
            return "IPC peer authentication failed: \(reason)"
        case .invalidSocketPath(let reason):
            return "Invalid IPC socket path: \(reason)"
        case .alreadyListening:
            return "Another Fantasma instance is already listening on the IPC socket."
        case .invalidRequest(let reason):
            return "Invalid IPC request: \(reason)"
        case .protocolError(let reason):
            return "IPC protocol error: \(reason)"
        case .ioError(let reason):
            return "IPC I/O error: \(reason)"
        }
    }
}

struct FantasmaIPCPeerIdentity: Equatable, Sendable {
    let uid: uid_t
    let pid: pid_t
    let cdhash: Data?
}

/// Authenticates Unix domain socket peers using the kernel `LOCAL_PEERTOKEN`
/// audit token and `SecCodeCopyGuestWithAttributes` + `SecCodeCheckValidity`.
///
/// - When the current process carries a valid Fantasma Developer ID signature
///   (team `666HGMV2LU`, identifier `com.andrewbierman.fantasma`), peers must
///   satisfy the same Developer ID requirement with no downgrade path.
/// - For ad-hoc signed local/CI builds and `xctest`, peers must be validly
///   signed and match the current process's exact Code Directory hash (`cdhash`).
/// - If the current process's code signature cannot be verified, authentication
///   fails closed.
struct FantasmaIPCPeerAuthenticator: Sendable {
    enum Policy: Equatable, Sendable {
        case developerID
        case sameCodeDirectoryHash(Data)
        case denyAll(String)
    }

    let policy: Policy
    let expectedUID: uid_t

    init(
        policy: Policy = FantasmaIPCPeerAuthenticator.currentProcessPolicy(),
        expectedUID: uid_t = geteuid()
    ) {
        self.policy = policy
        self.expectedUID = expectedUID
    }

    static func developerIDRequirement() -> SecRequirement? {
        var requirement: SecRequirement?
        let status = SecRequirementCreateWithString(
            FantasmaIPC.developerIDRequirementString as CFString,
            [],
            &requirement
        )
        guard status == errSecSuccess else { return nil }
        return requirement
    }

    static func currentProcessPolicy() -> Policy {
        var selfCode: SecCode?
        let selfStatus = SecCodeCopySelf([], &selfCode)
        guard selfStatus == errSecSuccess, let selfCode else {
            return .denyAll("SecCodeCopySelf failed (\(selfStatus)).")
        }

        if let requirement = developerIDRequirement(),
           SecCodeCheckValidity(selfCode, [], requirement) == errSecSuccess {
            return .developerID
        }

        let validityStatus = SecCodeCheckValidity(selfCode, [], nil)
        guard validityStatus == errSecSuccess else {
            return .denyAll("Local process code signature is invalid (\(validityStatus)).")
        }

        guard let cdhash = codeDirectoryHash(of: selfCode), !cdhash.isEmpty else {
            return .denyAll("Local process has no code directory hash.")
        }
        return .sameCodeDirectoryHash(cdhash)
    }

    func authenticate(socketFD: Int32) -> Result<FantasmaIPCPeerIdentity, FantasmaIPCError> {
        var peerUID: uid_t = 0
        var peerGID: gid_t = 0
        guard getpeereid(socketFD, &peerUID, &peerGID) == 0 else {
            return .failure(.unauthorized("Could not read peer credentials (errno \(errno))."))
        }
        guard peerUID == expectedUID else {
            return .failure(.unauthorized("Peer UID \(peerUID) does not match expected UID \(expectedUID)."))
        }

        var token = audit_token_t()
        var tokenLength = socklen_t(MemoryLayout<audit_token_t>.size)
        let optStatus = getsockopt(socketFD, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &tokenLength)
        guard optStatus == 0, Int(tokenLength) == MemoryLayout<audit_token_t>.size else {
            return .failure(.unauthorized("Could not read LOCAL_PEERTOKEN (errno \(errno))."))
        }

        let tokenEUID = uid_t(token.val.1)
        let tokenPID = pid_t(token.val.5)
        guard tokenEUID == expectedUID else {
            return .failure(.unauthorized("Peer audit token EUID \(tokenEUID) does not match expected UID \(expectedUID)."))
        }

        let tokenData = withUnsafeBytes(of: token) { Data($0) }
        let attributes = [kSecGuestAttributeAudit: tokenData] as CFDictionary
        var peerCode: SecCode?
        let copyStatus = SecCodeCopyGuestWithAttributes(nil, attributes, [], &peerCode)
        guard copyStatus == errSecSuccess, let peerCode else {
            return .failure(.unauthorized("Could not resolve peer SecCode (\(copyStatus))."))
        }

        let peerCDHash = Self.codeDirectoryHash(of: peerCode)
        switch policy {
        case .developerID:
            guard let requirement = Self.developerIDRequirement() else {
                return .failure(.unauthorized("Could not compile Developer ID requirement."))
            }
            let status = SecCodeCheckValidity(peerCode, [], requirement)
            guard status == errSecSuccess else {
                return .failure(.unauthorized("Peer does not satisfy Fantasma Developer ID signature (\(status))."))
            }
        case .sameCodeDirectoryHash(let expectedHash):
            guard !expectedHash.isEmpty else {
                return .failure(.unauthorized("Expected code directory hash is empty."))
            }
            let validityStatus = SecCodeCheckValidity(peerCode, [], nil)
            guard validityStatus == errSecSuccess else {
                return .failure(.unauthorized("Peer code signature is invalid (\(validityStatus))."))
            }
            guard let peerCDHash, peerCDHash == expectedHash else {
                return .failure(.unauthorized("Peer code directory hash does not match Fantasma."))
            }
        case .denyAll(let reason):
            return .failure(.unauthorized(reason))
        }

        return .success(FantasmaIPCPeerIdentity(uid: peerUID, pid: tokenPID, cdhash: peerCDHash))
    }

    static func codeDirectoryHash(of code: SecCode) -> Data? {
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess,
              let staticCode else {
            return nil
        }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &info) == errSecSuccess,
              let dictionary = info as? [String: Any],
              let unique = dictionary[kSecCodeInfoUnique as String] as? Data,
              !unique.isEmpty else {
            return nil
        }
        return unique
    }
}

enum FantasmaIPC {
    static let protocolVersion = 1
    static let socketFileName = "ipc.sock"
    static let maxRequestBytes = 16 * 1024
    static let maxResponseBytes = 8 * 1024
    static let maxConcurrentConnections = 8

    static let developerIDRequirementString =
        #"anchor apple generic and identifier "com.andrewbierman.fantasma" and certificate leaf[subject.OU] = "666HGMV2LU" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"#

    static func defaultSocketPath(fileManager: FileManager = .default) -> String {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser
        return base
            .appendingPathComponent("Fantasma", isDirectory: true)
            .appendingPathComponent(socketFileName)
            .path
    }

    static func makeSockAddrUn(path: String) throws -> sockaddr_un {
        guard !path.isEmpty, path.hasPrefix("/") else {
            throw FantasmaIPCError.invalidSocketPath("Socket path must be absolute.")
        }
        let utf8 = Array(path.utf8)
        guard !utf8.contains(0) else {
            throw FantasmaIPCError.invalidSocketPath("Socket path contains a NUL byte.")
        }
        var addr = sockaddr_un()
        let maxPathBytes = MemoryLayout.size(ofValue: addr.sun_path)
        guard utf8.count < maxPathBytes else {
            throw FantasmaIPCError.invalidSocketPath(
                "Socket path exceeds maximum Unix socket length (\(maxPathBytes - 1) bytes)."
            )
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutablePointer(to: &addr.sun_path.0) { dst in
            utf8.withUnsafeBytes { src in
                guard let base = src.baseAddress else { return }
                memcpy(dst, base, utf8.count)
                dst.advanced(by: utf8.count).pointee = 0
            }
        }
        return addr
    }

    static func configureSocket(_ fd: Int32) {
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
    }

    /// Monotonic deadline in `DispatchTime` uptime nanoseconds; nil means no limit.
    static func deadline(afterSeconds seconds: Int) -> UInt64? {
        guard seconds > 0 else { return nil }
        return DispatchTime.now().uptimeNanoseconds + UInt64(seconds) * 1_000_000_000
    }

    private static func setNonBlocking(_ fd: Int32) {
        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0, flags & O_NONBLOCK == 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
    }

    /// Waits until `fd` is ready. Returns nil when ready, otherwise an errno value.
    private static func waitUntilReady(_ fd: Int32, events: Int32, deadline: UInt64?) -> Int32? {
        while true {
            var timeoutMilliseconds: Int32 = -1
            if let deadline {
                let now = DispatchTime.now().uptimeNanoseconds
                guard now < deadline else { return ETIMEDOUT }
                let milliseconds = (deadline - now + 999_999) / 1_000_000
                timeoutMilliseconds = Int32(clamping: milliseconds)
            }
            var descriptor = pollfd(fd: fd, events: Int16(events), revents: 0)
            let ready = Darwin.poll(&descriptor, 1, timeoutMilliseconds)
            if ready > 0 { return nil }
            if ready < 0 {
                let err = errno
                if err != EINTR { return err }
            }
        }
    }

    static func prepareSocketDirectory(for socketPath: String) throws {
        _ = try makeSockAddrUn(path: socketPath)
        let dirPath = (socketPath as NSString).deletingLastPathComponent
        guard !dirPath.isEmpty, dirPath != "/" else {
            throw FantasmaIPCError.invalidSocketPath("Socket directory is invalid.")
        }

        var dirStat = stat()
        if lstat(dirPath, &dirStat) != 0 {
            guard errno == ENOENT else {
                throw FantasmaIPCError.invalidSocketPath("Cannot inspect socket directory (errno \(errno)).")
            }
            do {
                try FileManager.default.createDirectory(
                    atPath: dirPath,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
            } catch {
                throw FantasmaIPCError.invalidSocketPath("Cannot create socket directory: \(error.localizedDescription)")
            }
            guard lstat(dirPath, &dirStat) == 0 else {
                throw FantasmaIPCError.invalidSocketPath("Cannot stat created socket directory (errno \(errno)).")
            }
        }

        guard (dirStat.st_mode & S_IFMT) == S_IFDIR else {
            throw FantasmaIPCError.invalidSocketPath("Socket parent directory must be a real directory, not a symlink or file.")
        }
        let expectedUID = geteuid()
        guard dirStat.st_uid == expectedUID else {
            throw FantasmaIPCError.invalidSocketPath("Socket parent directory is not owned by the current user.")
        }
        if (dirStat.st_mode & 0o777) != 0o700 {
            guard chmod(dirPath, 0o700) == 0 else {
                throw FantasmaIPCError.invalidSocketPath("Failed to set 0700 permissions on socket directory (errno \(errno)).")
            }
        }
    }

    static func validateClientSocketPath(_ socketPath: String) throws {
        _ = try makeSockAddrUn(path: socketPath)
        let dirPath = (socketPath as NSString).deletingLastPathComponent
        var dirStat = stat()
        if lstat(dirPath, &dirStat) != 0 {
            if errno == ENOENT {
                throw FantasmaIPCError.notRunning
            }
            throw FantasmaIPCError.invalidSocketPath("Cannot inspect socket directory (errno \(errno)).")
        }
        guard (dirStat.st_mode & S_IFMT) == S_IFDIR else {
            throw FantasmaIPCError.invalidSocketPath("Socket parent directory must be a real directory.")
        }
        let expectedUID = geteuid()
        guard dirStat.st_uid == expectedUID else {
            throw FantasmaIPCError.unauthorized("Socket directory is owned by UID \(dirStat.st_uid).")
        }
        guard (dirStat.st_mode & 0o022) == 0 else {
            throw FantasmaIPCError.unauthorized("Socket directory has unsafe group/other write permissions.")
        }

        var sockStat = stat()
        if lstat(socketPath, &sockStat) != 0 {
            if errno == ENOENT {
                throw FantasmaIPCError.notRunning
            }
            throw FantasmaIPCError.invalidSocketPath("Cannot inspect socket path (errno \(errno)).")
        }
        guard (sockStat.st_mode & S_IFMT) == S_IFSOCK else {
            throw FantasmaIPCError.invalidSocketPath("IPC path is not a Unix domain socket.")
        }
        guard sockStat.st_uid == expectedUID else {
            throw FantasmaIPCError.unauthorized("IPC socket is owned by UID \(sockStat.st_uid).")
        }
    }

    /// Writes all of `data` before `deadline`. Returns nil on success, otherwise an errno value.
    static func writeAll(_ data: Data, to fd: Int32, deadline: UInt64?) -> Int32? {
        setNonBlocking(fd)
        return data.withUnsafeBytes { rawBuffer -> Int32? in
            guard let base = rawBuffer.baseAddress else { return nil }
            var offset = 0
            while offset < rawBuffer.count {
                let written = Darwin.write(fd, base.advanced(by: offset), rawBuffer.count - offset)
                if written > 0 {
                    offset += written
                    continue
                }
                let err = written < 0 ? errno : EIO
                if err == EINTR {
                    continue
                }
                guard err == EAGAIN else { return err }
                if let waitError = waitUntilReady(fd, events: POLLOUT, deadline: deadline) {
                    return waitError
                }
            }
            return nil
        }
    }

    enum LineReadResult {
        case data(Data)
        case tooLarge
        case ioError(Int32)
    }

    /// Reads one line. `deadline` bounds the whole line, not each `read()`, so a
    /// peer trickling bytes cannot extend it.
    static func readLine(from fd: Int32, maxBytes: Int, deadline: UInt64?) -> LineReadResult {
        setNonBlocking(fd)
        var collected = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while true {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count > 0 {
                if let newlineIndex = buffer[0..<count].firstIndex(of: 0x0A) {
                    let needed = newlineIndex
                    if collected.count + needed > maxBytes {
                        return .tooLarge
                    }
                    if needed > 0 {
                        collected.append(contentsOf: buffer[0..<needed])
                    }
                    return .data(collected)
                }
                if collected.count + count > maxBytes {
                    return .tooLarge
                }
                collected.append(contentsOf: buffer[0..<count])
                continue
            }
            if count == 0 {
                return .data(collected)
            }
            let err = errno
            if err == EINTR {
                continue
            }
            guard err == EAGAIN else { return .ioError(err) }
            if let waitError = waitUntilReady(fd, events: POLLIN, deadline: deadline) {
                return .ioError(waitError)
            }
        }
    }
}

final class FantasmaIPCServer: @unchecked Sendable {
    typealias RequestHandler = @Sendable (IPCRequest) -> IPCResponse
    typealias PeerValidator = @Sendable (Int32) -> Result<FantasmaIPCPeerIdentity, FantasmaIPCError>

    private struct BoundSocketIdentity {
        let dev: dev_t
        let ino: ino_t
    }

    let socketPath: String
    private let peerValidator: PeerValidator
    private let ioTimeoutSeconds: Int
    private let handler: RequestHandler

    private let acceptQueue = DispatchQueue(label: "com.andrewbierman.fantasma.ipc.accept", qos: .userInitiated)
    private let workerQueue = DispatchQueue(
        label: "com.andrewbierman.fantasma.ipc.worker",
        qos: .userInitiated,
        attributes: .concurrent
    )
    private let concurrencyLimit = DispatchSemaphore(value: FantasmaIPC.maxConcurrentConnections)
    /// Held for all of `start()` and `stop()` so they never interleave.
    private let stateLock = NSLock()
    private var readSource: DispatchSourceRead?
    private var boundIdentity: BoundSocketIdentity?

    init(
        socketPath: String = FantasmaIPC.defaultSocketPath(),
        authenticator: FantasmaIPCPeerAuthenticator = .init(),
        ioTimeoutSeconds: Int = 2,
        handler: @escaping RequestHandler
    ) {
        self.socketPath = socketPath
        self.peerValidator = { authenticator.authenticate(socketFD: $0) }
        self.ioTimeoutSeconds = ioTimeoutSeconds
        self.handler = handler
    }

    init(
        socketPath: String,
        peerValidator: @escaping PeerValidator,
        ioTimeoutSeconds: Int = 2,
        handler: @escaping RequestHandler
    ) {
        self.socketPath = socketPath
        self.peerValidator = peerValidator
        self.ioTimeoutSeconds = ioTimeoutSeconds
        self.handler = handler
    }

    deinit {
        stop()
    }

    func start() throws {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard readSource == nil else { return }

        try FantasmaIPC.prepareSocketDirectory(for: socketPath)
        let startupLockFD = try acquireStartupLock()
        defer {
            // Unlock explicitly: a concurrently forked child may still share this descriptor.
            _ = flock(startupLockFD, LOCK_UN)
            Darwin.close(startupLockFD)
        }
        try removeStaleSocketIfSafe()

        var addr = try FantasmaIPC.makeSockAddrUn(path: socketPath)
        let listenFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard listenFD >= 0 else {
            throw FantasmaIPCError.ioError("Failed to create Unix socket (errno \(errno)).")
        }
        FantasmaIPC.configureSocket(listenFD)

        var bound = false
        defer {
            if !bound {
                Darwin.close(listenFD)
            }
        }

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(listenFD, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            let err = errno
            if err == EADDRINUSE {
                throw FantasmaIPCError.alreadyListening
            }
            throw FantasmaIPCError.ioError("Failed to bind IPC socket at \(socketPath) (errno \(err)).")
        }

        guard chmod(socketPath, 0o600) == 0 else {
            let err = errno
            _ = unlink(socketPath)
            throw FantasmaIPCError.ioError("Failed to set 0600 permissions on IPC socket (errno \(err)).")
        }

        var boundStat = stat()
        guard lstat(socketPath, &boundStat) == 0,
              (boundStat.st_mode & S_IFMT) == S_IFSOCK else {
            let err = errno
            _ = unlink(socketPath)
            throw FantasmaIPCError.ioError("Failed to verify bound IPC socket (errno \(err)).")
        }

        guard Darwin.listen(listenFD, 16) == 0 else {
            let err = errno
            _ = unlink(socketPath)
            throw FantasmaIPCError.ioError("Failed to listen on IPC socket (errno \(err)).")
        }

        let flags = fcntl(listenFD, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(listenFD, F_SETFL, flags | O_NONBLOCK)
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: listenFD, queue: acceptQueue)
        source.setEventHandler { [weak self] in
            self?.drainPendingConnections(listenFD: listenFD)
        }
        source.setCancelHandler {
            Darwin.close(listenFD)
        }

        readSource = source
        boundIdentity = BoundSocketIdentity(dev: boundStat.st_dev, ino: boundStat.st_ino)
        bound = true
        source.resume()
    }

    func stop() {
        stateLock.lock()
        defer { stateLock.unlock() }

        // Unlink while still listening: once the listener closes, another instance
        // may treat the path as stale and bind its own socket there.
        if let boundIdentity {
            unlinkOwnedSocket(boundIdentity)
        }
        boundIdentity = nil
        readSource?.cancel()
        readSource = nil
    }

    /// Serializes startup across processes. A socket that is bound but not yet
    /// listening refuses connections exactly like a stale one, so without this
    /// lock two starting instances can unlink each other's socket.
    private func acquireStartupLock() throws -> Int32 {
        let fd = open(socketPath + ".lock", O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else {
            let err = errno
            throw FantasmaIPCError.ioError("Failed to open IPC startup lock (errno \(err)).")
        }
        // Normally held for a few syscalls. Wait briefly so `.alreadyListening` means the
        // other instance can take requests, but never hang on a suspended one.
        let deadline = FantasmaIPC.deadline(afterSeconds: 1) ?? 0
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let err = errno
            if err == EINTR { continue }
            if err == EWOULDBLOCK, DispatchTime.now().uptimeNanoseconds < deadline {
                usleep(10_000)
                continue
            }
            Darwin.close(fd)
            if err == EWOULDBLOCK {
                throw FantasmaIPCError.alreadyListening
            }
            throw FantasmaIPCError.ioError("Failed to lock IPC startup (errno \(err)).")
        }
        return fd
    }

    private func unlinkOwnedSocket(_ identity: BoundSocketIdentity) {
        var current = stat()
        guard lstat(socketPath, &current) == 0,
              (current.st_mode & S_IFMT) == S_IFSOCK,
              current.st_dev == identity.dev,
              current.st_ino == identity.ino else {
            return
        }
        _ = unlink(socketPath)
    }

    private func removeStaleSocketIfSafe() throws {
        var existing = stat()
        if lstat(socketPath, &existing) != 0 {
            if errno == ENOENT {
                return
            }
            throw FantasmaIPCError.invalidSocketPath("Cannot inspect existing socket path (errno \(errno)).")
        }
        guard (existing.st_mode & S_IFMT) == S_IFSOCK else {
            throw FantasmaIPCError.invalidSocketPath("Refusing to replace non-socket file at \(socketPath).")
        }
        guard existing.st_uid == geteuid() else {
            throw FantasmaIPCError.unauthorized("Refusing to replace IPC socket owned by UID \(existing.st_uid).")
        }

        var addr = try FantasmaIPC.makeSockAddrUn(path: socketPath)
        let probeFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard probeFD >= 0 else {
            throw FantasmaIPCError.ioError("Failed to create probe socket (errno \(errno)).")
        }
        defer { Darwin.close(probeFD) }
        FantasmaIPC.configureSocket(probeFD)

        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(probeFD, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if connectResult == 0 {
            throw FantasmaIPCError.alreadyListening
        }
        let connectErr = errno
        guard connectErr == ECONNREFUSED || connectErr == ENOENT else {
            throw FantasmaIPCError.ioError("Existing IPC socket could not be probed safely (errno \(connectErr)).")
        }
        guard unlink(socketPath) == 0 || errno == ENOENT else {
            throw FantasmaIPCError.ioError("Failed to remove stale IPC socket (errno \(errno)).")
        }
    }

    private func drainPendingConnections(listenFD: Int32) {
        while true {
            let clientFD = Darwin.accept(listenFD, nil, nil)
            if clientFD < 0 {
                if errno == EINTR { continue }
                break
            }

            FantasmaIPC.configureSocket(clientFD)

            if concurrencyLimit.wait(timeout: .now()) != .success {
                sendResponse(
                    IPCResponse(ok: false, error: "Too many concurrent IPC requests."),
                    to: clientFD
                )
                Darwin.close(clientFD)
                continue
            }

            // Capture the semaphore itself: if the server is released mid-request, a
            // skipped signal would make libdispatch trap when the semaphore is freed.
            workerQueue.async { [weak self, concurrencyLimit] in
                defer {
                    Darwin.close(clientFD)
                    concurrencyLimit.signal()
                }
                self?.handleClient(fd: clientFD)
            }
        }
    }

    private func handleClient(fd: Int32) {
        // Authenticate the peer via kernel audit token BEFORE reading payload bytes.
        switch peerValidator(fd) {
        case .failure:
            sendResponse(IPCResponse(ok: false, error: "Unauthorized IPC peer."), to: fd)
            return
        case .success:
            break
        }

        let payloadData: Data
        let readDeadline = FantasmaIPC.deadline(afterSeconds: ioTimeoutSeconds)
        switch FantasmaIPC.readLine(from: fd, maxBytes: FantasmaIPC.maxRequestBytes, deadline: readDeadline) {
        case .tooLarge:
            sendResponse(IPCResponse(ok: false, error: "IPC request exceeds maximum size."), to: fd)
            return
        case .ioError:
            sendResponse(IPCResponse(ok: false, error: "Failed to read IPC request."), to: fd)
            return
        case .data(let data):
            guard !data.isEmpty else {
                sendResponse(IPCResponse(ok: false, error: "Empty IPC request."), to: fd)
                return
            }
            payloadData = data
        }

        let decoded: IPCRequest
        do {
            decoded = try JSONDecoder().decode(IPCRequest.self, from: payloadData)
        } catch {
            sendResponse(IPCResponse(ok: false, error: "Malformed IPC request."), to: fd)
            return
        }

        let validated: IPCRequest
        switch decoded.validated() {
        case .failure(let error):
            sendResponse(IPCResponse(ok: false, error: error.localizedDescription), to: fd)
            return
        case .success(let request):
            validated = request
        }

        let response = handler(validated)
        sendResponse(response, to: fd)
    }

    private func sendResponse(_ response: IPCResponse, to fd: Int32) {
        guard var encoded = try? JSONEncoder().encode(response) else { return }
        encoded.append(0x0A)
        _ = FantasmaIPC.writeAll(encoded, to: fd, deadline: FantasmaIPC.deadline(afterSeconds: ioTimeoutSeconds))
        _ = Darwin.shutdown(fd, SHUT_WR)
    }
}

enum FantasmaIPCClient {
    /// Longer than the server's worst case (2 s read + 5 s handler + 2 s write), so
    /// the server's own timeout error arrives before the client gives up.
    static let defaultTimeoutSeconds = 10

    static func send(
        _ request: IPCRequest,
        socketPath: String = FantasmaIPC.defaultSocketPath(),
        authenticator: FantasmaIPCPeerAuthenticator = .init(),
        timeoutSeconds: Int = FantasmaIPCClient.defaultTimeoutSeconds
    ) -> Result<IPCResponse, FantasmaIPCError> {
        send(
            request,
            socketPath: socketPath,
            peerValidator: { authenticator.authenticate(socketFD: $0) },
            timeoutSeconds: timeoutSeconds
        )
    }

    static func send(
        _ request: IPCRequest,
        socketPath: String,
        peerValidator: (Int32) -> Result<FantasmaIPCPeerIdentity, FantasmaIPCError>,
        timeoutSeconds: Int = FantasmaIPCClient.defaultTimeoutSeconds
    ) -> Result<IPCResponse, FantasmaIPCError> {
        switch request.validated() {
        case .failure(let error):
            return .failure(error)
        case .success:
            break
        }

        do {
            try FantasmaIPC.validateClientSocketPath(socketPath)
        } catch let error as FantasmaIPCError {
            return .failure(error)
        } catch {
            return .failure(.ioError(error.localizedDescription))
        }

        let addr: sockaddr_un
        do {
            addr = try FantasmaIPC.makeSockAddrUn(path: socketPath)
        } catch let error as FantasmaIPCError {
            return .failure(error)
        } catch {
            return .failure(.invalidSocketPath(error.localizedDescription))
        }

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            return .failure(.ioError("Failed to create client socket (errno \(errno))."))
        }
        defer { Darwin.close(fd) }
        FantasmaIPC.configureSocket(fd)

        var mutableAddr = addr
        let connectResult = withUnsafePointer(to: &mutableAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if connectResult != 0 {
            let err = errno
            if err == ENOENT || err == ECONNREFUSED {
                return .failure(.notRunning)
            }
            return .failure(.ioError("Failed to connect to Fantasma IPC socket (errno \(err))."))
        }

        // Authenticate the listening server BEFORE transmitting any request payload
        // so a rogue local socket cannot snoop `-e` / `--command` arguments.
        switch peerValidator(fd) {
        case .failure(let error):
            return .failure(error)
        case .success:
            break
        }

        var encoded: Data
        do {
            encoded = try JSONEncoder().encode(request)
        } catch {
            return .failure(.protocolError("Failed to encode IPC request: \(error.localizedDescription)"))
        }
        encoded.append(0x0A)
        guard encoded.count - 1 <= FantasmaIPC.maxRequestBytes else {
            return .failure(.invalidRequest("IPC request exceeds maximum size."))
        }
        let deadline = FantasmaIPC.deadline(afterSeconds: timeoutSeconds)
        if let writeError = FantasmaIPC.writeAll(encoded, to: fd, deadline: deadline) {
            // The server may reject (unauthorized, too busy) and close before reading
            // the request. Its response is still buffered here, so report that instead.
            if writeError == EPIPE || writeError == ECONNRESET,
               case .data(let data) = FantasmaIPC.readLine(
                   from: fd,
                   maxBytes: FantasmaIPC.maxResponseBytes,
                   deadline: deadline
               ),
               let response = try? JSONDecoder().decode(IPCResponse.self, from: data),
               !response.ok {
                return .success(response)
            }
            return .failure(.ioError("Failed to send IPC request (errno \(writeError))."))
        }
        _ = Darwin.shutdown(fd, SHUT_WR)

        switch FantasmaIPC.readLine(from: fd, maxBytes: FantasmaIPC.maxResponseBytes, deadline: deadline) {
        case .tooLarge:
            return .failure(.protocolError("IPC response exceeded maximum size."))
        case .ioError(let err):
            return .failure(.ioError("Failed to read IPC response (errno \(err))."))
        case .data(let data):
            guard !data.isEmpty else {
                return .failure(.protocolError("Fantasma closed the IPC connection without a response."))
            }
            do {
                let response = try JSONDecoder().decode(IPCResponse.self, from: data)
                return .success(response)
            } catch {
                return .failure(.protocolError("Malformed IPC response from Fantasma."))
            }
        }
    }
}
