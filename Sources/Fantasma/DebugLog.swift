import Foundation

@MainActor
private enum DebugLog {
    static let formatter: DateFormatter = {
        let formatter = DateFormatter()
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
    let sanitized = message
        .replacingOccurrences(of: "\r\n", with: " ")
        .replacingOccurrences(of: "\r", with: " ")
        .replacingOccurrences(of: "\n", with: " ")
    let line = "[\(DebugLog.formatter.string(from: Date()))] \(sanitized)\n"
    let data = Data(line.utf8)
    guard let handle = FileHandle(forWritingAtPath: path) else {
        if !directory.isEmpty {
            try? FileManager.default.createDirectory(
                atPath: directory,
                withIntermediateDirectories: true
            )
        }
        FileManager.default.createFile(atPath: path, contents: data)
        return
    }
    defer { try? handle.close() }
    if (try? handle.seekToEnd()) ?? 0 > maxBytes {
        try? handle.truncate(atOffset: 0)
        try? handle.seek(toOffset: 0)
    }
    try? handle.write(contentsOf: data)
}
