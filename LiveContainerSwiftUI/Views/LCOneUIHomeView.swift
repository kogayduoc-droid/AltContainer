//
//  LCOneUIHomeView.swift
//  LiveContainerSwiftUI
//
//  Samsung One UI 7 inspired Home Screen for Alt Container:
//  - Luminous One UI 7 Silk Wallpaper (Light & Dark) or custom Video/GIF/Photo
//  - Signature 34% squircle app icons & 28pt frosted glass widgets
//  - Page 0: Live Clock + JIT-less status widget, Quick Containers widget, 4-col squircle grid
//  - Page 1: Container Storage breakdown bar + Quick Tools & Tweaks 2-col pills
//  - Bottom One UI 7 page indicator (Home icon + dot), Finder search pill & floating glass Dock
//

import SwiftUI
import UIKit

struct LCOneUIHomeView: View {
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
    @ObservedObject private var sortManager = LCAppSortManager.shared
    @Environment(\.colorScheme) private var systemColorScheme

    @AppStorage("LCiOS18Theme", store: LCUtils.appGroupUserDefault) private var themeSetting: String = "system"
    @AppStorage("LCiOS18DimWallpaper", store: LCUtils.appGroupUserDefault) private var dimWallpaper: Bool = false
    @AppStorage("LCiOS18OpenAsPopup", store: LCUtils.appGroupUserDefault) private var openAsPopup: Bool = false
    @AppStorage("LCiOS18AskContainerOnLaunch", store: LCUtils.appGroupUserDefault) private var askContainerOnLaunch: Bool = true
    @AppStorage("LCiOS18WallpaperType", store: LCUtils.appGroupUserDefault) private var wallpaperType: String = "default"
    @AppStorage("LCiOS18WallpaperFile", store: LCUtils.appGroupUserDefault) private var wallpaperFile: String = ""
    @AppStorage("LCiOS18WallpaperVersion", store: LCUtils.appGroupUserDefault) private var wallpaperVersion: Int = 0

    @State private var page: Int = 0
    @State private var activeSheet: ActiveSheet?
    @State private var showAppDrawer: Bool = false
    @State private var drawerSearch: String = ""
    @State private var selectedContainerIdx: Int = 0

    // Container picker on launch
    @State private var containerPickerApp: LCAppModel?
    @State private var containerPickerShow: Bool = false

    // Hidden folder overlay
    @State private var showHiddenOverlay: Bool = false

    private let oneUIBlue = Color(red: 3/255, green: 129/255, blue: 254/255)
    private let barColors: [Color] = [
        Color(red: 3/255, green: 129/255, blue: 254/255),
        Color(red: 13/255, green: 148/255, blue: 136/255),
        Color(red: 99/255, green: 102/255, blue: 241/255),
        Color(red: 217/255, green: 119/255, blue: 6/255),
        Color(red: 100/255, green: 116/255, blue: 139/255)
    ]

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

    private var apps: [LCAppModel] { sortManager.sortedApps }
    private var hiddenApps: [LCAppModel] { sortManager.sortedHiddenApps }

