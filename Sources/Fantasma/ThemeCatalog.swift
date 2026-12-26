import Foundation
import GhosttyTheme

/// Finds bundled themes by the names people type. The engine's own lookup is
/// case-sensitive, and its `search("")` returns nothing.
struct ThemeCatalog: Sendable {
    static let bundled = ThemeCatalog(GhosttyThemeCatalog.allThemes)
    /// Used for any name the catalog doesn't have.
    static let fallback = GhosttyThemeDefinition.dracula

    /// Sorted by name.
    let themes: [GhosttyThemeDefinition]
    private let byName: [String: GhosttyThemeDefinition]
    private let byKey: [String: GhosttyThemeDefinition]

    init(_ definitions: [GhosttyThemeDefinition]) {
        themes = definitions.sorted { $0.name < $1.name }
        byName = Dictionary(themes.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        byKey = Dictionary(themes.map { (Self.key($0.name), $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// An exact name wins; otherwise case and extra spaces don't matter.
    func theme(named name: String) -> GhosttyThemeDefinition? {
        byName[name] ?? byKey[Self.key(name)]
    }

    /// What the terminal shows for `name`.
    func resolve(_ name: String) -> GhosttyThemeDefinition {
        theme(named: name) ?? Self.fallback
    }

    /// Themes whose name contains `query`, with names that start with it first.
    func search(_ query: String) -> [GhosttyThemeDefinition] {
        let key = Self.key(query)
        guard !key.isEmpty else { return themes }
        let matches = themes.filter { Self.key($0.name).contains(key) }
        return matches.filter { Self.key($0.name).hasPrefix(key) }
            + matches.filter { !Self.key($0.name).hasPrefix(key) }
    }

    /// Up to three names close to one the catalog doesn't have, best first.
    func suggestions(for name: String) -> [String] {
        let wanted = Self.letters(name)
        guard !wanted.isEmpty else { return [] }
        let limit = max(2, wanted.count / 3)
        let ranked = themes.compactMap { theme -> (distance: Int, extra: Int, name: String)? in
            let candidate = Self.letters(theme.name)
            let extra = abs(candidate.count - wanted.count)
            if String(candidate).contains(String(wanted)) { return (0, extra, theme.name) }
            guard extra <= limit else { return nil }
            let distance = Self.editDistance(wanted, candidate)
            return distance <= limit ? (distance, extra, theme.name) : nil
        }
        return ranked.sorted { $0 < $1 }.prefix(3).map(\.name)
    }

    private static func key(_ name: String) -> String {
        name.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func letters(_ name: String) -> [Character] {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        var previous = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var current = [i + 1]
            for (j, y) in b.enumerated() {
                current.append(min(previous[j + 1] + 1, current[j] + 1, previous[j] + (x == y ? 0 : 1)))
            }
            previous = current
        }
        return previous[b.count]
    }
}
