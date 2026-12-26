import Foundation

public enum AccountSortMode: String, CaseIterable, Identifiable, Sendable {
    case name = "name"
    case geminiCdSoonest = "cd"
    case geminiReady = "ready"
    case gemini = "gemini"
    case claude = "claude"

    public static let defaultsKey = "accountSortMode"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .name:
            return "Name"
        case .geminiCdSoonest:
            return "Gemini CD Soonest"
        case .geminiReady:
            return "Gemini Ready"
        case .gemini:
            return "Most Gemini left"
        case .claude:
            return "Most Claude left"
        }
    }

    public static func load(from defaults: UserDefaults = .standard) -> AccountSortMode {
        guard let raw = defaults.string(forKey: defaultsKey),
              let mode = AccountSortMode(rawValue: raw)
        else {
            return .name
        }
        return mode
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
    }
}

private struct GeminiCDSortKey: Comparable {
    let tier: Int
    let resetTimestamp: Double
    let negFraction: Double
    let aliasLower: String
    let aliasExact: String

    static func < (lhs: GeminiCDSortKey, rhs: GeminiCDSortKey) -> Bool {
        if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
        if lhs.resetTimestamp != rhs.resetTimestamp { return lhs.resetTimestamp < rhs.resetTimestamp }
        if lhs.negFraction != rhs.negFraction { return lhs.negFraction < rhs.negFraction }
        if lhs.aliasLower != rhs.aliasLower { return lhs.aliasLower < rhs.aliasLower }
        return lhs.aliasExact < rhs.aliasExact
    }
}

private func geminiCDSortKey(alias: String, quota: AccountQuota?) -> GeminiCDSortKey {
    let aliasLower = alias.lowercased()
    guard let quota, quota.hasUsableQuota,
          let weekly = quota.geminiWeeklyBucket,
          let rf = weekly.remainingFraction,
          rf.isFinite
    else {
        return GeminiCDSortKey(tier: 4, resetTimestamp: 0, negFraction: 0, aliasLower: aliasLower, aliasExact: alias)
    }

    if weekly.isReady {
        return GeminiCDSortKey(tier: 2, resetTimestamp: 0, negFraction: 0, aliasLower: aliasLower, aliasExact: alias)
    }

    guard let resetDate = weekly.resetDate,
          let pct = weekly.displayedPercent
    else {
        return GeminiCDSortKey(tier: 4, resetTimestamp: 0, negFraction: 0, aliasLower: aliasLower, aliasExact: alias)
    }

    let ts = resetDate.timeIntervalSince1970
    if pct >= 1 {
        return GeminiCDSortKey(tier: 1, resetTimestamp: ts, negFraction: -rf, aliasLower: aliasLower, aliasExact: alias)
    }
    return GeminiCDSortKey(tier: 3, resetTimestamp: ts, negFraction: 0, aliasLower: aliasLower, aliasExact: alias)
}

private func compareAliasAscending(_ lhs: String, _ rhs: String) -> Bool {
    let lLow = lhs.lowercased()
    let rLow = rhs.lowercased()
    if lLow != rLow {
        return lLow < rLow
    }
    return lhs < rhs
}

private func groupFraction(quota: AccountQuota?, keyword: String) -> Double? {
    guard let quota, quota.hasUsableQuota else { return nil }
    return quota.groups.first { $0.name.lowercased().contains(keyword) }?.effectiveFraction
}

private func compareOptionalDescending(_ l: Double?, _ r: Double?, lhsAlias: String, rhsAlias: String) -> Bool {
    switch (l, r) {
    case let (lv?, rv?):
        if lv != rv { return lv > rv }
        return compareAliasAscending(lhsAlias, rhsAlias)
    case (_?, nil):
        return true
    case (nil, _?):
        return false
    case (nil, nil):
        return compareAliasAscending(lhsAlias, rhsAlias)
    }
}

public func sortAccounts(
    _ accounts: [AccountItem],
    quotaByAlias: [String: AccountQuota],
    mode: AccountSortMode,
    readyOnly: Bool = false
) -> [AccountItem] {
    let base: [AccountItem]
    if readyOnly {
        base = accounts.filter { acct in
            guard let quota = quotaByAlias[acct.alias], quota.hasUsableQuota else { return false }
            return quota.isGeminiReady
        }
    } else {
        base = accounts
    }

    switch mode {
    case .name:
        return base.sorted { compareAliasAscending($0.alias, $1.alias) }
    case .geminiCdSoonest:
        let keyed = base.map { ($0, geminiCDSortKey(alias: $0.alias, quota: quotaByAlias[$0.alias])) }
        return keyed.sorted { $0.1 < $1.1 }.map(\.0)
    case .geminiReady:
        return base.sorted { lhs, rhs in
            let lq = quotaByAlias[lhs.alias]
            let rq = quotaByAlias[rhs.alias]
            let lw = (lq?.hasUsableQuota == true) && (lq?.isGeminiWeeklyReady == true)
            let rw = (rq?.hasUsableQuota == true) && (rq?.isGeminiWeeklyReady == true)
            if lw != rw { return lw && !rw }
            let lr = (lq?.hasUsableQuota == true) && (lq?.isGeminiReady == true)
            let rr = (rq?.hasUsableQuota == true) && (rq?.isGeminiReady == true)
            if lr != rr { return lr && !rr }
            let lFrac = groupFraction(quota: lq, keyword: "gemini")
            let rFrac = groupFraction(quota: rq, keyword: "gemini")
            return compareOptionalDescending(lFrac, rFrac, lhsAlias: lhs.alias, rhsAlias: rhs.alias)
        }
    case .gemini:
        return base.sorted { lhs, rhs in
            let l = groupFraction(quota: quotaByAlias[lhs.alias], keyword: "gemini")
            let r = groupFraction(quota: quotaByAlias[rhs.alias], keyword: "gemini")
            return compareOptionalDescending(l, r, lhsAlias: lhs.alias, rhsAlias: rhs.alias)
        }
    case .claude:
        return base.sorted { lhs, rhs in
            let l = groupFraction(quota: quotaByAlias[lhs.alias], keyword: "claude")
            let r = groupFraction(quota: quotaByAlias[rhs.alias], keyword: "claude")
            return compareOptionalDescending(l, r, lhsAlias: lhs.alias, rhsAlias: rhs.alias)
        }
    }
}

public func switchMenuLabel(for account: AccountItem, quota: AccountQuota?, now: Date = Date()) -> String {
    guard let quota, quota.hasUsableQuota, !quota.groups.isEmpty else {
        return "\(account.alias) (\(account.email))"
    }
    var parts: [String] = []
    for group in quota.groups {
        guard let frac = group.effectiveFraction else { continue }
        let isGemini = group.shortName.hasPrefix("Gemini")
        let shortKey = isGemini ? "G" : (group.shortName.hasPrefix("Claude") ? "C" : String(group.shortName.prefix(1)))
        if isGemini && group.isFullyReady {
            parts.append("G 100% (Ready)")
        } else {
            let clamped = min(max(frac, 0), 1)
            let pct = Int((clamped * 100).rounded())
            var token = "\(shortKey) \(pct)%"
            if isGemini,
               let weekly = group.weeklyBucket,
               !weekly.isReady,
               let resetDate = weekly.resetDate
            {
                token += " ↻\(formatCountdown(to: resetDate, now: now))"
            }
            parts.append(token)
        }
    }
    if parts.isEmpty {
        return "\(account.alias) (\(account.email))"
    }
    return "\(account.alias) · " + parts.joined(separator: " · ")
}
