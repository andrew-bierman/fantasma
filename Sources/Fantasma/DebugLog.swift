import Darwin
import Foundation

@MainActor
private enum DebugLog {
    static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()
}

/// One-line-per-transition log for diagnosing summon/focus timing issues.
/// ~/Library/Logs/fantasma.log, truncated at 1 MB so it stays bounded.
@MainActor
func fantasmaLog(
    _ message: String,
    logPath: String? = nil,
    maxBytes: UInt64 = 1_000_000
) {
    let path = logPath ?? (NSHomeDirectory() + "/Library/Logs/fantasma.log")
    let directory = (path as NSString).deletingLastPathComponent
    if !directory.isEmpty {
        try? FileManager.default.createDirectory(
            atPath: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    let fd = path.withCString { cPath in
        Darwin.open(
            cPath,
            O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK,
            mode_t(0o600)
        )
    }
    guard fd >= 0 else { return }
    defer { _ = Darwin.close(fd) }

    var st: Darwin.stat = .init()
    guard Darwin.fstat(fd, &st) == 0,
          (UInt32(st.st_mode) & UInt32(S_IFMT)) == UInt32(S_IFREG) else {
        return
    }

    if (UInt32(st.st_mode) & 0o777) != 0o600 {
        _ = Darwin.fchmod(fd, mode_t(0o600))
    }

    if st.st_size > 0, UInt64(st.st_size) > maxBytes {
        _ = Darwin.ftruncate(fd, 0)
    }

    let sanitized = message
        .replacingOccurrences(of: "\r\n", with: " ")
        .replacingOccurrences(of: "\r", with: " ")
        .replacingOccurrences(of: "\n", with: " ")
    let line = "[\(DebugLog.formatter.string(from: Date()))] \(sanitized)\n"
    let data = Data(line.utf8)

    data.withUnsafeBytes { rawBuffer in
        guard let base = rawBuffer.baseAddress else { return }
        var written = 0
        while written < rawBuffer.count {
            let result = Darwin.write(fd, base.advanced(by: written), rawBuffer.count - written)
            if result > 0 {
                written += result
            } else if result < 0 && errno == EINTR {
                continue
            } else {
                break
            }
        }
    }
}
