import Foundation
import Observation

@MainActor
@Observable
public final class AppState {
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
    public var accountSort: AccountSortMode {
        didSet {
            if oldValue != accountSort {
                accountSort.save(to: userDefaults)
            }
        }
    }

    public var updateAvailable: Bool {
        guard let latestRelease else { return false }
        return UpdateChecker.isNewer(latestRelease.tag, than: appVersion)
    }

    public let cliPath: String?
    public let isInsideAgentSession: Bool

    private let runner: CLIRunner?
    private let userDefaults: UserDefaults

    public init(
        cliPath: String? = CLIRunner.discoverCLIPath(),
        environmentOverrides: [String: String] = [:],
        userDefaults: UserDefaults = .standard
    ) {
        self.cliPath = cliPath
        self.runner = cliPath.map { CLIRunner(cliPath: $0, environmentOverrides: environmentOverrides) }
        self.userDefaults = userDefaults
        self.accountSort = AccountSortMode.load(from: userDefaults)
        self.isInsideAgentSession = ProcessInfo.processInfo.environment["ANTIGRAVITY_AGENT"] == "1"
        let rawVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let trimmed = rawVersion?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.appVersion = trimmed.isEmpty ? "dev" : trimmed
    }

    public func sortedAccounts(readyOnly: Bool = false) -> [AccountItem] {
        sortAccounts(accounts, quotaByAlias: quotaByAlias, mode: accountSort, readyOnly: readyOnly)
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
        isLoading = true
        defer { isLoading = false }

        do {
            async let acctsTask = runner.listAccounts()
            async let hostsTask = runner.listHosts()
            async let statusTask = runner.allStatus()

            let (newAccounts, newHostsResp, rawStatuses) = try await (acctsTask, hostsTask, statusTask)
            accounts = newAccounts
            configuredHosts = newHostsResp.hosts
            configPath = newHostsResp.configPath
            selfHostName = newHostsResp.selfHost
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
            // Preserve previously displayed state on refresh error.
            bannerMessage = error.localizedDescription
            bannerIsError = true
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
            bannerMessage = "Active Antigravity agent session detected; please reopen Antigravity.app manually with Cmd+Q."
            bannerIsError = false
            return
        }
        busyTarget = selfHostName
        defer { busyTarget = nil }

        do {
            _ = try await runner.reopenLocalApp(account: account)
            bannerMessage = "Reopened Antigravity.app."
            bannerIsError = false
            await refreshAll()
        } catch {
            bannerMessage = error.localizedDescription
            bannerIsError = true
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

        do {
            let report = try await runner.quota(refresh: force)
            var next: [String: AccountQuota] = [:]
            for acct in report.accounts {
                next[acct.alias] = acct
            }
            quotaByAlias = next
            quotaUpdated = Date()
        } catch {
            bannerMessage = error.localizedDescription
            bannerIsError = true
        }
    }

    public func checkForUpdates(manual: Bool) async {
        let lastCheckKey = "lastUpdateCheck"
        if !manual, let last = userDefaults.object(forKey: lastCheckKey) as? Date {
            if Date().timeIntervalSince(last) < 24 * 60 * 60 {
                return
            }
        }
        do {
            let info = try await UpdateChecker.fetchLatest()
            latestRelease = info
            userDefaults.set(Date(), forKey: lastCheckKey)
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
