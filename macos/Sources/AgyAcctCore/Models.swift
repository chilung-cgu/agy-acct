import Foundation

public struct AccountItem: Sendable, Codable, Equatable, Identifiable {
    public var id: String { alias }
    public let alias: String
    public let email: String
    public let updatedAt: String?
    public let updatedDisplay: String
    public let rtHash: String
    public let active: Bool
    public let activeExact: Bool

    public init(
        alias: String,
        email: String,
        updatedAt: String? = nil,
        updatedDisplay: String,
        rtHash: String,
        active: Bool,
        activeExact: Bool
    ) {
        self.alias = alias
        self.email = email
        self.updatedAt = updatedAt
        self.updatedDisplay = updatedDisplay
        self.rtHash = rtHash
        self.active = active
        self.activeExact = activeExact
    }

    enum CodingKeys: String, CodingKey {
        case alias
        case email
        case updatedAt = "updated_at"
        case updatedDisplay = "updated_display"
        case rtHash = "rt_hash"
        case active
        case activeExact = "active_exact"
    }
}

public struct HostStatus: Sendable, Codable, Equatable, Identifiable {
    public var id: String { host }
    public let host: String
    public let hostname: String?
    public let os: String?
    public let sshTarget: String?
    public let reachable: Bool
    public let activeEmail: String?
    public let rtHash: String
    public let kcEmail: String?
    public let kcHash: String?
    public let kcError: String?
    public let cliEmail: String?
    public let cliHash: String?
    public let app2Email: String?
    public let app2Hash: String?
    public let app2Runtime: String
    public let app2UiEmail: String?
    public let app2Pids: [Int]
    public let savedAlias: String?
    public let savedRtHash: String?
    public let canUpdateSaved: Bool
    public let warnings: [String]
    public let notes: [String]
    public let stalePreserved: Bool

    public init(
        host: String,
        hostname: String? = nil,
        os: String? = nil,
        sshTarget: String? = nil,
        reachable: Bool = true,
        activeEmail: String? = nil,
        rtHash: String = "-",
        kcEmail: String? = nil,
        kcHash: String? = nil,
        kcError: String? = nil,
        cliEmail: String? = nil,
        cliHash: String? = nil,
        app2Email: String? = nil,
        app2Hash: String? = nil,
        app2Runtime: String = "",
        app2UiEmail: String? = nil,
        app2Pids: [Int] = [],
        savedAlias: String? = nil,
        savedRtHash: String? = nil,
        canUpdateSaved: Bool = false,
        warnings: [String] = [],
        notes: [String] = [],
        stalePreserved: Bool = false
    ) {
        self.host = host
        self.hostname = hostname
        self.os = os
        self.sshTarget = sshTarget
        self.reachable = reachable
        self.activeEmail = activeEmail
        self.rtHash = rtHash
        self.kcEmail = kcEmail
        self.kcHash = kcHash
        self.kcError = kcError
        self.cliEmail = cliEmail
        self.cliHash = cliHash
        self.app2Email = app2Email
        self.app2Hash = app2Hash
        self.app2Runtime = app2Runtime
        self.app2UiEmail = app2UiEmail
        self.app2Pids = app2Pids
        self.savedAlias = savedAlias
        self.savedRtHash = savedRtHash
        self.canUpdateSaved = canUpdateSaved
        self.warnings = warnings
        self.notes = notes
        self.stalePreserved = stalePreserved
    }

