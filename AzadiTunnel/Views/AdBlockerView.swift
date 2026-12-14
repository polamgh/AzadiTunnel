import SwiftUI

/// Dedicated settings page for DNS-level Ad & Tracker Blocking inside the Packet Tunnel.
struct AdBlockerView: View {
    @ObservedObject private var lang = AppLanguageController.shared
    @ObservedObject private var vpn = VPNController.shared

    @State private var settings = SharedSettingsStore.shared.appSettings
    @State private var allowlistText = SharedSettingsStore.shared.appSettings.adBlockerAllowlist
    @State private var customBlockText = SharedSettingsStore.shared.appSettings.adBlockerCustomBlocklist

    @State private var ruleCount = SharedSettingsStore.shared.effectiveAdBlockerListCount
    @State private var usingBundledList = SharedSettingsStore.shared.adBlockerListIsBundledFallback
    @State private var listUpdatedAt = SharedSettingsStore.shared.adBlockerListUpdatedAt
    @State private var blockedSession = SharedSettingsStore.shared.adBlockerBlockedSession
    @State private var blockedTotal = SharedSettingsStore.shared.adBlockerBlockedTotal

    @State private var isUpdating = false
    @State private var showToast = false
    @State private var toastMessage = ""
    @State private var toastTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            Form {
                toggleSection
                statsSection
                allowlistSection
                customBlockSection
                applySection
                noteSection
            }
            .navigationTitle(L10n.t(.adBlockerNavTitle))
            .navigationBarTitleDisplayMode(.inline)
            .id(lang.revision)
            .accessibilityIdentifier("adBlockerScreen")
            .onAppear {
                refresh()
                if settings.adBlockerEnabled && usingBundledList {
                    Task { await updateList(force: false, silent: true) }
                }
            }

