import Foundation

public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case en = "en"
    case zhHant = "zh-Hant"

    public static let defaultsKey = "appLanguage"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .en:
            return "English"
        case .zhHant:
            return "繁體中文"
        }
    }

    public static func load(from store: PreferencesStore) -> AppLanguage {
        guard let raw = store.string(forKey: defaultsKey),
              let lang = AppLanguage(rawValue: raw)
        else {
            return .en
        }
        return lang
    }

    public static func load(from defaults: UserDefaults = .standard) -> AppLanguage {
        load(from: UserDefaultsPreferencesStore(defaults))
    }

    public func save(to store: PreferencesStore) {
        store.set(rawValue, forKey: Self.defaultsKey)
    }

    public func save(to defaults: UserDefaults = .standard) {
        save(to: UserDefaultsPreferencesStore(defaults))
    }
}

public enum QuotaWindowFocus: String, CaseIterable, Identifiable, Sendable {
    case all = "all"
    case weekly = "weekly"
    case fiveHour = "5h"

    public static let defaultsKey = "quotaWindowFocus"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .all: return "All"
        case .weekly: return "W"
        case .fiveHour: return "5h"
        }
    }

    public func matches(window: String) -> Bool {
        switch self {
        case .all:
            return true
        case .weekly:
            return window.lowercased() == "weekly"
        case .fiveHour:
            return window.lowercased() == "5h"
        }
    }

    public static func load(from store: PreferencesStore) -> QuotaWindowFocus {
        guard let raw = store.string(forKey: defaultsKey),
              let val = QuotaWindowFocus(rawValue: raw)
        else {
            return .all
        }
        return val
    }

    public func save(to store: PreferencesStore) {
        store.set(rawValue, forKey: Self.defaultsKey)
    }
}

public struct L10n: Sendable {
    public let language: AppLanguage

    public init(language: AppLanguage = .en) {
        self.language = language
    }

    private var zh: Bool { language == .zhHant }

    // MARK: - Header & Tabs
    public var subtitleDefault: String { zh ? "Antigravity 帳號切換工具" : "Antigravity Switcher" }
    public func subtitleUpdated(_ time: String) -> String { zh ? "更新於 \(time)" : "Updated \(time)" }
    public func updateBadge(_ tag: String) -> String { zh ? "有更新 \(tag)" : "Update \(tag)" }
    public func helpOpenRelease(_ tag: String) -> String { zh ? "開啟 GitHub 發行版本 \(tag)" : "Open GitHub release \(tag)" }
    public var syncAccounts: String { zh ? "同步帳號" : "Sync Accounts" }
    public var syncScriptAndAccounts: String { zh ? "同步腳本與帳號" : "Sync Script & Accounts" }
    public var helpSync: String { zh ? "同步至遠端主機" : "Sync to remote hosts" }
    public var helpRefreshHosts: String { zh ? "重新整理所有主機" : "Refresh all hosts" }
    public var helpQuit: String { zh ? "結束 AgyAcct" : "Quit AgyAcct" }

    public var tabHosts: String { zh ? "主機" : "Hosts" }
    public var tabAccounts: String { zh ? "帳號" : "Accounts" }
    public var tabStats: String { zh ? "統計" : "Stats" }
    public var tabSettings: String { zh ? "設定" : "Settings" }

