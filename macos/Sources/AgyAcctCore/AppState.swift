import Foundation
import Observation

@MainActor
@Observable
public final class AppState {
    public static let proFirstDefaultsKey = "proFirst"
    public static let privacyModeDefaultsKey = "privacyMode"
    private static let lastUpdateCheckKey = "lastUpdateCheck"

    public var accounts: [AccountItem] = []
    public var hostStatuses: [HostStatus] = []
    public var configuredHosts: [ConfiguredHost] = []
    public var configPath: String = ""
    public var selfHostName: String = "local"
    public var sshCandidates: [SshHostCandidate] = []

    public var isLoading: Bool = false
    public var busyTarget: String? = nil
    public var lastUpdated: Date? = nil
    public var bannerMessage: String? = nil
    public var bannerIsError: Bool = false

    public let appVersion: String
    public var quotaByAlias: [String: AccountQuota] = [:]
    public var quotaLoading: Bool = false
    public var quotaUpdated: Date? = nil
    public var latestRelease: ReleaseInfo? = nil

    public var statsWindow: StatsWindow = .sevenDays
    public var statsScope: StatsScope {
        didSet {
            if oldValue != statsScope {
                statsScope.save(to: preferences)
            }
        }
    }
    public var statsReport: LocalStatsReport? = nil
    public var statsUpdatedAt: Date? = nil
    public var statsLoading: Bool = false
    public var statsError: String? = nil

    public var accountSort: AccountSortMode {
        didSet {
            if oldValue != accountSort {
                accountSort.save(to: preferences)
            }
        }
    }

    public var proFirst: Bool {
        didSet {
            if oldValue != proFirst {
                preferences.set(proFirst, forKey: Self.proFirstDefaultsKey)
            }
        }
    }

    public var privacyMode: Bool {
        didSet {
            if oldValue != privacyMode {
                preferences.set(privacyMode, forKey: Self.privacyModeDefaultsKey)
            }
        }
    }

    public var language: AppLanguage {
        didSet {
            if oldValue != language {
                language.save(to: preferences)
            }
        }
    }

    public var quotaWindowFocus: QuotaWindowFocus {
        didSet {
            if oldValue != quotaWindowFocus {
                quotaWindowFocus.save(to: preferences)
            }
        }
    }

    public var l10n: L10n {
        L10n(language: language)
    }

    public var updateAvailable: Bool {
        guard let latestRelease else { return false }
        return UpdateChecker.isNewer(latestRelease.tag, than: appVersion)
    }

    public let cliPath: String?
    public let isInsideAgentSession: Bool
    public var onLocalFilesMutated: (() -> Void)? = nil

    private let runner: CLIRunner?
    private let preferences: PreferencesStore
    private var refreshGeneration: UInt64 = 0
    private var inFlightRefreshes: Int = 0
    private var accountsVersion: UInt64 = 0
    private var metaMutationVersion: UInt64 = 0
    private var statsRequestID: UInt64 = 0
    private var bannerFromRefresh: Bool = false

    public init(
        cliPath: String? = CLIRunner.discoverCLIPath(),
        environmentOverrides: [String: String] = [:],
        preferences: PreferencesStore = UserDefaultsPreferencesStore()
    ) {
        self.cliPath = cliPath
        self.runner = cliPath.map { CLIRunner(cliPath: $0, environmentOverrides: environmentOverrides) }
        self.preferences = preferences
        self.accountSort = AccountSortMode.load(from: preferences)
        if let storedProFirst = preferences.object(forKey: Self.proFirstDefaultsKey) as? Bool {
            self.proFirst = storedProFirst
        } else if let num = preferences.object(forKey: Self.proFirstDefaultsKey) as? NSNumber {
            self.proFirst = num.boolValue
        } else {
            self.proFirst = true
        }
        self.privacyMode = preferences.bool(forKey: Self.privacyModeDefaultsKey)
        self.language = AppLanguage.load(from: preferences)
        self.quotaWindowFocus = QuotaWindowFocus.load(from: preferences)
        self.statsScope = StatsScope.load(from: preferences)
        self.isInsideAgentSession = ProcessInfo.processInfo.environment["ANTIGRAVITY_AGENT"] == "1"
        let rawVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let trimmed = rawVersion?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.appVersion = trimmed.isEmpty ? "dev" : trimmed
    }

