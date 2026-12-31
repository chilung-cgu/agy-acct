import Foundation
import Observation
import ServiceManagement

@MainActor
@Observable
final class LaunchAtLoginController {
    private(set) var isEnabled: Bool = false
    private(set) var requiresApproval: Bool = false
    private(set) var statusMessage: String? = nil

    init() {
        refresh()
    }

    var isBundledApp: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    func refresh() {
        guard isBundledApp else {
            isEnabled = false
            requiresApproval = false
            return
        }
        let status = SMAppService.mainApp.status
        switch status {
        case .enabled:
            isEnabled = true
            requiresApproval = false
        case .requiresApproval:
            isEnabled = true
            requiresApproval = true
        case .notRegistered, .notFound:
            isEnabled = false
            requiresApproval = false
        @unknown default:
            isEnabled = false
            requiresApproval = false
        }
    }

    func setEnabled(_ enable: Bool, isTraditionalChinese: Bool = false) {
        statusMessage = nil
        guard isBundledApp else {
            isEnabled = false
            statusMessage = isTraditionalChinese
                ? "請從打包後的 AgyAcct.app（例如 /Applications/AgyAcct.app）開啟以設定開機啟動。"
                : "Launch at Login requires running from the packaged AgyAcct.app bundle."
            return
        }
        do {
            if enable {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refresh()
            if requiresApproval {
                statusMessage = isTraditionalChinese
                    ? "請到「系統設定 > 一般 > 登入項目」核准 AgyAcct。"
                    : "Please approve AgyAcct in System Settings > General > Login Items."
            }
        } catch {
            refresh()
            let errText = error.localizedDescription
            statusMessage = isTraditionalChinese
                ? "無法變更登入啟動（ad-hoc 簽章或開發環境可能受限）：\(errText)"
                : "Could not update Launch at Login (ad-hoc/dev builds may require System Settings > Login Items): \(errText)"
        }
    }
}