    private var filteredDrawerApps: [LCAppModel] {
        let q = drawerSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return apps }
        return apps.filter {
            ($0.appInfo.displayName() ?? $0.displayName).localizedCaseInsensitiveContains(q) ||
            ($0.appInfo.bundleIdentifier() ?? "").localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        ZStack {
            oneUIWallpaperLayer

            VStack(spacing: 0) {
                topUtilityBar

                TabView(selection: $page) {
                    homePage0
                        .tag(0)
                    widgetsPage1
                        .tag(1)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                bottomDockArea
            }

            if showAppDrawer {
                appDrawerOverlay
                    .transition(.opacity)
                    .zIndex(50)
            }

            if showHiddenOverlay {
                hiddenFolderOverlay
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    .zIndex(55)
            }
        }
        .accentColor(oneUIBlue)
        .preferredColorScheme(preferredScheme)
        .sheet(item: $activeSheet) { sheet in
            sheetContent(for: sheet)
                .accentColor(oneUIBlue)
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
        .onReceive(NotificationCenter.default.publisher(for: .lcQuickBarAction)) { note in
            guard let action = note.userInfo?["action"] as? String else { return }
            switch action {
            case "sources": activeSheet = .sources
            case "tweaks": activeSheet = .tweaks
            case "settings": activeSheet = .settings
            case "installIPA": activeSheet = .settings
            case "launchApp":
                if let key = note.userInfo?["appKey"] as? String,
                   let match = apps.first(where: { lcHomeAppKey($0) == key }) {
                    handleAppTap(match)
                }
            default: break
            }
        }
    }

    // MARK: - One UI 7 Silk Wallpaper

    private var oneUIWallpaperLayer: some View {
        let customURL = LCWallpaperManager.currentWallpaperURL(filename: wallpaperFile)
        return ZStack {
            if let customURL {
                GeometryReader { geo in
                    Group {
                        if wallpaperType == "video" {
                            LCVideoWallpaperView(url: customURL)
                                .id("oneui-vid-\(wallpaperVersion)")
                        } else if wallpaperType == "gif" {
                            LCAnimatedGIFWallpaperView(url: customURL)
                                .id("oneui-gif-\(wallpaperVersion)")
                        } else if let img = UIImage(contentsOfFile: customURL.path) {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                }
            } else {
                // One UI 7 luminous silk mesh gradient
                LinearGradient(
                    colors: isDark
                        ? [Color(red: 2/255, green: 4/255, blue: 10/255), Color(red: 5/255, green: 10/255, blue: 24/255), Color(red: 2/255, green: 3/255, blue: 8/255)]
                        : [Color(red: 245/255, green: 249/255, blue: 255/255), Color(red: 231/255, green: 240/255, blue: 255/255), Color(red: 240/255, green: 235/255, blue: 255/255)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                RadialGradient(
                    colors: [oneUIBlue.opacity(isDark ? 0.42 : 0.36), Color.purple.opacity(isDark ? 0.16 : 0.14), .clear],
                    center: UnitPoint(x: 0.78, y: 0.20),
                    startRadius: 10,
                    endRadius: 340
                )

                RadialGradient(
                    colors: [Color(red: 79/255, green: 70/255, blue: 229/255).opacity(isDark ? 0.42 : 0.24), Color.cyan.opacity(0.14), .clear],
                    center: UnitPoint(x: 0.20, y: 0.75),
                    startRadius: 10,
                    endRadius: 320
                )
            }

            if dimWallpaper {
                Color.black.opacity(0.36)
            }
        }
        .ignoresSafeArea()
    }

    // MARK: - Top Utility Strip

    private var topUtilityBar: some View {
        HStack(spacing: 10) {
            Text("One UI 7 · Alt Container")
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .foregroundColor(isDark ? .white.opacity(0.88) : Color(red: 15/255, green: 23/255, blue: 42/255).opacity(0.82))

            Spacer()

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                themeSetting = isDark ? "light" : "dark"
            } label: {
                Image(systemName: isDark ? "sun.max.fill" : "moon.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(isDark ? .white : Color(red: 15/255, green: 23/255, blue: 42/255))
                    .frame(width: 34, height: 34)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay { Circle().strokeBorder(Color.white.opacity(isDark ? 0.14 : 0.7), lineWidth: 0.6) }
            }
            .buttonStyle(.plain)

            Button {
                activeSheet = .customize
            } label: {
                Image(systemName: "paintbrush.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .background(oneUIBlue, in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    // MARK: - Page 0: One UI 7 Clock + Containers Widget + 4-Col Squircle Grid

    private var homePage0: some View {
        let cols = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)
        return ScrollView(showsIndicators: false) {
            VStack(spacing: 16) {
                // One UI 7 Clock & Status Widget
                clockStatusWidget

                // Quick Data Containers Widget
                quickContainersWidget

                // 4-Column One UI 7 Squircle App Grid
                LazyVGrid(columns: cols, spacing: 18) {
                    ForEach(apps, id: \.self) { app in
                        oneUIAppTile(app)
                    }

                    // Hidden Apps Folder (One UI style)
                    oneUIFolderTile(
                        title: lcUI("hidden_folder"),
                        folderApps: sharedModel.isHiddenAppUnlocked ? hiddenApps : [],
                        isLocked: !sharedModel.isHiddenAppUnlocked
                    ) {
                        if sharedModel.isHiddenAppUnlocked {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                showHiddenOverlay = true
                            }
                        } else {
                            Task {
                                if (try? await LCUtils.authenticateUser()) == true {
                                    sharedModel.isHiddenAppUnlocked = true
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                        showHiddenOverlay = true
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
    }

    private var clockStatusWidget: some View {
        let hasCert = LCSharedUtils.certificatePassword() != nil
        return TimelineView(.periodic(from: .now, by: 15)) { context in
            let now = context.date
            let comps = Calendar.current.dateComponents([.hour, .minute], from: now)
            let hhmm = String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)

            Button {
                withAnimation { page = 1 }
            } label: {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(hhmm)
                            .font(.system(size: 46, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.primary)
                        Text(now.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 4) {
                        Text(hasCert ? "JIT-less" : lcUI("status_cert_missing"))
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(hasCert ? oneUIBlue : .orange)
                        Text("\(apps.count) \(lcUI("status_apps")) · \(sharedModel.appDataFolderNames.count) \(lcUI("status_containers"))")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(Color.white.opacity(isDark ? 0.12 : 0.78), lineWidth: 0.7)
                }
            }
            .buttonStyle(.plain)
        }
    }

    private var quickContainersWidget: some View {
        let names = Array(sharedModel.appDataFolderNames.prefix(3))
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Data Container")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(.primary)
                Spacer()
                Text("\(sharedModel.appDataFolderNames.count) \(lcUI("status_containers"))")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(oneUIBlue)
            }

            if names.isEmpty {
                Text(lcUI("no_apps_found"))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .padding(.vertical, 6)
            } else {
                HStack(spacing: 8) {
                    ForEach(Array(names.enumerated()), id: \.offset) { idx, folder in
                        let isActive = idx == selectedContainerIdx
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            selectedContainerIdx = idx
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Image(systemName: "folder.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                Text(folder)
                                    .font(.system(size: 11, weight: .bold))
                                    .lineLimit(1)
                            }
                            .foregroundColor(isActive ? .white : .primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(11)
                            .background(
                                isActive ? oneUIBlue : Color.primary.opacity(isDark ? 0.08 : 0.05),
                                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(Color.white.opacity(isDark ? 0.12 : 0.78), lineWidth: 0.7)
        }
    }

    // MARK: - Page 1: Container Storage & Quick Tools (One UI 7 Page 2)

    private var widgetsPage1: some View {
        let totalCount = max(1, sharedModel.appDataFolderNames.count)
        let previewFolders = Array(sharedModel.appDataFolderNames.prefix(5))
        return ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                // Storage & Containers Breakdown Card
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(lcUI("status_containers"))
                                .font(.system(size: 16, weight: .bold))
                            Text("\(sharedModel.appDataFolderNames.count) \(lcUI("status_containers")) · \(apps.count) \(lcUI("status_apps"))")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Text("\(apps.count)")
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                            .foregroundColor(oneUIBlue)
                    }

                    // Multi-segment One UI storage pill bar
                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            ForEach(Array(previewFolders.enumerated()), id: \.offset) { idx, _ in
                                Rectangle()
                                    .fill(barColors[idx % barColors.count])
                                    .frame(width: max(12, geo.size.width / CGFloat(max(1, previewFolders.count)) - 2))
                            }
                            if previewFolders.isEmpty {
                                Rectangle().fill(oneUIBlue.opacity(0.35))
                            }
                        }
                    }
                    .frame(height: 14)
                    .clipShape(Capsule())

                    if !previewFolders.isEmpty {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 6) {
                            ForEach(Array(previewFolders.enumerated()), id: \.offset) { idx, name in
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(barColors[idx % barColors.count])
                                        .frame(width: 8, height: 8)
                                    Text(name)
                                        .font(.system(size: 11.5))
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                }
                .padding(18)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(Color.white.opacity(isDark ? 0.12 : 0.78), lineWidth: 0.7)
                }

                // Quick Tools 2-Column Pill Grid (One UI 7 style)
                VStack(alignment: .leading, spacing: 12) {
                    Text(lcUI("all_settings"))
                        .font(.system(size: 15, weight: .bold))

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        if sharedModel.multiLCStatus != 2 {
                            oneUIQuickPill(title: "lc.tabView.sources".loc, symbol: "books.vertical.fill", active: true) {
                                activeSheet = .sources
                            }
                            oneUIQuickPill(title: "lc.tabView.tweaks".loc, symbol: "wrench.and.screwdriver.fill", active: true) {
                                activeSheet = .tweaks
                            }
                        }
                        oneUIQuickPill(title: lcUI("interface_home_screen"), symbol: "paintbrush.fill", active: false) {
                            activeSheet = .customize
                        }
                        oneUIQuickPill(title: "lc.tabView.settings".loc, symbol: "gearshape.fill", active: false) {
                            activeSheet = .settings
                        }
                    }
                }
                .padding(18)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(Color.white.opacity(isDark ? 0.12 : 0.78), lineWidth: 0.7)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 20)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
    }

    private func oneUIQuickPill(title: String, symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .background(active ? Color.white.opacity(0.22) : oneUIBlue.opacity(0.15), in: Circle())
                    .foregroundColor(active ? .white : oneUIBlue)
                Text(title)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(active ? .white : .primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(
                active ? oneUIBlue : Color.primary.opacity(isDark ? 0.08 : 0.05),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - One UI 7 Squircle Tiles

    private func oneUIAppTile(_ model: LCAppModel) -> some View {
        Button {
            handleAppTap(model)
        } label: {
            VStack(spacing: 7) {
                oneUISquircleIcon(model, size: 60)
                Text(model.appInfo.displayName() ?? model.displayName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { handleAppTap(model, skipContainerPicker: true) } label: { Label("lc.appBanner.run".loc, systemImage: "play.fill") }
            if #available(iOS 16.1, *) {
                Button { performLaunch(model, multitaskOverride: true) } label: { Label("lc.appBanner.multitask".loc, systemImage: "rectangle.on.rectangle") }
            }
            Button { activeSheet = .appSettings(model) } label: { Label("lc.tabView.settings".loc, systemImage: "gearshape") }
            Divider()
            Button(role: .destructive) { Task { await lcUninstallApp(model) } } label: { Label("lc.appBanner.uninstall".loc, systemImage: "trash") }
        }
    }

    private func oneUISquircleIcon(_ model: LCAppModel, size: CGFloat) -> some View {
        let radius = size * 0.34 // Signature Samsung One UI 7 squircle
        let uiImg = model.appInfo.iconIsDarkIcon(false)
        return Group {
            if let uiImg {
                Image(uiImage: uiImg)
                    .resizable()
                    .scaledToFill()
                    .scaleEffect(1.06)
            } else {
                ZStack {
                    LinearGradient(colors: [oneUIBlue, Color(red: 0, green: 82/255, blue: 204/255)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Text(String((model.appInfo.displayName() ?? model.displayName).prefix(2)).uppercased())
                        .font(.system(size: size * 0.32, weight: .bold))
                        .foregroundColor(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .shadow(color: .black.opacity(0.16), radius: 6, y: 3)
    }

    private func oneUIFolderTile(title: String, folderApps: [LCAppModel], isLocked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 60 * 0.34, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay {
                            RoundedRectangle(cornerRadius: 60 * 0.34, style: .continuous)
                                .strokeBorder(Color.white.opacity(isDark ? 0.14 : 0.78), lineWidth: 0.7)
                        }
                    if isLocked {
                        Image(systemName: "eye.slash.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(.secondary)
                    } else {
                        let top4 = Array(folderApps.prefix(4))
                        VStack(spacing: 4) {
                            HStack(spacing: 4) {
                                miniSquircle(top4, 0)
                                miniSquircle(top4, 1)
                            }
                            HStack(spacing: 4) {
                                miniSquircle(top4, 2)
                                miniSquircle(top4, 3)
                            }
                        }
                        .padding(8)
                    }
                }
                .frame(width: 60, height: 60)

                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.primary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func miniSquircle(_ list: [LCAppModel], _ idx: Int) -> some View {
        if idx < list.count {
            oneUISquircleIcon(list[idx], size: 20)
        } else {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.08))
                .frame(width: 20, height: 20)
        }
    }

    // MARK: - Bottom Area (One UI 7 Dots + Finder Pill + Floating Squircle Dock)

    private var bottomDockArea: some View {
        let dockApps = Array(apps.prefix(3))
        return VStack(spacing: 10) {
            HStack(spacing: 14) {
                HStack(spacing: 10) {
                    Button { withAnimation { page = 0 } } label: {
                        Image(systemName: "house.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(page == 0 ? (isDark ? .white : oneUIBlue) : .secondary.opacity(0.5))
                    }
                    .buttonStyle(.plain)

                    Button { withAnimation { page = 1 } } label: {
                        Circle()
                            .fill(page == 1 ? (isDark ? Color.white : oneUIBlue) : Color.secondary.opacity(0.45))
                            .frame(width: 7, height: 7)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    withAnimation(.easeOut(duration: 0.2)) { showAppDrawer = true }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11, weight: .bold))
                        Text(lcUI("search"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundColor(.primary)
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(Color.white.opacity(isDark ? 0.14 : 0.78), lineWidth: 0.6)
                    }
                }
                .buttonStyle(.plain)
            }

            // Floating One UI 7 Glass Dock
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                // App Drawer button
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { showAppDrawer = true }
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 54 * 0.34, style: .continuous)
                            .fill(LinearGradient(colors: [Color(red: 29/255, green: 146/255, blue: 1), Color(red: 0, green: 82/255, blue: 204/255)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        Image(systemName: "square.grid.2x2.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundColor(.white)
                    }
                    .frame(width: 54, height: 54)
                    .shadow(color: .black.opacity(0.16), radius: 6, y: 3)
                }
                .buttonStyle(.plain)

                ForEach(dockApps, id: \.self) { app in
                    Spacer(minLength: 0)
                    Button { handleAppTap(app) } label: {
                        oneUISquircleIcon(app, size: 54)
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 0)
                // Settings button
                Button { activeSheet = .settings } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 54 * 0.34, style: .continuous)
                            .fill(LinearGradient(colors: [Color(red: 124/255, green: 135/255, blue: 155/255), Color(red: 71/255, green: 85/255, blue: 105/255)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundColor(.white)
                    }
                    .frame(width: 54, height: 54)
                    .shadow(color: .black.opacity(0.16), radius: 6, y: 3)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .strokeBorder(Color.white.opacity(isDark ? 0.14 : 0.78), lineWidth: 0.7)
            }
            .shadow(color: .black.opacity(0.14), radius: 18, y: 6)
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 12)
        .frame(maxWidth: 560)
    }

    // MARK: - All Apps Drawer & Hidden Overlay

    private var appDrawerOverlay: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.18)) {
                        showAppDrawer = false
                        drawerSearch = ""
                    }
                }

            VStack(spacing: 14) {
                HStack {
                    Text(lcUI("cat_all_apps"))
                        .font(.system(size: 18, weight: .bold))
                    Spacer()
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) {
                            showAppDrawer = false
                            drawerSearch = ""
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 34, height: 34)
                            .background(Color.primary.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                }

                TextField(lcUI("search_apps"), text: $drawerSearch)
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 16) {
                        ForEach(filteredDrawerApps, id: \.self) { app in
                            Button {
                                showAppDrawer = false
                                drawerSearch = ""
                                handleAppTap(app)
                            } label: {
                                VStack(spacing: 6) {
                                    oneUISquircleIcon(app, size: 54)
                                    Text(app.appInfo.displayName() ?? app.displayName)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(maxHeight: 420)
            }
            .padding(20)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
            .padding(.horizontal, 18)
            .frame(maxWidth: 460)
        }
    }

    private var hiddenFolderOverlay: some View {
        ZStack {
            Color.black.opacity(0.5)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation { showHiddenOverlay = false }
                }

            VStack(spacing: 16) {
                Text(lcUI("hidden_folder"))
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(.white)

                if hiddenApps.isEmpty {
                    Text(lcUI("no_hidden_apps"))
                        .font(.system(size: 14))
                        .foregroundColor(.white.opacity(0.75))
                        .padding(.vertical, 36)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 18) {
                        ForEach(hiddenApps, id: \.self) { app in
                            oneUIAppTile(app)
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 340)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 34, style: .continuous))
        }
    }

    // MARK: - Sheet Content & Launching

    @ViewBuilder
    private func sheetContent(for sheet: ActiveSheet) -> some View {
        switch sheet {
        case .settings:
            LCSettingsView()
        case .customize:
            LCiOS18CustomizeSheet(onOpenFullSettings: { activeSheet = .settings })
        case .sources:
            LCSourcesView()
        case .tweaks:
            LCTweaksView()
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
}
