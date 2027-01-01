//
//  LCHomeGridEngine.swift
//  LiveContainerSwiftUI
//
//  Brand-new iOS 18-style 2D free-placement Home Screen grid engine.
//  - Every page is a true (cols x rows) 2D coordinate grid (4x6 in Portrait, 4x3 in compact Landscape).
//  - Apps (1x1), Folders (1x1), Small Widgets (2x2), and Medium Widgets (4x2) can be placed
//    at ANY (col, row) on ANY page, leaving intentional empty space anywhere — and apps can sit
//    directly beside 2x2 Photo/GIF/Video widgets on the left or right, just like iOS 18.
//  - Live collision reflow smoothly glides displaced items into vacated or nearest free slots.
//

import Foundation
import SwiftUI

struct LCHomePlacement: Codable, Identifiable, Equatable {
    let id: String      // "app:<key>", "folder:<id>", or "w:<widgetId>"
    var page: Int
    var col: Int
    var row: Int
    var colSpan: Int    // 1 = app/folder, 2 = small widget, 4 = medium widget
    var rowSpan: Int    // 1 = app/folder, 2 = small/medium widget

    var isWidget: Bool { id.hasPrefix("w:") }
    var isFolder: Bool { id.hasPrefix("folder:") }
    var isApp: Bool { id.hasPrefix("app:") }

    var widgetId: String? { isWidget ? String(id.dropFirst(2)) : nil }
    var folderId: String? { isFolder ? String(id.dropFirst(7)) : nil }
    var appKey: String? { isApp ? String(id.dropFirst(4)) : nil }

    func occupies(page p: Int, col c: Int, row r: Int) -> Bool {
        guard p == page else { return false }
        return c >= col && c < col + colSpan && r >= row && r < row + rowSpan
    }

    func overlaps(_ other: LCHomePlacement) -> Bool {
        guard page == other.page else { return false }
        return col < other.col + other.colSpan &&
               col + colSpan > other.col &&
               row < other.row + other.rowSpan &&
               row + rowSpan > other.row
    }
}

final class LCHomeGridStore: ObservableObject {
    static let shared = LCHomeGridStore()
    private let storageKey = "LCiOS18GridPlacements_v2"

    @Published var placements: [LCHomePlacement] = []

    private init() {
        load()
    }

    func load() {
        if let data = LCUtils.appGroupUserDefault.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([LCHomePlacement].self, from: data) {
            placements = decoded
        }
    }

    func save() {
        if let data = try? JSONEncoder().encode(placements) {
            LCUtils.appGroupUserDefault.set(data, forKey: storageKey)
        }
    }

