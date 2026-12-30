//
//  LCSpringBoardSettingsPage.swift
//  LiveContainerSwiftUI
//
//  Bespoke iOS 18 Liquid Glass Settings page reached by swiping left from the
//  Home Screen (page = -1). Preserves every core LiveContainer setting in
//  translucent frosted-glass cards while Interface Settings lives inside Home
//  Screen Edit Mode ("Customize").
//

import Foundation
import Security
import SwiftUI
import UserNotifications

struct LCSpringBoardSettingsPage: View {
    enum SettingsSubpage: Identifiable {
        case jitlessDiagnose
        case multiLC
        case multitask
        case storage
        case dataManagement
        case screenTime

        var id: String {
            switch self {
            case .jitlessDiagnose: return "jitlessDiagnose"
            case .multiLC: return "multiLC"
            case .multitask: return "multitask"
            case .storage: return "storage"
            case .dataManagement: return "dataManagement"
            case .screenTime: return "screenTime"
            }
        }
    }

    let isDark: Bool
    let accentColor: Color
    let onReturnHome: () -> Void

    @EnvironmentObject private var sharedModel: SharedModel
    @ObservedObject private var usageTracker = LCAppUsageTracker.shared

    @State private var activeSubpage: SettingsSubpage?
    @State private var searchQuery = ""
    @State private var errorShow = false
    @State private var errorInfo = ""
    @State private var successShow = false
    @State private var successInfo = ""
    @State private var certificateDataFound = false
    @State private var store: Store = .Unknown

    @StateObject private var certificateImportAlert = YesNoHelper()
    @StateObject private var certificateImportFromBuiltInSideStoreAlert = YesNoHelper()
    @StateObject private var certificateRemoveAlert = YesNoHelper()
    @StateObject private var certificateImportFileAlert = AlertHelper<URL>()
    @StateObject private var certificateImportPasswordAlert = InputHelper()

    @AppStorage("LCFrameShortcutIcons") private var frameShortIcon = false
    @AppStorage("LCSwitchAppWithoutAsking") private var silentSwitchApp = false
    @AppStorage("LCOpenWebPageWithoutAsking") private var silentOpenWebPage = false
    @AppStorage("LCDontSignApp", store: LCUtils.appGroupUserDefault) private var dontSignApp = false
    @AppStorage("LCStrictHiding", store: LCUtils.appGroupUserDefault) private var strictHiding = false
    @AppStorage("dynamicColors", store: LCUtils.appGroupUserDefault) private var dynamicColors = true

    @AppStorage("LCSideJITServerAddress", store: LCUtils.appGroupUserDefault) private var sideJITServerAddress: String = ""
    @AppStorage("LCDeviceUDID", store: LCUtils.appGroupUserDefault) private var deviceUDID: String = ""
    @AppStorage("LCJITEnablerType", store: LCUtils.appGroupUserDefault) private var jitEnabler: JITEnablerType = .SideJITServer

    @AppStorage("LCLoadTweaksToSelf") private var injectToLCItelf = false
    @AppStorage("LCIgnoreJITOnLaunch") private var ignoreJITOnLaunch = false
    @AppStorage("LCSelected32BitEmulator", store: LCUtils.appGroupUserDefault) private var selected32BitEmulator: String = ""
    @AppStorage("LCKeepSelectedWhenQuit") private var keepSelectedWhenQuit = false
    @AppStorage("LCWaitForDebugger") private var waitForDebugger = false
    @AppStorage("LCSharePrivateDataWithLiveProcess") private var sharePrivateDataWithLiveProcess = false
    @AppStorage("BKNoWatchdogs") private var disableLiveProcessWatchdog = false

    private let storeName = LCUtils.getStoreName()

    init(isDark: Bool, accentColor: Color, onReturnHome: @escaping () -> Void) {
        self.isDark = isDark
        self.accentColor = accentColor
        self.onReturnHome = onReturnHome
        _certificateDataFound = State(initialValue: LCSharedUtils.certificatePassword() != nil)
        _store = State(initialValue: LCUtils.store())
    }

    private var primaryText: Color { .white }
    private var secondaryText: Color { Color.white.opacity(0.68) }

    private func matchesSearch(_ keywords: String) -> Bool {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        return keywords.localizedCaseInsensitiveContains(q)
    }

