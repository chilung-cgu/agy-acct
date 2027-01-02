import Darwin
import Foundation

public struct CLIOutput: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
}

public enum CLIError: LocalizedError, Sendable, Equatable {
    case cliNotFound
    case lockContention(String)
    case commandFailed(args: [String], exitCode: Int32, message: String)
    case timedOut(args: [String], seconds: TimeInterval)
    case invalidJSON(String)
    case appleScriptFailed(String)

    public var errorDescription: String? {
        switch self {
        case .cliNotFound:
            return "Could not locate `agy-acct` CLI script."
        case let .lockContention(detail):
            return detail.isEmpty
                ? "Another agy-acct switch or write operation is in progress (exit 5). Try again shortly."
                : detail
        case let .commandFailed(args, exitCode, message):
            let cmd = args.joined(separator: " ")
            return message.isEmpty ? "Command `\(cmd)` failed with exit code \(exitCode)." : message
        case let .timedOut(args, seconds):
            let cmd = args.joined(separator: " ")
            return "Command `\(cmd)` timed out after \(Int(seconds.rounded()))s."
        case let .invalidJSON(detail):
            return "Failed to parse JSON from agy-acct: \(detail)"
        case let .appleScriptFailed(detail):
            return "macOS AppleScript action failed: \(detail)"
        }
    }
}

public func shellQuote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
}

public struct CLIRunner: Sendable {
    public let cliPath: String
    public let environmentOverrides: [String: String]

    public init(cliPath: String, environmentOverrides: [String: String] = [:]) {
        self.cliPath = cliPath
        self.environmentOverrides = environmentOverrides
    }

