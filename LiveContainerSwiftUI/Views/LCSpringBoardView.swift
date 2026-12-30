//
//  LCSpringBoardView.swift
//  LiveContainerSwiftUI
//
//  iOS 18 Home Screen (SpringBoard) rework: full-bleed Light/Dark wallpaper,
//  iOS 18 icon styles (Light / Dark / Tinted), Large Icons mode, jiggle edit
//  mode, container count badges & launch container picker, Spotlight search,
//  floating frosted-glass Dock, IPA installer, and sheet access to Sources,
//  Tweaks, and Settings.
//

import AVFoundation
import Foundation
import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Shared helpers for the reworked UIs (SpringBoard / Dashboard / Pro)

func lcTopViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let active = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    var top = active?.keyWindow?.rootViewController
    while let presented = top?.presentedViewController {
        top = presented
    }
    return top
}

func lcConfirm(title: String, message: String, confirmTitle: String, cancelTitle: String) async -> Bool {
    guard let vc = lcTopViewController() else { return false }
    return await vc.presentConfirmation(
        title: title,
        message: message,
        confirmTitle: confirmTitle,
        cancelTitle: cancelTitle
    ) ?? false
}

func lcShowError(_ message: String) {
    lcTopViewController()?.showError(message)
}

/// Two-step uninstall (confirm → optionally delete data), shared by the new UIs.
@MainActor
func lcUninstallApp(_ model: LCAppModel) async {
    let appInfo = model.appInfo
    let displayName = appInfo.displayName() ?? model.displayName

    let shouldUninstall = await lcConfirm(
        title: "lc.appBanner.confirmUninstallTitle".loc,
        message: "lc.appBanner.confirmUninstallMsg %@".localizeWithFormat(displayName),
        confirmTitle: "lc.appBanner.uninstall".loc,
        cancelTitle: "lc.common.cancel".loc
    )
    guard shouldUninstall else { return }

    var shouldRemoveAppFolders = false
    let containers = appInfo.containers
    if !containers.isEmpty {
        shouldRemoveAppFolders = await lcConfirm(
            title: "lc.appBanner.deleteDataTitle".loc,
            message: "lc.appBanner.deleteDataMsg %@".localizeWithFormat(displayName),
            confirmTitle: "lc.common.delete".loc,
            cancelTitle: "lc.common.no".loc
        )
    }

    do {
        guard let bundlePath = appInfo.bundlePath() else {
            throw CocoaError(.fileNoSuchFile)
        }
        let fileManager = FileManager.default
        try fileManager.removeItem(atPath: bundlePath)

        let sharedModel = DataManager.shared.model
        DispatchQueue.main.async {
            sharedModel.apps.removeAll { $0 == model }
            sharedModel.hiddenApps.removeAll { $0 == model }
        }

        if shouldRemoveAppFolders {
            for container in containers {
                let dataUUID = container.folderName
                try fileManager.removeItem(at: LCPath.dataPath.appendingPathComponent(dataUUID))
                LCUtils.removeAppKeychain(dataUUID: dataUUID)
                sharedModel.appDataFolderNames.removeAll { $0 == dataUUID }
            }
        }
    } catch {
        lcShowError(error.localizedDescription)
    }
}

// MARK: - iOS 18 Accent Palette

enum LCiOS18Accent: String, CaseIterable, Identifiable {
    case cobalt, indigo, emerald, rose, graphite

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .cobalt:   return Color(red: 10/255, green: 132/255, blue: 255/255)
        case .indigo:   return Color(red: 94/255, green: 92/255, blue: 230/255)
        case .emerald:  return Color(red: 48/255, green: 209/255, blue: 88/255)
        case .rose:     return Color(red: 255/255, green: 55/255, blue: 95/255)
        case .graphite: return Color(red: 142/255, green: 142/255, blue: 147/255)
        }
    }
}

// MARK: - iOS 18 Home Screen (SpringBoard)

struct LCSpringBoardView: View {
    enum ActiveSheet: Identifiable {
        case settings
        case customize
        case sources
        case tweaks
        case widgetGallery
        case adjustWidgetMedia(String)
        case appSettings(LCAppModel)

        var id: String {
            switch self {
            case .settings: return "settings"
            case .customize: return "customize"
            case .sources: return "sources"
            case .tweaks: return "tweaks"
            case .widgetGallery: return "widgetGallery"
            case .adjustWidgetMedia(let wid): return "adjust-\(wid)"
            case .appSettings(let app): return "app-\(app.appInfo.relativeBundlePath ?? app.displayName)"
            }
        }
    }

    @EnvironmentObject private var sharedModel: SharedModel
    @EnvironmentObject private var downloadHelper: DownloadHelper
    @ObservedObject private var sortManager = LCAppSortManager.shared
    @ObservedObject private var widgetStore = LCWidgetStore.shared
    @ObservedObject private var folderStore = LCFolderStore.shared
    @ObservedObject private var dockStore = LCDockStore.shared
    @ObservedObject private var bookmarkStore = LCBookmarkStore.shared
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    // iOS 18 Home Screen settings (shared with LCSettingsView)
    @AppStorage("LCiOS18Theme", store: LCUtils.appGroupUserDefault) private var themeSetting: String = "system"
    @AppStorage("LCiOS18Accent", store: LCUtils.appGroupUserDefault) private var accentKey: String = "cobalt"
    @AppStorage("LCiOS18DimWallpaper", store: LCUtils.appGroupUserDefault) private var dimWallpaper: Bool = false
    @AppStorage("LCiOS18ShowSearchBar", store: LCUtils.appGroupUserDefault) private var showSearchBar: Bool = true
    @AppStorage("LCiOS18OpenAsPopup", store: LCUtils.appGroupUserDefault) private var openAsPopup: Bool = false
    @AppStorage("LCiOS18AskContainerOnLaunch", store: LCUtils.appGroupUserDefault) private var askContainerOnLaunch: Bool = true
    @AppStorage("LCiOS18WallpaperType", store: LCUtils.appGroupUserDefault) private var wallpaperType: String = "default"
    @AppStorage("LCiOS18WallpaperFile", store: LCUtils.appGroupUserDefault) private var wallpaperFile: String = ""
    @AppStorage("LCiOS18WallpaperVersion", store: LCUtils.appGroupUserDefault) private var wallpaperVersion: Int = 0
    private func handleQuickBarAction(_ notification: Notification) {
        guard let info = notification.userInfo, let action = info["action"] as? String else { return }
        switch action {
        case "installIPA": choosingIPA = true
        case "sources": activeSheet = .sources
        case "tweaks": activeSheet = .tweaks
        case "settings": activeSheet = .settings
        case "launchApp":
            if let key = info["appKey"] as? String, let app = apps.first(where: { appKey($0) == key }) {
                handleAppTap(app)
            }
        default: break
        }
    }

    @State private var page = 0
    @State private var isEditing = false
    @State private var jigglePhase = false
    @State private var spotlightShow = false
    @State private var searchText = ""
    @State private var activeSheet: ActiveSheet?

