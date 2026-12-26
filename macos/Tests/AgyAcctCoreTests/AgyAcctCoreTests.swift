import Foundation
import Testing
@testable import AgyAcctCore

@Suite("AgyAcctCore Tests")
struct AgyAcctCoreTests {
    @Test("Decodes account list JSON payload")
    func decodeAccounts() throws {
        let json = """
        [
          {
            "alias": "work",
            "email": "work@example.com",
            "updated_at": "2026-12-05T12:00:00+00:00",
            "updated_display": "2026-12-05 20:00",
            "rt_hash": "abcd123456",
            "active": true,
            "active_exact": true
          }
        ]
        """
        let items = try JSONDecoder().decode([AccountItem].self, from: Data(json.utf8))
        #expect(items.count == 1)
        #expect(items[0].alias == "work")
        #expect(items[0].activeExact == true)
    }

    @Test("Decodes HostStatus with can_update_saved and SaveResult")
    func decodeSaveAndUpdateFields() throws {
        let hostJson = """
        {
          "host": "local",
          "reachable": true,
          "active_email": "work@example.com",
          "rt_hash": "fresh12345",
          "app2_runtime": "UI=work@example.com; running_pids=[123]",
          "saved_alias": "work",
          "saved_rt_hash": "older67890",
          "can_update_saved": true,
          "warnings": [],
          "notes": ["Live token differs"]
        }
        """
        let st = try JSONDecoder().decode(HostStatus.self, from: Data(hostJson.utf8))
        #expect(st.savedAlias == "work")
        #expect(st.savedRtHash == "older67890")
        #expect(st.canUpdateSaved == true)

        let saveJson = """
        {"alias": "work", "email": "work@example.com", "rt_hash": "fresh12345", "updated": true}
        """
        let sr = try JSONDecoder().decode(SaveResult.self, from: Data(saveJson.utf8))
        #expect(sr.alias == "work")
        #expect(sr.rtHash == "fresh12345")
        #expect(sr.updated == true)
    }

    @Test("Preserves prior reading when host becomes unreachable")
    func mergePreservesStaleState() {
        let previous = [
            HostStatus(
                host: "dev-linux",
                hostname: "dev-box",
                os: "Linux",
                sshTarget: "dev-box",
                reachable: true,
                activeEmail: "work@example.com",
                rtHash: "1122334455",
                app2Runtime: "ssh_ls=not running"
            )
        ]
        let incoming = [
            HostStatus(
                host: "dev-linux",
                sshTarget: "dev-box",
                reachable: false,
                activeEmail: nil,
                rtHash: "-",
                app2Runtime: "unreachable",
                warnings: ["Connection timed out"]
            )
        ]

        let merged = mergeHostStatuses(previous: previous, incoming: incoming)
        #expect(merged.count == 1)
        #expect(merged[0].reachable == false)
        #expect(merged[0].stalePreserved == true)
        #expect(merged[0].activeEmail == "work@example.com")
        #expect(merged[0].rtHash == "1122334455")
        #expect(merged[0].warnings == ["Connection timed out"])
    }

    @Test("shellQuote handles spaces and single quotes safely")
    func shellQuoting() {
        #expect(shellQuote("simple") == "'simple'")
        #expect(shellQuote("a b'c") == "'a b'\"'\"'c'")
    }

    @Test("CLIRunner executes real CLI inside isolated temp HOME")
    func isolatedCliIntegration() async throws {
        let fileDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let repoRoot = fileDir
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let cliPath = repoRoot.appendingPathComponent("cli/agy-acct").path
        #expect(FileManager.default.isExecutableFile(atPath: cliPath))

        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-acct-swift-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let env = [
            "HOME": tmpRoot.path,
            "XDG_CONFIG_HOME": tmpRoot.appendingPathComponent(".config").path,
        ]
        let runner = CLIRunner(cliPath: cliPath, environmentOverrides: env)
        try await runner.initLocalConfig(selfHost: "local", hosts: ["local"])

        let hostsResp = try await runner.listHosts()
        #expect(hostsResp.selfHost == "local")
        #expect(hostsResp.hosts.map(\.host) == ["local"])

        let accounts = try await runner.listAccounts()
        #expect(accounts.isEmpty)

        let statuses = try await runner.allStatus()
        #expect(statuses.count == 1)
        #expect(statuses[0].host == "local")
        #expect(statuses[0].reachable == true)
    }

