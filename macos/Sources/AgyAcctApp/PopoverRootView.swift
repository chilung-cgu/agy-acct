import AgyAcctCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum MainTab: String, CaseIterable, Identifiable {
    case hosts
    case accounts
    case stats
    case settings

    var id: String { rawValue }

    func title(_ l10n: L10n) -> String {
        switch self {
        case .hosts: return l10n.tabHosts
        case .accounts: return l10n.tabAccounts
        case .stats: return l10n.tabStats
        case .settings: return l10n.tabSettings
        }
    }
}

struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

@MainActor
@Observable
final class PopoverFormModel {
    var isPanelVisible: Bool = false
    var selectedTab: MainTab = .hosts
    var bulkAlias: String = ""
    var newAlias: String = ""
    var restorePrevOnAdd: Bool = true
    var confirmDeleteAlias: String? = nil
    var editingNoteAlias: String? = nil
    var editingNoteText: String = ""
    var searchQuery: String = ""
    var newHostName: String = ""
    var newHostSshTarget: String = ""
    var showAddAccount: Bool = false
    var readyOnlyFilter: Bool = false
}

struct PopoverRootView: View {
    @Bindable var state: AppState
    @Bindable var form: PopoverFormModel
    @Bindable var launchAtLogin: LaunchAtLoginController
    let onClose: () -> Void
    let onQuit: () -> Void
    var onModalWillBegin: () -> Void = {}
    var onModalDidEnd: () -> Void = {}

    private var l10n: L10n { state.l10n }