    public convenience init(
        cliPath: String? = CLIRunner.discoverCLIPath(),
        environmentOverrides: [String: String] = [:],
        userDefaults: UserDefaults
    ) {
        self.init(
            cliPath: cliPath,
            environmentOverrides: environmentOverrides,
            preferences: UserDefaultsPreferencesStore(userDefaults)
        )
    }

    public func sortedAccounts(readyOnly: Bool = false, searchQuery: String = "") -> [AccountItem] {
        sortAccounts(
            accounts,
            quotaByAlias: quotaByAlias,
            mode: accountSort,
            readyOnly: readyOnly,
            proFirst: proFirst,
            searchQuery: searchQuery
        )
    }

    public var accountGroupSummary: AccountGroupSummary {
        computeAccountGroupSummary(accounts: accounts, quotaByAlias: quotaByAlias)
    }

    public func aliasForEmail(_ email: String?) -> String? {
        guard let email = email?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !email.isEmpty
        else {
            return nil
        }
        return accounts.first { $0.email.lowercased() == email }?.alias
    }

    public func reconcileQuotaMetadata(from freshAccounts: [AccountItem]) {
        guard !quotaByAlias.isEmpty else { return }
        var updated = quotaByAlias
        for acct in freshAccounts {
            guard let existing = updated[acct.alias] else { continue }
            let aSrc = acct.tierSource.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let qSrc = existing.tierSource.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let nextTier: AccountTier
            let nextLabel: String
            let nextSource: String
            if aSrc == "manual" || qSrc == "manual" {
                nextTier = acct.tier
                nextLabel = acct.tierLabel
                nextSource = acct.tierSource
            } else if acct.tier != .unknown {
                let resolved = effectiveTier(account: acct, quota: existing)
                if resolved == acct.tier {
                    nextTier = acct.tier
                    nextLabel = acct.tierLabel
                    nextSource = acct.tierSource
                } else {
                    nextTier = existing.tier
                    nextLabel = existing.tierLabel
                    nextSource = existing.tierSource
                }
            } else {
                nextTier = existing.tier
                nextLabel = existing.tierLabel
                nextSource = existing.tierSource
            }
            updated[acct.alias] = existing.reconcilingMetadata(
                tier: nextTier,
                tierLabel: nextLabel,
                tierSource: nextSource,
                note: acct.note,
                disabled: acct.disabled
            )
        }
        quotaByAlias = updated
    }

    @discardableResult
    public func reconcileAccountMetadata(from quotaAccounts: [AccountQuota]) -> Bool {
        guard !accounts.isEmpty, !quotaAccounts.isEmpty else { return false }
        let byAlias = Dictionary(uniqueKeysWithValues: quotaAccounts.map { ($0.alias, $0) })
        var updated = accounts
        var changed = false
        for idx in updated.indices {
            let acct = updated[idx]
            guard let q = byAlias[acct.alias] else { continue }
            let aSrc = acct.tierSource.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let qSrc = q.tierSource.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let nextTier: AccountTier
            let nextLabel: String
            let nextSource: String
            if aSrc == "manual" && acct.tier != .unknown {
                nextTier = acct.tier
                nextLabel = acct.tierLabel
                nextSource = acct.tierSource
            } else if q.stale && acct.tier != .unknown {
                nextTier = acct.tier
                nextLabel = acct.tierLabel
                nextSource = acct.tierSource
            } else if q.tier != .unknown && qSrc != "manual" {
                let resolved = effectiveTier(account: acct, quota: q)
                if resolved == q.tier {
                    nextTier = q.tier
                    nextLabel = q.tierLabel
                    nextSource = q.tierSource
                } else {
                    nextTier = acct.tier
                    nextLabel = acct.tierLabel
                    nextSource = acct.tierSource
                }
            } else {
                nextTier = acct.tier
                nextLabel = acct.tierLabel
                nextSource = acct.tierSource
            }
            let reconciled = acct.reconcilingMetadata(
                tier: nextTier,
                tierLabel: nextLabel,
                tierSource: nextSource,
                note: q.stale ? acct.note : q.note,
                disabled: q.stale ? acct.disabled : q.disabled
            )
            if reconciled != acct {
                updated[idx] = reconciled
                changed = true
            }
        }
        if changed {
            accounts = updated
            accountsVersion &+= 1
        }
        return changed
    }