    /// Reconciles stored 2D placements with the current set of widgets, folders, and apps.
    /// Keeps every existing item at its exact (page, col, row) and places newly added items
    /// into the first available free slot.
    func sync(
        apps: [LCAppModel],
        folders: [LCFolderItem],
        widgets: [LCWidgetItem],
        cols: Int,
        rows: Int
    ) {
        let appKeys = apps.map { lcHomeAppKey($0) }
        let appKeySet = Set(appKeys)

        // Apps that live inside a valid folder (>= 2 installed apps) don't get their own grid cell
        var validFolderIds = Set<String>()
        var appsInFolders = Set<String>()
        for f in folders {
            let validMembers = f.appKeys.filter { appKeySet.contains($0) }
            if validMembers.count >= 2 {
                validFolderIds.insert(f.id)
                appsInFolders.formUnion(validMembers)
            }
        }

        let widgetById = Dictionary(uniqueKeysWithValues: widgets.map { ($0.id, $0) })

        var next: [LCHomePlacement] = []
        var seen = Set<String>()

        // 1. Preserve valid existing placements (and update spans if widget size changed)
        for var p in placements {
            guard seen.insert(p.id).inserted else { continue }
            if let wid = p.widgetId {
                guard let w = widgetById[wid] else { continue }
                p.colSpan = min(cols, w.size.colSpan)
                p.rowSpan = min(rows, w.size.rowSpan)
            } else if let fid = p.folderId {
                guard validFolderIds.contains(fid) else { continue }
                p.colSpan = 1
                p.rowSpan = 1
            } else if let ak = p.appKey {
                guard appKeySet.contains(ak), !appsInFolders.contains(ak) else { continue }
                p.colSpan = 1
                p.rowSpan = 1
            } else {
                continue
            }

            // Clamp within current grid dimensions
            p.page = max(0, p.page)
            p.col = min(max(0, p.col), max(0, cols - p.colSpan))
            p.row = min(max(0, p.row), max(0, rows - p.rowSpan))

            // If rotation shrank the grid and caused an overlap, relocate cleanly
            if next.contains(where: { $0.overlaps(p) }) {
                let free = findFreeSlot(
                    colSpan: p.colSpan,
                    rowSpan: p.rowSpan,
                    preferredPage: p.page,
                    in: next,
                    cols: cols,
                    rows: rows
                )
                p.page = free.page
                p.col = free.col
                p.row = free.row
            }
            next.append(p)
        }

        // 2. Add newly created widgets
        for w in widgets {
            let id = "w:\(w.id)"
            guard seen.insert(id).inserted else { continue }
            let cs = min(cols, w.size.colSpan)
            let rs = min(rows, w.size.rowSpan)
            let free = findFreeSlot(colSpan: cs, rowSpan: rs, preferredPage: 0, in: next, cols: cols, rows: rows)
            next.append(LCHomePlacement(id: id, page: free.page, col: free.col, row: free.row, colSpan: cs, rowSpan: rs))
        }

        // 3. Add newly created folders
        for f in folders where validFolderIds.contains(f.id) {
            let id = "folder:\(f.id)"
            guard seen.insert(id).inserted else { continue }
            let free = findFreeSlot(colSpan: 1, rowSpan: 1, preferredPage: 0, in: next, cols: cols, rows: rows)
            next.append(LCHomePlacement(id: id, page: free.page, col: free.col, row: free.row, colSpan: 1, rowSpan: 1))
        }

        // 4. Add newly installed apps
        for ak in appKeys where !appsInFolders.contains(ak) {
            let id = "app:\(ak)"
            guard seen.insert(id).inserted else { continue }
            let free = findFreeSlot(colSpan: 1, rowSpan: 1, preferredPage: 0, in: next, cols: cols, rows: rows)
            next.append(LCHomePlacement(id: id, page: free.page, col: free.col, row: free.row, colSpan: 1, rowSpan: 1))
        }

        // 5. Compact completely empty pages (if any page > 0 has no items and trailing pages exist)
        compactEmptyPages(&next)

        if next != placements {
            placements = next
            save()
        }
    }

    var pageCount: Int {
        let maxPage = placements.map(\.page).max() ?? 0
        return max(1, maxPage + 1)
    }

    func placements(onPage page: Int) -> [LCHomePlacement] {
        placements.filter { $0.page == page }
    }

    func placement(id: String) -> LCHomePlacement? {
        placements.first { $0.id == id }
    }