    var body: some View {
        Group {
            if form.isPanelVisible {
                ZStack {
                    VisualEffectBackground(material: .popover, blendingMode: .behindWindow)

                    VStack(spacing: 10) {
                        headerBar
                        if let banner = state.bannerMessage {
                            bannerView(text: banner, isError: state.bannerIsError)
                        }

                        Picker("", selection: $form.selectedTab) {
                            ForEach(MainTab.allCases) { tab in
                                Text(tab.title(l10n)).tag(tab)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)

                        Group {
                            switch form.selectedTab {
                            case .hosts:
                                hostsTab
                            case .accounts:
                                accountsTab
                            case .stats:
                                statsTab
                            case .settings:
                                settingsTab
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(14)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                )
                .onAppear {
                    let validAliases = Set(state.accounts.map(\.alias))
                    if form.bulkAlias.isEmpty || !validAliases.contains(form.bulkAlias) {
                        form.bulkAlias = switchMenuAccounts.first?.alias ?? ""
                    }
                }
            } else {
                Color.clear
            }
        }
        .onChange(of: state.accounts) { _, newAccounts in
            let validAliases = Set(newAccounts.map(\.alias))
            if form.bulkAlias.isEmpty || !validAliases.contains(form.bulkAlias) {
                form.bulkAlias = switchMenuAccounts.first?.alias ?? ""
            }
        }
        .onChange(of: form.selectedTab) { _, tab in
            if tab == .settings {
                launchAtLogin.refresh()
                Task { await state.scanSsh() }
            } else if tab == .stats {
                Task { await state.loadLocalStats(force: false) }
            }
        }
    }

    // MARK: - Header & Banner

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "person.2.circle.fill")
                .font(.title3)
                .foregroundStyle(.tint)

            VStack(alignment: .leading, spacing: 1) {
                Text("agy-acct")
                    .font(.headline)
                if let updated = state.lastUpdated {
                    Text("v\(state.appVersion) · \(l10n.subtitleUpdated(updated.formatted(date: .omitted, time: .shortened)))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("v\(state.appVersion) · \(l10n.subtitleDefault)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            if state.updateAvailable, let release = state.latestRelease {
                Button {
                    NSWorkspace.shared.open(release.url)
                } label: {
                    Label(l10n.updateBadge(release.tag), systemImage: "arrow.down.circle.fill")
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                }
                .buttonStyle(.borderless)
                .fixedSize()
                .help(l10n.helpOpenRelease(release.tag))
            }

            Menu {
                Button(l10n.syncAccounts) {
                    Task { await state.syncAll(withScript: false) }
                }
                Button(l10n.syncScriptAndAccounts) {
                    Task { await state.syncAll(withScript: true) }
                }
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(l10n.helpSync)
            .disabled(state.isLoading || state.busyTarget != nil)

            Button {
                Task { await state.refreshAll() }
            } label: {
                if state.isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 16, height: 16)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .buttonStyle(.borderless)
            .help(l10n.helpRefreshHosts)
            .disabled(state.isLoading)

            Button {
                onQuit()
            } label: {
                Image(systemName: "power")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help(l10n.helpQuit)
        }
    }

    private func bannerView(text: String, isError: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? .orange : .green)
                .font(.caption)
            Text(text)
                .font(.caption)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                state.clearBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill((isError ? Color.orange : Color.green).opacity(0.12))
        )
    }

    // MARK: - Hosts Tab

    private var hostsTab: some View {
        let menuAccounts = switchMenuAccounts
        let localCliVersion = state.hostStatuses.first(where: { $0.sshTarget == nil })?.cliVersion ?? state.appVersion

        return VStack(spacing: 10) {
            if !state.accounts.isEmpty {
                HStack(spacing: 8) {
                    Text(l10n.switchAll)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize()

                    Picker("", selection: $form.bulkAlias) {
                        ForEach(menuAccounts) { acct in
                            Text(acct.alias).tag(acct.alias)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity)

                    Button(l10n.apply) {
                        let target = form.bulkAlias.isEmpty ? (menuAccounts.first?.alias ?? "") : form.bulkAlias
                        guard !target.isEmpty else { return }
                        Task { await state.switchAllHosts(to: target) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(state.busyTarget != nil || state.accounts.isEmpty)
                }
                .padding(8)
                .background(cardBackground)
            }

            if state.hostStatuses.isEmpty && !state.isLoading {
                Spacer()
                ContentUnavailableView(
                    l10n.noHostDataTitle,
                    systemImage: "desktopcomputer",
                    description: Text(l10n.noHostDataDesc)
                )
                Spacer()
            } else {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(state.hostStatuses) { host in
                                hostCard(
                                    host,
                                    menuAccounts: menuAccounts,
                                    localCliVersion: localCliVersion,
                                    now: context.date
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    private func displayedHostIdentity(_ email: String?, fallbackAlias: String?) -> String {
        guard let email = email?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty else {
            return l10n.signedOut
        }
        if state.privacyMode {
            if let alias = fallbackAlias, !alias.isEmpty {
                return alias
            }
            if let matched = state.aliasForEmail(email) {
                return matched
            }
            return l10n.signedInHidden
        }
        return email
    }

    @ViewBuilder
    private func remoteCliVersionBadge(for host: HostStatus, localCliVersion: String) -> some View {
        if host.sshTarget != nil {
            if host.reachable {
                if let remoteVer = host.cliVersion, !remoteVer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if UpdateChecker.isNewer(localCliVersion, than: remoteVer) {
                        Text(l10n.hostCliNeedsSync(remoteVer))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.orange.opacity(0.15)))
                            .fixedSize()
                            .help(l10n.helpRemoteCliNeedsSync(localCliVersion))
                    } else {
                        Text("v\(remoteVer)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                } else {
                    Text(l10n.hostCliOldNeedsSync)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.orange.opacity(0.15)))
                        .fixedSize()
                        .help(l10n.helpRemoteCliNeedsSync(localCliVersion))
                }
            } else if host.stalePreserved,
                      let cachedVer = host.cliVersion,
                      !cachedVer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                Text("v\(cachedVer)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    func hostCard(
        _ host: HostStatus,
        menuAccounts: [AccountItem],
        localCliVersion: String,
        now: Date
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor(for: host))
                    .frame(width: 8, height: 8)

                Text(host.host)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(host.sshTarget == nil ? l10n.badgeThisMac : "SSH")
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.secondary.opacity(0.16)))
                    .fixedSize()

                if host.stalePreserved {
                    Text(l10n.badgeCached)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.orange.opacity(0.15)))
                        .fixedSize()
                }

                remoteCliVersionBadge(for: host, localCliVersion: localCliVersion)

                Spacer(minLength: 4)

                if state.busyTarget == host.host || state.busyTarget == "ALL" {
                    ProgressView().controlSize(.small)
                } else if !state.accounts.isEmpty {
                    Menu {
                        ForEach(menuAccounts) { acct in
                            Button {
                                Task { await state.switchHost(host.host, to: acct.alias) }
                            } label: {
                                let labelText = switchMenuLabel(
                                    for: acct,
                                    quota: state.quotaByAlias[acct.alias],
                                    now: now,
                                    privacyMode: state.privacyMode,
                                    language: state.language
                                )
                                if host.activeEmail?.lowercased() == acct.email.lowercased() && host.rtHash == acct.rtHash {
                                    Label(labelText, systemImage: "checkmark")
                                } else {
                                    Text(labelText)
                                }
                            }
                        }
                    } label: {
                        Text(l10n.switchButton)
                            .font(.caption)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(state.busyTarget != nil)
                }
            }

            // Credential row (what is written on disk / Keychain)
            HStack(spacing: 6) {
                Text(displayedHostIdentity(host.activeEmail, fallbackAlias: host.savedAlias))
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(host.rtHash)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            // Honest separate live client status pills (Hub Verified vs Unconfirmed, Busy guard)
            if host.hasRunningLocalClient || host.clientBusy || host.identityConfirmed {
                hostStatusPillsRow(host)
            }

            if host.hasLiveIdentityMismatch, let liveEmail = host.effectiveLiveEmail {
                let shownLive = displayedHostIdentity(liveEmail, fallbackAlias: state.aliasForEmail(liveEmail))
                Text(l10n.liveClientMismatch(shownLive))
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            if let runtimeLine = hostRuntimeSummary(host), !runtimeLine.isEmpty {
                Text(runtimeLine)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            ForEach(host.warnings, id: \.self) { warn in
                Text(l10n.warningPrefix(warn))
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ForEach(host.notes, id: \.self) { note in
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if host.sshTarget == nil && host.canUpdateSaved {
                Button(host.savedAlias.map { l10n.updateSavedToken($0) } ?? l10n.saveCurrentAccount) {
                    Task { await state.captureLocalToken(alias: host.savedAlias) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .disabled(state.busyTarget != nil)
            }

            if host.needsLocalAppReopen {
                VStack(alignment: .leading, spacing: 4) {
                    if host.clientBusy {
                        HStack(spacing: 6) {
                            Button(l10n.reopenApp) {}
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(true)
                            Text(l10n.busyReopenNotice(host.activeTrajectories))
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else if state.isInsideAgentSession {
                        Text(l10n.agentSessionNotice)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let savedAlias = host.savedAlias, !savedAlias.isEmpty {
                        Button(l10n.reopenApp) {
                            Task { await state.reopenLocalAntigravityApp(forAccount: savedAlias) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(state.busyTarget != nil)
                    } else {
                        HStack(spacing: 6) {
                            Button(l10n.reopenApp) {}
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(true)
                            Text(l10n.saveBeforeReopenNotice)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(cardBackground)
    }

    func hostStatusPillsRow(_ host: HostStatus) -> some View {
        HStack(spacing: 5) {
            if host.activeEmail != nil {
                statusPill(
                    text: l10n.credentialWritten,
                    icon: "key.fill",
                    color: .secondary
                )
            }

            if host.identityConfirmed {
                let tierSuffix = host.conciseHubTierLabel.map { " · \($0)" } ?? ""
                statusPill(
                    text: "\(l10n.badgeHubVerified)\(tierSuffix)",
                    icon: "checkmark.shield.fill",
                    color: .green
                )
            } else if host.hasRunningLocalClient {
                statusPill(
                    text: l10n.badgeUnconfirmed,
                    icon: "questionmark.circle.fill",
                    color: .orange
                )
            }

            if host.clientBusy {
                statusPill(
                    text: l10n.badgeBusy(host.activeTrajectories),
                    icon: "bolt.circle.fill",
                    color: .red
                )
            }
            Spacer(minLength: 0)
        }
    }

    private func hostRuntimeSummary(_ host: HostStatus) -> String? {
        if state.privacyMode {
            var parts: [String] = []
            if !host.app2Pids.isEmpty {
                parts.append("App (\(host.app2Pids.count))")
            }
            if !host.idePids.isEmpty {
                let ver = host.ideVersion.map { " v\($0)" } ?? ""
                parts.append("IDE\(ver) (\(host.idePids.count))")
            }
            if !host.hubPids.isEmpty {
                parts.append("Hub (\(host.hubPids.count))")
            }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
        if !host.app2Runtime.isEmpty {
            return host.app2Runtime
        }
        var parts: [String] = []
        if !host.idePids.isEmpty {
            let ver = host.ideVersion.map { " v\($0)" } ?? ""
            parts.append("IDE\(ver) PIDs=\(host.idePids)")
        }
        if !host.hubPids.isEmpty {
            parts.append("Hub PIDs=\(host.hubPids)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func statusPill(text: String, icon: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 9))
            Text(text)
                .font(.caption2.weight(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(color.opacity(0.14)))
        .fixedSize()
    }

    private func statusColor(for host: HostStatus) -> Color {
        if !host.reachable || !host.warnings.isEmpty {
            return host.stalePreserved ? .orange : .red
        }
        if host.clientBusy || host.hasLiveIdentityMismatch || !host.notes.isEmpty {
            return .yellow
        }
        return .green
    }

    // MARK: - Accounts Tab

    private var sortedAccounts: [AccountItem] {
        state.sortedAccounts(readyOnly: form.readyOnlyFilter, searchQuery: form.searchQuery)
    }

    private var switchMenuAccounts: [AccountItem] {
        state.sortedAccounts(readyOnly: false)
    }

    private func quotaColor(for fraction: Double) -> Color {
        if fraction > 0.5 { return .green }
        if fraction >= 0.2 { return .orange }
        return .red
    }

    private func tierBadgeColors(_ tier: AccountTier) -> (fg: Color, bg: Color) {
        switch tier {
        case .ultra:
            return (.white, Color.purple.opacity(0.82))
        case .pro:
            return (.white, Color.blue.opacity(0.80))
        case .free:
            return (.secondary, Color.secondary.opacity(0.18))
        case .unknown:
            return (.secondary, Color.clear)
        }
    }

    private var accountsTab: some View {
        let displayedAccounts = sortedAccounts
        return VStack(spacing: 8) {
            DisclosureGroup(isExpanded: $form.showAddAccount) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(l10n.addAccountDesc)
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        TextField(l10n.aliasPlaceholder, text: $form.newAlias)
                            .textFieldStyle(.roundedBorder)
                        Button(l10n.signIn) {
                            let alias = form.newAlias
                            Task { await state.startAddAccount(alias: alias, restorePrev: form.restorePrevOnAdd) }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(form.newAlias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    Toggle(l10n.restorePrevToggle, isOn: $form.restorePrevOnAdd)
                        .font(.caption)
                        .toggleStyle(.checkbox)
                }
                .padding(.top, 4)
            } label: {
                Text(l10n.addAccountTitle)
                    .font(.subheadline.weight(.semibold))
            }
            .padding(9)
            .background(cardBackground)

            TimelineView(.periodic(from: .now, by: 60)) { context in
                VStack(spacing: 8) {
                    if !state.accounts.isEmpty {
                        let summary = state.accountGroupSummary
                        // Row 1: Compact Group Summary Bar + Quota Freshness (minute-level via 60s TimelineView)
                        HStack(spacing: 6) {
                            Text(l10n.groupSummaryLine(summary))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.88)
                            Spacer(minLength: 4)
                            if let qUpdated = state.quotaUpdated {
                                Text(formatRelativeMinutes(since: qUpdated, now: context.date, language: state.language))
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                    .fixedSize()
                            } else {
                                Text(l10n.notFetched)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(0.04))
                        )

                        // Row 2: Live Search + Compact W / 5h / All Window Focus
                        HStack(spacing: 6) {
                            HStack(spacing: 5) {
                                Image(systemName: "magnifyingglass")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                TextField(l10n.searchPlaceholder, text: $form.searchQuery)
                                    .textFieldStyle(.plain)
                                    .font(.caption)
                                if !form.searchQuery.isEmpty {
                                    Button {
                                        form.searchQuery = ""
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.primary.opacity(0.05))
                            )

                            HStack(spacing: 2) {
                                ForEach(QuotaWindowFocus.allCases) { focus in
                                    Button {
                                        state.quotaWindowFocus = focus
                                    } label: {
                                        Text(focus.shortLabel)
                                            .font(.caption2.weight(state.quotaWindowFocus == focus ? .semibold : .regular))
                                            .lineLimit(1)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 3)
                                            .background(
                                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                    .fill(state.quotaWindowFocus == focus ? Color.accentColor.opacity(0.85) : Color.clear)
                                            )
                                            .foregroundStyle(state.quotaWindowFocus == focus ? Color.white : .secondary)
                                    }
                                    .buttonStyle(.borderless)
                                    .fixedSize()
                                }
                            }
                            .padding(2)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.primary.opacity(0.05))
                            )
                            .fixedSize()
                        }

                        // Row 3: Clean single-line Toolbar (Pro First · Ready (N) · Sort Menu · Refresh)
                        accountsToolbarRow(readyCount: summary.readyCount)
                    }

                    if state.accounts.isEmpty {
                        Spacer()
                        ContentUnavailableView(
                            l10n.noSavedAccountsTitle,
                            systemImage: "person.crop.circle.badge.plus",
                            description: Text(l10n.noSavedAccountsDesc)
                        )
                        Spacer()
                    } else if displayedAccounts.isEmpty {
                        Spacer()
                        ContentUnavailableView(
                            l10n.noMatchingAccountsTitle,
                            systemImage: "magnifyingglass",
                            description: Text(l10n.noMatchingAccountsDesc)
                        )
                        Spacer()
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 6) {
                                ForEach(displayedAccounts) { acct in
                                    accountCard(acct, now: context.date)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    func accountsToolbarRow(readyCount: Int) -> some View {
        HStack(spacing: 6) {
            Button {
                state.proFirst.toggle()
            } label: {
                Text(l10n.proFirstPill)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill(state.proFirst ? Color.accentColor.opacity(0.85) : Color.secondary.opacity(0.16))
                    )
                    .foregroundStyle(state.proFirst ? Color.white : .secondary)
            }
            .buttonStyle(.borderless)
            .fixedSize()
            .help(l10n.helpProFirst)

            if readyCount > 0 || form.readyOnlyFilter {
                Button {
                    form.readyOnlyFilter.toggle()
                } label: {
                    Text(l10n.readyPill(readyCount))
                        .font(.caption2.weight(.medium))
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            Capsule().fill(form.readyOnlyFilter ? Color.teal.opacity(0.85) : Color.secondary.opacity(0.16))
                        )
                        .foregroundStyle(form.readyOnlyFilter ? Color.white : .secondary)
                }
                .buttonStyle(.borderless)
                .fixedSize()
                .help(l10n.helpReadyOnly)
            }

            Spacer(minLength: 4)

            Menu {
                ForEach(AccountSortMode.allCases) { mode in
                    Button {
                        state.accountSort = mode
                    } label: {
                        if state.accountSort == mode {
                            Label(l10n.sortModeName(mode), systemImage: "checkmark")
                        } else {
                            Text(l10n.sortModeName(mode))
                        }
                    }
                }
            } label: {
                Label(l10n.sortModeName(state.accountSort), systemImage: "arrow.up.arrow.down")
                    .font(.caption2)
                    .lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Button {
                Task { await state.refreshQuota(force: true) }
            } label: {
                if state.quotaLoading {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 14, height: 14)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                }
            }
            .buttonStyle(.borderless)
            .fixedSize()
            .help(l10n.helpRefreshQuota)
            .disabled(state.quotaLoading)
        }
        .padding(.horizontal, 2)
    }

    private func accountCard(_ acct: AccountItem, now: Date) -> some View {
        let quota = state.quotaByAlias[acct.alias]
        let tier = effectiveTier(account: acct, quota: quota)
        let tierStyle = tierBadgeColors(tier)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(acct.activeExact ? "*" : (acct.active ? "~" : " "))
                    .font(.body.monospaced().bold())
                    .foregroundStyle(acct.activeExact ? .green : .orange)
                    .frame(width: 14)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(acct.alias)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)

                        if let badge = tier.badgeText {
                            Text(badge)
                                .font(.system(size: 9, weight: .semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(tierStyle.bg))
                                .foregroundStyle(tierStyle.fg)
                                .fixedSize()
                        }

                        if acct.disabled {
                            Text(l10n.badgePaused)
                                .font(.system(size: 9, weight: .semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.orange.opacity(0.18)))
                                .foregroundStyle(.orange)
                                .fixedSize()
                        }
                    }

                    Text(state.privacyMode ? acct.updatedDisplay : "\(acct.email) · \(acct.updatedDisplay)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 4)

                Text(acct.rtHash)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .fixedSize()

                if form.confirmDeleteAlias == acct.alias {
                    Button(l10n.confirmDelete) {
                        form.confirmDeleteAlias = nil
                        Task { await state.removeAccount(alias: acct.alias, allHosts: false) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.mini)

                    Button(l10n.cancel) {
                        form.confirmDeleteAlias = nil
                    }
                    .buttonStyle(.borderless)
                    .font(.caption2)
                } else {
                    Menu {
                        Button(l10n.menuEditNote) {
                            form.editingNoteAlias = acct.alias
                            form.editingNoteText = acct.note
                        }

                        Button(acct.disabled ? l10n.menuEnableAccount : l10n.menuPauseAccount) {
                            Task {
                                await state.updateAccountMeta(alias: acct.alias, disabled: !acct.disabled)
                            }
                        }

                        Menu(l10n.menuTier) {
                            tierMenuOption(alias: acct.alias, label: l10n.tierAuto, cliValue: "auto", selected: acct.tierSource != "manual")
                            tierMenuOption(alias: acct.alias, label: "Pro", cliValue: "pro", selected: acct.tierSource == "manual" && acct.tier == .pro)
                            tierMenuOption(alias: acct.alias, label: "Ultra", cliValue: "ultra", selected: acct.tierSource == "manual" && acct.tier == .ultra)
                            tierMenuOption(alias: acct.alias, label: "Free", cliValue: "free", selected: acct.tierSource == "manual" && acct.tier == .free)
                        }

                        Divider()

                        Button(role: .destructive) {
                            form.confirmDeleteAlias = acct.alias
                        } label: {
                            Label(l10n.menuRemoveBackup, systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }

            if form.editingNoteAlias == acct.alias {
                HStack(spacing: 6) {
                    TextField(l10n.notePlaceholder, text: $form.editingNoteText)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                    Button(l10n.save) {
                        let newNote = form.editingNoteText.trimmingCharacters(in: .whitespacesAndNewlines)
                        form.editingNoteAlias = nil
                        Task {
                            await state.updateAccountMeta(alias: acct.alias, note: newNote)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    Button(l10n.cancel) {
                        form.editingNoteAlias = nil
                    }
                    .buttonStyle(.borderless)
                    .font(.caption2)
                }
                .padding(.leading, 20)
            } else if !acct.note.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "note.text")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Text(acct.note)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .padding(.leading, 20)
            }

            accountQuotaView(alias: acct.alias, now: now)
                .padding(.leading, 20)
        }
        .padding(8)
        .background(cardBackground)
        .opacity(acct.disabled ? 0.72 : 1.0)
    }

    private func tierMenuOption(alias: String, label: String, cliValue: String, selected: Bool) -> some View {
        Button {
            Task { await state.updateAccountMeta(alias: alias, tier: cliValue) }
        } label: {
            if selected {
                Label(label, systemImage: "checkmark")
            } else {
                Text(label)
            }
        }
    }

    @ViewBuilder
    private func accountQuotaView(alias: String, now: Date) -> some View {
        if let quota = state.quotaByAlias[alias] {
            if quota.ok || quota.stale {
                let hasVisibleBuckets = quota.groups.contains { group in
                    group.sharedBuckets.contains { state.quotaWindowFocus.matches(window: $0.window) }
                        || group.dedicatedBuckets.contains { state.quotaWindowFocus.matches(window: $0.window) }
                }
                VStack(alignment: .leading, spacing: 3) {
                    if !hasVisibleBuckets && state.quotaWindowFocus == .fiveHour {
                        Text(l10n.noFiveHourWindow)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(quota.groups) { group in
                            let filteredShared = group.sharedBuckets.filter { state.quotaWindowFocus.matches(window: $0.window) }
                            let filteredDedicated = group.dedicatedBuckets.filter { state.quotaWindowFocus.matches(window: $0.window) }

                            if !filteredShared.isEmpty {
                                HStack(spacing: 6) {
                                    Text(group.shortName)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 64, alignment: .leading)
                                        .lineLimit(1)

                                    ForEach(filteredShared) { bucket in
                                        bucketBadge(bucket, fetchedAt: quota.fetchedDate, now: now)
                                    }
                                }
                            }

                            if !filteredDedicated.isEmpty {
                                HStack(spacing: 6) {
                                    Text(filteredDedicated.first?.dedicatedLabel ?? "Dedicated")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.tertiary)
                                        .frame(width: 64, alignment: .leading)
                                        .lineLimit(1)

                                    ForEach(filteredDedicated) { bucket in
                                        bucketBadge(bucket, fetchedAt: quota.fetchedDate, now: now)
                                    }
                                }
                            }
                        }
                    }
                    if quota.stale {
                        HStack(spacing: 4) {
                            Text(l10n.badgeCachedSmall)
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.secondary.opacity(0.18)))
                                .foregroundStyle(.secondary)
                            if let err = quota.error {
                                Text(err)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            } else if quota.needsLogin {
                Text(l10n.reloginNeeded(alias))
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let err = quota.error {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(l10n.quotaDash)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        } else {
            Text(l10n.quotaDash)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func bucketBadge(_ bucket: QuotaBucket, fetchedAt: Date?, now: Date) -> some View {
        let trimmedWin = bucket.window.trimmingCharacters(in: .whitespacesAndNewlines)
        let normWin = trimmedWin.lowercased()
        let winLabel = normWin == "weekly" ? "W" : (normWin == "5h" ? "5h" : trimmedWin)
        if bucket.disabled {
            Text("\(winLabel) —")
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
        } else if bucket.isReady(fetchedAt: fetchedAt) {
            HStack(spacing: 3) {
                Text(winLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                ProgressView(value: 1.0)
                    .progressViewStyle(.linear)
                    .tint(.green)
                    .frame(width: 42)
                Text("100%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.green)
                Text(l10n.badgeReady)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.teal.opacity(0.18)))
                    .foregroundStyle(.teal)
            }
        } else if let rf = bucket.remainingFraction, rf.isFinite, let pct = bucket.displayedPercent {
            let clamped = min(max(rf, 0), 1)
            HStack(spacing: 3) {
                Text(winLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                ProgressView(value: clamped)
                    .progressViewStyle(.linear)
                    .tint(quotaColor(for: clamped))
                    .frame(width: 42)
                Text("\(pct)%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(quotaColor(for: clamped))
                if let resetDate = bucket.resetDate {
                    Text("↻\(formatCountdown(to: resetDate, now: now))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Stats Tab

    private var statsTab: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Picker("", selection: Binding(
                    get: { state.statsScope },
                    set: { newScope in
                        Task { await state.loadLocalStats(scope: newScope, force: true) }
                    }
                )) {
                    ForEach(StatsScope.allCases) { s in
                        Text(l10n.statsScopeLabel(s)).tag(s)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 168)

                Picker("", selection: Binding(
                    get: { state.statsWindow },
                    set: { newWindow in
                        Task { await state.loadLocalStats(days: newWindow, force: true) }
                    }
                )) {
                    ForEach(StatsWindow.allCases) { w in
                        Text(l10n.statsWindowLabel(w)).tag(w)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)

                Button {
                    Task { await state.loadLocalStats(force: true) }
                } label: {
                    if state.statsLoading {
                        ProgressView()
                            .controlSize(.small)
                            .frame(width: 14, height: 14)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
                .disabled(state.statsLoading)
            }

            if state.statsLoading && state.statsReport == nil {
                Spacer()
                VStack(spacing: 8) {
                    ProgressView()
                    Text(l10n.statsScanning)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            } else if let err = state.statsError, state.statsReport == nil {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.title2)
                        .foregroundStyle(.orange)
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button(l10n.statsRetry) {
                        Task { await state.loadLocalStats(force: true) }
                    }
                    .controlSize(.small)
                }
                .padding()
                Spacer()
            } else if let report = state.statsReport {
                let reportIsAllHosts = report.scope == StatsScope.allHosts.cliValue
                let reportWindow = StatsWindow(rawValue: report.days) ?? .all
                let showHostBreakdown = reportIsAllHosts
                    && !report.hosts.isEmpty
                    && (report.hosts.count > 1 || report.hosts.contains { $0.status != "ok" })

                if let err = state.statsError {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Text(err)
                            .font(.caption2)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button(l10n.statsRetry) {
                            Task { await state.loadLocalStats(force: true) }
                        }
                        .controlSize(.mini)
                        .disabled(state.statsLoading)
                    }
                    .padding(7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.orange.opacity(0.12))
                    )
                }

                if report.generationsCount == 0 && report.models.isEmpty && !showHostBreakdown {
                    Spacer()
                    ContentUnavailableView(
                        l10n.statsEmptyTitle,
                        systemImage: "chart.bar.xaxis",
                        description: Text(l10n.statsEmptyDesc)
                    )
                    Spacer()
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                                statMetricCard(
                                    title: l10n.statsTotalTokens,
                                    value: formatCompactTokenCount(report.totalTokens),
                                    subtitle: "In \(formatCompactTokenCount(report.totalInputTokens)) · Out \(formatCompactTokenCount(report.totalOutputTokens))\nCache \(formatCompactTokenCount(report.totalCacheReadTokens))"
                                )
                                statMetricCard(
                                    title: l10n.statsCacheHit,
                                    value: report.cacheHitPercent.map { String(format: "%.1f%%", $0) } ?? "–",
                                    subtitle: "Cache \(formatCompactTokenCount(report.totalCacheReadTokens))"
                                )
                                statMetricCard(
                                    title: l10n.statsMedianTtft,
                                    value: report.medianTtftMs.map(formatDurationMs) ?? "–",
                                    subtitle: l10n.statsWindowLabel(reportWindow)
                                )
                                statMetricCard(
                                    title: l10n.statsMedianSpeed,
                                    value: report.medianTokPerSec.map { String(format: "%.1f tok/s", $0) } ?? "–",
                                    subtitle: l10n.statsMetaLine(conversations: report.conversationsScanned, generations: report.generationsCount)
                                )
                            }

                            if showHostBreakdown {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(l10n.statsByHost)
                                        .font(.subheadline.weight(.semibold))

                                    ForEach(report.hosts) { hrow in
                                        HStack(spacing: 6) {
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(hrow.host)
                                                    .font(.caption.weight(.semibold))
                                                    .lineLimit(1)
                                                if !hrow.dedupedAliases.isEmpty {
                                                    Text("= " + hrow.dedupedAliases.joined(separator: ", "))
                                                        .font(.system(size: 9))
                                                        .foregroundStyle(.secondary)
                                                        .lineLimit(1)
                                                }
                                            }
                                            Spacer(minLength: 4)
                                            if hrow.status == "ok" || hrow.status == "cached" {
                                                Text(formatCompactTokenCount(hrow.totalTokens))
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                            }
                                            Text(l10n.statsHostStatusBadge(hrow.status))
                                                .font(.system(size: 9, weight: .medium))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Capsule().fill(statsHostStatusColor(hrow.status).opacity(0.16)))
                                                .foregroundStyle(statsHostStatusColor(hrow.status))
                                        }
                                        .padding(.vertical, 2)
                                        if hrow.id != report.hosts.last?.id {
                                            Divider()
                                        }
                                    }

                                    if report.hosts.contains(where: { $0.status == "needs_script_sync" }) {
                                        Text(l10n.statsNeedsSyncHint)
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .padding(.top, 2)
                                    }
                                }
                                .padding(10)
                                .background(cardBackground)
                            }

                            if !report.models.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(l10n.statsByModel)
                                        .font(.subheadline.weight(.semibold))

                                    ForEach(report.models) { row in
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack {
                                                Text(row.model)
                                                    .font(.caption.weight(.semibold))
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                                Spacer()
                                                Text("\(row.generations)x")
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                            }
                                            HStack(spacing: 8) {
                                                Text("In \(formatCompactTokenCount(row.inputTokens)) · Out \(formatCompactTokenCount(row.outputTokens)) · Cache \(formatCompactTokenCount(row.cacheReadTokens))")
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                                Spacer(minLength: 4)
                                                let ttft = row.medianTtftMs.map(formatDurationMs) ?? "–"
                                                let tps = row.medianTokPerSec.map { String(format: "%.0f t/s", $0) } ?? "–"
                                                Text("\(ttft) · \(tps)")
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                                    .fixedSize()
                                            }
                                        }
                                        .padding(.vertical, 3)
                                        if row.id != report.models.last?.id {
                                            Divider()
                                        }
                                    }
                                }
                                .padding(10)
                                .background(cardBackground)
                            }

                            Text(l10n.statsFooterNote(allHosts: reportIsAllHosts))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 2)
                        }
                    }
                }
            } else {
                Spacer()
                ProgressView()
                Spacer()
            }
        }
    }

    private func statsHostStatusColor(_ status: String) -> Color {
        switch status {
        case "ok": return .green
        case "cached": return .secondary
        case "needs_script_sync": return .orange
        default: return .red
        }
    }

    private func statMetricCard(title: String, value: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(subtitle)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(9)
        .background(cardBackground)
    }

    // MARK: - Settings Tab

    private var settingsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                // General Preferences Card
                VStack(alignment: .leading, spacing: 8) {
                    Text(l10n.settingsGeneral)
                        .font(.subheadline.weight(.semibold))

                    HStack {
                        Text(l10n.settingsLaunchAtLogin)
                            .font(.caption)
                        Spacer()
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { launchAtLogin.isEnabled },
                                set: { newVal in
                                    launchAtLogin.setEnabled(newVal, isTraditionalChinese: state.language == .zhHant)
                                }
                            )
                        )
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    }

                    if let msg = launchAtLogin.statusMessage {
                        Text(msg)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack {
                        Text(l10n.settingsLanguage)
                            .font(.caption)
                        Spacer()
                        Picker("", selection: $state.language) {
                            ForEach(AppLanguage.allCases) { lang in
                                Text(lang.displayName).tag(lang)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 170)
                    }

                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n.settingsPrivacyMode)
                                .font(.caption)
                            Text(l10n.settingsPrivacyModeHint)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Toggle("", isOn: $state.privacyMode)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(cardBackground)

                // Non-Secret Config Backup Card
                VStack(alignment: .leading, spacing: 6) {
                    Text(l10n.settingsConfigBackup)
                        .font(.subheadline.weight(.semibold))
                    Text(l10n.settingsConfigBackupHint)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button(l10n.exportConfigButton) {
                            presentExportPanel()
                        }
                        .controlSize(.small)

                        Button(l10n.importConfigButton) {
                            presentImportPanel()
                        }
                        .controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(cardBackground)

                // Configured Hosts Card
                VStack(alignment: .leading, spacing: 6) {
                    Text(l10n.configuredHosts)
                        .font(.subheadline.weight(.semibold))
                    ForEach(state.configuredHosts) { h in
                        HStack {
                            Text(h.host)
                                .font(.callout.weight(.medium))
                            Text(h.isSelf ? l10n.thisMachineTag : "ssh: \(h.sshTarget ?? h.host)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if !h.isSelf {
                                Button {
                                    Task { await state.removeHost(name: h.host) }
                                } label: {
                                    Image(systemName: "minus.circle")
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
                .padding(10)
                .background(cardBackground)

                // Add Host Card
                VStack(alignment: .leading, spacing: 6) {
                    Text(l10n.addHostTitle)
                        .font(.subheadline.weight(.semibold))
                    HStack(spacing: 6) {
                        TextField(l10n.hostNamePlaceholder, text: $form.newHostName)
                            .textFieldStyle(.roundedBorder)
                        TextField(l10n.sshTargetPlaceholder, text: $form.newHostSshTarget)
                            .textFieldStyle(.roundedBorder)
                        Button(l10n.addButton) {
                            let n = form.newHostName
                            let s = form.newHostSshTarget
                            form.newHostName = ""
                            form.newHostSshTarget = ""
                            Task { await state.addHost(name: n, sshTarget: s.isEmpty ? nil : s) }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(form.newHostName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(10)
                .background(cardBackground)

                // Discovered SSH Hosts Card
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(l10n.discoveredSshTitle)
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Button(l10n.scanButton) {
                            Task { await state.scanSsh() }
                        }
                        .controlSize(.mini)
                    }

                    if state.sshCandidates.isEmpty {
                        Text(l10n.noSshEntries)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(state.sshCandidates) { cand in
                            HStack {
                                Text(cand.host)
                                    .font(.caption)
                                Spacer()
                                if cand.configured {
                                    Text(l10n.configuredLabel)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Button(l10n.addPlusButton) {
                                        Task { await state.addHost(name: cand.host, sshTarget: nil) }
                                    }
                                    .controlSize(.mini)
                                }
                            }
                        }
                    }
                }
                .padding(10)
                .background(cardBackground)

                // About & Privacy Disclosure Card
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(l10n.aboutTitle)
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("v\(state.appVersion)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        Button(l10n.checkUpdatesButton) {
                            Task { await state.checkForUpdates(manual: true) }
                        }
                        .controlSize(.small)

                        Button(l10n.openReleasesButton) {
                            NSWorkspace.shared.open(UpdateChecker.releasesPageURL)
                        }
                        .controlSize(.small)
                    }
                    Text(l10n.privacyDisclosure)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .background(cardBackground)

                VStack(alignment: .leading, spacing: 2) {
                    Text("CLI: \(state.cliPath ?? "not found")")
                    Text("Config: \(state.configPath.isEmpty ? "~/.config/agy-acct/config.json" : state.configPath)")
                }
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            }
        }
    }

    private func presentExportPanel() {
        onModalWillBegin()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "agy-acct-config.json"
        panel.canCreateDirectories = true
        let response = panel.runModal()
        onModalDidEnd()
        if response == .OK, let url = panel.url {
            Task { await state.exportConfig(to: url.path) }
        }
    }

    private func presentImportPanel() {
        onModalWillBegin()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        let response = panel.runModal()
        onModalDidEnd()
        if response == .OK, let url = panel.url {
            Task { await state.importConfig(from: url.path) }
        }
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.primary.opacity(0.05))
    }
}
