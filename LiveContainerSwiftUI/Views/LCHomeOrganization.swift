//
//  LCHomeOrganization.swift
//  LiveContainerSwiftUI
//
//  Home Screen organization:
//  - Home Folders: drag one app onto another (in edit mode, hold it over the
//    target app) to stack them into a folder — exactly like iOS. Dragging an
//    app onto an existing folder adds it there. A folder with at least 2 apps
//    collapses into a single folder tile (1 slot) that expands on tap; apps
//    can be removed again from the folder overlay (long-press -> Remove from
//    Folder) and the folder can be renamed or deleted from its overlay.
//  - Dock (Hotbar): up to 4 pinned apps in one row, like the iOS Dock.
//    Long-press any app -> "Add to Dock" / "Remove from Dock", or pick the
//    apps in Interface Settings -> Dock (Hotbar).
//

import SwiftUI
import UIKit

/// Stable key identifying an app everywhere on the Home Screen (same key as
/// the existing `LCiOS18CustomAppOrder` drag-to-reorder list).
func lcHomeAppKey(_ model: LCAppModel) -> String {
    if model.appInfo is BuiltInSideStoreAppInfo {
        return "builtinSideStore"
    }
    return model.appInfo.relativeBundlePath ?? model.bundleIdentifier
}

// MARK: - Home Folders (created by stacking apps)

struct LCFolderItem: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var appKeys: [String]
}

final class LCFolderStore: ObservableObject {
    static let shared = LCFolderStore()
    private let storageKey = "LCiOS18HomeFolders_v1"

    @Published var folders: [LCFolderItem] = []

    private init() {
        load()
    }

    func load() {
        if let data = LCUtils.appGroupUserDefault.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([LCFolderItem].self, from: data) {
            folders = decoded
        }
    }

    func save() {
        if let data = try? JSONEncoder().encode(folders) {
            LCUtils.appGroupUserDefault.set(data, forKey: storageKey)
        }
    }

    func folder(containing appKey: String) -> LCFolderItem? {
        folders.first { $0.appKeys.contains(appKey) }
    }

    func folder(id: String) -> LCFolderItem? {
        folders.first { $0.id == id }
    }

    /// Apps of a folder that still exist, in the folder's own order.
    func resolvedApps(in folder: LCFolderItem, from apps: [LCAppModel]) -> [LCAppModel] {
        let byKey = Dictionary(apps.map { (lcHomeAppKey($0), $0) }, uniquingKeysWith: { first, _ in first })
        return folder.appKeys.compactMap { byKey[$0] }
    }

    /// Stacks `draggedKey` onto `targetKey`: adds it to the target's folder if
    /// the target is already in one, otherwise creates a new folder holding
    /// [target, dragged] (named after the target app, like iOS auto-naming).
    /// An app only ever lives in one folder (or none) at a time.
    func stackApp(draggedKey: String, onto targetKey: String, targetName: String) {
        guard draggedKey != targetKey else { return }
        if let existing = folder(containing: targetKey) {
            addApp(key: draggedKey, toFolderId: existing.id)
        } else {
            createFolder(name: targetName, appKeys: [targetKey, draggedKey])
        }
    }

    @discardableResult
    func createFolder(name: String, appKeys: [String] = []) -> LCFolderItem {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = LCFolderItem(
            id: "folder-\(UUID().uuidString)",
            name: trimmed.isEmpty ? lcUI("folder_name") : trimmed,
            appKeys: []
        )
        folders.append(item)
        for key in appKeys {
            addApp(key: key, toFolderId: item.id)
        }
        save()
        return item
    }

    func deleteFolder(id: String) {
        folders.removeAll { $0.id == id }
        save()
    }

    func renameFolder(id: String, name: String) {
        guard let idx = folders.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        folders[idx].name = trimmed.isEmpty ? lcUI("folder_name") : trimmed
        save()
    }

    /// An app can only live in one folder at a time (iOS folder behaviour):
    /// adding it here first removes it from any previous folder.
    func addApp(key: String, toFolderId folderId: String) {
        for idx in folders.indices where folders[idx].id != folderId {
            folders[idx].appKeys.removeAll { $0 == key }
        }
        guard let idx = folders.firstIndex(where: { $0.id == folderId }) else { return }
        if !folders[idx].appKeys.contains(key) {
            folders[idx].appKeys.append(key)
        }
        save()
    }

    /// Removes an app from its folder. Empty folders are deleted; a folder
    /// left with a single app simply stops showing as a tile (that app is
    /// shown individually again) until another app is stacked onto it.
    func removeApp(key: String) {
        guard let idx = folders.firstIndex(where: { $0.appKeys.contains(key) }) else { return }
        folders[idx].appKeys.removeAll { $0 == key }
        if folders[idx].appKeys.isEmpty {
            folders.remove(at: idx)
        }
        save()
    }
}

// MARK: - Dock (Hotbar) — up to 4 apps in one row, like the iOS Dock

final class LCDockStore: ObservableObject {
    static let shared = LCDockStore()
    static let maxDockApps = 4
    private let storageKey = "LCiOS18DockAppKeys_v1"