    // Brand-new iOS 18 2D free-placement grid store (apps, folders, widgets & GIFs)
    @ObservedObject private var gridStore = LCHomeGridStore.shared
    @ObservedObject private var customIconManager = LCCustomAppIconManager.shared
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) private var darkModeIcon: Bool = false

    // 2D Edit-mode & hold-to-drag state
    private enum QuickMenuTarget {
        case app(LCAppModel)
        case folder(LCFolderItem)
        case widget(LCWidgetItem, LCHomePlacement)
    }

    @State private var draggingItemId: String? = nil
    @State private var dragFingerPos: CGPoint = .zero
    @State private var dragAnchorOffset: CGSize = .zero
    @State private var dragTargetCol: Int = 0
    @State private var dragTargetRow: Int = 0
    @State private var dragTiltAngle: Double = 0
    @State private var lastDragX: CGFloat = 0
    @State private var stackTargetId: String? = nil
    @State private var stackHoverSince: Date? = nil
    @State private var edgeFlipDir: Int = 0
    @State private var edgeFlipSince: Date? = nil
    @State private var lastEdgeFlipAt: Date = .distantPast
    @State private var dragExtraPage: Bool = false
    @State private var quickMenuTarget: QuickMenuTarget? = nil
    @State private var holdMenuItemId: String? = nil
    @State private var holdMenuWorkItem: DispatchWorkItem? = nil

    // Physical phone orientation -> rotates app icons only without rotating the whole page
    @State private var deviceIconAngle: Double = 0

    @State private var expandedFolderId: String?
    @State private var showingFolderRename = false
    @State private var folderRenameDraft = ""
    @State private var renamingFolderId: String?

    // App Library expanded category folder
    @State private var expandedLibraryTitle: String?
    @State private var expandedLibraryApps: [LCAppModel] = []

    // Container picker on launch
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

    // Toast feedback & orientation
    @State private var toastMessage: String?
    @State private var isLandscape: Bool = false
    @State private var screenHeight: CGFloat = UIScreen.main.bounds.height

    private var isDark: Bool {
        switch themeSetting {
        case "dark": return true
        case "light": return false
        default: return systemColorScheme == .dark
        }
    }

    private var preferredScheme: ColorScheme? {
        switch themeSetting {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }

    private var accentColor: Color {
        (LCiOS18Accent(rawValue: accentKey) ?? .cobalt).color
    }

    private var useDarkLabels: Bool {
        !isDark && !dimWallpaper
    }

    /// True on EVERY iPhone (including Plus / Pro Max) when rotated to landscape.
    private var isCompactLandscape: Bool {
        isLandscape && (verticalSizeClass == .compact || screenHeight < 520)
    }

    private var isWideLayout: Bool {
        !isCompactLandscape && (horizontalSizeClass == .regular || isLandscape)
    }

    private var columnCount: Int {
        if isCompactLandscape {
            // Phones in landscape keep 4 cells per row, same as portrait, so a
            // landscape page is roughly the first half of a portrait page and
            // the remainder flows onto the next landscape page (fill-first).
            return 4
        } else if isWideLayout {
            return 6
        } else {
            return 4
        }
    }

    private var iconColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: isCompactLandscape ? 10 : (isWideLayout ? 20 : 12)), count: columnCount)
    }

    @AppStorage("LCiOS18LargeIcons", store: LCUtils.appGroupUserDefault) private var largeIcons: Bool = false

    private var iconDimension: CGFloat {
        if isCompactLandscape {
            return largeIcons ? 58 : 50
        } else if isWideLayout {
            return largeIcons ? 78 : 66
        } else {
            return largeIcons ? 72 : 62
        }
    }

    private func appKey(_ model: LCAppModel) -> String {
        model.appInfo.relativeBundlePath ?? model.bundleIdentifier
    }

    private var apps: [LCAppModel] { sortManager.sortedApps }
    private var hiddenApps: [LCAppModel] { sortManager.sortedHiddenApps }

    private var gridRowCount: Int {
        if isCompactLandscape { return 4 }
        if isWideLayout { return 5 }
        return 6
    }

    private func updateDeviceIconAngle() {
        guard UIDevice.current.userInterfaceIdiom == .phone else {
            deviceIconAngle = 0
            return
        }
        let target: Double
        switch UIDevice.current.orientation {
        case .landscapeLeft:
            target = 90
        case .landscapeRight:
            target = -90
        case .portrait:
            target = 0
        default:
            return
        }
        if target != deviceIconAngle {
            withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                deviceIconAngle = target
            }
        }
    }

    private var homePageCount: Int {
        max(1, gridStore.pageCount + (dragExtraPage ? 1 : 0))
    }

    private var pageCount: Int { homePageCount + 1 }

    private func syncGrid() {
        gridStore.sync(
            apps: apps,
            folders: folderStore.folders,
            widgets: widgetStore.widgets,
            cols: columnCount,
            rows: gridRowCount
        )
    }

    private var spotlightResults: [LCAppModel] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return apps }
        return apps.filter {
            ($0.appInfo.displayName() ?? $0.displayName).localizedCaseInsensitiveContains(q) ||
            ($0.appInfo.bundleIdentifier() ?? "").localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        ZStack {
            wallpaperLayer

            VStack(spacing: 0) {
                topBar

                if isLandscape {
                    HStack(spacing: 0) {
                        if page < homePageCount {
                            leftLandscapeDock
                                .transition(.move(edge: .leading).combined(with: .opacity))
                        }

                        TabView(selection: $page) {
                            ForEach(0..<pageCount, id: \.self) { index in
                                Group {
                                    if index < homePageCount {
                                        homeGridPage(pageIndex: index)
                                    } else {
                                        appLibraryPage
                                    }
                                }
                                .tag(index)
                            }
                        }
                        .tabViewStyle(.page(indexDisplayMode: .never))
                    }
                    .animation(.easeOut(duration: 0.22), value: page)
                } else {
                    ZStack(alignment: .bottom) {
                        TabView(selection: $page) {
                            ForEach(0..<pageCount, id: \.self) { index in
                                Group {
                                    if index < homePageCount {
                                        homeGridPage(pageIndex: index)
                                    } else {
                                        appLibraryPage
                                    }
                                }
                                .tag(index)
                            }
                        }
                        .tabViewStyle(.page(indexDisplayMode: .never))

                        bottomArea
                            .opacity(page < homePageCount ? 1 : 0)
                            .offset(y: page < homePageCount ? 0 : 28)
                            .allowsHitTesting(page < homePageCount)
                            .animation(.easeOut(duration: 0.22), value: page)
                    }
                }
            }

            if let folderTitle = expandedLibraryTitle {
                expandedLibraryOverlay(title: folderTitle, folderApps: expandedLibraryApps)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.55).combined(with: .opacity),
                        removal: .scale(scale: 0.7).combined(with: .opacity)))
                    .zIndex(45)
            }

            if let target = quickMenuTarget {
                quickActionMenuOverlay(target)
                    .transition(.opacity)
                    .zIndex(70)
            }

            if spotlightShow {
                spotlightOverlay
                    .transition(.opacity)
            }

            if let toastMessage {
                VStack {
                    Text(toastMessage)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.primary)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(.ultraThinMaterial, in: Capsule())
                        .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
                        .padding(.top, 10)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(90)
            }
        }
        .onAppear {
            syncGrid()
            updateDeviceIconAngle()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            updateDeviceIconAngle()
        }
        .onChange(of: page) { _ in
            holdMenuWorkItem?.cancel()
            holdMenuWorkItem = nil
            holdMenuItemId = nil
        }
        .onChange(of: isEditing) { _ in
            holdMenuWorkItem?.cancel()
            holdMenuWorkItem = nil
            holdMenuItemId = nil
        }
        .onChange(of: apps.count) { _ in
            syncGrid()
        }
        .onChange(of: folderStore.folders) { _ in
            syncGrid()
        }
        .onChange(of: widgetStore.widgets) { _ in
            syncGrid()
        }
        .onChange(of: isLandscape) { _ in
            syncGrid()
        }
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        screenHeight = geo.size.height
                        isLandscape = geo.size.width > geo.size.height
                        syncGrid()
                    }
                    .onChange(of: geo.size) { newSize in
                        screenHeight = newSize.height
                        let landscape = newSize.width > newSize.height
                        if landscape != isLandscape {
                            isLandscape = landscape
                        }
                    }
            }
        }
        .accentColor(accentColor)
        .preferredColorScheme(preferredScheme)
        .sheet(item: $activeSheet) { sheet in
            sheetContent(for: sheet)
                .accentColor(accentColor)
                .preferredColorScheme(preferredScheme)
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
        .onChange(of: pageCount) { newCount in
            if page >= newCount {
                page = max(0, newCount - 1)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .lcQuickBarAction)) { notification in
            handleQuickBarAction(notification)
        }
        .onChange(of: isEditing) { editing in
            if editing {
                withAnimation(.easeInOut(duration: 0.14).repeatForever(autoreverses: true)) {
                    jigglePhase = true
                }
            } else {
                withAnimation(.easeOut(duration: 0.12)) {
                    jigglePhase = false
                }
            }
        }
        .onChange(of: sharedModel.selectedTab) { tab in
            switch tab {
            case .sources:
                if sharedModel.multiLCStatus != 2 {
                    activeSheet = .sources
                }
            case .tweaks:
                if sharedModel.multiLCStatus != 2 {
                    activeSheet = .tweaks
                }
            case .settings:
                activeSheet = .settings
            case .apps:
                break
            }
        }
        .onChange(of: sharedModel.deepLink) { url in
            guard let url else { return }
            handleDeepLink(url)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.InstallAppNotification)) { obj in
            if let dict = obj.object as? [String: Any], let installUrl = dict["url"] as? URL {
                activeSheet = nil
                Task { await installFromUrl(urlStr: installUrl.absoluteString) }
            }
        }
        .alert(lcUI("rename_folder"), isPresented: $showingFolderRename) {
            TextField(lcUI("folder_name"), text: $folderRenameDraft)
            Button(lcUI("done")) {
                if let folderId = renamingFolderId {
                    folderStore.renameFolder(id: folderId, name: folderRenameDraft)
                    if expandedFolderId == folderId {
                        expandedLibraryTitle = folderStore.folder(id: folderId)?.name
                    }
                }
                renamingFolderId = nil
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                renamingFolderId = nil
            }
        }
    }

    // MARK: - Wallpaper (Isolated Equatable Backdrop — Zero Flicker & Zero Edit Lag)

    private var wallpaperLayer: some View {
        LCWallpaperBackdropView(
            isDark: isDark,
            dimWallpaper: dimWallpaper,
            wallpaperType: wallpaperType,
            wallpaperFile: wallpaperFile,
            wallpaperVersion: wallpaperVersion
        )
        .equatable()
    }

    // MARK: - Top Bar (iPhone Edit Mode: + Widget & Done, plus Install Progress)

    @ViewBuilder
    private var topBar: some View {
        if isEditing || installProgressVisible {
            HStack(spacing: 12) {
                if isEditing {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        activeSheet = .widgetGallery
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus")
                                .font(.system(size: 13, weight: .bold))
                            Text(lcUI("add_widget"))
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundColor(useDarkLabels ? Color(red: 15/255, green: 23/255, blue: 42/255) : .white)
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay {
                            Capsule()
                                .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5)
                        }
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            isEditing = false
                        }
                    } label: {
                        Text(lcUI("done"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(useDarkLabels ? Color(red: 15/255, green: 23/255, blue: 42/255) : .white)
                            .padding(.horizontal, 16)
                            .frame(height: 32)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay {
                                Capsule()
                                    .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5)
                            }
                    }
                    .buttonStyle(.plain)
                } else if installProgressVisible {
                    HStack(spacing: 10) {
                        ProgressView()
                            .scaleEffect(0.85)
                        Text("\(lcUI("installing_ipa")) \(Int(installProgressPercentage * 100))%")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.primary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 4)
            .transition(.opacity)
        }
    }

    // MARK: - Brand-New iOS 18 2D Free-Placement Home Grid Page

    private func gridCellRect(
        col: Int,
        row: Int,
        colSpan: Int,
        rowSpan: Int,
        padX: CGFloat,
        padTop: CGFloat,
        cellW: CGFloat,
        cellH: CGFloat,
        colGap: CGFloat,
        rowGap: CGFloat
    ) -> CGRect {
        let x = padX + CGFloat(col) * (cellW + colGap)
        let y = padTop + CGFloat(row) * (cellH + rowGap)
        let w = CGFloat(colSpan) * cellW + CGFloat(max(0, colSpan - 1)) * colGap
        let h = CGFloat(rowSpan) * cellH + CGFloat(max(0, rowSpan - 1)) * rowGap
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private func homeGridPage(pageIndex: Int) -> some View {
        let cols = columnCount
        let rows = gridRowCount
        let padX: CGFloat = isWideLayout ? 32 : 18
        let padTop: CGFloat = isCompactLandscape ? 6 : 10
        let padBottom: CGFloat = isLandscape ? 8 : 158
        let colGap: CGFloat = isCompactLandscape ? 10 : (isWideLayout ? 18 : 12)
        let rowGap: CGFloat = isCompactLandscape ? 8 : (isWideLayout ? 14 : 10)
        let coordSpace = "lcGridPage-\(pageIndex)"

        let appByKey = Dictionary(apps.map { (appKey($0), $0) }, uniquingKeysWith: { first, _ in first })
        let folderById = Dictionary(folderStore.folders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let widgetById = Dictionary(widgetStore.widgets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let pagePlacements = gridStore.placements(onPage: pageIndex)

        return GeometryReader { geo in
            let gridW = max(1, geo.size.width - padX * 2)
            let gridH = max(1, geo.size.height - padTop - padBottom)
            let cellW = max(44, (gridW - colGap * CGFloat(max(0, cols - 1))) / CGFloat(max(1, cols)))
            let cellH = max(56, (gridH - rowGap * CGFloat(max(0, rows - 1))) / CGFloat(max(1, rows)))

            ZStack(alignment: .topLeading) {
                // Full-page tap / long-press backdrop for entering & exiting Edit Mode
                Color.clear
                    .contentShape(Rectangle())
                    .onLongPressGesture(minimumDuration: 0.45) {
                        if !isEditing {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                isEditing = true
                            }
                        }
                    }
                    .onTapGesture {
                        if isEditing {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                isEditing = false
                            }
                        }
                    }

                // All placed items (apps, folders, small 2x2 & medium 4x2 widgets/GIFs)
                ForEach(pagePlacements) { placement in
                    let rect = gridCellRect(col: placement.col, row: placement.row, colSpan: placement.colSpan, rowSpan: placement.rowSpan, padX: padX, padTop: padTop, cellW: cellW, cellH: cellH, colGap: colGap, rowGap: rowGap)
                    let isDragged = (draggingItemId == placement.id)
                    let posX = isDragged ? (dragFingerPos.x + dragAnchorOffset.width) : rect.midX
                    let posY = isDragged ? (dragFingerPos.y + dragAnchorOffset.height) : rect.midY
                    let hashIdx = abs(placement.id.hashValue)
                    // Match 2x2 (1:1 square) and 4x2 (2:1) widget aspect ratio cleanly with LCMediaWidgetAdjustView
                    let widgetExactH: CGFloat = placement.colSpan <= 2
                        ? min(rect.height, rect.width)
                        : min(rect.height, rect.width * 0.5)

                    Group {
                        if let wid = placement.widgetId, let widget = widgetById[wid] {
                            let angle: Double = isEditing ? (hashIdx.isMultiple(of: 2) ? (jigglePhase ? 0.9 : -0.9) : (jigglePhase ? -0.9 : 0.9)) : 0
                            homeWidget(widget, placement: placement, jiggleAngle: angle, exactHeight: widgetExactH)
                        } else if let fid = placement.folderId, let folder = folderById[fid] {
                            folderTile(folder, index: hashIdx)
                        } else if let ak = placement.appKey, let app = appByKey[ak] {
                            appTile(app, index: hashIdx, enableContextMenu: false)
                        }
                    }
                    .frame(width: rect.width, height: placement.isWidget ? widgetExactH : rect.height)
                    // Rigidly bond icon + label as a single layer so they NEVER split apart during drag!
                    .compositingGroup()
                    .scaleEffect(isDragged ? 1.09 : (stackTargetId == placement.id ? 1.12 : 1.0))
                    .rotationEffect(.degrees(isDragged ? dragTiltAngle : 0))
                    .shadow(color: isDragged ? .black.opacity(0.40) : .clear, radius: isDragged ? 18 : 0, y: isDragged ? 10 : 0)
                    .position(x: posX, y: posY)
                    // Apps/folders always sit above widgets so an app can never be hidden under a GIF widget
                    .zIndex(isDragged ? 100 : (placement.isWidget ? 1 : 2))
                    // Disable ALL inherited SwiftUI transactions on the actively dragged item so icon+label track 1:1 with zero detachment;
                    // non-dragged items smoothly spring-glide out of the way.
                    .transaction { tx in
                        if isDragged {
                            tx.animation = nil
                        }
                    }
                    .animation(isDragged ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: placement)
                    .animation(.spring(response: 0.22, dampingFraction: 0.78), value: stackTargetId)
                    .lcGridDrag(
                        enabled: isEditing,
                        gesture: DragGesture(minimumDistance: 4, coordinateSpace: .named(coordSpace))
                            .onChanged { value in
                                handleGridDragChanged(
                                    placementId: placement.id,
                                    rect: rect,
                                    value: value,
                                    pageIndex: pageIndex,
                                    pageWidth: geo.size.width,
                                    padX: padX,
                                    padTop: padTop,
                                    cellW: cellW,
                                    cellH: cellH,
                                    colGap: colGap,
                                    rowGap: rowGap,
                                    cols: cols,
                                    rows: rows
                                )
                            }
                            .onEnded { _ in
                                guard draggingItemId == placement.id else { return }
                                handleGridDragEnded(
                                    placementId: placement.id,
                                    pageIndex: pageIndex,
                                    cols: cols,
                                    rows: rows
                                )
                            }
                    )
                    .lcHoldToDrag(
                        enabled: !isEditing,
                        gesture: LongPressGesture(minimumDuration: 0.20)
                            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(coordSpace)))
                            .onChanged { phase in
                                switch phase {
                                case .second(true, nil):
                                    // 0.20s hold reached: lock page scroll & arm stationary quick action menu (0.45s total)
                                    if holdMenuItemId != placement.id && draggingItemId == nil && quickMenuTarget == nil {
                                        holdMenuWorkItem?.cancel()
                                        holdMenuItemId = placement.id
                                        let work = DispatchWorkItem {
                                            guard holdMenuItemId == placement.id,
                                                  draggingItemId == nil,
                                                  !isEditing,
                                                  quickMenuTarget == nil else { return }
                                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                            holdMenuItemId = nil
                                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                                if let wid = placement.widgetId, let widget = widgetById[wid] {
                                                    quickMenuTarget = .widget(widget, placement)
                                                } else if let fid = placement.folderId, let folder = folderById[fid] {
                                                    quickMenuTarget = .folder(folder)
                                                } else if let ak = placement.appKey, let app = appByKey[ak] {
                                                    quickMenuTarget = .app(app)
                                                }
                                            }
                                        }
                                        holdMenuWorkItem = work
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
                                    }
                                case .second(true, let dragValue?):
                                    guard quickMenuTarget == nil else { return }
                                    let dist = hypot(dragValue.translation.width, dragValue.translation.height)
                                    if draggingItemId == placement.id || dist >= 6 {
                                        // Finger moved -> cancel quick menu timer and drag icon + label together immediately
                                        holdMenuWorkItem?.cancel()
                                        holdMenuWorkItem = nil
                                        holdMenuItemId = nil
                                        handleGridDragChanged(
                                            placementId: placement.id,
                                            rect: rect,
                                            value: dragValue,
                                            pageIndex: pageIndex,
                                            pageWidth: geo.size.width,
                                            padX: padX,
                                            padTop: padTop,
                                            cellW: cellW,
                                            cellH: cellH,
                                            colGap: colGap,
                                            rowGap: rowGap,
                                            cols: cols,
                                            rows: rows
                                        )
                                    }
                                default:
                                    break
                                }
                            }
                            .onEnded { phase in
                                holdMenuWorkItem?.cancel()
                                holdMenuWorkItem = nil
                                holdMenuItemId = nil
                                if case .second(true, _) = phase, draggingItemId == placement.id {
                                    handleGridDragEnded(
                                        placementId: placement.id,
                                        pageIndex: pageIndex,
                                        cols: cols,
                                        rows: rows
                                    )
                                }
                            }
                    )
                }
            }
            .background(LCPageScrollLockView(isLocked: draggingItemId != nil || holdMenuItemId != nil))
            .coordinateSpace(name: coordSpace)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: isLandscape ? 1100 : 900)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func handleGridDragChanged(
        placementId: String,
        rect: CGRect,
        value: DragGesture.Value,
        pageIndex: Int,
        pageWidth: CGFloat,
        padX: CGFloat,
        padTop: CGFloat,
        cellW: CGFloat,
        cellH: CGFloat,
        colGap: CGFloat,
        rowGap: CGFloat,
        cols: Int,
        rows: Int
    ) {
        guard let placement = gridStore.placement(id: placementId) else { return }

        if draggingItemId != placement.id {
            draggingItemId = placement.id
            dragAnchorOffset = CGSize(
                width: rect.midX - value.startLocation.x,
                height: rect.midY - value.startLocation.y
            )
            dragTargetCol = placement.col
            dragTargetRow = placement.row
            lastDragX = value.location.x
            dragTiltAngle = 0
            stackTargetId = nil
            stackHoverSince = nil
            edgeFlipDir = 0
            edgeFlipSince = nil
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }

        // Subtle banking tilt proportional to horizontal glide speed
        let dx = value.location.x - lastDragX
        lastDragX = value.location.x
        let targetTilt = Double(min(max(dx * 0.30, -5.0), 5.0))
        dragTiltAngle = dragTiltAngle * 0.70 + targetTilt * 0.30

        dragFingerPos = value.location
        let itemCenterX = value.location.x + dragAnchorOffset.width
        let itemCenterY = value.location.y + dragAnchorOffset.height

        // Smooth edge-drag page flip (0.50s hold + 0.75s cooldown prevents jitter)
        let edgeZone: CGFloat = 30
        let now = Date()
        let canFlip = now.timeIntervalSince(lastEdgeFlipAt) >= 0.75
        if canFlip && value.location.x > pageWidth - edgeZone {
            if edgeFlipDir != 1 {
                edgeFlipDir = 1
                edgeFlipSince = now
            } else if let since = edgeFlipSince, now.timeIntervalSince(since) >= 0.50 {
                let nextPage = pageIndex + 1
                if nextPage >= gridStore.pageCount {
                    dragExtraPage = true
                }
                lastEdgeFlipAt = now
                edgeFlipDir = 0
                edgeFlipSince = nil
                let targetCol = 0
                let targetRow = min(max(0, dragTargetRow), max(0, rows - placement.rowSpan))
                withAnimation(.easeInOut(duration: 0.28)) {
                    gridStore.move(id: placement.id, toPage: nextPage, col: targetCol, row: targetRow, cols: cols, rows: rows, persist: true)
                    page = nextPage
                }
                draggingItemId = nil
                dragTiltAngle = 0
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                return
            }
        } else if canFlip && value.location.x < edgeZone && pageIndex > 0 {
            if edgeFlipDir != -1 {
                edgeFlipDir = -1
                edgeFlipSince = now
            } else if let since = edgeFlipSince, now.timeIntervalSince(since) >= 0.50 {
                let prevPage = pageIndex - 1
                lastEdgeFlipAt = now
                edgeFlipDir = 0
                edgeFlipSince = nil
                let targetCol = max(0, cols - placement.colSpan)
                let targetRow = min(max(0, dragTargetRow), max(0, rows - placement.rowSpan))
                withAnimation(.easeInOut(duration: 0.28)) {
                    gridStore.move(id: placement.id, toPage: prevPage, col: targetCol, row: targetRow, cols: cols, rows: rows, persist: true)
                    page = prevPage
                }
                draggingItemId = nil
                dragTiltAngle = 0
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                return
            }
        } else {
            edgeFlipDir = 0
            edgeFlipSince = nil
        }

        // Convert lifted item's top-left corner to continuous 2D grid coordinates
        let stepX = max(1, cellW + colGap)
        let stepY = max(1, cellH + rowGap)
        let topLeftX = itemCenterX - rect.width / 2
        let topLeftY = itemCenterY - rect.height / 2
        let floatCol = (topLeftX - padX) / stepX
        let floatRow = (topLeftY - padTop) / stepY

        // Hysteresis deadzone (18%) prevents rapid vertical/horizontal jitter at cell boundaries
        let hysteresis: CGFloat = 0.18
        var nextCol = placement.col
        if floatCol > CGFloat(placement.col) + 0.5 + hysteresis {
            nextCol = Int(round(floatCol))
        } else if floatCol < CGFloat(placement.col) - 0.5 - hysteresis {
            nextCol = Int(round(floatCol))
        }
        var nextRow = placement.row
        if floatRow > CGFloat(placement.row) + 0.5 + hysteresis {
            nextRow = Int(round(floatRow))
        } else if floatRow < CGFloat(placement.row) - 0.5 - hysteresis {
            nextRow = Int(round(floatRow))
        }

        let clampedCol = min(max(0, nextCol), max(0, cols - placement.colSpan))
        let clampedRow = min(max(0, nextRow), max(0, rows - placement.rowSpan))

        // For 1x1 apps, check if the user is hovering directly over the center of another 1x1 app or folder to stack
        if placement.isApp {
            let hoverCol = min(max(0, Int(round(floatCol))), max(0, cols - 1))
            let hoverRow = min(max(0, Int(round(floatRow))), max(0, rows - 1))
            let cellCenterX = padX + CGFloat(hoverCol) * stepX + cellW / 2
            let cellCenterY = padTop + CGFloat(hoverRow) * stepY + cellH / 2
            let nearCenter = abs(itemCenterX - cellCenterX) < cellW * 0.28 && abs(itemCenterY - cellCenterY) < cellH * 0.28

            if nearCenter,
               let target = gridStore.itemAt(page: pageIndex, col: hoverCol, row: hoverRow, excluding: placement.id),
               (target.isApp || target.isFolder) {
                if stackTargetId != target.id {
                    stackTargetId = target.id
                    stackHoverSince = Date()
                    UISelectionFeedbackGenerator().selectionChanged()
                }
                dragTargetCol = hoverCol
                dragTargetRow = hoverRow
                return
            }
        }

        if stackTargetId != nil {
            stackTargetId = nil
            stackHoverSince = nil
        }

        // Live 2D reflow with smooth braking deceleration
        if clampedCol != placement.col || clampedRow != placement.row {
            dragTargetCol = clampedCol
            dragTargetRow = clampedRow
            withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
                gridStore.move(
                    id: placement.id,
                    toPage: pageIndex,
                    col: clampedCol,
                    row: clampedRow,
                    cols: cols,
                    rows: rows,
                    persist: false
                )
            }
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    private func handleGridDragEnded(
        placementId: String,
        pageIndex: Int,
        cols: Int,
        rows: Int
    ) {
        let hoveredStackId = stackTargetId
        let held = stackHoverSince.map { Date().timeIntervalSince($0) } ?? 0
        let livePlacement = gridStore.placement(id: placementId)

        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            draggingItemId = nil
            dragTiltAngle = 0
            stackTargetId = nil
            stackHoverSince = nil
            edgeFlipDir = 0
            edgeFlipSince = nil
            dragExtraPage = false
        }

        guard let placement = livePlacement else { return }

        // Stack into folder if a 1x1 app was held over another 1x1 app or dropped onto a folder
        if let draggedAppKey = placement.appKey,
           let targetId = hoveredStackId {
            if targetId.hasPrefix("folder:") {
                let fid = String(targetId.dropFirst(7))
                if let folder = folderStore.folder(id: fid),
                   let first = folderStore.resolvedApps(in: folder, from: apps).first {
                    stackDraggedApp(draggedAppKey, ontoKey: appKey(first))
                    syncGrid()
                    return
                }
            } else if targetId.hasPrefix("app:"), held >= 0.35 {
                let targetAppKey = String(targetId.dropFirst(4))
                if targetAppKey != draggedAppKey {
                    stackDraggedApp(draggedAppKey, ontoKey: targetAppKey)
                    syncGrid()
                    return
                }
            }
        }

        withAnimation(.spring(response: 0.38, dampingFraction: 0.88)) {
            gridStore.move(
                id: placement.id,
                toPage: placement.page,
                col: placement.col,
                row: placement.row,
                cols: cols,
                rows: rows,
                persist: true
            )
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    @ViewBuilder
    private func homeWidget(_ w: LCWidgetItem, placement: LCHomePlacement, jiggleAngle angle: Double, exactHeight: CGFloat) -> some View {
        LCHomeWidgetView(
            item: w,
            isEditing: isEditing,
            jiggleAngle: angle,
            exactHeight: exactHeight,
            onRemove: {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                    widgetStore.removeWidget(id: w.id)
                }
            }
        )
    }

    // MARK: - Custom iOS 18 Quick Action Menu (Replaces UIKit .contextMenu on Home Grid)

    private func dismissQuickMenu() {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
            quickMenuTarget = nil
        }
    }

    private func quickMenuRow(
        title: String,
        systemImage: String,
        destructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            dismissQuickMenu()
            action()
        } label: {
            HStack(spacing: 12) {
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(destructive ? .red : .primary)
                    .lineLimit(1)
                Spacer(minLength: 10)
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(destructive ? .red : .primary.opacity(0.82))
                    .frame(width: 22)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func quickActionMenuOverlay(_ target: QuickMenuTarget) -> some View {
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture {
                    dismissQuickMenu()
                }

            VStack(spacing: 12) {
                quickMenuHeader(target)

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        switch target {
                        case .app(let model):
                            quickMenuAppActions(model)
                        case .folder(let folder):
                            quickMenuFolderActions(folder)
                        case .widget(let widget, let placement):
                            quickMenuWidgetActions(widget, placement: placement)
                        }
                    }
                }
                .frame(maxHeight: 380)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.6)
                }
                .shadow(color: .black.opacity(0.32), radius: 24, y: 12)
            }
            .frame(width: 268)
            .padding(.horizontal, 20)
            .transition(.scale(scale: 0.92).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private func quickMenuHeader(_ target: QuickMenuTarget) -> some View {
        switch target {
        case .app(let model):
            HStack(spacing: 12) {
                styledAppIcon(model, size: 46, applyShadow: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.appInfo.displayName() ?? model.displayName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text(model.bundleIdentifier)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.6)
            }
        case .folder(let folder):
            HStack(spacing: 10) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(accentColor)
                Text(folder.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.6)
            }
        case .widget(let widget, _):
            HStack(spacing: 10) {
                Image(systemName: widget.kind == .media ? "photo.on.rectangle.angled" : "square.grid.2x2")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(accentColor)
                Text(widget.kind.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.6)
            }
        }
    }

    @ViewBuilder
    private func quickMenuAppActions(_ model: LCAppModel) -> some View {
        quickMenuRow(title: "lc.appBanner.run".loc, systemImage: "play.fill") {
            handleAppTap(model, skipContainerPicker: true)
        }
        if #available(iOS 16.1, *) {
            Divider().padding(.leading, 16)
            quickMenuRow(title: "lc.appBanner.multitask".loc, systemImage: "rectangle.on.rectangle") {
                performLaunch(model, multitaskOverride: true)
            }
        }
        Divider().padding(.leading, 16)
        quickMenuRow(title: "lc.tabView.settings".loc, systemImage: "gearshape") {
            activeSheet = .appSettings(model)
        }
        Divider().padding(.leading, 16)
        quickMenuRow(title: "lc.appBanner.openDataFolder".loc, systemImage: "folder") {
            openDataFolder(model)
        }
        Divider().padding(.leading, 16)
        quickMenuRow(title: lcUI("edit_home_screen"), systemImage: "square.grid.2x2") {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                isEditing = true
            }
        }
        Divider().padding(.leading, 16)
        quickMenuRow(title: "Đổi icon (Ảnh / GIF / Video)", systemImage: "photo.on.rectangle.angled") {
            LCCustomAppIconPickerPresenter.shared.presentPicker(for: appKey(model))
        }
        if customIconManager.entry(for: appKey(model)) != nil {
            Divider().padding(.leading, 16)
            quickMenuRow(title: "Khôi phục icon gốc", systemImage: "arrow.counterclockwise", destructive: true) {
                customIconManager.removeCustomIcon(for: appKey(model))
            }
        }
        Divider().padding(.leading, 16)
        if dockStore.contains(model, in: apps) {
            quickMenuRow(title: lcUI("remove_from_dock"), systemImage: "minus.rectangle", destructive: true) {
                dockStore.remove(model, from: apps)
            }
        } else {
            quickMenuRow(title: lcUI("add_to_dock"), systemImage: "plus.rectangle.on.rectangle") {
                if dockStore.dockApps(from: apps).count >= LCDockStore.maxDockApps {
                    showToast(lcUI("dock_full"))
                } else {
                    dockStore.add(model, from: apps)
                }
            }
        }
        Divider().padding(.leading, 16)
        if bookmarkStore.contains(model) {
            quickMenuRow(title: lcUI("remove_bookmark"), systemImage: "bookmark.slash") {
                bookmarkStore.toggle(model)
            }
        } else {
            quickMenuRow(title: lcUI("bookmark_app"), systemImage: "bookmark") {
                bookmarkStore.toggle(model)
            }
        }
        if let containingFolder = folderStore.folder(containing: appKey(model)) {
            Divider().padding(.leading, 16)
            quickMenuRow(title: lcUI("remove_from_folder"), systemImage: "folder.badge.minus", destructive: true) {
                folderStore.removeApp(key: appKey(model))
                if expandedFolderId == containingFolder.id {
                    if let updated = folderStore.folder(id: containingFolder.id) {
                        expandedLibraryApps = folderStore.resolvedApps(in: updated, from: apps)
                        expandedLibraryTitle = updated.name
                    } else {
                        expandedFolderId = nil
                        expandedLibraryTitle = nil
                        expandedLibraryApps = []
                    }
                }
            }
        }
        Divider().padding(.leading, 16)
        quickMenuRow(title: "lc.appBanner.uninstall".loc, systemImage: "trash", destructive: true) {
            Task { await lcUninstallApp(model) }
        }
    }

    @ViewBuilder
    private func quickMenuFolderActions(_ folder: LCFolderItem) -> some View {
        quickMenuRow(title: lcUI("rename_folder"), systemImage: "pencil") {
            startRenameFolder(folder)
        }
        Divider().padding(.leading, 16)
        quickMenuRow(title: lcUI("edit_home_screen"), systemImage: "square.grid.2x2") {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                isEditing = true
            }
        }
        Divider().padding(.leading, 16)
        quickMenuRow(title: lcUI("delete_folder"), systemImage: "trash", destructive: true) {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                folderStore.deleteFolder(id: folder.id)
            }
        }
    }

    @ViewBuilder
    private func quickMenuWidgetActions(_ w: LCWidgetItem, placement: LCHomePlacement) -> some View {
        if w.kind == .media {
            quickMenuRow(title: lcUI("widget_pick_media"), systemImage: "photo.on.rectangle.angled") {
                LCWidgetMediaPickerPresenter.shared.presentPicker(for: w.id)
            }
            Divider().padding(.leading, 16)
            quickMenuRow(title: lcUI("widget_adjust_media"), systemImage: "crop") {
                activeSheet = .adjustWidgetMedia(w.id)
            }
            Divider().padding(.leading, 16)
        }
        quickMenuRow(title: lcUI("move_up"), systemImage: "arrow.up") {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                gridStore.move(
                    id: placement.id,
                    toPage: placement.page,
                    col: placement.col,
                    row: max(0, placement.row - 1),
                    cols: columnCount,
                    rows: gridRowCount,
                    persist: true
                )
            }
        }
        Divider().padding(.leading, 16)
        quickMenuRow(title: lcUI("move_down"), systemImage: "arrow.down") {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                gridStore.move(
                    id: placement.id,
                    toPage: placement.page,
                    col: placement.col,
                    row: min(max(0, gridRowCount - placement.rowSpan), placement.row + 1),
                    cols: columnCount,
                    rows: gridRowCount,
                    persist: true
                )
            }
        }
        Divider().padding(.leading, 16)
        quickMenuRow(title: lcUI("edit_home_screen"), systemImage: "square.grid.2x2") {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                isEditing = true
            }
        }
        Divider().padding(.leading, 16)
        quickMenuRow(title: "lc.common.delete".loc, systemImage: "trash", destructive: true) {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                widgetStore.removeWidget(id: w.id)
            }
        }
    }

    // MARK: - iPhone-Style App Library Page (with Blurred Hidden Apps Folder)

    private struct LibraryCategory: Identifiable {
        let id: String
        let title: String
        let apps: [LCAppModel]
    }

    private var libraryCategories: [LibraryCategory] {
        var list: [LibraryCategory] = []
        let recent = Array(apps.sorted { ($0.appInfo.installationDate ?? .distantPast) > ($1.appInfo.installationDate ?? .distantPast) }.prefix(8))
        if !recent.isEmpty {
            list.append(LibraryCategory(id: "recent", title: lcUI("cat_recently_added"), apps: recent))
        }
        let gamesJit = apps.filter { $0.uiIsJITNeeded || $0.uiIs32bit }
        if !gamesJit.isEmpty {
            list.append(LibraryCategory(id: "jit", title: lcUI("cat_games_jit"), apps: gamesJit))
        }
        let shared = apps.filter { $0.appInfo.isShared }
        if !shared.isEmpty {
            list.append(LibraryCategory(id: "shared", title: lcUI("cat_shared"), apps: shared))
        }
        list.append(LibraryCategory(id: "all", title: lcUI("cat_all_apps"), apps: apps))
        return list
    }

    private var appLibraryPage: some View {
        let colCount = isLandscape ? 4 : 2
        let colSpacing: CGFloat = isLandscape ? 14 : 18
        let folderColumns = Array(repeating: GridItem(.flexible(), spacing: colSpacing), count: colCount)

        return ScrollView(showsIndicators: false) {
            VStack(spacing: isLandscape ? 12 : 18) {
                // App Library Search Bar
                Button {
                    withAnimation(.easeOut(duration: 0.2)) {
                        spotlightShow = true
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: isLandscape ? 13.5 : 15, weight: .semibold))
                        Text(lcUI("app_library_search"))
                            .font(.system(size: isLandscape ? 14 : 16, weight: .medium))
                    }
                    .foregroundColor(useDarkLabels ? Color(red: 15/255, green: 23/255, blue: 42/255).opacity(0.75) : .white.opacity(0.82))
                    .frame(maxWidth: isLandscape ? 420 : .infinity)
                    .frame(height: isLandscape ? 36 : 44)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: isLandscape ? 12 : 16, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: isLandscape ? 12 : 16, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.5)
                    }
                }
                .buttonStyle(.plain)
                .padding(.top, isLandscape ? 6 : 12)

                // Category Folders + Hidden Folder (just like iPhone App Library)
                LazyVGrid(columns: folderColumns, spacing: isLandscape ? 14 : 20) {
                    ForEach(libraryCategories) { category in
                        libraryFolderCard(title: category.title, folderApps: category.apps)
                    }

                    // Dedicated Hidden Folder inside App Library
                    hiddenLibraryFolderCard
                }
            }
            .padding(.horizontal, isLandscape ? 24 : (isWideLayout ? 32 : 20))
            .padding(.bottom, isLandscape ? 18 : 36)
            .frame(maxWidth: isLandscape ? 820 : 700)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func libraryFolderCell(_ folderApps: [LCAppModel], index: Int, size: CGFloat) -> some View {
        if index < folderApps.count {
            styledAppIcon(folderApps[index], size: size)
                .onTapGesture {
                    handleAppTap(folderApps[index])
                }
        } else {
            RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .frame(width: size, height: size)
        }
    }

    private func libraryFolderCard(title: String, folderApps: [LCAppModel]) -> some View {
        let topFour = Array(folderApps.prefix(4))
        return VStack(spacing: 8) {
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                    expandedLibraryTitle = title
                    expandedLibraryApps = folderApps
                }
            } label: {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        GeometryReader { geo in
                            let side = min(geo.size.width, geo.size.height)
                            let pad: CGFloat = 14
                            let gap: CGFloat = 10
                            let cell = max(24, floor((side - pad * 2 - gap) / 2))
                            VStack(spacing: gap) {
                                HStack(spacing: gap) {
                                    libraryFolderCell(topFour, index: 0, size: cell)
                                    libraryFolderCell(topFour, index: 1, size: cell)
                                }
                                HStack(spacing: gap) {
                                    libraryFolderCell(topFour, index: 2, size: cell)
                                    libraryFolderCell(topFour, index: 3, size: cell)
                                }
                            }
                            .frame(width: geo.size.width, height: geo.size.height)
                        }
                    }
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6)
                    }
            }
            .buttonStyle(.plain)

            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(useDarkLabels ? Color(red: 15/255, green: 23/255, blue: 42/255) : .white)
                .lineLimit(1)
                .shadow(color: useDarkLabels ? .clear : .black.opacity(0.45), radius: 2, y: 1)
        }
    }

    private var hiddenLibraryFolderCard: some View {
        VStack(spacing: 8) {
            Button {
                if sharedModel.isHiddenAppUnlocked {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                        expandedFolderId = nil
                        expandedLibraryTitle = lcUI("hidden_folder")
                        expandedLibraryApps = hiddenApps
                    }
                } else {
                    Task {
                        await unlockHidden()
                        if sharedModel.isHiddenAppUnlocked {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                                expandedLibraryTitle = lcUI("hidden_folder")
                                expandedLibraryApps = hiddenApps
                            }
                        }
                    }
                }
            } label: {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        GeometryReader { geo in
                            let side = min(geo.size.width, geo.size.height)
                            let pad: CGFloat = 14
                            let gap: CGFloat = 10
                            let cell = max(24, floor((side - pad * 2 - gap) / 2))

                            ZStack {
                                if sharedModel.isHiddenAppUnlocked && !hiddenApps.isEmpty {
                                    VStack(spacing: gap) {
                                        HStack(spacing: gap) {
                                            libraryFolderCell(hiddenApps, index: 0, size: cell)
                                            libraryFolderCell(hiddenApps, index: 1, size: cell)
                                        }
                                        HStack(spacing: gap) {
                                            libraryFolderCell(hiddenApps, index: 2, size: cell)
                                            libraryFolderCell(hiddenApps, index: 3, size: cell)
                                        }
                                    }
                                } else {
                                    // Blurred placeholder icons + lock emblem (just like iOS 18 Hidden folder)
                                    VStack(spacing: gap) {
                                        HStack(spacing: gap) {
                                            RoundedRectangle(cornerRadius: cell * 0.225, style: .continuous)
                                                .fill(Color.white.opacity(0.16))
                                                .frame(width: cell, height: cell)
                                            RoundedRectangle(cornerRadius: cell * 0.225, style: .continuous)
                                                .fill(Color.white.opacity(0.16))
                                                .frame(width: cell, height: cell)
                                        }
                                        HStack(spacing: gap) {
                                            RoundedRectangle(cornerRadius: cell * 0.225, style: .continuous)
                                                .fill(Color.white.opacity(0.16))
                                                .frame(width: cell, height: cell)
                                            RoundedRectangle(cornerRadius: cell * 0.225, style: .continuous)
                                                .fill(Color.white.opacity(0.16))
                                                .frame(width: cell, height: cell)
                                        }
                                    }
                                    .blur(radius: 6)

                                    VStack(spacing: 6) {
                                        Image(systemName: "eye.slash.fill")
                                            .font(.system(size: 28, weight: .semibold))
                                            .foregroundColor(.white.opacity(0.92))
                                        if !hiddenApps.isEmpty {
                                            Text("\(hiddenApps.count)")
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundColor(.white.opacity(0.88))
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 2)
                                                .background(Color.black.opacity(0.35), in: Capsule())
                                        }
                                    }
                                }
                            }
                            .frame(width: geo.size.width, height: geo.size.height)
                        }
                    }
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6)
                    }
            }
            .buttonStyle(.plain)

            HStack(spacing: 4) {
                Image(systemName: sharedModel.isHiddenAppUnlocked ? "lock.open.fill" : "lock.fill")
                    .font(.system(size: 10, weight: .semibold))
                Text(lcUI("hidden_folder"))
                    .font(.system(size: 13, weight: .medium))
            }
            .foregroundColor(useDarkLabels ? Color(red: 15/255, green: 23/255, blue: 42/255) : .white)
            .shadow(color: useDarkLabels ? .clear : .black.opacity(0.45), radius: 2, y: 1)
        }
    }

    private func expandedLibraryOverlay(title: String, folderApps: [LCAppModel]) -> some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.black.opacity(0.35))
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.2)) {
                        expandedLibraryTitle = nil
                        expandedFolderId = nil
                    }
                }

            VStack(spacing: 18) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundColor(.white)

                    if let folderId = expandedFolderId, let folder = folderStore.folder(id: folderId) {
                        Button {
                            startRenameFolder(folder)
                        } label: {
                            Image(systemName: "pencil.circle.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundColor(.white.opacity(0.85))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(lcUI("rename_folder")))
                    }
                }

                if folderApps.isEmpty {
                    Text(lcUI("no_hidden_apps"))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.white.opacity(0.7))
                        .padding(.vertical, 40)
                } else {
                    ScrollView(showsIndicators: false) {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 20) {
                            ForEach(Array(folderApps.enumerated()), id: \.element) { idx, app in
                                appTile(app, index: idx)
                            }
                        }
                        .padding(18)
                    }
                    .frame(maxHeight: 380)
                }
            }
            .padding(20)
            .frame(maxWidth: 360)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 32, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.6)
            }
            .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
            .padding(.horizontal, 24)
        }
    }

    // MARK: - App & System Tiles (Zero Clipping on Edit & Context Menu)

    /// Stacks a dragged app onto a target app (creating a folder, or adding
    /// to the target's existing folder) and gives tactile/visual feedback.
    private func stackDraggedApp(_ draggedKey: String, ontoKey targetKey: String) {
        let wasInFolder = folderStore.folder(containing: targetKey) != nil
        guard let targetModel = apps.first(where: { appKey($0) == targetKey }) else { return }
        folderStore.stackApp(
            draggedKey: draggedKey,
            onto: targetKey,
            targetName: targetModel.appInfo.displayName() ?? targetModel.displayName
        )
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        showToast(lcUI(wasInFolder ? "folder_added" : "folder_created"))
    }

    private func startRenameFolder(_ folder: LCFolderItem) {
        renamingFolderId = folder.id
        folderRenameDraft = folder.name
        showingFolderRename = true
    }

    /// Home folder tile: 2×2 mini icons in one Home Screen slot, created by
    /// stacking apps (drag one app and hold it over another, or over this folder).
    /// Tap opens the folder overlay; rename/delete live in its header / context menu.
    private func folderTile(_ folder: LCFolderItem, index: Int) -> some View {
        let jiggleAngle: Double = isEditing ? (index.isMultiple(of: 2) ? (jigglePhase ? 1.4 : -1.3) : (jigglePhase ? -1.4 : 1.3)) : 0
        let radius = iconDimension * 0.225
        let members = folderStore.resolvedApps(in: folder, from: apps)
        let cellGap: CGFloat = 4
        let cell: CGFloat = max(18, floor((iconDimension - 12 - cellGap) / 2))

        return VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: cellGap) {
                    HStack(spacing: cellGap) {
                        folderMiniCell(members, index: 0, size: cell)
                        folderMiniCell(members, index: 1, size: cell)
                    }
                    HStack(spacing: cellGap) {
                        folderMiniCell(members, index: 2, size: cell)
                        folderMiniCell(members, index: 3, size: cell)
                    }
                }
                .frame(width: iconDimension, height: iconDimension)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.36), radius: 10, y: 5)
            }
            .overlay(alignment: .topLeading) {
                if isEditing {
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                            folderStore.deleteFolder(id: folder.id)
                        }
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.black.opacity(0.85))
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.92), in: Circle())
                            .shadow(color: .black.opacity(0.28), radius: 5, y: 2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(lcUI("delete_folder")))
                    .offset(x: -7, y: -7)
                }
            }
            .padding(.top, 4)

            if !largeIcons {
                Text(folder.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(useDarkLabels ? Color(red: 15/255, green: 23/255, blue: 42/255) : .white)
                    .lineLimit(1)
                    .shadow(color: useDarkLabels ? .clear : .black.opacity(0.45), radius: 3, y: 1)
            }
        }
        .frame(width: iconDimension + 16)
        .rotationEffect(.degrees(jiggleAngle))
        .contentShape(Rectangle())
        .onTapGesture {
            if !isEditing {
                withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) {
                    expandedFolderId = folder.id
                    expandedLibraryTitle = folder.name
                    expandedLibraryApps = members
                }
            }
        }
    }

    @ViewBuilder
    private func folderMiniCell(_ members: [LCAppModel], index: Int, size: CGFloat) -> some View {
        if index < members.count {
            styledAppIcon(members[index], size: size)
        } else {
            RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .frame(width: size, height: size)
        }
    }

    private func appTile(_ model: LCAppModel, index: Int, enableContextMenu: Bool = true) -> some View {
        let jiggleAngle: Double = isEditing ? (index.isMultiple(of: 2) ? (jigglePhase ? 1.4 : -1.3) : (jigglePhase ? -1.4 : 1.3)) : 0
        let radius = iconDimension * 0.225

        return VStack(spacing: largeIcons ? 0 : 6) {
            ZStack(alignment: .topTrailing) {
                styledAppIcon(model, size: iconDimension, applyShadow: false)
                    .lcContextMenuPreview(enabled: enableContextMenu && !isEditing, cornerRadius: radius)
                    .lcContextMenu(enabled: enableContextMenu && !isEditing) {
                        Button {
                            handleAppTap(model, skipContainerPicker: true)
                        } label: {
                            Label("lc.appBanner.run".loc, systemImage: "play.fill")
                        }
                        if #available(iOS 16.1, *) {
                            Button {
                                performLaunch(model, multitaskOverride: true)
                            } label: {
                                Label("lc.appBanner.multitask".loc, systemImage: "rectangle.on.rectangle")
                            }
                        }
                        Button {
                            activeSheet = .appSettings(model)
                        } label: {
                            Label("lc.tabView.settings".loc, systemImage: "gearshape")
                        }
                        Button {
                            openDataFolder(model)
                        } label: {
                            Label("lc.appBanner.openDataFolder".loc, systemImage: "folder")
                        }
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                isEditing = true
                            }
                        } label: {
                            Label(lcUI("edit_home_screen"), systemImage: "square.grid.2x2")
                        }
                        Button {
                            LCCustomAppIconPickerPresenter.shared.presentPicker(for: appKey(model))
                        } label: {
                            Label("Đổi icon (Ảnh / GIF / Video)", systemImage: "photo.on.rectangle.angled")
                        }
                        if customIconManager.entry(for: appKey(model)) != nil {
                            Button(role: .destructive) {
                                customIconManager.removeCustomIcon(for: appKey(model))
                            } label: {
                                Label("Khôi phục icon gốc", systemImage: "arrow.counterclockwise")
                            }
                        }
                        // Dock (Hotbar): pin/unpin this app (max 4 apps, like iOS).
                        if dockStore.contains(model, in: apps) {
                            Button(role: .destructive) {
                                dockStore.remove(model, from: apps)
                            } label: {
                                Label(lcUI("remove_from_dock"), systemImage: "minus.rectangle")
                            }
                        } else {
                            Button {
                                if dockStore.dockApps(from: apps).count >= LCDockStore.maxDockApps {
                                    showToast(lcUI("dock_full"))
                                } else {
                                    dockStore.add(model, from: apps)
                                }
                            } label: {
                                Label(lcUI("add_to_dock"), systemImage: "plus.rectangle.on.rectangle")
                            }
                        }
                        // Bookmarks: pin this app in the left quick bar for one-tap launch.
                        if bookmarkStore.contains(model) {
                            Button {
                                bookmarkStore.toggle(model)
                            } label: {
                                Label(lcUI("remove_bookmark"), systemImage: "bookmark.slash")
                            }
                        } else {
                            Button {
                                bookmarkStore.toggle(model)
                            } label: {
                                Label(lcUI("bookmark_app"), systemImage: "bookmark")
                            }
                        }
                        // Home folders are created by stacking apps (drag + hold); here we only offer leaving a folder.
                        if let containingFolder = folderStore.folder(containing: appKey(model)) {
                            Button(role: .destructive) {
                                folderStore.removeApp(key: appKey(model))
                                if expandedFolderId == containingFolder.id {
                                    if let updated = folderStore.folder(id: containingFolder.id) {
                                        expandedLibraryApps = folderStore.resolvedApps(in: updated, from: apps)
                                        expandedLibraryTitle = updated.name
                                    } else {
                                        expandedFolderId = nil
                                        expandedLibraryTitle = nil
                                        expandedLibraryApps = []
                                    }
                                }
                            } label: {
                                Label(lcUI("remove_from_folder"), systemImage: "folder.badge.minus")
                            }
                        }
                        Divider()
                        Button(role: .destructive) {
                            Task { await lcUninstallApp(model) }
                        } label: {
                            Label("lc.appBanner.uninstall".loc, systemImage: "trash")
                        }
                    }
                    .shadow(color: .black.opacity(0.35), radius: 9, y: 4)

                if !isEditing && model.uiContainers.count > 1 {
                    Text("\(model.uiContainers.count)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(Color(red: 1, green: 59/255, blue: 48/255), in: Capsule())
                        .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
                        .offset(x: 5, y: -5)
                } else if !isEditing && (model.appInfo.isLocked || model.uiIsJITNeeded || model.uiIs32bit) {
                    iconStatusBadge(model)
                        .offset(x: 5, y: -5)
                }
            }
            .overlay(alignment: .topLeading) {
                if isEditing {
                    Button {
                        Task { await lcUninstallApp(model) }
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.black.opacity(0.85))
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.92), in: Circle())
                            .shadow(color: .black.opacity(0.28), radius: 5, y: 2)
                    }
                    .buttonStyle(.plain)
                    .offset(x: -7, y: -7)
                }
            }
            .padding(.top, 4)

            if !largeIcons {
                Text(model.appInfo.displayName() ?? model.displayName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(useDarkLabels ? Color(red: 15/255, green: 23/255, blue: 42/255) : .white)
                    .lineLimit(1)
                    .shadow(color: useDarkLabels ? .clear : .black.opacity(0.45), radius: 3, y: 1)
            }
        }
        .frame(width: iconDimension + 16)
        .rotationEffect(.degrees(jiggleAngle))
        .contentShape(Rectangle())
        .onTapGesture {
            if isEditing {
                activeSheet = .appSettings(model)
            } else {
                handleAppTap(model)
            }
        }
    }

    @ViewBuilder
    private func styledAppIcon(_ model: LCAppModel, size: CGFloat, applyShadow: Bool = true) -> some View {
        let radius = size * 0.225
        let key = appKey(model)
        let customEntry = customIconManager.entry(for: key)
        let customURL = customEntry != nil ? customIconManager.fileURL(for: key) : nil
        let uiImg = model.appInfo.iconIsDarkIcon(darkModeIcon)

        Group {
            if let customEntry, let customURL {
                if customEntry.mediaType == "gif" {
                    LCAnimatedGIFWallpaperView(url: customURL, fitMode: "fill")
                        .id("appgif-\(key)-\(customEntry.version)")
                } else if customEntry.mediaType == "video" {
                    LCVideoWallpaperView(url: customURL, pauseWhenGuestVisible: false)
                        .id("appvid-\(key)-\(customEntry.version)")
                } else if let customImg = UIImage(contentsOfFile: customURL.path) {
                    Image(uiImage: customImg)
                        .resizable()
                        .scaledToFill()
                }
            } else if let uiImg {
                Image(uiImage: uiImg)
                    .resizable()
                    .scaledToFill()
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
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .shadow(color: applyShadow ? .black.opacity(0.35) : .clear, radius: applyShadow ? 9 : 0, y: applyShadow ? 4 : 0)
    }

    @ViewBuilder
    private func iconStatusBadge(_ model: LCAppModel) -> some View {
        HStack(spacing: 2) {
            if model.appInfo.isLocked {
                Image(systemName: "lock.fill")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 17, height: 17)
                    .background(Color.orange, in: Circle())
            }
            if model.uiIsJITNeeded && !model.uiIs32bit {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 17, height: 17)
                    .background(Color.purple, in: Circle())
            }
            if model.uiIs32bit {
                Text("32")
                    .font(.system(size: 8, weight: .black))
                    .foregroundColor(.white)
                    .frame(width: 17, height: 17)
                    .background(Color.blue, in: Circle())
            }
        }
    }

    // MARK: - Bottom Area (Page Dots + Search Pill + Floating Glass Dock)

    private var bottomArea: some View {
        VStack(spacing: isCompactLandscape ? 6 : 12) {
            if !isCompactLandscape {
                if showSearchBar && !isEditing {
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) {
                            spotlightShow = true
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(lcUI("search"))
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundColor(useDarkLabels ? Color(red: 15/255, green: 23/255, blue: 42/255) : .white)
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay {
                            Capsule()
                                .strokeBorder(Color.white.opacity(0.32), lineWidth: 0.5)
                        }
                    }
                    .buttonStyle(.plain)
                } else if pageCount > 1 {
                    HStack(spacing: 7) {
                        ForEach(0..<pageCount, id: \.self) { index in
                            Circle()
                                .fill(index == page
                                      ? (useDarkLabels ? Color(red: 15/255, green: 23/255, blue: 42/255) : Color.white)
                                      : (useDarkLabels ? Color.black.opacity(0.25) : Color.white.opacity(0.35)))
                                .frame(width: 6.5, height: 6.5)
                                .onTapGesture {
                                    withAnimation { page = index }
                                }
                        }
                    }
                    .frame(height: 30)
                }
            }

            dockView
        }
        .padding(.horizontal, 12)
        .padding(.top, isCompactLandscape ? 2 : 4)
        .padding(.bottom, 3)
    }

    /// One Dock (Hotbar) app button, shared by the portrait bottom Dock and the landscape left Dock.
    private func dockAppButton(_ app: LCAppModel, size dockIconSize: CGFloat) -> some View {
        Button {
            handleAppTap(app)
        } label: {
            styledAppIcon(app, size: dockIconSize)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { handleAppTap(app, skipContainerPicker: true) } label: { Label("lc.appBanner.run".loc, systemImage: "play.fill") }
            Button { activeSheet = .appSettings(app) } label: { Label("lc.tabView.settings".loc, systemImage: "gearshape") }
            if isLandscape {
                Button { dockStore.move(app, from: apps, by: -1) } label: { Label(lcUI("dock_move_up"), systemImage: "chevron.up") }
                Button { dockStore.move(app, from: apps, by: 1) } label: { Label(lcUI("dock_move_down"), systemImage: "chevron.down") }
            } else {
                Button { dockStore.move(app, from: apps, by: -1) } label: { Label(lcUI("dock_move_left"), systemImage: "chevron.left") }
                Button { dockStore.move(app, from: apps, by: 1) } label: { Label(lcUI("dock_move_right"), systemImage: "chevron.right") }
            }
            Button(role: .destructive) { dockStore.remove(app, from: apps) } label: { Label(lcUI("remove_from_dock"), systemImage: "minus.rectangle") }
        }
    }

    /// Bottom Dock (Hotbar) sized like the iOS Dock: a near-full-width frosted bar
    /// holding up to 4 apps in one row. Only the pinned apps are laid out
    /// (equal spacers around/between them), so with 1-2 apps left they stay centred.
    /// Pinned apps are customisable (long-press an app → Add to Dock, or Interface Settings → Dock (Hotbar)).
    private var dockView: some View {
        let dockIconSize: CGFloat = iconDimension
        let dockApps = dockStore.dockApps(from: apps)
        let dockCorner: CGFloat = 36

        return HStack(spacing: 0) {
            Spacer(minLength: 0)
            ForEach(dockApps, id: \.self) { app in
                dockAppButton(app, size: dockIconSize)
                Spacer(minLength: 0)
            }

        }
        .frame(minHeight: dockIconSize)
        .padding(.vertical, 16)
        .padding(.horizontal, 14)
        .frame(maxWidth: isWideLayout ? 680 : .infinity)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: dockCorner, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: dockCorner, style: .continuous)
                .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.32), radius: 22, y: 10)
    }

    /// Vertical frosted-glass Hotbar docked on the LEFT edge when rotated to Landscape.
    /// Shows the same up-to-4 pinned Dock apps as the portrait Dock, stacked vertically.
    private var leftLandscapeDock: some View {
        // Keep the Hotbar big/normal-sized in landscape (same icon size as the
        // portrait Dock as far as the short screen height allows) instead of
        // shrinking it just because the device rotated.
        let dockIconSize: CGFloat = isCompactLandscape ? min(iconDimension, 56) : 58
        let dockApps = dockStore.dockApps(from: apps)
        let dockCorner: CGFloat = isCompactLandscape ? 26 : 32

        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: isCompactLandscape ? 12 : 16) {
                ForEach(dockApps, id: \.self) { app in
                    dockAppButton(app, size: dockIconSize)
                }

            }
            .padding(.vertical, isCompactLandscape ? 14 : 18)
            .padding(.horizontal, isCompactLandscape ? 12 : 14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: dockCorner, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: dockCorner, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.32), radius: 18, x: 4, y: 6)
            Spacer(minLength: 0)
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .padding(.vertical, 8)
    }

    // MARK: - Left Quick Bar (horizontal frosted bar like the Multitask Dock drawer)

    // MARK: - Spotlight Overlay

    private var spotlightOverlay: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.black.opacity(0.32))
                .ignoresSafeArea()
                .onTapGesture {
                    closeSpotlight()
                }

            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white.opacity(0.75))
                        TextField(lcUI("search_apps"), text: $searchText)
                            .foregroundColor(.white)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.white.opacity(0.65))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(Color.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    Button {
                        closeSpotlight()
                    } label: {
                        Text("lc.common.cancel".loc)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .background(Color.white.opacity(0.22), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        if spotlightResults.isEmpty {
                            Text(lcUI("no_apps_found"))
                                .font(.system(size: 14))
                                .foregroundColor(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 28)
                        } else {
                            ForEach(Array(spotlightResults.enumerated()), id: \.element) { idx, app in
                                Button {
                                    closeSpotlight()
                                    handleAppTap(app)
                                } label: {
                                    HStack(spacing: 12) {
                                        styledAppIcon(app, size: 38)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(app.appInfo.displayName() ?? app.displayName)
                                                .font(.system(size: 15, weight: .semibold))
                                                .foregroundColor(.primary)
                                                .lineLimit(1)
                                            Text(app.appInfo.bundleIdentifier() ?? "")
                                                .font(.system(size: 12))
                                                .foregroundColor(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundColor(.secondary.opacity(0.6))
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 11)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if idx < spotlightResults.count - 1 {
                                    Divider()
                                        .padding(.leading, 66)
                                }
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

    private func closeSpotlight() {
        withAnimation(.easeOut(duration: 0.18)) {
            spotlightShow = false
            searchText = ""
        }
    }

    // MARK: - Sheet Content

    @ViewBuilder
    private func sheetContent(for sheet: ActiveSheet) -> some View {
        switch sheet {
        case .settings:
            sheetHost(showDoneOverlay: true) {
                LCSettingsView()
            }
        case .customize:
            LCiOS18CustomizeSheet(onOpenFullSettings: {
                activeSheet = .settings
            })
        case .widgetGallery:
            LCWidgetGallerySheet()
        case .adjustWidgetMedia(let wid):
            LCMediaWidgetAdjustSheet(widgetId: wid)
        case .sources:
            sheetHost(showDoneOverlay: true) {
                LCSourcesView()
            }
        case .tweaks:
            sheetHost(showDoneOverlay: true) {
                LCTweaksView()
            }
        case .appSettings(let app):
            NavigationView {
                LCAppSettingsView(model: app)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(lcUI("done")) {
                                activeSheet = nil
                            }
                        }
                    }
            }
            .navigationViewStyle(.stack)
        }
    }

    @ViewBuilder
    private func sheetHost<Content: View>(showDoneOverlay: Bool, @ViewBuilder content: () -> Content) -> some View {
        let base = content()
            .onDisappear {
                sharedModel.selectedTab = .apps
            }
        if #available(iOS 16.0, *) {
            base.presentationDragIndicator(.visible)
        } else {
            base
        }
    }

    // MARK: - App Launch & Actions

    private func handleAppTap(_ model: LCAppModel, skipContainerPicker: Bool = false) {
        if !skipContainerPicker && askContainerOnLaunch && model.uiContainers.count > 1 {
            containerPickerApp = model
            containerPickerShow = true
            return
        }
        performLaunch(model)
    }

    private func performLaunch(
        _ model: LCAppModel,
        multitaskOverride: Bool? = nil,
        containerFolderName: String? = nil
    ) {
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
                    if !(try await LCUtils.authenticateUser()) {
                        return
                    }
                } catch {
                    lcShowError(error.localizedDescription)
                    return
                }
            }
            do {
                try await model.runApp(
                    multitask: effectiveMultitask,
                    containerFolderName: containerFolderName
                )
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

    private func openDataFolder(_ model: LCAppModel) {
        guard let folderName = model.uiSelectedContainer?.folderName,
              let url = URL(string: "shareddocuments://\(LCPath.dataPath.path)/\(folderName)") else {
            return
        }
        UIApplication.shared.open(url)
    }

    private func showToast(_ text: String) {
        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
            toastMessage = text
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            if toastMessage == text {
                withAnimation(.easeOut(duration: 0.2)) {
                    toastMessage = nil
                }
            }
        }
    }

    // MARK: - Deep Link & IPA Installer

    private func handleDeepLink(_ url: URL) {
        if url.isFileURL {
            Task { await installFromUrl(urlStr: url.absoluteString) }
            sharedModel.deepLink = nil
            return
        }
        guard let host = url.host?.lowercased() else { return }
        if host == "install" {
            if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let ipaUrlStr = comps.queryItems?.first(where: { $0.name == "url" })?.value {
                Task { await installFromUrl(urlStr: ipaUrlStr) }
            }
            sharedModel.deepLink = nil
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
        guard var installUrl = URL(string: urlStr) else {
            lcShowError("lc.appList.urlInvalidError".loc)
            return
        }

        if installUrl.isFileURL {
            let ext = installUrl.pathExtension.lowercased()
            guard ext == "ipa" || ext == "tipa" else {
                lcShowError("lc.appList.urlFileIsNotIpaError".loc)
                return
            }
            let fm = FileManager.default
            var didStartAccessing = false
            if !fm.isReadableFile(atPath: installUrl.path),
               let bookmarkData = LCUtils.appGroupUserDefault.data(forKey: "LCLaunchExtensionFileBookmark") {
                do {
                    var isStale = false
                    let resolvedURL = try URL(
                        resolvingBookmarkData: bookmarkData,
                        options: URL.BookmarkResolutionOptions(rawValue: 1 << 10),
                        relativeTo: nil,
                        bookmarkDataIsStale: &isStale
                    )
                    installUrl = resolvedURL
                    didStartAccessing = resolvedURL.startAccessingSecurityScopedResource()
                } catch {
                    lcShowError("Failed to resolve shared IPA bookmark: \(error.localizedDescription)")
                    return
                }
            }
            if !fm.isReadableFile(atPath: installUrl.path) && !didStartAccessing {
                didStartAccessing = installUrl.startAccessingSecurityScopedResource()
            }
            defer {
                if didStartAccessing {
                    installUrl.stopAccessingSecurityScopedResource()
                }
            }
            await startInstallApp(installUrl, removeOriginal: false)
            return
        }

        do {
            let fileManager = FileManager.default
            let destinationURL = fileManager.temporaryDirectory.appendingPathComponent(installUrl.lastPathComponent)
            if fileManager.fileExists(atPath: destinationURL.path) {
                try fileManager.removeItem(at: destinationURL)
            }
            try await downloadHelper.download(url: installUrl, to: destinationURL)
            if downloadHelper.cancelled {
                return
            }
            await startInstallApp(destinationURL, removeOriginal: true)
        } catch {
            lcShowError(error.localizedDescription)
        }
    }

    private func startInstallApp(_ fileUrl: URL, removeOriginal: Bool = true) async {
        do {
            await MainActor.run { installProgressVisible = true }
            try await installIpaFile(fileUrl)
            if removeOriginal {
                try? FileManager.default.removeItem(at: fileUrl)
            }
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
                DispatchQueue.main.async {
                    self.installProgressPercentage = Float(p.fractionCompleted)
                }
            }
        }
        let decompressProgress = Progress.discreteProgress(totalUnitCount: 100)
        installProgress.addChild(decompressProgress, withPendingUnitCount: 80)

        let payloadPath = fm.temporaryDirectory.appendingPathComponent("Payload")
        if fm.fileExists(atPath: payloadPath.path) {
            try fm.removeItem(at: payloadPath)
        }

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

            if let existing = chosen.appToReplace, existing.uiIsShared {
                outputFolder = LCPath.lcGroupBundlePath.appendingPathComponent(chosen.nameOfFolderToInstall)
            } else {
                outputFolder = LCPath.bundlePath.appendingPathComponent(chosen.nameOfFolderToInstall)
            }
            appRelativePath = chosen.nameOfFolderToInstall
            appToReplace = chosen.appToReplace
            if chosen.isReplace {
                try fm.removeItem(at: outputFolder)
            }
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
                if let signProgress {
                    installProgress.addChild(signProgress, withPendingUnitCount: 20)
                }
            }, forceSign: false)
        }

        if let signError {
            let msg = signSuccess
                ? "\("lc.appList.signSuccessWithError".loc)\n\n\(signError)"
                : signError.loc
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
                if let urlSchemes = finalNewApp.urlSchemes(), urlSchemes.count > 0 {
                    UserDefaults.lcShared().mutableArrayValue(forKey: "LCGuestURLSchemes")
                        .addObjects(from: urlSchemes as! [Any])
                }
            }
            self.installProgressVisible = false
            let appDisplayName = finalNewApp.displayName() ?? "App"
            showToast("\(lcUI("installed")) \(appDisplayName)")
        }
    }
}

