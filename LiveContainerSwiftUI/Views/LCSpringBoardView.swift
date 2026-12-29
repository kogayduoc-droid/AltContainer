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

    // Drag-to-reorder custom order
    @State private var customOrderIds: [String] = (LCUtils.appGroupUserDefault.stringArray(forKey: "LCiOS18CustomAppOrder") ?? [])
    /// Persisted Home grid slots (nil = intentionally empty cell for free placement).
    @State private var gridStoredSlots: [String?]? = lcLoadHomeGridSlots()
    /// Persisted widget row slots (nil = intentionally empty widget row).
    @State private var widgetRowSlots: [String?]? = lcLoadWidgetRowSlots()
    @State private var widgetHoverRow: Int?
    /// Unified Home slots mixing apps and widgets (nil = empty app cell,
    /// "gap" = empty 2-unit row, "w:<id>" = widget, "app:"/"folder:" = app slot).
    @State private var unifiedStoredSlots: [String?]? = lcLoadHomeUnifiedSlots()
    @State private var draggingAppId: String?
    // Drag-to-move widgets while editing the Home Screen
    @State private var draggingWidgetId: String?

    // Home folders: drag an app onto another app / a folder to stack it.
    @State private var draggingStackHoverId: String?
    @State private var stackTracker = LCAppStackTracker()

    // Manual home-grid drag (edit mode): finger-tracked DragGesture +
    // registered cell frames. Native onDrag/onDrop delivery misses drops
    // on transparent empty cells, so placement is computed from geometry.
    @State private var homeCellFrames: [Int: CGRect] = [:]
    @State private var homeDraggingKey: String?
    @State private var homeDragLocation: CGPoint = .zero
    @State private var homeDragHoverIndex: Int?
    @State private var homeDragHoverSince: Date?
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

    private var iconDimension: CGFloat {
        if isCompactLandscape {
            return 50
        } else if isWideLayout {
            return 66
        } else {
            return 62
        }
    }

    private func appKey(_ model: LCAppModel) -> String {
        model.appInfo.relativeBundlePath ?? model.bundleIdentifier
    }

    private var apps: [LCAppModel] {
        let base = sortManager.sortedApps
        guard !customOrderIds.isEmpty else { return base }
        let orderMap = Dictionary(uniqueKeysWithValues: customOrderIds.enumerated().map { ($1, $0) })
        return base.sorted { a, b in
            let ia = orderMap[appKey(a)] ?? Int.max
            let ib = orderMap[appKey(b)] ?? Int.max
            if ia != ib { return ia < ib }
            return false
        }
    }
    private var hiddenApps: [LCAppModel] { sortManager.sortedHiddenApps }

    private func groupedWidgetRows(_ widgets: [LCWidgetItem]) -> [[LCWidgetItem]] {
        var rows: [[LCWidgetItem]] = []
        var pendingSmall: [LCWidgetItem] = []
        for w in widgets {
            if w.size == .medium {
                if !pendingSmall.isEmpty {
                    rows.append(pendingSmall)
                    pendingSmall = []
                }
                rows.append([w])
            } else {
                pendingSmall.append(w)
                if pendingSmall.count == 2 {
                    rows.append(pendingSmall)
                    pendingSmall = []
                }
            }
        }
        if !pendingSmall.isEmpty {
            rows.append(pendingSmall)
        }
        return rows
    }

    /// Widget rows for display, including intentional empty rows (nil) from
    /// free placement. Persisted as row keys ("id1+id2") or nil per row.
    private var widgetRows: [[LCWidgetItem]?] {
        let flat = widgetStore.widgets
        let byId = Dictionary(flat.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard let stored = widgetRowSlots else {
            return groupedWidgetRows(flat).map { Optional($0) }
        }
        var result: [[LCWidgetItem]?] = []
        var seen = Set<String>()
        for item in stored {
            guard let raw = item else {
                result.append(nil)
                continue
            }
            var ids = raw.split(separator: "+").map(String.init).filter { byId[$0] != nil }
            if ids.contains(where: { byId[$0]?.size == .medium }) {
                ids = [ids.first(where: { byId[$0]?.size == .medium })!]
            }
            ids = Array(ids.prefix(2))
            let fresh = ids.filter { seen.insert($0).inserted }
            if !fresh.isEmpty {
                result.append(fresh.compactMap { byId[$0] })
            }
        }
        for row in groupedWidgetRows(flat.filter { !seen.contains($0.id) }) {
            result.append(row)
        }
        while result.last == nil {
            result.removeLast()
        }
        return result
    }

    private func saveWidgetRowSlots(_ rows: [[LCWidgetItem]?]) {
        let slots: [String?] = rows.map { $0?.map { $0.id }.joined(separator: "+") }
        widgetRowSlots = slots
        if let data = try? JSONEncoder().encode(slots) {
            LCUtils.appGroupUserDefault.set(data, forKey: "LCiOS18HomeWidgetRowSlots_v1")
        }
    }

    /// Rebuilds widget row slots from the flat order after a flat reorder
    /// (drop onto a widget / context-menu moves), preserving empty-row slots.
    private func rebuildWidgetRowSlotsAfterFlatReorder() {
        let nilIndexes = widgetRows.enumerated().compactMap { $0.element == nil ? $0.offset : nil }
        var rows: [[LCWidgetItem]?] = groupedWidgetRows(widgetStore.widgets).map { Optional($0) }
        for idx in nilIndexes.sorted() {
            rows.insert(nil, at: min(idx, rows.count))
        }
        while rows.last == nil {
            rows.removeLast()
        }
        saveWidgetRowSlots(rows)
    }

    /// Moves a dragged widget into the empty widget row at the given global
    /// row index (free placement, like apps).
    private func moveWidgetToEmptyRow(draggedId: String, targetRow: Int) {
        var rows = widgetRows
        guard let dragged = widgetStore.widgets.first(where: { $0.id == draggedId }) else { return }
        guard let srcRow = rows.firstIndex(where: { $0?.contains { $0.id == draggedId } ?? false }) else { return }
        rows[srcRow] = rows[srcRow]!.filter { $0.id != draggedId }
        if rows[srcRow]!.isEmpty {
            rows[srcRow] = nil
        }
        if targetRow >= rows.count {
            while rows.count <= targetRow {
                rows.append(nil)
            }
        }
        rows[targetRow] = [dragged]
        while rows.last == nil {
            rows.removeLast()
        }
        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
            saveWidgetRowSlots(rows)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// One slot on a Home page: either a single app, or a home folder
    /// (a folder with ≥2 apps collapses into a single slot, like an iOS folder).
    private enum HomeSlot: Identifiable {
        case app(LCAppModel)
        case folder(LCFolderItem)
        /// Intentionally empty cell (free placement: an app was placed past it).
        case empty(Int)

        var id: String {
            switch self {
            case .app(let model): return "app-\(model.appInfo.relativeBundlePath ?? model.bundleIdentifier)"
            case .folder(let folder): return "folder-\(folder.id)"
            case .empty(let index): return "empty-\(index)"
            }
        }
    }

    private enum HomeRow: Identifiable {
        case apps([(slot: HomeSlot, index: Int)])
        case widgets([(widget: LCWidgetItem, index: Int)])
        case gap(index: Int)

        var id: String {
            switch self {
            case .apps(let cells): return "apps-\(cells.first?.index ?? 0)"
            case .widgets(let widgets): return "widgets-\(widgets.map { $0.widget.id }.joined(separator: "+"))"
            case .gap(let index): return "gap-\(index)"
            }
        }

        /// Height units: app row = 1, widget/gap row = 2 (page budget = maxIconRowsPerPage).
        var units: Int {
            switch self {
            case .apps: return 1
            case .widgets, .gap: return 2
            }
        }
    }

    private struct HomePageModel {
        var rows: [HomeRow]
    }

    // MARK: - Home grid slots (free placement with empty cells)

    private func homeSlotKey(forAppKey key: String) -> String { "app:" + key }
    private func folderSlotKey(_ id: String) -> String { "folder:" + id }

    /// Display key for an app: its folder tile key when the app currently sits
    /// in a collapsed folder (≥2 members), otherwise its own app key.
    private func displaySlotKey(forApp model: LCAppModel, orderedApps: [LCAppModel]) -> String {
        let key = appKey(model)
        if let folder = folderStore.folder(containing: key),
           folderStore.resolvedApps(in: folder, from: orderedApps).count >= 2 {
            return folderSlotKey(folder.id)
        }
        return homeSlotKey(forAppKey: key)
    }

    /// Reconciles persisted grid slots (nil = empty cell) against the current
    /// base display keys: stale keys drop, app/folder transitions map to the
    /// current display key, missing keys append at the end, trailing empty
    /// cells prune.
    private func reconciledGridSlots(baseKeys: [String], orderedApps: [LCAppModel]) -> [String?] {
        guard let stored = gridStoredSlots else {
            return baseKeys.map { Optional($0) }
        }
        let appByKey = Dictionary(orderedApps.map { (appKey($0), $0) }, uniquingKeysWith: { first, _ in first })
        var result: [String?] = []
        var seen = Set<String>()
        for item in stored {
            guard let raw = item else {
                result.append(nil)
                continue
            }
            var resolved: String? = nil
            if raw.hasPrefix("app:") {
                let k = String(raw.dropFirst(4))
                if let app = appByKey[k] {
                    resolved = displaySlotKey(forApp: app, orderedApps: orderedApps)
                }
            } else if raw.hasPrefix("folder:") {
                let fid = String(raw.dropFirst(7))
                if let folder = folderStore.folder(id: fid) {
                    if folderStore.resolvedApps(in: folder, from: orderedApps).count >= 2 {
                        resolved = raw
                    } else if let firstKey = folder.appKeys.first(where: { appByKey[$0] != nil }),
                              let app = appByKey[firstKey] {
                        resolved = displaySlotKey(forApp: app, orderedApps: orderedApps)
                    }
                }
            }
            if let resolved, seen.insert(resolved).inserted {
                result.append(resolved)
            }
        }
        for k in baseKeys where !seen.contains(k) {
            result.append(k)
            seen.insert(k)
        }
        while result.last == nil {
            result.removeLast()
        }
        return result
    }

    private func saveGridSlots(_ slots: [String?]) {
        gridStoredSlots = slots
        if let data = try? JSONEncoder().encode(slots) {
            LCUtils.appGroupUserDefault.set(data, forKey: "LCiOS18HomeGridSlots_v1")
        }
    }

    private func currentGridSlotKeys() -> [String?] {
        displaySlots.map { slot -> String? in
            switch slot {
            case .app(let model): return homeSlotKey(forAppKey: appKey(model))
            case .folder(let folder): return folderSlotKey(folder.id)
            case .empty: return nil
            }
        }
    }

    /// Keeps the legacy app-level custom order in sync with the grid so other
    /// features (folder member order, Dock fallback, sorting) stay consistent.
    private func syncCustomOrder(from slots: [String?]) {
        var order: [String] = []
        var seen = Set<String>()
        for item in slots {
            guard let raw = item else { continue }
            if raw.hasPrefix("app:") {
                let k = String(raw.dropFirst(4))
                if seen.insert(k).inserted { order.append(k) }
            } else if raw.hasPrefix("folder:") {
                let fid = String(raw.dropFirst(7))
                if let folder = folderStore.folder(id: fid) {
                    for k in folder.appKeys where seen.insert(k).inserted {
                        order.append(k)
                    }
                }
            }
        }
        for app in apps {
            let k = appKey(app)
            if seen.insert(k).inserted { order.append(k) }
        }
        customOrderIds = order
        LCUtils.appGroupUserDefault.set(order, forKey: "LCiOS18CustomAppOrder")
    }

    /// Moves a dragged app (or its folder tile) to a target grid index,
    /// padding with empty cells when the target lies past the last item.
    private func moveHomeSlot(draggedAppKey: String, toGridIndex target: Int) {
        var slots = currentGridSlotKeys()
        let draggedDisplayKey: String
        if let folder = folderStore.folder(containing: draggedAppKey),
           folderStore.resolvedApps(in: folder, from: apps).count >= 2 {
            draggedDisplayKey = folderSlotKey(folder.id)
        } else {
            draggedDisplayKey = homeSlotKey(forAppKey: draggedAppKey)
        }
        guard let from = slots.firstIndex(of: draggedDisplayKey) else { return }
        if target >= slots.count {
            while slots.count <= target {
                slots.append(nil)
            }
        }
        slots.remove(at: from)
        slots.insert(draggedDisplayKey, at: min(target, slots.count))
        while slots.last == nil {
            slots.removeLast()
        }
        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
            saveGridSlots(slots)
        }
        syncCustomOrder(from: slots)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// Flat display order: apps in grid order (with intentional empty cells),
    /// each collapsed home folder (≥2 existing members) as a single slot.
    private var displaySlots: [HomeSlot] {
        let orderedApps = apps
        var slotByKey: [String: HomeSlot] = [:]
        var baseKeys: [String] = []
        var seenFolderIds = Set<String>()
        for app in orderedApps {
            let key = appKey(app)
            if let folder = folderStore.folder(containing: key),
               folderStore.resolvedApps(in: folder, from: orderedApps).count >= 2 {
                if seenFolderIds.insert(folder.id).inserted {
                    let sk = folderSlotKey(folder.id)
                    baseKeys.append(sk)
                    slotByKey[sk] = .folder(folder)
                }
            } else {
                let sk = homeSlotKey(forAppKey: key)
                baseKeys.append(sk)
                slotByKey[sk] = .app(app)
            }
        }
        let grid = reconciledGridSlots(baseKeys: baseKeys, orderedApps: orderedApps)
        return grid.enumerated().map { idx, key in
            guard let key, let slot = slotByKey[key] else { return .empty(idx) }
            return slot
        }
    }

    private var maxWidgetRowsPerPage: Int {
        isCompactLandscape ? 1 : 2
    }

    private var maxIconRowsPerPage: Int {
        if isCompactLandscape { return 3 }
        return 5
    }

    private func appSlotCapacity(forWidgetRows wRows: Int) -> Int {
        // Portrait: a widget row takes the height of 2 icon rows.
        // Compact landscape: the widget row is height-capped (~1 icon row), so a
        // landscape page holds the widget plus the first rows of icons and the
        // rest flows to the next landscape page (fill-first, never skip ahead).
        let rowsPerWidgetRow = isCompactLandscape ? 1 : 2
        let remainingIconRows = max(0, maxIconRowsPerPage - wRows * rowsPerWidgetRow)
        return remainingIconRows * columnCount
    }

    // MARK: - Unified free-placement slots (apps + widgets on one page)

    private func saveUnifiedSlots(_ slots: [String?]) {
        unifiedStoredSlots = slots
        if let data = try? JSONEncoder().encode(slots) {
            LCUtils.appGroupUserDefault.set(data, forKey: "LCiOS18HomeUnifiedSlots_v1")
        }
        syncCustomOrder(from: slots)
    }

    private func pruneTrailingUnified(_ slots: inout [String?]) {
        while let last = slots.last, last == nil || last == "gap" {
            slots.removeLast()
        }
    }

    private func seedUnifiedSlots() -> [String?] {
        var out: [String?] = []
        for row in widgetRows {
            if let row {
                for w in row {
                    out.append("w:" + w.id)
                }
            } else {
                out.append("gap")
            }
        }
        out.append(contentsOf: currentGridSlotKeys())
        pruneTrailingUnified(&out)
        return out
    }

    private func reconciledUnifiedSlots() -> [String?] {
        guard let stored = unifiedStoredSlots else {
            return seedUnifiedSlots()
        }
        let orderedApps = apps
        let appByKey = Dictionary(orderedApps.map { (appKey($0), $0) }, uniquingKeysWith: { first, _ in first })
        let widgetIds = Set(widgetStore.widgets.map { $0.id })
        var result: [String?] = []
        var seen = Set<String>()
        for item in stored {
            guard let raw = item else {
                result.append(nil)
                continue
            }
            if raw == "gap" {
                result.append("gap")
                continue
            }
            if raw.hasPrefix("w:") {
                let wid = String(raw.dropFirst(2))
                if widgetIds.contains(wid), seen.insert(raw).inserted {
                    result.append(raw)
                }
                continue
            }
            var resolved: String? = nil
            if raw.hasPrefix("app:") {
                let k = String(raw.dropFirst(4))
                if let app = appByKey[k] {
                    resolved = displaySlotKey(forApp: app, orderedApps: orderedApps)
                }
            } else if raw.hasPrefix("folder:") {
                let fid = String(raw.dropFirst(7))
                if let folder = folderStore.folder(id: fid) {
                    if folderStore.resolvedApps(in: folder, from: orderedApps).count >= 2 {
                        resolved = raw
                    } else if let firstKey = folder.appKeys.first(where: { appByKey[$0] != nil }),
                              let app = appByKey[firstKey] {
                        resolved = displaySlotKey(forApp: app, orderedApps: orderedApps)
                    }
                }
            }
            if let resolved, seen.insert(resolved).inserted {
                result.append(resolved)
            }
        }
        // Missing widgets first (flat order), then missing apps (display order).
        for w in widgetStore.widgets where !seen.contains("w:" + w.id) {
            let key = "w:" + w.id
            result.append(key)
            seen.insert(key)
        }
        for app in orderedApps {
            let dk = displaySlotKey(forApp: app, orderedApps: orderedApps)
            if seen.insert(dk).inserted {
                result.append(dk)
            }
        }
        pruneTrailingUnified(&result)
        return result
    }

    private func homeSlot(forUnifiedKey key: String, orderedApps: [LCAppModel]) -> HomeSlot? {
        if key.hasPrefix("app:") {
            let k = String(key.dropFirst(4))
            return orderedApps.first(where: { appKey($0) == k }).map { HomeSlot.app($0) }
        }
        if key.hasPrefix("folder:") {
            let fid = String(key.dropFirst(7))
            return folderStore.folder(id: fid).map { HomeSlot.folder($0) }
        }
        return nil
    }

    /// Unified slots grouped into visual rows: consecutive app/empty entries
    /// chunk into app rows of `columnCount`; widgets form their own rows
    /// (two consecutive small widgets share a row, like before).
    private var unifiedRows: [HomeRow] {
        let slots = reconciledUnifiedSlots()
        let orderedApps = apps
        let widgetById = Dictionary(widgetStore.widgets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var rows: [HomeRow] = []
        var buffer: [(slot: HomeSlot, index: Int)] = []

        func flushApps() {
            guard !buffer.isEmpty else { return }
            var start = 0
            while start < buffer.count {
                let end = min(start + columnCount, buffer.count)
                rows.append(.apps(Array(buffer[start..<end])))
                start = end
            }
            buffer.removeAll()
        }

        for (idx, raw) in slots.enumerated() {
            switch raw {
            case .none:
                buffer.append((slot: .empty(idx), index: idx))
            case .some(let value) where value == "gap":
                flushApps()
                rows.append(.gap(index: idx))
            case .some(let value) where value.hasPrefix("w:"):
                let wid = String(value.dropFirst(2))
                guard let widget = widgetById[wid] else { continue }
                if widget.size == .medium {
                    flushApps()
                    rows.append(.widgets([(widget: widget, index: idx)]))
                } else if buffer.isEmpty, case .widgets(let lastRow) = rows.last, lastRow.count == 1, lastRow.first?.widget.size == .small {
                    rows[rows.count - 1] = .widgets(lastRow + [(widget: widget, index: idx)])
                } else {
                    flushApps()
                    rows.append(.widgets([(widget: widget, index: idx)]))
                }
            case .some(let value):
                buffer.append((slot: homeSlot(forUnifiedKey: value, orderedApps: orderedApps) ?? .empty(idx), index: idx))
            }
        }
        flushApps()
        return rows
    }

    private func moveUnifiedSlot(from: Int, to target: Int) {
        var slots = reconciledUnifiedSlots()
        guard slots.indices.contains(from) else { return }
        if target >= slots.count {
            while slots.count <= target {
                slots.append(nil)
            }
        }
        let item = slots.remove(at: from)
        slots.insert(item, at: min(target, slots.count))
        pruneTrailingUnified(&slots)
        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
            saveUnifiedSlots(slots)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func moveUnifiedApp(draggedAppKey: String, toIndex target: Int) {
        let draggedDisplayKey: String
        if let folder = folderStore.folder(containing: draggedAppKey),
           folderStore.resolvedApps(in: folder, from: apps).count >= 2 {
            draggedDisplayKey = folderSlotKey(folder.id)
        } else {
            draggedDisplayKey = homeSlotKey(forAppKey: draggedAppKey)
        }
        guard let from = reconciledUnifiedSlots().firstIndex(of: draggedDisplayKey) else { return }
        moveUnifiedSlot(from: from, to: target)
    }

    private func moveUnifiedWidget(widgetId: String, toIndex target: Int) {
        guard let from = reconciledUnifiedSlots().firstIndex(of: "w:" + widgetId) else { return }
        moveUnifiedSlot(from: from, to: target)
    }

    private func moveUnifiedWidgetByEntryOffset(_ widgetId: String, _ offset: Int) {
        var slots = reconciledUnifiedSlots()
        let key = "w:" + widgetId
        guard let idx = slots.firstIndex(of: key) else { return }
        let widgetIndexes = slots.enumerated().compactMap { ($0.element?.hasPrefix("w:") ?? false) ? $0.offset : nil }
        guard let pos = widgetIndexes.firstIndex(of: idx) else { return }
        let targetPos = pos + offset
        guard widgetIndexes.indices.contains(targetPos) else { return }
        slots.swapAt(idx, widgetIndexes[targetPos])
        pruneTrailingUnified(&slots)
        saveUnifiedSlots(slots)
    }

    private func moveUnifiedWidgetToFirstEntry(_ widgetId: String) {
        var slots = reconciledUnifiedSlots()
        let key = "w:" + widgetId
        guard let idx = slots.firstIndex(of: key) else { return }
        slots.remove(at: idx)
        if let firstWidget = slots.firstIndex(where: { $0?.hasPrefix("w:") ?? false }) {
            slots.insert(key, at: firstWidget)
        } else {
            slots.insert(key, at: 0)
        }
        pruneTrailingUnified(&slots)
        saveUnifiedSlots(slots)
    }

    // MARK: - Manual home-grid drag (edit mode, finger-tracked)

    private func homeDragGesture(key: String) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("lcHomeCoords"))
            .onChanged { value in
                updateHomeDrag(key: key, location: value.location)
            }
            .onEnded { _ in
                endHomeDrag()
            }
    }

    private func updateHomeDrag(key: String, location: CGPoint) {
        if homeDraggingKey == nil {
            homeDraggingKey = key
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            if !isEditing {
                isEditing = true
            }
        }
        homeDragLocation = location
        let pageCells = homeCellFrames.filter { ($0.key / 100000) == page }
        let hovered: Int?
        if let rawKey = pageCells
            .filter({ $0.value.contains(location) })
            .min(by: { $0.value.width * $0.value.height < $1.value.width * $1.value.height })?.key {
            hovered = rawKey % 100000
        } else if let nearest = pageCells
            .map({ ($0.key, hypot($0.value.midX - location.x, $0.value.midY - location.y)) })
            .filter({ $0.1 < 56 })
            .min(by: { $0.1 < $1.1 })?.0 {
            hovered = nearest % 100000
        } else {
            hovered = nil
        }
        if hovered != homeDragHoverIndex {
            homeDragHoverIndex = hovered
            homeDragHoverSince = hovered != nil ? Date() : nil
            if hovered != nil {
                UISelectionFeedbackGenerator().selectionChanged()
            }
            refreshHomeDragHoverHighlight()
        }
    }

    private func refreshHomeDragHoverHighlight() {
        widgetHoverRow = nil
        guard homeDraggingKey != nil, let idx = homeDragHoverIndex else {
            draggingStackHoverId = nil
            return
        }
        let slots = reconciledUnifiedSlots()
        guard slots.indices.contains(idx), let raw = slots[idx] else {
            draggingStackHoverId = "empty-\(idx)"
            return
        }
        if raw == "gap" {
            widgetHoverRow = idx
            draggingStackHoverId = "empty-\(idx)"
        } else if raw.hasPrefix("folder:") {
            draggingStackHoverId = "folder-" + String(raw.dropFirst(7))
        } else if raw.hasPrefix("app:") {
            draggingStackHoverId = String(raw.dropFirst(4))
        } else {
            draggingStackHoverId = "empty-\(idx)"
        }
    }

    private func endHomeDrag() {
        let key = homeDraggingKey
        let target = homeDragHoverIndex
        let held = homeDragHoverSince.map { Date().timeIntervalSince($0) } ?? 0
        homeDraggingKey = nil
        homeDragHoverIndex = nil
        homeDragHoverSince = nil
        draggingStackHoverId = nil
        widgetHoverRow = nil
        guard let key = key, let target = target else { return }

        let slots = reconciledUnifiedSlots()
        let isPlainApp = !key.hasPrefix("folder:") && !key.hasPrefix("w:")

        // Hold an app over another app/folder briefly to stack (like iOS).
        if isPlainApp, held >= 0.45, slots.indices.contains(target), let raw = slots[target] {
            if raw.hasPrefix("app:") {
                let targetKey = String(raw.dropFirst(4))
                if targetKey != key {
                    stackDraggedApp(key, ontoKey: targetKey)
                    return
                }
            } else if raw.hasPrefix("folder:") {
                let fid = String(raw.dropFirst(7))
                if let folder = folderStore.folder(id: fid),
                   let first = folderStore.resolvedApps(in: folder, from: apps).first {
                    stackDraggedApp(key, ontoKey: appKey(first))
                    return
                }
            }
        }

        if key.hasPrefix("folder:") {
            if let from = slots.firstIndex(of: key) {
                moveUnifiedSlot(from: from, to: target)
            }
        } else if key.hasPrefix("w:") {
            moveUnifiedWidget(widgetId: String(key.dropFirst(2)), toIndex: target)
        } else {
            moveUnifiedApp(draggedAppKey: key, toIndex: target)
        }
    }

    @ViewBuilder
    private func homeDragPreview(key: String) -> some View {
        Group {
            if key.hasPrefix("folder:") {
                let fid = String(key.dropFirst(7))
                if let folder = folderStore.folder(id: fid) {
                    folderPreviewIcon(folder)
                }
            } else if key.hasPrefix("w:") {
                let wid = String(key.dropFirst(2))
                let widget = widgetStore.widgets.first(where: { $0.id == wid })
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.white.opacity(0.92))
                    Image(systemName: widgetSymbol(widget?.kind))
                        .font(.system(size: 30, weight: .medium))
                        .foregroundColor(.black.opacity(0.6))
                }
                .frame(width: 130, height: 86)
            } else if let model = apps.first(where: { appKey($0) == key }) {
                styledAppIcon(model, size: iconDimension)
            }
        }
        .scaleEffect(1.18)
        .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
    }

    private func widgetSymbol(_ kind: LCWidgetKind?) -> String {
        switch kind {
        case .some(.media): return "photo.on.rectangle.angled"
        case .some(.weather): return "cloud.sun.fill"
        case .some(.appStatus): return "square.grid.2x2.fill"
        case .some(.clock): return "clock.fill"
        case .some(.battery): return "battery.100"
        case .none: return "square.grid.2x2"
        }
    }

    private func folderPreviewIcon(_ folder: LCFolderItem) -> some View {
        let members = folderStore.resolvedApps(in: folder, from: apps)
        let cellGap: CGFloat = 4
        let cell: CGFloat = max(18, floor((iconDimension - 12 - cellGap) / 2))
        return VStack(spacing: cellGap) {
            HStack(spacing: cellGap) {
                folderMiniCell(members, index: 0, size: cell)
                folderMiniCell(members, index: 1, size: cell)
            }
            HStack(spacing: cellGap) {
                folderMiniCell(members, index: 2, size: cell)
                folderMiniCell(members, index: 3, size: cell)
            }
        }
        .padding(6)
        .frame(width: iconDimension, height: iconDimension)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: iconDimension * 0.225, style: .continuous))
    }

    /// Unified pagination: rows pack into pages by height units (app row = 1,
    /// widget/gap row = 2; page budget = maxIconRowsPerPage). Apps and widgets
    /// can therefore sit anywhere on a page, with intentional gaps.
    private var homePages: [HomePageModel] {
        var pages: [HomePageModel] = []
        var current: [HomeRow] = []
        var used = 0
        let capacity = maxIconRowsPerPage
        for row in unifiedRows {
            if used + row.units > capacity && !current.isEmpty {
                pages.append(HomePageModel(rows: current))
                current = []
                used = 0
            }
            current.append(row)
            used += row.units
        }
        pages.append(HomePageModel(rows: current))
        return pages
    }

    private var pageCount: Int { homePages.count + 1 }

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
                        if page < homePages.count {
                            leftLandscapeDock
                                .transition(.move(edge: .leading).combined(with: .opacity))
                        }

                        TabView(selection: $page) {
                            ForEach(0..<pageCount, id: \.self) { index in
                                Group {
                                    if index < homePages.count {
                                        homeGridPage(homePages[index], pageIndex: index)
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
                                    if index < homePages.count {
                                        homeGridPage(homePages[index], pageIndex: index)
                                    } else {
                                        appLibraryPage
                                    }
                                }
                                .tag(index)
                            }
                        }
                        .tabViewStyle(.page(indexDisplayMode: .never))

                        bottomArea
                            .opacity(page < homePages.count ? 1 : 0)
                            .offset(y: page < homePages.count ? 0 : 28)
                            .allowsHitTesting(page < homePages.count)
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

            if let dragKey = homeDraggingKey {
                homeDragPreview(key: dragKey)
                    .position(x: homeDragLocation.x, y: homeDragLocation.y)
                    .allowsHitTesting(false)
                    .zIndex(80)
            }
        }
        .coordinateSpace(name: "lcHomeCoords")
        .onPreferenceChange(LCHomeCellFrameKey.self) { homeCellFrames = $0 }
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        screenHeight = geo.size.height
                        isLandscape = geo.size.width > geo.size.height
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

    // MARK: - Wallpaper

    private var wallpaperLayer: some View {
        let customURL = LCWallpaperManager.currentWallpaperURL(filename: wallpaperFile)

        return ZStack {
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
                    } else if wallpaperType == "image", let customURL, let uiImg = UIImage(contentsOfFile: customURL.path) {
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
                .animation(.easeInOut(duration: 0.3), value: dimWallpaper)
        }
        .ignoresSafeArea()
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

    // MARK: - Home Grid Page (Fixed iPhone-style Paged Layout, No Vertical Scroll)

    private func homeGridPage(_ pageModel: HomePageModel, pageIndex: Int) -> some View {
        let usedUnits = pageModel.rows.reduce(0) { $0 + $1.units }
        let remainingUnits = max(0, maxIconRowsPerPage - usedUnits)
        // Last unified entry index shown on this page (-1 when the page is empty).
        let pageLastEntryIndex = pageModel.rows.reduce(-1) { result, row in
            switch row {
            case .apps(let cells): return max(result, cells.last?.index ?? result)
            case .widgets(let widgets): return max(result, widgets.last?.index ?? result)
            case .gap(let idx): return max(result, idx)
            }
        }

        return VStack(spacing: isCompactLandscape ? 10 : 14) {
            ForEach(pageModel.rows) { row in
                switch row {
                case .apps(let cells):
                    LazyVGrid(columns: iconColumns, spacing: isCompactLandscape ? 12 : (isWideLayout ? 24 : 16)) {
                        ForEach(Array(cells.enumerated()), id: \.element.slot.id) { localIdx, cell in
                            homeSlotView(cell.slot, index: localIdx, gridIndex: cell.index, pageIndex: pageIndex)
                        }
                    }
                    .padding(.horizontal, isWideLayout ? 32 : 18)
                case .widgets(let widgets):
                    widgetRowView(widgets, pageIndex: pageIndex)
                        .padding(.horizontal, isWideLayout ? 32 : 18)
                case .gap(let idx):
                    emptyWidgetRow(rowIndex: idx, pageIndex: pageIndex)
                        .padding(.horizontal, isWideLayout ? 32 : 18)
                }
            }

            // Trailing empty app rows fill the rest of EVERY page (not just
            // the last): drop targets so apps and widgets can be placed in
            // the empty space below the content anywhere on the page.
            // Dropping there inserts entries which then re-paginate.
            ForEach(0..<remainingUnits, id: \.self) { unit in
                LazyVGrid(columns: iconColumns, spacing: isCompactLandscape ? 12 : (isWideLayout ? 24 : 16)) {
                    ForEach(0..<columnCount, id: \.self) { col in
                        emptyDropCell(gridIndex: pageLastEntryIndex + 1 + unit * columnCount + col, pageIndex: pageIndex)
                    }
                }
                .padding(.horizontal, isWideLayout ? 32 : 18)
            }

            Spacer(minLength: 0)
        }
        .padding(.top, isCompactLandscape ? 6 : 10)
        .padding(.bottom, isLandscape ? 8 : 158)
        .frame(maxWidth: isLandscape ? 1100 : 900)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.5) {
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
    }

    /// Empty 2-unit row in the unified Home layout (drop target for free placement).
    @ViewBuilder
    private func emptyWidgetRow(rowIndex: Int, pageIndex: Int) -> some View {
        let isHover = widgetHoverRow == rowIndex
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(isHover ? Color.white.opacity(0.16) : Color.clear)
            .overlay {
                if isEditing {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.white.opacity(isHover ? 0.7 : 0.28), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: isCompactLandscape ? 124 : 170)
            .lcHomeCellFrame(page: pageIndex, index: rowIndex)
            .onDrop(of: [.text], delegate: LCWidgetGridDropDelegate(
                targetWidgetId: nil,
                targetUnifiedIndex: rowIndex,
                isEmptyTarget: true,
                hoverRow: $widgetHoverRow,
                draggingId: $draggingWidgetId,
                draggingAppId: $draggingAppId,
                onMoveWidget: { draggedId, target in
                    moveUnifiedWidget(widgetId: draggedId, toIndex: target)
                },
                onMoveApp: { draggedKey, target in
                    moveUnifiedApp(draggedAppKey: draggedKey, toIndex: target)
                }
            ))
    }

    private func widgetRowView(_ widgets: [(widget: LCWidgetItem, index: Int)], pageIndex: Int) -> some View {
        let capHeight: CGFloat? = isCompactLandscape ? 124 : nil
        return VStack(spacing: 0) {
            if let first = widgets.first, first.widget.size == .medium {
                let angle: Double = isEditing ? (first.index.isMultiple(of: 2) ? (jigglePhase ? 0.9 : -0.9) : (jigglePhase ? -0.9 : 0.9)) : 0
                homeWidget(first.widget, jiggleAngle: angle, maxHeightOverride: capHeight, unifiedIndex: first.index, pageIndex: pageIndex)
            } else {
                HStack(spacing: 14) {
                    ForEach(Array(widgets.enumerated()), id: \.element.widget.id) { _, pair in
                        let angle: Double = isEditing ? (pair.index.isMultiple(of: 2) ? (jigglePhase ? 1.1 : -1.1) : (jigglePhase ? -1.1 : 1.1)) : 0
                        homeWidget(pair.widget, jiggleAngle: angle, maxHeightOverride: capHeight, unifiedIndex: pair.index, pageIndex: pageIndex)
                    }
                    if widgets.count == 1 {
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: 1)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func homeWidget(_ w: LCWidgetItem, jiggleAngle angle: Double, maxHeightOverride capHeight: CGFloat?, unifiedIndex: Int, pageIndex: Int) -> some View {
        let widgetView = LCHomeWidgetView(
            item: w,
            isEditing: isEditing,
            jiggleAngle: angle,
            maxHeightOverride: capHeight,
            onMoveUp: {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    widgetStore.moveWidget(id: w.id, offset: -1)
                    moveUnifiedWidgetByEntryOffset(w.id, -1)
                }
            },
            onMoveDown: {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    widgetStore.moveWidget(id: w.id, offset: 1)
                    moveUnifiedWidgetByEntryOffset(w.id, 1)
                }
            },
            onRemove: {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                    widgetStore.removeWidget(id: w.id)
                }
            }
        )
        .lcHomeCellFrame(page: pageIndex, index: unifiedIndex)
        .contextMenu {
            if w.kind == .media {
                Button {
                    LCWidgetMediaPickerPresenter.shared.presentPicker(for: w.id)
                } label: {
                    Label(lcUI("widget_pick_media"), systemImage: "photo.on.rectangle.angled")
                }
                Button {
                    activeSheet = .adjustWidgetMedia(w.id)
                } label: {
                    Label(lcUI("widget_adjust_media"), systemImage: "crop")
                }
            }
            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    widgetStore.moveWidget(id: w.id, offset: -1)
                }
            } label: {
                Label(lcUI("move_up"), systemImage: "arrow.up")
            }
            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    widgetStore.moveWidget(id: w.id, offset: 1)
                }
            } label: {
                Label(lcUI("move_down"), systemImage: "arrow.down")
            }
            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    widgetStore.moveWidgetToTop(id: w.id)
                    moveUnifiedWidgetToFirstEntry(w.id)
                }
            } label: {
                Label(lcUI("move_widget"), systemImage: "square.grid.2x2")
            }
        }

        if isEditing {
            // Same finger-tracked manual drag as apps/folders: touch and
            // slide to pick the widget up, drop it on any cell (app,
            // empty, gap row or another widget). Long-press still shows
            // the widget context menu (Pick Media / move actions).
            widgetView
                .opacity(homeDraggingKey == "w:" + w.id ? 0.25 : 1.0)
                .scaleEffect(homeDragHoverIndex == unifiedIndex && homeDraggingKey != "w:" + w.id ? 1.04 : 1.0)
                .animation(.spring(response: 0.2, dampingFraction: 0.7), value: homeDragHoverIndex)
                .lcHomeDrag(enabled: true, gesture: homeDragGesture(key: "w:" + w.id))
        } else {
            widgetView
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

    /// Invisible (faintly dashed in edit mode) empty grid cell that accepts
    /// app drops, enabling free placement anywhere in the page.
    @ViewBuilder
    private func emptyDropCell(gridIndex: Int, pageIndex: Int) -> some View {
        let isHover = draggingStackHoverId == "empty-\(gridIndex)"
        ZStack {
            RoundedRectangle(cornerRadius: iconDimension * 0.225, style: .continuous)
                .fill(isHover ? Color.white.opacity(0.22) : Color.clear)
                .frame(width: iconDimension, height: iconDimension)
                .overlay {
                    if isEditing {
                        RoundedRectangle(cornerRadius: iconDimension * 0.225, style: .continuous)
                            .strokeBorder(Color.white.opacity(isHover ? 0.75 : 0.28), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    }
                }
            Color.clear
                .frame(width: iconDimension + 16, height: iconDimension + 24)
        }
        .contentShape(Rectangle())
        .lcHomeCellFrame(page: pageIndex, index: gridIndex)
        .onDrop(of: [.text], delegate: LCAppGridDropDelegate(
            targetSlotKey: nil,
            targetAppKey: nil,
            targetGridIndex: gridIndex,
            hoverId: "empty-\(gridIndex)",
            draggingId: $draggingAppId,
            draggingWidgetId: $draggingWidgetId,
            stackHoverId: $draggingStackHoverId,
            tracker: stackTracker,
            allowGrouping: false,
            stackDelay: 0,
            onMove: { draggedKey, targetIndex in
                moveUnifiedApp(draggedAppKey: draggedKey, toIndex: targetIndex)
            },
            onMoveWidget: { draggedWidgetId, targetIndex in
                moveUnifiedWidget(widgetId: draggedWidgetId, toIndex: targetIndex)
            },
            onGroup: { _, _ in }
        ))
    }

    @ViewBuilder
    private func homeSlotView(_ slot: HomeSlot, index: Int, gridIndex: Int, pageIndex: Int) -> some View {
        switch slot {
        case .app(let app):
            let key = appKey(app)
            appTile(app, index: index)
                .scaleEffect(draggingStackHoverId == key ? 1.12 : 1.0)
                .animation(.spring(response: 0.2, dampingFraction: 0.7), value: draggingStackHoverId)
                .opacity(homeDraggingKey == key ? 0.25 : 1.0)
                .lcHomeCellFrame(page: pageIndex, index: gridIndex)
                .lcHomeDrag(enabled: isEditing, gesture: homeDragGesture(key: key))
                .onDrop(of: [.text], delegate: LCAppGridDropDelegate(
                    targetSlotKey: homeSlotKey(forAppKey: key),
                    targetAppKey: key,
                    targetGridIndex: gridIndex,
                    hoverId: key,
                    draggingId: $draggingAppId,
                    draggingWidgetId: $draggingWidgetId,
                    stackHoverId: $draggingStackHoverId,
                    tracker: stackTracker,
                    allowGrouping: isEditing,
                    stackDelay: 0.45,
                    onMove: { draggedKey, targetIndex in
                        moveUnifiedApp(draggedAppKey: draggedKey, toIndex: targetIndex)
                    },
                    onMoveWidget: { draggedWidgetId, targetIndex in
                        moveUnifiedWidget(widgetId: draggedWidgetId, toIndex: targetIndex)
                    },
                    onGroup: { draggedKey, targetKey in
                        stackDraggedApp(draggedKey, ontoKey: targetKey)
                    }
                ))
        case .folder(let folder):
            folderTile(folder, index: index, gridIndex: gridIndex)
                .opacity(homeDraggingKey == folderSlotKey(folder.id) ? 0.25 : 1.0)
                .lcHomeCellFrame(page: pageIndex, index: gridIndex)
                .lcHomeDrag(enabled: isEditing, gesture: homeDragGesture(key: folderSlotKey(folder.id)))
        case .empty:
            emptyDropCell(gridIndex: gridIndex, pageIndex: pageIndex)
        }
    }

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
    private func folderTile(_ folder: LCFolderItem, index: Int, gridIndex: Int) -> some View {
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

            if true {
                Text(folder.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(useDarkLabels ? Color(red: 15/255, green: 23/255, blue: 42/255) : .white)
                    .lineLimit(1)
                    .shadow(color: useDarkLabels ? .clear : .black.opacity(0.45), radius: 3, y: 1)
            }
        }
        .frame(width: iconDimension + 16)
        .rotationEffect(.degrees(jiggleAngle))
        .scaleEffect(draggingStackHoverId == "folder-\(folder.id)" ? 1.08 : 1.0)
        .animation(.spring(response: 0.2, dampingFraction: 0.7), value: draggingStackHoverId)
        .contentShape(Rectangle())
        .contextMenu {
            Button {
                startRenameFolder(folder)
            } label: {
                Label(lcUI("rename_folder"), systemImage: "pencil")
            }
            Button(role: .destructive) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                    folderStore.deleteFolder(id: folder.id)
                }
            } label: {
                Label(lcUI("delete_folder"), systemImage: "trash")
            }
        }
        .onTapGesture {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) {
                expandedFolderId = folder.id
                expandedLibraryTitle = folder.name
                expandedLibraryApps = members
            }
        }
        .onDrop(of: [.text], delegate: LCAppGridDropDelegate(
            targetSlotKey: folderSlotKey(folder.id),
            targetAppKey: members.first.map(lcHomeAppKey) ?? "",
            targetGridIndex: gridIndex,
            hoverId: "folder-\(folder.id)",
            draggingId: $draggingAppId,
            draggingWidgetId: $draggingWidgetId,
            stackHoverId: $draggingStackHoverId,
            tracker: stackTracker,
            allowGrouping: true,
            stackDelay: 0,
            onMove: { draggedKey, targetIndex in
                moveUnifiedApp(draggedAppKey: draggedKey, toIndex: targetIndex)
            },
            onMoveWidget: { draggedWidgetId, targetIndex in
                moveUnifiedWidget(widgetId: draggedWidgetId, toIndex: targetIndex)
            },
            onGroup: { draggedKey, targetKey in
                stackDraggedApp(draggedKey, ontoKey: targetKey)
            }
        ))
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

    private func appTile(_ model: LCAppModel, index: Int) -> some View {
        let jiggleAngle: Double = isEditing ? (index.isMultiple(of: 2) ? (jigglePhase ? 1.4 : -1.3) : (jigglePhase ? -1.4 : 1.3)) : 0
        let radius = iconDimension * 0.225

        return VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                styledAppIcon(model, size: iconDimension)
                    .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .contextMenu {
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

            if true {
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
    private func styledAppIcon(_ model: LCAppModel, size: CGFloat) -> some View {
        let radius = size * 0.225
        let useDarkArtwork = false // icon-shape styles removed: always the default artwork
        let uiImg = model.appInfo.iconIsDarkIcon(useDarkArtwork)

        return Group {
            if let uiImg {
                Image(uiImage: uiImg)
                    .resizable()
                    .scaledToFill()
                    .scaleEffect(1.08)
                    .brightness(0)
                    .contrast(1.0)
                    .saturation(1.0)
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
        .overlay {
            if false { // tinted icon style removed
                accentColor
                    .opacity(0.82)
                    .blendMode(.color)
                    .allowsHitTesting(false)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 9, y: 4)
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
            lcNotify(
                title: appDisplayName,
                body: "\(lcUI("installed")) \(appDisplayName)",
                icon: finalNewApp.iconIsDarkIcon(false),
                systemIcon: "checkmark.circle.fill",
                accent: .green
            ) {
                self.handleAppTap(newModel)
            }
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

    func makeUIView(context: Context) -> UIImageView {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .clear
        loadGIF(into: imageView, url: url)
        return imageView
    }

    func updateUIView(_ uiView: UIImageView, context: Context) {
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

// MARK: - Drag-to-Stack Drop Delegate (hold an app over another to create a folder)

final class LCAppStackTracker {
    var enteredAt: Date?
    var hoveredId: String?
}

/// Drop behaviour for Home Screen app tiles:
/// - Quick drag-and-drop (or any drag outside edit mode): reorder, like before.
/// - In edit mode, holding the dragged app over the target for `stackDelay`
///   seconds stacks it onto the target — creating a folder, or adding it to
///   the target's existing folder. Folder tiles use delay 0 (drop = add).
struct LCAppStackDropDelegate: DropDelegate {
    let targetId: String
    let hoverId: String
    @Binding var draggingId: String?
    @Binding var stackHoverId: String?
    let tracker: LCAppStackTracker
    let allowGrouping: Bool
    let stackDelay: TimeInterval
    let allKeys: [String]
    let onReorder: ([String]) -> Void
    let onGroup: (String, String) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragged = draggingId, dragged != targetId else { return }
        tracker.enteredAt = Date()
        tracker.hoveredId = hoverId
        if allowGrouping {
            stackHoverId = hoverId
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    func dropExited(info: DropInfo) {
        if tracker.hoveredId == hoverId {
            tracker.enteredAt = nil
            tracker.hoveredId = nil
        }
        if stackHoverId == hoverId {
            stackHoverId = nil
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        defer {
            draggingId = nil
            stackHoverId = nil
            tracker.enteredAt = nil
            tracker.hoveredId = nil
        }
        guard let dragged = draggingId, dragged != targetId,
              allKeys.contains(dragged), allKeys.contains(targetId) else {
            return false
        }
        let held = tracker.enteredAt.map { Date().timeIntervalSince($0) } ?? 0
        if allowGrouping && held >= stackDelay {
            onGroup(dragged, targetId)
            return true
        }
        // Quick drag-and-drop: reorder (previous behaviour, applied on release).
        guard let fromIndex = allKeys.firstIndex(of: dragged),
              let toIndex = allKeys.firstIndex(of: targetId) else {
            return false
        }
        var updated = allKeys
        let item = updated.remove(at: fromIndex)
        updated.insert(item, at: toIndex)
        onReorder(updated)
        return true
    }
}

// MARK: - iPhone-Style Drag-to-Reorder Drop Delegate

struct LCAppReorderDropDelegate: DropDelegate {
    let targetId: String
    @Binding var draggingId: String?
    let allKeys: [String]
    let onReorder: ([String]) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragged = draggingId, dragged != targetId else { return }
        guard let fromIndex = allKeys.firstIndex(of: dragged),
              let toIndex = allKeys.firstIndex(of: targetId) else {
            return
        }
        var updated = allKeys
        let item = updated.remove(at: fromIndex)
        updated.insert(item, at: toIndex)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onReorder(updated)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingId = nil
        return true
    }
}



// MARK: - Persisted Home Grid Slots Loader

func lcLoadHomeUnifiedSlots() -> [String?]? {
    guard let data = LCUtils.appGroupUserDefault.data(forKey: "LCiOS18HomeUnifiedSlots_v1") else { return nil }
    return try? JSONDecoder().decode([String?].self, from: data)
}

func lcLoadHomeGridSlots() -> [String?]? {
    guard let data = LCUtils.appGroupUserDefault.data(forKey: "LCiOS18HomeGridSlots_v1") else { return nil }
    return try? JSONDecoder().decode([String?].self, from: data)
}

// MARK: - Grid Drop Delegate (move to cell / stack onto app)

/// Drop delegate for Home grid cells (app, folder, empty). A quick drop moves
/// the dragged app to the target grid index (creating empty cells when the
/// target is empty or past the end); holding the dragged app over an occupied
/// cell in edit mode stacks it into that app's folder, like iOS.
/// Home cell frames in the named space "lcHomeCoords", keyed by
/// page * 100000 + unified index so trailing empty cells on one page
/// never collide with real entries of the next page.
struct LCHomeCellFrameKey: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        for (key, frame) in nextValue() { value[key] = frame }
    }
}

private extension View {
    func lcHomeCellFrame(page: Int, index: Int) -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: LCHomeCellFrameKey.self,
                    value: [page * 100000 + index: proxy.frame(in: .named("lcHomeCoords"))]
                )
            }
        )
    }

    @ViewBuilder
    func lcHomeDrag<G: Gesture>(enabled: Bool, gesture: G) -> some View {
        if enabled {
            self.highPriorityGesture(gesture)
        } else {
            self
        }
    }
}

struct LCAppGridDropDelegate: DropDelegate {
    let targetSlotKey: String?
    let targetAppKey: String?
    let targetGridIndex: Int
    let hoverId: String
    @Binding var draggingId: String?
    @Binding var draggingWidgetId: String?
    @Binding var stackHoverId: String?
    let tracker: LCAppStackTracker
    let allowGrouping: Bool
    let stackDelay: TimeInterval
    let onMove: (String, Int) -> Void
    let onMoveWidget: ((String, Int) -> Void)?
    let onGroup: (String, String) -> Void

    func dropEntered(info: DropInfo) {
        if draggingWidgetId != nil {
            tracker.enteredAt = Date()
            tracker.hoveredId = hoverId
            if allowGrouping || targetSlotKey == nil {
                stackHoverId = hoverId
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
            return
        }
        guard let dragged = draggingId, dragged != targetAppKey else { return }
        tracker.enteredAt = Date()
        tracker.hoveredId = hoverId
        if allowGrouping || targetSlotKey == nil {
            stackHoverId = hoverId
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    func dropExited(info: DropInfo) {
        if tracker.hoveredId == hoverId {
            tracker.enteredAt = nil
            tracker.hoveredId = nil
        }
        if stackHoverId == hoverId {
            stackHoverId = nil
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        defer {
            draggingId = nil
            draggingWidgetId = nil
            stackHoverId = nil
            tracker.enteredAt = nil
            tracker.hoveredId = nil
        }
        if let draggedWidgetId = draggingWidgetId, let onMoveWidget {
            onMoveWidget(draggedWidgetId, targetGridIndex)
            return true
        }
        guard let dragged = draggingId, dragged != targetAppKey else { return false }
        let held = tracker.enteredAt.map { Date().timeIntervalSince($0) } ?? 0
        if allowGrouping, let targetAppKey, held >= stackDelay {
            onGroup(dragged, targetAppKey)
            return true
        }
        onMove(dragged, targetGridIndex)
        return true
    }
}


func lcLoadWidgetRowSlots() -> [String?]? {
    guard let data = LCUtils.appGroupUserDefault.data(forKey: "LCiOS18HomeWidgetRowSlots_v1") else { return nil }
    return try? JSONDecoder().decode([String?].self, from: data)
}

// MARK: - Widget Grid Drop Delegate (unified: move widget / accept app on gaps)

struct LCWidgetGridDropDelegate: DropDelegate {
    let targetWidgetId: String?
    let targetUnifiedIndex: Int
    let isEmptyTarget: Bool
    @Binding var hoverRow: Int?
    @Binding var draggingId: String?
    @Binding var draggingAppId: String?
    let onMoveWidget: (String, Int) -> Void
    let onMoveApp: ((String, Int) -> Void)?

    func dropEntered(info: DropInfo) {
        guard isEmptyTarget, draggingId != nil || draggingAppId != nil else { return }
        hoverRow = targetUnifiedIndex
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func dropExited(info: DropInfo) {
        if isEmptyTarget && hoverRow == targetUnifiedIndex {
            hoverRow = nil
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        defer {
            draggingId = nil
            draggingAppId = nil
            if isEmptyTarget {
                hoverRow = nil
            }
        }
        if let draggedApp = draggingAppId, let onMoveApp {
            onMoveApp(draggedApp, targetUnifiedIndex)
            return true
        }
        guard let dragged = draggingId, dragged != targetWidgetId else { return false }
        onMoveWidget(dragged, targetUnifiedIndex)
        return true
    }
}
