import AgyAcctCore
import AppKit
import SwiftUI

enum MainTab: String, CaseIterable, Identifiable {
    case hosts = "Hosts"
    case accounts = "Accounts"
    case settings = "Settings"

    var id: String { rawValue }
}

enum AccountSortMode: String, CaseIterable, Identifiable {
    case name = "Name"
    case geminiReady = "Gemini Ready"
    case gemini = "Most Gemini left"
    case claude = "Most Claude left"

    var id: String { rawValue }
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
    var selectedTab: MainTab = .hosts
    var bulkAlias: String = ""
    var newAlias: String = ""
    var restorePrevOnAdd: Bool = true
    var confirmDeleteAlias: String? = nil
    var newHostName: String = ""
    var newHostSshTarget: String = ""
    var accountSort: AccountSortMode = .name
    var showAddAccount: Bool = false
    var readyOnlyFilter: Bool = false
}

struct PopoverRootView: View {
    @Bindable var state: AppState
    @Bindable var form: PopoverFormModel
    let onClose: () -> Void
    let onQuit: () -> Void

    var body: some View {
        ZStack {
            VisualEffectBackground(material: .popover, blendingMode: .behindWindow)

            VStack(spacing: 10) {
                headerBar
                if let banner = state.bannerMessage {
                    bannerView(text: banner, isError: state.bannerIsError)
                }

                Picker("", selection: $form.selectedTab) {
                    ForEach(MainTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)

                Group {
                    switch form.selectedTab {
                    case .hosts:
                        hostsTab
                    case .accounts:
                        accountsTab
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
        .onChange(of: state.accounts) { _, newValue in
            if form.bulkAlias.isEmpty, let first = newValue.first {
                form.bulkAlias = first.alias
            }
        }
        .onChange(of: form.selectedTab) { _, tab in
            if tab == .settings {
                Task { await state.scanSsh() }
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "person.2.circle.fill")
                .font(.title3)
                .foregroundStyle(.tint)

            VStack(alignment: .leading, spacing: 1) {
                Text("agy-acct")
                    .font(.headline)
                if let updated = state.lastUpdated {
                    Text("v\(state.appVersion) · Updated \(updated.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("v\(state.appVersion) · Antigravity Switcher")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if state.updateAvailable, let release = state.latestRelease {
                Button {
                    NSWorkspace.shared.open(release.url)
                } label: {
                    Label("Update \(release.tag)", systemImage: "arrow.down.circle.fill")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                }
                .buttonStyle(.borderless)
                .help("Open GitHub release \(release.tag)")
            }

            Menu {
                Button("Sync Accounts") {
                    Task { await state.syncAll(withScript: false) }
                }
                Button("Sync Script & Accounts") {
                    Task { await state.syncAll(withScript: true) }
                }
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Sync to remote hosts")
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
            .help("Refresh all hosts")
            .disabled(state.isLoading)

            Button {
                onQuit()
            } label: {
                Image(systemName: "power")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Quit AgyAcct")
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
        VStack(spacing: 10) {
            if !state.accounts.isEmpty {
                HStack(spacing: 8) {
                    Text("Switch All")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Picker("", selection: $form.bulkAlias) {
                        ForEach(state.accounts) { acct in
                            Text(acct.alias).tag(acct.alias)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity)

                    Button("Apply") {
                        let target = form.bulkAlias.isEmpty ? (state.accounts.first?.alias ?? "") : form.bulkAlias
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
                    "No Host Data",
                    systemImage: "desktopcomputer",
                    description: Text("Click Refresh or add an account in the Accounts tab.")
                )
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(state.hostStatuses) { host in
                            hostCard(host)
                        }
                    }
                }
            }
        }
    }

    private func hostCard(_ host: HostStatus) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor(for: host))
                    .frame(width: 8, height: 8)

                Text(host.host)
                    .font(.subheadline.weight(.semibold))

                Text(host.sshTarget == nil ? "THIS MAC" : "SSH")
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.secondary.opacity(0.16)))

                if host.stalePreserved {
                    Text("CACHED")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.orange.opacity(0.15)))
                }

                Spacer()

                if state.busyTarget == host.host || state.busyTarget == "ALL" {
                    ProgressView().controlSize(.small)
                } else if !state.accounts.isEmpty {
                    Menu {
                        ForEach(state.accounts) { acct in
                            Button {
                                Task { await state.switchHost(host.host, to: acct.alias) }
                            } label: {
                                let labelText = switchMenuLabel(for: acct)
                                if host.activeEmail?.lowercased() == acct.email.lowercased() && host.rtHash == acct.rtHash {
                                    Label(labelText, systemImage: "checkmark")
                                } else {
                                    Text(labelText)
                                }
                            }
                        }
                    } label: {
                        Text("Switch")
                            .font(.caption)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }

            HStack {
                Text(host.activeEmail ?? "(signed out)")
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(host.rtHash)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            if !host.app2Runtime.isEmpty {
                Text(host.app2Runtime)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            ForEach(host.warnings, id: \.self) { warn in
                Text("Warning: \(warn)")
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
                Button(host.savedAlias.map { "Update Saved Token (\($0))" } ?? "Save Current Account") {
                    Task { await state.captureLocalToken(alias: host.savedAlias) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .disabled(state.busyTarget != nil)
            }

            if host.needsLocalAppReopen {
                HStack {
                    if state.isInsideAgentSession {
                        Text("Agent session active: reopen Antigravity.app manually (Cmd+Q).")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Button("Reopen Antigravity.app") {
                            let targetAcct = host.activeEmail ?? (state.accounts.first?.alias ?? "")
                            guard !targetAcct.isEmpty else { return }
                            Task { await state.reopenLocalAntigravityApp(forAccount: targetAcct) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }
        }
        .padding(10)
        .background(cardBackground)
    }

    private func statusColor(for host: HostStatus) -> Color {
        if !host.reachable || !host.warnings.isEmpty {
            return host.stalePreserved ? .orange : .red
        }
        if !host.notes.isEmpty {
            return .yellow
        }
        return .green
    }

    // MARK: - Accounts Tab

    private var sortedAccounts: [AccountItem] {
        let base: [AccountItem]
        if form.readyOnlyFilter {
            base = state.accounts.filter { state.quotaByAlias[$0.alias]?.isGeminiReady == true }
        } else {
            base = state.accounts
        }

        switch form.accountSort {
        case .name:
            return base
        case .geminiReady:
            return base.sorted { lhs, rhs in
                let lq = state.quotaByAlias[lhs.alias]
                let rq = state.quotaByAlias[rhs.alias]
                let lw = lq?.isGeminiWeeklyReady ?? false
                let rw = rq?.isGeminiWeeklyReady ?? false
                if lw != rw { return lw && !rw }
                let lr = lq?.isGeminiReady ?? false
                let rr = rq?.isGeminiReady ?? false
                if lr != rr { return lr && !rr }
                let lFrac = groupFraction(alias: lhs.alias, keyword: "gemini")
                let rFrac = groupFraction(alias: rhs.alias, keyword: "gemini")
                return compareOptionalDescending(lFrac, rFrac, lhsAlias: lhs.alias, rhsAlias: rhs.alias)
            }
        case .gemini:
            return base.sorted { lhs, rhs in
                let l = groupFraction(alias: lhs.alias, keyword: "gemini")
                let r = groupFraction(alias: rhs.alias, keyword: "gemini")
                return compareOptionalDescending(l, r, lhsAlias: lhs.alias, rhsAlias: rhs.alias)
            }
        case .claude:
            return base.sorted { lhs, rhs in
                let l = groupFraction(alias: lhs.alias, keyword: "claude")
                let r = groupFraction(alias: rhs.alias, keyword: "claude")
                return compareOptionalDescending(l, r, lhsAlias: lhs.alias, rhsAlias: rhs.alias)
            }
        }
    }

    private func groupFraction(alias: String, keyword: String) -> Double? {
        guard let quota = state.quotaByAlias[alias], quota.ok || quota.stale else { return nil }
        return quota.groups.first { $0.name.lowercased().contains(keyword) }?.effectiveFraction
    }

    private func compareOptionalDescending(_ l: Double?, _ r: Double?, lhsAlias: String, rhsAlias: String) -> Bool {
        switch (l, r) {
        case let (lv?, rv?):
            if lv != rv { return lv > rv }
            return lhsAlias.localizedCaseInsensitiveCompare(rhsAlias) == .orderedAscending
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        case (nil, nil):
            return lhsAlias.localizedCaseInsensitiveCompare(rhsAlias) == .orderedAscending
        }
    }

    private func switchMenuLabel(for acct: AccountItem) -> String {
        guard let quota = state.quotaByAlias[acct.alias], quota.ok || quota.stale, !quota.groups.isEmpty else {
            return "\(acct.alias) (\(acct.email))"
        }
        var parts: [String] = []
        for g in quota.groups {
            guard let frac = g.effectiveFraction else { continue }
            let shortKey = g.shortName.hasPrefix("Gemini") ? "G" : (g.shortName.hasPrefix("Claude") ? "C" : String(g.shortName.prefix(1)))
            if g.shortName.hasPrefix("Gemini") && g.isFullyReady {
                parts.append("G 100% (Ready)")
            } else {
                parts.append("\(shortKey) \(Int((frac * 100).rounded()))%")
            }
        }
        if parts.isEmpty {
            return "\(acct.alias) (\(acct.email))"
        }
        return "\(acct.alias) · " + parts.joined(separator: " · ")
    }

    private func quotaColor(for fraction: Double) -> Color {
        if fraction > 0.5 { return .green }
        if fraction >= 0.2 { return .orange }
        return .red
    }

    private var accountsTab: some View {
        VStack(spacing: 10) {
            DisclosureGroup(isExpanded: $form.showAddAccount) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Opens Terminal and runs `agy-acct add` without calling `/logout`.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        TextField("Alias (e.g. work)", text: $form.newAlias)
                            .textFieldStyle(.roundedBorder)
                        Button("Sign In") {
                            let alias = form.newAlias
                            Task { await state.startAddAccount(alias: alias, restorePrev: form.restorePrevOnAdd) }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(form.newAlias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    Toggle("Restore current active account after saving", isOn: $form.restorePrevOnAdd)
                        .font(.caption)
                        .toggleStyle(.checkbox)
                }
                .padding(.top, 4)
            } label: {
                Text("Add Account (Official Browser OAuth)")
                    .font(.subheadline.weight(.semibold))
            }
            .padding(10)
            .background(cardBackground)

            if !state.accounts.isEmpty {
                let geminiReadyCount = state.accounts.filter { state.quotaByAlias[$0.alias]?.isGeminiReady == true }.count
                HStack(spacing: 8) {
                    Text("Quota")
                        .font(.caption.weight(.semibold))
                    if let qUpdated = state.quotaUpdated {
                        Text(qUpdated, style: .relative)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Not fetched")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if geminiReadyCount > 0 || form.readyOnlyFilter {
                        Button {
                            form.readyOnlyFilter.toggle()
                        } label: {
                            Text("Ready (\(geminiReadyCount))")
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule().fill(form.readyOnlyFilter ? Color.teal.opacity(0.26) : Color.secondary.opacity(0.14))
                                )
                                .foregroundStyle(form.readyOnlyFilter ? .teal : .secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("Show only accounts with untouched 100% Gemini quota")
                    }

                    Menu {
                        ForEach(AccountSortMode.allCases) { mode in
                            Button {
                                form.accountSort = mode
                            } label: {
                                if form.accountSort == mode {
                                    Label(mode.rawValue, systemImage: "checkmark")
                                } else {
                                    Text(mode.rawValue)
                                }
                            }
                        }
                    } label: {
                        Label(form.accountSort.rawValue, systemImage: "arrow.up.arrow.down")
                            .font(.caption2)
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
                    .help("Refresh quota for all accounts")
                    .disabled(state.quotaLoading)
                }
                .padding(.horizontal, 4)
            }

            if state.accounts.isEmpty {
                Spacer()
                ContentUnavailableView(
                    "No Saved Accounts",
                    systemImage: "person.crop.circle.badge.plus",
                    description: Text("Add an alias above to sign in via official Google OAuth.")
                )
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(sortedAccounts) { acct in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    Text(acct.activeExact ? "*" : (acct.active ? "~" : " "))
                                        .font(.body.monospaced().bold())
                                        .foregroundStyle(acct.activeExact ? .green : .orange)
                                        .frame(width: 14)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(acct.alias)
                                            .font(.subheadline.weight(.medium))
                                        Text("\(acct.email) · \(acct.updatedDisplay)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }

                                    Spacer()

                                    Text(acct.rtHash)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)

                                    if form.confirmDeleteAlias == acct.alias {
                                        Button("Confirm") {
                                            form.confirmDeleteAlias = nil
                                            Task { await state.removeAccount(alias: acct.alias, allHosts: false) }
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .tint(.red)
                                        .controlSize(.mini)

                                        Button("Cancel") {
                                            form.confirmDeleteAlias = nil
                                        }
                                        .buttonStyle(.borderless)
                                        .font(.caption2)
                                    } else {
                                        Button {
                                            form.confirmDeleteAlias = acct.alias
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.borderless)
                                        .help("Remove saved account backup")
                                    }
                                }

                                TimelineView(.periodic(from: .now, by: 60)) { context in
                                    accountQuotaView(alias: acct.alias, now: context.date)
                                }
                                .padding(.leading, 22)
                            }
                            .padding(8)
                            .background(cardBackground)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func accountQuotaView(alias: String, now: Date) -> some View {
        if let quota = state.quotaByAlias[alias] {
            if quota.ok || quota.stale {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(quota.groups) { group in
                        HStack(spacing: 6) {
                            Text(group.shortName)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 66, alignment: .leading)

                            ForEach(group.buckets) { bucket in
                                bucketBadge(bucket, now: now)
                            }
                        }
                    }
                    if quota.stale {
                        HStack(spacing: 4) {
                            Text("cached")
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
                Text("Re-login needed: run agy-acct add \(alias)")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let err = quota.error {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Quota: –")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        } else {
            Text("Quota: –")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func bucketBadge(_ bucket: QuotaBucket, now: Date) -> some View {
        let winLabel = bucket.window == "weekly" ? "W" : (bucket.window == "5h" ? "5h" : bucket.window)
        if bucket.disabled {
            Text("\(winLabel) —")
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
        } else if bucket.isReady {
            HStack(spacing: 3) {
                Text(winLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                ProgressView(value: 1.0)
                    .progressViewStyle(.linear)
                    .tint(.green)
                    .frame(width: 44)
                Text("100%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.green)
                Text("Ready")
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.teal.opacity(0.18)))
                    .foregroundStyle(.teal)
            }
        } else if let rf = bucket.remainingFraction {
            let clamped = min(max(rf, 0), 1)
            let pct = Int((clamped * 100).rounded())
            HStack(spacing: 3) {
                Text(winLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                ProgressView(value: clamped)
                    .progressViewStyle(.linear)
                    .tint(quotaColor(for: clamped))
                    .frame(width: 44)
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

    // MARK: - Settings Tab

    private var settingsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Configured Hosts")
                        .font(.subheadline.weight(.semibold))
                    ForEach(state.configuredHosts) { h in
                        HStack {
                            Text(h.host)
                                .font(.callout.weight(.medium))
                            Text(h.isSelf ? "(this machine)" : "ssh: \(h.sshTarget ?? h.host)")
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

                VStack(alignment: .leading, spacing: 6) {
                    Text("Add Host")
                        .font(.subheadline.weight(.semibold))
                    HStack(spacing: 6) {
                        TextField("Host name", text: $form.newHostName)
                            .textFieldStyle(.roundedBorder)
                        TextField("SSH target (opt.)", text: $form.newHostSshTarget)
                            .textFieldStyle(.roundedBorder)
                        Button("Add") {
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

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Discovered in ~/.ssh/config")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Button("Scan") {
                            Task { await state.scanSsh() }
                        }
                        .controlSize(.mini)
                    }

                    if state.sshCandidates.isEmpty {
                        Text("No concrete Host entries found.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(state.sshCandidates) { cand in
                            HStack {
                                Text(cand.host)
                                    .font(.caption)
                                Spacer()
                                if cand.configured {
                                    Text("Configured")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Button("+ Add") {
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

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("About")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("v\(state.appVersion)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        Button("Check for Updates") {
                            Task { await state.checkForUpdates(manual: true) }
                        }
                        .controlSize(.small)

                        Button("Open Releases") {
                            NSWorkspace.shared.open(UpdateChecker.releasesPageURL)
                        }
                        .controlSize(.small)
                    }
                    Text("Quota uses the official `agy usage` command per saved account in an isolated temp HOME; no tokens leave this Mac except to Google via agy.")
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

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.primary.opacity(0.05))
    }
}
