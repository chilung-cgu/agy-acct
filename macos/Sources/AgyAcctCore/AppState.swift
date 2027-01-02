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

    private let runner: CLIRunner?
    private let preferences: PreferencesStore
    private var refreshGeneration: UInt64 = 0
    private var inFlightRefreshes: Int = 0
    private var accountsVersion: UInt64 = 0
    private var metaMutationVersion: UInt64 = 0
    private var statsRequestID: UInt64 = 0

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
            if acct.tier != .unknown || qSrc == "manual" || aSrc == "manual" {
                nextTier = acct.tier
                nextLabel = acct.tierLabel
                nextSource = acct.tierSource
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
            let nextTier: AccountTier
            let nextLabel: String
            let nextSource: String
            if q.tier != .unknown {
                nextTier = q.tier
                nextLabel = q.tierLabel
                nextSource = q.tierSource
            } else {
                nextTier = acct.tier
                nextLabel = acct.tierLabel
                nextSource = acct.tierSource
            }
            let reconciled = acct.reconcilingMetadata(
                tier: nextTier,
                tierLabel: nextLabel,
                tierSource: nextSource,
                note: q.note,
                disabled: q.disabled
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

    public func clearBanner() {
        bannerMessage = nil
        bannerIsError = false
    }

    public func refreshAll() async {
        guard let runner else {
            bannerMessage = CLIError.cliNotFound.localizedDescription
            bannerIsError = true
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

        let startAccountsVersion = accountsVersion
        do {
            async let acctsTask = runner.listAccounts()
            async let hostsTask = runner.listHosts()
            async let statusTask = runner.allStatus()

            let (newAccounts, newHostsResp) = try await (acctsTask, hostsTask)
            if gen == refreshGeneration {
                if accountsVersion == startAccountsVersion || accounts.isEmpty {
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

            let unreachableCount = hostStatuses.filter { !$0.reachable }.count
            if unreachableCount > 0 {
                bannerMessage = "\(unreachableCount) host(s) unreachable; showing last known account state."
                bannerIsError = true
            } else if bannerIsError {
                clearBanner()
            }
        } catch {
            guard gen == refreshGeneration else { return }
            // Preserve previously displayed state on refresh error.
            bannerMessage = error.localizedDescription
            bannerIsError = true
        }
    }

    public func handleWatchedChanges(_ changed: Set<WatchedFileKind>) async {
        if changed.contains(.meta), !isLoading {
            await refreshAll()
        }
        if changed.contains(.quota), !quotaLoading {
            await refreshQuota(force: false)
        }
    }

    public func switchHost(_ host: String, to alias: String) async {
        guard let runner else { return }
        busyTarget = host
        defer { busyTarget = nil }

        do {
            let results = try await runner.switchHosts(assignments: ["\(host)=\(alias)"])
            if let failed = results.first(where: { !$0.ok }) {
                bannerMessage = "[\(failed.host)] \(failed.detail)"
                bannerIsError = true
            } else if let first = results.first, let reopen = first.reopenStatus, reopen != "not-requested" && reopen != "restarted" && reopen != "not-running" {
                bannerMessage = "[\(first.host)] \(first.detail.isEmpty ? reopen : first.detail)"
                bannerIsError = true
            } else {
                bannerMessage = "Switched \(host) to \(alias)."
                bannerIsError = false
            }
            await refreshAll()
        } catch {
            bannerMessage = error.localizedDescription
            bannerIsError = true
        }
    }

    public func switchAllHosts(to alias: String) async {
        guard let runner else { return }
        busyTarget = "ALL"
        defer { busyTarget = nil }

        do {
            let results = try await runner.switchHosts(assignments: [alias])
            let failures = results.filter { !$0.ok }
            if failures.isEmpty {
                bannerMessage = "Switched \(results.count) host(s) to \(alias)."
                bannerIsError = false
            } else {
                bannerMessage = failures.map { "[\($0.host)] \($0.detail)" }.joined(separator: "; ")
                bannerIsError = true
            }
            await refreshAll()
        } catch {
            bannerMessage = error.localizedDescription
            bannerIsError = true
        }
    }

    public func syncAll(withScript: Bool) async {
        guard let runner else { return }
        busyTarget = "SYNC"
        defer { busyTarget = nil }

        do {
            _ = try await runner.sync(withScript: withScript)
            bannerMessage = withScript ? "Synced script and accounts to remote hosts." : "Synced accounts to remote hosts."
            bannerIsError = false
            await refreshAll()
        } catch {
            bannerMessage = error.localizedDescription
            bannerIsError = true
        }
    }

    public func reopenLocalAntigravityApp(forAccount account: String) async {
        guard let runner else { return }
        if isInsideAgentSession {
            bannerMessage = l10n.agentSessionNotice
            bannerIsError = true
            return
        }
        if let localHost = hostStatuses.first(where: { $0.sshTarget == nil }), localHost.clientBusy {
            bannerMessage = l10n.busyReopenNotice(localHost.activeTrajectories)
            bannerIsError = true
            return
        }
        busyTarget = selfHostName
        defer { busyTarget = nil }

        do {
            let result = try await runner.reopenLocalAppJSON(account: account)
            let formatted = l10n.reopenStatusMessage(result)
            bannerMessage = formatted.text
            bannerIsError = formatted.isError
            await refreshAll()
        } catch {
            bannerMessage = error.localizedDescription
            bannerIsError = true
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
            bannerMessage = language == .zhHant ? "已更新 \(alias) 設定。" : "Updated settings for \(alias)."
            bannerIsError = false
            if !foundAccount {
                let expectedVer = accountsVersion
                if let refreshed = try? await runner.listAccounts(), accountsVersion == expectedVer {
                    accounts = refreshed
                    accountsVersion &+= 1
                    reconcileQuotaMetadata(from: refreshed)
                }
            }
        } catch {
            bannerMessage = error.localizedDescription
            bannerIsError = true
        }
    }

    public func exportConfig(to path: String) async {
        guard let runner else { return }
        do {
            _ = try await runner.exportConfig(outputPath: path)
            bannerMessage = language == .zhHant
                ? "已匯出非機密設定至 \((path as NSString).lastPathComponent)。"
                : "Exported non-secret config to \((path as NSString).lastPathComponent)."
            bannerIsError = false
        } catch {
            bannerMessage = error.localizedDescription
            bannerIsError = true
        }
    }

    public func importConfig(from path: String) async {
        guard let runner else { return }
        do {
            _ = try await runner.importConfig(inputPath: path)
            bannerMessage = language == .zhHant
                ? "已匯入設定：\((path as NSString).lastPathComponent)。"
                : "Imported config from \((path as NSString).lastPathComponent)."
            bannerIsError = false
            await refreshAll()
        } catch {
            bannerMessage = error.localizedDescription
            bannerIsError = true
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
            bannerMessage = "Updated saved token for \(res.alias) (\(res.rtHash))."
            bannerIsError = false
            await refreshAll()
        } catch {
            bannerMessage = error.localizedDescription
            bannerIsError = true
        }
    }

    public func startAddAccount(alias: String, restorePrev: Bool) async {
        guard let runner else { return }
        let cleaned = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            bannerMessage = "Enter an alias name first (e.g. work or personal)."
            bannerIsError = true
            return
        }
        do {
            try await runner.launchAddAccountInTerminal(alias: cleaned, restorePrev: restorePrev)
            bannerMessage = "Opened Terminal for official OAuth sign-in (`\(cleaned)`). Click Refresh after signing in."
            bannerIsError = false
        } catch {
            bannerMessage = error.localizedDescription
            bannerIsError = true
        }
    }

    public func removeAccount(alias: String, allHosts: Bool) async {
        guard let runner else { return }
        busyTarget = alias
        defer { busyTarget = nil }

        do {
            try await runner.removeAccount(exact: alias, allHosts: allHosts)
            quotaByAlias.removeValue(forKey: alias)
            accounts.removeAll { $0.alias == alias }
            accountsVersion &+= 1
            metaMutationVersion &+= 1
            bannerMessage = "Removed saved account \(alias)."
            bannerIsError = false
            await refreshAll()
        } catch {
            bannerMessage = error.localizedDescription
            bannerIsError = true
        }
    }

    public func scanSsh() async {
        guard let runner else { return }
        do {
            sshCandidates = try await runner.scanSshHosts()
        } catch {
            bannerMessage = error.localizedDescription
            bannerIsError = true
        }
    }

    public func addHost(name: String, sshTarget: String?) async {
        guard let runner else { return }
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            bannerMessage = "Enter a host name first."
            bannerIsError = true
            return
        }
        do {
            try await runner.addHost(name: cleaned, sshTarget: sshTarget)
            bannerMessage = "Added host \(cleaned)."
            bannerIsError = false
            await scanSsh()
            await refreshAll()
        } catch {
            bannerMessage = error.localizedDescription
            bannerIsError = true
        }
    }

    public func removeHost(name: String) async {
        guard let runner else { return }
        do {
            try await runner.removeHost(name: name)
            bannerMessage = "Removed host \(name)."
            bannerIsError = false
            await scanSsh()
            await refreshAll()
        } catch {
            bannerMessage = error.localizedDescription
            bannerIsError = true
        }
    }

    public func refreshQuota(force: Bool = false) async {
        guard let runner, !quotaLoading else { return }
        quotaLoading = true
        defer { quotaLoading = false }

        let startMetaVersion = metaMutationVersion
        do {
            let report = try await runner.quota(refresh: force)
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
            bannerMessage = error.localizedDescription
            bannerIsError = true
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
                    bannerMessage = "Update available: \(info.tag)"
                    bannerIsError = false
                } else {
                    bannerMessage = "You're on the latest version (v\(appVersion))"
                    bannerIsError = false
                }
            }
        } catch {
            if manual {
                bannerMessage = error.localizedDescription
                bannerIsError = true
            }
        }
    }
}
