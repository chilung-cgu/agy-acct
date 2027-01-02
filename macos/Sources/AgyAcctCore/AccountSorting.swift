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

    public static func load(from store: PreferencesStore) -> AccountSortMode {
        guard let raw = store.string(forKey: defaultsKey),
              let mode = AccountSortMode(rawValue: raw)
        else {
            return .name
        }
        return mode
    }

    public static func load(from defaults: UserDefaults = .standard) -> AccountSortMode {
        load(from: UserDefaultsPreferencesStore(defaults))
    }

    public func save(to store: PreferencesStore) {
        store.set(rawValue, forKey: Self.defaultsKey)
    }

    public func save(to defaults: UserDefaults = .standard) {
        save(to: UserDefaultsPreferencesStore(defaults))
    }
}

public func effectiveTier(account: AccountItem, quota: AccountQuota?) -> AccountTier {
    let aTier = account.tier
    let aSrc = account.tierSource.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let qTier = quota?.tier ?? .unknown
    let qSrc = (quota?.tierSource ?? "none").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

    // Live AccountItem (list --json) is authoritative for manual overrides and cleared overrides:
    // a stale cached quota entry with tierSource == "manual" must never override a non-manual AccountItem.
    if aSrc == "manual" && aTier != .unknown {
        return aTier
    }
    if qSrc == "manual" {
        return aTier
    }
    if aTier != .unknown && qTier != .unknown {
        if qSrc == "hub" && aSrc != "hub" {
            // Only let qSrc == "hub" beat aSrc == "inferred" when both agree on paid status (e.g. Pro -> Ultra)
            if aSrc == "inferred" && qTier.isPaid != aTier.isPaid {
                return aTier
            }
            return qTier
        }
        if qSrc == "inferred" && qTier.isPaid != aTier.isPaid {
            // Only let qSrc == "inferred" override aSrc == "hub" when quota is fresh (ok && !stale)
            if aSrc == "hub" {
                if let quota, quota.ok && !quota.stale {
                    return qTier
                }
                return aTier
            }
            return qTier
        }
        return aTier
    }
    if aTier != .unknown { return aTier }
    return qTier
}

public func effectiveTierLabel(account: AccountItem, quota: AccountQuota?) -> String {
    let tier = effectiveTier(account: account, quota: quota)
    if !account.tierLabel.isEmpty && account.tier == tier {
        return account.tierLabel
    }
    if let q = quota, !q.tierLabel.isEmpty, q.tier == tier {
        return q.tierLabel
    }
    return tier.displayLabel
}

private struct GeminiCDSortKey: Comparable {
    let tier: Int
    let resetTimestamp: Double
    let paidRank: Int
    let negFraction: Double
    let aliasLower: String
    let aliasExact: String

    static func < (lhs: GeminiCDSortKey, rhs: GeminiCDSortKey) -> Bool {
        if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
        if lhs.resetTimestamp != rhs.resetTimestamp { return lhs.resetTimestamp < rhs.resetTimestamp }
        if lhs.paidRank != rhs.paidRank { return lhs.paidRank < rhs.paidRank }
        if lhs.negFraction != rhs.negFraction { return lhs.negFraction < rhs.negFraction }
        if lhs.aliasLower != rhs.aliasLower { return lhs.aliasLower < rhs.aliasLower }
        return lhs.aliasExact < rhs.aliasExact
    }
}