    private func setBanner(_ message: String, isError: Bool, fromRefresh: Bool = false) {
        bannerMessage = message
        bannerIsError = isError
        bannerFromRefresh = fromRefresh
    }

    public func clearBanner() {
        bannerMessage = nil
        bannerIsError = false
        bannerFromRefresh = false
    }

    public func refreshAll(preserveBanner: Bool = false) async {
        guard let runner else {
            if !preserveBanner {
                setBanner(CLIError.cliNotFound.localizedDescription, isError: true, fromRefresh: true)
            }
            return
        }
        refreshGeneration &+= 1
        let gen = refreshGeneration
        inFlightRefreshes += 1
        isLoading = true
        defer {
            inFlightRefreshes = max(0, inFlightRefreshes - 1)
            isLoading = inFlightRefreshes > 0
        }

        let startMetaVersion = metaMutationVersion
        do {
            async let acctsTask = runner.listAccounts()
            async let hostsTask = runner.listHosts()
            async let statusTask = runner.allStatus()

            let (newAccounts, newHostsResp) = try await (acctsTask, hostsTask)
            if gen == refreshGeneration {
                if metaMutationVersion == startMetaVersion || accounts.isEmpty {
                    accounts = newAccounts
                    accountsVersion &+= 1
                    reconcileQuotaMetadata(from: newAccounts)
                }
                configuredHosts = newHostsResp.hosts
                configPath = newHostsResp.configPath
                selfHostName = newHostsResp.selfHost
            }

            let rawStatuses = try await statusTask
            guard gen == refreshGeneration else { return }
            hostStatuses = mergeHostStatuses(previous: hostStatuses, incoming: rawStatuses)
            lastUpdated = Date()
            onLocalFilesMutated?()

            if !preserveBanner {
                let unreachableCount = hostStatuses.filter { !$0.reachable }.count
                if unreachableCount > 0 {
                    setBanner(l10n.bannerHostsUnreachable(unreachableCount), isError: true, fromRefresh: true)
                } else if bannerFromRefresh {
                    clearBanner()
                }
            }
        } catch {
            guard gen == refreshGeneration else { return }
            // Preserve previously displayed state on refresh error.
            if !preserveBanner {
                setBanner(error.localizedDescription, isError: true, fromRefresh: true)
            }
        }
    }

    public func refreshAccountsOnly() async {
        guard let runner else { return }
        let startMetaVersion = metaMutationVersion
        do {
            let newAccounts = try await runner.listAccounts()
            if metaMutationVersion == startMetaVersion || accounts.isEmpty {
                accounts = newAccounts
                accountsVersion &+= 1
                reconcileQuotaMetadata(from: newAccounts)
            }
            onLocalFilesMutated?()
        } catch {
            // Keep existing accounts on background watch error.
        }
    }

    private func refreshSingleHost(_ host: String) async {
        guard let runner else { return }
        if hostStatuses.isEmpty {
            await refreshAll(preserveBanner: true)
            return
        }
        let startMetaVersion = metaMutationVersion
        do {
            async let acctsTask = runner.listAccounts()
            async let statusTask = runner.allStatus(hosts: [host])
            let (newAccounts, updatedRows) = try await (acctsTask, statusTask)
            if metaMutationVersion == startMetaVersion || accounts.isEmpty {
                accounts = newAccounts
                accountsVersion &+= 1
                reconcileQuotaMetadata(from: newAccounts)
            }
            let mergedUpdated = mergeHostStatuses(previous: hostStatuses, incoming: updatedRows)
            var nextStatuses = hostStatuses
            for row in mergedUpdated {
                if let idx = nextStatuses.firstIndex(where: { $0.host == row.host }) {
                    nextStatuses[idx] = row
                } else {
                    nextStatuses.append(row)
                }
            }
            hostStatuses = nextStatuses
            lastUpdated = Date()
            onLocalFilesMutated?()
        } catch {
            // Preserve operation banner and existing hostStatuses on scoped refresh error.
        }
    }

