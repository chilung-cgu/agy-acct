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
}