    @Test("Decodes QuotaReport with disabled bucket and error account")
    func decodeQuotaReport() throws {
        let json = """
        {
          "version": "0.2.0",
          "generated_at": "2026-12-09T02:35:00Z",
          "accounts": [
            {
              "alias": "work",
              "email": "work@example.com",
              "ok": true,
              "source": "live",
              "fetched_at": "2026-12-09T02:35:00Z",
              "from_cache": false,
              "stale": false,
              "error": null,
              "needs_login": false,
              "token_rotated": false,
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    {
                      "id": "gemini-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 0.45,
                      "reset_time": "2026-12-13T06:05:11Z"
                    },
                    {
                      "id": "gemini-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 0.85,
                      "reset_time": "2026-12-09T07:35:04Z"
                    }
                  ]
                },
                {
                  "name": "Claude and GPT models",
                  "buckets": [
                    {
                      "id": "3p-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 0.12,
                      "reset_time": "2026-12-14T14:59:46Z"
                    },
                    {
                      "id": "3p-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "disabled": true,
                      "remaining_fraction": 1
                    }
                  ]
                }
              ]
            },
            {
              "alias": "expired",
              "email": "expired@example.com",
              "ok": false,
              "source": "saved",
              "error": "Error: Please sign in",
              "needs_login": true,
              "groups": []
            }
          ]
        }
        """
        let report = try JSONDecoder().decode(QuotaReport.self, from: Data(json.utf8))
        #expect(report.version == "0.2.0")
        #expect(report.accounts.count == 2)
        let work = report.accounts[0]
        #expect(work.ok == true)
        #expect(work.groups.count == 2)
        #expect(work.groups[0].shortName == "Gemini")
        #expect(work.groups[0].effectiveFraction == 0.45)
        #expect(work.groups[1].shortName == "Claude/GPT")
        #expect(work.groups[1].buckets[1].disabled == true)
        #expect(work.groups[1].effectiveFraction == 0.12)

        let expired = report.accounts[1]
        #expect(expired.ok == false)
        #expect(expired.needsLogin == true)
    }