// MARK: - Quick iOS 18 Home Screen Customization Sheet

struct LCiOS18CustomizeSheet: View {
    @Environment(\.dismiss) private var dismiss
    var onOpenFullSettings: () -> Void

    var body: some View {
        NavigationView {
            LCInterfaceSettingsView()
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(lcUI("all_settings")) {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                onOpenFullSettings()
                            }
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(lcUI("done")) {
                            dismiss()
                        }
                        .font(.system(size: 16, weight: .semibold))
                    }
                }
        }
        .navigationViewStyle(.stack)
    }
}

// MARK: - Custom Wallpaper Manager (Video / GIF / Photo)

enum LCWallpaperManager {
    private static let filePrefix = "LCWallpaperCustom."

    static func currentWallpaperURL(filename: String) -> URL? {
        guard !filename.isEmpty else { return nil }
        let url = LCPath.docPath.appendingPathComponent(filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func detectType(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        if ext == "gif" { return "gif" }
        if ["mp4", "mov", "m4v", "webm", "avi", "mkv"].contains(ext) {
            return "video"
        }
        if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .gif) { return "gif" }
            if type.conforms(to: .movie) || type.conforms(to: .video) { return "video" }
        }
        return "image"
    }

    static func saveWallpaper(from sourceURL: URL, forcedType: String? = nil) throws -> (filename: String, type: String) {
        let fm = FileManager.default
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let detectedType = forcedType ?? detectType(for: sourceURL)
        let ext: String = {
            let raw = sourceURL.pathExtension.lowercased()
            if !raw.isEmpty { return raw }
            switch detectedType {
            case "video": return "mp4"
            case "gif": return "gif"
            default: return "jpg"
            }
        }()

        // Remove any previous custom wallpaper files
        if let items = try? fm.contentsOfDirectory(atPath: LCPath.docPath.path) {
            for item in items where item.hasPrefix(filePrefix) {
                try? fm.removeItem(at: LCPath.docPath.appendingPathComponent(item))
            }
        }

        let filename = "\(filePrefix)\(ext)"
        let destURL = LCPath.docPath.appendingPathComponent(filename)
        if fm.fileExists(atPath: destURL.path) {
            try fm.removeItem(at: destURL)
        }
        try fm.copyItem(at: sourceURL, to: destURL)

        let defaults = LCUtils.appGroupUserDefault
        defaults.set(detectedType, forKey: "LCiOS18WallpaperType")
        defaults.set(filename, forKey: "LCiOS18WallpaperFile")
        defaults.set(defaults.integer(forKey: "LCiOS18WallpaperVersion") + 1, forKey: "LCiOS18WallpaperVersion")
        return (filename, detectedType)
    }

