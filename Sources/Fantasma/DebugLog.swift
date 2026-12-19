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
func fantasmaLog(_ message: String) {
    let directory = NSHomeDirectory() + "/Library/Logs"
    let path = directory + "/fantasma.log"
    let line = "[\(DebugLog.formatter.string(from: Date()))] \(message)\n"
    let data = Data(line.utf8)
    guard let handle = FileHandle(forWritingAtPath: path) else {
        try? FileManager.default.createDirectory(
            atPath: directory,
            withIntermediateDirectories: true
        )
        FileManager.default.createFile(atPath: path, contents: data)
        return
    }
    defer { try? handle.close() }
    if (try? handle.seekToEnd()) ?? 0 > 1_000_000 {
        try? handle.truncate(atOffset: 0)
        try? handle.seek(toOffset: 0)
    }
    try? handle.write(contentsOf: data)
}
