import Foundation

// MARK: - Account Tier

public enum AccountTier: String, Codable, Sendable, Equatable, CaseIterable {
    case ultra = "ultra"
    case pro = "pro"
    case free = "free"
    case unknown = "unknown"

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self))?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        self = AccountTier(rawValue: raw) ?? .unknown
    }

    public var isPaid: Bool {
        self == .ultra || self == .pro
    }

    public var badgeText: String? {
        switch self {
        case .ultra: return "ULTRA"
        case .pro: return "PRO"
        case .free: return "FREE"
        case .unknown: return nil
        }
    }

    public var menuBadge: String? {
        switch self {
        case .ultra: return "[Ultra]"
        case .pro: return "[Pro]"
        case .free, .unknown: return nil
        }
    }

    public var displayLabel: String {
        switch self {
        case .ultra: return "Ultra"
        case .pro: return "Pro"
        case .free: return "Free"
        case .unknown: return ""
        }
    }
}

// MARK: - Account Item

public struct AccountItem: Sendable, Codable, Equatable, Identifiable {
    public var id: String { alias }
    public let alias: String
    public let email: String
    public let updatedAt: String?
    public let updatedDisplay: String
    public let rtHash: String
    public let active: Bool
    public let activeExact: Bool
    public let note: String
    public let disabled: Bool
    public let tier: AccountTier
    public let tierLabel: String
    public let tierSource: String

    public init(
        alias: String,
        email: String,
        updatedAt: String? = nil,
        updatedDisplay: String,
        rtHash: String,
        active: Bool,
        activeExact: Bool,
        note: String = "",
        disabled: Bool = false,
        tier: AccountTier = .unknown,
        tierLabel: String = "",
        tierSource: String = "none"
    ) {
        self.alias = alias
        self.email = email
        self.updatedAt = updatedAt
        self.updatedDisplay = updatedDisplay
        self.rtHash = rtHash
        self.active = active
        self.activeExact = activeExact
        self.note = note
        self.disabled = disabled
        self.tier = tier
        self.tierLabel = tierLabel
        self.tierSource = tierSource
    }

    enum CodingKeys: String, CodingKey {
        case alias
        case email
        case updatedAt = "updated_at"
        case updatedDisplay = "updated_display"
        case rtHash = "rt_hash"
        case active
        case activeExact = "active_exact"
        case note
        case disabled
        case tier
        case tierLabel = "tier_label"
        case tierSource = "tier_source"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        alias = try c.decode(String.self, forKey: .alias)
        email = try c.decodeIfPresent(String.self, forKey: .email) ?? ""
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt)
        updatedDisplay = try c.decodeIfPresent(String.self, forKey: .updatedDisplay) ?? ""
        rtHash = try c.decodeIfPresent(String.self, forKey: .rtHash) ?? "-"
        active = try c.decodeIfPresent(Bool.self, forKey: .active) ?? false
        activeExact = try c.decodeIfPresent(Bool.self, forKey: .activeExact) ?? false
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        disabled = try c.decodeIfPresent(Bool.self, forKey: .disabled) ?? false
        tier = try c.decodeIfPresent(AccountTier.self, forKey: .tier) ?? .unknown
        tierLabel = try c.decodeIfPresent(String.self, forKey: .tierLabel) ?? ""
        tierSource = try c.decodeIfPresent(String.self, forKey: .tierSource) ?? "none"
    }

    public func reconcilingMetadata(
        tier: AccountTier,
        tierLabel: String,
        tierSource: String,
        note: String,
        disabled: Bool
    ) -> AccountItem {
        AccountItem(
            alias: alias,
            email: email,
            updatedAt: updatedAt,
            updatedDisplay: updatedDisplay,
            rtHash: rtHash,
            active: active,
            activeExact: activeExact,
            note: note,
            disabled: disabled,
            tier: tier,
            tierLabel: tierLabel,
            tierSource: tierSource
        )
    }
}

// MARK: - Host Status & Switch Results