    // MARK: - Hosts Tab
    public var switchAll: String { zh ? "全部切換" : "Switch All" }
    public var apply: String { zh ? "套用" : "Apply" }
    public var noHostDataTitle: String { zh ? "尚無主機資料" : "No Host Data" }
    public var noHostDataDesc: String {
        zh ? "請點選重新整理，或先在「帳號」分頁新增帳號。" : "Click Refresh or add an account in the Accounts tab."
    }
    public var badgeThisMac: String { zh ? "本機" : "THIS MAC" }
    public var badgeCached: String { zh ? "快取" : "CACHED" }
    public func hostCliNeedsSync(_ version: String) -> String { zh ? "v\(version) · 需同步" : "v\(version) · Needs sync" }
    public var hostCliOldNeedsSync: String { zh ? "舊版 · 需同步" : "Old · Needs sync" }
    public func helpRemoteCliNeedsSync(_ targetVersion: String) -> String {
        zh
            ? "遠端 CLI 版本落後於本機（v\(targetVersion)），請點上方「同步腳本與帳號」更新。"
            : "Remote CLI is older than local (v\(targetVersion)). Run \"Sync Script & Accounts\" to update."
    }
    public var switchButton: String { zh ? "切換" : "Switch" }
    public var switchMenuPausedTag: String { zh ? "[已暫停]" : "[Paused]" }
    public var switchMenuReadyTag: String { zh ? "(就緒)" : "(Ready)" }
    public var signedOut: String { zh ? "(未登入)" : "(signed out)" }
    public var signedInHidden: String { zh ? "(已登入 · 已隱藏)" : "(signed in · hidden)" }
    public var credentialWritten: String { zh ? "憑證已寫入" : "Credential written" }
    public var badgeHubVerified: String { zh ? "Hub 已驗證" : "Hub Verified" }
    public var badgeUnconfirmed: String { zh ? "身分未確認" : "Unconfirmed" }
    public func badgeBusy(_ active: Int) -> String {
        if active > 0 {
            return zh ? "忙碌 (\(active) 執行中)" : "Busy (\(active) active)"
        }
        return zh ? "忙碌中" : "Busy"
    }
    public func liveClientMismatch(_ identity: String) -> String {
        zh ? "執行中用戶端身分：\(identity)" : "Live client identity: \(identity)"
    }
    public func warningPrefix(_ msg: String) -> String { zh ? "警告：\(msg)" : "Warning: \(msg)" }
    public func updateSavedToken(_ alias: String) -> String { zh ? "更新已存憑證 (\(alias))" : "Update Saved Token (\(alias))" }
    public var saveCurrentAccount: String { zh ? "儲存目前帳號" : "Save Current Account" }
    public var reopenApp: String { zh ? "重開 Antigravity.app" : "Reopen Antigravity.app" }
    public var agentSessionNotice: String {
        zh ? "偵測到執行中的代理工作階段，請手動 Cmd+Q 重開 Antigravity.app。" : "Agent session active: reopen Antigravity.app manually (Cmd+Q)."
    }
    public func busyReopenNotice(_ active: Int) -> String {
        if active > 0 {
            return zh ? "用戶端有 \(active) 個工作進行中，暫停自動重開。" : "Client busy (\(active) active): reopen disabled until idle."
        }
        return zh ? "用戶端忙碌或 Hub RPC 無法連線，暫停自動重開。" : "Client busy or Hub RPC unreachable: reopen disabled."
    }
    public var saveBeforeReopenNotice: String {
        zh ? "目前帳號尚未儲存，請先儲存目前帳號後再重開 Antigravity.app。" : "Save current account first before reopening Antigravity.app."
    }

    // MARK: - Banners
    public func bannerHostsUnreachable(_ count: Int) -> String {
        zh ? "\(count) 台主機無法連線，目前顯示最後已知帳號狀態。" : "\(count) host(s) unreachable; showing last known account state."
    }
    public func bannerSwitchedHost(_ host: String, to alias: String) -> String {
        zh ? "已將 \(host) 切換至 \(alias)。" : "Switched \(host) to \(alias)."
    }
    public func bannerSwitchedAllHosts(_ count: Int, to alias: String) -> String {
        zh ? "已將 \(count) 台主機切換至 \(alias)。" : "Switched \(count) host(s) to \(alias)."
    }
    public func bannerSynced(withScript: Bool) -> String {
        if withScript {
            return zh ? "已同步腳本與帳號至遠端主機。" : "Synced script and accounts to remote hosts."
        }
        return zh ? "已同步帳號至遠端主機。" : "Synced accounts to remote hosts."
    }
    public func bannerSavedToken(alias: String, rtHash: String) -> String {
        zh ? "已更新 \(alias) 的儲存憑證（\(rtHash)）。" : "Updated saved token for \(alias) (\(rtHash))."
    }
    public var bannerEnterAliasFirst: String {
        zh ? "請先輸入別名（例如 work 或 personal）。" : "Enter an alias name first (e.g. work or personal)."
    }
    public func bannerOpenedTerminalSignIn(_ alias: String) -> String {
        zh ? "已開啟終端機進行官方 OAuth 登入（\(alias)），完成後請按重新整理。" : "Opened Terminal for official OAuth sign-in (`\(alias)`). Click Refresh after signing in."
    }
    public func bannerRemovedAccount(_ alias: String) -> String {
        zh ? "已移除已存帳號 \(alias)。" : "Removed saved account \(alias)."
    }
    public var bannerEnterHostNameFirst: String {
        zh ? "請先輸入主機名稱。" : "Enter a host name first."
    }
    public func bannerAddedHost(_ name: String) -> String {
        zh ? "已新增主機 \(name)。" : "Added host \(name)."
    }
    public func bannerRemovedHost(_ name: String) -> String {
        zh ? "已移除主機 \(name)。" : "Removed host \(name)."
    }
    public func bannerUpdateAvailable(_ tag: String) -> String {
        zh ? "有新版本可用：\(tag)" : "Update available: \(tag)"
    }
    public func bannerOnLatestVersion(_ version: String) -> String {
        zh ? "目前已是最新版本（v\(version)）。" : "You're on the latest version (v\(version))"
    }