    /// Moves `id` freely to `(targetPage, targetCol, targetRow)` and smoothly reflows
    /// any colliding items into the vacated space or nearest free cells (like iOS 18).
    /// When a 1x1 app is dragged onto a 2x2/4x2 widget, the widget shifts smoothly to
    /// an adjacent spot on the SAME page (reflowing 1x1 apps if needed) instead of vanishing.
    func move(
        id: String,
        toPage targetPage: Int,
        col targetCol: Int,
        row targetRow: Int,
        cols: Int,
        rows: Int,
        persist: Bool
    ) {
        guard let idx = placements.firstIndex(where: { $0.id == id }) else { return }
        var item = placements[idx]
        let clampedPage = max(0, targetPage)
        let clampedCol = min(max(0, targetCol), max(0, cols - item.colSpan))
        let clampedRow = min(max(0, targetRow), max(0, rows - item.rowSpan))

        if item.page == clampedPage && item.col == clampedCol && item.row == clampedRow {
            if persist {
                var clean = placements
                compactEmptyPages(&clean)
                placements = clean
                save()
            }
            return
        }

        let oldPlacement = item
        item.page = clampedPage
        item.col = clampedCol
        item.row = clampedRow

        var updated = placements
        updated.remove(at: idx)

        // Find every item that now overlaps the moved item
        let collidingIndices = updated.indices.filter { updated[$0].overlaps(item) }
        var displaced: [LCHomePlacement] = []
        for cIdx in collidingIndices.reversed() {
            displaced.append(updated.remove(at: cIdx))
        }
        displaced.reverse()

        // Commit the moved item at its exact target coordinates
        updated.append(item)

        // Place displaced widgets FIRST so they always stay on the same page when possible
        let displacedWidgets = displaced.filter { $0.colSpan > 1 || $0.rowSpan > 1 }
        var displacedApps = displaced.filter { $0.colSpan == 1 && $0.rowSpan == 1 }

        for var w in displacedWidgets {
            // 1. Try a completely free spot on the same page first
            if let freeSame = findNearestFreeSlotOnPage(
                colSpan: w.colSpan,
                rowSpan: w.rowSpan,
                page: clampedPage,
                nearCol: w.col,
                nearRow: w.row,
                in: updated,
                cols: cols,
                rows: rows
            ) {
                w.page = clampedPage
                w.col = freeSame.col
                w.row = freeSame.row
                updated.append(w)
                continue
            }

            // 2. Otherwise find the nearest spot on the same page that avoids `item` and other widgets,
            //    and smoothly reflow any 1x1 apps sitting there!
            if let shiftSpot = findNearestWidgetShiftSpotOnPage(
                colSpan: w.colSpan,
                rowSpan: w.rowSpan,
                page: clampedPage,
                nearCol: w.col,
                nearRow: w.row,
                lockedItem: item,
                in: updated,
                cols: cols,
                rows: rows
            ) {
                w.page = clampedPage
                w.col = shiftSpot.col
                w.row = shiftSpot.row
                let appHits = updated.indices.filter { updated[$0].overlaps(w) }
                for aIdx in appHits.reversed() {
                    displacedApps.append(updated.remove(at: aIdx))
                }
                updated.append(w)
                continue
            }

            // 3. Fallback: next page
            let overflow = findFreeSlot(
                colSpan: w.colSpan,
                rowSpan: w.rowSpan,
                preferredPage: clampedPage + 1,
                in: updated,
                cols: cols,
                rows: rows
            )
            w.page = overflow.page
            w.col = overflow.col
            w.row = overflow.row
            updated.append(w)
        }

        // Reflow displaced 1x1 apps/folders: prefer the vacated area of `oldPlacement` first,
        // then nearest free cell on the same page, then overflow to next page.
        for var d in displacedApps {
            if oldPlacement.page == clampedPage,
               let vacated = findFreeSlotInside(area: oldPlacement, in: updated) {
                d.page = oldPlacement.page
                d.col = vacated.col
                d.row = vacated.row
                updated.append(d)
                continue
            }
            let free = findNearestFreeSlot(
                colSpan: d.colSpan,
                rowSpan: d.rowSpan,
                preferredPage: clampedPage,
                nearCol: d.col,
                nearRow: d.row,
                in: updated,
                cols: cols,
                rows: rows
            )
            d.page = free.page
            d.col = free.col
            d.row = free.row
            updated.append(d)
        }

        if persist {
            compactEmptyPages(&updated)
        }
        placements = updated
        if persist {
            save()
        }
    }

    private func findNearestFreeSlotOnPage(
        colSpan: Int,
        rowSpan: Int,
        page: Int,
        nearCol: Int,
        nearRow: Int,
        in items: [LCHomePlacement],
        cols: Int,
        rows: Int
    ) -> (col: Int, row: Int)? {
        guard cols >= colSpan, rows >= rowSpan else { return nil }
        var best: (col: Int, row: Int, dist: Int)? = nil
        for r in 0...(rows - rowSpan) {
            for c in 0...(cols - colSpan) {
                let probe = LCHomePlacement(id: "", page: page, col: c, row: r, colSpan: colSpan, rowSpan: rowSpan)
                if !items.contains(where: { $0.overlaps(probe) }) {
                    let dist = abs(c - nearCol) + abs(r - nearRow)
                    if best == nil || dist < best!.dist {
                        best = (c, r, dist)
                    }
                }
            }
        }
        return best.map { ($0.col, $0.row) }
    }

