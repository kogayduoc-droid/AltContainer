//
//  LCGameModeView.swift
//  LiveContainerSwiftUI
//
//  Console / Game Mode UI style: full-bleed atmospheric backdrop (supporting
//  custom Video/GIF/Photo wallpapers), Hero showcase card with tactile Play /
//  Pop-up controls, and a smooth horizontal game library carousel.
//

import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct LCGameModeView: View {
    enum ActiveSheet: Identifiable {
        case settings
        case customize
        case sources
        case tweaks
        case appSettings(LCAppModel)

        var id: String {
            switch self {
            case .settings: return "settings"
            case .customize: return "customize"
            case .sources: return "sources"
            case .tweaks: return "tweaks"
            case .appSettings(let app): return "app-\(app.appInfo.relativeBundlePath ?? app.displayName)"
            }
        }
    }

    @EnvironmentObject private var sharedModel: SharedModel
    @EnvironmentObject private var downloadHelper: DownloadHelper
    @ObservedObject private var sortManager = LCAppSortManager.shared

    @AppStorage("LCiOS18IconStyle", store: LCUtils.appGroupUserDefault) private var iconStyle: String = "light"
    @AppStorage("LCiOS18Accent", store: LCUtils.appGroupUserDefault) private var accentKey: String = "cobalt"
    @AppStorage("LCiOS18OpenAsPopup", store: LCUtils.appGroupUserDefault) private var openAsPopup: Bool = false
    @AppStorage("LCiOS18AskContainerOnLaunch", store: LCUtils.appGroupUserDefault) private var askContainerOnLaunch: Bool = true
    @AppStorage("LCiOS18WallpaperType", store: LCUtils.appGroupUserDefault) private var wallpaperType: String = "default"
    @AppStorage("LCiOS18WallpaperFile", store: LCUtils.appGroupUserDefault) private var wallpaperFile: String = ""
    @AppStorage("LCiOS18WallpaperVersion", store: LCUtils.appGroupUserDefault) private var wallpaperVersion: Int = 0

    @State private var selectedAppId: String?
    @State private var activeSheet: ActiveSheet?
    @State private var spotlightShow = false
    @State private var searchText = ""

    // Container picker
    @State private var containerPickerApp: LCAppModel?
    @State private var containerPickerShow = false

    // IPA installation
    @State private var choosingIPA = false
    @State private var installProgressVisible = false
    @State private var installProgressPercentage: Float = 0.0
    @State private var installObserver: NSKeyValueObservation?
    @State private var installOptions: [AppReplaceOption] = []
    @StateObject private var installReplaceAlert = AlertHelper<AppReplaceOption>()
    @StateObject private var installUrlInput = InputHelper()

    private var accentColor: Color {
        (LCiOS18Accent(rawValue: accentKey) ?? .cobalt).color
    }

    private var apps: [LCAppModel] { sortManager.sortedApps }
    private var hiddenApps: [LCAppModel] { sortManager.sortedHiddenApps }

    private var allVisibleApps: [LCAppModel] {
        sharedModel.isHiddenAppUnlocked ? (apps + hiddenApps) : apps
    }

    private var focusedApp: LCAppModel? {
        if let id = selectedAppId,
           let match = allVisibleApps.first(where: { ($0.appInfo.relativeBundlePath ?? $0.displayName) == id }) {
            return match
        }
        return allVisibleApps.first
    }

    private var spotlightResults: [LCAppModel] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return allVisibleApps }
        return allVisibleApps.filter {
            ($0.appInfo.displayName() ?? $0.displayName).localizedCaseInsensitiveContains(q) ||
            ($0.appInfo.bundleIdentifier() ?? "").localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        ZStack {
            gameBackdrop

            VStack(spacing: 0) {
                topHUD

                if installProgressVisible {
                    HStack(spacing: 10) {
                        ProgressView().tint(.white).scaleEffect(0.85)
                        Text("\(lcUI("installing_ipa")) \(Int(installProgressPercentage * 100))%")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 8)
                }

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 22) {
                        heroStage
                            .padding(.horizontal, 18)
                            .padding(.top, 6)

                        libraryCarousel
                    }
                    .padding(.bottom, 32)
                }
            }

            if spotlightShow {
                spotlightOverlay
                    .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        .accentColor(accentColor)
        .sheet(item: $activeSheet) { sheet in
            sheetContent(for: sheet)
                .accentColor(accentColor)
        }
        .confirmationDialog(
            containerPickerApp?.appInfo.displayName() ?? containerPickerApp?.displayName ?? "",
            isPresented: $containerPickerShow,
            titleVisibility: .visible
        ) {
            if let app = containerPickerApp {
                ForEach(app.uiContainers, id: \.folderName) { container in
                    let isDefault = container.folderName == app.uiDefaultDataFolder
                    Button(isDefault ? "\(container.name) (\(lcUI("default_tag")))" : container.name) {
                        app.uiSelectedContainer = container
                        app.appInfo.dataUUID = container.folderName
                        app.uiDefaultDataFolder = container.folderName
                        performLaunch(app, containerFolderName: container.folderName)
                    }
                }
                Button("lc.common.cancel".loc, role: .cancel) {}
            }
        } message: {
            Text(lcUI("choose_container_msg"))
        }
        .betterFileImporter(isPresented: $choosingIPA, types: [.ipa, .tipa], multiple: false, callback: { fileUrls in
            if let first = fileUrls.first {
                Task { await startInstallApp(first) }
            }
        }, onDismiss: {
            choosingIPA = false
        })
        .textFieldAlert(
            isPresented: $installUrlInput.show,
            title: "lc.appList.installUrlInputTip".loc,
            text: $installUrlInput.initVal,
            placeholder: "https://",
            action: { newText in
                installUrlInput.close(result: newText)
            },
            actionCancel: { _ in
                installUrlInput.close(result: nil)
            }
        )
        .confirmationDialog("lc.appList.installation".loc, isPresented: $installReplaceAlert.show, titleVisibility: .visible) {
            ForEach(installOptions, id: \.self) { option in
                Button(option.isReplace ? option.nameOfFolderToInstall : "lc.appList.installAsNew".loc) {
                    installReplaceAlert.close(result: option)
                }
            }
            Button("lc.appList.abortInstallation".loc, role: .cancel) {
                installReplaceAlert.close(result: nil)
            }
        } message: {
            Text("lc.appList.installReplaceTip".loc)
        }
        .onChange(of: sharedModel.selectedTab) { tab in
            switch tab {
            case .sources:
                if sharedModel.multiLCStatus != 2 { activeSheet = .sources }
            case .tweaks:
                if sharedModel.multiLCStatus != 2 { activeSheet = .tweaks }
            case .settings:
                activeSheet = .settings
            case .apps:
                break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.InstallAppNotification)) { obj in
            if let dict = obj.object as? [String: Any], let installUrl = dict["url"] as? URL {
                activeSheet = nil
                Task { await installFromUrl(urlStr: installUrl.absoluteString) }
            }
        }
    }

    // MARK: - Backdrop

    private var gameBackdrop: some View {
        let customURL = LCWallpaperManager.currentWallpaperURL(filename: wallpaperFile)

        return ZStack {
            Color(red: 0.03, green: 0.04, blue: 0.08)

            if wallpaperType != "default", let customURL {
                GeometryReader { geo in
                    Group {
                        if wallpaperType == "video" {
                            LCVideoWallpaperView(url: customURL)
                                .id("game-video-\(wallpaperVersion)-\(wallpaperFile)")
                        } else if wallpaperType == "gif" {
                            LCAnimatedGIFWallpaperView(url: customURL)
                                .id("game-gif-\(wallpaperVersion)-\(wallpaperFile)")
                        } else if let uiImg = UIImage(contentsOfFile: customURL.path) {
                            Image(uiImage: uiImg)
                                .resizable()
                                .scaledToFill()
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                }
                LinearGradient(
                    colors: [Color.black.opacity(0.45), Color.black.opacity(0.75)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                RadialGradient(
                    colors: [accentColor.opacity(0.32), .clear],
                    center: .topLeading,
                    startRadius: 10,
                    endRadius: 420
                )
                RadialGradient(
                    colors: [Color.purple.opacity(0.24), .clear],
                    center: .bottomTrailing,
                    startRadius: 20,
                    endRadius: 460
                )
            }
        }
        .ignoresSafeArea()
    }

    // MARK: - Top HUD

    private var topHUD: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(accentColor)
                Text("GAME HUB")
                    .font(.system(size: 13, weight: .black, design: .rounded))
                    .tracking(1.1)
                    .foregroundColor(.white)
                Text("\(allVisibleApps.count)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white.opacity(0.85))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.14), in: Capsule())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay {
                Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
            }

            Spacer()

            hudButton(symbol: "magnifyingglass") {
                withAnimation(.easeOut(duration: 0.18)) { spotlightShow = true }
            }

            if sharedModel.multiLCStatus != 2 {
                hudButton(symbol: "plus") {
                    choosingIPA = true
                }
                .contextMenu {
                    Button { choosingIPA = true } label: { Label("lc.appList.installFromIpa".loc, systemImage: "doc.badge.plus") }
                    Button { Task { await startInstallFromUrl() } } label: { Label("lc.appList.installFromUrl".loc, systemImage: "link.badge.plus") }
                }

                hudButton(symbol: "books.vertical.fill") {
                    activeSheet = .sources
                }
                hudButton(symbol: "wrench.and.screwdriver.fill") {
                    activeSheet = .tweaks
                }
            }

            hudButton(symbol: "gearshape.fill") {
                activeSheet = .settings
            }
            .contextMenu {
                Button { activeSheet = .customize } label: { Label(lcUI("interface_home_screen"), systemImage: "paintbrush.pointed") }
                Button { activeSheet = .settings } label: { Label("lc.tabView.settings".loc, systemImage: "gearshape") }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 10)
    }

    private func hudButton(symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 36, height: 36)
                .background(.ultraThinMaterial, in: Circle())
                .overlay {
                    Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
                }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Hero Stage

    @ViewBuilder
    private var heroStage: some View {
        if let app = focusedApp {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center, spacing: 16) {
                    gameIcon(app, size: 86)
                        .shadow(color: accentColor.opacity(0.42), radius: 18, y: 6)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(app.appInfo.displayName() ?? app.displayName)
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                            .lineLimit(2)

                        Text(app.appInfo.bundleIdentifier() ?? "")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.6))
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            statusTag(app.appInfo.isShared ? lcUI("shared") : lcUI("private"), color: accentColor)
                            if app.uiContainers.count > 1 {
                                statusTag("\(app.uiContainers.count) \(lcUI("status_containers"))", color: .orange)
                            }
                            if app.uiIsJITNeeded {
                                statusTag("JIT", color: .purple)
                            }
                            if app.uiIs32bit {
                                statusTag("32-bit", color: .cyan)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: 12) {
                    Button {
                        handleAppTap(app)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 15, weight: .bold))
                            Text(lcUI("play"))
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(
                            LinearGradient(
                                colors: [accentColor, accentColor.opacity(0.75)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: Capsule()
                        )
                        .shadow(color: accentColor.opacity(0.45), radius: 12, y: 5)
                    }
                    .buttonStyle(.plain)

                    if #available(iOS 16.1, *) {
                        Button {
                            performLaunch(app, multitaskOverride: true)
                        } label: {
                            Image(systemName: "rectangle.on.rectangle")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 48, height: 48)
                                .background(Color.white.opacity(0.14), in: Circle())
                                .overlay {
                                    Circle().strokeBorder(Color.white.opacity(0.2), lineWidth: 0.5)
                                }
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        activeSheet = .appSettings(app)
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 48, height: 48)
                            .background(Color.white.opacity(0.14), in: Circle())
                            .overlay {
                                Circle().strokeBorder(Color.white.opacity(0.2), lineWidth: 0.5)
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [accentColor.opacity(0.6), Color.white.opacity(0.12)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            }
            .shadow(color: .black.opacity(0.35), radius: 22, y: 10)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "gamecontroller")
                    .font(.system(size: 44, weight: .light))
                    .foregroundColor(.white.opacity(0.7))
                Text(lcUI("no_games"))
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.white)
                Text(lcUI("no_games_hint"))
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 52)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
    }

    private func statusTag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundColor(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.35), in: Capsule())
            .overlay {
                Capsule().strokeBorder(color.opacity(0.65), lineWidth: 0.6)
            }
    }

    // MARK: - Horizontal Library Carousel

    private var libraryCarousel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(lcUI("library"))
                    .font(.system(size: 12, weight: .black, design: .rounded))
                    .tracking(1.4)
                    .foregroundColor(.white.opacity(0.65))
                Spacer()
                if !sharedModel.isHiddenAppUnlocked && !hiddenApps.isEmpty {
                    Button {
                        Task { await unlockHidden() }
                    } label: {
                        Label("\(lcUI("unlock")) (\(hiddenApps.count))", systemImage: "lock.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.white.opacity(0.85))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(allVisibleApps, id: \.self) { app in
                        let appId = app.appInfo.relativeBundlePath ?? app.displayName
                        let isSelected = (focusedApp?.appInfo.relativeBundlePath ?? focusedApp?.displayName) == appId

                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            if isSelected {
                                handleAppTap(app)
                            } else {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                    selectedAppId = appId
                                }
                            }
                        } label: {
                            VStack(spacing: 10) {
                                ZStack(alignment: .topTrailing) {
                                    gameIcon(app, size: 70)
                                    if app.uiContainers.count > 1 {
                                        Text("\(app.uiContainers.count)")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundColor(.white)
                                            .padding(.horizontal, 5)
                                            .frame(minWidth: 18, minHeight: 18)
                                            .background(Color(red: 1, green: 59/255, blue: 48/255), in: Capsule())
                                            .offset(x: 4, y: -4)
                                    }
                                }

                                Text(app.appInfo.displayName() ?? app.displayName)
                                    .font(.system(size: 12, weight: isSelected ? .bold : .medium))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                            }
                            .frame(width: 104, height: 124)
                            .background(
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .fill(isSelected ? accentColor.opacity(0.24) : Color.white.opacity(0.08))
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .strokeBorder(
                                        isSelected ? accentColor : Color.white.opacity(0.14),
                                        lineWidth: isSelected ? 2 : 0.6
                                    )
                            }
                            .scaleEffect(isSelected ? 1.04 : 1.0)
                            .shadow(color: isSelected ? accentColor.opacity(0.35) : .black.opacity(0.25), radius: isSelected ? 12 : 6, y: 4)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button { handleAppTap(app, skipContainerPicker: true) } label: { Label("lc.appBanner.run".loc, systemImage: "play.fill") }
                            if #available(iOS 16.1, *) {
                                Button { performLaunch(app, multitaskOverride: true) } label: { Label("lc.appBanner.multitask".loc, systemImage: "rectangle.on.rectangle") }
                            }
                            Button { activeSheet = .appSettings(app) } label: { Label("lc.tabView.settings".loc, systemImage: "gearshape") }
                            Divider()
                            Button(role: .destructive) { Task { await lcUninstallApp(app) } } label: { Label("lc.appBanner.uninstall".loc, systemImage: "trash") }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
            }
        }
    }

    private func gameIcon(_ model: LCAppModel, size: CGFloat) -> some View {
        let radius = size * 0.225
        let useDarkArtwork = (iconStyle == "dark")
        let uiImg = model.appInfo.iconIsDarkIcon(useDarkArtwork)

        return Group {
            if let uiImg {
                Image(uiImage: uiImg)
                    .resizable()
                    .scaledToFill()
                    .scaleEffect(1.08)
            } else {
                ZStack {
                    LinearGradient(
                        colors: [Color(red: 30/255, green: 41/255, blue: 59/255), Color(red: 15/255, green: 23/255, blue: 42/255)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Text(String((model.appInfo.displayName() ?? model.displayName).prefix(2)).uppercased())
                        .font(.system(size: size * 0.32, weight: .bold))
                        .foregroundColor(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    // MARK: - Spotlight Search Overlay

    private var spotlightOverlay: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.black.opacity(0.45))
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation { spotlightShow = false; searchText = "" }
                }

            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(.white.opacity(0.7))
                        TextField(lcUI("search_library"), text: $searchText)
                            .foregroundColor(.white)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    Button("lc.common.cancel".loc) {
                        withAnimation { spotlightShow = false; searchText = "" }
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                }

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(Array(spotlightResults.enumerated()), id: \.element) { idx, app in
                            Button {
                                withAnimation { spotlightShow = false; searchText = "" }
                                selectedAppId = app.appInfo.relativeBundlePath ?? app.displayName
                                handleAppTap(app)
                            } label: {
                                HStack(spacing: 12) {
                                    gameIcon(app, size: 38)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(app.appInfo.displayName() ?? app.displayName)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundColor(.white)
                                        Text(app.appInfo.bundleIdentifier() ?? "")
                                            .font(.system(size: 12))
                                            .foregroundColor(.white.opacity(0.6))
                                    }
                                    Spacer()
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 12))
                                        .foregroundColor(accentColor)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 11)
                            }
                            .buttonStyle(.plain)
                            if idx < spotlightResults.count - 1 {
                                Divider().padding(.leading, 66)
                            }
                        }
                    }
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .frame(maxHeight: 420)
                Spacer()
            }
            .frame(maxWidth: 440)
            .padding(.horizontal, 20)
            .padding(.top, 20)
        }
        .zIndex(50)
    }

    // MARK: - Sheet Content

    @ViewBuilder
    private func sheetContent(for sheet: ActiveSheet) -> some View {
        switch sheet {
        case .settings:
            sheetHost { LCSettingsView() }
        case .customize:
            LCiOS18CustomizeSheet(onOpenFullSettings: { activeSheet = .settings })
        case .sources:
            sheetHost { LCSourcesView() }
        case .tweaks:
            sheetHost { LCTweaksView() }
        case .appSettings(let app):
            NavigationView {
                LCAppSettingsView(model: app)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(lcUI("done")) { activeSheet = nil }
                        }
                    }
            }
            .navigationViewStyle(.stack)
        }
    }

    @ViewBuilder
    private func sheetHost<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let base = content().onDisappear { sharedModel.selectedTab = .apps }
        if #available(iOS 16.0, *) {
            base.presentationDragIndicator(.visible)
        } else {
            base
        }
    }

    // MARK: - Actions & IPA Install

    private func handleAppTap(_ model: LCAppModel, skipContainerPicker: Bool = false) {
        if !skipContainerPicker && askContainerOnLaunch && model.uiContainers.count > 1 {
            containerPickerApp = model
            containerPickerShow = true
            return
        }
        performLaunch(model)
    }

    private func performLaunch(_ model: LCAppModel, multitaskOverride: Bool? = nil, containerFolderName: String? = nil) {
        let effectiveMultitask: Bool? = {
            if let multitaskOverride { return multitaskOverride }
            if openAsPopup {
                if #available(iOS 16.1, *) { return true }
            }
            return nil
        }()

        Task {
            if model.appInfo.isLocked && !sharedModel.isHiddenAppUnlocked {
                do {
                    if !(try await LCUtils.authenticateUser()) { return }
                } catch {
                    lcShowError(error.localizedDescription)
                    return
                }
            }
            do {
                try await model.runApp(multitask: effectiveMultitask, containerFolderName: containerFolderName)
            } catch {
                lcShowError(error.localizedDescription)
            }
        }
    }

    private func unlockHidden() async {
        do {
            if try await LCUtils.authenticateUser() {
                sharedModel.isHiddenAppUnlocked = true
            }
        } catch {
            lcShowError(error.localizedDescription)
        }
    }

    private func startInstallFromUrl() async {
        guard let urlStr = await installUrlInput.open(), !urlStr.isEmpty else { return }
        await installFromUrl(urlStr: urlStr)
    }

    private func installFromUrl(urlStr: String) async {
        if installProgressVisible { return }
        if sharedModel.multiLCStatus == 2 {
            lcShowError("lc.appList.manageInPrimaryTip".loc)
            return
        }
        guard let installUrl = URL(string: urlStr) else {
            lcShowError("lc.appList.urlInvalidError".loc)
            return
        }
        if installUrl.isFileURL {
            await startInstallApp(installUrl, removeOriginal: false)
            return
        }
        do {
            let fm = FileManager.default
            let dest = fm.temporaryDirectory.appendingPathComponent(installUrl.lastPathComponent)
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try await downloadHelper.download(url: installUrl, to: dest)
            if downloadHelper.cancelled { return }
            await startInstallApp(dest, removeOriginal: true)
        } catch {
            lcShowError(error.localizedDescription)
        }
    }

    private func startInstallApp(_ fileUrl: URL, removeOriginal: Bool = true) async {
        do {
            await MainActor.run { installProgressVisible = true }
            try await installIpaFile(fileUrl)
            if removeOriginal { try? FileManager.default.removeItem(at: fileUrl) }
        } catch {
            await MainActor.run {
                installProgressVisible = false
                lcShowError(error.localizedDescription)
            }
        }
    }

    nonisolated private func decompress(_ path: String, _ destination: String, _ progress: Progress) async -> Int32 {
        extract(path, destination, progress)
    }

    private func installIpaFile(_ url: URL) async throws {
        let fm = FileManager()
        let installProgress = Progress.discreteProgress(totalUnitCount: 100)
        await MainActor.run {
            self.installProgressPercentage = 0.0
            self.installObserver = installProgress.observe(\.fractionCompleted) { p, _ in
                DispatchQueue.main.async { self.installProgressPercentage = Float(p.fractionCompleted) }
            }
        }
        let decompressProgress = Progress.discreteProgress(totalUnitCount: 100)
        installProgress.addChild(decompressProgress, withPendingUnitCount: 80)

        let payloadPath = fm.temporaryDirectory.appendingPathComponent("Payload")
        if fm.fileExists(atPath: payloadPath.path) { try fm.removeItem(at: payloadPath) }

        guard await decompress(url.path, fm.temporaryDirectory.path, decompressProgress) == 0 else {
            throw "lc.appList.urlFileIsNotIpaError".loc
        }

        let payloadContents = try fm.contentsOfDirectory(atPath: payloadPath.path)
        guard let appBundleName = payloadContents.first(where: { $0.hasSuffix(".app") }) else {
            throw "lc.appList.bundleNotFondError".loc
        }

        let appFolderPath = payloadPath.appendingPathComponent(appBundleName)
        guard let newAppInfo = LCAppInfo(bundlePath: appFolderPath.path) else {
            throw "lc.appList.infoPlistCannotReadError".loc
        }

        var appRelativePath = "\(newAppInfo.bundleIdentifier()!.sanitizeNonACSII()).app"
        var outputFolder = LCPath.bundlePath.appendingPathComponent(appRelativePath)
        var appToReplace: LCAppModel? = nil

        var sameBundleIdApp = sharedModel.apps.filter { $0.appInfo.bundleIdentifier() == newAppInfo.bundleIdentifier() }
        if sameBundleIdApp.isEmpty {
            sameBundleIdApp = sharedModel.hiddenApps.filter { $0.appInfo.bundleIdentifier() == newAppInfo.bundleIdentifier() }
            if !sameBundleIdApp.isEmpty && !sharedModel.isHiddenAppUnlocked {
                if !(try await LCUtils.authenticateUser()) {
                    await MainActor.run { self.installProgressVisible = false }
                    return
                }
            }
        }

        if fm.fileExists(atPath: outputFolder.path) || !sameBundleIdApp.isEmpty {
            appRelativePath = "\(newAppInfo.bundleIdentifier()!)_\(Int(CFAbsoluteTimeGetCurrent())).app"
            var opts = [AppReplaceOption(isReplace: false, nameOfFolderToInstall: appRelativePath)]
            for app in sameBundleIdApp {
                opts.append(AppReplaceOption(isReplace: true, nameOfFolderToInstall: app.appInfo.relativeBundlePath, appToReplace: app))
            }
            await MainActor.run { self.installOptions = opts }

            guard let chosen = await installReplaceAlert.open() else {
                await MainActor.run { self.installProgressVisible = false }
                try? fm.removeItem(at: payloadPath)
                return
            }

            outputFolder = (chosen.appToReplace?.uiIsShared == true ? LCPath.lcGroupBundlePath : LCPath.bundlePath)
                .appendingPathComponent(chosen.nameOfFolderToInstall)
            appRelativePath = chosen.nameOfFolderToInstall
            appToReplace = chosen.appToReplace
            if chosen.isReplace { try fm.removeItem(at: outputFolder) }
        }

        try fm.moveItem(at: appFolderPath, to: outputFolder)
        guard let finalNewApp = LCAppInfo(bundlePath: outputFolder.path) else {
            throw "lc.appList.appInfoInitError".loc
        }
        finalNewApp.relativeBundlePath = appRelativePath

        var signError: String? = nil
        var signSuccess = false
        await withUnsafeContinuation { c in
            if appToReplace?.uiDontSign ?? false || LCUtils.appGroupUserDefault.bool(forKey: "LCDontSignApp") {
                finalNewApp.dontSign = true
            }
            finalNewApp.patchExecAndSignIfNeed(completionHandler: { success, error in
                signError = error
                signSuccess = success
                c.resume()
            }, progressHandler: { signProgress in
                if let signProgress { installProgress.addChild(signProgress, withPendingUnitCount: 20) }
            }, forceSign: false)
        }

        if let signError {
            let msg = signSuccess ? "\("lc.appList.signSuccessWithError".loc)\n\n\(signError)" : signError.loc
            await MainActor.run { lcShowError(msg) }
        }

        if let appToReplace {
            LCAppModel.copy(fromApp: appToReplace, toAppInfo: finalNewApp)
        } else {
            finalNewApp.spoofSDKVersion = true
        }
        finalNewApp.installationDate = Date.now

        await MainActor.run {
            let newModel = LCAppModel(appInfo: finalNewApp)
            if let appToReplace {
                if appToReplace.uiIsHidden {
                    sharedModel.hiddenApps.removeAll { $0 == appToReplace }
                    sharedModel.hiddenApps.append(newModel)
                } else {
                    sharedModel.apps.removeAll { $0 == appToReplace }
                    sharedModel.apps.append(newModel)
                }
            } else {
                sharedModel.apps.append(newModel)
            }
            self.selectedAppId = newModel.appInfo.relativeBundlePath ?? newModel.displayName
            self.installProgressVisible = false
        }
    }
}