    // MARK: - Accounts Tab
    public var addAccountTitle: String { zh ? "新增帳號（官方瀏覽器 OAuth）" : "Add Account (Official Browser OAuth)" }
    public var addAccountDesc: String {
        zh ? "會開啟終端機執行 `agy-acct add`，不會呼叫 `/logout`。" : "Opens Terminal and runs `agy-acct add` without calling `/logout`."
    }
    public var aliasPlaceholder: String { zh ? "別名（例如 work）" : "Alias (e.g. work)" }
    public var signIn: String { zh ? "登入" : "Sign In" }
    public var restorePrevToggle: String { zh ? "儲存後還原目前使用中的帳號" : "Restore current active account after saving" }
    public var searchPlaceholder: String { zh ? "搜尋別名、Email 或備註…" : "Search alias, email, or note..." }
    public var proFirstPill: String { zh ? "Pro 優先" : "Pro First" }
    public var helpProFirst: String {
        zh ? "將 Pro / Ultra 付費帳號排在 Free 帳號之前" : "Prioritize paid Pro / Ultra accounts before Free accounts"
    }
    public func readyPill(_ count: Int) -> String { zh ? "就緒 (\(count))" : "Ready (\(count))" }
    public var helpReadyOnly: String {
        zh ? "只顯示尚未觸發冷卻的 100% Gemini 帳號" : "Show only accounts with untouched 100% Gemini quota"
    }
    public var helpRefreshQuota: String { zh ? "重新查詢所有帳號額度" : "Refresh quota for all accounts" }
    public var notFetched: String { zh ? "尚未查詢" : "Not fetched" }
    public var noSavedAccountsTitle: String { zh ? "尚無已存帳號" : "No Saved Accounts" }
    public var noSavedAccountsDesc: String {
        zh ? "請在上方輸入別名，透過官方 Google OAuth 登入。" : "Add an alias above to sign in via official Google OAuth."
    }
    public var noMatchingAccountsTitle: String { zh ? "沒有符合條件的帳號" : "No Matching Accounts" }
    public var noMatchingAccountsDesc: String {
        zh ? "請調整搜尋關鍵字或清除篩選條件。" : "Try adjusting your search query or filters."
    }
    public var badgePaused: String { zh ? "已暫停" : "PAUSED" }
    public var badgeReady: String { zh ? "就緒" : "Ready" }
    public var badgeCachedSmall: String { zh ? "快取" : "cached" }
    public var noFiveHourWindow: String { zh ? "無 5h 區間" : "No 5h window" }
    public var quotaDash: String { zh ? "額度：–" : "Quota: –" }
    public func reloginNeeded(_ alias: String) -> String {
        zh ? "需要重新登入：請執行 agy-acct add \(alias)" : "Re-login needed: run agy-acct add \(alias)"
    }
    public var menuEditNote: String { zh ? "編輯備註…" : "Edit Note..." }
    public var menuPauseAccount: String { zh ? "暫停此帳號" : "Pause Account" }
    public var menuEnableAccount: String { zh ? "啟用此帳號" : "Enable Account" }
    public var menuTier: String { zh ? "等級 (Tier)" : "Tier" }
    public var tierAuto: String { zh ? "自動偵測" : "Auto" }
    public var menuRemoveBackup: String { zh ? "移除帳號備份…" : "Remove Backup..." }
    public var notePlaceholder: String { zh ? "輸入備註（留空可清除）" : "Enter note (empty to clear)" }
    public var save: String { zh ? "儲存" : "Save" }
    public var cancel: String { zh ? "取消" : "Cancel" }
    public var confirmDelete: String { zh ? "確認刪除" : "Confirm" }