    enum CodingKeys: String, CodingKey {
        case host
        case hostname
        case os
        case sshTarget = "ssh_target"
        case reachable
        case activeEmail = "active_email"
        case rtHash = "rt_hash"
        case kcEmail = "kc_email"
        case kcHash = "kc_hash"
        case kcError = "kc_error"
        case cliEmail = "cli_email"
        case cliHash = "cli_hash"
        case app2Email = "app2_email"
        case app2Hash = "app2_hash"
        case app2Runtime = "app2_runtime"
        case app2UiEmail = "app2_ui_email"
        case app2Pids = "app2_pids"
        case savedAlias = "saved_alias"
        case savedRtHash = "saved_rt_hash"
        case canUpdateSaved = "can_update_saved"
        case warnings
        case notes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        host = try c.decode(String.self, forKey: .host)
        hostname = try c.decodeIfPresent(String.self, forKey: .hostname)
        os = try c.decodeIfPresent(String.self, forKey: .os)
        sshTarget = try c.decodeIfPresent(String.self, forKey: .sshTarget)
        reachable = try c.decodeIfPresent(Bool.self, forKey: .reachable) ?? true
        activeEmail = try c.decodeIfPresent(String.self, forKey: .activeEmail)
        rtHash = try c.decodeIfPresent(String.self, forKey: .rtHash) ?? "-"
        kcEmail = try c.decodeIfPresent(String.self, forKey: .kcEmail)
        kcHash = try c.decodeIfPresent(String.self, forKey: .kcHash)
        kcError = try c.decodeIfPresent(String.self, forKey: .kcError)
        cliEmail = try c.decodeIfPresent(String.self, forKey: .cliEmail)
        cliHash = try c.decodeIfPresent(String.self, forKey: .cliHash)
        app2Email = try c.decodeIfPresent(String.self, forKey: .app2Email)
        app2Hash = try c.decodeIfPresent(String.self, forKey: .app2Hash)
        app2Runtime = try c.decodeIfPresent(String.self, forKey: .app2Runtime) ?? ""
        app2UiEmail = try c.decodeIfPresent(String.self, forKey: .app2UiEmail)
        app2Pids = try c.decodeIfPresent([Int].self, forKey: .app2Pids) ?? []
        savedAlias = try c.decodeIfPresent(String.self, forKey: .savedAlias)
        savedRtHash = try c.decodeIfPresent(String.self, forKey: .savedRtHash)
        canUpdateSaved = try c.decodeIfPresent(Bool.self, forKey: .canUpdateSaved) ?? false
        warnings = try c.decodeIfPresent([String].self, forKey: .warnings) ?? []
        notes = try c.decodeIfPresent([String].self, forKey: .notes) ?? []
        stalePreserved = false
    }

    public var needsLocalAppReopen: Bool {
        guard sshTarget == nil, os == "Darwin", !app2Pids.isEmpty,
              let ui = app2UiEmail?.lowercased(),
              let active = activeEmail?.lowercased()
        else {
            return false
        }
        return ui != active
    }
}

public struct SwitchResult: Sendable, Codable, Equatable, Identifiable {
    public var id: String { host }
    public let host: String
    public let ok: Bool
    public let alias: String
    public let email: String
    public let detail: String

    public init(host: String, ok: Bool, alias: String, email: String, detail: String) {
        self.host = host
        self.ok = ok
        self.alias = alias
        self.email = email
        self.detail = detail
    }
}

public struct ConfiguredHost: Sendable, Codable, Equatable, Identifiable {
    public var id: String { host }
    public let host: String
    public let isSelf: Bool
    public let sshTarget: String?
    public let aliases: [String]

    enum CodingKeys: String, CodingKey {
        case host
        case isSelf = "is_self"
        case sshTarget = "ssh_target"
        case aliases
    }
}

public struct HostsListResponse: Sendable, Codable, Equatable {
    public let configPath: String
    public let selfHost: String
    public let hosts: [ConfiguredHost]

    enum CodingKeys: String, CodingKey {
        case configPath = "config_path"
        case selfHost = "self_host"
        case hosts
    }
}

public struct SshHostCandidate: Sendable, Codable, Equatable, Identifiable {
    public var id: String { host }
    public let host: String
    public let configured: Bool
}

public struct SaveResult: Sendable, Codable, Equatable {
    public let alias: String
    public let email: String
    public let rtHash: String
    public let updated: Bool

    enum CodingKeys: String, CodingKey {
        case alias
        case email
        case rtHash = "rt_hash"
        case updated
    }
}