    public func handleWatchedChanges(_ changed: Set<WatchedFileKind>) async {
        if changed.contains(.meta), !isLoading, busyTarget == nil {
            await refreshAccountsOnly()
        }
        if changed.contains(.quota), !quotaLoading, busyTarget == nil {
            await refreshQuota(force: false)
        }
    }

    public func switchHost(_ host: String, to alias: String) async {
        guard let runner else { return }
        busyTarget = host
        defer { busyTarget = nil }

        do {
            let results = try await runner.switchHosts(assignments: ["\(host)=\(alias)"])
            onLocalFilesMutated?()
            if let failed = results.first(where: { !$0.ok }) {
                setBanner("[\(failed.host)] \(failed.detail)", isError: true)
            } else if let first = results.first, let reopen = first.reopenStatus, reopen != "not-requested" && reopen != "restarted" && reopen != "not-running" {
                setBanner("[\(first.host)] \(first.detail.isEmpty ? reopen : first.detail)", isError: true)
            } else {
                setBanner(l10n.bannerSwitchedHost(host, to: alias), isError: false)
            }
            await refreshSingleHost(host)
        } catch {
            setBanner(error.localizedDescription, isError: true)
        }
    }

    public func switchAllHosts(to alias: String) async {
        guard let runner else { return }
        busyTarget = "ALL"
        defer { busyTarget = nil }

        do {
            let results = try await runner.switchHosts(assignments: [alias])
            onLocalFilesMutated?()
            let failures = results.filter { !$0.ok }
            if failures.isEmpty {
                setBanner(l10n.bannerSwitchedAllHosts(results.count, to: alias), isError: false)
            } else {
                setBanner(failures.map { "[\($0.host)] \($0.detail)" }.joined(separator: "; "), isError: true)
            }
            await refreshAll(preserveBanner: true)
        } catch {
            setBanner(error.localizedDescription, isError: true)
        }
    }

    public func syncAll(withScript: Bool) async {
        guard let runner else { return }
        busyTarget = "SYNC"
        defer { busyTarget = nil }

        do {
            _ = try await runner.sync(withScript: withScript)
            setBanner(l10n.bannerSynced(withScript: withScript), isError: false)
            await refreshAll(preserveBanner: true)
        } catch {
            setBanner(error.localizedDescription, isError: true)
        }
    }

    public func reopenLocalAntigravityApp(forAccount account: String) async {
        guard let runner else { return }
        if isInsideAgentSession {
            setBanner(l10n.agentSessionNotice, isError: true)
            return
        }
        if let localHost = hostStatuses.first(where: { $0.sshTarget == nil }), localHost.clientBusy {
            setBanner(l10n.busyReopenNotice(localHost.activeTrajectories), isError: true)
            return
        }
        busyTarget = selfHostName
        defer { busyTarget = nil }

        do {
            let result = try await runner.reopenLocalAppJSON(account: account)
            onLocalFilesMutated?()
            let formatted = l10n.reopenStatusMessage(result)
            setBanner(formatted.text, isError: formatted.isError)
            await refreshSingleHost(selfHostName)
        } catch {
            setBanner(error.localizedDescription, isError: true)
        }
    }