            if showToast {
                VStack {
                    Spacer()
                    AppToastBanner(message: toastMessage)
                        .padding(.bottom, 28)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                .allowsHitTesting(false)
            }
        }
        .animation(.spring(duration: 0.3), value: showToast)
    }

    // MARK: - Sections

    private var toggleSection: some View {
        Section {
            Toggle(L10n.t(.adBlockerEnableTitle), isOn: Binding(
                get: { settings.adBlockerEnabled },
                set: { newValue in
                    settings.adBlockerEnabled = newValue
                    persist("ad_blocker_enabled")
                    SharedLogger.shared.log(newValue ? .adBlockerEnabled : .adBlockerDisabled)
                    Task {
                        await reloadExtension()
                        if newValue {
                            await updateList(force: false, silent: true)
                        }
                    }
                }
            ))
            .accessibilityIdentifier("adBlockerToggle")

            Text(L10n.t(.adBlockerEnableDescription))
                .font(.footnote)
                .foregroundStyle(.secondary)

            if settings.adBlockerEnabled {
                Toggle(L10n.t(.adBlockerTrackersTitle), isOn: Binding(
                    get: { settings.adBlockerBlockTrackers },
                    set: { newValue in
                        settings.adBlockerBlockTrackers = newValue
                        persist("ad_blocker_trackers")
                        Task { await reloadExtension() }
                    }
                ))
                .accessibilityIdentifier("adBlockerTrackersToggle")

                Text(L10n.t(.adBlockerTrackersDescription))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var statsSection: some View {
        Section(L10n.t(.adBlockerStatusSection)) {
            HStack {
                Text(L10n.t(.adBlockerBlockedSession))
                Spacer()
                Text(formattedNumber(blockedSession))
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(settings.adBlockerEnabled ? AppTheme.iranGreen : .secondary)
                    .accessibilityIdentifier("adBlockerBlockedSession")
            }
            .accessibilityElement(children: .combine)

            HStack {
                Text(L10n.t(.adBlockerBlockedTotal))
                Spacer()
                Text(formattedNumber(blockedTotal))
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("adBlockerBlockedTotal")
            }
            .accessibilityElement(children: .combine)

            HStack {
                Text(L10n.t(.adBlockerRuleCount))
                Spacer()
                Text(formattedNumber(ruleCount))
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("adBlockerRuleCount")
            }
            .accessibilityElement(children: .combine)

            HStack {
                Text(L10n.t(.adBlockerListUpdated))
                Spacer()
                Text(updatedText)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)

            if usingBundledList {
                Text(L10n.t(.adBlockerListSourceBundled))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Button {
                Task { await updateList(force: true, silent: false) }
            } label: {
                HStack {
                    Text(isUpdating ? L10n.t(.adBlockerUpdating) : L10n.t(.adBlockerUpdateListNow))
                    if isUpdating {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(isUpdating)
            .accessibilityIdentifier("adBlockerUpdateListButton")

            if blockedTotal > 0 {
                Button(role: .destructive) {
                    SharedSettingsStore.shared.resetAdBlockerTotalBlockedCount()
                    refresh()
                    presentToast(L10n.t(.adBlockerCounterResetToast))
                } label: {
                    Text(L10n.t(.adBlockerResetCounter))
                }
                .accessibilityIdentifier("adBlockerResetCounterButton")
            }
        }
    }

    private var allowlistSection: some View {
        Section(L10n.t(.adBlockerAllowlistSection)) {
            TextEditor(text: $allowlistText)
                .frame(minHeight: 80)
                .font(.callout.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("adBlockerAllowlistEditor")
            Text(L10n.t(.adBlockerAllowlistHint))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var customBlockSection: some View {
        Section(L10n.t(.adBlockerCustomBlockSection)) {
            TextEditor(text: $customBlockText)
                .frame(minHeight: 80)
                .font(.callout.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("adBlockerCustomBlockEditor")
            Text(L10n.t(.adBlockerCustomBlockHint))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var applySection: some View {
        Section {
            Button {
                saveCustomLists()
            } label: {
                HStack {
                    Spacer()
                    Text(L10n.t(.adBlockerSaveApply))
                        .fontWeight(.semibold)
                    Spacer()
                }
            }
            .accessibilityIdentifier("adBlockerSaveApplyButton")
        }
    }

    private var noteSection: some View {
        Section {
            Text(L10n.t(.adBlockerLiveApplyNote))
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(L10n.t(.adBlockerLimitationNote))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Helpers

    private var updatedText: String {
        guard let date = listUpdatedAt else { return L10n.t(.bypassNever) }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = lang.locale
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    private func formattedNumber(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.locale = lang.locale
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    private func refresh() {
        let store = SharedSettingsStore.shared
        settings = store.appSettings
        allowlistText = settings.adBlockerAllowlist
        customBlockText = settings.adBlockerCustomBlocklist
        ruleCount = store.effectiveAdBlockerListCount
        usingBundledList = store.adBlockerListIsBundledFallback
        listUpdatedAt = store.adBlockerListUpdatedAt
        blockedSession = store.adBlockerBlockedSession
        blockedTotal = store.adBlockerBlockedTotal
    }

    private func persist(_ key: String) {
        SharedSettingsStore.shared.updateAppSettings(settings, logKey: key)
        SharedSettingsStore.shared.bumpAdBlockerRevision()
    }

    private func saveCustomLists() {
        settings.adBlockerAllowlist = allowlistText
        settings.adBlockerCustomBlocklist = customBlockText
        persist("ad_blocker_lists")
        presentToast(L10n.t(.adBlockerSavedToast))
        Task { await reloadExtension() }
    }

    private func updateList(force: Bool, silent: Bool) async {
        guard !isUpdating else { return }
        isUpdating = true
        let result = await AdBlockerListService.refresh(force: force)
        isUpdating = false
        refresh()
        guard !silent else { return }
        switch result {
        case .updated, .skippedFresh:
            presentToast(L10n.t(.adBlockerListUpdatedToast))
        case .usedCache, .usedBundled:
            presentToast(L10n.t(.adBlockerListFailedToast))
        }
    }

    private func reloadExtension() async {
        guard vpn.status == .connected || vpn.status == .connecting else { return }
        _ = await vpn.sendProviderMessage("ad-blocker:reload")
        refresh()
    }

    private func presentToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        showToast = true
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            showToast = false
        }
    }
}
