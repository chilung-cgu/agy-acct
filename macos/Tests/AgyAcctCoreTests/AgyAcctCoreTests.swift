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
}
