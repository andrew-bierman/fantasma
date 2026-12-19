import Foundation

struct FantasmaVersion: Comparable, CustomStringConvertible, Sendable {
    let major: Int
    let minor: Int
    let patch: Int

    init?(_ raw: String) {
        let value = raw.hasPrefix("v") ? String(raw.dropFirst()) : raw
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let major = Int(parts[0]),
              let minor = Int(parts[1]),
              let patch = Int(parts[2]) else { return nil }
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    var description: String { "\(major).\(minor).\(patch)" }

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

enum UpdateCheckResult: Sendable {
    case current
    case available(UpdateRelease)
}

struct UpdateRelease: Sendable {
    let version: FantasmaVersion
    let archiveURL: URL
    let sha256: String
}

enum UpdateChecker {
    private static let latestReleaseURL = URL(string: "https://api.github.com/repos/andrew-bierman/fantasma/releases/latest")!

    enum CheckError: LocalizedError, Equatable {
        case invalidResponse
        case invalidVersion
        case missingArchive

        var errorDescription: String? {
            switch self {
            case .invalidResponse: "GitHub didn’t return release information."
            case .invalidVersion: "The release version couldn’t be read."
            case .missingArchive: "The release doesn’t have a verifiable Apple silicon download."
            }
        }
    }

    struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
            let digest: String?
        }

        let tag_name: String
        let assets: [Asset]
    }

    static func result(currentVersion: String, release: Release) throws -> UpdateCheckResult {
        guard let current = FantasmaVersion(currentVersion),
              let latest = FantasmaVersion(release.tag_name) else { throw CheckError.invalidVersion }
        guard latest > current else { return .current }
        let archive = "Fantasma-\(latest)-arm64.zip"
        let url = URL(string: "https://github.com/andrew-bierman/fantasma/releases/download/v\(latest)/\(archive)")!
        guard let asset = release.assets.first(where: { $0.name == archive && $0.browser_download_url == url }),
              let digest = asset.digest?.lowercased(), digest.hasPrefix("sha256:") else { throw CheckError.missingArchive }
        let sha256 = String(digest.dropFirst("sha256:".count))
        guard sha256.utf8.count == 64, sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw CheckError.missingArchive
        }
        return .available(UpdateRelease(version: latest, archiveURL: url, sha256: sha256))
    }

    static func check(
        currentVersion: String,
        fetch: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }
    ) async throws -> UpdateCheckResult {
        var request = URLRequest(url: latestReleaseURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Fantasma-update-check", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 8
        let (data, response) = try await fetch(request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
            throw CheckError.invalidResponse
        }
        let release = try JSONDecoder().decode(Release.self, from: data)
        return try result(currentVersion: currentVersion, release: release)
    }
}