    public func groupSummaryLine(_ summary: AccountGroupSummary) -> String {
        var parts: [String] = []
        if summary.ultraCount > 0 {
            parts.append("Ultra: \(summary.ultraCount)")
        }
        parts.append("Pro: \(summary.proCount)")
        parts.append("Free: \(summary.freeCount)")
        if summary.unknownCount > 0 {
            parts.append(zh ? "未知: \(summary.unknownCount)" : "Unknown: \(summary.unknownCount)")
        }
        parts.append(zh ? "就緒: \(summary.readyCount)" : "Ready: \(summary.readyCount)")
        if let avg = summary.avgWeeklyPercent {
            parts.append(zh ? "週均 \(avg)%" : "Avg W \(avg)%")
        } else {
            parts.append(zh ? "週均 –" : "Avg W –")
        }
        return parts.joined(separator: " · ")
    }

    public func sortModeName(_ mode: AccountSortMode) -> String {
        switch mode {
        case .name:
            return zh ? "名稱" : "Name"
        case .geminiCdSoonest:
            return zh ? "Gemini 最快重置" : "Gemini CD Soonest"
        case .geminiReady:
            return zh ? "Gemini 就緒" : "Gemini Ready"
        case .gemini:
            return zh ? "Gemini 餘量最多" : "Most Gemini left"
        case .claude:
            return zh ? "Claude 餘量最多" : "Most Claude left"
        }
    }

    // MARK: - Stats Tab
    public func statsWindowLabel(_ w: StatsWindow) -> String {
        switch w {
        case .sevenDays: return zh ? "7 天" : "7d"
        case .thirtyDays: return zh ? "30 天" : "30d"
        case .all: return zh ? "全部" : "All"
        }
    }
    public func statsScopeLabel(_ scope: StatsScope) -> String {
        switch scope {
        case .local: return zh ? "本機" : "Local"
        case .allHosts: return zh ? "全部主機" : "All Hosts"
        }
    }
    public var statsScanning: String { zh ? "正在掃描對話紀錄…" : "Scanning conversation DBs..." }
    public var statsEmptyTitle: String { zh ? "尚無統計資料" : "No Usage Data" }
    public var statsEmptyDesc: String {
        zh ? "此範圍內在對話資料庫找不到生成紀錄。" : "No generations found in conversation DBs for this window."
    }
    public var statsTotalTokens: String { zh ? "總 Token" : "Total Tokens" }
    public var statsCacheHit: String { zh ? "快取命中率" : "Cache Hit" }
    public var statsMedianTtft: String { zh ? "TTFT 中位數" : "Median TTFT" }
    public var statsMedianSpeed: String { zh ? "速度中位數" : "Median Speed" }
    public var statsByHost: String { zh ? "各主機明細" : "Per-Host Breakdown" }
    public var statsByModel: String { zh ? "各模型明細" : "By Model" }
    public var statsRetry: String { zh ? "重試" : "Retry" }
    public func statsHostStatusBadge(_ status: String) -> String {
        switch status {
        case "ok": return "OK"
        case "cached": return zh ? "快取" : "Cached"
        case "offline": return zh ? "離線" : "Offline"
        case "needs_script_sync": return zh ? "需同步" : "Needs Sync"
        default: return status
        }
    }
    public var statsNeedsSyncHint: String {
        zh ? "請執行「同步腳本與帳號」以啟用舊版遠端主機的離線統計。" : "Run \"Sync Script & Accounts\" to enable offline stats on older remote hosts."
    }
    public func statsMetaLine(conversations: Int, generations: Int) -> String {
        zh ? "已掃描 \(conversations) 段對話 · \(generations) 次生成" : "\(conversations) conversations · \(generations) generations"
    }
    public var statsFooterNote: String {
        statsFooterNote(allHosts: false)
    }
    public func statsFooterNote(allHosts: Bool) -> String {
        if allHosts {
            return zh
                ? "跨主機離線統計（透過 SSH 彙整各主機對話紀錄，依 machine ID 自動去重），不呼叫外部 API，不含計費估算。"
                : "Offline cross-host stats aggregated over SSH (deduped by machine ID) — zero external API calls, zero pricing."
        }
        return zh
            ? "純本機離線統計（唯讀 ~/.gemini/antigravity 與 antigravity-cli 對話紀錄），不呼叫外部 API，不含計費估算。"
            : "Offline local stats from ~/.gemini/antigravity & antigravity-cli conversation DBs — zero external API calls, zero pricing."
    }