    private func findNearestWidgetShiftSpotOnPage(
        colSpan: Int,
        rowSpan: Int,
        page: Int,
        nearCol: Int,
        nearRow: Int,
        lockedItem: LCHomePlacement,
        in items: [LCHomePlacement],
        cols: Int,
        rows: Int
    ) -> (col: Int, row: Int)? {
        guard cols >= colSpan, rows >= rowSpan else { return nil }
        var best: (col: Int, row: Int, score: Int)? = nil
        for r in 0...(rows - rowSpan) {
            for c in 0...(cols - colSpan) {
                let probe = LCHomePlacement(id: "", page: page, col: c, row: r, colSpan: colSpan, rowSpan: rowSpan)
                if probe.overlaps(lockedItem) { continue }
                let hits = items.filter { $0.overlaps(probe) }
                // Don't overlap other widgets — only displace 1x1 apps/folders
                if hits.contains(where: { $0.colSpan > 1 || $0.rowSpan > 1 }) { continue }
                let dist = abs(c - nearCol) + abs(r - nearRow)
                let score = hits.count * 3 + dist
                if best == nil || score < best!.score {
                    best = (c, r, score)
                }
            }
        }
        return best.map { ($0.col, $0.row) }
    }

    /// Returns the item at exact `(page, col, row)` excluding `excludingId` (used for folder-stack detection).
    func itemAt(page: Int, col: Int, row: Int, excluding excludingId: String) -> LCHomePlacement? {
        placements.first { $0.id != excludingId && $0.occupies(page: page, col: col, row: row) }
    }

    // MARK: - Free-Slot Helpers

    private func findFreeSlotInside(area: LCHomePlacement, in items: [LCHomePlacement]) -> (col: Int, row: Int)? {
        for r in area.row..<(area.row + area.rowSpan) {
            for c in area.col..<(area.col + area.colSpan) {
                let probe = LCHomePlacement(id: "", page: area.page, col: c, row: r, colSpan: 1, rowSpan: 1)
                if !items.contains(where: { $0.overlaps(probe) }) {
                    return (c, r)
                }
            }
        }
        return nil
    }

    private func findFreeSlot(
        colSpan: Int,
        rowSpan: Int,
        preferredPage: Int,
        in items: [LCHomePlacement],
        cols: Int,
        rows: Int
    ) -> (page: Int, col: Int, row: Int) {
        var page = max(0, preferredPage)
        while page < 50 {
            for r in 0...max(0, rows - rowSpan) {
                for c in 0...max(0, cols - colSpan) {
                    let probe = LCHomePlacement(id: "", page: page, col: c, row: r, colSpan: colSpan, rowSpan: rowSpan)
                    if !items.contains(where: { $0.overlaps(probe) }) {
                        return (page, c, r)
                    }
                }
            }
            page += 1
        }
        return (page, 0, 0)
    }

    private func findNearestFreeSlot(
        colSpan: Int,
        rowSpan: Int,
        preferredPage: Int,
        nearCol: Int,
        nearRow: Int,
        in items: [LCHomePlacement],
        cols: Int,
        rows: Int
    ) -> (page: Int, col: Int, row: Int) {
        var candidates: [(col: Int, row: Int, dist: Int)] = []
        for r in 0...max(0, rows - rowSpan) {
            for c in 0...max(0, cols - colSpan) {
                let probe = LCHomePlacement(id: "", page: preferredPage, col: c, row: r, colSpan: colSpan, rowSpan: rowSpan)
                if !items.contains(where: { $0.overlaps(probe) }) {
                    let dist = abs(c - nearCol) + abs(r - nearRow)
                    candidates.append((c, r, dist))
                }
            }
        }
        if let best = candidates.min(by: { $0.dist < $1.dist }) {
            return (preferredPage, best.col, best.row)
        }
        return findFreeSlot(colSpan: colSpan, rowSpan: rowSpan, preferredPage: preferredPage + 1, in: items, cols: cols, rows: rows)
    }

    private func compactEmptyPages(_ items: inout [LCHomePlacement]) {
        guard !items.isEmpty else { return }
        let usedPages = Set(items.map(\.page)).sorted()
        var remap: [Int: Int] = [:]
        for (newIdx, oldPage) in usedPages.enumerated() {
            remap[oldPage] = newIdx
        }
        for i in items.indices {
            if let mapped = remap[items[i].page] {
                items[i].page = mapped
            }
        }
    }
}