private func geminiCDSortKey(
    account: AccountItem,
    quota: AccountQuota?,
    proFirst: Bool
) -> GeminiCDSortKey {
    let alias = account.alias
    let aliasLower = alias.lowercased()
    let isPaid = effectiveTier(account: account, quota: quota).isPaid
    let paidRank = isPaid ? 0 : 1

    if account.disabled {
        return GeminiCDSortKey(
            tier: proFirst ? 7 : 5,
            resetTimestamp: 0,
            paidRank: 0,
            negFraction: 0,
            aliasLower: aliasLower,
            aliasExact: alias
        )
    }

    let errorTier = proFirst ? 6 : 4
    guard let quota, quota.hasUsableQuota,
          let weekly = quota.geminiWeeklyBucket,
          let rf = weekly.remainingFraction,
          rf.isFinite
    else {
        return GeminiCDSortKey(
            tier: errorTier,
            resetTimestamp: 0,
            paidRank: 0,
            negFraction: 0,
            aliasLower: aliasLower,
            aliasExact: alias
        )
    }

    if weekly.isReady(fetchedAt: quota.fetchedDate) {
        let readyTier = proFirst ? (isPaid ? 2 : 4) : 2
        return GeminiCDSortKey(
            tier: readyTier,
            resetTimestamp: 0,
            paidRank: proFirst ? paidRank : 0,
            negFraction: 0,
            aliasLower: aliasLower,
            aliasExact: alias
        )
    }

    guard let resetDate = weekly.resetDate,
          let pct = weekly.displayedPercent
    else {
        return GeminiCDSortKey(
            tier: errorTier,
            resetTimestamp: 0,
            paidRank: 0,
            negFraction: 0,
            aliasLower: aliasLower,
            aliasExact: alias
        )
    }

    let ts = resetDate.timeIntervalSince1970
    if pct >= 1 {
        let activeTier = proFirst ? (isPaid ? 1 : 3) : 1
        return GeminiCDSortKey(
            tier: activeTier,
            resetTimestamp: ts,
            paidRank: proFirst ? paidRank : 0,
            negFraction: -rf,
            aliasLower: aliasLower,
            aliasExact: alias
        )
    }

    let depletedTier = proFirst ? 5 : 3
    return GeminiCDSortKey(
        tier: depletedTier,
        resetTimestamp: ts,
        paidRank: proFirst ? paidRank : 0,
        negFraction: 0,
        aliasLower: aliasLower,
        aliasExact: alias
    )
}

private func compareAliasAscending(_ lhs: String, _ rhs: String) -> Bool {
    let lLow = lhs.lowercased()
    let rLow = rhs.lowercased()
    if lLow != rLow {
        return lLow < rLow
    }
    return lhs < rhs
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

public func matchesSearchQuery(_ account: AccountItem, query: String) -> Bool {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !trimmed.isEmpty else { return true }
    if account.alias.lowercased().contains(trimmed) { return true }
    if account.email.lowercased().contains(trimmed) { return true }
    if account.note.lowercased().contains(trimmed) { return true }
    return false
}

public func sortAccounts(
    _ accounts: [AccountItem],
    quotaByAlias: [String: AccountQuota],
    mode: AccountSortMode,
    readyOnly: Bool = false,
    proFirst: Bool = true,
    searchQuery: String = ""
) -> [AccountItem] {
    var base = accounts
    if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        base = base.filter { matchesSearchQuery($0, query: searchQuery) }
    }
    if readyOnly {
        base = base.filter { acct in
            guard !acct.disabled,
                  let quota = quotaByAlias[acct.alias],
                  quota.hasUsableQuota
            else {
                return false
            }
            return quota.isGeminiReady
        }
    }

    switch mode {
    case .geminiCdSoonest:
        let keyed = base.map { ($0, geminiCDSortKey(account: $0, quota: quotaByAlias[$0.alias], proFirst: proFirst)) }
        return keyed.sorted { $0.1 < $1.1 }.map(\.0)

    case .name, .geminiReady, .gemini, .claude:
        return base.sorted { lhs, rhs in
            if lhs.disabled != rhs.disabled {
                return !lhs.disabled
            }
            if lhs.disabled && rhs.disabled {
                return compareAliasAscending(lhs.alias, rhs.alias)
            }
            let lq = quotaByAlias[lhs.alias]
            let rq = quotaByAlias[rhs.alias]
            if proFirst {
                let lPaid = effectiveTier(account: lhs, quota: lq).isPaid
                let rPaid = effectiveTier(account: rhs, quota: rq).isPaid
                if lPaid != rPaid {
                    return lPaid && !rPaid
                }
            }

            switch mode {
            case .name:
                return compareAliasAscending(lhs.alias, rhs.alias)
            case .geminiReady:
                let lw = (lq?.hasUsableQuota == true) && (lq?.isGeminiWeeklyReady == true)
                let rw = (rq?.hasUsableQuota == true) && (rq?.isGeminiWeeklyReady == true)
                if lw != rw { return lw && !rw }
                let lr = (lq?.hasUsableQuota == true) && (lq?.isGeminiReady == true)
                let rr = (rq?.hasUsableQuota == true) && (rq?.isGeminiReady == true)
                if lr != rr { return lr && !rr }
                let lFrac = (lq?.hasUsableQuota == true) ? lq?.geminiEffectiveFraction : nil
                let rFrac = (rq?.hasUsableQuota == true) ? rq?.geminiEffectiveFraction : nil
                return compareOptionalDescending(lFrac, rFrac, lhsAlias: lhs.alias, rhsAlias: rhs.alias)
            case .gemini:
                let l = (lq?.hasUsableQuota == true) ? lq?.geminiEffectiveFraction : nil
                let r = (rq?.hasUsableQuota == true) ? rq?.geminiEffectiveFraction : nil
                return compareOptionalDescending(l, r, lhsAlias: lhs.alias, rhsAlias: rhs.alias)
            case .claude:
                let l = (lq?.hasUsableQuota == true) ? lq?.claudeEffectiveFraction : nil
                let r = (rq?.hasUsableQuota == true) ? rq?.claudeEffectiveFraction : nil
                return compareOptionalDescending(l, r, lhsAlias: lhs.alias, rhsAlias: rhs.alias)
            case .geminiCdSoonest:
                return compareAliasAscending(lhs.alias, rhs.alias)
            }
        }
    }
}

