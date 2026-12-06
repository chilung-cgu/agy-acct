import AgyAcctCore
import AppKit
import Foundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: MenuBarController?
    private let state = AppState()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        controller = MenuBarController(state: state)
    }
}

@main
struct AgyAcctAppEntry {
    static func main() {
        if CommandLine.arguments.contains("--smoke") {
            let group = DispatchGroup()
            group.enter()
            final class ResultBox: @unchecked Sendable {
                var exitCode: Int32 = 1
                var errMsg: String = ""
            }
            let box = ResultBox()
            Task.detached {
                guard let cliPath = CLIRunner.discoverCLIPath() else {
                    box.errMsg = "CLI not found"
                    group.leave()
                    return
                }
                let runner = CLIRunner(cliPath: cliPath)
                do {
                    let helpOut = try await runner.run(["--help"])
                    let hostsResp = try await runner.listHosts()
                    if helpOut.exitCode == 0 && !hostsResp.hosts.isEmpty {
                        box.exitCode = 0
                    } else {
                        box.errMsg = "Unexpected CLI check result"
                    }
                } catch {
                    box.errMsg = error.localizedDescription
                }
                group.leave()
            }
            group.wait()
            if box.exitCode == 0 {
                print("SMOKE_OK")
                Foundation.exit(0)
            } else {
                fputs("SMOKE_FAIL: \(box.errMsg)\n", stderr)
                Foundation.exit(box.exitCode)
            }
        }

        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = AppDelegate()
            app.delegate = delegate
            app.run()
        }
    }
}