/// Preserve last known account reading when a host temporarily fails SSH refresh (Syrtis pattern).
public func mergeHostStatuses(previous: [HostStatus], incoming: [HostStatus]) -> [HostStatus] {
    let prevByHost = Dictionary(uniqueKeysWithValues: previous.map { ($0.host, $0) })
    return incoming.map { row in
        guard !row.reachable, let prev = prevByHost[row.host], let prevEmail = prev.activeEmail else {
            return row
        }
        return HostStatus(
            host: row.host,
            hostname: row.hostname ?? prev.hostname,
            os: row.os ?? prev.os,
            sshTarget: row.sshTarget ?? prev.sshTarget,
            reachable: false,
            activeEmail: prevEmail,
            rtHash: prev.rtHash,
            kcEmail: prev.kcEmail,
            kcHash: prev.kcHash,
            kcError: prev.kcError,
            cliEmail: prev.cliEmail,
            cliHash: prev.cliHash,
            app2Email: prev.app2Email,
            app2Hash: prev.app2Hash,
            app2Runtime: prev.app2Runtime,
            app2UiEmail: prev.app2UiEmail,
            app2Pids: prev.app2Pids,
            savedAlias: prev.savedAlias,
            savedRtHash: prev.savedRtHash,
            canUpdateSaved: prev.canUpdateSaved,
            warnings: row.warnings,
            notes: prev.notes,
            stalePreserved: true
        )
    }
}

// MARK: - Quota Models

public struct QuotaBucket: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let window: String
    public let remainingFraction: Double?
    public let resetTime: String?
    public let disabled: Bool
    public let description: String?

    public init(
        id: String,
        name: String,
        window: String,
        remainingFraction: Double? = nil,
        resetTime: String? = nil,
        disabled: Bool = false,
        description: String? = nil
    ) {
        self.id = id
        self.name = name
        self.window = window
        self.remainingFraction = remainingFraction
        self.resetTime = resetTime
        self.disabled = disabled
        self.description = description
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case window
        case remainingFraction = "remaining_fraction"
        case resetTime = "reset_time"
        case disabled
        case description
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        window = try c.decodeIfPresent(String.self, forKey: .window) ?? ""
        remainingFraction = try c.decodeIfPresent(Double.self, forKey: .remainingFraction)
        resetTime = try c.decodeIfPresent(String.self, forKey: .resetTime)
        disabled = try c.decodeIfPresent(Bool.self, forKey: .disabled) ?? false
        description = try c.decodeIfPresent(String.self, forKey: .description)
    }

    public var resetDate: Date? {
        guard let resetTime else { return nil }
        let trimmed = resetTime.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: trimmed) {
            return d
        }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: trimmed)
    }

    public var displayedPercent: Int? {
        guard let rf = remainingFraction, rf.isFinite else { return nil }
        let clamped = min(max(rf, 0), 1)
        return Int((clamped * 100).rounded())
    }

    public var isReady: Bool {
        guard !disabled, let rf = remainingFraction, rf.isFinite, rf >= 0.9999 else {
            return false
        }
        let descEmpty = description?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
        let resetEmpty = resetTime?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
        return descEmpty || resetEmpty
    }
}

public struct QuotaGroup: Sendable, Codable, Equatable, Identifiable {
    public var id: String { name }
    public let name: String
    public let buckets: [QuotaBucket]

    public init(name: String, buckets: [QuotaBucket] = []) {
        self.name = name
        self.buckets = buckets
    }

    enum CodingKeys: String, CodingKey {
        case name
        case buckets
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        buckets = try c.decodeIfPresent([QuotaBucket].self, forKey: .buckets) ?? []
    }

    public var shortName: String {
        let low = name.lowercased()
        if low.contains("gemini") {
            return "Gemini"
        }
        if low.contains("claude") {
            return "Claude/GPT"
        }
        return name.split(separator: " ").first.map(String.init) ?? name
    }

    public var effectiveFraction: Double? {
        let fractions = buckets.filter { !$0.disabled }.compactMap(\.remainingFraction).filter(\.isFinite)
        return fractions.min()
    }

    public var weeklyBucket: QuotaBucket? {
        buckets.first { !$0.disabled && $0.window.lowercased() == "weekly" }
    }

    public var hasReadyBucket: Bool {
        buckets.contains { $0.isReady }
    }