    static func resetToDefault() {
        let fm = FileManager.default
        if let items = try? fm.contentsOfDirectory(atPath: LCPath.docPath.path) {
            for item in items where item.hasPrefix(filePrefix) {
                try? fm.removeItem(at: LCPath.docPath.appendingPathComponent(item))
            }
        }
        let defaults = LCUtils.appGroupUserDefault
        defaults.set("default", forKey: "LCiOS18WallpaperType")
        defaults.set("", forKey: "LCiOS18WallpaperFile")
        defaults.set(defaults.integer(forKey: "LCiOS18WallpaperVersion") + 1, forKey: "LCiOS18WallpaperVersion")
        imageCache.removeAll()
    }

    private static var imageCache: [String: UIImage] = [:]

    static func cachedImage(for url: URL) -> UIImage? {
        let key = url.path
        if let hit = imageCache[key] {
            return hit
        }
        guard let img = UIImage(contentsOfFile: key) else { return nil }
        imageCache[key] = img
        return img
    }
}

/// Equatable isolated wallpaper backdrop — prevents SwiftUI from re-evaluating,
/// re-decoding, or flickering Photo/GIF/Video wallpapers during Edit Mode, jiggle,
/// or 120fps app dragging.
struct LCWallpaperBackdropView: View, Equatable {
    let isDark: Bool
    let dimWallpaper: Bool
    let wallpaperType: String
    let wallpaperFile: String
    let wallpaperVersion: Int

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.isDark == rhs.isDark &&
        lhs.dimWallpaper == rhs.dimWallpaper &&
        lhs.wallpaperType == rhs.wallpaperType &&
        lhs.wallpaperFile == rhs.wallpaperFile &&
        lhs.wallpaperVersion == rhs.wallpaperVersion
    }

    var body: some View {
        let customURL = LCWallpaperManager.currentWallpaperURL(filename: wallpaperFile)
        ZStack {
            LinearGradient(
                colors: isDark
                    ? [Color(red: 0.05, green: 0.08, blue: 0.20), Color(red: 0.01, green: 0.02, blue: 0.08)]
                    : [Color(red: 0.73, green: 0.90, blue: 0.99), Color(red: 0.89, green: 0.91, blue: 0.94)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            GeometryReader { geo in
                Group {
                    if wallpaperType == "video", let customURL {
                        LCVideoWallpaperView(url: customURL)
                            .id("video-\(wallpaperVersion)-\(wallpaperFile)")
                    } else if wallpaperType == "gif", let customURL {
                        LCAnimatedGIFWallpaperView(url: customURL)
                            .id("gif-\(wallpaperVersion)-\(wallpaperFile)")
                    } else if wallpaperType == "image", let customURL, let uiImg = LCWallpaperManager.cachedImage(for: customURL) {
                        Image(uiImage: uiImg)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(isDark ? "LCWallpaperDark" : "LCWallpaperLight")
                            .resizable()
                            .scaledToFill()
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
            }

            Color.black
                .opacity(dimWallpaper ? 0.48 : 0.14)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

// MARK: - Looping Video Wallpaper View

struct LCVideoWallpaperView: UIViewRepresentable {
    let url: URL
    /// Background wallpaper pauses while a guest window is on screen
    /// (FPS). Video *widgets* sit on Home next to floating guest
    /// windows and stay visible, so they must not pause.
    var pauseWhenGuestVisible: Bool = true

    func makeUIView(context: Context) -> VideoContainerView {
        VideoContainerView(url: url, pauseWhenGuestVisible: pauseWhenGuestVisible)
    }

    func updateUIView(_ uiView: VideoContainerView, context: Context) {
        uiView.updateIfNeeded(url: url)
    }

    final class VideoContainerView: UIView {
        private var queuePlayer: AVQueuePlayer?
        private var playerLooper: AVPlayerLooper?
        private var playerLayer: AVPlayerLayer?
        private var currentURL: URL?
        private var fgObserver: NSObjectProtocol?
        private var bgObserver: NSObjectProtocol?
        private var guestObserver: NSObjectProtocol?
        private var appIsActive = true
        private let pauseWhenGuestVisible: Bool

        init(url: URL, pauseWhenGuestVisible: Bool = true) {
            self.pauseWhenGuestVisible = pauseWhenGuestVisible
            super.init(frame: .zero)
            backgroundColor = .clear
            clipsToBounds = true
            configure(url: url)
            fgObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.appIsActive = true
                self?.updatePlayback()
            }
            bgObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.willResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.appIsActive = false
                self?.queuePlayer?.pause()
            }
            guestObserver = NotificationCenter.default.addObserver(
                forName: .lcMultitaskWindowsVisibilityChanged,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.updatePlayback()
            }
        }

        /// Pause while any guest window is on screen: decoding a looping
        /// video behind an opaque fullscreen guest wastes GPU/CPU and can
        /// halve the guest's frame rate. Skipped when
        /// `pauseWhenGuestVisible` is false (video widgets stay visible
        /// on Home next to floating guest windows, so they keep playing
        /// after an app is launched).
        private func updatePlayback() {
            guard let queuePlayer else { return }
            var guestVisible = false
            if pauseWhenGuestVisible, #available(iOS 16.0, *) {
                guestVisible = MultitaskDockManager.shared.hasAnyVisibleWindow()
            }
            if appIsActive && !guestVisible {
                queuePlayer.play()
            } else {
                queuePlayer.pause()
            }
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            if let fgObserver { NotificationCenter.default.removeObserver(fgObserver) }
            if let bgObserver { NotificationCenter.default.removeObserver(bgObserver) }
            if let guestObserver { NotificationCenter.default.removeObserver(guestObserver) }
            queuePlayer?.pause()
        }

        func updateIfNeeded(url: URL) {
            guard currentURL != url else { return }
            configure(url: url)
        }

        private func configure(url: URL) {
            currentURL = url
            playerLayer?.removeFromSuperlayer()
            queuePlayer?.pause()

            // Mix with other apps' audio so video wallpaper never interrupts music
            try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])

            let asset = AVURLAsset(url: url)
            let item = AVPlayerItem(asset: asset)
            let player = AVQueuePlayer(playerItem: item)
            player.isMuted = true
            player.actionAtItemEnd = .none
            player.preventsDisplaySleepDuringVideoPlayback = false

            let looper = AVPlayerLooper(player: player, templateItem: item)
            let layer = AVPlayerLayer(player: player)
            layer.videoGravity = .resizeAspectFill
            layer.frame = bounds
            self.layer.addSublayer(layer)

            self.queuePlayer = player
            self.playerLooper = looper
            self.playerLayer = layer
            updatePlayback()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playerLayer?.frame = bounds
            CATransaction.commit()
            // Re-evaluate playback on layout too, so playback resumes
            // when the view reappears even if a visibility notification
            // was missed (play() on an already-playing player is a no-op).
            updatePlayback()
        }
    }
}

// MARK: - Animated GIF Wallpaper View

struct LCAnimatedGIFWallpaperView: UIViewRepresentable {
    let url: URL
    var fitMode: String = "fill"

    func makeUIView(context: Context) -> UIImageView {
        let imageView = UIImageView()
        imageView.contentMode = (fitMode == "fit") ? .scaleAspectFit : .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .clear
        imageView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        imageView.setContentHuggingPriority(.defaultLow, for: .vertical)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        loadGIF(into: imageView, url: url)
        return imageView
    }

    func updateUIView(_ uiView: UIImageView, context: Context) {
        let targetMode: UIView.ContentMode = (fitMode == "fit") ? .scaleAspectFit : .scaleAspectFill
        if uiView.contentMode != targetMode {
            uiView.contentMode = targetMode
        }
        if uiView.accessibilityIdentifier != url.path {
            loadGIF(into: uiView, url: url)
        }
    }

    private func loadGIF(into imageView: UIImageView, url: URL) {
        imageView.accessibilityIdentifier = url.path
        DispatchQueue.global(qos: .userInitiated).async {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return }
            let count = CGImageSourceGetCount(source)
            guard count > 0 else { return }

            let maxDim: CGFloat = 1280
            let thumbOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxDim,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]

            var images: [UIImage] = []
            var totalDuration: Double = 0
            images.reserveCapacity(count)

            for i in 0..<count {
                let cgImg = CGImageSourceCreateThumbnailAtIndex(source, i, thumbOptions as CFDictionary)
                    ?? CGImageSourceCreateImageAtIndex(source, i, nil)
                guard let cgImg else { continue }
                images.append(UIImage(cgImage: cgImg))

                var delay: Double = 0.1
                if let props = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any],
                   let gifProps = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
                    if let unclamped = gifProps[kCGImagePropertyGIFUnclampedDelayTime] as? Double, unclamped > 0.01 {
                        delay = unclamped
                    } else if let clamped = gifProps[kCGImagePropertyGIFDelayTime] as? Double, clamped > 0.01 {
                        delay = clamped
                    }
                }
                totalDuration += delay
            }

            let animated = images.count > 1
                ? UIImage.animatedImage(with: images, duration: max(totalDuration, 0.2))
                : images.first

            DispatchQueue.main.async {
                imageView.image = animated
            }
        }
    }
}