public struct HostStatus: Sendable, Codable, Equatable, Identifiable {
    public var id: String { host }
    public let host: String
    public let hostname: String?
    public let os: String?
    public let cliVersion: String?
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
    public let idePids: [Int]
    public let ideVersion: String?
    public let hubPids: [Int]
    public let liveHubEmail: String?
    public let liveHubTier: String?
    public let liveHubTierName: String?
    public let activeTrajectories: Int
    public let clientBusy: Bool
    public let identityConfirmed: Bool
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
        cliVersion: String? = nil,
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
        idePids: [Int] = [],
        ideVersion: String? = nil,
        hubPids: [Int] = [],
        liveHubEmail: String? = nil,
        liveHubTier: String? = nil,
        liveHubTierName: String? = nil,
        activeTrajectories: Int = 0,
        clientBusy: Bool = false,
        identityConfirmed: Bool = false,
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
        self.cliVersion = cliVersion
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
        self.idePids = idePids
        self.ideVersion = ideVersion
        self.hubPids = hubPids
        self.liveHubEmail = liveHubEmail
        self.liveHubTier = liveHubTier
        self.liveHubTierName = liveHubTierName
        self.activeTrajectories = activeTrajectories
        self.clientBusy = clientBusy
        self.identityConfirmed = identityConfirmed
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
        case cliVersion = "cli_version"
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
        case idePids = "ide_pids"
        case ideVersion = "ide_version"
        case hubPids = "hub_pids"
        case liveHubEmail = "live_hub_email"
        case liveHubTier = "live_hub_tier"
        case liveHubTierName = "live_hub_tier_name"
        case activeTrajectories = "active_trajectories"
        case clientBusy = "client_busy"
        case identityConfirmed = "identity_confirmed"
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
        cliVersion = try c.decodeIfPresent(String.self, forKey: .cliVersion)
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
        idePids = try c.decodeIfPresent([Int].self, forKey: .idePids) ?? []
        ideVersion = try c.decodeIfPresent(String.self, forKey: .ideVersion)
        hubPids = try c.decodeIfPresent([Int].self, forKey: .hubPids) ?? []
        liveHubEmail = try c.decodeIfPresent(String.self, forKey: .liveHubEmail)
        liveHubTier = try c.decodeIfPresent(String.self, forKey: .liveHubTier)
        liveHubTierName = try c.decodeIfPresent(String.self, forKey: .liveHubTierName)
        activeTrajectories = try c.decodeIfPresent(Int.self, forKey: .activeTrajectories) ?? 0
        clientBusy = try c.decodeIfPresent(Bool.self, forKey: .clientBusy) ?? false
        identityConfirmed = try c.decodeIfPresent(Bool.self, forKey: .identityConfirmed) ?? false
        savedAlias = try c.decodeIfPresent(String.self, forKey: .savedAlias)
        savedRtHash = try c.decodeIfPresent(String.self, forKey: .savedRtHash)
        canUpdateSaved = try c.decodeIfPresent(Bool.self, forKey: .canUpdateSaved) ?? false
        warnings = try c.decodeIfPresent([String].self, forKey: .warnings) ?? []
        notes = try c.decodeIfPresent([String].self, forKey: .notes) ?? []
        stalePreserved = false
    }

    public var conciseHubTierLabel: String? {
        let rawTier = (liveHubTier ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rawName = (liveHubTierName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lowName = rawName.lowercased()
        if rawTier.contains("ultra") || lowName.contains("ultra") {
            return "Ultra"
        }
        if rawTier.contains("pro") || lowName.contains("pro") {
            return "Pro"
        }
        if rawTier.contains("free") || lowName.contains("free") {
            return "Free"
        }
        if !rawName.isEmpty && rawName.count <= 12 {
            return rawName
        }
        return nil
    }

    public var hasRunningLocalClient: Bool {
        sshTarget == nil && os == "Darwin" && (!app2Pids.isEmpty || !idePids.isEmpty || !hubPids.isEmpty)
    }

    public var effectiveLiveEmail: String? {
        if let hub = liveHubEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !hub.isEmpty {
            return hub
        }
        if let ui = app2UiEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !ui.isEmpty {
            return ui
        }
        return nil
    }

    public var hasLiveIdentityMismatch: Bool {
        guard let active = activeEmail?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !active.isEmpty,
              let live = effectiveLiveEmail?.lowercased()
        else {
            return false
        }
        return live != active
    }

    public var needsLocalAppReopen: Bool {
        guard sshTarget == nil, os == "Darwin", (!app2Pids.isEmpty || !idePids.isEmpty) else {
            return false
        }
        return hasLiveIdentityMismatch
    }
}

public struct SwitchResult: Sendable, Codable, Equatable, Identifiable {
    public var id: String { host }
    public let host: String
    public let ok: Bool
    public let alias: String
    public let email: String
    public let detail: String
    public let credentialWritten: Bool?
    public let reopenStatus: String?
    public let identityConfirmed: Bool?

    public init(
        host: String,
        ok: Bool,
        alias: String,
        email: String,
        detail: String,
        credentialWritten: Bool? = nil,
        reopenStatus: String? = nil,
        identityConfirmed: Bool? = nil
    ) {
        self.host = host
        self.ok = ok
        self.alias = alias
        self.email = email
        self.detail = detail
        self.credentialWritten = credentialWritten
        self.reopenStatus = reopenStatus
        self.identityConfirmed = identityConfirmed
    }

    enum CodingKeys: String, CodingKey {
        case host
        case ok
        case alias
        case email
        case detail
        case credentialWritten = "credential_written"
        case reopenStatus = "reopen_status"
        case identityConfirmed = "identity_confirmed"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        host = try c.decode(String.self, forKey: .host)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        alias = try c.decodeIfPresent(String.self, forKey: .alias) ?? ""
        email = try c.decodeIfPresent(String.self, forKey: .email) ?? ""
        detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
        credentialWritten = try c.decodeIfPresent(Bool.self, forKey: .credentialWritten)
        reopenStatus = try c.decodeIfPresent(String.self, forKey: .reopenStatus)
        identityConfirmed = try c.decodeIfPresent(Bool.self, forKey: .identityConfirmed)
    }
}

public struct UseRestartResult: Sendable, Codable, Equatable {
    public let host: String
    public let ok: Bool
    public let alias: String
    public let email: String
    public let credentialWritten: Bool
    public let reopenStatus: String
    public let identityConfirmed: Bool
    public let detail: String

    public init(
        host: String = "local",
        ok: Bool,
        alias: String,
        email: String,
        credentialWritten: Bool,
        reopenStatus: String,
        identityConfirmed: Bool,
        detail: String
    ) {
        self.host = host
        self.ok = ok
        self.alias = alias
        self.email = email
        self.credentialWritten = credentialWritten
        self.reopenStatus = reopenStatus
        self.identityConfirmed = identityConfirmed
        self.detail = detail
    }

    enum CodingKeys: String, CodingKey {
        case host
        case ok
        case alias
        case email
        case credentialWritten = "credential_written"
        case reopenStatus = "reopen_status"
        case identityConfirmed = "identity_confirmed"
        case detail
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? "local"
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        alias = try c.decodeIfPresent(String.self, forKey: .alias) ?? ""
        email = try c.decodeIfPresent(String.self, forKey: .email) ?? ""
        credentialWritten = try c.decodeIfPresent(Bool.self, forKey: .credentialWritten) ?? false
        reopenStatus = try c.decodeIfPresent(String.self, forKey: .reopenStatus) ?? "not-requested"
        identityConfirmed = try c.decodeIfPresent(Bool.self, forKey: .identityConfirmed) ?? false
        detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
    }
}

public struct MetaResult: Sendable, Codable, Equatable {
    public let alias: String
    public let note: String
    public let disabled: Bool
    public let tier: AccountTier
    public let tierLabel: String
    public let tierSource: String
    public let tierOverride: String?

    public init(
        alias: String,
        note: String = "",
        disabled: Bool = false,
        tier: AccountTier = .unknown,
        tierLabel: String = "",
        tierSource: String = "none",
        tierOverride: String? = nil
    ) {
        self.alias = alias
        self.note = note
        self.disabled = disabled
        self.tier = tier
        self.tierLabel = tierLabel
        self.tierSource = tierSource
        self.tierOverride = tierOverride
    }

    enum CodingKeys: String, CodingKey {
        case alias
        case note
        case disabled
        case tier
        case tierLabel = "tier_label"
        case tierSource = "tier_source"
        case tierOverride = "tier_override"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        alias = try c.decodeIfPresent(String.self, forKey: .alias) ?? ""
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        disabled = try c.decodeIfPresent(Bool.self, forKey: .disabled) ?? false
        tier = try c.decodeIfPresent(AccountTier.self, forKey: .tier) ?? .unknown
        tierLabel = try c.decodeIfPresent(String.self, forKey: .tierLabel) ?? ""
        tierSource = try c.decodeIfPresent(String.self, forKey: .tierSource) ?? "none"
        tierOverride = try c.decodeIfPresent(String.self, forKey: .tierOverride)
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
            cliVersion: row.cliVersion ?? prev.cliVersion,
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
            idePids: prev.idePids,
            ideVersion: prev.ideVersion,
            hubPids: prev.hubPids,
            liveHubEmail: prev.liveHubEmail,
            liveHubTier: prev.liveHubTier,
            liveHubTierName: prev.liveHubTierName,
            activeTrajectories: prev.activeTrajectories,
            clientBusy: prev.clientBusy,
            identityConfirmed: prev.identityConfirmed,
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
    public let pool: String
    public let remainingFraction: Double?
    public let resetTime: String?
    public let resetDate: Date?
    public let disabled: Bool
    public let description: String?
    public let ready: Bool?

    public init(
        id: String,
        name: String,
        window: String,
        pool: String = "",
        remainingFraction: Double? = nil,
        resetTime: String? = nil,
        disabled: Bool = false,
        description: String? = nil,
        ready: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.window = window
        self.pool = pool
        self.remainingFraction = remainingFraction
        self.resetTime = resetTime
        self.resetDate = parseISO8601Date(resetTime)
        self.disabled = disabled
        self.description = description
        self.ready = ready
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case window
        case pool
        case remainingFraction = "remaining_fraction"
        case resetTime = "reset_time"
        case disabled
        case description
        case ready
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        window = try c.decodeIfPresent(String.self, forKey: .window) ?? ""
        pool = try c.decodeIfPresent(String.self, forKey: .pool) ?? ""
        remainingFraction = try c.decodeIfPresent(Double.self, forKey: .remainingFraction)
        resetTime = try c.decodeIfPresent(String.self, forKey: .resetTime)
        resetDate = parseISO8601Date(resetTime)
        disabled = try c.decodeIfPresent(Bool.self, forKey: .disabled) ?? false
        description = try c.decodeIfPresent(String.self, forKey: .description)
        ready = try c.decodeIfPresent(Bool.self, forKey: .ready)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(window, forKey: .window)
        try c.encode(pool, forKey: .pool)
        try c.encodeIfPresent(remainingFraction, forKey: .remainingFraction)
        try c.encodeIfPresent(resetTime, forKey: .resetTime)
        try c.encode(disabled, forKey: .disabled)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(ready, forKey: .ready)
    }

    /// True if this bucket belongs to a dedicated Gemini pool (e.g. argon/carbon), isolated from shared Gemini sorting & Ready.
    public var isDedicatedPool: Bool {
        let p = pool.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if p == "gemini-dedicated" {
            return true
        }
        let lowId = id.lowercased()
        return lowId.contains("argon") || lowId.contains("carbon")
    }

    public var dedicatedLabel: String? {
        guard isDedicatedPool else { return nil }
        let lowId = id.lowercased()
        if lowId.contains("argon") { return "Argon" }
        if lowId.contains("carbon") { return "Carbon" }
        return "Dedicated"
    }

    public var displayedPercent: Int? {
        guard let rf = remainingFraction, rf.isFinite else { return nil }
        let clamped = min(max(rf, 0), 1)
        return Int((clamped * 100).rounded())
    }

    private static let fullWindowSeconds: [String: TimeInterval] = [
        "weekly": 7 * 86_400,
        "5h": 5 * 3_600,
    ]
    private static let readyWindowToleranceSeconds: TimeInterval = 600

    public func isReady(fetchedAt: Date?) -> Bool {
        guard !disabled, let rf = remainingFraction, rf.isFinite, rf >= 0.9999 else {
            return false
        }
        let resetTrimmed = resetTime?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if resetTrimmed.isEmpty {
            return true
        }
        let descEmpty = description?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
        guard descEmpty else {
            return false
        }
        let normalizedWindow = window.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let fetchedAt {
            if let fullWindow = Self.fullWindowSeconds[normalizedWindow] {
                guard let resetDate else {
                    return false
                }
                return resetDate.timeIntervalSince(fetchedAt) >= (fullWindow - Self.readyWindowToleranceSeconds)
            }
            return true
        }
        if let ready {
            return ready
        }
        return true
    }

    public var isReady: Bool {
        isReady(fetchedAt: nil)
    }
}

private final class ISO8601FormatterPool: @unchecked Sendable {
    static let shared = ISO8601FormatterPool()
    private let lock = NSLock()
    private let withFractional: ISO8601DateFormatter
    private let plain: ISO8601DateFormatter

    private init() {
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.withFractional = f1

        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        self.plain = f2
    }

    func parse(_ isoString: String, hasFraction: Bool) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        if hasFraction, let d = withFractional.date(from: isoString) {
            return d
        }
        return plain.date(from: isoString)
    }
}

public func parseISO8601Date(_ raw: String?) -> Date? {
    guard let raw else { return nil }
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !s.isEmpty else { return nil }

    // Normalize space or lowercase 't' date-time separator (YYYY-MM-DD[ t]HH:MM:SS...) to 'T'
    if s.count >= 19 {
        let idx10 = s.index(s.startIndex, offsetBy: 10)
        if s[idx10] == " " || s[idx10] == "t" {
            s.replaceSubrange(idx10...idx10, with: "T")
        }
    }

    if s.hasSuffix("z") {
        s.removeLast()
        s.append("Z")
    } else if s.count >= 5 {
        let tailStart = s.index(s.endIndex, offsetBy: -5)
        let tail = s[tailStart...]
        if let sign = tail.first, (sign == "+" || sign == "-") {
            let digits = tail.dropFirst()
            if digits.count == 4, digits.allSatisfy({ $0.isASCII && $0.isNumber }) {
                let hh = digits.prefix(2)
                let mm = digits.suffix(2)
                s = String(s[..<tailStart]) + String(sign) + hh + ":" + mm
            }
        }
    }

    // Match Python _parse_iso_dt: treat timezone-less ISO-8601 datetimes as UTC
    if let tIdx = s.firstIndex(of: "T") {
        let timePart = s[s.index(after: tIdx)...]
        if !timePart.contains("Z") && !timePart.contains("+") && !timePart.contains("-") {
            s.append("Z")
        }
    }

    return ISO8601FormatterPool.shared.parse(s, hasFraction: s.contains("."))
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

    public var sharedBuckets: [QuotaBucket] {
        buckets.filter { !$0.isDedicatedPool }
    }

    public var dedicatedBuckets: [QuotaBucket] {
        buckets.filter(\.isDedicatedPool)
    }

    public var isDedicatedOnly: Bool {
        !buckets.isEmpty && sharedBuckets.isEmpty
    }

    /// Effective fraction across non-disabled shared buckets (isolated from dedicated pools).
    public var effectiveFraction: Double? {
        let fractions = sharedBuckets.filter { !$0.disabled }.compactMap(\.remainingFraction).filter(\.isFinite)
        return fractions.min()
    }

    public var weeklyBucket: QuotaBucket? {
        sharedBuckets.first { !$0.disabled && $0.window.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "weekly" }
    }

    public func hasReadyBucket(fetchedAt: Date?) -> Bool {
        sharedBuckets.contains { $0.isReady(fetchedAt: fetchedAt) }
    }

    public var hasReadyBucket: Bool {
        hasReadyBucket(fetchedAt: nil)
    }

    public func isFullyReady(fetchedAt: Date?) -> Bool {
        let active = sharedBuckets.filter { !$0.disabled }
        return !active.isEmpty && active.allSatisfy { $0.isReady(fetchedAt: fetchedAt) }
    }

    public var isFullyReady: Bool {
        isFullyReady(fetchedAt: nil)
    }
}

public struct AccountQuota: Sendable, Codable, Equatable, Identifiable {
    public var id: String { alias }
    public let alias: String
    public let email: String
    public let ok: Bool
    public let source: String
    public let fetchedAt: String?
    public let fetchedDate: Date?
    public let fromCache: Bool
    public let stale: Bool
    public let error: String?
    public let needsLogin: Bool
    public let tokenRotated: Bool
    public let tier: AccountTier
    public let tierLabel: String
    public let tierSource: String
    public let note: String
    public let disabled: Bool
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
        tier: AccountTier = .unknown,
        tierLabel: String = "",
        tierSource: String = "none",
        note: String = "",
        disabled: Bool = false,
        groups: [QuotaGroup] = []
    ) {
        self.alias = alias
        self.email = email
        self.ok = ok
        self.source = source
        self.fetchedAt = fetchedAt
        self.fetchedDate = parseISO8601Date(fetchedAt)
        self.fromCache = fromCache
        self.stale = stale
        self.error = error
        self.needsLogin = needsLogin
        self.tokenRotated = tokenRotated
        self.tier = tier
        self.tierLabel = tierLabel
        self.tierSource = tierSource
        self.note = note
        self.disabled = disabled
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
        case tier
        case tierLabel = "tier_label"
        case tierSource = "tier_source"
        case note
        case disabled
        case groups
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        alias = try c.decode(String.self, forKey: .alias)
        email = try c.decodeIfPresent(String.self, forKey: .email) ?? ""
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? "saved"
        fetchedAt = try c.decodeIfPresent(String.self, forKey: .fetchedAt)
        fetchedDate = parseISO8601Date(fetchedAt)
        fromCache = try c.decodeIfPresent(Bool.self, forKey: .fromCache) ?? false
        stale = try c.decodeIfPresent(Bool.self, forKey: .stale) ?? false
        error = try c.decodeIfPresent(String.self, forKey: .error)
        needsLogin = try c.decodeIfPresent(Bool.self, forKey: .needsLogin) ?? false
        tokenRotated = try c.decodeIfPresent(Bool.self, forKey: .tokenRotated) ?? false
        tier = try c.decodeIfPresent(AccountTier.self, forKey: .tier) ?? .unknown
        tierLabel = try c.decodeIfPresent(String.self, forKey: .tierLabel) ?? ""
        tierSource = try c.decodeIfPresent(String.self, forKey: .tierSource) ?? "none"
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        disabled = try c.decodeIfPresent(Bool.self, forKey: .disabled) ?? false
        groups = try c.decodeIfPresent([QuotaGroup].self, forKey: .groups) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(alias, forKey: .alias)
        try c.encode(email, forKey: .email)
        try c.encode(ok, forKey: .ok)
        try c.encode(source, forKey: .source)
        try c.encodeIfPresent(fetchedAt, forKey: .fetchedAt)
        try c.encode(fromCache, forKey: .fromCache)
        try c.encode(stale, forKey: .stale)
        try c.encodeIfPresent(error, forKey: .error)
        try c.encode(needsLogin, forKey: .needsLogin)
        try c.encode(tokenRotated, forKey: .tokenRotated)
        try c.encode(tier, forKey: .tier)
        try c.encode(tierLabel, forKey: .tierLabel)
        try c.encode(tierSource, forKey: .tierSource)
        try c.encode(note, forKey: .note)
        try c.encode(disabled, forKey: .disabled)
        try c.encode(groups, forKey: .groups)
    }

    public var hasUsableQuota: Bool {
        ok || stale
    }

    /// All shared Gemini buckets across all groups, strictly excluding dedicated pools (`gemini-dedicated`, `argon`, `carbon`).
    public var geminiSharedBuckets: [QuotaBucket] {
        var result: [QuotaBucket] = []
        for group in groups {
            let groupIsGemini = group.name.lowercased().contains("gemini")
            for bucket in group.buckets {
                if bucket.isDedicatedPool {
                    continue
                }
                let p = bucket.pool.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if p == "gemini-shared" {
                    result.append(bucket)
                } else if p == "claude-gpt" {
                    continue
                } else if groupIsGemini {
                    result.append(bucket)
                }
            }
        }
        return result
    }

    public var claudeBuckets: [QuotaBucket] {
        var result: [QuotaBucket] = []
        for group in groups {
            let groupIsClaude = group.name.lowercased().contains("claude")
            for bucket in group.buckets {
                let p = bucket.pool.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if p == "claude-gpt" {
                    result.append(bucket)
                } else if p.isEmpty && groupIsClaude {
                    result.append(bucket)
                }
            }
        }
        return result
    }

    public var geminiGroup: QuotaGroup? {
        if let withShared = groups.first(where: { group in
            group.buckets.contains { b in
                !b.isDedicatedPool && (b.pool.lowercased() == "gemini-shared" || (b.pool.isEmpty && group.name.lowercased().contains("gemini")))
            }
        }) {
            return withShared
        }
        return groups.first { $0.name.lowercased().contains("gemini") && !$0.isDedicatedOnly }
    }

    public var geminiWeeklyBucket: QuotaBucket? {
        geminiSharedBuckets.first { !$0.disabled && $0.window.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "weekly" }
    }

    public var geminiEffectiveFraction: Double? {
        geminiSharedBuckets.filter { !$0.disabled }.compactMap(\.remainingFraction).filter(\.isFinite).min()
    }

    public var claudeEffectiveFraction: Double? {
        claudeBuckets.filter { !$0.disabled }.compactMap(\.remainingFraction).filter(\.isFinite).min()
    }

    public var isGeminiReady: Bool {
        let fetched = fetchedDate
        return geminiSharedBuckets.contains { $0.isReady(fetchedAt: fetched) }
    }

    public var isGeminiWeeklyReady: Bool {
        let fetched = fetchedDate
        return geminiSharedBuckets.contains {
            $0.window.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "weekly" && $0.isReady(fetchedAt: fetched)
        }
    }

    public var isGeminiFullyReady: Bool {
        let fetched = fetchedDate
        let active = geminiSharedBuckets.filter { !$0.disabled }
        return !active.isEmpty && active.allSatisfy { $0.isReady(fetchedAt: fetched) }
    }

    public func reconcilingMetadata(
        tier: AccountTier,
        tierLabel: String,
        tierSource: String,
        note: String,
        disabled: Bool
    ) -> AccountQuota {
        AccountQuota(
            alias: alias,
            email: email,
            ok: ok,
            source: source,
            fetchedAt: fetchedAt,
            fromCache: fromCache,
            stale: stale,
            error: error,
            needsLogin: needsLogin,
            tokenRotated: tokenRotated,
            tier: tier,
            tierLabel: tierLabel,
            tierSource: tierSource,
            note: note,
            disabled: disabled,
            groups: groups
        )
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

// MARK: - Local Offline Usage Stats

public enum StatsWindow: String, CaseIterable, Identifiable, Sendable {
    case sevenDays = "7"
    case thirtyDays = "30"
    case all = "all"

    public var id: String { rawValue }
    public var cliValue: String { rawValue }
}

public enum StatsScope: String, CaseIterable, Identifiable, Sendable {
    case local = "local"
    case allHosts = "all-hosts"

    public static let defaultsKey = "statsScope"

    public var id: String { rawValue }
    public var cliValue: String { rawValue }

    public static func load(from store: PreferencesStore) -> StatsScope {
        guard let raw = store.string(forKey: defaultsKey),
              let scope = StatsScope(rawValue: raw)
        else {
            return .allHosts
        }
        return scope
    }

    public func save(to store: PreferencesStore) {
        store.set(rawValue, forKey: Self.defaultsKey)
    }
}

public struct HostStatsSummary: Sendable, Codable, Equatable, Identifiable {
    public var id: String { host }
    public let host: String
    public let machineId: String?
    public let status: String
    public let dedupedAliases: [String]
    public let conversationsScanned: Int
    public let generationsCount: Int
    public let totalTokens: Int
    public let totalInputTokens: Int
    public let totalOutputTokens: Int
    public let totalCacheReadTokens: Int
    public let fetchedAt: String?
    public let error: String?

    public init(
        host: String,
        machineId: String? = nil,
        status: String = "ok",
        dedupedAliases: [String] = [],
        conversationsScanned: Int = 0,
        generationsCount: Int = 0,
        totalTokens: Int = 0,
        totalInputTokens: Int = 0,
        totalOutputTokens: Int = 0,
        totalCacheReadTokens: Int = 0,
        fetchedAt: String? = nil,
        error: String? = nil
    ) {
        self.host = host
        self.machineId = machineId
        self.status = status
        self.dedupedAliases = dedupedAliases
        self.conversationsScanned = conversationsScanned
        self.generationsCount = generationsCount
        self.totalTokens = totalTokens
        self.totalInputTokens = totalInputTokens
        self.totalOutputTokens = totalOutputTokens
        self.totalCacheReadTokens = totalCacheReadTokens
        self.fetchedAt = fetchedAt
        self.error = error
    }

    enum CodingKeys: String, CodingKey {
        case host
        case machineId = "machine_id"
        case status
        case dedupedAliases = "deduped_aliases"
        case conversationsScanned = "conversations_scanned"
        case generationsCount = "generations_count"
        case totalTokens = "total_tokens"
        case totalInputTokens = "total_input_tokens"
        case totalOutputTokens = "total_output_tokens"
        case totalCacheReadTokens = "total_cache_read_tokens"
        case fetchedAt = "fetched_at"
        case error
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? "unknown"
        machineId = try c.decodeIfPresent(String.self, forKey: .machineId)
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "offline"
        dedupedAliases = try c.decodeIfPresent([String].self, forKey: .dedupedAliases) ?? []
        conversationsScanned = try c.decodeIfPresent(Int.self, forKey: .conversationsScanned) ?? 0
        generationsCount = try c.decodeIfPresent(Int.self, forKey: .generationsCount) ?? 0
        let inp = try c.decodeIfPresent(Int.self, forKey: .totalInputTokens) ?? 0
        let out = try c.decodeIfPresent(Int.self, forKey: .totalOutputTokens) ?? 0
        let cache = try c.decodeIfPresent(Int.self, forKey: .totalCacheReadTokens) ?? 0
        totalInputTokens = inp
        totalOutputTokens = out
        totalCacheReadTokens = cache
        totalTokens = try c.decodeIfPresent(Int.self, forKey: .totalTokens) ?? (inp + out + cache)
        fetchedAt = try c.decodeIfPresent(String.self, forKey: .fetchedAt)
        error = try c.decodeIfPresent(String.self, forKey: .error)
    }
}

public struct ModelStatsRow: Sendable, Codable, Equatable, Identifiable {
    public var id: String { model }
    public let model: String
    public let generations: Int
    public let inputTokens: Int
    public let outputTokens: Int
    public let cacheReadTokens: Int
    public let medianTtftMs: Double?
    public let medianTokPerSec: Double?

    public init(
        model: String,
        generations: Int = 0,
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        cacheReadTokens: Int = 0,
        medianTtftMs: Double? = nil,
        medianTokPerSec: Double? = nil
    ) {
        self.model = model
        self.generations = generations
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.medianTtftMs = medianTtftMs
        self.medianTokPerSec = medianTokPerSec
    }

    enum CodingKeys: String, CodingKey {
        case model
        case generations
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case cacheReadTokens = "cache_read_tokens"
        case medianTtftMs = "median_ttft_ms"
        case medianTokPerSec = "median_tok_per_sec"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? "unknown"
        generations = try c.decodeIfPresent(Int.self, forKey: .generations) ?? 0
        inputTokens = try c.decodeIfPresent(Int.self, forKey: .inputTokens) ?? 0
        outputTokens = try c.decodeIfPresent(Int.self, forKey: .outputTokens) ?? 0
        cacheReadTokens = try c.decodeIfPresent(Int.self, forKey: .cacheReadTokens) ?? 0
        medianTtftMs = try c.decodeIfPresent(Double.self, forKey: .medianTtftMs)
        medianTokPerSec = try c.decodeIfPresent(Double.self, forKey: .medianTokPerSec)
    }

    public var totalTokens: Int {
        inputTokens + outputTokens + cacheReadTokens
    }
}

public struct LocalStatsReport: Sendable, Codable, Equatable {
    public let version: String
    public let scope: String
    public let machineId: String?
    public let days: String
    public let generatedAt: String
    public let conversationsScanned: Int
    public let generationsCount: Int
    public let totalInputTokens: Int
    public let totalOutputTokens: Int
    public let totalCacheReadTokens: Int
    public let cacheHitRate: Double?
    public let medianTtftMs: Double?
    public let medianTokPerSec: Double?
    public let hosts: [HostStatsSummary]
    public let models: [ModelStatsRow]

    public init(
        version: String = "",
        scope: String = "local",
        machineId: String? = nil,
        days: String = "7",
        generatedAt: String = "",
        conversationsScanned: Int = 0,
        generationsCount: Int = 0,
        totalInputTokens: Int = 0,
        totalOutputTokens: Int = 0,
        totalCacheReadTokens: Int = 0,
        cacheHitRate: Double? = nil,
        medianTtftMs: Double? = nil,
        medianTokPerSec: Double? = nil,
        hosts: [HostStatsSummary] = [],
        models: [ModelStatsRow] = []
    ) {
        self.version = version
        self.scope = scope
        self.machineId = machineId
        self.days = days
        self.generatedAt = generatedAt
        self.conversationsScanned = conversationsScanned
        self.generationsCount = generationsCount
        self.totalInputTokens = totalInputTokens
        self.totalOutputTokens = totalOutputTokens
        self.totalCacheReadTokens = totalCacheReadTokens
        self.cacheHitRate = cacheHitRate
        self.medianTtftMs = medianTtftMs
        self.medianTokPerSec = medianTokPerSec
        self.hosts = hosts
        self.models = models
    }

    enum CodingKeys: String, CodingKey {
        case version
        case scope
        case machineId = "machine_id"
        case days
        case generatedAt = "generated_at"
        case conversationsScanned = "conversations_scanned"
        case generationsCount = "generations_count"
        case totalInputTokens = "total_input_tokens"
        case totalOutputTokens = "total_output_tokens"
        case totalCacheReadTokens = "total_cache_read_tokens"
        case cacheHitRate = "cache_hit_rate"
        case medianTtftMs = "median_ttft_ms"
        case medianTokPerSec = "median_tok_per_sec"
        case hosts
        case models
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? ""
        scope = try c.decodeIfPresent(String.self, forKey: .scope) ?? "local"
        machineId = try c.decodeIfPresent(String.self, forKey: .machineId)
        if let strDays = try? c.decodeIfPresent(String.self, forKey: .days) {
            days = strDays
        } else if let intDays = try? c.decodeIfPresent(Int.self, forKey: .days) {
            days = String(intDays)
        } else {
            days = "all"
        }
        generatedAt = try c.decodeIfPresent(String.self, forKey: .generatedAt) ?? ""
        conversationsScanned = try c.decodeIfPresent(Int.self, forKey: .conversationsScanned) ?? 0
        generationsCount = try c.decodeIfPresent(Int.self, forKey: .generationsCount) ?? 0
        totalInputTokens = try c.decodeIfPresent(Int.self, forKey: .totalInputTokens) ?? 0
        totalOutputTokens = try c.decodeIfPresent(Int.self, forKey: .totalOutputTokens) ?? 0
        totalCacheReadTokens = try c.decodeIfPresent(Int.self, forKey: .totalCacheReadTokens) ?? 0
        cacheHitRate = try c.decodeIfPresent(Double.self, forKey: .cacheHitRate)
        medianTtftMs = try c.decodeIfPresent(Double.self, forKey: .medianTtftMs)
        medianTokPerSec = try c.decodeIfPresent(Double.self, forKey: .medianTokPerSec)
        hosts = try c.decodeIfPresent([HostStatsSummary].self, forKey: .hosts) ?? []
        models = try c.decodeIfPresent([ModelStatsRow].self, forKey: .models) ?? []
    }

    public var totalTokens: Int {
        totalInputTokens + totalOutputTokens + totalCacheReadTokens
    }

    /// Returns cache hit percentage (0...100), normalizing 0...1 ratio values from CLI.
    public var cacheHitPercent: Double? {
        guard let rate = cacheHitRate, rate.isFinite, rate >= 0 else { return nil }
        if rate <= 1.0 {
            return rate * 100.0
        }
        return min(rate, 100.0)
    }
}

// MARK: - Group Summary & Formatting Helpers

public struct AccountGroupSummary: Sendable, Equatable {
    public let ultraCount: Int
    public let proCount: Int
    public let freeCount: Int
    public let unknownCount: Int
    public let readyCount: Int
    public let pausedCount: Int
    public let avgWeeklyPercent: Int?

    public init(
        ultraCount: Int,
        proCount: Int,
        freeCount: Int,
        unknownCount: Int = 0,
        readyCount: Int,
        pausedCount: Int,
        avgWeeklyPercent: Int?
    ) {
        self.ultraCount = ultraCount
        self.proCount = proCount
        self.freeCount = freeCount
        self.unknownCount = unknownCount
        self.readyCount = readyCount
        self.pausedCount = pausedCount
        self.avgWeeklyPercent = avgWeeklyPercent
    }
}

public func computeAccountGroupSummary(
    accounts: [AccountItem],
    quotaByAlias: [String: AccountQuota]
) -> AccountGroupSummary {
    var ultra = 0
    var pro = 0
    var free = 0
    var unknown = 0
    var ready = 0
    var paused = 0
    var weeklyFractions: [Double] = []

    for acct in accounts {
        let q = quotaByAlias[acct.alias]
        let tier = effectiveTier(account: acct, quota: q)
        if acct.disabled {
            paused += 1
        }
        switch tier {
        case .ultra: ultra += 1
        case .pro: pro += 1
        case .free: free += 1
        case .unknown: unknown += 1
        }
        if !acct.disabled, let q, q.hasUsableQuota {
            if q.isGeminiReady {
                ready += 1
            }
            if let wf = q.geminiWeeklyBucket?.remainingFraction, wf.isFinite {
                weeklyFractions.append(min(max(wf, 0), 1))
            }
        }
    }

    let avgWeekly: Int?
    if weeklyFractions.isEmpty {
        avgWeekly = nil
    } else {
        let mean = weeklyFractions.reduce(0, +) / Double(weeklyFractions.count)
        avgWeekly = Int((mean * 100.0).rounded())
    }

    return AccountGroupSummary(
        ultraCount: ultra,
        proCount: pro,
        freeCount: free,
        unknownCount: unknown,
        readyCount: ready,
        pausedCount: paused,
        avgWeeklyPercent: avgWeekly
    )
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

public func formatCompactTokenCount(_ count: Int) -> String {
    let absVal = Double(abs(count))
    let sign = count < 0 ? "-" : ""
    if absVal >= 1_000_000_000 {
        return String(format: "%@%.2fB", sign, absVal / 1_000_000_000)
    }
    if absVal >= 1_000_000 {
        return String(format: "%@%.2fM", sign, absVal / 1_000_000)
    }
    if absVal >= 1_000 {
        return String(format: "%@%.1fK", sign, absVal / 1_000)
    }
    return "\(count)"
}

public func formatDurationMs(_ ms: Double) -> String {
    guard ms.isFinite, ms >= 0 else { return "–" }
    if ms >= 1000 {
        return String(format: "%.2f s", ms / 1000.0)
    }
    return "\(Int(ms.rounded())) ms"
}

public func formatRelativeMinutes(
    since date: Date,
    now: Date = Date(),
    language: AppLanguage = .en
) -> String {
    let zh = language == .zhHant
    let elapsed = max(0, Int(now.timeIntervalSince(date)))
    if elapsed < 60 {
        return zh ? "<1 分鐘" : "<1m"
    }
    if elapsed < 3600 {
        let mins = elapsed / 60
        return zh ? "\(mins) 分鐘前" : "\(mins)m ago"
    }
    if elapsed < 86400 {
        let hrs = elapsed / 3600
        return zh ? "\(hrs) 小時前" : "\(hrs)h ago"
    }
    let days = elapsed / 86400
    return zh ? "\(days) 天前" : "\(days)d ago"
}