    public static func discoverCLIPath(
        bundle: Bundle = .main,
        fileManager: FileManager = .default
    ) -> String? {
        let env = ProcessInfo.processInfo.environment
        if let override = env["AGY_ACCT_CLI"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty,
           fileManager.isExecutableFile(atPath: override)
        {
            return override
        }

        if let bundled = bundle.resourceURL?.appendingPathComponent("agy-acct").path,
           fileManager.isExecutableFile(atPath: bundled)
        {
            return bundled
        }

        let localBin = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/bin/agy-acct").path
        if fileManager.isExecutableFile(atPath: localBin) {
            return localBin
        }

        let cwd = URL(fileURLWithPath: fileManager.currentDirectoryPath)
        for rel in ["cli/agy-acct", "../cli/agy-acct"] {
            let candidate = cwd.appendingPathComponent(rel).standardizedFileURL.path
            if fileManager.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    public func run(_ args: [String], timeout: TimeInterval = 60) async throws -> CLIOutput {
        let path = cliPath
        let overrides = environmentOverrides
        let effectiveTimeout = max(1.0, timeout)
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CLIOutput, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
                proc.arguments = [path] + args

                var env = ProcessInfo.processInfo.environment
                for (k, v) in overrides {
                    env[k] = v
                }
                proc.environment = env

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                proc.standardOutput = stdoutPipe
                proc.standardError = stderrPipe

                do {
                    try proc.run()
                } catch {
                    continuation.resume(throwing: error)
                    return
                }

                final class StateBox: @unchecked Sendable {
                    let lock = NSLock()
                    var resumed = false
                    var outData = Data()
                    var errData = Data()
                }
                let box = StateBox()
                let group = DispatchGroup()

                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInitiated))
                timer.schedule(deadline: .now() + effectiveTimeout)
                timer.setEventHandler {
                    var shouldKill = false
                    box.lock.withLock {
                        if !box.resumed {
                            box.resumed = true
                            shouldKill = true
                        }
                    }
                    guard shouldKill else { return }
                    timer.cancel()
                    let pid = proc.processIdentifier
                    if proc.isRunning {
                        proc.terminate()
                        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
                            if proc.isRunning && pid > 0 {
                                kill(pid, SIGKILL)
                            }
                        }
                    }
                    continuation.resume(throwing: CLIError.timedOut(args: args, seconds: effectiveTimeout))
                }
                timer.resume()

                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    defer { try? stdoutPipe.fileHandleForReading.close() }
                    let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    box.lock.withLock { box.outData = data }
                    group.leave()
                }

                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    defer { try? stderrPipe.fileHandleForReading.close() }
                    let data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    box.lock.withLock { box.errData = data }
                    group.leave()
                }

                group.wait()
                proc.waitUntilExit()
                timer.cancel()

                let result: CLIOutput? = box.lock.withLock {
                    if box.resumed { return nil }
                    box.resumed = true
                    let outStr = String(data: box.outData, encoding: .utf8) ?? ""
                    let errStr = String(data: box.errData, encoding: .utf8) ?? ""
                    return CLIOutput(exitCode: proc.terminationStatus, stdout: outStr, stderr: errStr)
                }
                if let result {
                    continuation.resume(returning: result)
                }
            }
        }
    }

    private func decodeJSON<T: Decodable>(_ type: T.Type, from text: String) throws -> T {
        let data = Data(text.utf8)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw CLIError.invalidJSON(error.localizedDescription)
        }
    }

    private func bestErrorMessage(_ output: CLIOutput) -> String {
        let err = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if !err.isEmpty { return err }
        return output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func failureError(args: [String], output: CLIOutput) -> CLIError {
        let msg = bestErrorMessage(output)
        if output.exitCode == 5 {
            return .lockContention(msg)
        }
        return .commandFailed(args: args, exitCode: output.exitCode, message: msg)
    }

    public func listAccounts() async throws -> [AccountItem] {
        let args = ["list", "--json"]
        let out = try await run(args)
        if out.exitCode != 0 {
            throw failureError(args: args, output: out)
        }
        return try decodeJSON([AccountItem].self, from: out.stdout)
    }

    public func allStatus(hosts: [String]? = nil) async throws -> [HostStatus] {
        var args = ["all-status", "--json"]
        if let hosts, !hosts.isEmpty {
            args.append(contentsOf: ["--hosts", hosts.joined(separator: ",")])
        }
        let out = try await run(args)
        let trimmed = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        // all-status returns exit code 1 if any host has warnings/unreachable, while still emitting valid JSON.
        if trimmed.hasPrefix("["), let parsed = try? JSONDecoder().decode([HostStatus].self, from: Data(trimmed.utf8)) {
            return parsed
        }
        throw failureError(args: args, output: out)
    }

    public func quota(aliases: [String] = [], refresh: Bool = false) async throws -> QuotaReport {
        var args = ["quota"] + aliases
        if refresh {
            args.append("--refresh")
        }
        args.append("--json")
        let out = try await run(args, timeout: 120)
        let trimmed = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{"), let parsed = try? JSONDecoder().decode(QuotaReport.self, from: Data(trimmed.utf8)) {
            return parsed
        }
        throw failureError(args: args, output: out)
    }

    public func switchHosts(
        assignments: [String],
        hosts: [String]? = nil,
        restartApp: Bool = false
    ) async throws -> [SwitchResult] {
        var args = ["set"] + assignments
        if let hosts, !hosts.isEmpty {
            args.append(contentsOf: ["--hosts", hosts.joined(separator: ",")])
        }
        if restartApp {
            args.append("--restart-app")
        }
        args.append("--json")
        let out = try await run(args)
        let trimmed = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("["), let parsed = try? JSONDecoder().decode([SwitchResult].self, from: Data(trimmed.utf8)) {
            return parsed
        }
        throw failureError(args: args, output: out)
    }

    public func reopenLocalApp(account: String) async throws -> String {
        let args = ["use", account, "--restart-app"]
        let out = try await run(args)
        if out.exitCode != 0 {
            throw failureError(args: args, output: out)
        }
        return out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func reopenLocalAppJSON(account: String) async throws -> UseRestartResult {
        let args = ["use", account, "--restart-app", "--json"]
        let out = try await run(args)
        let trimmed = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{"), let parsed = try? JSONDecoder().decode(UseRestartResult.self, from: Data(trimmed.utf8)) {
            return parsed
        }
        throw failureError(args: args, output: out)
    }

    public func updateMeta(
        alias: String,
        note: String? = nil,
        disabled: Bool? = nil,
        tier: String? = nil
    ) async throws -> MetaResult {
        var args = ["meta", alias]
        if let note {
            args.append(contentsOf: ["--note", note])
        }
        if let disabled {
            args.append(disabled ? "--disable" : "--enable")
        }
        if let tier {
            args.append(contentsOf: ["--tier", tier])
        }
        args.append("--json")
        let out = try await run(args)
        if out.exitCode != 0 {
            throw failureError(args: args, output: out)
        }
        let trimmed = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") {
            return try decodeJSON(MetaResult.self, from: trimmed)
        }
        return MetaResult(alias: alias, note: note ?? "", disabled: disabled ?? false)
    }

    public func exportConfig(outputPath: String) async throws -> String {
        let args = ["config-export", "--output", outputPath]
        let out = try await run(args)
        if out.exitCode != 0 {
            throw failureError(args: args, output: out)
        }
        return out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func importConfig(inputPath: String) async throws -> String {
        let args = ["config-import", inputPath]
        let out = try await run(args)
        if out.exitCode != 0 {
            throw failureError(args: args, output: out)
        }
        return out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func localStats(days: StatsWindow = .sevenDays, allHosts: Bool = false) async throws -> LocalStatsReport {
        var args = ["stats", "--days", days.cliValue]
        if allHosts {
            args.append("--all-hosts")
        }
        args.append("--json")
        let out = try await run(args, timeout: allHosts ? 45 : 30)
        if out.exitCode != 0 {
            throw failureError(args: args, output: out)
        }
        return try decodeJSON(LocalStatsReport.self, from: out.stdout)
    }

    public func saveActiveCredential(alias: String? = nil) async throws -> SaveResult {
        var args = ["save"]
        if let alias, !alias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            args.append(alias.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        args.append("--json")
        let out = try await run(args)
        if out.exitCode != 0 {
            throw failureError(args: args, output: out)
        }
        return try decodeJSON(SaveResult.self, from: out.stdout)
    }

    public func sync(withScript: Bool = false, scriptOnly: Bool = false) async throws -> String {
        var args = ["sync"]
        if withScript { args.append("--with-script") }
        if scriptOnly { args.append("--script-only") }
        let out = try await run(args, timeout: 120)
        if out.exitCode != 0 {
            throw failureError(args: args, output: out)
        }
        return out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func listHosts() async throws -> HostsListResponse {
        let args = ["hosts", "list", "--json"]
        let out = try await run(args)
        if out.exitCode != 0 {
            throw failureError(args: args, output: out)
        }
        return try decodeJSON(HostsListResponse.self, from: out.stdout)
    }

    public func scanSshHosts() async throws -> [SshHostCandidate] {
        let args = ["hosts", "scan-ssh", "--json"]
        let out = try await run(args)
        if out.exitCode != 0 {
            throw failureError(args: args, output: out)
        }
        return try decodeJSON([SshHostCandidate].self, from: out.stdout)
    }

    public func addHost(name: String, sshTarget: String? = nil) async throws {
        var args = ["hosts", "add", name]
        if let sshTarget, !sshTarget.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            args.append(contentsOf: ["--ssh-target", sshTarget.trimmingCharacters(in: .whitespacesAndNewlines)])
        }
        let out = try await run(args)
        if out.exitCode != 0 {
            throw failureError(args: args, output: out)
        }
    }

    public func removeHost(name: String) async throws {
        let args = ["hosts", "rm", name]
        let out = try await run(args)
        if out.exitCode != 0 {
            throw failureError(args: args, output: out)
        }
    }

    public func removeAccount(exact: String, allHosts: Bool = false) async throws {
        var args = ["rm", exact]
        if allHosts { args.append("--all-hosts") }
        let out = try await run(args)
        if out.exitCode != 0 {
            throw failureError(args: args, output: out)
        }
    }

    public func initLocalConfig(selfHost: String = "local", hosts: [String] = ["local"]) async throws {
        let args = [
            "init",
            "--non-interactive",
            "--self-host", selfHost,
            "--hosts", hosts.joined(separator: ","),
        ]
        let out = try await run(args)
        if out.exitCode != 0 {
            throw failureError(args: args, output: out)
        }
    }

    public func launchAddAccountInTerminal(alias: String, restorePrev: Bool) async throws {
        var shellCmd = "/usr/bin/python3 \(shellQuote(cliPath)) add \(shellQuote(alias))"
        if restorePrev {
            shellCmd += " --restore-prev"
        }
        let escapedForAppleScript = shellCmd
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "Terminal"
            activate
            do script "\(escapedForAppleScript)"
        end tell
        """

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                proc.arguments = ["-e", script]
                let errPipe = Pipe()
                proc.standardError = errPipe
                do {
                    try proc.run()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    if proc.terminationStatus != 0 {
                        let msg = String(data: errData, encoding: .utf8) ?? "osascript error"
                        continuation.resume(throwing: CLIError.appleScriptFailed(msg.trimmingCharacters(in: .whitespacesAndNewlines)))
                    } else {
                        continuation.resume(returning: ())
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