// MARK: - Direct UIKit Wallpaper Picker Presenter (works reliably inside Form/Sheet)

final class LCWallpaperPickerPresenter: NSObject, PHPickerViewControllerDelegate, UIDocumentPickerDelegate {
    static let shared = LCWallpaperPickerPresenter()

    func presentPhotoPicker() {
        DispatchQueue.main.async {
            guard let presenter = lcTopViewController() else { return }
            var config = PHPickerConfiguration()
            config.selectionLimit = 1
            config.filter = .any(of: [.images, .videos])
            config.preferredAssetRepresentationMode = .current
            let picker = PHPickerViewController(configuration: config)
            picker.delegate = self
            presenter.present(picker, animated: true)
        }
    }

    func presentFilePicker() {
        DispatchQueue.main.async {
            guard let presenter = lcTopViewController() else { return }
            let types: [UTType] = [.movie, .mpeg4Movie, .quickTimeMovie, .gif, .image]
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
            picker.allowsMultipleSelection = false
            picker.delegate = self
            presenter.present(picker, animated: true)
        }
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider else { return }

        if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
            loadFile(provider: provider, typeIdentifier: UTType.movie.identifier, forcedType: "video")
        } else if provider.hasItemConformingToTypeIdentifier(UTType.gif.identifier) {
            loadFile(provider: provider, typeIdentifier: UTType.gif.identifier, forcedType: "gif")
        } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            loadFile(provider: provider, typeIdentifier: UTType.image.identifier, forcedType: "image")
        }
    }

    private func loadFile(provider: NSItemProvider, typeIdentifier: String, forcedType: String) {
        provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, error in
            guard let url, error == nil else {
                if let error {
                    DispatchQueue.main.async { lcShowError(error.localizedDescription) }
                }
                return
            }
            let ext = url.pathExtension.isEmpty
                ? (forcedType == "video" ? "mp4" : (forcedType == "gif" ? "gif" : "jpg"))
                : url.pathExtension
            let tempCopy = FileManager.default.temporaryDirectory
                .appendingPathComponent("lc_wp_pick_\(UUID().uuidString).\(ext)")
            do {
                try FileManager.default.copyItem(at: url, to: tempCopy)
                DispatchQueue.main.async {
                    do {
                        _ = try LCWallpaperManager.saveWallpaper(from: tempCopy, forcedType: forcedType)
                    } catch {
                        lcShowError(error.localizedDescription)
                    }
                    try? FileManager.default.removeItem(at: tempCopy)
                }
            } catch {
                DispatchQueue.main.async { lcShowError(error.localizedDescription) }
            }
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        do {
            _ = try LCWallpaperManager.saveWallpaper(from: url)
        } catch {
            lcShowError(error.localizedDescription)
        }
    }
}

