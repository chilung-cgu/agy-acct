import Foundation

public struct ReleaseInfo: Sendable, Equatable {
    public let tag: String
    public let url: URL

    public init(tag: String, url: URL) {
        self.tag = tag
        self.url = url
    }
}

public enum UpdateChecker {
    public static let latestReleaseAPI = URL(string: "https://api.github.com/repos/chilung-cgu/agy-acct/releases/latest")!
    public static let releasesPageURL = URL(string: "https://github.com/chilung-cgu/agy-acct/releases")!

    private struct GitHubReleasePayload: Decodable {
        let tagName: String
        let htmlURL: String

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
        }
    }

    public static func isNewer(_ remote: String, than local: String) -> Bool {
        guard let remoteParts = parseSemver(remote),
              let localParts = parseSemver(local)
        else {
            return false
        }
        let maxCount = max(remoteParts.count, localParts.count)
        for i in 0 ..< maxCount {
            let r = i < remoteParts.count ? remoteParts[i] : 0
            let l = i < localParts.count ? localParts[i] : 0
            if r != l {
                return r > l
            }
        }
        return false
    }

    private static func parseSemver(_ raw: String) -> [Int]? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        if let dash = trimmed.firstIndex(of: "-") {
            trimmed = String(trimmed[..<dash])
        }
        guard !trimmed.isEmpty else { return nil }
        let pieces = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        var nums: [Int] = []
        for p in pieces {
            guard let val = Int(p), val >= 0 else { return nil }
            nums.append(val)
        }
        return nums.isEmpty ? nil : nums
    }

    public static func fetchLatest() async throws -> ReleaseInfo {
        var req = URLRequest(url: latestReleaseAPI, timeoutInterval: 10)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("AgyAcct", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200 ... 299).contains(http.statusCode) {
            throw NSError(
                domain: "AgyAcctUpdate",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "GitHub release check failed (HTTP \(http.statusCode))"]
            )
        }
        let decoded = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
        guard let url = URL(string: decoded.htmlURL) else {
            throw URLError(.badURL)
        }
        return ReleaseInfo(tag: decoded.tagName, url: url)
    }
}