    public func updateAccountMeta(
        alias: String,
        note: String? = nil,
        disabled: Bool? = nil,
        tier: String? = nil
    ) async {
        guard let runner else { return }
        busyTarget = alias
        defer { busyTarget = nil }

        do {
            let meta = try await runner.updateMeta(alias: alias, note: note, disabled: disabled, tier: tier)
            onLocalFilesMutated?()
            var foundAccount = false
            if let idx = accounts.firstIndex(where: { $0.alias == alias }) {
                accounts[idx] = accounts[idx].reconcilingMetadata(
                    tier: meta.tier,
                    tierLabel: meta.tierLabel,
                    tierSource: meta.tierSource,
                    note: meta.note,
                    disabled: meta.disabled
                )
                foundAccount = true
            }
            if let existing = quotaByAlias[alias] {
                quotaByAlias[alias] = existing.reconcilingMetadata(
                    tier: meta.tier,
                    tierLabel: meta.tierLabel,
                    tierSource: meta.tierSource,
                    note: meta.note,
                    disabled: meta.disabled
                )
            }
            accountsVersion &+= 1
            metaMutationVersion &+= 1
            setBanner(language == .zhHant ? "已更新 \(alias) 設定。" : "Updated settings for \(alias).", isError: false)
            if !foundAccount {
                let expectedVer = metaMutationVersion
                if let refreshed = try? await runner.listAccounts(), metaMutationVersion == expectedVer {
                    accounts = refreshed
                    accountsVersion &+= 1
                    reconcileQuotaMetadata(from: refreshed)
                }
            }
        } catch {
            setBanner(error.localizedDescription, isError: true)
        }
    }

    public func exportConfig(to path: String) async {
        guard let runner else { return }
        do {
            _ = try await runner.exportConfig(outputPath: path)
            setBanner(
                language == .zhHant
                    ? "已匯出非機密設定至 \((path as NSString).lastPathComponent)。"
                    : "Exported non-secret config to \((path as NSString).lastPathComponent).",
                isError: false
            )
        } catch {
            setBanner(error.localizedDescription, isError: true)
        }
    }

    public func importConfig(from path: String) async {
        guard let runner else { return }
        do {
            _ = try await runner.importConfig(inputPath: path)
            metaMutationVersion &+= 1
            onLocalFilesMutated?()
            setBanner(
                language == .zhHant
                    ? "已匯入設定：\((path as NSString).lastPathComponent)。"
                    : "Imported config from \((path as NSString).lastPathComponent).",
                isError: false
            )
            await refreshAll(preserveBanner: true)
        } catch {
            setBanner(error.localizedDescription, isError: true)
        }
    }

    public func loadLocalStats(
        days: StatsWindow? = nil,
        scope: StatsScope? = nil,
        force: Bool = false
    ) async {
        guard let runner else {
            statsError = CLIError.cliNotFound.localizedDescription
            return
        }
        let targetWindow = days ?? statsWindow
        if let days {
            statsWindow = days
        }
        let targetScope = scope ?? statsScope
        if let scope {
            statsScope = scope
        }
        if !force,
           !statsLoading,
           let existing = statsReport,
           existing.days == targetWindow.cliValue,
           existing.scope == targetScope.cliValue
        {
            return
        }

        statsRequestID &+= 1
        let reqID = statsRequestID
        statsLoading = true
        statsError = nil

        do {
            let report = try await runner.localStats(days: targetWindow, allHosts: targetScope == .allHosts)
            guard reqID == statsRequestID else { return }
            statsReport = report
            statsUpdatedAt = Date()
            statsLoading = false
        } catch {
            guard reqID == statsRequestID else { return }
            statsError = error.localizedDescription
            statsLoading = false
        }
    }

    public func captureLocalToken(alias: String?) async {
        guard let runner else { return }
        busyTarget = selfHostName
        defer { busyTarget = nil }

        do {
            let res = try await runner.saveActiveCredential(alias: alias)
            metaMutationVersion &+= 1
            onLocalFilesMutated?()
            setBanner(l10n.bannerSavedToken(alias: res.alias, rtHash: res.rtHash), isError: false)
            await refreshSingleHost(selfHostName)
        } catch {
            setBanner(error.localizedDescription, isError: true)
        }
    }