    // MARK: - Settings Tab
    public var settingsGeneral: String { zh ? "一般設定" : "General" }
    public var settingsLaunchAtLogin: String { zh ? "登入時自動啟動" : "Launch at Login" }
    public var settingsLanguage: String { zh ? "介面語言" : "Language" }
    public var settingsPrivacyMode: String { zh ? "隱私模式" : "Privacy Mode" }
    public var settingsPrivacyModeHint: String {
        zh ? "在帳號與主機分頁隱藏 Email，僅顯示別名" : "Hide emails in Accounts & Hosts views (alias only)"
    }
    public var settingsConfigBackup: String { zh ? "非機密設定備份" : "Config Backup (Non-Secret)" }
    public var settingsConfigBackupHint: String {
        zh ? "僅匯出主機清單、備註與等級覆寫，絕不含任何 OAuth Token。" : "Exports hosts, notes, and tier overrides only — zero OAuth tokens."
    }
    public var exportConfigButton: String { zh ? "匯出 JSON…" : "Export JSON..." }
    public var importConfigButton: String { zh ? "匯入 JSON…" : "Import JSON..." }
    public var configuredHosts: String { zh ? "已設定主機" : "Configured Hosts" }
    public var thisMachineTag: String { zh ? "(本機)" : "(this machine)" }
    public var addHostTitle: String { zh ? "新增主機" : "Add Host" }
    public var hostNamePlaceholder: String { zh ? "主機名稱" : "Host name" }
    public var sshTargetPlaceholder: String { zh ? "SSH 目標（選填）" : "SSH target (opt.)" }
    public var addButton: String { zh ? "新增" : "Add" }
    public var discoveredSshTitle: String { zh ? "從 ~/.ssh/config 偵測" : "Discovered in ~/.ssh/config" }
    public var scanButton: String { zh ? "掃描" : "Scan" }
    public var noSshEntries: String { zh ? "未找到具體的 Host 項目。" : "No concrete Host entries found." }
    public var configuredLabel: String { zh ? "已加入" : "Configured" }
    public var addPlusButton: String { zh ? "+ 加入" : "+ Add" }
    public var aboutTitle: String { zh ? "關於" : "About" }
    public var checkUpdatesButton: String { zh ? "檢查更新" : "Check for Updates" }
    public var openReleasesButton: String { zh ? "開啟發行頁面" : "Open Releases" }
    public var privacyDisclosure: String {
        zh ? "額度查詢僅在本機隔離暫存目錄執行官方 `agy usage`（僅由 agy 與 Google 溝通）。憑證只會在你明確執行「同步 (Sync)」時，透過 SSH 傳送到你自行設定的遠端主機。" : "Quota checks run official `agy usage` locally in an isolated temp HOME (no credentials sent anywhere except Google via agy). Credentials only leave this Mac when you explicitly run Sync to your configured SSH hosts."
    }

    // MARK: - Reopen Status Messages
    public func reopenStatusMessage(_ result: UseRestartResult) -> (text: String, isError: Bool) {
        switch result.reopenStatus {
        case "restarted":
            if result.identityConfirmed {
                return (
                    zh ? "已重新開啟 Antigravity.app（Hub 已確認身分）。" : "Reopened Antigravity.app (identity confirmed).",
                    false
                )
            }
            return (
                zh ? "已重新開啟 Antigravity.app。" : "Reopened Antigravity.app.",
                false
            )
        case "not-running":
            return (
                zh ? "憑證已寫入；Antigravity.app 目前未執行。" : "Credential written; Antigravity.app was not running.",
                false
            )
        case "skipped-active-agent":
            return (
                zh ? "已略過重開：偵測到執行中的 Antigravity 代理工作階段。" : "Skipped restart: active Antigravity agent session detected.",
                true
            )
        case "skipped-busy-hub":
            return (
                zh ? "已略過重開：偵測到用戶端工作進行中（或 Hub RPC 無法驗證）。" : "Skipped restart: client is busy (or Hub RPC unreachable).",
                true
            )
        case "quit-failed":
            let suffix = result.detail.isEmpty ? "" : " (\(result.detail))"
            return (
                zh ? "無法自動結束 Antigravity.app\(suffix)，請手動 Cmd+Q。" : "Failed to quit Antigravity.app\(suffix). Please quit manually (Cmd+Q).",
                true
            )
        case "quit-timeout":
            return (
                zh ? "等待 Antigravity.app 結束逾時，請手動 Cmd+Q 後重開。" : "Timed out waiting for Antigravity.app to quit. Please quit manually (Cmd+Q).",
                true
            )
        case "not-requested":
            return (
                zh ? "憑證已寫入（未要求重開應用程式）。" : "Credential written (app restart not requested).",
                false
            )
        default:
            let detail = result.detail.isEmpty ? result.reopenStatus : "\(result.reopenStatus): \(result.detail)"
            return (detail, !result.ok)
        }
    }
}
