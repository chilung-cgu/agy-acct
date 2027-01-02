import Foundation
import Testing
@testable import AgyAcctCore

@Suite("AgyAcctCore Tests")
struct AgyAcctCoreTests {
    @Test("Decodes account list JSON payload with v0.3.0 fields and legacy defaults")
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
            "active_exact": true,
            "note": "primary team seat",
            "disabled": false,
            "tier": "pro",
            "tier_label": "Pro",
            "tier_source": "hub"
          },
          {
            "alias": "legacy",
            "email": "legacy@example.com",
            "updated_display": "2026-12-05 20:00",
            "rt_hash": "efgh567890",
            "active": false,
            "active_exact": false
          },
          {
            "alias": "future",
            "email": "future@example.com",
            "updated_display": "2026-12-05 20:00",
            "rt_hash": "ijkl901234",
            "active": false,
            "active_exact": false,
            "tier": "enterprise-next",
            "disabled": true
          }
        ]
        """
        let items = try JSONDecoder().decode([AccountItem].self, from: Data(json.utf8))
        #expect(items.count == 3)
        #expect(items[0].alias == "work")
        #expect(items[0].activeExact == true)
        #expect(items[0].note == "primary team seat")
        #expect(items[0].disabled == false)
        #expect(items[0].tier == .pro)
        #expect(items[0].tier.isPaid == true)
        #expect(items[0].tierLabel == "Pro")
        #expect(items[0].tierSource == "hub")

        // Graceful decodeIfPresent defaults for pre-v0.3.0 payloads
        #expect(items[1].note == "")
        #expect(items[1].disabled == false)
        #expect(items[1].tier == .unknown)
        #expect(items[1].tier.isPaid == false)
        #expect(items[1].tierSource == "none")

        // Unknown tier string falls back cleanly to .unknown
        #expect(items[2].tier == .unknown)
        #expect(items[2].disabled == true)
    }

    @Test("Decodes HostStatus Hub RPC fields, SaveResult, and UseRestartResult")
    func decodeHostHubAndUseRestartFields() throws {
        let hostJson = """
        {
          "host": "local",
          "os": "Darwin",
          "reachable": true,
          "active_email": "work@example.com",
          "rt_hash": "fresh12345",
          "app2_runtime": "UI=old@example.com; running_pids=[123]",
          "app2_pids": [123],
          "ide_pids": [456],
          "ide_version": "2.6.1",
          "hub_pids": [789],
          "live_hub_email": "old@example.com",
          "live_hub_tier": "g1-pro-tier",
          "live_hub_tier_name": "Google AI Pro",
          "active_trajectories": 2,
          "client_busy": true,
          "identity_confirmed": false,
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
        #expect(st.idePids == [456])
        #expect(st.ideVersion == "2.6.1")
        #expect(st.hubPids == [789])
        #expect(st.liveHubEmail == "old@example.com")
        #expect(st.liveHubTier == "g1-pro-tier")
        #expect(st.liveHubTierName == "Google AI Pro")
        #expect(st.activeTrajectories == 2)
        #expect(st.clientBusy == true)
        #expect(st.identityConfirmed == false)
        #expect(st.hasRunningLocalClient == true)
        #expect(st.hasLiveIdentityMismatch == true)
        #expect(st.needsLocalAppReopen == true)

        let saveJson = """
        {"alias": "work", "email": "work@example.com", "rt_hash": "fresh12345", "updated": true}
        """
        let sr = try JSONDecoder().decode(SaveResult.self, from: Data(saveJson.utf8))
        #expect(sr.alias == "work")
        #expect(sr.rtHash == "fresh12345")
        #expect(sr.updated == true)

        let restartStatuses = [
            "restarted",
            "not-running",
            "skipped-active-agent",
            "skipped-busy-hub",
            "quit-failed",
            "quit-timeout",
            "not-requested",
        ]
        let l10n = L10n(language: .en)
        for status in restartStatuses {
            let restartJson = """
            {
              "host": "local",
              "ok": \(status == "restarted" || status == "not-running" || status == "not-requested"),
              "alias": "work",
              "email": "work@example.com",
              "credential_written": true,
              "reopen_status": "\(status)",
              "identity_confirmed": \(status == "restarted"),
              "detail": "status=\(status)"
            }
            """
            let res = try JSONDecoder().decode(UseRestartResult.self, from: Data(restartJson.utf8))
            #expect(res.reopenStatus == status)
            #expect(res.credentialWritten == true)
            let formatted = l10n.reopenStatusMessage(res)
            #expect(!formatted.text.isEmpty)
            if status == "quit-failed" || status == "quit-timeout" || status == "skipped-busy-hub" || status == "skipped-active-agent" {
                #expect(formatted.isError == true)
            } else {
                #expect(formatted.isError == false)
            }
        }
    }

    @Test("Preserves prior reading including Hub RPC fields when host becomes unreachable")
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
                app2Runtime: "ssh_ls=not running",
                hubPids: [900],
                liveHubEmail: "work@example.com",
                liveHubTierName: "Pro",
                identityConfirmed: true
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
        #expect(merged[0].hubPids == [900])
        #expect(merged[0].liveHubTierName == "Pro")
        #expect(merged[0].identityConfirmed == true)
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
            "XDG_CACHE_HOME": tmpRoot.appendingPathComponent(".cache").path,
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

    @Test("Decodes QuotaReport with pool isolation, tier, note, disabled, and error account")
    func decodeQuotaReport() throws {
        let json = """
        {
          "version": "0.3.0",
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
              "tier": "pro",
              "tier_label": "Pro",
              "tier_source": "inferred",
              "note": "main coding",
              "disabled": false,
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    {
                      "id": "gemini-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "pool": "gemini-shared",
                      "remaining_fraction": 0.45,
                      "reset_time": "2026-12-13T06:05:11Z",
                      "ready": false
                    },
                    {
                      "id": "gemini-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "pool": "gemini-shared",
                      "remaining_fraction": 0.85,
                      "reset_time": "2026-12-09T07:35:04Z",
                      "ready": false
                    },
                    {
                      "id": "gemini-argon-weekly",
                      "name": "Argon Weekly",
                      "window": "weekly",
                      "pool": "gemini-dedicated",
                      "remaining_fraction": 1.0,
                      "reset_time": null,
                      "ready": true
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
                      "pool": "claude-gpt",
                      "remaining_fraction": 0.12,
                      "reset_time": "2026-12-14T14:59:46Z",
                      "ready": false
                    },
                    {
                      "id": "3p-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "pool": "claude-gpt",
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
        #expect(report.version == "0.3.0")
        #expect(report.accounts.count == 2)
        let work = report.accounts[0]
        #expect(work.ok == true)
        #expect(work.tier == .pro)
        #expect(work.tierLabel == "Pro")
        #expect(work.note == "main coding")
        #expect(work.disabled == false)
        #expect(work.groups.count == 2)
        #expect(work.groups[0].shortName == "Gemini")
        #expect(work.groups[0].effectiveFraction == 0.45)
        // Dedicated 100% Ready argon bucket MUST NOT mark shared Gemini as ready!
        #expect(work.isGeminiReady == false)
        #expect(work.isGeminiWeeklyReady == false)
        #expect(work.geminiWeeklyBucket?.id == "gemini-weekly")
        #expect(work.groups[0].dedicatedBuckets.count == 1)
        #expect(work.groups[0].dedicatedBuckets[0].isDedicatedPool == true)
        #expect(work.groups[1].shortName == "Claude/GPT")
        #expect(work.groups[1].buckets[1].disabled == true)
        #expect(work.groups[1].effectiveFraction == 0.12)

        let expired = report.accounts[1]
        #expect(expired.ok == false)
        #expect(expired.needsLogin == true)
    }

    @Test("Dedicated pool isolation handles explicit pool tag and argon/carbon id fallback")
    func dedicatedPoolIsolation() {
        // Case 1: Dedicated bucket has 0% with earlier reset, shared has 80% with later reset.
        // Fallback detection by id (no pool string provided).
        let carbonDepleted = QuotaBucket(
            id: "gemini-carbon-weekly",
            name: "Carbon Weekly",
            window: "weekly",
            pool: "",
            remainingFraction: 0.0,
            resetTime: "2026-12-26T01:00:00Z",
            disabled: false,
            description: "used"
        )
        let sharedHealthy = QuotaBucket(
            id: "gemini-weekly",
            name: "Weekly",
            window: "weekly",
            pool: "",
            remainingFraction: 0.80,
            resetTime: "2026-12-29T00:00:00Z",
            disabled: false,
            description: "used"
        )
        let argonReady = QuotaBucket(
            id: "gemini-argon-weekly",
            name: "Argon Weekly",
            window: "weekly",
            pool: "gemini-dedicated",
            remainingFraction: 1.0,
            resetTime: nil,
            disabled: false,
            description: ""
        )

        #expect(carbonDepleted.isDedicatedPool == true)
        #expect(argonReady.isDedicatedPool == true)
        #expect(sharedHealthy.isDedicatedPool == false)

        // Separate dedicated-only group appears BEFORE shared Gemini group
        let acctQuota = AccountQuota(
            alias: "mixed_pool",
            ok: true,
            groups: [
                QuotaGroup(name: "Gemini Carbon", buckets: [carbonDepleted]),
                QuotaGroup(name: "Gemini Models", buckets: [argonReady, sharedHealthy]),
            ]
        )

        #expect(acctQuota.geminiWeeklyBucket?.id == "gemini-weekly")
        #expect(acctQuota.geminiEffectiveFraction == 0.80)
        #expect(acctQuota.isGeminiReady == false)
        #expect(acctQuota.isGeminiWeeklyReady == false)

        let acct = makeAccount("mixed_pool", tier: .pro)
        let now = ISO8601DateFormatter().date(from: "2026-12-26T00:00:00Z")!
        #expect(switchMenuLabel(for: acct, quota: acctQuota, now: now) == "mixed_pool [Pro] · G 80% ↻3d 0h")
    }

    @Test("Decodes LocalStatsReport with Int/String/null days and formats metrics")
    func decodeLocalStatsReport() throws {
        let jsonIntDays = """
        {
          "version": "0.3.0",
          "days": 7,
          "generated_at": "2026-12-31T02:00:00Z",
          "conversations_scanned": 12,
          "generations_count": 85,
          "total_input_tokens": 1200000,
          "total_output_tokens": 150000,
          "total_cache_read_tokens": 900000,
          "cache_hit_rate": 0.4286,
          "median_ttft_ms": 620.5,
          "median_tok_per_sec": 92.4,
          "models": [
            {
              "model": "gemini-3-pro",
              "generations": 50,
              "input_tokens": 800000,
              "output_tokens": 100000,
              "cache_read_tokens": 600000,
              "median_ttft_ms": 580,
              "median_tok_per_sec": 101.2
            },
            {
              "model": "claude-sonnet",
              "generations": 35,
              "input_tokens": 400000,
              "output_tokens": 50000,
              "cache_read_tokens": 300000,
              "median_ttft_ms": null,
              "median_tok_per_sec": null
            }
          ]
        }
        """
        let r1 = try JSONDecoder().decode(LocalStatsReport.self, from: Data(jsonIntDays.utf8))
        #expect(r1.days == "7")
        #expect(r1.conversationsScanned == 12)
        #expect(r1.generationsCount == 85)
        #expect(r1.totalTokens == 2_250_000)
        #expect(r1.cacheHitPercent != nil)
        #expect(abs((r1.cacheHitPercent ?? 0) - 42.86) < 0.01)
        #expect(r1.models.count == 2)
        #expect(r1.models[0].medianTtftMs == 580)
        #expect(r1.models[1].medianTtftMs == nil)

        let jsonAllDays = """
        {
          "version": "0.3.0",
          "days": "all",
          "generated_at": "2026-12-31T02:00:00Z",
          "conversations_scanned": 0,
          "generations_count": 0,
          "total_input_tokens": 0,
          "total_output_tokens": 0,
          "total_cache_read_tokens": 0,
          "cache_hit_rate": null,
          "median_ttft_ms": null,
          "median_tok_per_sec": null,
          "models": []
        }
        """
        let r2 = try JSONDecoder().decode(LocalStatsReport.self, from: Data(jsonAllDays.utf8))
        #expect(r2.days == "all")
        #expect(r2.cacheHitPercent == nil)

        let jsonNullDays = """
        {"version": "0.3.0", "days": null, "models": []}
        """
        let r3 = try JSONDecoder().decode(LocalStatsReport.self, from: Data(jsonNullDays.utf8))
        #expect(r3.days == "all")

        #expect(formatCompactTokenCount(850) == "850")
        #expect(formatCompactTokenCount(12_500) == "12.5K")
        #expect(formatCompactTokenCount(2_250_000) == "2.25M")
        #expect(formatDurationMs(420.4) == "420 ms")
        #expect(formatDurationMs(1550) == "1.55 s")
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

    private func makeAccount(
        _ alias: String,
        tier: AccountTier = .unknown,
        tierSource: String = "none",
        note: String = "",
        disabled: Bool = false
    ) -> AccountItem {
        AccountItem(
            alias: alias,
            email: "\(alias)@example.com",
            updatedDisplay: "2026-12-26 00:00",
            rtHash: "h-\(alias)",
            active: false,
            activeExact: false,
            note: note,
            disabled: disabled,
            tier: tier,
            tierLabel: tier.displayLabel,
            tierSource: tierSource
        )
    }

    private func makeQuota(
        alias: String,
        ok: Bool = true,
        stale: Bool = false,
        needsLogin: Bool = false,
        error: String? = nil,
        tier: AccountTier = .unknown,
        weeklyFraction: Double? = 0.5,
        weeklyReset: String? = "2026-12-28T00:00:00Z",
        weeklyDesc: String? = "You have used some of your weekly limit.",
        includeWeekly: Bool = true,
        fiveHourFraction: Double? = 1.0,
        fiveHourReset: String? = "2026-12-27T05:00:00Z",
        fiveHourDesc: String? = "",
        claudeFraction: Double? = 1.0,
        fetchedAt: String? = nil
    ) -> AccountQuota {
        var gemBuckets: [QuotaBucket] = []
        if includeWeekly {
            gemBuckets.append(
                QuotaBucket(
                    id: "gemini-weekly",
                    name: "Weekly Limit Remaining",
                    window: "weekly",
                    pool: "gemini-shared",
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
                pool: "gemini-shared",
                remainingFraction: fiveHourFraction,
                resetTime: fiveHourReset,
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
                            pool: "claude-gpt",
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
            fetchedAt: fetchedAt,
            stale: stale,
            error: error,
            needsLogin: needsLogin,
            tier: tier,
            groups: groups
        )
    }

    @Test("Gemini CD Soonest (proFirst: false) enforces 4-tier ordering + disabled bottom + 0.3% rounding")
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
            "t5_paused",
        ]
        let accounts = aliases.map { makeAccount($0, disabled: $0 == "t5_paused") }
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
            "t5_paused": makeQuota(alias: "t5_paused", weeklyFraction: 0.90, weeklyReset: "2026-12-26T00:05:00Z"),
        ]

        let sorted = sortAccounts(accounts, quotaByAlias: quotas, mode: .geminiCdSoonest, readyOnly: false, proFirst: false)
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
            "t5_paused",
        ])

        let readyFiltered = sortAccounts(accounts, quotaByAlias: quotas, mode: .geminiCdSoonest, readyOnly: true, proFirst: false)
        #expect(readyFiltered.count < sorted.count)
        #expect(readyFiltered.contains { $0.alias == "t2_ready_a" })
        #expect(!readyFiltered.contains { $0.alias == "t4_err" })
        #expect(!readyFiltered.contains { $0.alias == "t5_paused" })
    }

    @Test("Pro First + Gemini CD Soonest enforces exact 7-tier ordering")
    func geminiCdSoonestProFirstSevenTiers() {
        let accounts: [AccountItem] = [
            makeAccount("t7_disabled_pro", tier: .pro, disabled: true),
            makeAccount("t6_err_pro", tier: .pro),
            makeAccount("t6_nan_free", tier: .free),
            makeAccount("t5_zero_same_free", tier: .free),
            makeAccount("t5_zero_same_pro", tier: .pro),
            makeAccount("t5_zero_earlier_free", tier: .free),
            makeAccount("t4_free_ready", tier: .free),
            makeAccount("t3_free_active_soon", tier: .free),
            makeAccount("t3_unknown_active_late", tier: .unknown),
            makeAccount("t2_ultra_ready", tier: .ultra),
            makeAccount("t2_pro_ready", tier: .pro),
            makeAccount("t1_pro_late", tier: .pro),
            makeAccount("t1_ultra_early", tier: .ultra),
        ]

        let quotas: [String: AccountQuota] = [
            "t1_ultra_early": makeQuota(alias: "t1_ultra_early", tier: .ultra, weeklyFraction: 0.40, weeklyReset: "2026-12-27T01:00:00Z"),
            "t1_pro_late": makeQuota(alias: "t1_pro_late", tier: .pro, weeklyFraction: 0.80, weeklyReset: "2026-12-29T00:00:00Z"),
            "t2_pro_ready": makeQuota(alias: "t2_pro_ready", tier: .pro, weeklyFraction: 1.0, weeklyReset: nil, weeklyDesc: ""),
            "t2_ultra_ready": makeQuota(alias: "t2_ultra_ready", tier: .ultra, weeklyFraction: 1.0, weeklyReset: nil, weeklyDesc: ""),
            "t3_free_active_soon": makeQuota(alias: "t3_free_active_soon", tier: .free, weeklyFraction: 0.50, weeklyReset: "2026-12-26T02:00:00Z"),
            "t3_unknown_active_late": makeQuota(alias: "t3_unknown_active_late", tier: .unknown, weeklyFraction: 0.90, weeklyReset: "2026-12-28T00:00:00Z"),
            "t4_free_ready": makeQuota(alias: "t4_free_ready", tier: .free, weeklyFraction: 1.0, weeklyReset: nil, weeklyDesc: ""),
            "t5_zero_earlier_free": makeQuota(alias: "t5_zero_earlier_free", tier: .free, weeklyFraction: 0.003, weeklyReset: "2026-12-26T06:00:00Z"),
            "t5_zero_same_free": makeQuota(alias: "t5_zero_same_free", tier: .free, weeklyFraction: 0.0, weeklyReset: "2026-12-27T12:00:00Z"),
            "t5_zero_same_pro": makeQuota(alias: "t5_zero_same_pro", tier: .pro, weeklyFraction: 0.0, weeklyReset: "2026-12-27T12:00:00Z"),
            "t6_err_pro": makeQuota(alias: "t6_err_pro", ok: false, error: "timeout", tier: .pro),
            "t6_nan_free": makeQuota(alias: "t6_nan_free", tier: .free, weeklyFraction: .nan, weeklyReset: "2026-12-26T01:00:00Z"),
            "t7_disabled_pro": makeQuota(alias: "t7_disabled_pro", tier: .pro, weeklyFraction: 0.99, weeklyReset: "2026-12-26T00:01:00Z"),
        ]

        let sorted = sortAccounts(accounts, quotaByAlias: quotas, mode: .geminiCdSoonest, readyOnly: false, proFirst: true)
        #expect(sorted.map(\.alias) == [
            "t1_ultra_early",
            "t1_pro_late",
            "t2_pro_ready",
            "t2_ultra_ready",
            "t3_free_active_soon",
            "t3_unknown_active_late",
            "t4_free_ready",
            "t5_zero_earlier_free",
            "t5_zero_same_pro",
            "t5_zero_same_free",
            "t6_err_pro",
            "t6_nan_free",
            "t7_disabled_pro",
        ])
    }

    @Test("Pro First and disabled ordering apply to name, geminiReady, gemini, and claude modes")
    func proFirstAndDisabledInOtherModes() {
        let accounts = [
            makeAccount("a_free", tier: .free, note: "sandbox"),
            makeAccount("b_paused_pro", tier: .pro, disabled: true),
            makeAccount("c_pro", tier: .pro, note: "production"),
            makeAccount("d_ultra", tier: .ultra),
        ]
        let quotas: [String: AccountQuota] = [
            "a_free": makeQuota(alias: "a_free", tier: .free, weeklyFraction: 1.0, weeklyReset: nil, weeklyDesc: "", claudeFraction: 1.0),
            "b_paused_pro": makeQuota(alias: "b_paused_pro", tier: .pro, weeklyFraction: 1.0, weeklyReset: nil, weeklyDesc: "", claudeFraction: 1.0),
            "c_pro": makeQuota(alias: "c_pro", tier: .pro, weeklyFraction: 0.40, fiveHourFraction: 0.70, fiveHourDesc: "used 5h", claudeFraction: 0.90),
            "d_ultra": makeQuota(alias: "d_ultra", tier: .ultra, weeklyFraction: 0.80, fiveHourFraction: 0.80, fiveHourDesc: "used 5h", claudeFraction: 0.50),
        ]

        #expect(sortAccounts(accounts, quotaByAlias: quotas, mode: .name, proFirst: true).map(\.alias) == ["c_pro", "d_ultra", "a_free", "b_paused_pro"])
        #expect(sortAccounts(accounts, quotaByAlias: quotas, mode: .gemini, proFirst: true).map(\.alias) == ["d_ultra", "c_pro", "a_free", "b_paused_pro"])
        #expect(sortAccounts(accounts, quotaByAlias: quotas, mode: .claude, proFirst: true).map(\.alias) == ["c_pro", "d_ultra", "a_free", "b_paused_pro"])
        #expect(sortAccounts(accounts, quotaByAlias: quotas, mode: .geminiReady, proFirst: true).map(\.alias) == ["d_ultra", "c_pro", "a_free", "b_paused_pro"])

        // Live search filters by alias, email, and note
        #expect(sortAccounts(accounts, quotaByAlias: quotas, mode: .name, proFirst: true, searchQuery: "production").map(\.alias) == ["c_pro"])
        #expect(sortAccounts(accounts, quotaByAlias: quotas, mode: .name, proFirst: true, searchQuery: "a_free@").map(\.alias) == ["a_free"])

        // Group summary excludes paused accounts from ready & avg weekly %
        let summary = computeAccountGroupSummary(accounts: accounts, quotaByAlias: quotas)
        #expect(summary.ultraCount == 1)
        #expect(summary.proCount == 2)
        #expect(summary.freeCount == 1)
        #expect(summary.pausedCount == 1)
        #expect(summary.readyCount == 1) // only a_free (b_paused_pro is disabled)
        #expect(summary.avgWeeklyPercent == 73) // mean of 1.0, 0.4, 0.8 = 0.7333 -> 73%
    }

    @Test("AppState preferences persist in-memory without touching ~/Library/Preferences")
    @MainActor
    func preferencesPersistenceWithoutDiskPlist() {
        let prefsDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences")
        let beforePlists = Set(
            ((try? FileManager.default.contentsOfDirectory(atPath: prefsDir.path)) ?? [])
                .filter { $0.hasPrefix("io.github.agy-acct.tests.") && $0.hasSuffix(".plist") }
        )

        let store = InMemoryPreferencesStore()

        // Default when unset: .name, proFirst = true, privacyMode = false, language = .en
        #expect(AccountSortMode.load(from: store) == .name)

        let state1 = AppState(cliPath: nil, preferences: store)
        #expect(state1.accountSort == .name)
        #expect(state1.proFirst == true)
        #expect(state1.privacyMode == false)
        #expect(state1.language == .en)
        #expect(state1.quotaWindowFocus == .all)

        state1.accountSort = .geminiCdSoonest
        state1.proFirst = false
        state1.privacyMode = true
        state1.language = .zhHant
        state1.quotaWindowFocus = .weekly

        #expect(store.string(forKey: AccountSortMode.defaultsKey) == "cd")
        #expect(store.bool(forKey: AppState.proFirstDefaultsKey) == false)
        #expect(store.bool(forKey: AppState.privacyModeDefaultsKey) == true)
        #expect(store.string(forKey: AppLanguage.defaultsKey) == "zh-Hant")

        // New AppState instance restores all persisted choices
        let state2 = AppState(cliPath: nil, preferences: store)
        #expect(state2.accountSort == .geminiCdSoonest)
        #expect(state2.proFirst == false)
        #expect(state2.privacyMode == true)
        #expect(state2.language == .zhHant)
        #expect(state2.quotaWindowFocus == .weekly)

        // Unknown stored sort value falls back cleanly to .name
        store.set("unknown-sort-mode", forKey: AccountSortMode.defaultsKey)
        #expect(AccountSortMode.load(from: store) == .name)

        // Verify AppState.sortedAccounts works across all modes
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

        // Defect 5 regression check: ZERO new plist files created in ~/Library/Preferences/
        let afterPlists = Set(
            ((try? FileManager.default.contentsOfDirectory(atPath: prefsDir.path)) ?? [])
                .filter { $0.hasPrefix("io.github.agy-acct.tests.") && $0.hasSuffix(".plist") }
        )
        #expect(afterPlists.subtracting(beforePlists).isEmpty)
    }

    @Test("switchMenuLabel shows tier badge, weekly CD, and respects privacyMode")
    func switchMenuLabelFormatting() {
        let now = ISO8601DateFormatter().date(from: "2026-12-26T00:00:00Z")!

        let activeAcct = makeAccount("work", tier: .pro)
        let activeQuota = makeQuota(
            alias: "work",
            tier: .pro,
            weeklyFraction: 0.83,
            weeklyReset: "2026-12-30T11:30:00Z",
            weeklyDesc: "used",
            fiveHourFraction: 1.0,
            fiveHourDesc: "",
            claudeFraction: 1.0
        )
        #expect(switchMenuLabel(for: activeAcct, quota: activeQuota, now: now) == "work [Pro] · G 83% ↻4d 11h · C 100%")

        let ultraAcct = makeAccount("max", tier: .ultra)
        let ultraQuota = makeQuota(
            alias: "max",
            tier: .ultra,
            weeklyFraction: 1.0,
            weeklyReset: "2027-01-02T00:00:00Z",
            weeklyDesc: "",
            fiveHourFraction: 1.0,
            fiveHourDesc: "",
            claudeFraction: 0.42
        )
        #expect(switchMenuLabel(for: ultraAcct, quota: ultraQuota, now: now) == "max [Ultra] · G 100% (Ready) · C 42%")

        let freeAcct = makeAccount("fresh", tier: .free)
        let readyQuota = makeQuota(
            alias: "fresh",
            tier: .free,
            weeklyFraction: 1.0,
            weeklyReset: "2027-01-02T00:00:00Z",
            weeklyDesc: "",
            fiveHourFraction: 1.0,
            fiveHourDesc: "",
            claudeFraction: 0.42
        )
        #expect(switchMenuLabel(for: freeAcct, quota: readyQuota, now: now) == "fresh · G 100% (Ready) · C 42%")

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

        let errAcct = makeAccount("broken", tier: .pro)
        let errQuota = makeQuota(alias: "broken", ok: false, needsLogin: true, error: "Please sign in")
        #expect(switchMenuLabel(for: errAcct, quota: errQuota, now: now, privacyMode: false) == "broken [Pro] (broken@example.com)")
        #expect(switchMenuLabel(for: errAcct, quota: errQuota, now: now, privacyMode: true) == "broken [Pro]")
        #expect(switchMenuLabel(for: makeAccount("plain"), quota: nil, now: now, privacyMode: true) == "plain")
        #expect(switchMenuLabel(for: makeAccount("paused", disabled: true), quota: nil, now: now, privacyMode: true) == "paused [Paused]")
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

    @Test("FileChangePoller detects file creation and atomic replacement and stops cleanly")
    @MainActor
    func fileChangePollerDetectsAtomicUpdates() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-acct-poller-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let quotaURL = tmpDir.appendingPathComponent("quota.json")
        let metaURL = tmpDir.appendingPathComponent(".meta.json")

        var events: [Set<WatchedFileKind>] = []
        let poller = FileChangePoller(
            paths: [.quota: quotaURL.path, .meta: metaURL.path],
            intervalSeconds: 60.0
        ) { changed in
            events.append(changed)
        }

        poller.start()
        #expect(poller.isRunning == true)

        // Initial check with no change emits nothing
        poller.checkOnce()
        #expect(events.isEmpty)

        // Atomic write of quota.json
        let tmpQuota = tmpDir.appendingPathComponent("quota.json.tmp")
        try Data("{\"v\":1}".utf8).write(to: tmpQuota)
        try FileManager.default.moveItem(at: tmpQuota, to: quotaURL)
        poller.checkOnce()
        #expect(events.count == 1)
        #expect(events[0] == [.quota])

        // Atomic write of .meta.json
        try Data("{\"work\":{\"note\":\"hi\"}}".utf8).write(to: metaURL)
        poller.checkOnce()
        #expect(events.count == 2)
        #expect(events[1] == [.meta])

        poller.stop()
        #expect(poller.isRunning == false)
    }

    @Test("Resetting Tier to Auto overrides stale manual tier cached in quotaByAlias")
    @MainActor
    func staleQuotaManualTierReconciliation() {
        // Stale cached quota still has manual Ultra while fresh AccountItem from list --json is inferred Pro.
        let freshAccount = makeAccount("work", tier: .pro, tierSource: "inferred", note: "updated", disabled: false)
        let staleQuota = AccountQuota(
            alias: "work",
            email: "work@example.com",
            ok: true,
            tier: .ultra,
            tierLabel: "Ultra",
            tierSource: "manual",
            note: "old",
            disabled: true,
            groups: []
        )

        #expect(effectiveTier(account: freshAccount, quota: staleQuota) == .pro)
        #expect(effectiveTierLabel(account: freshAccount, quota: staleQuota) == "Pro")

        // Also handles clearing manual override when fresh AccountItem has no inferred tier (.unknown / "none")
        let unknownFresh = makeAccount("fresh", tier: .unknown, tierSource: "none")
        let staleManualUnknown = AccountQuota(
            alias: "fresh",
            ok: true,
            tier: .ultra,
            tierLabel: "Ultra",
            tierSource: "manual"
        )
        #expect(effectiveTier(account: unknownFresh, quota: staleManualUnknown) == .unknown)

        // AppState.reconcileQuotaMetadata updates cached quotaByAlias metadata without live network calls
        let state = AppState(cliPath: nil, preferences: InMemoryPreferencesStore())
        state.quotaByAlias["work"] = staleQuota
        state.reconcileQuotaMetadata(from: [freshAccount])
        let reconciled = state.quotaByAlias["work"]
        #expect(reconciled?.tier == .pro)
        #expect(reconciled?.tierSource == "inferred")
        #expect(reconciled?.note == "updated")
        #expect(reconciled?.disabled == false)

        // HostStatus conciseHubTierLabel shortens verbose Hub tier names cleanly
        let ultraHost = HostStatus(host: "local", liveHubTier: "g1-ultra-tier", liveHubTierName: "Google AI Ultra")
        let proHost = HostStatus(host: "local", liveHubTier: "g1-pro-tier", liveHubTierName: "Google AI Pro")
        let freeHost = HostStatus(host: "local", liveHubTier: "free-tier", liveHubTierName: "Standard Free Plan")
        #expect(ultraHost.conciseHubTierLabel == "Ultra")
        #expect(proHost.conciseHubTierLabel == "Pro")
        #expect(freeHost.conciseHubTierLabel == "Free")
    }

    @Test("parseISO8601Date parses Python isoformat, nanoseconds, lowercase z, and compact offsets")
    func iso8601ParserFormats() {
        let base = parseISO8601Date("2026-12-28T04:00:00Z")
        #expect(base != nil)
        #expect(parseISO8601Date("2026-12-28T04:00:00z") == base)
        #expect(parseISO8601Date("2026-12-28T04:00:00+00:00") == base)
        #expect(parseISO8601Date("2026-12-28T12:00:00+0800") == base)
        #expect(parseISO8601Date("  2026-12-28T12:00:00+0800  ") == base)
        #expect(parseISO8601Date("2026-12-28T04:00:00") == base)
        #expect(parseISO8601Date("2026-12-28 04:00:00+00:00") == base)
        #expect(parseISO8601Date("2026-12-28 04:00:00") == base)
        #expect(parseISO8601Date("2026-12-28t04:00:00z") == base)

        let pyFrac = parseISO8601Date("2026-12-31T09:13:59.123456+00:00")
        #expect(pyFrac != nil)
        let naiveFrac = parseISO8601Date("2026-12-28T04:00:00.123456")
        #expect(naiveFrac != nil)
        if let base, let naiveFrac {
            #expect(abs(naiveFrac.timeIntervalSince(base) - 0.123) < 0.002)
        }
        let spaceFrac = parseISO8601Date("2026-12-28 04:00:00.500+00:00")
        #expect(spaceFrac != nil)
        if let base, let spaceFrac {
            #expect(abs(spaceFrac.timeIntervalSince(base) - 0.5) < 0.002)
        }
        let nanoZ = parseISO8601Date("2026-12-28T12:00:00.123456789Z")
        #expect(nanoZ != nil)
        let compactFrac = parseISO8601Date("2026-12-28T12:00:00.123+0800")
        #expect(compactFrac != nil)
        if let base, let compactFrac {
            #expect(abs(compactFrac.timeIntervalSince(base) - 0.123) < 0.002)
        }

        #expect(parseISO8601Date(nil) == nil)
        #expect(parseISO8601Date("") == nil)
        #expect(parseISO8601Date("   ") == nil)
        #expect(parseISO8601Date("not-a-date") == nil)
    }

    @Test("Decoupled 100% reset with active countdown is not Ready, overrides cached ready:true, and sorts in Tier 1")
    func decoupledResetReadyDetectionAndSorting() throws {
        let fetchedIso = "2026-12-31T00:00:00.123456+00:00"
        let fetched = try #require(parseISO8601Date(fetchedIso))
        let now = try #require(parseISO8601Date("2026-12-31T00:00:00Z"))

        // Full-window vs tolerance vs decoupled bucket checks
        let fullWeekly = QuotaBucket(
            id: "gemini-weekly",
            name: "Weekly",
            window: "weekly",
            pool: "gemini-shared",
            remainingFraction: 1.0,
            resetTime: "2027-01-07T00:00:02Z",
            disabled: false,
            description: ""
        )
        let atToleranceWeekly = QuotaBucket(
            id: "gemini-weekly",
            name: "Weekly",
            window: "weekly",
            pool: "gemini-shared",
            remainingFraction: 1.0,
            resetTime: "2027-01-06T23:50:01Z",
            disabled: false,
            description: ""
        )
        let belowToleranceWeekly = QuotaBucket(
            id: "gemini-weekly",
            name: "Weekly",
            window: "weekly",
            pool: "gemini-shared",
            remainingFraction: 1.0,
            resetTime: "2027-01-06T23:49:59Z",
            disabled: false,
            description: ""
        )
        let decoupledWeekly = QuotaBucket(
            id: "gemini-weekly",
            name: "Weekly",
            window: "weekly",
            pool: "gemini-shared",
            remainingFraction: 1.0,
            resetTime: "2026-12-31T21:00:00Z",
            disabled: false,
            description: "",
            ready: true  // stale cached JSON flag must be ignored when fetchedAt is present
        )
        let full5h = QuotaBucket(
            id: "gemini-5h",
            name: "5h",
            window: "5h",
            pool: "gemini-shared",
            remainingFraction: 1.0,
            resetTime: "2026-12-31T05:00:02Z",
            disabled: false,
            description: ""
        )
        let decoupled5h = QuotaBucket(
            id: "gemini-5h",
            name: "5h",
            window: "5h",
            pool: "gemini-shared",
            remainingFraction: 1.0,
            resetTime: "2026-12-31T02:00:00Z",
            disabled: false,
            description: ""
        )
        let badResetWeekly = QuotaBucket(
            id: "gemini-weekly",
            name: "Weekly",
            window: "weekly",
            pool: "gemini-shared",
            remainingFraction: 1.0,
            resetTime: "not-a-date",
            disabled: false,
            description: ""
        )
        let unknownWindow = QuotaBucket(
            id: "custom",
            name: "Daily",
            window: "daily",
            pool: "other",
            remainingFraction: 1.0,
            resetTime: "2026-12-31T02:00:00Z",
            disabled: false,
            description: ""
        )

        #expect(fullWeekly.isReady(fetchedAt: fetched) == true)
        #expect(atToleranceWeekly.isReady(fetchedAt: fetched) == true)
        #expect(belowToleranceWeekly.isReady(fetchedAt: fetched) == false)
        #expect(decoupledWeekly.isReady(fetchedAt: fetched) == false)
        #expect(full5h.isReady(fetchedAt: fetched) == true)
        #expect(decoupled5h.isReady(fetchedAt: fetched) == false)
        #expect(badResetWeekly.isReady(fetchedAt: fetched) == false)
        #expect(unknownWindow.isReady(fetchedAt: fetched) == true)

        // Old cached JSON with "ready": true on a decoupled bucket is overridden on decode
        let legacyCachedJSON = """
        {
          "alias": "legacy_decoupled",
          "email": "legacy@example.com",
          "ok": true,
          "fetched_at": "2026-12-31T00:00:00.123456+00:00",
          "tier": "pro",
          "tier_label": "Pro",
          "groups": [
            {
              "name": "Gemini Models",
              "buckets": [
                {
                  "id": "gemini-weekly",
                  "name": "Weekly Limit Remaining",
                  "window": "weekly",
                  "pool": "gemini-shared",
                  "remaining_fraction": 1.0,
                  "reset_time": "2026-12-31T21:00:00Z",
                  "disabled": false,
                  "description": "",
                  "ready": true
                },
                {
                  "id": "gemini-5h",
                  "name": "Five Hour Limit Remaining",
                  "window": "5h",
                  "pool": "gemini-shared",
                  "remaining_fraction": 1.0,
                  "reset_time": "2026-12-31T02:00:00Z",
                  "disabled": false,
                  "description": "",
                  "ready": true
                }
              ]
            }
          ]
        }
        """
        let decoded = try JSONDecoder().decode(AccountQuota.self, from: Data(legacyCachedJSON.utf8))
        #expect(decoded.fetchedDate != nil)
        #expect(decoded.isGeminiReady == false)
        #expect(decoded.isGeminiWeeklyReady == false)
        #expect(decoded.isGeminiFullyReady == false)
        #expect(decoded.groups[0].hasReadyBucket(fetchedAt: decoded.fetchedDate) == false)
        #expect(decoded.groups[0].isFullyReady(fetchedAt: decoded.fetchedDate) == false)

        // switchMenuLabel, CD sorting, readyOnly, and group summary
        let decAcct = makeAccount("decoupled", tier: .pro)
        let longerAcct = makeAccount("longer_cd", tier: .pro)
        let untouchedAcct = makeAccount("untouched", tier: .pro)
        let staleReadyAcct = makeAccount("stale_ready", tier: .pro)

        let decQuota = makeQuota(
            alias: "decoupled",
            tier: .pro,
            weeklyFraction: 1.0,
            weeklyReset: "2026-12-31T21:00:00Z",
            weeklyDesc: "",
            fiveHourFraction: 1.0,
            fiveHourReset: "2026-12-31T02:00:00Z",
            fiveHourDesc: "",
            claudeFraction: 1.0,
            fetchedAt: fetchedIso
        )
        let longerQuota = makeQuota(
            alias: "longer_cd",
            tier: .pro,
            weeklyFraction: 0.50,
            weeklyReset: "2027-01-03T00:00:00Z",
            weeklyDesc: "used",
            fiveHourFraction: 0.80,
            fiveHourReset: "2026-12-31T03:00:00Z",
            fiveHourDesc: "used",
            claudeFraction: 1.0,
            fetchedAt: fetchedIso
        )
        let untouchedQuota = makeQuota(
            alias: "untouched",
            tier: .pro,
            weeklyFraction: 1.0,
            weeklyReset: "2027-01-07T00:00:02Z",
            weeklyDesc: "",
            fiveHourFraction: 1.0,
            fiveHourReset: "2026-12-31T05:00:02Z",
            fiveHourDesc: "",
            claudeFraction: 1.0,
            fetchedAt: fetchedIso
        )
        // Stale fallback preserving prior fetchedAt 2h earlier remains Ready
        let staleReadyQuota = makeQuota(
            alias: "stale_ready",
            ok: false,
            stale: true,
            error: "timeout",
            tier: .pro,
            weeklyFraction: 1.0,
            weeklyReset: "2027-01-06T22:00:02Z",
            weeklyDesc: "",
            fiveHourFraction: 1.0,
            fiveHourReset: "2026-12-31T03:00:02Z",
            fiveHourDesc: "",
            claudeFraction: 1.0,
            fetchedAt: "2026-12-30T22:00:00+00:00"
        )

        #expect(switchMenuLabel(for: decAcct, quota: decQuota, now: now) == "decoupled [Pro] · G 100% ↻21h 0m · C 100%")
        #expect(switchMenuLabel(for: untouchedAcct, quota: untouchedQuota, now: now) == "untouched [Pro] · G 100% (Ready) · C 100%")
        #expect(staleReadyQuota.isGeminiWeeklyReady == true)
        #expect(staleReadyQuota.isGeminiFullyReady == true)

        let accounts = [untouchedAcct, longerAcct, staleReadyAcct, decAcct]
        let quotas: [String: AccountQuota] = [
            "decoupled": decQuota,
            "longer_cd": longerQuota,
            "untouched": untouchedQuota,
            "stale_ready": staleReadyQuota,
        ]

        // Decoupled (21h CD) sorts in Tier 1 ahead of longer_cd (3d), followed by Tier 2 Ready (stale_ready, untouched)
        let sorted = sortAccounts(accounts, quotaByAlias: quotas, mode: .geminiCdSoonest, readyOnly: false, proFirst: true)
        #expect(sorted.map(\.alias) == ["decoupled", "longer_cd", "stale_ready", "untouched"])

        // readyOnly excludes decoupled and longer_cd
        let readyOnly = sortAccounts(accounts, quotaByAlias: quotas, mode: .geminiCdSoonest, readyOnly: true, proFirst: true)
        #expect(readyOnly.map(\.alias) == ["stale_ready", "untouched"])

        // Group summary counts only genuinely Ready accounts
        let summary = computeAccountGroupSummary(accounts: accounts, quotaByAlias: quotas)
        #expect(summary.readyCount == 2)
    }

    @Test("QuotaBucket.isReady parity on cached flags, padded windows, mixed decoupled-weekly+ready-5h, and CLIRunner legacy cache")
    func readyParityAndMixedDecoupledIntegration() async throws {
        let fetchedIso = "2026-12-31T00:00:00"  // naive UTC ISO parity with Python _parse_iso_dt
        let fetched = try #require(parseISO8601Date(fetchedIso))
        let now = try #require(parseISO8601Date("2026-12-31T00:00:00Z"))

        // Rule 2 & Rule 3 must hold even if stale/corrupt JSON carries contradictory `ready`
        let unknownWinNonEmptyDesc = QuotaBucket(
            id: "custom",
            name: "Daily",
            window: "daily",
            remainingFraction: 1.0,
            resetTime: "2026-12-31T21:00:00Z",
            disabled: false,
            description: "used",
            ready: true
        )
        #expect(unknownWinNonEmptyDesc.isReady(fetchedAt: fetched) == false)
        #expect(unknownWinNonEmptyDesc.isReady == false)

        let unknownWinEmptyDescStaleFalse = QuotaBucket(
            id: "custom",
            name: "Daily",
            window: "daily",
            remainingFraction: 1.0,
            resetTime: "2026-12-31T21:00:00Z",
            disabled: false,
            description: "",
            ready: false
        )
        #expect(unknownWinEmptyDescStaleFalse.isReady(fetchedAt: fetched) == true)

        let emptyResetStaleFalse = QuotaBucket(
            id: "3p-w",
            name: "Weekly",
            window: "weekly",
            remainingFraction: 1.0,
            resetTime: "   ",
            disabled: false,
            description: "used",
            ready: false
        )
        #expect(emptyResetStaleFalse.isReady(fetchedAt: fetched) == true)
        #expect(emptyResetStaleFalse.isReady == true)

        // When fetchedAt == nil and Rules 1-3 pass, CLI-computed `ready: false` is respected
        let cliComputedNotReady = QuotaBucket(
            id: "gemini-weekly",
            name: "Weekly",
            window: "weekly",
            remainingFraction: 1.0,
            resetTime: "2026-12-31T21:00:00Z",
            disabled: false,
            description: "",
            ready: false
        )
        #expect(cliComputedNotReady.isReady == false)

        // Whitespace-padded " Weekly " bucket works across weekly lookup & CD sorting
        let paddedQuota = AccountQuota(
            alias: "padded",
            email: "padded@example.com",
            ok: true,
            fetchedAt: fetchedIso,
            tier: .pro,
            tierLabel: "Pro",
            groups: [
                QuotaGroup(name: "Gemini Models", buckets: [
                    QuotaBucket(
                        id: "gemini-weekly",
                        name: "Weekly",
                        window: " Weekly ",
                        pool: "gemini-shared",
                        remainingFraction: 1.0,
                        resetTime: "2026-12-31T21:00:00Z",
                        disabled: false,
                        description: "",
                        ready: true
                    ),
                    QuotaBucket(
                        id: "gemini-5h",
                        name: "5h",
                        window: " 5H ",
                        pool: "gemini-shared",
                        remainingFraction: 1.0,
                        resetTime: "2026-12-31T05:00:02Z",
                        disabled: false,
                        description: "",
                        ready: true
                    ),
                ]),
                QuotaGroup(name: "Claude and GPT models", buckets: [
                    QuotaBucket(id: "3p-w", name: "Weekly", window: "weekly", pool: "claude-gpt", remainingFraction: 1.0, resetTime: nil, description: "")
                ]),
            ]
        )
        #expect(paddedQuota.geminiWeeklyBucket != nil)
        #expect(paddedQuota.groups[0].weeklyBucket != nil)
        #expect(paddedQuota.isGeminiWeeklyReady == false)
        #expect(paddedQuota.isGeminiFullyReady == false)
        #expect(paddedQuota.isGeminiReady == true)  // 5h is genuinely untouched Ready

        let paddedAcct = makeAccount("padded", tier: .pro)
        let untouchedAcct = makeAccount("untouched", tier: .pro)
        let longerAcct = makeAccount("longer_cd", tier: .pro)
        let untouchedQuota = makeQuota(
            alias: "untouched",
            tier: .pro,
            weeklyFraction: 1.0,
            weeklyReset: "2027-01-07T00:00:02Z",
            weeklyDesc: "",
            fiveHourFraction: 1.0,
            fiveHourReset: "2026-12-31T05:00:02Z",
            fiveHourDesc: "",
            claudeFraction: 1.0,
            fetchedAt: fetchedIso
        )
        let longerQuota = makeQuota(
            alias: "longer_cd",
            tier: .pro,
            weeklyFraction: 0.5,
            weeklyReset: "2027-01-03T00:00:00Z",
            weeklyDesc: "used",
            fiveHourFraction: 1.0,
            fiveHourReset: "2026-12-31T05:00:02Z",
            fiveHourDesc: "",
            claudeFraction: 1.0,
            fetchedAt: fetchedIso
        )

        // Mixed decoupled-weekly (+21h) + untouched-5h shows countdown in switchMenuLabel & ranks Tier 1
        #expect(switchMenuLabel(for: paddedAcct, quota: paddedQuota, now: now) == "padded [Pro] · G 100% ↻21h 0m · C 100%")
        let qMap: [String: AccountQuota] = [
            "padded": paddedQuota,
            "untouched": untouchedQuota,
            "longer_cd": longerQuota,
        ]
        #expect(
            sortAccounts([untouchedAcct, longerAcct, paddedAcct], quotaByAlias: qMap, mode: .geminiCdSoonest, readyOnly: false, proFirst: true).map(\.alias)
            == ["padded", "longer_cd", "untouched"]
        )
        #expect(
            sortAccounts([paddedAcct, longerAcct, untouchedAcct], quotaByAlias: qMap, mode: .geminiReady, readyOnly: false, proFirst: true).map(\.alias)
            == ["untouched", "padded", "longer_cd"]
        )

        // End-to-end Swift CLIRunner -> real Python CLI reading legacy v0.3.0 quota.json with stale ready:true
        let fileDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let repoRoot = fileDir
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let cliPath = repoRoot.appendingPathComponent("cli/agy-acct").path

        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-acct-decoupled-e2e-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let accountsDir = tmpRoot.appendingPathComponent(".gemini/antigravity-cli/accounts")
        try FileManager.default.createDirectory(at: accountsDir, withIntermediateDirectories: true)
        let savedCred = """
        {"auth_method":"consumer","id_token_email":"legacy-decoupled@example.com","token":{"refresh_token":"rt-legacy-decoupled"}}
        """
        try Data(savedCred.utf8).write(to: accountsDir.appendingPathComponent("legacy_dec.json"))

        let env = [
            "HOME": tmpRoot.path,
            "XDG_CONFIG_HOME": tmpRoot.appendingPathComponent(".config").path,
            "XDG_CACHE_HOME": tmpRoot.appendingPathComponent(".cache").path,
        ]
        let runner = CLIRunner(cliPath: cliPath, environmentOverrides: env)
        let listed = try await runner.listAccounts()
        let rtHash = try #require(listed.first?.rtHash)

        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime]
        let nowDate = Date()
        let fetchedNowIso = fmt.string(from: nowDate)
        let decoupledWeeklyIso = fmt.string(from: nowDate.addingTimeInterval(21 * 3600))
        let untouched5hIso = fmt.string(from: nowDate.addingTimeInterval(5 * 3600 + 2))

        let cacheDir = tmpRoot.appendingPathComponent(".cache/agy-acct")
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let legacyCache = """
        {
          "accounts": {
            "legacy_dec": {
              "alias": "legacy_dec",
              "email": "legacy-decoupled@example.com",
              "ok": true,
              "source": "saved",
              "fetched_at": "\(fetchedNowIso)",
              "from_cache": false,
              "stale": false,
              "error": null,
              "needs_login": false,
              "token_rotated": false,
              "rt_hash": "\(rtHash)",
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    {
                      "id": "gemini-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "pool": "gemini-shared",
                      "remaining_fraction": 1.0,
                      "reset_time": "\(decoupledWeeklyIso)",
                      "disabled": false,
                      "description": "",
                      "ready": true
                    },
                    {
                      "id": "gemini-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "pool": "gemini-shared",
                      "remaining_fraction": 1.0,
                      "reset_time": "\(untouched5hIso)",
                      "disabled": false,
                      "description": "",
                      "ready": true
                    }
                  ]
                }
              ]
            }
          }
        }
        """
        try Data(legacyCache.utf8).write(to: cacheDir.appendingPathComponent("quota.json"))

        let report = try await runner.quota(refresh: false)
        let decodedQuota = try #require(report.accounts.first(where: { $0.alias == "legacy_dec" }))
        #expect(decodedQuota.fromCache == true)
        #expect(decodedQuota.groups[0].buckets[0].ready == false)
        #expect(decodedQuota.groups[0].buckets[1].ready == true)
        #expect(decodedQuota.isGeminiWeeklyReady == false)
        #expect(decodedQuota.isGeminiFullyReady == false)
        #expect(decodedQuota.isGeminiReady == true)
    }

    @Test("BUG-02 & H6: effectiveTier reconciles upgraded Pro without downgrading Ultra, and separates unknownCount from freeCount")
    func tierReconciliationAndUnknownGroupSummary() {
        // Upgraded Free -> Pro: stale account has hub Free, fresh quota has inferred Pro
        let staleFreeAcct = makeAccount("upgraded", tier: .free, tierSource: "hub")
        let freshProQuota = AccountQuota(
            alias: "upgraded",
            email: "upgraded@example.com",
            ok: true,
            tier: .pro,
            tierLabel: "Pro",
            tierSource: "inferred"
        )
        #expect(effectiveTier(account: staleFreeAcct, quota: freshProQuota) == .pro)
        #expect(effectiveTierLabel(account: staleFreeAcct, quota: freshProQuota) == "Pro")

        // Ultra (hub) must NOT be downgraded to Pro (inferred)
        let ultraHubAcct = makeAccount("ultra_user", tier: .ultra, tierSource: "hub")
        let inferredProQuota = AccountQuota(
            alias: "ultra_user",
            email: "ultra_user@example.com",
            ok: true,
            tier: .pro,
            tierLabel: "Pro",
            tierSource: "inferred"
        )
        #expect(effectiveTier(account: ultraHubAcct, quota: inferredProQuota) == .ultra)

        // Manual override on AccountItem stays authoritative over inferred quota
        let manualFreeAcct = makeAccount("pinned_free", tier: .free, tierSource: "manual")
        #expect(effectiveTier(account: manualFreeAcct, quota: freshProQuota) == .free)

        // AccountItem.reconcilingMetadata preserves immutable identity fields while updating tier/note/disabled
        let reconciled = staleFreeAcct.reconcilingMetadata(
            tier: .pro,
            tierLabel: "Pro",
            tierSource: "inferred",
            note: "upgraded note",
            disabled: true
        )
        #expect(reconciled.alias == "upgraded")
        #expect(reconciled.tier == .pro)
        #expect(reconciled.tierSource == "inferred")
        #expect(reconciled.note == "upgraded note")
        #expect(reconciled.disabled == true)

        // H6: computeAccountGroupSummary counts unknown separately instead of inflating freeCount
        let unknownAcct = makeAccount("mystery", tier: .unknown, tierSource: "none")
        let realFreeAcct = makeAccount("free_one", tier: .free, tierSource: "inferred")
        let summary = computeAccountGroupSummary(
            accounts: [ultraHubAcct, staleFreeAcct, realFreeAcct, unknownAcct],
            quotaByAlias: ["upgraded": freshProQuota]
        )
        #expect(summary.ultraCount == 1)
        #expect(summary.proCount == 1)
        #expect(summary.freeCount == 1)
        #expect(summary.unknownCount == 1)
        #expect(L10n(language: .en).groupSummaryLine(summary).contains("Unknown: 1"))
        #expect(L10n(language: .zhHant).groupSummaryLine(summary).contains("未知: 1"))
    }

    @Test("Cross-host LocalStatsReport decoding and StatsScope persistence")
    @MainActor
    func crossHostStatsDecodingAndScopePersistence() throws {
        let store = InMemoryPreferencesStore()
        let state = AppState(cliPath: nil, preferences: store)
        #expect(state.statsScope == .allHosts)

        state.statsScope = .local
        let reloaded = AppState(cliPath: nil, preferences: store)
        #expect(reloaded.statsScope == .local)

        let jsonAllHosts = """
        {
          "version": "0.3.2",
          "scope": "all-hosts",
          "machine_id": "abc123def456",
          "days": "7",
          "generated_at": "2026-12-31T00:00:00Z",
          "conversations_scanned": 5,
          "generations_count": 12,
          "total_input_tokens": 5000,
          "total_output_tokens": 1200,
          "total_cache_read_tokens": 45000,
          "cache_hit_rate": 0.9,
          "median_ttft_ms": 1350.0,
          "median_tok_per_sec": 110.5,
          "hosts": [
            {
              "host": "local",
              "machine_id": "abc123def456",
              "status": "ok",
              "deduped_aliases": [],
              "conversations_scanned": 2,
              "generations_count": 4,
              "total_tokens": 15000,
              "total_input_tokens": 2000,
              "total_output_tokens": 400,
              "total_cache_read_tokens": 12600,
              "fetched_at": "2026-12-31T00:00:00Z",
              "error": null
            },
            {
              "host": "devbox",
              "machine_id": "fed654cba321",
              "status": "ok",
              "deduped_aliases": ["devbox_lan"],
              "conversations_scanned": 3,
              "generations_count": 8,
              "total_tokens": 36200,
              "total_input_tokens": 3000,
              "total_output_tokens": 800,
              "total_cache_read_tokens": 32400,
              "fetched_at": "2026-12-31T00:00:00Z",
              "error": null
            },
            {
              "host": "legacy_node",
              "machine_id": null,
              "status": "needs_script_sync",
              "deduped_aliases": [],
              "conversations_scanned": 0,
              "generations_count": 0,
              "total_tokens": 0,
              "total_input_tokens": 0,
              "total_output_tokens": 0,
              "total_cache_read_tokens": 0,
              "fetched_at": null,
              "error": "invalid choice: 'stats'"
            }
          ],
          "models": []
        }
        """
        let decoded = try JSONDecoder().decode(LocalStatsReport.self, from: Data(jsonAllHosts.utf8))
        #expect(decoded.scope == "all-hosts")
        #expect(decoded.machineId == "abc123def456")
        #expect(decoded.hosts.count == 3)
        #expect(decoded.hosts[1].dedupedAliases == ["devbox_lan"])
        #expect(decoded.hosts[2].status == "needs_script_sync")
    }

    @Test("BUG-02/04/05/08/12/13 & H3: AppState concurrency, instant meta/quota reconciliation, stats request superseding, and CLIRunner timeout")
    @MainActor
    func appStateConcurrencyReconciliationAndTimeout() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-acct-swift-race-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let fakeCLI = tmpDir.appendingPathComponent("fake-agy-acct.py")
        let logFile = tmpDir.appendingPathComponent("calls.log")
        let script = """
        #!/usr/bin/env python3
        import json, os, sys, time
        args = sys.argv[1:]
        with open(os.environ["CALL_LOG"], "a", encoding="utf-8") as fh:
            fh.write(" ".join(args) + "\\n")
        cmd = args[0] if args else ""
        if cmd == "list":
            delay = float(os.environ.get("LIST_DELAY", "0"))
            if delay > 0:
                time.sleep(delay)
            print(json.dumps([{
                "alias": "acct1",
                "email": "acct1@example.com",
                "updated_display": "2026-12-31 00:00",
                "rt_hash": "hash1",
                "active": True,
                "active_exact": True,
                "note": "initial",
                "disabled": False,
                "tier": "free",
                "tier_label": "Free",
                "tier_source": "hub"
            }]))
        elif cmd == "hosts":
            print(json.dumps({"self_host": "local", "config_path": "/tmp/cfg", "hosts": [{"host": "local", "is_self": True, "ssh_target": None, "aliases": []}]}))
        elif cmd == "all-status":
            delay = float(os.environ.get("STATUS_DELAY", "0"))
            if delay > 0:
                time.sleep(delay)
            print(json.dumps([{"host": "local", "reachable": True, "active_email": "acct1@example.com", "rt_hash": "hash1"}]))
        elif cmd == "quota":
            print(json.dumps({
                "version": "0.3.2",
                "generated_at": "2026-12-31T00:00:00Z",
                "accounts": [{
                    "alias": "acct1",
                    "email": "acct1@example.com",
                    "ok": True,
                    "stale": False,
                    "tier": "pro",
                    "tier_label": "Pro",
                    "tier_source": "inferred",
                    "note": "initial",
                    "disabled": False,
                    "groups": []
                }]
            }))
        elif cmd == "meta":
            print(json.dumps({
                "alias": "acct1",
                "email": "acct1@example.com",
                "note": "instant-note",
                "disabled": True,
                "tier_override": "ultra",
                "tier": "ultra",
                "tier_label": "Ultra",
                "tier_source": "manual"
            }))
        elif cmd == "rm":
            print("removed")
        elif cmd == "stats":
            days = args[args.index("--days") + 1] if "--days" in args else "7"
            scope = "all-hosts" if "--all-hosts" in args else "local"
            if days == "7":
                time.sleep(0.35)
            else:
                time.sleep(0.03)
            print(json.dumps({
                "version": "0.3.2",
                "scope": scope,
                "days": days,
                "generated_at": "2026-12-31T00:00:00Z",
                "conversations_scanned": 1,
                "generations_count": 3 if days == "30" else 1,
                "total_input_tokens": 100,
                "total_output_tokens": 50,
                "total_cache_read_tokens": 500,
                "hosts": [],
                "models": []
            }))
        elif cmd == "sleep":
            time.sleep(5.0)
            print("done")
        """
        try Data(script.utf8).write(to: fakeCLI)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeCLI.path)

        let baseEnv = ["CALL_LOG": logFile.path]
        let state = AppState(cliPath: fakeCLI.path, environmentOverrides: baseEnv, preferences: InMemoryPreferencesStore())

        // 1. Initial load -> acct1 starts as Free (hub)
        await state.refreshAll()
        #expect(state.accounts.first?.tier == .free)

        // 2. BUG-02: refreshQuota reconciles state.accounts immediately to Pro without refreshAll()
        await state.refreshQuota(force: true)
        #expect(state.accounts.first?.tier == .pro)
        #expect(state.accounts.first?.tierSource == "inferred")
        #expect(state.quotaByAlias["acct1"]?.tier == .pro)

        // 3. BUG-12: updateAccountMeta updates BOTH state.accounts and quotaByAlias immediately WITHOUT calling all-status
        let callsBeforeMeta = ((try? String(contentsOf: logFile, encoding: .utf8)) ?? "").split(separator: "\n").count
        await state.updateAccountMeta(alias: "acct1", note: "instant-note", disabled: true, tier: "ultra")
        #expect(state.accounts.first?.tier == .ultra)
        #expect(state.accounts.first?.note == "instant-note")
        #expect(state.accounts.first?.disabled == true)
        #expect(state.quotaByAlias["acct1"]?.tier == .ultra)
        #expect(state.quotaByAlias["acct1"]?.note == "instant-note")
        let callsAfterMeta = ((try? String(contentsOf: logFile, encoding: .utf8)) ?? "").split(separator: "\n")
        let addedCalls = callsAfterMeta.dropFirst(callsBeforeMeta)
        #expect(!addedCalls.contains { $0.contains("all-status") })

        // 4. BUG-05: slow 7d stats followed immediately by fast 30d stats -> 30d wins and slow 7d is discarded!
        let tSlow = Task { await state.loadLocalStats(days: .sevenDays, scope: .local, force: true) }
        try await Task.sleep(for: .milliseconds(30))
        let tFast = Task { await state.loadLocalStats(days: .thirtyDays, scope: .allHosts, force: true) }
        await tFast.value
        await tSlow.value
        #expect(state.statsWindow == .thirtyDays)
        #expect(state.statsScope == .allHosts)
        #expect(state.statsReport?.days == "30")
        #expect(state.statsReport?.scope == "all-hosts")
        #expect(state.statsLoading == false)

        // 5. BUG-04: removeAccount clears quotaByAlias immediately
        await state.removeAccount(alias: "acct1", allHosts: false)
        #expect(state.quotaByAlias["acct1"] == nil)

        // 6. BUG-13: slow listAccounts in refreshAll started BEFORE updateAccountMeta cannot overwrite newer updateAccountMeta
        let raceState = AppState(
            cliPath: fakeCLI.path,
            environmentOverrides: ["CALL_LOG": logFile.path, "LIST_DELAY": "0.40", "STATUS_DELAY": "0.60"],
            preferences: InMemoryPreferencesStore()
        )
        raceState.accounts = [makeAccount("acct1", tier: .free, tierSource: "hub")]
        let r1 = Task { await raceState.refreshAll() }
        for _ in 0..<40 where !raceState.isLoading {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(raceState.isLoading == true)
        await raceState.updateAccountMeta(alias: "acct1", note: "instant-note", disabled: true, tier: "ultra")
        await r1.value
        #expect(raceState.accounts.first?.tier == .ultra)  // older refreshAll did NOT clobber newer meta!
        #expect(raceState.isLoading == false)

        // BUG-08: overlapping refreshAll calls keep isLoading == true until the last in-flight refresh finishes
        let rOverlap1 = Task { await raceState.refreshAll() }
        for _ in 0..<40 where !raceState.isLoading {
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(150))
        let rOverlap2 = Task { await raceState.refreshAll() }
        await rOverlap1.value
        #expect(raceState.isLoading == true)
        await rOverlap2.value
        #expect(raceState.isLoading == false)

        // 7. H3: CLIRunner.run enforces timeout and kills hung subprocess
        let runner = CLIRunner(cliPath: fakeCLI.path, environmentOverrides: baseEnv)
        var timedOut = false
        do {
            _ = try await runner.run(["sleep"], timeout: 1.0)
        } catch let err as CLIError {
            if case .timedOut = err {
                timedOut = true
            }
        }
        #expect(timedOut == true)
    }

    @Test("Part A: HostStatus decodes cli_version and mergeHostStatuses preserves cached cli_version")
    func cliVersionDecodingAndStalePreservation() throws {
        let jsonNew = """
        {"host": "node-a", "ssh_target": "node-a", "reachable": true, "cli_version": "0.3.3", "active_email": "work@example.com", "rt_hash": "aaa111"}
        """
        let jsonLegacy = """
        {"host": "node-b", "ssh_target": "node-b", "reachable": true, "active_email": "work@example.com", "rt_hash": "bbb222"}
        """
        let nodeA = try JSONDecoder().decode(HostStatus.self, from: Data(jsonNew.utf8))
        let nodeB = try JSONDecoder().decode(HostStatus.self, from: Data(jsonLegacy.utf8))
        #expect(nodeA.cliVersion == "0.3.3")
        #expect(nodeB.cliVersion == nil)

        // When node-a goes unreachable, mergeHostStatuses preserves last known cliVersion alongside activeEmail
        let nodeADown = HostStatus(host: "node-a", sshTarget: "node-a", reachable: false, warnings: ["timeout"])
        let merged = mergeHostStatuses(previous: [nodeA], incoming: [nodeADown])
        #expect(merged.count == 1)
        #expect(merged[0].stalePreserved == true)
        #expect(merged[0].cliVersion == "0.3.3")
        #expect(merged[0].activeEmail == "work@example.com")
    }

    @Test("AUD-01: QuotaBucket/AccountQuota pre-cache parsed dates without leaking keys and formatRelativeMinutes works in EN/ZH")
    func cachedDatesAndMinuteRelativeFormatting() throws {
        let bucketJSON = """
        {"id": "gemini-weekly", "name": "Gemini", "window": "weekly", "remaining_fraction": 0.75, "reset_time": "2026-12-31T12:00:00Z"}
        """
        let bucket = try JSONDecoder().decode(QuotaBucket.self, from: Data(bucketJSON.utf8))
        #expect(bucket.resetDate != nil)
        let encodedBucket = String(decoding: try JSONEncoder().encode(bucket), as: UTF8.self)
        #expect(!encodedBucket.contains("resetDate"))

        let quota = AccountQuota(alias: "work", ok: true, fetchedAt: "2026-12-31T11:30:00Z", groups: [])
        #expect(quota.fetchedDate != nil)
        let encodedQuota = String(decoding: try JSONEncoder().encode(quota), as: UTF8.self)
        #expect(!encodedQuota.contains("fetchedDate"))

        let base = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(formatRelativeMinutes(since: base, now: base.addingTimeInterval(20), language: .en) == "<1m")
        #expect(formatRelativeMinutes(since: base, now: base.addingTimeInterval(20), language: .zhHant) == "<1 分鐘")
        #expect(formatRelativeMinutes(since: base, now: base.addingTimeInterval(185), language: .en) == "3m ago")
        #expect(formatRelativeMinutes(since: base, now: base.addingTimeInterval(185), language: .zhHant) == "3 分鐘前")
        #expect(formatRelativeMinutes(since: base, now: base.addingTimeInterval(7300), language: .en) == "2h ago")
        #expect(formatRelativeMinutes(since: base, now: base.addingTimeInterval(7300), language: .zhHant) == "2 小時前")
        #expect(formatRelativeMinutes(since: base, now: base.addingTimeInterval(180_000), language: .en) == "2d ago")
        #expect(formatRelativeMinutes(since: base, now: base.addingTimeInterval(180_000), language: .zhHant) == "2 天前")
    }

    @Test("AUD-02: FileChangePoller.syncSnapshots suppresses self-writes and .meta watch skips SSH all-status")
    @MainActor
    func fileChangePollerSyncSnapshotsAndMetaWatchNoSsh() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-acct-aud02-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let metaURL = tmpDir.appendingPathComponent(".meta.json")
        let quotaURL = tmpDir.appendingPathComponent("quota.json")
        var events: [Set<WatchedFileKind>] = []
        let poller = FileChangePoller(paths: [.meta: metaURL.path, .quota: quotaURL.path], intervalSeconds: 60) { changed in
            events.append(changed)
        }
        poller.start()
        defer { poller.stop() }

        // App writes .meta.json and immediately calls syncSnapshots() -> checkOnce must emit NOTHING
        try Data("{\"a\":{\"note\":\"self\"}}".utf8).write(to: metaURL)
        poller.syncSnapshots()
        poller.checkOnce()
        #expect(events.isEmpty)

        // Subsequent external modification IS detected
        try Data("{\"a\":{\"note\":\"external-change\"}}".utf8).write(to: metaURL)
        poller.checkOnce()
        #expect(events == [[.meta]])

        // AppState.handleWatchedChanges([.meta]) calls list --json only (zero all-status SSH)
        let fakeCLI = tmpDir.appendingPathComponent("fake-cli.py")
        let callLog = tmpDir.appendingPathComponent("calls.log")
        let script = """
        #!/usr/bin/env python3
        import json, os, sys
        args = sys.argv[1:]
        with open(os.environ["CALL_LOG"], "a", encoding="utf-8") as fh:
            fh.write(" ".join(args) + "\\n")
        if args and args[0] == "list":
            print(json.dumps([{"alias": "w", "email": "w@example.com", "updated_display": "now", "rt_hash": "h1", "active": True, "active_exact": True}]))
        elif args and args[0] == "all-status":
            print(json.dumps([]))
        """
        try Data(script.utf8).write(to: fakeCLI)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeCLI.path)

        let state = AppState(cliPath: fakeCLI.path, environmentOverrides: ["CALL_LOG": callLog.path], preferences: InMemoryPreferencesStore())
        var mutationCallbacks = 0
        state.onLocalFilesMutated = { mutationCallbacks += 1 }
        await state.handleWatchedChanges([.meta])

        let calls = try String(contentsOf: callLog, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(calls.contains { $0.hasPrefix("list ") })
        #expect(!calls.contains { $0.contains("all-status") })
        #expect(mutationCallbacks == 1)
    }

    @Test("AUD-09 & HRD-02: Banner preservation across refreshAll and fast single-host switch refresh")
    @MainActor
    func bannerPreservationAndScopedSingleHostSwitch() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-acct-aud09-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let fakeCLI = tmpDir.appendingPathComponent("fake-cli.py")
        let callLog = tmpDir.appendingPathComponent("calls.log")
        let script = """
        #!/usr/bin/env python3
        import json, os, sys
        args = sys.argv[1:]
        with open(os.environ["CALL_LOG"], "a", encoding="utf-8") as fh:
            fh.write(" ".join(args) + "\\n")
        cmd = args[0] if args else ""
        if cmd == "list":
            print(json.dumps([{"alias": "work", "email": "work@example.com", "updated_display": "now", "rt_hash": "h1", "active": True, "active_exact": True}]))
        elif cmd == "hosts":
            print(json.dumps({"self_host": "local", "config_path": "/tmp/cfg", "hosts": [{"host": "local", "is_self": True, "ssh_target": None, "aliases": []}]}))
        elif cmd == "all-status":
            if "--hosts" in args:
                h = args[args.index("--hosts") + 1]
                print(json.dumps([{"host": h, "reachable": True, "cli_version": "0.3.3", "active_email": "work@example.com", "rt_hash": "h1"}]))
            else:
                print(json.dumps([
                    {"host": "local", "reachable": True, "cli_version": "0.3.3", "active_email": "work@example.com", "rt_hash": "h1"},
                    {"host": "node-a", "ssh_target": "node-a", "reachable": True, "cli_version": "0.3.3", "active_email": "work@example.com", "rt_hash": "h1"}
                ]))
        elif cmd == "set":
            if os.environ.get("FAIL_SWITCH") == "1":
                print(json.dumps([{"host": "local", "ok": False, "alias": "work", "email": "work@example.com", "detail": "lock contention"}]))
            else:
                print(json.dumps([{"host": "local", "ok": True, "alias": "work", "email": "work@example.com", "detail": "work@example.com"}]))
        elif cmd == "use":
            print(json.dumps({"ok": False, "host": "local", "alias": "work", "email": "work@example.com", "credential_written": False, "reopen_status": "skipped-busy-hub", "identity_confirmed": False, "detail": "busy"}))
        """
        try Data(script.utf8).write(to: fakeCLI)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeCLI.path)

        // 1. Failed switch preserves its error banner across follow-up refresh
        let failState = AppState(
            cliPath: fakeCLI.path,
            environmentOverrides: ["CALL_LOG": callLog.path, "FAIL_SWITCH": "1"],
            preferences: InMemoryPreferencesStore()
        )
        await failState.refreshAll()
        await failState.switchHost("local", to: "work")
        #expect(failState.bannerIsError == true)
        #expect(failState.bannerMessage?.contains("lock contention") == true)

        // 2. Scoped HRD-02: switchHost only called `all-status --hosts local`, not full all-status
        let logLines = try String(contentsOf: callLog, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(logLines.contains { $0.contains("all-status --json --hosts local") })

        // 3. reopenLocalAntigravityApp returning skipped-busy-hub keeps error banner intact
        await failState.reopenLocalAntigravityApp(forAccount: "work")
        #expect(failState.bannerIsError == true)
        #expect(failState.bannerMessage?.contains("busy") == true || failState.bannerMessage?.contains("Skipped") == true)

        // 4. refreshAll(preserveBanner: true) preserves non-refresh error banner
        await failState.refreshAll(preserveBanner: true)
        #expect(failState.bannerIsError == true)
        #expect(failState.bannerMessage != nil)
    }

    @Test("AUD-03, AUD-04, AUD-05, AUD-06: Stats mismatch, concurrent refreshAll+quota, tier parity, and localization")
    @MainActor
    func statsScopeConcurrentRefreshTierParityAndL10n() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-acct-aud3456-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let fakeCLI = tmpDir.appendingPathComponent("fake-cli.py")
        let script = """
        #!/usr/bin/env python3
        import json, os, sys, time
        args = sys.argv[1:]
        cmd = args[0] if args else ""
        if cmd == "list":
            time.sleep(0.25)
            print(json.dumps([
                {"alias": "acct1", "email": "a1@example.com", "updated_display": "now", "rt_hash": "h1", "active": True, "active_exact": True, "tier": "free", "tier_label": "Free", "tier_source": "hub"},
                {"alias": "acct2", "email": "a2@example.com", "updated_display": "now", "rt_hash": "h2", "active": False, "active_exact": False, "tier": "pro", "tier_label": "Pro", "tier_source": "inferred"}
            ]))
        elif cmd == "hosts":
            print(json.dumps({"self_host": "local", "config_path": "/tmp/cfg", "hosts": [{"host": "local", "is_self": True, "ssh_target": None, "aliases": []}]}))
        elif cmd == "all-status":
            print(json.dumps([{"host": "local", "reachable": True, "cli_version": "0.3.3", "active_email": "a1@example.com", "rt_hash": "h1"}]))
        elif cmd == "quota":
            time.sleep(0.03)
            print(json.dumps({
                "version": "0.3.3",
                "generated_at": "2026-12-31T00:00:00Z",
                "accounts": [{"alias": "acct1", "email": "a1@example.com", "ok": True, "stale": False, "tier": "pro", "tier_label": "Pro", "tier_source": "inferred", "groups": []}]
            }))
        elif cmd == "stats":
            if "--all-hosts" in args:
                sys.stderr.write("ssh stats failed\\n")
                sys.exit(1)
            print(json.dumps({"version": "0.3.3", "scope": "local", "days": "7", "generated_at": "2026-12-31T00:00:00Z", "conversations_scanned": 2, "generations_count": 4, "total_input_tokens": 100, "total_output_tokens": 50, "total_cache_read_tokens": 0, "hosts": [], "models": []}))
        """
        try Data(script.utf8).write(to: fakeCLI)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeCLI.path)

        // AUD-04: refreshQuota finishes BEFORE slow refreshAll's listAccounts -> refreshAll must NOT drop acct2!
        let state = AppState(cliPath: fakeCLI.path, preferences: InMemoryPreferencesStore())
        state.accounts = [makeAccount("acct1", tier: .free, tierSource: "hub")]
        async let rAll: Void = state.refreshAll()
        async let rQuota: Void = state.refreshQuota(force: true)
        _ = await (rAll, rQuota)
        #expect(state.accounts.map(\.alias) == ["acct1", "acct2"])

        // AUD-03: local 7d stats succeeds, subsequent all-hosts 30d fails -> statsError set while cached report keeps scope="local", days="7"
        await state.loadLocalStats(days: .sevenDays, scope: .local, force: true)
        #expect(state.statsReport?.scope == "local")
        #expect(state.statsReport?.days == "7")
        #expect(state.statsUpdatedAt != nil)
        #expect(state.statsError == nil)

        await state.loadLocalStats(days: .thirtyDays, scope: .allHosts, force: true)
        #expect(state.statsError != nil)
        #expect(state.statsReport?.scope == "local")
        #expect(state.statsReport?.days == "7")

        // AUD-06: Tier parity edge cases (stale hub vs inferred, stale quota never overwrites fresh hub/manual)
        let inferredPro = makeAccount("p1", tier: .pro, tierSource: "inferred")
        let staleHubFreeQuota = AccountQuota(alias: "p1", ok: true, stale: false, tier: .free, tierLabel: "Free", tierSource: "hub")
        #expect(effectiveTier(account: inferredPro, quota: staleHubFreeQuota) == .pro)

        let hubUltraQuota = AccountQuota(alias: "p1", ok: true, stale: false, tier: .ultra, tierLabel: "Ultra", tierSource: "hub")
        #expect(effectiveTier(account: inferredPro, quota: hubUltraQuota) == .ultra)

        let hubProAcct = makeAccount("p2", tier: .pro, tierSource: "hub")
        let staleInferredFree = AccountQuota(alias: "p2", ok: false, stale: true, tier: .free, tierLabel: "Free", tierSource: "inferred")
        #expect(effectiveTier(account: hubProAcct, quota: staleInferredFree) == .pro)

        let freshInferredFree = AccountQuota(alias: "p2", ok: true, stale: false, tier: .free, tierLabel: "Free", tierSource: "inferred")
        #expect(effectiveTier(account: hubProAcct, quota: freshInferredFree) == .free)

        let manualAcct = makeAccount("p3", tier: .free, tierSource: "manual", note: "keep-note")
        let freshInferredPro = AccountQuota(alias: "p3", ok: true, stale: false, tier: .pro, tierLabel: "Pro", tierSource: "inferred", note: "keep-note")
        let recState = AppState(cliPath: nil, preferences: InMemoryPreferencesStore())
        recState.accounts = [hubProAcct, manualAcct]
        recState.reconcileAccountMetadata(from: [staleInferredFree, freshInferredPro])
        #expect(recState.accounts[0].tier == .pro)       // stale quota did NOT overwrite fresh hub Pro
        #expect(recState.accounts[1].tier == .free)      // manual Free NEVER overwritten
        #expect(recState.accounts[1].tierSource == "manual")

        // AUD-05: Localized banners & switchMenuLabel ZH tags
        let zh = L10n(language: .zhHant)
        let en = L10n(language: .en)
        #expect(zh.bannerSwitchedHost("local", to: "work").contains("已將"))
        #expect(en.bannerSwitchedHost("local", to: "work").contains("Switched"))
        #expect(zh.hostCliNeedsSync("0.2.3") == "v0.2.3 · 需同步")
        #expect(en.hostCliNeedsSync("0.2.3") == "v0.2.3 · Needs sync")
        #expect(zh.hostCliOldNeedsSync == "舊版 · 需同步")
        #expect(en.hostCliOldNeedsSync == "Old · Needs sync")
        let pausedAcct = makeAccount("p_zh", tier: .pro, tierSource: "inferred", disabled: true)
        let readyBucket = QuotaBucket(id: "gemini-weekly", name: "Gemini", window: "weekly", pool: "gemini-shared", remainingFraction: 1.0)
        let readyQuota = AccountQuota(alias: "p_zh", ok: true, groups: [QuotaGroup(name: "Gemini", buckets: [readyBucket])])
        let zhMenu = switchMenuLabel(for: pausedAcct, quota: readyQuota, language: .zhHant)
        #expect(zhMenu.contains("[已暫停]"))
        #expect(zhMenu.contains("(就緒)"))
    }
}
