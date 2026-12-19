import Darwin
import Foundation

/// Tracks the working directory each live terminal surface last reported
/// (OSC 7, delivered by libghostty's `TerminalSurfacePwdDelegate`) and
/// which surface was most recently active, so a newly spawned shell — the
/// float on its next summon and every new normal window — starts where the
/// user last was instead of always at home.
///
/// Pure value type: the app layer owns one instance and feeds it from the
/// surface's working-directory callback and key-window changes. Surfaces
/// are identified by `ObjectIdentifier`, which stays stable for the life
/// of the surface and never collides across windows.
struct LastWorkingDirectory {
    /// Spawned shells land here when nothing better is known; matches the
    /// pre-feature behaviour of always spawning at `NSHomeDirectory()`.
    let fallback: String

    private var directories: [ObjectIdentifier: String] = [:]
    private var active: ObjectIdentifier?
    /// Last directory reported by an active surface, retained across surface
    /// teardown (e.g. float hide under `clear_on_open = true`) so the next
    /// summon still inherits where the user last was.
    private var lastKnown: String?

    init(fallback: String = NSHomeDirectory()) {
        self.fallback = fallback
    }

    /// A surface emitted OSC 7. Only real filesystem paths are kept: the
    /// shell integration reports a decoded path, but anything else (a raw
    /// file:// URL, an empty string, embedded NUL bytes, or root-equivalent
    /// paths like `/`, `//`, `/.`, `/..`, `/a/..`) is unusable for spawning and
    /// would poison every later summon, so it is dropped here.
    mutating func record(_ surface: ObjectIdentifier, directory: String) {
        guard directory.hasPrefix("/"),
              !directory.contains("\0"),
              !Self.resolvesToRoot(directory) else {
            return
        }
        directories[surface] = directory
        if active == surface {
            lastKnown = directory
        }
    }

    private static func resolvesToRoot(_ path: String) -> Bool {
        var components: [Substring] = []
        for component in path.split(separator: "/") {
            if component == "." {
                continue
            }
            if component == ".." {
                if !components.isEmpty {
                    components.removeLast()
                }
                continue
            }
            components.append(component)
        }
        return components.isEmpty
    }

    /// Marks a surface active (its window became key, or the float was
    /// summoned); its last reported directory is what new shells inherit.
    mutating func activate(_ surface: ObjectIdentifier) {
        active = surface
        if let directory = directories[surface] {
            lastKnown = directory
        }
    }

    /// Forgets a dead surface so its identifier and path are not retained
    /// for the rest of the process, while keeping `lastKnown` for the next
    /// summon if this surface was active.
    mutating func remove(_ surface: ObjectIdentifier) {
        if active == surface {
            if let directory = directories[surface] {
                lastKnown = directory
            }
            active = nil
        }
        directories[surface] = nil
    }

    /// The directory of the most recently active live surface, if it reported
    /// one. Tests and app code both read through `spawnDirectory`.
    var current: String? {
        active.flatMap { directories[$0] }
    }

    /// Where the next shell should spawn: the active surface's directory
    /// when it still exists and is searchable on disk, else the last known
    /// active directory (preserved across float teardown under
    /// `clear_on_open`), else the fallback.
    func spawnDirectory(fileManager: FileManager = .default) -> String {
        for candidate in [current, lastKnown].compactMap({ $0 }) {
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: candidate, isDirectory: &isDirectory),
               isDirectory.boolValue,
               Darwin.access(candidate, X_OK) == 0 {
                return candidate
            }
        }
        return fallback
    }
}
