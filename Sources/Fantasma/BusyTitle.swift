import Darwin
import Foundation

/// Busy-state window titles for normal windows, ported from justty's
/// TerminalSession (github.com/0x96f/justty): the pty's foreground process
/// group pid (tcgetpgrp) is polled against the login shell's pid — while a
/// foreground command runs the title shows its basename, when idle it shows
/// the shell's directory. The pure policy lives here so tests can drive it
/// without a live pty; only NormalWindowController ever calls it. The
/// overlay float's title ("fantasma-float") is yabai-matched and must
/// never change.
enum BusyTitle {
    /// Justty's cadence: fast enough to feel immediate, slow enough to
    /// stay off the hot path.
    static let pollInterval: TimeInterval = 0.5

    /// Title before anything is known about the shell.
    static let idleTitle = "fantasma"

    /// Pure busy policy: is a foreground command running (as opposed to
    /// the login shell), and the shell pid this sample locks. Once
    /// identified, process identity stays locked for the lifetime of the
    /// window so a nested child shell sharing the login shell's basename
    /// (e.g. `zsh` inside `zsh`) is still recognized as a running command
    /// instead of re-locking as idle. Before the shell pid is observed,
    /// the `/bin/sh -c 'exec <shell> -l'` wrapper Fantasma launches
    /// through is ignored rather than shown as a running command.
    static func hasRunningCommand(
        foregroundPid: pid_t?,
        foregroundName: String?,
        shellName: String,
        shellPid: pid_t?
    ) -> (isBusy: Bool, lockedShellPid: pid_t?) {
        guard let foregroundPid else {
            return (false, shellPid)
        }
        if let shellPid {
            let isShell = foregroundPid == shellPid
            return (!isShell, shellPid)
        }
        if foregroundName == shellName {
            return (false, foregroundPid)
        }
        let isBusy = foregroundName != nil && foregroundName != "sh"
        return (isBusy, nil)
    }

    /// Window title for one sample: "fantasma — vim" while a command runs,
    /// "fantasma — ~/code" at the prompt. Titles sent by programs are ignored.
    static func displayTitle(isBusy: Bool, foregroundName: String?, directory: String? = nil) -> String {
        if isBusy, let foregroundName, !foregroundName.isEmpty {
            return "\(idleTitle) — \(foregroundName)"
        }
        guard let directory, !directory.isEmpty else { return idleTitle }
        return "\(idleTitle) — \((directory as NSString).abbreviatingWithTildeInPath)"
    }

    /// Basename of a pid's executable: proc_pidpath first (full path, so
    /// names past the 15-char process-name clamp survive), proc_name as
    /// fallback.
    static func processName(for pid: pid_t) -> String? {
        // PROC_PIDPATHINFO_MAXSIZE (libproc.h): the #define is not
        // imported into Swift, so spell out its documented value.
        let pidPathBufferSize = 4_096
        var path = [CChar](repeating: 0, count: pidPathBufferSize)
        if proc_pidpath(pid, &path, UInt32(pidPathBufferSize)) > 0 {
            let basename = (string(from: path) as NSString).lastPathComponent
            if !basename.isEmpty {
                return basename
            }
        }
        return fallbackProcessName(for: pid)
    }

    /// Fallback executable name via `proc_name` when `proc_pidpath` is
    /// unavailable. Sizes the buffer to `2 * MAXCOMLEN + 1` so macOS returns
    /// the full `p_name` (up to `2 * MAXCOMLEN` bytes plus NUL) instead of
    /// truncating to `p_comm` (`MAXCOMLEN`).
    internal static func fallbackProcessName(for pid: pid_t) -> String? {
        let bufferSize = Int(MAXCOMLEN) * 2 + 1
        var name = [CChar](repeating: 0, count: bufferSize)
        guard proc_name(pid, &name, UInt32(bufferSize)) > 0 else { return nil }
        let resolved = string(from: name)
        return resolved.isEmpty ? nil : resolved
    }

    /// Null-terminated CChar buffer → String, without the deprecated
    /// array-targeted String(cString:) initializer.
    private static func string(from buffer: [CChar]) -> String {
        let bytes = buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