// MARK: - Reusable Wallpaper Picker Rows (Interface Settings & Customize Sheet)

struct LCWallpaperPickerRows: View {
    @AppStorage("LCiOS18WallpaperType", store: LCUtils.appGroupUserDefault) private var wallpaperType: String = "default"
    @AppStorage("LCiOS18WallpaperFile", store: LCUtils.appGroupUserDefault) private var wallpaperFile: String = ""

    private var currentLabel: String {
        switch wallpaperType {
        case "video": return lcUI("wp_video")
        case "gif": return lcUI("wp_gif")
        case "image": return lcUI("wp_photo")
        default: return lcUI("wp_default")
        }
    }

    var body: some View {
        HStack {
            Text(lcUI("current_wallpaper"))
            Spacer()
            Text(currentLabel)
                .foregroundColor(.secondary)
        }

        Button {
            LCWallpaperPickerPresenter.shared.presentPhotoPicker()
        } label: {
            Label(lcUI("choose_from_photos"), systemImage: "photo.on.rectangle.angled")
        }

        Button {
            LCWallpaperPickerPresenter.shared.presentFilePicker()
        } label: {
            Label(lcUI("choose_from_files"), systemImage: "folder")
        }

        if wallpaperType != "default" && !wallpaperFile.isEmpty {
            Button(role: .destructive) {
                LCWallpaperManager.resetToDefault()
            } label: {
                Label(lcUI("reset_wallpaper"), systemImage: "arrow.counterclockwise")
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func lcGridDrag<G: Gesture>(enabled: Bool, gesture: G) -> some View {
        if enabled {
            self.highPriorityGesture(gesture)
        } else {
            self
        }
    }

    @ViewBuilder
    func lcHoldToDrag<G: Gesture>(enabled: Bool, gesture: G) -> some View {
        if enabled {
            self.simultaneousGesture(gesture)
        } else {
            self
        }
    }

    @ViewBuilder
    func lcContextMenuPreview(enabled: Bool, cornerRadius: CGFloat) -> some View {
        if enabled {
            self.contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            self
        }
    }

    @ViewBuilder
    func lcContextMenu<MenuItems: View>(enabled: Bool, @ViewBuilder menuItems: () -> MenuItems) -> some View {
        if enabled {
            self.contextMenu(menuItems: menuItems)
        } else {
            self
        }
    }
}

/// Locks the enclosing TabView(.page) UIScrollView while holding/dragging a home screen item
/// so horizontal drags move the icon smoothly without scrolling the page underneath.
private struct LCPageScrollLockView: UIViewRepresentable {
    let isLocked: Bool

    final class LockView: UIView {
        var isLocked: Bool = false {
            didSet { applyScrollLock() }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            applyScrollLock()
        }

        func applyScrollLock() {
            var cursor = superview
            while let view = cursor {
                if let scrollView = view as? UIScrollView {
                    if scrollView.isScrollEnabled == isLocked {
                        scrollView.isScrollEnabled = !isLocked
                    }
                    break
                }
                cursor = view.superview
            }
        }
    }

    func makeUIView(context: Context) -> LockView {
        let view = LockView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.isLocked = isLocked
        return view
    }

    func updateUIView(_ uiView: LockView, context: Context) {
        uiView.isLocked = isLocked
    }
}