public func switchMenuLabel(
    for account: AccountItem,
    quota: AccountQuota?,
    now: Date = Date(),
    privacyMode: Bool = false,
    language: AppLanguage = .en
) -> String {
    let l10n = L10n(language: language)
    let tier = effectiveTier(account: account, quota: quota)
    var prefix = account.alias
    if let badge = tier.menuBadge {
        prefix += " \(badge)"
    }
    if account.disabled {
        prefix += " \(l10n.switchMenuPausedTag)"
    }

    let fallbackLabel = privacyMode ? prefix : "\(prefix) (\(account.email))"

    guard let quota, quota.hasUsableQuota, !quota.groups.isEmpty else {
        return fallbackLabel
    }

    var parts: [String] = []
    var emittedGemini = false
    for group in quota.groups {
        if group.isDedicatedOnly {
            continue
        }
        let isGemini = group.shortName.hasPrefix("Gemini")
        if isGemini {
            if emittedGemini { continue }
            guard let frac = quota.geminiEffectiveFraction else { continue }
            emittedGemini = true
            if quota.isGeminiFullyReady {
                parts.append("G 100% \(l10n.switchMenuReadyTag)")
            } else {
                let clamped = min(max(frac, 0), 1)
                let pct = Int((clamped * 100).rounded())
                var token = "G \(pct)%"
                if let weekly = quota.geminiWeeklyBucket,
                   !weekly.isReady(fetchedAt: quota.fetchedDate),
                   let resetDate = weekly.resetDate
                {
                    token += " ↻\(formatCountdown(to: resetDate, now: now))"
                }
                parts.append(token)
            }
        } else {
            guard let frac = group.effectiveFraction else { continue }
            let shortKey = group.shortName.hasPrefix("Claude") ? "C" : String(group.shortName.prefix(1))
            let clamped = min(max(frac, 0), 1)
            let pct = Int((clamped * 100).rounded())
            parts.append("\(shortKey) \(pct)%")
        }
    }
    if parts.isEmpty {
        return fallbackLabel
    }
    return "\(prefix) · " + parts.joined(separator: " · ")
}