    var body: some View {
        ZStack {
            // Subtle frosted veil over wallpaper so every Liquid Glass card stays crisp
            Rectangle()
                .fill(.ultraThinMaterial)
                .opacity(0.32)
                .overlay(Color.black.opacity(isDark ? 0.28 : 0.18))
                .ignoresSafeArea()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 16) {
                    headerSection
                    settingsSearchBar

                    if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        statusOverviewGrid
                    }

                    if matchesSearch("screen time usage streak playtime thoi gian su dung chuoi") {
                        screenTimeQuickCard
                    }

                    if sharedModel.multiLCStatus != 2 && matchesSearch("jitless certificate cert sidestore altstore chung chi ky") {
                        jitlessCertificateCard
                    }

                    if matchesSearch("multitask multi lc split grid switcher da nhiem chia o") {
                        multitaskAndMultiLCCard
                    }

                    if matchesSearch("jit emulator 32 bit stikdebug sidestore server udid gia lap") {
                        jitAndEmulatorCard
                    }

                    if matchesSearch("storage data notifications cache luu tru du lieu thong bao") {
                        storageAndDataCard
                    }

                    if matchesSearch("behavior dynamic colors frame icon silent switch sign hiding hanh vi tuy chon") {
                        behaviorCard
                    }

                    if matchesSearch("about alt container github livecontainer thong tin phien ban") {
                        aboutCard
                    }

                    if sharedModel.developerMode && matchesSearch("developer flex dyld export nuke watchdog debug") {
                        developerCard
                    }

                    versionFooter
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 42)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
        }
        .sheet(item: $activeSubpage) { subpage in
            subpageSheet(for: subpage)
        }
        .alert("lc.common.error".loc, isPresented: $errorShow) {
        } message: {
            Text(errorInfo)
        }
        .alert("lc.common.success".loc, isPresented: $successShow) {
        } message: {
            Text(successInfo)
        }
        .alert("lc.settings.importCertificate".loc, isPresented: $certificateImportAlert.show) {
            Button("lc.common.ok".loc) {
                certificateImportAlert.close(result: true)
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                certificateImportAlert.close(result: false)
            }
        } message: {
            Text("lc.settings.importCertificateDesc".loc)
        }
        .alert("lc.settings.removeCertificate".loc, isPresented: $certificateRemoveAlert.show) {
            Button("lc.common.ok".loc, role: .destructive) {
                certificateRemoveAlert.close(result: true)
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                certificateRemoveAlert.close(result: false)
            }
        } message: {
            Text("lc.settings.removeCertificateDesc".loc)
        }
        .alert("lc.settings.importCertFromBuiltinSideStore".loc, isPresented: $certificateImportFromBuiltInSideStoreAlert.show) {
            Button("lc.common.ok".loc) {
                certificateImportFromBuiltInSideStoreAlert.close(result: true)
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                certificateImportFromBuiltInSideStoreAlert.close(result: false)
            }
        } message: {
            Text("lc.settings.importCertFromBuiltinSideStoreDesc".loc)
        }
        .betterFileImporter(isPresented: $certificateImportFileAlert.show, types: [.p12], multiple: false, callback: { fileUrls in
            certificateImportFileAlert.close(result: fileUrls[0])
        }, onDismiss: {
            certificateImportFileAlert.close(result: nil)
        })
        .textFieldAlert(
            isPresented: $certificateImportPasswordAlert.show,
            title: "lc.settings.importCertificateInputPassword".loc,
            text: $certificateImportPasswordAlert.initVal,
            placeholder: "",
            action: { newText in
                certificateImportPasswordAlert.close(result: newText)
            },
            actionCancel: { _ in
                certificateImportPasswordAlert.close(result: nil)
                certificateImportPasswordAlert.show = false
            }
        )
        .onAppear {
            certificateDataFound = LCSharedUtils.certificatePassword() != nil
            handlePendingCertificateLink()
        }
        .onChange(of: sharedModel.deepLink) { _ in
            handlePendingCertificateLink()
        }
    }

    // MARK: - Header & Status Overview

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("lc.tabView.settings".loc)
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundColor(primaryText)
                Text("Alt Container")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(secondaryText)
            }

            Spacer()

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onReturnHome()
            } label: {
                HStack(spacing: 5) {
                    Text(lcUI("home_screen"))
                        .font(.system(size: 13, weight: .semibold))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundColor(.white.opacity(0.92))
                .padding(.horizontal, 13)
                .frame(height: 32)
                .background(Color.white.opacity(0.14), in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.6)
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }

    private var settingsSearchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white.opacity(0.68))
            TextField(lcUI("settings_search"), text: $searchQuery)
                .font(.system(size: 15))
                .foregroundColor(.white)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.white.opacity(0.65))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .lcLiquidGlass(cornerRadius: 16, variant: .clear, interactive: true, accentGlow: false, shadowRadius: 8)
    }

    private var screenTimeQuickCard: some View {
        let weekTotal = usageTracker.totalSeconds(in: .week)
        let streak = usageTracker.currentStreakDays
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            activeSubpage = .screenTime
        } label: {
            HStack(spacing: 12) {
                iconBadge(systemImage: "hourglass", colors: [.indigo, .purple])
                VStack(alignment: .leading, spacing: 2) {
                    Text(lcUI("screen_time"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(primaryText)
                    Text("\(LCAppUsageTracker.formatDuration(weekTotal)) · \(streak) \(lcUI("screen_time_days"))")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(secondaryText)
                }
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.orange)
                    Text("\(streak)")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.orange.opacity(0.20), in: Capsule())

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.45))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
            .modifier(LCGlassCardStyle(cornerRadius: 22))
        }
        .buttonStyle(.plain)
    }

    private var statusOverviewGrid: some View {
        HStack(spacing: 10) {
            // Certificate status tile
            Button {
                if sharedModel.multiLCStatus != 2 {
                    Task {
                        if certificateDataFound {
                            activeSubpage = .jitlessDiagnose
                        } else {
                            await importCertificate()
                        }
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        iconBadge(
                            systemImage: certificateDataFound ? "checkmark.seal.fill" : "exclamationmark.shield.fill",
                            colors: certificateDataFound
                                ? [Color(red: 48/255, green: 209/255, blue: 88/255), Color(red: 24/255, green: 168/255, blue: 76/255)]
                                : [Color(red: 255/255, green: 159/255, blue: 10/255), Color(red: 224/255, green: 108/255, blue: 16/255)]
                        )
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white.opacity(0.45))
                    }
                    Text(certificateDataFound ? lcUI("settings_cert_ready") : lcUI("settings_cert_missing"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(primaryText)
                        .lineLimit(1)
                    Text("JIT-less")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(secondaryText)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(LCGlassCardStyle(cornerRadius: 22))
            }
            .buttonStyle(.plain)

            // Apps & Storage tile
            Button {
                if sharedModel.multiLCStatus != 2 {
                    activeSubpage = .storage
                } else {
                    activeSubpage = .dataManagement
                }
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        iconBadge(
                            systemImage: "square.stack.3d.up.fill",
                            colors: [accentColor, accentColor.opacity(0.7)]
                        )
                        Spacer()
                        Text("\(sharedModel.apps.count)")
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                            .foregroundColor(primaryText)
                            .monospacedDigit()
                    }
                    Text(lcUI("status_apps"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(primaryText)
                        .lineLimit(1)
                    Text(storeName.isEmpty ? "Standalone" : storeName)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(secondaryText)
                        .lineLimit(1)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(LCGlassCardStyle(cornerRadius: 22))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Section Cards

    private var jitlessCertificateCard: some View {
        glassSection(title: "lc.settings.jitLess".loc, footer: "lc.settings.jitLessDesc".loc) {
            if !certificateDataFound {
                actionRow(
                    title: "lc.settings.importCertificate".loc,
                    icon: "key.fill",
                    colors: [.blue, .indigo]
                ) {
                    Task { await importCertificate() }
                }
            } else {
                actionRow(
                    title: "lc.settings.removeCertificate".loc,
                    icon: "key.slash.fill",
                    colors: [.red, .orange],
                    isDestructive: true
                ) {
                    Task { await removeCertificate() }
                }
            }

            if store == .AltStore || store == .SideStore {
                cardDivider
                actionRow(
                    title: certificateDataFound
                        ? "lc.settings.refreshCertificateFromStore %@".localizeWithFormat(storeName)
                        : "lc.settings.importCertificateFromStore %@".localizeWithFormat(storeName),
                    icon: "arrow.triangle.2.circlepath",
                    colors: [.teal, .cyan]
                ) {
                    Task { await importCertificateFromSideStore() }
                }
            }

            cardDivider
            navRow(
                title: "lc.settings.jitlessDiagnose".loc,
                icon: "stethoscope",
                colors: [.green, .mint]
            ) {
                activeSubpage = .jitlessDiagnose
            }
        }
    }

    @ViewBuilder
    private var multitaskAndMultiLCCard: some View {
        let showMultiLC = (store != .Unknown && store != .ADP) || LCUtils.isAppGroupAltStoreLike()
        let showMultitask: Bool = {
            if #available(iOS 16.1, *) { return true }
            return false
        }()

        if showMultiLC || showMultitask {
            glassSection(title: lcUI("settings_multitask_multi")) {
                if #available(iOS 16.1, *) {
                    navRow(
                        title: "lc.appBanner.multitask".loc,
                        icon: "macwindow.on.rectangle",
                        colors: [.purple, .indigo]
                    ) {
                        activeSubpage = .multitask
                    }
                }

                if showMultiLC {
                    if #available(iOS 16.1, *) {
                        cardDivider
                    }
                    navRow(
                        title: sharedModel.multiLCStatus == 2 ? "lc.settings.multiLCIsSecond".loc : "lc.settings.multiLC".loc,
                        icon: "square.on.square.dashed",
                        colors: [.blue, .cyan],
                        disabled: sharedModel.multiLCStatus == 2
                    ) {
                        activeSubpage = .multiLC
                    }

                    if sharedModel.multiLCStatus == 2 {
                        cardDivider
                        navRow(
                            title: "lc.settings.jitlessDiagnose".loc,
                            icon: "stethoscope",
                            colors: [.green, .mint]
                        ) {
                            activeSubpage = .jitlessDiagnose
                        }
                    }
                }
            }
        }
    }

    private var jitAndEmulatorCard: some View {
        glassSection(title: lcUI("settings_jit_emu"), footer: "lc.settings.JitDesc".loc) {
            HStack(spacing: 12) {
                iconBadge(systemImage: "bolt.fill", colors: [.orange, .yellow])
                Text("lc.settings.jitEnabler".loc)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(primaryText)
                Spacer(minLength: 8)
                Menu {
                    ForEach(JITEnablerType.allCases) { enablerType in
                        Button {
                            jitEnabler = enablerType
                        } label: {
                            if jitEnabler == enablerType {
                                Label(enablerType.displayName, systemImage: "checkmark")
                            } else {
                                Text(enablerType.displayName)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(jitEnabler.displayName)
                            .font(.system(size: 13.5, weight: .medium))
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundColor(secondaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.10), in: Capsule())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            if jitEnabler == .SideJITServer || jitEnabler == .JITStreamerEBLegacy {
                cardDivider
                HStack(spacing: 12) {
                    iconBadge(systemImage: "network", colors: [.cyan, .blue])
                    Text("lc.settings.JitAddress".loc)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(primaryText)
                    Spacer(minLength: 8)
                    TextField(
                        jitEnabler == .SideJITServer ? "http://x.x.x.x:8080" : "http://[fd00::]:9172",
                        text: $sideJITServerAddress
                    )
                    .font(.system(size: 14))
                    .foregroundColor(primaryText)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }

            if jitEnabler == .SideJITServer {
                cardDivider
                HStack(spacing: 12) {
                    iconBadge(systemImage: "iphone", colors: [.gray, .secondary])
                    Text("lc.settings.JitUDID".loc)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(primaryText)
                    Spacer(minLength: 8)
                    TextField("UDID", text: $deviceUDID)
                        .font(.system(size: 14))
                        .foregroundColor(primaryText)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }

            if !sharedModel.arm32EmuApps.isEmpty {
                cardDivider
                HStack(spacing: 12) {
                    iconBadge(systemImage: "cpu.fill", colors: [.indigo, .purple])
                    Text("lc.settings.selected32BitEmulator".loc)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(primaryText)
                    Spacer(minLength: 8)
                    Menu {
                        Button("lc.common.none".loc) {
                            selected32BitEmulator = ""
                        }
                        ForEach(sharedModel.arm32EmuApps, id: \.self) { app in
                            Button(app.appInfo.displayName() ?? app.displayName) {
                                selected32BitEmulator = app.appInfo.relativeBundlePath ?? ""
                            }
                        }
                    } label: {
                        let selectedName = sharedModel.arm32EmuApps
                            .first(where: { $0.appInfo.relativeBundlePath == selected32BitEmulator })?
                            .appInfo.displayName() ?? "lc.common.none".loc
                        HStack(spacing: 4) {
                            Text(selectedName)
                                .font(.system(size: 13.5, weight: .medium))
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .foregroundColor(secondaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.10), in: Capsule())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }

    private var storageAndDataCard: some View {
        glassSection(title: lcUI("settings_storage_data")) {
            if sharedModel.multiLCStatus != 2 {
                navRow(
                    title: "lc.settings.storageManagement".loc,
                    icon: "internaldrive.fill",
                    colors: [.blue, .teal]
                ) {
                    activeSubpage = .storage
                }
                cardDivider
            }

            navRow(
                title: "lc.settings.dataManagement".loc,
                icon: "folder.fill.badge.gearshape",
                colors: [.orange, .pink]
            ) {
                activeSubpage = .dataManagement
            }

            cardDivider
            actionRow(
                title: "lc.settings.clearNotifications".loc,
                icon: "bell.slash.fill",
                colors: [.red, .pink]
            ) {
                clearNotifications()
                successInfo = "lc.settings.clearNotifications".loc
                successShow = true
            }
        }
    }

    private var behaviorCard: some View {
        glassSection(title: lcUI("settings_behavior")) {
            toggleRow(
                title: "lc.settings.dynamicColors".loc,
                icon: "paintpalette.fill",
                colors: [.pink, .purple],
                isOn: $dynamicColors
            )
            cardDivider
            toggleRow(
                title: "lc.settings.FrameIcon".loc,
                icon: "app.dashed",
                colors: [.blue, .cyan],
                isOn: $frameShortIcon
            )
            cardDivider
            toggleRow(
                title: "lc.settings.silentSwitchApp".loc,
                icon: "arrow.left.arrow.right",
                colors: [.green, .teal],
                isOn: $silentSwitchApp
            )
            cardDivider
            toggleRow(
                title: "lc.settings.silentOpenWebPage".loc,
                icon: "safari.fill",
                colors: [.blue, .indigo],
                isOn: $silentOpenWebPage
            )
            if sharedModel.isHiddenAppUnlocked {
                cardDivider
                toggleRow(
                    title: "lc.settings.strictHiding".loc,
                    icon: "eye.slash.fill",
                    colors: [.indigo, .purple],
                    isOn: $strictHiding
                )
            }
            cardDivider
            toggleRow(
                title: "lc.settings.dontSign".loc,
                icon: "signature",
                colors: [.orange, .red],
                isOn: $dontSignApp
            )
        }
    }

    private var aboutCard: some View {
        glassSection(title: "lc.settings.about".loc, footer: "Alt Container is an unofficial community UI edition built on upstream LiveContainer. " + "lc.settings.warning".loc) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Alt Container")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(primaryText)
                Text("An enhanced alternative edition of LiveContainer featuring an iOS 18 Home Screen, interactive Widgets, App Library, Liquid Glass menus, Video/GIF Wallpapers, and AssistiveTouch Multitask Dock.")
                    .font(.system(size: 12.5))
                    .foregroundColor(secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            cardDivider
            linkRow(title: "kogayduoc-droid/AltContainer", icon: "chevron.left.forwardslash.chevron.right", colors: [.purple, .blue]) {
                openURL("https://github.com/kogayduoc-droid/AltContainer")
            }
            cardDivider
            linkRow(title: "Upstream: LiveContainer/LiveContainer", icon: "arrow.triangle.branch", colors: [.gray, .blue]) {
                openURL("https://github.com/LiveContainer/LiveContainer")
            }
            cardDivider
            linkRow(title: "khanhduytran0", icon: "person.fill", colors: [.cyan, .blue]) {
                openURL("https://twitter.com/khanhduytran0")
            }
            cardDivider
            linkRow(title: "Huge_Black", icon: "person.fill", colors: [.indigo, .purple]) {
                openURL("https://github.com/hugeBlack")
            }
        }
    }

    private var developerCard: some View {
        glassSection(title: "Developer Settings", footer: "lc.settings.injectLCItselfDesc".loc) {
            toggleRow(title: "lc.settings.injectLCItself".loc, icon: "hammer.fill", colors: [.orange, .red], isOn: $injectToLCItelf)
            cardDivider
            toggleRow(title: "Ignore JIT on Launching App", icon: "bolt.slash.fill", colors: [.yellow, .orange], isOn: $ignoreJITOnLaunch)
            cardDivider
            toggleRow(title: "Keep Selected App when Quit", icon: "pin.fill", colors: [.blue, .indigo], isOn: $keepSelectedWhenQuit)
            cardDivider
            toggleRow(title: "Wait For Debugger", icon: "ant.fill", colors: [.purple, .pink], isOn: $waitForDebugger)
            cardDivider
            toggleRow(title: "Allow Private Data access from LiveProcess", icon: "externaldrive.badge.person.crop", colors: [.teal, .blue], isOn: $sharePrivateDataWithLiveProcess)
            cardDivider
            toggleRow(title: "Disable LiveProcess watchdog termination", icon: "shield.slash.fill", colors: [.red, .orange], isOn: $disableLiveProcessWatchdog)
            cardDivider
            actionRow(title: "Export Cert", icon: "square.and.arrow.up", colors: [.blue, .cyan]) { exportCert() }
            cardDivider
            actionRow(title: "Export Dyld", icon: "doc.zipper", colors: [.indigo, .purple]) { exportDyld() }
            cardDivider
            actionRow(title: "Nuke SideStore", icon: "trash.fill", colors: [.red, .orange], isDestructive: true) { Task { await nukeSideStore() } }
            cardDivider
            actionRow(title: "Export Main Bundle", icon: "shippingbox.fill", colors: [.green, .teal]) { exportMainBundle() }
            cardDivider
            actionRow(title: "Reset Symbol Offsets", icon: "arrow.counterclockwise", colors: [.orange, .yellow]) {
                LCUtils.appGroupUserDefault.removeObject(forKey: "symbolOffsetCache")
            }
            if NSClassFromString("FLEXManager") != nil {
                cardDivider
                actionRow(title: "Show FLEX Overlay", icon: "ladybug.fill", colors: [.pink, .red]) {
                    let manager = (NSClassFromString("FLEXManager") as? NSObject.Type)?
                        .perform(NSSelectorFromString("sharedManager"))
                        .takeUnretainedValue() as? NSObject
                    manager?.perform(NSSelectorFromString("showExplorer"))
                }
            }
        }
    }

    private var versionFooter: some View {
        VStack(spacing: 6) {
            Text(LCUtils.getVersionInfo())
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundColor(secondaryText)
                .onTapGesture(count: 5) {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    withAnimation {
                        sharedModel.developerMode = true
                    }
                }
            Text(lcUI("settings_swipe_home_hint"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(.white.opacity(0.45))
        }
        .padding(.top, 4)
    }

    // MARK: - Subpage Sheet

    @ViewBuilder
    private func subpageSheet(for subpage: SettingsSubpage) -> some View {
        NavigationView {
            Group {
                switch subpage {
                case .jitlessDiagnose:
                    LCJITLessDiagnoseView()
                case .multiLC:
                    LCMultiLCManagementView()
                case .multitask:
                    if #available(iOS 16.1, *) {
                        LCMultitaskSettingView()
                    }
                case .storage:
                    LCStorageManagementView()
                case .dataManagement:
                    LCDataManagementView()
                case .screenTime:
                    LCScreenTimeView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(lcUI("done")) {
                        activeSubpage = nil
                    }
                    .font(.system(size: 16, weight: .semibold))
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - Reusable Glass Primitives

    private func glassSection<Content: View>(
        title: String,
        footer: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title.uppercased())
                .tracking(0.5)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(secondaryText)
                .padding(.horizontal, 14)

            VStack(spacing: 0) {
                content()
            }
            .modifier(LCGlassCardStyle(cornerRadius: 24))

            if let footer, !footer.isEmpty {
                Text(footer)
                    .font(.system(size: 11.5))
                    .foregroundColor(.white.opacity(0.56))
                    .padding(.horizontal, 14)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var cardDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.10))
            .frame(height: 0.6)
            .padding(.leading, 56)
    }

    private func iconBadge(systemImage: String, colors: [Color]) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: systemImage)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(.white)
        }
        .frame(width: 28, height: 28)
        .shadow(color: colors.first?.opacity(0.32) ?? .clear, radius: 4, y: 2)
    }

    private func navRow(
        title: String,
        icon: String,
        colors: [Color],
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            HStack(spacing: 12) {
                iconBadge(systemImage: icon, colors: colors)
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(disabled ? secondaryText : primaryText)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.45))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.6 : 1.0)
    }

    private func actionRow(
        title: String,
        icon: String,
        colors: [Color],
        isDestructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            HStack(spacing: 12) {
                iconBadge(systemImage: icon, colors: colors)
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(isDestructive ? Color(red: 1.0, green: 85/255, blue: 75/255) : primaryText)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func linkRow(title: String, icon: String, colors: [Color], action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                iconBadge(systemImage: icon, colors: colors)
                Text(title)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundColor(primaryText)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.45))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func toggleRow(title: String, icon: String, colors: [Color], isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            iconBadge(systemImage: icon, colors: colors)
            Toggle(isOn: isOn) {
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(primaryText)
            }
            .tint(accentColor)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Actions (Parity with LCSettingsView)

    private func openURL(_ str: String) {
        if let url = URL(string: str) {
            UIApplication.shared.open(url)
        }
    }

    private func clearNotifications() {
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        center.removeAllPendingNotificationRequests()
        if #available(iOS 16.0, *) {
            center.setBadgeCount(0)
        } else {
            UIApplication.shared.applicationIconBadgeNumber = 0
        }
    }

    private func importCertificate() async {
        guard let doImport = await certificateImportAlert.open(), doImport else { return }
        guard let certificateURL = await certificateImportFileAlert.open() else { return }
        guard let certificatePassword = await certificateImportPasswordAlert.open() else { return }
        let certificateData: Data
        do {
            certificateData = try Data(contentsOf: certificateURL)
        } catch {
            errorInfo = error.localizedDescription
            errorShow = true
            return
        }

        guard let certTeamId = LCUtils.getCertTeamId(withKeyData: certificateData, password: certificatePassword),
              certTeamId == LCSharedUtils.teamIdentifier() else {
            errorInfo = "lc.settings.invalidCertError".loc
            errorShow = true
            return
        }

        LCUtils.appGroupUserDefault.set(certificateData, forKey: "LCCertificateData")
        LCUtils.appGroupUserDefault.set(certificatePassword, forKey: "LCCertificatePassword")
        LCUtils.appGroupUserDefault.set(NSDate.now, forKey: "LCCertificateUpdateDate")
        certificateDataFound = true
        UserDefaults.standard.set(LCSharedUtils.appGroupID(), forKey: "LCAppGroupID")
    }

    private func importCertificateFromSideStore() async {
        if UserDefaults.sideStoreExist() {
            if let ans = await certificateImportFromBuiltInSideStoreAlert.open(), ans {
                let query: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrAccount as String: "signingCertificate",
                    kSecReturnData as String: true,
                    kSecMatchLimit as String: kSecMatchLimitOne,
                    kSecAttrService as String: "com.kdt.livecontainer",
                    kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
                ]
                var item: CFTypeRef?
                let status = SecItemCopyMatching(query as CFDictionary, &item)
                guard status == errSecSuccess else {
                    errorInfo = status == errSecItemNotFound
                        ? "lc.settings.importCertFromBuiltinSideStore.certNotFounndErr".loc
                        : "Keychain read error: \(status)"
                    errorShow = true
                    return
                }
                guard let data = item as? Data else {
                    errorInfo = "Failed to decode certificate data"
                    errorShow = true
                    return
                }

                let passwordQuery: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrAccount as String: "signingCertificatePassword",
                    kSecReturnData as String: true,
                    kSecMatchLimit as String: kSecMatchLimitOne,
                    kSecAttrService as String: "com.kdt.livecontainer",
                    kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
                ]
                var passwordItem: CFTypeRef?
                let passwordStatus = SecItemCopyMatching(passwordQuery as CFDictionary, &passwordItem)
                var password = ""
                if passwordStatus == errSecSuccess,
                   let passwordData = passwordItem as? Data,
                   let pwd = String(data: passwordData, encoding: .utf8) {
                    password = pwd
                }

                onSideStoreCertificateCallback(certificateData: data, password: password)
                return
            }
        }

        let storeScheme = (store == .AltStore) ? "altstore-classic" : "sidestore"
        guard let url = URL(string: "\(storeScheme.lowercased())://certificate?callback_template=livecontainer%3A%2F%2Fcertificate%3Fcert%3D%24%28BASE64_CERT%29%26password%3D%24%28PASSWORD%29") else {
            errorInfo = "Failed to initialize certificate import URL."
            errorShow = true
            return
        }
        await UIApplication.shared.open(url)
    }

    private func onSideStoreCertificateCallback(certificateData: Data, password: String) {
        LCUtils.appGroupUserDefault.set(certificateData, forKey: "LCCertificateData")
        LCUtils.appGroupUserDefault.set(password, forKey: "LCCertificatePassword")
        LCUtils.appGroupUserDefault.set(NSDate.now, forKey: "LCCertificateUpdateDate")
        certificateDataFound = true
    }

    private func removeCertificate() async {
        guard let doRemove = await certificateRemoveAlert.open(), doRemove else { return }
        LCUtils.appGroupUserDefault.set(nil, forKey: "LCCertificateData")
        LCUtils.appGroupUserDefault.set(nil, forKey: "LCCertificatePassword")
        LCUtils.appGroupUserDefault.set(nil, forKey: "LCCertificateUpdateDate")
        certificateDataFound = false
        UserDefaults.standard.set(nil, forKey: "LCAppGroupID")
    }

    private func handlePendingCertificateLink() {
        guard let link = sharedModel.deepLink, link.host?.lowercased() == "certificate" else { return }
        sharedModel.deepLink = nil
        if let components = URLComponents(url: link, resolvingAgainstBaseURL: false) {
            let queryItems = components.queryItems?.reduce(into: [String: String]()) { $0[$1.name.lowercased()] = $1.value } ?? [:]
            guard let encodedCert = queryItems["cert"]?.removingPercentEncoding,
                  let password = queryItems["password"],
                  let certData = Data(base64Encoded: encodedCert)
            else { return }
            onSideStoreCertificateCallback(certificateData: certData, password: password)
        }
    }

    private func exportCert() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        if let embeddedURL = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") {
            try? fm.copyItem(at: embeddedURL, to: docs.appendingPathComponent("embedded.mobileprovision"))
        }
        if let certData = LCUtils.certificateData() {
            try? certData.write(to: docs.appendingPathComponent("cert.p12"))
        }
        if let certPassword = LCSharedUtils.certificatePassword() {
            try? certPassword.write(to: docs.appendingPathComponent("pass.txt"), atomically: true, encoding: .utf8)
        }
    }

    private func exportDyld() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let url = URL(fileURLWithPath: "/usr/lib/dyld")
        try? fm.copyItem(at: url, to: docs.appendingPathComponent(url.lastPathComponent))
    }

    private func exportMainBundle() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let url = Bundle.main.bundleURL
        try? fm.copyItem(at: url, to: docs.appendingPathComponent(url.lastPathComponent))
    }

    private func nukeSideStore() async {
        guard let doRemove = await certificateRemoveAlert.open(), doRemove else { return }
        let fm = FileManager.default
        let sidestoreAppGroupURL = LCPath.lcGroupDocPath.deletingLastPathComponent()
        try? fm.removeItem(at: sidestoreAppGroupURL.appendingPathComponent("Database"))
        try? fm.removeItem(at: sidestoreAppGroupURL.appendingPathComponent("Apps"))
    }
}

private struct LCGlassCardStyle: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .lcLiquidGlass(
                cornerRadius: cornerRadius,
                variant: .regular,
                interactive: false,
                accentGlow: false,
                shadowRadius: 12
            )
    }
}