    /// Explicitly pinned dock app keys in display order.
    /// Empty means "not customised yet" → fall back to the first 4 apps (legacy behaviour, now 4 instead of 3).
    @Published private(set) var appKeys: [String] = []

    private init() {
        load()
    }

    func load() {
        appKeys = LCUtils.appGroupUserDefault.stringArray(forKey: storageKey) ?? []
    }

    func save() {
        LCUtils.appGroupUserDefault.set(appKeys, forKey: storageKey)
    }

    /// Dock apps in order, silently dropping apps that no longer exist.
    /// When nothing was pinned yet, uses the first `maxDockApps` apps so the
    /// Dock is never empty just because the user hasn't customised it.
    func dockApps(from apps: [LCAppModel]) -> [LCAppModel] {
        if appKeys.isEmpty {
            return Array(apps.prefix(Self.maxDockApps))
        }
        let byKey = Dictionary(apps.map { (lcHomeAppKey($0), $0) }, uniquingKeysWith: { first, _ in first })
        let resolved = Array(appKeys.compactMap { byKey[$0] }.prefix(Self.maxDockApps))
        if resolved.isEmpty && !apps.isEmpty {
            return Array(apps.prefix(Self.maxDockApps))
        }
        return resolved
    }

    func effectiveKeys(from apps: [LCAppModel]) -> [String] {
        dockApps(from: apps).map(lcHomeAppKey)
    }

    func contains(_ model: LCAppModel, in apps: [LCAppModel]) -> Bool {
        effectiveKeys(from: apps).contains(lcHomeAppKey(model))
    }

    /// Turns the current effective (possibly automatic) dock into an explicit list, then applies `mutate`.
    /// Stale keys (uninstalled apps) are dropped so they don't block a free Dock slot.
    private func materialize(from apps: [LCAppModel], mutate: (inout [String]) -> Void) {
        let validKeys = Set(apps.map(lcHomeAppKey))
        var keys = appKeys.isEmpty ? effectiveKeys(from: apps) : appKeys.filter { validKeys.contains($0) }
        mutate(&keys)
        appKeys = Array(keys.filter { validKeys.contains($0) }.prefix(Self.maxDockApps))
        save()
    }

    func add(_ model: LCAppModel, from apps: [LCAppModel]) {
        let key = lcHomeAppKey(model)
        materialize(from: apps) { keys in
            if !keys.contains(key), keys.count < Self.maxDockApps {
                keys.append(key)
            }
        }
    }

    func remove(_ model: LCAppModel, from apps: [LCAppModel]) {
        let key = lcHomeAppKey(model)
        materialize(from: apps) { keys in
            keys.removeAll { $0 == key }
        }
    }

    /// Move a pinned app one slot (left/right in the portrait Dock,
    /// up/down in the landscape Hotbar). Order is freely changeable.
    func move(_ model: LCAppModel, from apps: [LCAppModel], by offset: Int) {
        let key = lcHomeAppKey(model)
        materialize(from: apps) { keys in
            guard let idx = keys.firstIndex(of: key) else { return }
            let target = idx + offset
            guard keys.indices.contains(target) else { return }
            keys.swapAt(idx, target)
        }
    }

    func setKeys(_ keys: [String]) {
        appKeys = Array(keys.filter { !$0.isEmpty }.prefix(Self.maxDockApps))
        save()
    }
}

// MARK: - Bookmarks (favorite apps pinned in the left quick bar)

final class LCBookmarkStore: ObservableObject {
    static let shared = LCBookmarkStore()
    private let storageKey = "LCiOS18BookmarkedAppKeys_v1"

    @Published private(set) var keys: [String] = []

    private init() {
        load()
    }

    func load() {
        keys = LCUtils.appGroupUserDefault.stringArray(forKey: storageKey) ?? []
    }

    private func save() {
        LCUtils.appGroupUserDefault.set(keys, forKey: storageKey)
    }

    func contains(_ model: LCAppModel) -> Bool {
        keys.contains(lcHomeAppKey(model))
    }

    func toggle(_ model: LCAppModel) {
        let key = lcHomeAppKey(model)
        if keys.contains(key) {
            keys.removeAll { $0 == key }
        } else {
            keys.append(key)
        }
        save()
    }

    func remove(_ model: LCAppModel) {
        keys.removeAll { $0 == lcHomeAppKey(model) }
        save()
    }

    /// Bookmarked apps that still exist, in bookmark order.
    func resolvedApps(from apps: [LCAppModel]) -> [LCAppModel] {
        let byKey = Dictionary(apps.map { (lcHomeAppKey($0), $0) }, uniquingKeysWith: { first, _ in first })
        return keys.compactMap { byKey[$0] }
    }
}

// MARK: - Shared small app row icon (dock picker)

struct LCAppRowIconView: View {
    let model: LCAppModel
    var size: CGFloat = 34
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) private var darkModeIcon: Bool = false

    var body: some View {
        Group {
            if let uiImg = model.appInfo.iconIsDarkIcon(darkModeIcon) {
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
        .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
    }
}