    public func startAddAccount(alias: String, restorePrev: Bool) async {
        guard let runner else { return }
        let cleaned = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            setBanner(l10n.bannerEnterAliasFirst, isError: true)
            return
        }
        do {
            try await runner.launchAddAccountInTerminal(alias: cleaned, restorePrev: restorePrev)
            setBanner(l10n.bannerOpenedTerminalSignIn(cleaned), isError: false)
        } catch {
            setBanner(error.localizedDescription, isError: true)
        }
    }

    public func removeAccount(alias: String, allHosts: Bool) async {
        guard let runner else { return }
        busyTarget = alias
        defer { busyTarget = nil }

        do {
            try await runner.removeAccount(exact: alias, allHosts: allHosts)
            onLocalFilesMutated?()
            quotaByAlias.removeValue(forKey: alias)
            accounts.removeAll { $0.alias == alias }
            accountsVersion &+= 1
            metaMutationVersion &+= 1
            setBanner(l10n.bannerRemovedAccount(alias), isError: false)
            await refreshAll(preserveBanner: true)
        } catch {
            setBanner(error.localizedDescription, isError: true)
        }
    }

    public func scanSsh() async {
        guard let runner else { return }
        do {
            sshCandidates = try await runner.scanSshHosts()
        } catch {
            setBanner(error.localizedDescription, isError: true)
        }
    }

    public func addHost(name: String, sshTarget: String?) async {
        guard let runner else { return }
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            setBanner(l10n.bannerEnterHostNameFirst, isError: true)
            return
        }
        do {
            try await runner.addHost(name: cleaned, sshTarget: sshTarget)
            setBanner(l10n.bannerAddedHost(cleaned), isError: false)
            await scanSsh()
            await refreshAll(preserveBanner: true)
        } catch {
            setBanner(error.localizedDescription, isError: true)
        }
    }

    public func removeHost(name: String) async {
        guard let runner else { return }
        do {
            try await runner.removeHost(name: name)
            setBanner(l10n.bannerRemovedHost(name), isError: false)
            await scanSsh()
            await refreshAll(preserveBanner: true)
        } catch {
            setBanner(error.localizedDescription, isError: true)
        }
    }

    public func refreshQuota(force: Bool = false) async {
        guard let runner, !quotaLoading else { return }
        quotaLoading = true
        defer { quotaLoading = false }

        let startMetaVersion = metaMutationVersion
        do {
            let report = try await runner.quota(refresh: force)
            onLocalFilesMutated?()
            var next: [String: AccountQuota] = [:]
            for acct in report.accounts {
                next[acct.alias] = acct
            }
            if metaMutationVersion == startMetaVersion {
                quotaByAlias = next
                reconcileAccountMetadata(from: report.accounts)
            } else {
                // Preserve newer local metadata mutations (updateAccountMeta / removeAccount) made while quota was in flight.
                let validAliases = Set(accounts.map(\.alias))
                var merged: [String: AccountQuota] = [:]
                for (alias, q) in next where validAliases.isEmpty || validAliases.contains(alias) {
                    merged[alias] = q
                }
                quotaByAlias = merged
                reconcileQuotaMetadata(from: accounts)
            }
            quotaUpdated = Date()
        } catch {
            setBanner(error.localizedDescription, isError: true)
        }
    }

    public func checkForUpdates(manual: Bool) async {
        if !manual, let last = preferences.object(forKey: Self.lastUpdateCheckKey) as? Date {
            if Date().timeIntervalSince(last) < 24 * 60 * 60 {
                return
            }
        }
        do {
            let info = try await UpdateChecker.fetchLatest()
            latestRelease = info
            preferences.set(Date(), forKey: Self.lastUpdateCheckKey)
            if manual {
                if UpdateChecker.isNewer(info.tag, than: appVersion) {
                    setBanner(l10n.bannerUpdateAvailable(info.tag), isError: false)
                } else {
                    setBanner(l10n.bannerOnLatestVersion(appVersion), isError: false)
                }
            }
        } catch {
            if manual {
                setBanner(error.localizedDescription, isError: true)
            }
        }
    }
}