    public var isFullyReady: Bool {
        let active = buckets.filter { !$0.disabled }
        return !active.isEmpty && active.allSatisfy(\.isReady)
    }
}

public struct AccountQuota: Sendable, Codable, Equatable, Identifiable {
    public var id: String { alias }
    public let alias: String
    public let email: String
    public let ok: Bool
    public let source: String
    public let fetchedAt: String?
    public let fromCache: Bool
    public let stale: Bool
    public let error: String?
    public let needsLogin: Bool
    public let tokenRotated: Bool
    public let groups: [QuotaGroup]

    public init(
        alias: String,
        email: String = "",
        ok: Bool = false,
        source: String = "saved",
        fetchedAt: String? = nil,
        fromCache: Bool = false,
        stale: Bool = false,
        error: String? = nil,
        needsLogin: Bool = false,
        tokenRotated: Bool = false,
        groups: [QuotaGroup] = []
    ) {
        self.alias = alias
        self.email = email
        self.ok = ok
        self.source = source
        self.fetchedAt = fetchedAt
        self.fromCache = fromCache
        self.stale = stale
        self.error = error
        self.needsLogin = needsLogin
        self.tokenRotated = tokenRotated
        self.groups = groups
    }

    enum CodingKeys: String, CodingKey {
        case alias
        case email
        case ok
        case source
        case fetchedAt = "fetched_at"
        case fromCache = "from_cache"
        case stale
        case error
        case needsLogin = "needs_login"
        case tokenRotated = "token_rotated"
        case groups
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        alias = try c.decode(String.self, forKey: .alias)
        email = try c.decodeIfPresent(String.self, forKey: .email) ?? ""
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? "saved"
        fetchedAt = try c.decodeIfPresent(String.self, forKey: .fetchedAt)
        fromCache = try c.decodeIfPresent(Bool.self, forKey: .fromCache) ?? false
        stale = try c.decodeIfPresent(Bool.self, forKey: .stale) ?? false
        error = try c.decodeIfPresent(String.self, forKey: .error)
        needsLogin = try c.decodeIfPresent(Bool.self, forKey: .needsLogin) ?? false
        tokenRotated = try c.decodeIfPresent(Bool.self, forKey: .tokenRotated) ?? false
        groups = try c.decodeIfPresent([QuotaGroup].self, forKey: .groups) ?? []
    }

    public var hasUsableQuota: Bool {
        ok || stale
    }

    public var geminiGroup: QuotaGroup? {
        groups.first { $0.name.lowercased().contains("gemini") }
    }

    public var geminiWeeklyBucket: QuotaBucket? {
        geminiGroup?.weeklyBucket
    }

    public var isGeminiReady: Bool {
        geminiGroup?.hasReadyBucket ?? false
    }

    public var isGeminiWeeklyReady: Bool {
        geminiGroup?.buckets.contains { $0.window.lowercased() == "weekly" && $0.isReady } ?? false
    }
}

public struct QuotaReport: Sendable, Codable, Equatable {
    public let version: String
    public let generatedAt: String
    public let accounts: [AccountQuota]

    public init(version: String = "", generatedAt: String = "", accounts: [AccountQuota] = []) {
        self.version = version
        self.generatedAt = generatedAt
        self.accounts = accounts
    }

    enum CodingKeys: String, CodingKey {
        case version
        case generatedAt = "generated_at"
        case accounts
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? ""
        generatedAt = try c.decodeIfPresent(String.self, forKey: .generatedAt) ?? ""
        accounts = try c.decodeIfPresent([AccountQuota].self, forKey: .accounts) ?? []
    }
}

public func formatCountdown(to target: Date, now: Date = Date()) -> String {
    let seconds = Int(target.timeIntervalSince(now))
    if seconds <= 0 {
        return "now"
    }
    let totalMinutes = seconds / 60
    let days = totalMinutes / (24 * 60)
    let remAfterDays = totalMinutes % (24 * 60)
    let hours = remAfterDays / 60
    let minutes = remAfterDays % 60
    if days > 0 {
        return "\(days)d \(hours)h"
    }
    if hours > 0 {
        return "\(hours)h \(minutes)m"
    }
    return "\(minutes)m"
}