    @Test("formatCountdown formats days, hours, minutes, and now")
    func countdownFormatting() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(formatCountdown(to: now.addingTimeInterval(2 * 86400 + 3 * 3600 + 30), now: now) == "2d 3h")
        #expect(formatCountdown(to: now.addingTimeInterval(3 * 3600 + 35 * 60 + 10), now: now) == "3h 35m")
        #expect(formatCountdown(to: now.addingTimeInterval(12 * 60 + 5), now: now) == "12m")
        #expect(formatCountdown(to: now.addingTimeInterval(-10), now: now) == "now")
    }

    @Test("UpdateChecker.isNewer compares semver tags accurately")
    func updateVersionComparison() {
        #expect(UpdateChecker.isNewer("v0.3.0", than: "0.2.0") == true)
        #expect(UpdateChecker.isNewer("0.2.0", than: "0.2.0") == false)
        #expect(UpdateChecker.isNewer("v0.10.0", than: "0.9.1") == true)
        #expect(UpdateChecker.isNewer("v0.2.0", than: "dev") == false)
    }

    @Test("Ready bucket detection distinguishes fresh CD vs active sliding CD")
    func readyBucketDetection() {
        let gemWeeklyReady = QuotaBucket(
            id: "gemini-weekly",
            name: "Weekly Limit Remaining",
            window: "weekly",
            remainingFraction: 1.0,
            resetTime: "2026-12-24T01:54:34Z",
            disabled: false,
            description: ""
        )
        let claudeReady = QuotaBucket(
            id: "3p-weekly",
            name: "Weekly Limit Remaining",
            window: "weekly",
            remainingFraction: 1.0,
            resetTime: nil,
            disabled: false,
            description: nil
        )
        let usedBucket = QuotaBucket(
            id: "gemini-5h",
            name: "Five Hour Limit Remaining",
            window: "5h",
            remainingFraction: 0.85,
            resetTime: "2026-12-17T06:11:14Z",
            disabled: false,
            description: "You have used some of your 5-hour limit."
        )
        let disabledBucket = QuotaBucket(
            id: "3p-5h",
            name: "Five Hour Limit Remaining",
            window: "5h",
            remainingFraction: 1.0,
            resetTime: nil,
            disabled: true,
            description: ""
        )

        #expect(gemWeeklyReady.isReady == true)
        #expect(claudeReady.isReady == true)
        #expect(usedBucket.isReady == false)
        #expect(disabledBucket.isReady == false)

        let readyAcct = AccountQuota(
            alias: "ready",
            ok: true,
            groups: [QuotaGroup(name: "Gemini Models", buckets: [gemWeeklyReady, usedBucket])]
        )
        #expect(readyAcct.isGeminiReady == true)
        #expect(readyAcct.isGeminiWeeklyReady == true)

        let notReadyAcct = AccountQuota(
            alias: "used",
            ok: true,
            groups: [QuotaGroup(name: "Gemini Models", buckets: [usedBucket])]
        )
        #expect(notReadyAcct.isGeminiReady == false)
        #expect(notReadyAcct.isGeminiWeeklyReady == false)
    }

    private func makeAccount(_ alias: String) -> AccountItem {
        AccountItem(
            alias: alias,
            email: "\(alias)@example.com",
            updatedDisplay: "2026-12-26 00:00",
            rtHash: "h-\(alias)",
            active: false,
            activeExact: false
        )
    }

    private func makeQuota(
        alias: String,
        ok: Bool = true,
        stale: Bool = false,
        needsLogin: Bool = false,
        error: String? = nil,
        weeklyFraction: Double? = 0.5,
        weeklyReset: String? = "2026-12-28T00:00:00Z",
        weeklyDesc: String? = "You have used some of your weekly limit.",
        includeWeekly: Bool = true,
        fiveHourFraction: Double? = 1.0,
        fiveHourDesc: String? = "",
        claudeFraction: Double? = 1.0
    ) -> AccountQuota {
        var gemBuckets: [QuotaBucket] = []
        if includeWeekly {
            gemBuckets.append(
                QuotaBucket(
                    id: "gemini-weekly",
                    name: "Weekly Limit Remaining",
                    window: "weekly",
                    remainingFraction: weeklyFraction,
                    resetTime: weeklyReset,
                    disabled: false,
                    description: weeklyDesc
                )
            )
        }
        gemBuckets.append(
            QuotaBucket(
                id: "gemini-5h",
                name: "Five Hour Limit Remaining",
                window: "5h",
                remainingFraction: fiveHourFraction,
                resetTime: "2026-12-27T05:00:00Z",
                disabled: false,
                description: fiveHourDesc
            )
        )
        let groups: [QuotaGroup]
        if ok || stale {
            groups = [
                QuotaGroup(name: "Gemini Models", buckets: gemBuckets),
                QuotaGroup(
                    name: "Claude and GPT models",
                    buckets: [
                        QuotaBucket(
                            id: "3p-weekly",
                            name: "Weekly Limit Remaining",
                            window: "weekly",
                            remainingFraction: claudeFraction,
                            resetTime: nil,
                            disabled: false,
                            description: ""
                        ),
                    ]
                ),
            ]
        } else {
            groups = []
        }
        return AccountQuota(
            alias: alias,
            email: "\(alias)@example.com",
            ok: ok,
            stale: stale,
            error: error,
            needsLogin: needsLogin,
            groups: groups
        )
    }

    @Test("Gemini CD Soonest enforces 4-tier ordering and 0.3% rounding edge case")
    func geminiCdSoonestFourTiers() {
        let aliases = [
            "t4_missing",
            "t4_no_weekly",
            "t3_zero_same_b",
            "t2_ready_z",
            "t1_same_low_b",
            "t4_err",
            "t3_tiny_soon",
            "t1_full_active",
            "t4_login",
            "t1_same_high",
            "t2_ready_a",
            "t1_early_low",
            "t3_zero_same_a",
            "t1_half_pct",
            "t4_no_reset",
            "t1_same_low_a",
            "t1_stale",
            "t3_zero_mid",
        ]
        let accounts = aliases.map(makeAccount)
        let quotas: [String: AccountQuota] = [
            "t1_early_low": makeQuota(alias: "t1_early_low", weeklyFraction: 0.20, weeklyReset: "2026-12-27T01:00:00Z"),
            "t1_same_high": makeQuota(alias: "t1_same_high", weeklyFraction: 0.80, weeklyReset: "2026-12-28T00:00:00Z"),
            "t1_same_low_a": makeQuota(alias: "t1_same_low_a", weeklyFraction: 0.40, weeklyReset: "2026-12-28T00:00:00Z"),
            "t1_same_low_b": makeQuota(alias: "t1_same_low_b", weeklyFraction: 0.40, weeklyReset: "2026-12-28T00:00:00Z"),
            "t1_half_pct": makeQuota(alias: "t1_half_pct", weeklyFraction: 0.005, weeklyReset: "2026-12-28T06:00:00.5Z"),
            "t1_full_active": makeQuota(alias: "t1_full_active", weeklyFraction: 1.0, weeklyReset: "2026-12-28T12:00:00Z", weeklyDesc: "You have used some of your weekly limit."),
            "t1_stale": makeQuota(alias: "t1_stale", ok: false, stale: true, weeklyFraction: 0.60, weeklyReset: "2026-12-29T00:00:00Z"),
            "t2_ready_a": makeQuota(alias: "t2_ready_a", weeklyFraction: 1.0, weeklyReset: "2026-12-26T00:00:00Z", weeklyDesc: ""),
            "t2_ready_z": makeQuota(alias: "t2_ready_z", weeklyFraction: 1.0, weeklyReset: nil, weeklyDesc: ""),
            "t3_tiny_soon": makeQuota(alias: "t3_tiny_soon", weeklyFraction: 0.003, weeklyReset: "2026-12-27T00:00:00Z"),
            "t3_zero_mid": makeQuota(alias: "t3_zero_mid", weeklyFraction: 0.0, weeklyReset: "2026-12-28T00:00:00Z"),
            "t3_zero_same_a": makeQuota(alias: "t3_zero_same_a", weeklyFraction: 0.0, weeklyReset: "2026-12-29T00:00:00Z"),
            "t3_zero_same_b": makeQuota(alias: "t3_zero_same_b", weeklyFraction: 0.0, weeklyReset: "2026-12-29T00:00:00Z"),
            "t4_err": makeQuota(alias: "t4_err", ok: false, error: "timed out"),
            "t4_login": makeQuota(alias: "t4_login", ok: false, needsLogin: true, error: "Please sign in"),
            "t4_no_reset": makeQuota(alias: "t4_no_reset", weeklyFraction: 0.50, weeklyReset: nil, weeklyDesc: "used"),
            "t4_no_weekly": makeQuota(alias: "t4_no_weekly", includeWeekly: false),
        ]

        let sorted = sortAccounts(accounts, quotaByAlias: quotas, mode: .geminiCdSoonest, readyOnly: false)
        #expect(sorted.map(\.alias) == [
            "t1_early_low",
            "t1_same_high",
            "t1_same_low_a",
            "t1_same_low_b",
            "t1_half_pct",
            "t1_full_active",
            "t1_stale",
            "t2_ready_a",
            "t2_ready_z",
            "t3_tiny_soon",
            "t3_zero_mid",
            "t3_zero_same_a",
            "t3_zero_same_b",
            "t4_err",
            "t4_login",
            "t4_missing",
            "t4_no_reset",
            "t4_no_weekly",
        ])

        // Hosts Switch menu uses readyOnly: false so all accounts remain selectable,
        // while Accounts tab readyOnly: true hides non-Ready accounts.
        let readyFiltered = sortAccounts(accounts, quotaByAlias: quotas, mode: .geminiCdSoonest, readyOnly: true)
        #expect(readyFiltered.count < sorted.count)
        #expect(readyFiltered.contains { $0.alias == "t2_ready_a" })
        #expect(!readyFiltered.contains { $0.alias == "t4_err" })
    }

    @Test("Sort modes and UserDefaults persistence work in isolated suite")
    @MainActor
    func sortPersistenceAndAllModes() {
        let suiteName = "io.github.agy-acct.tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            Issue.record("Failed to create isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Default when unset is .name
        #expect(AccountSortMode.load(from: defaults) == .name)

        let state1 = AppState(cliPath: nil, userDefaults: defaults)
        #expect(state1.accountSort == .name)
        state1.accountSort = .geminiCdSoonest
        #expect(defaults.string(forKey: AccountSortMode.defaultsKey) == "cd")

        // New AppState instance restores last chosen sort mode
        let state2 = AppState(cliPath: nil, userDefaults: defaults)
        #expect(state2.accountSort == .geminiCdSoonest)

        // Unknown stored value falls back cleanly to .name
        defaults.set("unknown-sort-mode", forKey: AccountSortMode.defaultsKey)
        #expect(AccountSortMode.load(from: defaults) == .name)

        // Verify AppState.sortedAccounts applies sort without hiding when readyOnly == false
        state2.accounts = [makeAccount("b_used"), makeAccount("a_ready"), makeAccount("c_claude")]
        state2.quotaByAlias = [
            "b_used": makeQuota(alias: "b_used", weeklyFraction: 0.40, weeklyReset: "2026-12-27T01:00:00Z", claudeFraction: 0.20),
            "a_ready": makeQuota(alias: "a_ready", weeklyFraction: 1.0, weeklyReset: nil, weeklyDesc: "", claudeFraction: 0.50),
            "c_claude": makeQuota(alias: "c_claude", weeklyFraction: 0.80, weeklyReset: "2026-12-30T01:00:00Z", claudeFraction: 0.95),
        ]
        #expect(state2.sortedAccounts(readyOnly: false).map(\.alias) == ["b_used", "c_claude", "a_ready"])
        state2.accountSort = .claude
        #expect(state2.sortedAccounts(readyOnly: false).map(\.alias) == ["c_claude", "a_ready", "b_used"])
        state2.accountSort = .gemini
        #expect(state2.sortedAccounts(readyOnly: false).map(\.alias) == ["a_ready", "c_claude", "b_used"])
        state2.accountSort = .geminiReady
        #expect(state2.sortedAccounts(readyOnly: false).map(\.alias) == ["a_ready", "c_claude", "b_used"])
        state2.accountSort = .name
        #expect(state2.sortedAccounts(readyOnly: false).map(\.alias) == ["a_ready", "b_used", "c_claude"])
    }

    @Test("switchMenuLabel shows Gemini weekly countdown and handles Ready/depleted/error states")
    func switchMenuLabelFormatting() {
        let now = ISO8601DateFormatter().date(from: "2026-12-26T00:00:00Z")!

        let activeAcct = makeAccount("work")
        let activeQuota = makeQuota(
            alias: "work",
            weeklyFraction: 0.83,
            weeklyReset: "2026-12-30T11:30:00Z",
            weeklyDesc: "used",
            fiveHourFraction: 1.0,
            fiveHourDesc: "",
            claudeFraction: 1.0
        )
        #expect(switchMenuLabel(for: activeAcct, quota: activeQuota, now: now) == "work · G 83% ↻4d 11h · C 100%")

        let readyAcct = makeAccount("fresh")
        let readyQuota = makeQuota(
            alias: "fresh",
            weeklyFraction: 1.0,
            weeklyReset: "2027-01-02T00:00:00Z",
            weeklyDesc: "",
            fiveHourFraction: 1.0,
            fiveHourDesc: "",
            claudeFraction: 0.42
        )
        #expect(switchMenuLabel(for: readyAcct, quota: readyQuota, now: now) == "fresh · G 100% (Ready) · C 42%")

        let weeklyReady5hUsedAcct = makeAccount("mixed")
        let weeklyReady5hUsedQuota = makeQuota(
            alias: "mixed",
            weeklyFraction: 1.0,
            weeklyReset: "2027-01-02T00:00:00Z",
            weeklyDesc: "",
            fiveHourFraction: 0.85,
            fiveHourDesc: "used 5h",
            claudeFraction: 1.0
        )
        #expect(switchMenuLabel(for: weeklyReady5hUsedAcct, quota: weeklyReady5hUsedQuota, now: now) == "mixed · G 85% · C 100%")

        let depletedAcct = makeAccount("dry")
        let depletedQuota = makeQuota(
            alias: "dry",
            weeklyFraction: 0.003,
            weeklyReset: "2026-12-28T05:10:00Z",
            weeklyDesc: "used",
            fiveHourFraction: 0.003,
            fiveHourDesc: "used",
            claudeFraction: 1.0
        )
        #expect(switchMenuLabel(for: depletedAcct, quota: depletedQuota, now: now) == "dry · G 0% ↻2d 5h · C 100%")

        let pastResetAcct = makeAccount("due")
        let pastResetQuota = makeQuota(
            alias: "due",
            weeklyFraction: 0.50,
            weeklyReset: "2026-12-25T23:00:00Z",
            weeklyDesc: "used",
            claudeFraction: 1.0
        )
        #expect(switchMenuLabel(for: pastResetAcct, quota: pastResetQuota, now: now) == "due · G 50% ↻now · C 100%")

        let errAcct = makeAccount("broken")
        let errQuota = makeQuota(alias: "broken", ok: false, needsLogin: true, error: "Please sign in")
        #expect(switchMenuLabel(for: errAcct, quota: errQuota, now: now) == "broken (broken@example.com)")
        #expect(switchMenuLabel(for: errAcct, quota: nil, now: now) == "broken (broken@example.com)")
    }

    @Test("QuotaBucket rejects non-finite fractions and trims whitespace resetTime")
    func quotaBucketEdgeCases() {
        let infBucket = QuotaBucket(
            id: "w",
            name: "Weekly",
            window: "weekly",
            remainingFraction: .infinity,
            resetTime: nil,
            disabled: false,
            description: ""
        )
        #expect(infBucket.isReady == false)
        #expect(infBucket.displayedPercent == nil)

        let nanBucket = QuotaBucket(
            id: "w",
            name: "Weekly",
            window: "weekly",
            remainingFraction: .nan,
            resetTime: nil,
            disabled: false,
            description: ""
        )
        #expect(nanBucket.isReady == false)
        #expect(nanBucket.displayedPercent == nil)

        let wsResetBucket = QuotaBucket(
            id: "w",
            name: "Weekly",
            window: "weekly",
            remainingFraction: 1.0,
            resetTime: "   ",
            disabled: false,
            description: "used"
        )
        #expect(wsResetBucket.isReady == true)
        #expect(wsResetBucket.resetDate == nil)

        let justBelowHalf = QuotaBucket(
            id: "w",
            name: "Weekly",
            window: "weekly",
            remainingFraction: 0.004999999999999999,
            resetTime: "2026-12-28T00:00:00Z",
            disabled: false,
            description: "used"
        )
        #expect(justBelowHalf.displayedPercent == 0)

        let nanoResetBucket = QuotaBucket(
            id: "w",
            name: "Weekly",
            window: "weekly",
            remainingFraction: 0.5,
            resetTime: "2026-12-28T12:00:00.123456789Z",
            disabled: false,
            description: "used"
        )
        #expect(nanoResetBucket.resetDate != nil)
    }
}
